#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="${CONTEXTS_APP_NAME:-Contexts}"
APP_PATH="${CONTEXTS_APP_PATH:-dist/${APP_NAME}.app}"
DMG_PATH="${CONTEXTS_DMG_PATH:-dist/${APP_NAME}.dmg}"
VOLUME_NAME="${CONTEXTS_DMG_VOLUME_NAME:-${APP_NAME}}"
SKIP_APP_BUILD="${CONTEXTS_SKIP_APP_BUILD:-0}"
SKIP_FINDER_LAYOUT="${CONTEXTS_DMG_SKIP_FINDER_LAYOUT:-0}"

if [ "$SKIP_APP_BUILD" != "1" ] || [ ! -d "$APP_PATH" ]; then
  CONTEXTS_REGISTER_APP=0 bash scripts/build_app.sh
fi

if [ ! -d "$APP_PATH" ]; then
  echo "App bundle not found: $APP_PATH" >&2
  exit 1
fi

APP_BASENAME="$(basename "$APP_PATH")"
DMG_DIR="$(dirname "$DMG_PATH")"
mkdir -p "$DMG_DIR" build

TMP_DIR="$(pwd)/build/dmg-build-$$"
STAGE_DIR="$TMP_DIR/stage"
ASSETS_DIR="$TMP_DIR/assets"
RW_DMG="$TMP_DIR/rw.dmg"
TMP_DMG="${DMG_DIR}/.$(basename "$DMG_PATH" .dmg).tmp.$$.dmg"
ATTACHED_DEVICE=""

cleanup() {
  if [ -n "$ATTACHED_DEVICE" ]; then
    /usr/bin/hdiutil detach "$ATTACHED_DEVICE" -quiet >/dev/null 2>&1 || \
      /usr/bin/hdiutil detach "$ATTACHED_DEVICE" -force -quiet >/dev/null 2>&1 || true
    ATTACHED_DEVICE=""
  fi
  rm -f "$TMP_DMG"
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# Detach stale mounts backed by the exact target DMG path before creating the volume
while IFS= read -r stale_dev; do
  [ -n "$stale_dev" ] || continue
  /usr/bin/hdiutil detach "$stale_dev" -quiet >/dev/null 2>&1 || \
    /usr/bin/hdiutil detach "$stale_dev" -force -quiet >/dev/null 2>&1 || true
done < <(python3 - "$DMG_PATH" <<'PY'
import os, plistlib, subprocess, sys
target = os.path.realpath(sys.argv[1])
info_xml = subprocess.check_output(["/usr/bin/hdiutil", "info", "-plist"])
for img in plistlib.loads(info_xml).get("images", []):
    raw_path = img.get("image-path", "")
    if not raw_path:
        continue
    if os.path.realpath(raw_path) == target:
        for ent in img.get("system-entities", []):
            if ent.get("mount-point") and ent.get("dev-entry"):
                print(ent["dev-entry"])
                break
PY
)

if [ -e "/Volumes/$VOLUME_NAME" ]; then
  echo "An unrelated volume is already mounted at /Volumes/$VOLUME_NAME; eject it first." >&2
  exit 1
fi

mkdir -p "$STAGE_DIR/.background" "$ASSETS_DIR"

swift scripts/render_dmg_assets.swift --out "$ASSETS_DIR"
/usr/bin/tiffutil -cathidpicheck \
  "$ASSETS_DIR/background@1x.png" \
  "$ASSETS_DIR/background@2x.png" \
  -out "$STAGE_DIR/.background/background.tiff"

/usr/bin/ditto "$APP_PATH" "$STAGE_DIR/$APP_BASENAME"
ln -s /Applications "$STAGE_DIR/Applications"

GUIDE_NAME="指南 Guide.html"
cp "$ASSETS_DIR/guide.html" "$STAGE_DIR/$GUIDE_NAME"
swift scripts/render_dmg_assets.swift --apply-icon "$ASSETS_DIR/guide_icon.png" "$STAGE_DIR/$GUIDE_NAME"
/usr/bin/SetFile -a E "$STAGE_DIR/$GUIDE_NAME"

STAGE_KB="$(du -sk "$STAGE_DIR" | awk '{print $1}')"
DMG_SIZE_MB="$(((STAGE_KB + 1023) / 1024 + 16))"

/usr/bin/hdiutil create \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size "${DMG_SIZE_MB}m" \
  -volname "$VOLUME_NAME" \
  -srcfolder "$STAGE_DIR" \
  "$RW_DMG" >/dev/null

ATTACH_PLIST="$TMP_DIR/attach.plist"
/usr/bin/hdiutil attach -readwrite -noverify -noautoopen -plist "$RW_DMG" > "$ATTACH_PLIST"

ATTACHED_DEVICE="$(python3 - "$ATTACH_PLIST" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as fh:
    data = plistlib.load(fh)
for entity in data.get("system-entities", []):
    if entity.get("mount-point"):
        print(entity["dev-entry"])
        break
PY
)"

