#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Offline tests for add-esp.py using a synthetic sheng-like GPT.

No device is touched. The stub mirrors the real layout at full scale
(4096-byte sectors, userdata 128 GiB + unixnu ~843.4 GiB); only the GPT
regions are materialized, never the partition contents.

Run: python3 scripts/dual_sys/test_add_esp.py
"""
import importlib.util
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import uuid
import zlib

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('add_esp', HERE / 'add-esp.py')
add_esp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(add_esp)

SECTOR = 4096
GIB = 1 << 30
MIB = 1 << 20
COUNT = 128
BLOCKS = max(16384, COUNT * 128) // SECTOR  # 4


def entry(type_guid, guid, start, end, name):
    raw = bytearray(128)
    raw[:16] = type_guid.bytes_le
    raw[16:32] = guid.bytes_le
    struct.pack_into('<QQQ', raw, 32, start, end, 0)
    encoded = name.encode('utf-16-le')
    raw[56:56 + len(encoded)] = encoded
    return bytes(raw)


def build_gpt(entries, total):
    """entries: list of (index, type_guid, start, end, name). Returns regions."""
    table = bytearray(COUNT * 128)
    for index, type_guid, start, end, name in entries:
        table[(index - 1) * 128:index * 128] = entry(
            type_guid, uuid.uuid5(uuid.NAMESPACE_URL, f'test-{index}-{name}'),
            start, end, name)
    first, last = 2 + BLOCKS, total - 2 - BLOCKS
    disk_guid = uuid.UUID('11111111-2222-3333-4444-555555555555').bytes_le

    def make_header(here, other, table_lba):
        head = bytearray(SECTOR)
        struct.pack_into('<8sIIIIQQQQ16sQIII', head, 0,
                         b'EFI PART', 0x10000, 92, 0, 0, here, other,
                         first, last, disk_guid, table_lba, COUNT, 128,
                         zlib.crc32(bytes(table)))
        struct.pack_into('<I', head, 16, zlib.crc32(bytes(head[:92])))
        return bytes(head)

    mbr = bytearray(SECTOR)
    mbr[446 + 4] = 0xEE
    struct.pack_into('<II', mbr, 446 + 8, 1, min(total - 1, 0xFFFFFFFF))
    mbr[510:512] = b'\x55\xaa'
    primary = bytes(mbr) + make_header(1, total - 1, 2) + bytes(table)
    primary += bytes((2 + BLOCKS) * SECTOR - len(primary))
    backup = bytes(table) + make_header(total - 1, 1, total - 1 - BLOCKS)
    backup = backup[:BLOCKS * SECTOR] + backup[BLOCKS * SECTOR:]
    assert len(primary) == (2 + BLOCKS) * SECTOR
    assert len(backup) == (1 + BLOCKS) * SECTOR
    return primary, backup


LINUX = uuid.UUID('0fc63daf-8483-4772-8e79-3d69d8477de4')


def sheng_stub(extra=()):
    """userdata (sda29, 128 GiB) + unixnu (sda30, ~843.4 GiB), 1 MiB aligned."""
    align = MIB // SECTOR
    userdata_start = 256  # 1 MiB
    userdata_end = userdata_start + 128 * GIB // SECTOR - 1
    unixnu_start = userdata_end + 1
    unixnu_bytes = (8434 * GIB // 10) // MIB * MIB  # 843.4 GiB, MiB-rounded
    unixnu_end = unixnu_start + unixnu_bytes // SECTOR - 1
    total = unixnu_end + 1 + BLOCKS + 1  # backup GPT right after unixnu
    entries = [(29, LINUX, userdata_start, userdata_end, 'userdata'),
               (30, LINUX, unixnu_start, unixnu_end, 'unixnu')] + list(extra)
    primary, backup = build_gpt(entries, total)
    return primary, backup, total, unixnu_start, unixnu_end


def check(name, condition):
    print(f'{"PASS" if condition else "FAIL"}: {name}')
    if not condition:
        raise SystemExit(1)


def main():
    primary, backup, total, unixnu_start, unixnu_end = sheng_stub()
    gpt = add_esp.GPT(primary, backup, SECTOR, total)
    check('stub GPT parses and validates', len(gpt.entries) == 2)

    new_primary, new_backup, layout = gpt.carve_esp(
        2 * GIB, 839 * GIB, new_guid=uuid.UUID('aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'))
    check('unixnu start unchanged', layout['unixnu_start'] == unixnu_start)
    check('unixnu shrunk by exactly esp size (+alignment gap)',
          layout['old_unixnu_bytes'] - layout['new_unixnu_bytes']
          == 2 * GIB + layout['tail_gap_bytes'])
    check('unixnu stays >= 839 GiB', layout['new_unixnu_bytes'] >= 839 * GIB)
    align = MIB // SECTOR
    check('esp start/end 1 MiB aligned',
          layout['esp_start'] % align == 0 and (layout['esp_end'] + 1) % align == 0)
    check('esp is exactly 2 GiB', layout['esp_bytes'] == 2 * GIB)
    check('esp directly follows unixnu',
          layout['esp_start'] == layout['unixnu_end'] + 1)
    check('esp gets first free GPT index', layout['esp_index'] == 1)

    after = add_esp.GPT(new_primary, new_backup, SECTOR, total)
    esp = [e for e in after.entries if e['name'] == 'esp']
    check('result re-parses with valid primary/backup CRCs', len(esp) == 1)
    check('esp type GUID is EFI System Partition',
          esp[0]['type_guid'] == 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B')
    check('esp unique GUID recorded',
          esp[0]['guid'] == 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee')
    unixnu = [e for e in after.entries if e['name'] == 'unixnu'][0]
    check('parsed unixnu start unchanged', unixnu['start'] == unixnu_start)

    try:
        gpt.carve_esp(2 * GIB, 842 * GIB)
        check('capacity guard rejects below-minimum unixnu', False)
    except ValueError:
        check('capacity guard rejects below-minimum unixnu', True)

    try:
        gpt.carve_esp(16 * GIB, 0)
        check('esp size guard rejects >8 GiB', False)
    except ValueError:
        check('esp size guard rejects >8 GiB', True)

    # Existing-esp layout (fresh-wipe style: esp before unixnu).
    userdata_start = 256
    userdata_end = userdata_start + 128 * GIB // SECTOR - 1
    esp_start = userdata_end + 1
    esp_end = esp_start + 2 * GIB // SECTOR - 1
    unixnu_start2 = esp_end + 1
    unixnu_end2 = unixnu_start2 + 800 * GIB // SECTOR - 1
    total2 = unixnu_end2 + 1 + BLOCKS + 1
    p2, b2 = build_gpt([(29, LINUX, userdata_start, userdata_end, 'userdata'),
                        (30, uuid.UUID('C12A7328-F81F-11D2-BA4B-00A0C93EC93B'),
                         esp_start, esp_end, 'esp'),
                        (31, LINUX, unixnu_start2, unixnu_end2, 'unixnu')], total2)
    try:
        add_esp.GPT(p2, b2, SECTOR, total2).carve_esp(2 * GIB, 0)
        check('existing esp is rejected', False)
    except ValueError:
        check('existing esp is rejected', True)

    # Offline CLI plan: files in, after-files + plan.json out, no device.
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / 'primary.bin').write_bytes(primary)
        (tmp / 'backup.bin').write_bytes(backup)
        result = subprocess.run(
            [sys.executable, str(HERE / 'add-esp.py'), 'plan',
             '--gpt-primary', str(tmp / 'primary.bin'),
             '--gpt-backup', str(tmp / 'backup.bin'),
             '--sector', str(SECTOR), '--total-sectors', str(total),
             '--size-gib', '2', '--output', str(tmp / 'bundle')],
            capture_output=True, text=True)
        check('offline CLI plan exits 0', result.returncode == 0)
        bundle = tmp / 'bundle'
        for name in ('gpt-primary.before', 'gpt-backup.before',
                     'gpt-primary.after', 'gpt-backup.after',
                     'plan.json', 'SHA256SUMS'):
            check(f'bundle contains {name}', (bundle / name).is_file())
        plan = json.loads((bundle / 'plan.json').read_text())
        check('plan.json layout matches',
              plan['layout']['unixnu_start'] == unixnu_start and
              plan['layout']['esp_bytes'] == 2 * GIB)
        reparsed = add_esp.GPT((bundle / 'gpt-primary.after').read_bytes(),
                               (bundle / 'gpt-backup.after').read_bytes(),
                               SECTOR, total)
        check('offline after-files re-parse with esp present',
              any(e['name'] == 'esp' for e in reparsed.entries))
        refused = subprocess.run(
            [sys.executable, str(HERE / 'add-esp.py'), 'apply',
             '--gpt-primary', str(tmp / 'primary.bin'),
             '--gpt-backup', str(tmp / 'backup.bin'),
             '--sector', str(SECTOR), '--total-sectors', str(total),
             '--output', str(tmp / 'bundle2')],
            capture_output=True, text=True)
        check('offline apply is refused', refused.returncode != 0)

    print('ALL TESTS PASSED')


if __name__ == '__main__':
    main()
