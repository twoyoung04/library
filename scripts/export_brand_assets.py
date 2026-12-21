#!/usr/bin/env python3
"""Export the approved logo and full-bleed mobile icon with macOS sips."""
import base64
import hashlib
import json
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]
MASTER = ROOT / 'assets/branding/shuyu-logo-approved.png'
MOBILE_ICON = ROOT / 'assets/branding/shuyu-app-icon-full-bleed.png'
EXPORTS = {
    'ios/MyLibrary/Assets.xcassets/AppIcon.appiconset/AppIcon.png': 1024,
    'ios/release/app-icon-1024.png': 1024,
    'catalog/static/catalog/logo.png': 256,
    'catalog/static/catalog/apple-touch-icon.png': 180,
    'catalog/static/catalog/favicon.png': 64,
}
MOBILE_EXPORTS = {
    'ios/MyLibrary/Assets.xcassets/AppIcon.appiconset/AppIcon.png',
    'ios/release/app-icon-1024.png',
}


def main():
    for source in (MASTER, MOBILE_ICON):
        if not source.exists():
            raise SystemExit(f'Missing brand asset: {source}')
    manifest = {
        'master': str(MASTER.relative_to(ROOT)),
        'master_sha256': hashlib.sha256(MASTER.read_bytes()).hexdigest(),
        'approved_on': '2026-11-20',
        'mobile_icon': str(MOBILE_ICON.relative_to(ROOT)),
        'mobile_icon_sha256': hashlib.sha256(MOBILE_ICON.read_bytes()).hexdigest(),
        'mobile_icon_updated_on': '2026-11-23',
        'exports': {},
    }
    for relative, size in EXPORTS.items():
        source = MOBILE_ICON if relative in MOBILE_EXPORTS else MASTER
        target = ROOT / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['sips', '-s', 'format', 'png', '-z', str(size), str(size),
                        str(source), '--out', str(target)], check=True, capture_output=True)
        manifest['exports'][relative] = {
            'size': [size, size],
            'source': str(source.relative_to(ROOT)),
            'sha256': hashlib.sha256(target.read_bytes()).hexdigest(),
        }
        print(f'{relative}: {size} x {size}')

    # Keep the old SVG URL compatible without substituting a newly drawn symbol.
    # This is a PNG embedded in SVG, not a claim to a true vector master.
    encoded = base64.b64encode((ROOT / 'catalog/static/catalog/logo.png').read_bytes()).decode()
    (ROOT / 'catalog/static/catalog/logo.svg').write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">\n'
        '  <title>书隅</title>\n'
        f'  <image width="256" height="256" href="data:image/png;base64,{encoded}"/>\n'
        '</svg>\n')
    (ROOT / 'assets/branding/exports.json').write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')


if __name__ == '__main__':
    main()
