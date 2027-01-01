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
    boot = (device / 'scripts/sheng-first-boot.sh').read_text()
    setup = (device / 'scripts/macos-first-setup.sh').read_text()
    plist = (device / 'scripts/org.unixnu.sheng.firstboot.plist').read_text()
    plist = plist.replace('__HOME__/sheng-tools/sheng-first-boot.sh',
                          '__HOME__/Library/Application Support/ShengFirstBoot/sheng-first-boot.sh')
    # Retry every 5 min until marker written (esp may mount late).
    plist = plist.replace('<key>RunAtLoad</key><true/>',
                          '<key>RunAtLoad</key><true/><key>StartInterval</key><integer>300</integer>')
    zip_b64 = base64.b64encode(zip_path.read_bytes()).decode()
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
    print('SHENG seed: embedded tools zip', len({zip_b64!r}), 'b64 chars + zh/keyboard defaults')
'''
    core.write_text(s.replace(ANCHOR, inject, 1))
    print('injected sheng first-boot v2 (embedded tools) into seed home')
if __name__ == '__main__':
    main()
