#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVELOPMENT_TEAM:?Set the Apple Developer Team ID}"
: "${APP_STORE_ID:?Set the numeric Apple ID from App Store Connect}"
[[ "$DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo 'Invalid Team ID' >&2; exit 1; }
[[ "$APP_STORE_ID" =~ ^[0-9]+$ ]] || { echo 'APP_STORE_ID must be numeric' >&2; exit 1; }
mkdir -p .release
xcodegen generate
xcodebuild -project MyLibrary.xcodeproj -scheme MyLibrary -configuration Release \
  -destination 'generic/platform=iOS' -archivePath .release/MyLibrary.xcarchive \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" APP_STORE_ID="$APP_STORE_ID" \
  -allowProvisioningUpdates archive
# Export locally. This script does not upload or submit the app for review.
python3 - <<'PY'
import os, plistlib
from pathlib import Path
options = {'method': 'app-store-connect', 'destination': 'export',
           'teamID': os.environ['DEVELOPMENT_TEAM'], 'signingStyle': 'automatic',
           'uploadSymbols': True, 'manageAppVersionAndBuildNumber': False}
Path('.release/ExportOptions.plist').write_bytes(plistlib.dumps(options))
PY
xcodebuild -exportArchive -archivePath .release/MyLibrary.xcarchive \
  -exportOptionsPlist .release/ExportOptions.plist -exportPath .release/export \
  -allowProvisioningUpdates
printf '%s\n' 'Archive: ios/.release/MyLibrary.xcarchive' 'IPA: ios/.release/export/'
