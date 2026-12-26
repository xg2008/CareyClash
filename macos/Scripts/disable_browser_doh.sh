#!/bin/bash
set -euo pipefail

ACTION="${1:-disable}"
MANAGED_DIR="/Library/Managed Preferences"
DOMAINS=(
    "com.google.Chrome"
    "com.microsoft.edgemac"
    "com.brave.Browser"
    "com.vivaldi.Vivaldi"
)

if [ "$ACTION" = "disable" ]; then
    mkdir -p "$MANAGED_DIR"
    for dom in "${DOMAINS[@]}"; do
        defaults write "${MANAGED_DIR}/${dom}" DnsOverHttpsMode -string "off"
        chmod 644 "${MANAGED_DIR}/${dom}.plist" || true
    done

    # Also apply for current console user defaults so non-MDM Chromium picks it up immediately
    CONSOLE_USER="$(stat -f%Su /dev/console 2>/dev/null || true)"
    if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
        for dom in "${DOMAINS[@]}"; do
            sudo -u "$CONSOLE_USER" defaults write "$dom" DnsOverHttpsMode -string "off" || true
        done
    fi

    # Firefox enterprise policies.json
    if [ -d "/Applications/Firefox.app/Contents/Resources" ]; then
        FF_DIST="/Applications/Firefox.app/Contents/Resources/distribution"
        mkdir -p "$FF_DIST"
        cat > "${FF_DIST}/policies.json" <<'EOF'
{
  "policies": {
    "DNSOverHTTPS": {
      "Enabled": false,
      "Locked": true
    }
  }
}
EOF
        chmod 644 "${FF_DIST}/policies.json" || true
    fi
    echo "[OK] Disabled macOS browser Secure DNS (DoH) via official policies."
else
    for dom in "${DOMAINS[@]}"; do
        defaults delete "${MANAGED_DIR}/${dom}" DnsOverHttpsMode >/dev/null 2>&1 || true
    done
    rm -f "/Applications/Firefox.app/Contents/Resources/distribution/policies.json" || true
    echo "[OK] Restored default macOS browser Secure DNS policies."
fi
