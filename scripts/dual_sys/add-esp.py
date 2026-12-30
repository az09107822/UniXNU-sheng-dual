#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Carve an `esp` partition from the tail of an existing `unixnu` partition.

Self-contained (standard library only): it does not depend on the UniXNU core
repository. The GPT validation logic follows the same rules as the core
repository's scripts/dual_sys/gpt.py (signature, header/entry CRCs, primary /
backup agreement, usable-range and overlap checks).

Layout change (the only one this tool makes):

    before:  ... | userdata | unixnu (last partition)            |
    after:   ... | userdata | unixnu (shrunk) | esp (new, last)  |

`unixnu` keeps its start LBA, so the macOS root image and the already
initialized Data volume inside it are untouched; only its end LBA moves
earlier by the esp size (plus at most a sub-1MiB alignment gap at the very
tail). The new `esp` partition therefore gets a NEW GPT index (the first free
entry) and, on sheng, a new device node after `unixnu` (e.g. sda31 when
userdata=sda29 and unixnu=sda30). This differs from the fresh-wipe layout in
docs/build-and-flash.md, where `esp` sits before `unixnu`.

Safety rules enforced here:
  * 4096-byte logical sectors only (sheng UFS geometry).
  * `unixnu` must exist exactly once and be the last partition by end LBA.
  * No existing `esp` partition (case-insensitive).
  * esp size 0.5-8 GiB in whole MiB; esp start/end 1 MiB aligned.
  * After the carve, `unixnu` capacity must stay >= --min-unixnu-gib
    (default 839 GiB = 821 GiB Data seed + 18 GiB root/log overhead).
  * apply: original primary/backup GPT regions, plan.json and SHA256SUMS are
    saved to a NEW --output directory (mode 0700 where supported) before any
    device write; an exact confirmation phrase must be typed; both GPT copies
    are written and read back byte-for-byte. Any mismatch stops with an
    error; nothing is retried automatically.

Offline test mode: pass --gpt-primary/--gpt-backup/--sector/--total-sectors
to inspect/plan from saved GPT region files without a device. `apply` is
refused offline.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import struct
import subprocess
import sys
import uuid
import zlib
from decimal import Decimal, InvalidOperation

MIB = 1 << 20
GIB = 1 << 30
ESP_TYPE = uuid.UUID('C12A7328-F81F-11D2-BA4B-00A0C93EC93B').bytes_le


def require(condition, message):
    if not condition:
        raise ValueError(message)


def size_bytes(value, what='size'):
    try:
        size = Decimal(str(value)) * GIB
        require(size.is_finite() and 0 < size < 1 << 63 and size % MIB == 0,
                f'{what} must be positive GiB in whole MiB increments')
        return int(size)
    except InvalidOperation as exc:
        raise ValueError(f'invalid GiB {what}') from exc


def header(data, sector, lba, total):
    require(sector in (512, 4096) and len(data) == sector,
            'unsupported sector size or short GPT header')
    values = struct.unpack_from('<8sIIIIQQQQ16sQIII', data)
    (sig, version, length, crc, reserved, here, other, first, last, guid,
     table, count, width, table_crc) = values
    require(sig == b'EFI PART' and version == 0x10000 and length == 92 and reserved == 0,
            'unsupported GPT header')
    check = bytearray(data[:length])
    struct.pack_into('<I', check, 16, 0)
    require(zlib.crc32(check) == crc, 'GPT header CRC mismatch')
    require(here == lba and other == (total - 1 if lba == 1 else 1),
            'GPT disk geometry mismatch')
    require(width == 128 and 1 <= count <= 4096, 'unsupported GPT entry geometry')
    # GPT reserves at least 16 KiB even when the header declares fewer entries.
    blocks = (max(16384, count * width) + sector - 1) // sector
    require(table == (2 if lba == 1 else total - 1 - blocks),
            'non-contiguous GPT tables are unsupported')
    require(2 + blocks <= first <= last < total - 1 - blocks,
            'GPT usable range overlaps metadata')
    require(guid != bytes(16), 'missing GPT disk GUID')
    return dict(first=first, last=last, guid=guid, table=table, count=count,
                blocks=blocks, crc=table_crc)


def read_gpt(read, sector, total):
    """read(lba, count) returns exact raw logical sectors, without shell output."""
    h = header(read(1, 1), sector, 1, total)
    primary = read(0, 2 + h['blocks'])
    backup = read(total - 1 - h['blocks'], 1 + h['blocks'])
    return GPT(primary, backup, sector, total)


