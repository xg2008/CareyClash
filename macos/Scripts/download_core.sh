#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="${1:-$ROOT_DIR/Core}"
mkdir -p "$CORE_DIR"

ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
    MIHOMO_ARCH="darwin-arm64"
else
    MIHOMO_ARCH="darwin-amd64-compatible"
fi

TARGET_BIN="$CORE_DIR/mihomo"
GEOIP_METADB="$CORE_DIR/geoip.metadb"
COUNTRY_MMDB="$CORE_DIR/Country.mmdb"

if [ ! -x "$TARGET_BIN" ]; then
    echo "[CareyClash-Mac] Fetching latest MetaCubeX/mihomo ($MIHOMO_ARCH)..."
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT

    RELEASE_JSON="$(curl -fsSL -H "User-Agent: CareyClash-Mac" --connect-timeout 15 --max-time 30 \
        "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest")"

    DOWNLOAD_URL="$(python3 -c '
import json, re, sys
data = json.load(sys.stdin)
arch = sys.argv[1]
assets = data.get("assets", [])
patterns = [
    rf"^mihomo-{re.escape(arch)}-v.*\.gz$",
    rf"^mihomo-darwin-amd64-v.*\.gz$" if "amd64" in arch else rf"^mihomo-{re.escape(arch)}.*\.gz$",
]
for pat in patterns:
    for a in assets:
        name = a.get("name", "")
        if re.match(pat, name) and "go120" not in name and "alpha" not in name:
            print(a.get("browser_download_url", ""))
            sys.exit(0)
sys.exit(1)
' "$MIHOMO_ARCH" <<< "$RELEASE_JSON")"

    if [ -z "$DOWNLOAD_URL" ]; then
        echo "[ERROR] Could not find matching mihomo asset for $MIHOMO_ARCH" >&2
        exit 1
    fi

    echo "[CareyClash-Mac] Downloading $DOWNLOAD_URL ..."
    curl -fL --connect-timeout 20 --max-time 180 "$DOWNLOAD_URL" -o "$TMP_DIR/mihomo.gz"
    gunzip -c "$TMP_DIR/mihomo.gz" > "$TARGET_BIN"
    chmod +x "$TARGET_BIN"
    echo "[OK] Installed mihomo binary: $TARGET_BIN"
else
    echo "[OK] Mihomo binary already present: $TARGET_BIN"
fi

if [ ! -s "$GEOIP_METADB" ]; then
    echo "[CareyClash-Mac] Downloading offline geoip.metadb..."
    curl -fL --connect-timeout 15 --max-time 90 \
        "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb" \
        -o "$GEOIP_METADB" || echo "[WARN] geoip.metadb download failed (will retry on core start)"
fi

if [ ! -s "$COUNTRY_MMDB" ]; then
    echo "[CareyClash-Mac] Downloading offline Country.mmdb..."
    curl -fL --connect-timeout 15 --max-time 90 \
        "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb" \
        -o "$COUNTRY_MMDB" || echo "[WARN] Country.mmdb download failed (will retry on core start)"
fi

ls -lh "$CORE_DIR"
