#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Inject sheng first-boot agent + tools into core macOS Data seed creation.

Fixes the run-53075863310 failure (Initialize -> English desktop, no tools):
the old design depended on esp/sheng-tools being copied by hand. Now the
tools zip and first-setup script are EMBEDDED in the seed home, and Chinese
+ system keyboard defaults are seeded directly, so first login works even
if esp only has EFI/. Strict anchor, idempotent, fails loudly.
"""
import argparse, base64, pathlib, sys
MARKER = "SHENG_FIRST_BOOT_SEED_V2"
ANCHOR = "    (home / '.skipbuddy').touch()\n"
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--unixnu', required=True); ap.add_argument('--device', required=True)
    ap.add_argument('--tools-zip', required=True, help='built sheng-tools.zip to embed in seed')
    a = ap.parse_args()
    core = pathlib.Path(a.unixnu) / 'scripts/make-macos-data-seed.py'
    device = pathlib.Path(a.device)
    zip_path = pathlib.Path(a.tools_zip)
    if not zip_path.is_file() or zip_path.stat().st_size < 10000:
        sys.exit(f'tools zip missing/small: {zip_path}; refusing seed without tools')
    import zipfile as _zf
    if not _zf.is_zipfile(zip_path):
        sys.exit(f'tools zip corrupt: {zip_path}')
    _names = _zf.ZipFile(zip_path).namelist()
    if sum(1 for n in _names if n.endswith('.app/Contents/Info.plist')) < 8:
        sys.exit('tools zip missing apps (<8); refusing stub seed')
    boot = (device / 'scripts/sheng-first-boot.sh').read_text()
    setup = (device / 'scripts/macos-first-setup.sh').read_text()
    plist = (device / 'scripts/org.unixnu.sheng.firstboot.plist').read_text()
    plist = plist.replace('__HOME__/sheng-tools/sheng-first-boot.sh',
                          '__HOME__/Library/Application Support/ShengFirstBoot/sheng-first-boot.sh')
    # Retry every 5 min until marker written (esp may mount late).
    plist = plist.replace('<key>RunAtLoad</key><true/>',
                          '<key>RunAtLoad</key><true/><key>StartInterval</key><integer>300</integer>')
    if '__HOME__/Library/Application Support/ShengFirstBoot/sheng-first-boot.sh' not in plist:
        sys.exit('firstboot plist path replace missed; refusing seed with dead LaunchAgent')
    zip_b64 = base64.b64encode(zip_path.read_bytes()).decode()
    # Allow the deliberate empty password (account miejianguo, no password).
    # Core macos_account.py rejects empty; relax exactly that check, strict anchor.
    acct = pathlib.Path(a.unixnu) / 'scripts/macos_account.py'
    acct_s = acct.read_text()
    old_check = "    if not separator or not password or '\\0' in password:"
    if old_check in acct_s:
        acct.write_text(acct_s.replace(old_check,
            "    if not separator or '\\0' in password:  # sheng: empty password allowed (miejianguo)", 1))
        print('relaxed core empty-password check for miejianguo account')
    elif 'sheng: empty password allowed' not in acct_s:
        sys.exit('macos_account.py password check anchor not found; core drifted, refusing')
    s = core.read_text()
    if MARKER in s:
        print('seed first-boot v2 already injected'); return
    if s.count(ANCHOR) != 1:
        sys.exit(f'anchor count {s.count(ANCHOR)} != 1 in {core}; core drifted, refusing')
    inject = ANCHOR + f'''    # {MARKER}: embedded tools + defaults, no esp dependency.
    import base64 as _b64, plistlib as _pl
    _fb = home / 'Library' / 'Application Support' / 'ShengFirstBoot'
    _fb.mkdir(parents=True, exist_ok=True)
    (_fb / 'sheng-first-boot.sh').write_text({boot!r})
    (_fb / 'sheng-first-boot.sh').chmod(0o755)
    (_fb / 'macos-first-setup.sh').write_text({setup!r})
    (_fb / 'sheng-tools.zip').write_bytes(_b64.b64decode({zip_b64!r}))
    _la = home / 'Library' / 'LaunchAgents'
    _la.mkdir(parents=True, exist_ok=True)
    (_la / 'org.unixnu.sheng.firstboot.plist').write_text({plist!r}.replace('__HOME__', '/Users/' + name))
    _prefs = home / 'Library' / 'Preferences'
    _prefs.mkdir(parents=True, exist_ok=True)
    (_prefs / '.GlobalPreferences.plist').write_bytes(_pl.dumps({{
        'AppleLanguages': ['zh-Hans-CN', 'en-CN'], 'AppleLocale': 'zh_CN',
        'AppleMeasurementUnits': 'Centimeters', 'AppleMetricUnits': True,
        'AppleTemperatureUnit': 'Celsius'}}))
    (_prefs / 'com.apple.universalaccess.plist').write_bytes(_pl.dumps({{'virtualKeyboardOnOff': True}}))
    # sudo without password prompt (empty-password account; sudo/PAM may
    # reject blank passwords, NOPASSWD makes terminal admin usable).
    _sudoers = home.parents[1] / 'private' / 'etc' / 'sudoers.d'
    _sudoers.mkdir(parents=True, exist_ok=True)
    _sf = _sudoers / name
    _sf.write_text(name + ' ALL=(ALL) NOPASSWD: ALL' + chr(10))
    _sf.chmod(0o440)
    # One-shot root LaunchDaemon: powernap/tcpkeepalive off + displaysleep 5.
    # first-boot runs setup with ENABLE_POWER_SAVE=0 (no sudo), so the pmset
    # defaults never applied; root daemon applies once at first boot, self-deletes.
    _ld = home.parents[1] / 'Library' / 'LaunchDaemons'
    _ld.mkdir(parents=True, exist_ok=True)
    _dp = _ld / 'org.unixnu.sheng.powersave.plist'
    _dp.write_bytes(_pl.dumps({{
        'Label': 'org.unixnu.sheng.powersave', 'RunAtLoad': True,
        'ProgramArguments': ['/bin/sh', '-c',
            '/usr/bin/pmset -a powernap 0; /usr/bin/pmset -a tcpkeepalive 0; '
            '/usr/bin/pmset -a displaysleep 5; '
            '/bin/rm -f /Library/LaunchDaemons/org.unixnu.sheng.powersave.plist']}}))
    _dp.chmod(0o644)
    print('SHENG seed: embedded tools zip', len({zip_b64!r}), 'b64 chars + zh/keyboard defaults + sudo NOPASSWD + powersave daemon')
'''
    core.write_text(s.replace(ANCHOR, inject, 1))
    print('injected sheng first-boot v2 (embedded tools) into seed home')
if __name__ == '__main__':
    main()
