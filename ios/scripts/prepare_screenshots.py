#!/usr/bin/env python3
"""Build, seed and capture an isolated simulator, never a signed-in library."""
import argparse
import json
import pathlib
import shutil
import subprocess

IOS = pathlib.Path(__file__).resolve().parents[1]
OUTPUT = IOS / '.release'
BUNDLE = 'site.wuminglib.mylibrary'
CAPTURE_NAMES = {'01-library', '02-book-detail', '03-filter-sort', '04-settings', '05-backup', '06-email-login'}
DEVICE_TYPES = {
    'medium': 'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro',
    'large': 'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max',
}


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def copy_captures(attachments, size):
    names = CAPTURE_NAMES
    captured = {}
    for test in json.loads((attachments / 'manifest.json').read_text()):
        for item in test['attachments']:
            for name in names:
                if item['suggestedHumanReadableName'].startswith(name + '_') and not item['isAssociatedWithFailure']:
                    captured[name] = attachments / item['exportedFileName']
    if captured.keys() != names:
        raise RuntimeError('The capture did not produce all six PNGs. Inspect screenshots-test.log.')
    target = IOS / 'release/screenshots'
    if size == 'large':
        target = target / 'large-display'
    target.mkdir(parents=True, exist_ok=True)
    for name, source in captured.items():
        shutil.copy2(source, target / (name + '.png'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', help='Reuse only a simulator created by this script.')
    parser.add_argument('--size', choices=DEVICE_TYPES, default='medium',
                        help='Capture the required medium display (default) or optional large display.')
    args = parser.parse_args()
    OUTPUT.mkdir(exist_ok=True)
    if args.device:
        inventory = json.loads(run('xcrun', 'simctl', 'list', 'devices', 'available', '-j'))
        device = next((d for devices in inventory['devices'].values() for d in devices
                       if d['udid'] == args.device), None)
        if not device or not device['name'].startswith('书隅 App Store 截图'):
            parser.error('Refusing to seed a simulator outside the App Store capture group.')
        if device.get('deviceTypeIdentifier') != DEVICE_TYPES[args.size]:
            parser.error('The capture simulator does not match the requested display size.')
        device_id = args.device
    else:
        device_id = run('xcrun', 'simctl', 'create', '书隅 App Store 截图',
                        DEVICE_TYPES[args.size],
                        'com.apple.CoreSimulator.SimRuntime.iOS-27-0')
    (OUTPUT / 'screenshot-device.txt').write_text(device_id + '\n')
    subprocess.run(['xcrun', 'simctl', 'boot', device_id], capture_output=True)
    run('xcrun', 'simctl', 'bootstatus', device_id, '-b')
    run('xcrun', 'simctl', 'status_bar', device_id, 'override', '--time', '9:41',
        '--dataNetwork', 'wifi', '--wifiMode', 'active', '--wifiBars', '3',
        '--batteryState', 'charged', '--batteryLevel', '100')
    run('xcrun', 'simctl', 'ui', device_id, 'appearance', 'light')
    run('xcodegen', 'generate', '--spec', str(IOS / 'project.yml'))
    common = ['xcodebuild', '-project', str(IOS / 'MyLibrary.xcodeproj'), '-scheme', 'MyLibrary',
              '-destination', f'platform=iOS Simulator,id={device_id}',
              '-derivedDataPath', str(OUTPUT / 'DerivedData'), 'CODE_SIGNING_ALLOWED=NO',
              '-parallel-testing-enabled', 'NO']
    with (OUTPUT / 'screenshots-build.log').open('w') as log:
        subprocess.run(common + ['build-for-testing'], stdout=log, stderr=subprocess.STDOUT, check=True)
    app = OUTPUT / 'DerivedData/Build/Products/Debug-iphonesimulator/MyLibrary.app'
    run('xcrun', 'simctl', 'install', device_id, str(app))
    container = pathlib.Path(run('xcrun', 'simctl', 'get_app_container', device_id, BUNDLE, 'data'))
    preferences = container / 'Library/Preferences' / f'{BUNDLE}.plist'
    # A reused capture device must still be a guest device.
    if preferences.exists():
        import plistlib
        if plistlib.loads(preferences.read_bytes()).get('librarySyncAccount'):
            parser.error('Refusing to overwrite a simulator with a signed-in account.')
    data = container / 'Library/Application Support/LibraryData'
    data.mkdir(parents=True, exist_ok=True)
    guest = data / 'local.json'
    if guest.exists():
        shutil.copy2(guest, OUTPUT / 'screenshot-guest-before.json')
    guest.write_text((IOS / 'release/screenshot-library.json').read_text())
    result = OUTPUT / 'StoreScreenshots.xcresult'
    if result.exists():
        shutil.rmtree(result)
    with (OUTPUT / 'screenshots-test.log').open('w') as log:
        subprocess.run(common + ['test-without-building',
                                '-only-testing:MyLibraryTests/AccountLoginMethodTests',
                                '-only-testing:MyLibraryUITests/StoreScreenshotTests/testCaptureStoreScreens',
                                '-only-testing:MyLibraryUITests/StoreScreenshotTests/testAccountLoginRedesign',
                                '-resultBundlePath', str(result)], stdout=log, stderr=subprocess.STDOUT, check=True)
    attachments = OUTPUT / 'screenshot-attachments'
    if attachments.exists():
        shutil.rmtree(attachments)
    run('xcrun', 'xcresulttool', 'export', 'attachments', '--path', str(result), '--output-path', str(attachments))
    copy_captures(attachments, args.size)
    print(f'Device: {device_id}\nAttachments: {attachments}')


if __name__ == '__main__':
    main()