class GPT:
    def __init__(self, primary, backup, sector, total):
        self.sector, self.total = sector, total
        self.primary, self.backup = primary, backup
        h = header(primary[sector:2 * sector], sector, 1, total)
        b = header(backup[-sector:], sector, total - 1, total)
        require(len(primary) == (2 + h['blocks']) * sector and
                len(backup) == (1 + h['blocks']) * sector, 'short GPT regions')
        require(all(h[k] == b[k] for k in ('first', 'last', 'guid', 'count', 'blocks', 'crc')),
                'primary and backup GPT disagree')
        require(primary[510:512] == b'\x55\xaa', 'missing protective MBR')
        mbr_types = [primary[446 + i * 16 + 4] for i in range(4)]
        require(mbr_types.count(0xee) == 1 and all(t in (0, 0xee) for t in mbr_types),
                'hybrid or missing protective MBR')
        table = primary[2 * sector:2 * sector + h['count'] * 128]
        require(table == backup[:len(table)] and zlib.crc32(table) == h['crc'],
                'GPT entry CRC or copy mismatch')
        self.h, self.table, self.entries = h, table, []
        for i in range(h['count']):
            entry = table[i * 128:(i + 1) * 128]
            if entry[:16] == bytes(16):
                require(entry == bytes(128), 'nonzero unused GPT entry')
                continue
            start, end, flags = struct.unpack_from('<QQQ', entry, 32)
            name = entry[56:128].decode('utf-16-le').split('\0', 1)[0]
            require(h['first'] <= start <= end <= h['last'],
                    'partition outside GPT usable range')
            require(entry[16:32] != bytes(16), 'missing partition GUID')
            self.entries.append(dict(
                index=i + 1, name=name, start=start, end=end, flags=flags,
                type_guid=str(uuid.UUID(bytes_le=entry[:16])).upper(),
                guid=str(uuid.UUID(bytes_le=entry[16:32]))))
        ordered = sorted(self.entries, key=lambda e: e['start'])
        require(all(a['end'] < b['start'] for a, b in zip(ordered, ordered[1:])),
                'overlapping partitions')
        require(len({e['guid'] for e in ordered}) == len(ordered),
                'duplicate partition GUIDs')

    def carve_esp(self, esp_bytes, min_unixnu_bytes, new_guid=None):
        """Return (primary, backup, layout) with esp carved from unixnu's tail."""
        require(MIB // 2 <= esp_bytes <= 8 * GIB and esp_bytes % MIB == 0,
                'esp size must be 0.5-8 GiB in whole MiB increments')
        require(not any(e['name'].lower() == 'esp' for e in self.entries),
                'esp already exists; no change performed')
        unixnus = [e for e in self.entries if e['name'] == 'unixnu']
        require(len(unixnus) == 1, 'exactly one unixnu partition is required')
        unixnu = unixnus[0]
        require(unixnu['end'] == max(e['end'] for e in self.entries),
                'unixnu must be the last occupied partition')
        used = {e['index'] for e in self.entries}
        empty = next((i for i in range(1, self.h['count'] + 1) if i not in used), None)
        require(empty is not None, 'no free GPT entry')
        align = MIB // self.sector
        esp_end = (unixnu['end'] + 1) // align * align - 1
        esp_start = esp_end + 1 - esp_bytes // self.sector
        new_unixnu_end = esp_start - 1
        require(esp_start > unixnu['start'], 'esp size leaves no usable unixnu')
        new_unixnu_bytes = (new_unixnu_end - unixnu['start'] + 1) * self.sector
        require(new_unixnu_bytes >= min_unixnu_bytes,
                f'carving {esp_bytes / GIB:.3f} GiB would leave unixnu at '
                f'{new_unixnu_bytes / GIB:.3f} GiB, below the required minimum '
                f'{min_unixnu_bytes / GIB:.3f} GiB; refusing')
        table = bytearray(self.table)
        # unixnu: start unchanged, only the end LBA moves earlier.
        struct.pack_into('<Q', table, (unixnu['index'] - 1) * 128 + 40, new_unixnu_end)
        entry = bytearray(128)
        entry[:16] = ESP_TYPE
        entry[16:32] = (new_guid or uuid.uuid4()).bytes_le
        struct.pack_into('<QQQ', entry, 32, esp_start, esp_end, 0)
        entry[56:62] = 'esp'.encode('utf-16-le')
        table[(empty - 1) * 128:empty * 128] = entry
        primary, backup = bytearray(self.primary), bytearray(self.backup)
        primary[2 * self.sector:2 * self.sector + len(table)] = table
        backup[:len(table)] = table
        for region, offset in ((primary, self.sector),
                               (backup, len(backup) - self.sector)):
            struct.pack_into('<I', region, offset + 88, zlib.crc32(table))
            struct.pack_into('<I', region, offset + 16, 0)
            struct.pack_into('<I', region, offset + 16,
                             zlib.crc32(region[offset:offset + 92]))
        # The result must pass the same full validation as a device read.
        GPT(bytes(primary), bytes(backup), self.sector, self.total)
        return bytes(primary), bytes(backup), dict(
            unixnu_index=unixnu['index'], esp_index=empty,
            unixnu_start=unixnu['start'], unixnu_end=new_unixnu_end,
            esp_start=esp_start, esp_end=esp_end,
            old_unixnu_bytes=(unixnu['end'] - unixnu['start'] + 1) * self.sector,
            new_unixnu_bytes=new_unixnu_bytes, esp_bytes=esp_bytes,
            tail_gap_bytes=(unixnu['end'] - esp_end) * self.sector,
            esp_type_guid=str(uuid.UUID(bytes_le=ESP_TYPE)).upper(),
            esp_guid=str(uuid.UUID(bytes_le=bytes(entry[16:32]))))


