#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DIR="${ROOT_DIR}/Release"
APP_BUNDLE="${RELEASE_DIR}/CareyClash.app"
DMG_NAME="CareyClash_OpenSource_v1.02_macOS_$(uname -m).dmg"
DMG_PATH="${RELEASE_DIR}/${DMG_NAME}"

if [ ! -d "$APP_BUNDLE" ]; then
    bash "${ROOT_DIR}/Scripts/build_app.sh"
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

cp -R "$APP_BUNDLE" "${STAGING}/CareyClash.app"
ln -s /Applications "${STAGING}/Applications"

rm -f "$DMG_PATH"
echo "[CareyClash-Mac] Packaging DMG: ${DMG_PATH}..."
hdiutil create -volname "CareyClash v1.02" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null

echo "[OK] DMG ready: ${DMG_PATH}"
ls -lh "$DMG_PATH"
