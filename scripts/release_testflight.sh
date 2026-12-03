#!/bin/sh
# Milestone release: archive the app and upload straight to TestFlight using
# the App Store Connect API key (same key deploy_device.sh signs with).
#
#   sh scripts/release_testflight.sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE="$ROOT/build/PocketCode.xcarchive"
EXPORT="$ROOT/build/export"
KEY="$HOME/Documents/asc/AuthKey_GVZDT8847H.p8"
KEY_ID="GVZDT8847H"
ISSUER="b6bea48d-90ff-47b4-9c5a-6099aed75e83"

echo "==> xcodegen"
(cd "$ROOT" && xcodegen generate > /dev/null)

echo "==> archiving (Release)"
xcodebuild archive \
    -project "$ROOT/PocketCode.xcodeproj" -scheme PocketCode -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER" \
    | grep -E "ARCHIVE (SUCCEEDED|FAILED)|error:" || true
[ -d "$ARCHIVE" ] || { echo "archive missing"; exit 1; }

cat > "$ROOT/build/exportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
</dict></plist>
PLIST

echo "==> exporting + uploading to TestFlight"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
    -exportOptionsPlist "$ROOT/build/exportOptions.plist" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER" \
    | grep -E "EXPORT (SUCCEEDED|FAILED)|Upload|error:" || true

# Preserve this build's dSYMs for crash symbolication (lesson learned).
BUILD_NUM=$(grep -m1 'CURRENT_PROJECT_VERSION:' "$ROOT/project.yml" | sed 's/[^0-9]//g')
DSYM_DIR="$HOME/Documents/pocode-dsyms/$BUILD_NUM"
mkdir -p "$DSYM_DIR"
cp -R "$ARCHIVE/dSYMs/." "$DSYM_DIR/" 2>/dev/null && echo "dSYMs -> $DSYM_DIR"
echo "OK (build $BUILD_NUM)"