class ADB:
    def __init__(self, executable, serial=None):
        self.executable = executable
        result = subprocess.run([executable, 'devices'], check=True,
                                capture_output=True, text=True)
        rows = [line.split() for line in result.stdout.splitlines()[1:] if line.strip()]
        devices = [(r[0], r[1]) for r in rows if len(r) >= 2]
        if serial:
            require((serial, 'device') in devices or (serial, 'recovery') in devices,
                    'selected device is absent, offline or unauthorized')
        else:
            require(len(devices) == 1 and devices[0][1] in ('device', 'recovery'),
                    'connect exactly one authorized device, or use --serial')
            serial = devices[0][0]
        require(re.fullmatch(r'[A-Za-z0-9_.:-]+', serial), 'unsupported ADB serial')
        self.serial = serial

    def run(self, *args, **kwargs):
        return subprocess.run([self.executable, '-s', self.serial, *args],
                              check=True, **kwargs)

    def shell(self, command):
        return self.run('shell', command, capture_output=True, text=True).stdout.strip()

    def read(self, path, sector, lba, count):
        result = self.run('exec-out',
                          f'dd if={shlex.quote(path)} bs={sector} skip={lba} '
                          f'count={count} 2>/dev/null', capture_output=True)
        require(len(result.stdout) == sector * count, f'short read from {path}')
        return result.stdout

    def push(self, local, remote):
        self.run('push', str(local), remote, stdout=subprocess.DEVNULL)


def block_path(value):
    require(re.fullmatch(r'/dev/block/[A-Za-z0-9_-]+', value),
            'unsupported block-device path')
    return value


def identity(adb):
    require(adb.shell('id -u') == '0', 'ADB must already run as root in recovery')
    twrp = adb.shell('getprop ro.twrp.version')
    require(twrp and adb.shell('getprop sys.boot_completed') != '1',
            'boot a compatible TWRP recovery first')
    serial = adb.shell('getprop ro.serialno') or adb.shell('getprop ro.boot.serialno')
    require(serial, 'recovery did not report a hardware serial')
    raw = block_path(adb.shell('readlink -f /dev/block/by-name/unixnu'))
    node = Path(raw).name
    sys_path = adb.shell(f'readlink -f /sys/class/block/{node}')
    parent = Path(sys_path).parent.name
    require(re.fullmatch(r'[A-Za-z0-9_-]+', parent), 'cannot discover parent disk')
    disk = block_path('/dev/block/' + parent)
    index = int(adb.shell(f'cat /sys/class/block/{node}/partition'))
    sector = int(adb.shell(f'blockdev --getss {disk}'))
    total_bytes = int(adb.shell(f'blockdev --getsize64 {disk}'))
    require(sector == 4096 and total_bytes > 0 and total_bytes % sector == 0,
            'unsupported disk geometry (sheng requires 4096-byte logical sectors)')
    return dict(adb_serial=adb.serial, hardware_serial=serial,
                model=adb.shell('getprop ro.product.model'),
                device=adb.shell('getprop ro.product.device'),
                kernel=adb.shell('uname -r'), machine=adb.shell('uname -m'),
                twrp=twrp, raw=raw, disk=disk, index=index, sector=sector,
                total_bytes=total_bytes)


