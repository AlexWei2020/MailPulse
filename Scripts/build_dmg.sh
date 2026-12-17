#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

echo "==> [1/6] Generating MailPulse.xcodeproj..."
python3 Scripts/generate_xcodeproj.py

echo "==> [2/6] Building Release MailPulse.app (ad-hoc signing)..."
rm -rf build/DerivedData
xcodebuild \
  -project MailPulse.xcodeproj \
  -scheme MailPulse \
  -configuration Release \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  build

BUILT_APP="$ROOT_DIR/build/DerivedData/Build/Products/Release/MailPulse.app"
if [[ ! -d "$BUILT_APP" ]]; then
  echo "ERROR: Built app not found at $BUILT_APP" >&2
  exit 1
fi

echo "==> [3/6] Staging dist/MailPulse.app..."
mkdir -p "$ROOT_DIR/dist"
rm -rf "$ROOT_DIR/dist/MailPulse.app"
ditto "$BUILT_APP" "$ROOT_DIR/dist/MailPulse.app"

mkdir -p "$ROOT_DIR/dist/MailPulse.app/Contents/Resources"
cp -f "$ROOT_DIR/Assets/AppIcon.icns" "$ROOT_DIR/dist/MailPulse.app/Contents/Resources/AppIcon.icns"

echo "==> [4/6] Ad-hoc signing MailPulseWidget.appex and MailPulse.app..."
WIDGET_APPEX="$ROOT_DIR/dist/MailPulse.app/Contents/PlugIns/MailPulseWidget.appex"
if [[ -d "$WIDGET_APPEX" ]]; then
  codesign --force --sign - --entitlements "$ROOT_DIR/Widget/MailPulseWidget.entitlements" --timestamp=none "$WIDGET_APPEX"
fi
codesign --force --sign - --entitlements "$ROOT_DIR/App/MailPulse.entitlements" --timestamp=none "$ROOT_DIR/dist/MailPulse.app"
codesign --verify --deep --strict --verbose=2 "$ROOT_DIR/dist/MailPulse.app"

echo "==> [5/6] Staging DMG contents..."
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/App/Info.plist")"
DMG_STAGING="$ROOT_DIR/build/dmg_staging"
RAW_DMG="$ROOT_DIR/build/MailPulse-temp.dmg"
FINAL_DMG="$ROOT_DIR/dist/MailPulse-${APP_VERSION}.dmg"

rm -rf "$DMG_STAGING" "$RAW_DMG" "$FINAL_DMG"
mkdir -p "$DMG_STAGING/.background"
ditto "$ROOT_DIR/dist/MailPulse.app" "$DMG_STAGING/MailPulse.app"
ln -s /Applications "$DMG_STAGING/Applications"
cp -f "$ROOT_DIR/Assets/dmg_background.png" "$DMG_STAGING/.background/dmg_background.png"

hdiutil create \
  -volname "MailPulse" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDRW \
  "$RAW_DMG"

echo "==> [6/6] Styling DMG Finder layout and compressing..."
ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RAW_DMG")"
MOUNT_POINT="$(echo "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
DISK_DEV="$(echo "$ATTACH_OUTPUT" | awk '{print $1; exit}')"

if [[ -n "${MOUNT_POINT:-}" && -d "$MOUNT_POINT" ]]; then
  VOL_NAME="$(basename "$MOUNT_POINT")"
  python3 - "$VOL_NAME" <<'PYEOF' || echo "Note: Finder AppleScript styling skipped; DMG content remains intact."
import subprocess, sys
vol_name = sys.argv[1]
script = f'''
tell application "Finder"
  tell disk "{vol_name}"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {{160, 120, 820, 540}}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set background picture of viewOptions to file ".background:dmg_background.png"
    set position of item "MailPulse.app" of container window to {{170, 210}}
    set position of item "Applications" of container window to {{490, 210}}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
'''
try:
    subprocess.run(["osascript", "-e", script], check=True, timeout=10)
except Exception as exc:
    print(f"Finder styling skipped ({exc}); DMG content remains intact.")
PYEOF
  sync
  hdiutil detach "$MOUNT_POINT" -quiet || hdiutil detach "$DISK_DEV" -force -quiet || true
fi

hdiutil convert "$RAW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG"
rm -rf "$DMG_STAGING" "$RAW_DMG"

echo "==> Done! Output artifacts:"
ls -lh "$ROOT_DIR/dist/MailPulse.app" "$FINAL_DMG"
