#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Inject sheng first-boot LaunchAgent into core macOS Data seed creation.

Patches UniXNU/scripts/make-macos-data-seed.py add_home(): after .skipbuddy,
write bootstrap script + LaunchAgent into the new user's home (Users/ is kept
as real files in the seed). First login after Data initialization then mounts
esp, installs sheng-tools, enables Chinese/keyboard. Strict anchor, idempotent.
"""
import argparse, pathlib, sys
MARKER = "SHENG_FIRST_BOOT_SEED"
ANCHOR = "    (home / '.skipbuddy').touch()\n"
def main():
    ap = argparse.ArgumentParser(); ap.add_argument('--unixnu', required=True); ap.add_argument('--device', required=True)
    a = ap.parse_args()
    core = pathlib.Path(a.unixnu) / 'scripts/make-macos-data-seed.py'
    device = pathlib.Path(a.device)
    boot = (device / 'scripts/sheng-first-boot.sh').read_text()
    plist = (device / 'scripts/org.unixnu.sheng.firstboot.plist').read_text()
    # Bootstrap lives outside ~/sheng-tools so tool install cannot overwrite the running script.
    plist = plist.replace('__HOME__/sheng-tools/sheng-first-boot.sh',
                          '__HOME__/Library/Application Support/ShengFirstBoot/sheng-first-boot.sh')
    s = core.read_text()
    if MARKER in s:
        print('seed first-boot already injected'); return
    if s.count(ANCHOR) != 1:
        sys.exit(f'anchor count {s.count(ANCHOR)} != 1 in {core}; core drifted, refusing')
    inject = ANCHOR + f'''    # {MARKER}: first login auto-installs sheng-tools from esp.
    _fb = home / 'Library' / 'Application Support' / 'ShengFirstBoot'
    _fb.mkdir(parents=True, exist_ok=True)
    (_fb / 'sheng-first-boot.sh').write_text({boot!r})
    (_fb / 'sheng-first-boot.sh').chmod(0o755)
    _la = home / 'Library' / 'LaunchAgents'
    _la.mkdir(parents=True, exist_ok=True)
    (_la / 'org.unixnu.sheng.firstboot.plist').write_text({plist!r}.replace('__HOME__', '/Users/' + name))
'''
    core.write_text(s.replace(ANCHOR, inject, 1))
    print('injected sheng first-boot into seed home')
if __name__ == '__main__':
    main()