def snapshot(adb, info):
    return read_gpt(lambda lba, count: adb.read(info['disk'], info['sector'], lba, count),
                    info['sector'], info['total_bytes'] // info['sector'])


def show(info, gpt):
    if info:
        print(f"Device: {info['model']} ({info['device']}), ADB {info['adb_serial']}")
        print(f"TWRP: {info['twrp']}; kernel: {info['kernel']}; "
              f"architecture: {info['machine']}")
        print(f"Disk: {info['disk']}; logical sector: {info['sector']} bytes")
    print('Index  Name                        First LBA       Last LBA        GiB')
    for e in sorted(gpt.entries, key=lambda e: e['index']):
        gib = (e['end'] - e['start'] + 1) * gpt.sector / GIB
        print(f"{e['index']:5}  {e['name']:24} {e['start']:13} {e['end']:14} {gib:10.3f}")


def write_bundle(output, gpt, primary, backup, plan):
    output = Path(output).resolve()
    output.mkdir(parents=True, exist_ok=False)
    try:
        os.chmod(output, 0o700)
    except OSError:
        pass  # Windows: ACLs differ; the directory is still freshly created.
    for name, data in (('gpt-primary.before', gpt.primary),
                       ('gpt-backup.before', gpt.backup),
                       ('gpt-primary.after', primary),
                       ('gpt-backup.after', backup)):
        (output / name).write_bytes(data)
    (output / 'plan.json').write_text(json.dumps(plan, indent=2) + '\n',
                                      encoding='utf-8', newline='\n')
    files = sorted(p for p in output.iterdir() if p.is_file())
    (output / 'SHA256SUMS').write_text(
        ''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n'
                for p in files), encoding='utf-8', newline='\n')
    return output


def describe(layout):
    print(f"\nPlanned esp: {layout['esp_bytes'] / GIB:.3f} GiB, GPT index "
          f"{layout['esp_index']}, LBA {layout['esp_start']}..{layout['esp_end']}")
    print(f"unixnu: start LBA {layout['unixnu_start']} (unchanged), new end LBA "
          f"{layout['unixnu_end']}, {layout['old_unixnu_bytes'] / GIB:.3f} -> "
          f"{layout['new_unixnu_bytes'] / GIB:.3f} GiB")
    print(f"Alignment gap after esp: {layout['tail_gap_bytes']} bytes")


def prepare(args, info, gpt):
    require(args.output, 'plan/apply requires --output')
    esp_bytes = size_bytes(args.size_gib, 'esp size')
    min_bytes = size_bytes(args.min_unixnu_gib, 'minimum unixnu size')
    primary, backup, layout = gpt.carve_esp(esp_bytes, min_bytes)
    plan = dict(identity=info, layout=layout, sector=gpt.sector,
                total_sectors=gpt.total, offline=info is None)
    output = write_bundle(args.output, gpt, primary, backup, plan)
    describe(layout)
    print(f'Plan bundle and original GPT backup: {output}')
    return primary, backup, layout, output


def apply(adb, args, info, gpt):
    primary, backup, layout, output = prepare(args, info, gpt)
    confirm = f"{adb.serial} esp {args.size_gib}"
    print('\nThis rewrites the primary and backup GPT on the device. unixnu '
          'keeps its start LBA; only its end moves earlier and a new esp '
          'partition appears at its tail. The original GPT is saved in the '
          'bundle above.')
    typed = input(f'Type exactly: {confirm}\n> ')
    require(typed == confirm, 'confirmation did not match; nothing written')
    remote = '/tmp/unixnu-add-esp-' + uuid.uuid4().hex
    adb.shell(f'mkdir -m 700 {remote}')
    adb.push(output / 'gpt-primary.after', remote + '/gpt-primary.after')
    adb.push(output / 'gpt-backup.after', remote + '/gpt-backup.after')
    sector = info['sector']
    backup_lba = gpt.total - 1 - gpt.h['blocks']
    # Backup GPT first, then primary; each write is synced before continuing.
    # No automatic retry: on any failure stop and inspect with the bundle.
    adb.shell(f'dd if={remote}/gpt-backup.after of={info["disk"]} bs={sector} '
              f'seek={backup_lba} conv=notrunc,fsync 2>/dev/null')
    adb.shell(f'dd if={remote}/gpt-primary.after of={info["disk"]} bs={sector} '
              f'seek=0 conv=notrunc,fsync 2>/dev/null')
    current = snapshot(adb, info)
    require(current.primary == primary and current.backup == backup,
            'post-write GPT readback mismatch; do NOT reboot, keep the bundle '
            'and inspect before doing anything else')
    print('GPT readback passed (byte-for-byte). Reboot into recovery so the '
          'kernel re-reads the partition table, then run verify --plan on '
          'this bundle. Do not format esp until verify passes.')


