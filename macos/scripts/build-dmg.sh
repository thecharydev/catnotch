#!/bin/bash
# Packages an .app bundle into a styled CatNotch.dmg installer.
# Usage: build-dmg.sh <app-path> <output-dmg-path> [volname]
set -euo pipefail

APP="${1:?usage: build-dmg.sh <app-path> <output-dmg-path> [volname]}"
OUT_DMG="${2:?usage: build-dmg.sh <app-path> <output-dmg-path> [volname]}"
VOLNAME="${3:-CatNotch}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DMG_ASSETS="$(cd "$SCRIPT_DIR/../packaging/dmg" && pwd)"

STAGE=$(mktemp -d)
RW_DMG=$(mktemp -u /tmp/catnotch-rw.XXXXXX.dmg)
MOUNT_DIR=""

cleanup() {
  if [ -n "$MOUNT_DIR" ] && mount | grep -q "on $MOUNT_DIR "; then
    hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
  fi
  rm -rf "$STAGE" "$RW_DMG" >/dev/null 2>&1 || true
}
trap cleanup EXIT

cp -R "$APP" "$STAGE/CatNotch.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$STAGE/.background"
cp "$DMG_ASSETS/background.tiff" "$STAGE/.background/background.tiff"

if [ -f "$DMG_ASSETS/VolumeIcon.icns" ]; then
  cp "$DMG_ASSETS/VolumeIcon.icns" "$STAGE/.VolumeIcon.icns"
fi

# Create a read-write HFS+ image with room for .DS_Store and Finder metadata.
APP_MB=$(du -sm "$STAGE" | awk '{print $1}')
SIZE_MB=$((APP_MB + 20))
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE_MB}m" -ov "$RW_DMG" >/dev/null

MOUNT_DIR=$(hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen | awk -F'\t' '/\/Volumes\// {print $NF; exit}')
VOL_DISK="$(basename "$MOUNT_DIR")"

# Mark the volume as having a custom icon (kHasCustomIcon = 0x0400 in com.apple.FinderInfo).
if [ -f "$MOUNT_DIR/.VolumeIcon.icns" ]; then
  xattr -wx com.apple.FinderInfo \
    "0000000000000000040000000000000000000000000000000000000000000000" \
    "$MOUNT_DIR"
fi

python3 "$SCRIPT_DIR/write_ds_store.py" \
  --mount "$MOUNT_DIR" \
  --app-name "CatNotch.app" \
  --background "$MOUNT_DIR/.background/background.tiff"

# When Finder is available on interactive macOS, let Finder write its native backgroundImageAlias.
if pgrep -x Finder >/dev/null 2>&1; then
  osascript >/dev/null 2>&1 <<EOF || true
tell application "Finder"
  tell disk "$VOL_DISK"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {240, 260, 900, 608}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 104
    set text size of viewOptions to 13
    set background picture of viewOptions to (POSIX file "$MOUNT_DIR/.background/background.tiff")
    set position of item "CatNotch.app" of container window to {195, 138}
    set position of item "Applications" of container window to {465, 138}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
fi

sync
hdiutil detach "$MOUNT_DIR" >/dev/null

rm -f "$OUT_DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$OUT_DMG" >/dev/null
