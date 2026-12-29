#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DIR="${ROOT_DIR}/Release"
APP_NAME="CareyClash.app"
APP_BUNDLE="${RELEASE_DIR}/${APP_NAME}"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RES_DIR="${CONTENTS}/Resources"

echo "[1/5] Ensuring Mihomo macOS binary & offline GeoIP assets..."
bash "${ROOT_DIR}/Scripts/download_core.sh" "${ROOT_DIR}/Core"

echo "[2/5] Compiling CareyClash (Swift release, zero Xcode required)..."
cd "$ROOT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
if [ ! -x "${BIN_DIR}/CareyClash" ] || [ ! -x "${BIN_DIR}/CareyClashDaemon" ] || [ ! -x "${BIN_DIR}/careyclash-cli" ]; then
    echo "[ERROR] Expected release binaries missing in ${BIN_DIR}" >&2
    exit 1
fi

echo "[3/5] Generating macOS AppIcon.icns from careyclash_logo.png..."
TMP_ICONDIR="$(mktemp -d)"
LOGO_PNG="${ROOT_DIR}/Assets/careyclash_logo.png"
if [ -f "$LOGO_PNG" ]; then
    sips -s format png -z 16 16     "$LOGO_PNG" --out "${TMP_ICONDIR}/16.png"   >/dev/null
    sips -s format png -z 32 32     "$LOGO_PNG" --out "${TMP_ICONDIR}/32.png"   >/dev/null
    sips -s format png -z 64 64     "$LOGO_PNG" --out "${TMP_ICONDIR}/64.png"   >/dev/null
    sips -s format png -z 128 128   "$LOGO_PNG" --out "${TMP_ICONDIR}/128.png"  >/dev/null
    sips -s format png -z 256 256   "$LOGO_PNG" --out "${TMP_ICONDIR}/256.png"  >/dev/null
    sips -s format png -z 512 512   "$LOGO_PNG" --out "${TMP_ICONDIR}/512.png"  >/dev/null
    sips -s format png -z 1024 1024 "$LOGO_PNG" --out "${TMP_ICONDIR}/1024.png" >/dev/null
    python3 - "$TMP_ICONDIR" "${RELEASE_DIR}/AppIcon.icns" <<'PY'
import os, struct, sys
src_dir, out_path = sys.argv[1], sys.argv[2]
mapping = [
    (b"icp4", "16.png"),
    (b"icp5", "32.png"),
    (b"icp6", "64.png"),
    (b"ic07", "128.png"),
    (b"ic08", "256.png"),
    (b"ic09", "512.png"),
    (b"ic10", "1024.png"),
]
chunks = []
for ostype, fname in mapping:
    data = open(os.path.join(src_dir, fname), "rb").read()
    chunks.append(ostype + struct.pack(">I", len(data) + 8) + data)
body = b"".join(chunks)
os.makedirs(os.path.dirname(out_path), exist_ok=True)
with open(out_path, "wb") as f:
    f.write(b"icns" + struct.pack(">I", len(body) + 8) + body)
PY
fi
rm -rf "$TMP_ICONDIR"

echo "[4/5] Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "${RES_DIR}/Core" "${RES_DIR}/Scripts" "${RES_DIR}/Assets"

cp -f "${BIN_DIR}/CareyClash" "${MACOS_DIR}/CareyClash"
cp -f "${BIN_DIR}/CareyClashDaemon" "${MACOS_DIR}/CareyClashDaemon"
cp -f "${BIN_DIR}/careyclash-cli" "${MACOS_DIR}/careyclash-cli"
chmod +x "${MACOS_DIR}/CareyClash" "${MACOS_DIR}/CareyClashDaemon" "${MACOS_DIR}/careyclash-cli"

cp -f "${ROOT_DIR}/Core/mihomo" "${RES_DIR}/Core/mihomo"
chmod +x "${RES_DIR}/Core/mihomo"
[ -f "${ROOT_DIR}/Core/geoip.metadb" ] && cp -f "${ROOT_DIR}/Core/geoip.metadb" "${RES_DIR}/Core/geoip.metadb"
[ -f "${ROOT_DIR}/Core/Country.mmdb" ] && cp -f "${ROOT_DIR}/Core/Country.mmdb" "${RES_DIR}/Core/Country.mmdb"

for s in install_daemon.sh disable_browser_doh.sh disable_ipv6.sh killswitch_pf.sh optimize_network.sh download_core.sh; do
    cp -f "${ROOT_DIR}/Scripts/${s}" "${RES_DIR}/Scripts/${s}"
    chmod +x "${RES_DIR}/Scripts/${s}"
done

cp -f "$LOGO_PNG" "${RES_DIR}/Assets/careyclash_logo.png"
[ -f "${RELEASE_DIR}/AppIcon.icns" ] && mv -f "${RELEASE_DIR}/AppIcon.icns" "${RES_DIR}/AppIcon.icns"

cat > "${CONTENTS}/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>CareyClash</string>
    <key>CFBundleExecutable</key>
    <string>CareyClash</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.careyclash.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CareyClash</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.06</string>
    <key>CFBundleVersion</key>
    <string>106</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

echo "[5/5] Ad-hoc signing ${APP_BUNDLE}..."
# Remove Swift debug records containing absolute build paths before signing.
for executable in "$MACOS_DIR/CareyClash" "$MACOS_DIR/CareyClashDaemon" "$MACOS_DIR/careyclash-cli"; do
    codesign --remove-signature "$executable"
    strip -S "$executable"
    codesign --force --sign - "$executable"
done
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "[OK] Built macOS app bundle: ${APP_BUNDLE}"
du -sh "$APP_BUNDLE"