def verify(adb, args, info, gpt):
    require(args.plan, 'verify requires --plan /path/to/plan.json')
    plan = json.loads(Path(args.plan).read_text(encoding='utf-8'))
    saved = plan['identity']
    require(saved and all(info[k] == saved[k] for k in
                          ('hardware_serial', 'disk', 'sector', 'total_bytes')),
            'device does not match the saved plan')
    root = Path(args.plan).resolve().parent
    require(gpt.primary == (root / 'gpt-primary.after').read_bytes() and
            gpt.backup == (root / 'gpt-backup.after').read_bytes(),
            'GPT differs from the completed plan')
    layout = plan['layout']
    for name, start, size in (('unixnu', layout['unixnu_start'],
                               layout['new_unixnu_bytes']),
                              ('esp', layout['esp_start'], layout['esp_bytes'])):
        path = block_path(adb.shell(f'readlink -f /dev/block/by-name/{name}'))
        node = Path(path).name
        require(int(adb.shell(f'blockdev --getsize64 {path}')) == size and
                int(adb.shell(f'cat /sys/class/block/{node}/start')) * 512 ==
                start * info['sector'],
                f'kernel view of {name} is stale or incorrect; reboot into recovery')
        sys_path = adb.shell(f'readlink -f /sys/class/block/{node}')
        require(Path(sys_path).parent.name == Path(info['disk']).name,
                f'{name} is on another disk')
        print(f'{name}: {path}, {size / GIB:.3f} GiB, start LBA {start}')
    print('PASS: GPT copies and kernel partition ranges match the plan. '
          'esp is not formatted yet; format it FAT32 only as the next step.')


def offline_gpt(args):
    require(args.gpt_primary and args.gpt_backup and args.total_sectors,
            'offline mode requires --gpt-primary, --gpt-backup and --total-sectors')
    require(args.sector == 4096, 'offline mode requires --sector 4096 (sheng geometry)')
    return GPT(Path(args.gpt_primary).read_bytes(),
               Path(args.gpt_backup).read_bytes(),
               args.sector, args.total_sectors)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('inspect', 'plan', 'apply', 'verify'))
    parser.add_argument('--adb', default='adb',
                        help='ADB executable, including adb.exe on Windows')
    parser.add_argument('--serial', help='required when multiple ADB devices are connected')
    parser.add_argument('--size-gib', default='2',
                        help='new esp capacity in GiB, 0.5-8, whole MiB (default 2)')
    parser.add_argument('--min-unixnu-gib', default='839',
                        help='refuse if unixnu would drop below this GiB '
                             '(default 839 = 821 seed + 18 overhead)')
    parser.add_argument('--output', help='new directory for plan, GPT backup and bundle')
    parser.add_argument('--plan', help='plan.json from a completed apply, for verify')
    parser.add_argument('--gpt-primary', help='offline: saved primary GPT region file')
    parser.add_argument('--gpt-backup', help='offline: saved backup GPT region file')
    parser.add_argument('--sector', type=int, default=4096,
                        help='offline: logical sector size (only 4096 supported)')
    parser.add_argument('--total-sectors', type=int,
                        help='offline: total logical sectors on the disk')
    args = parser.parse_args()
    try:
        if args.gpt_primary or args.gpt_backup or args.total_sectors:
            require(args.command in ('inspect', 'plan'),
                    'offline mode supports inspect/plan only; apply needs the device')
            gpt = offline_gpt(args)
            show(None, gpt)
            if args.command == 'plan':
                prepare(args, None, gpt)
                print('Offline plan only. No device was touched.')
            return 0
        adb = ADB(args.adb, args.serial)
        info = identity(adb)
        gpt = snapshot(adb, info)
        show(info, gpt)
        if args.command == 'plan':
            prepare(args, info, gpt)
            print('Plan only. No partition-table writes performed.')
        elif args.command == 'apply':
            apply(adb, args, info, gpt)
        elif args.command == 'verify':
            verify(adb, args, info, gpt)
    except (ValueError, OSError, subprocess.CalledProcessError, EOFError,
            KeyError) as exc:
        print(f'STOP: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