MOUNT_DIR="$(python3 - "$ATTACH_PLIST" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as fh:
    data = plistlib.load(fh)
for entity in data.get("system-entities", []):
    mp = entity.get("mount-point")
    if mp:
        print(mp)
        break
PY
)"

if [ -z "$ATTACHED_DEVICE" ] || [ -z "$MOUNT_DIR" ] || [ ! -d "$MOUNT_DIR" ]; then
  echo "Failed to attach writable DMG: $RW_DMG" >&2
  exit 1
fi

/usr/bin/SetFile -a E "$MOUNT_DIR/$GUIDE_NAME"

if [ "$SKIP_FINDER_LAYOUT" != "1" ]; then
  read -r -a layout < "$ASSETS_DIR/layout.txt"
  /usr/bin/osascript - "$MOUNT_DIR" "$APP_BASENAME" "$GUIDE_NAME" "${layout[@]}" <<'APPLESCRIPT'
on run argv
  set mountPath to item 1 of argv
  set appName to item 2 of argv
  set guideName to item 3 of argv
  set contentWidth to item 4 of argv as integer
  set contentHeight to item 5 of argv as integer
  set iconSide to item 6 of argv as integer
  set appX to item 7 of argv as integer
  set folderX to item 8 of argv as integer
  set rowY to item 9 of argv as integer
  set guideX to item 10 of argv as integer
  set guideY to item 11 of argv as integer

  set mountAlias to (POSIX file mountPath) as alias
  set bgAlias to (POSIX file (mountPath & "/.background/background.tiff")) as alias

  tell application "Finder"
    set dmgContainer to disk of mountAlias
    open dmgContainer
    delay 0.6
    set dmgWindow to container window of dmgContainer
    set current view of dmgWindow to icon view
    set toolbar visible of dmgWindow to false
    set statusbar visible of dmgWindow to false
    -- The 32 pt title bar affects window bounds only, not icon coordinates.
    set the bounds of dmgWindow to {180, 160, 180 + contentWidth, 160 + contentHeight + 32}
    set viewOptions to the icon view options of dmgWindow
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to iconSide
    set text size of viewOptions to 12
    set background picture of viewOptions to bgAlias
    set position of item appName of dmgContainer to {appX, rowY}
    set position of item "Applications" of dmgContainer to {folderX, rowY}
    set position of item guideName of dmgContainer to {guideX, guideY}
    update dmgContainer without registering applications
    delay 2
    close dmgWindow
  end tell
end run
APPLESCRIPT

  sync
  for _ in 1 2 3 4 5; do
    if [ -s "$MOUNT_DIR/.DS_Store" ]; then
      break
    fi
    sleep 1
    sync
  done
  if [ ! -s "$MOUNT_DIR/.DS_Store" ]; then
    echo "Finder layout did not generate .DS_Store inside $MOUNT_DIR" >&2
    exit 1
  fi
fi

sync
DETACHED=0
for _ in 1 2 3 4 5; do
  if /usr/bin/hdiutil detach "$ATTACHED_DEVICE" >/dev/null 2>&1; then
    DETACHED=1
    ATTACHED_DEVICE=""
    break
  fi
  sleep 1
done
if [ "$DETACHED" != "1" ]; then
  /usr/bin/hdiutil detach "$ATTACHED_DEVICE" -force >/dev/null
  ATTACHED_DEVICE=""
fi

/usr/bin/hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$TMP_DMG" >/dev/null
mv -f "$TMP_DMG" "$DMG_PATH"
/usr/bin/hdiutil verify "$DMG_PATH"

DMG_SIZE_HUMAN="$(du -h "$DMG_PATH" | awk '{print $1}')"
echo "Built verified DMG: $DMG_PATH ($DMG_SIZE_HUMAN)"

# Append both lines to the release notes so clients can reject stale releases
# before downloading and verify the image before installation.
if [ -n "${CONTEXTS_UPDATE_KEY:-}" ]; then
  BUILD_NUMBER="$(/usr/bin/plutil -extract CFBundleVersion raw "$APP_PATH/Contents/Info.plist")"
  [[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid release build number" >&2; exit 1; }
  /usr/bin/xcrun swift scripts/sign_update.swift "$CONTEXTS_UPDATE_KEY" "$DMG_PATH" > "$DMG_PATH.signature"
  printf '<!-- contexts-build:%s -->\n' "$BUILD_NUMBER" >> "$DMG_PATH.signature"
  echo "Append $DMG_PATH.signature to the release notes."
fi
