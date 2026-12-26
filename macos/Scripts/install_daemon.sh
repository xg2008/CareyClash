#!/bin/bash
set -euo pipefail

ACTION="${1:-install}"
SRC_DAEMON="${2:-}"
SRC_CORE_DIR="${3:-}"
SRC_DATA_DIR="${4:-}"

PLIST_LABEL="com.careyclash.daemon"
PLIST_PATH="/Library/LaunchDaemons/${PLIST_LABEL}.plist"
SYS_ROOT="/Library/Application Support/CareyClash"
SYS_BIN_DIR="${SYS_ROOT}/bin"
SYS_CORE_DIR="${SYS_ROOT}/core"
SYS_DATA_DIR="${SYS_ROOT}/data"
TARGET_DAEMON="${SYS_BIN_DIR}/CareyClashDaemon"

if [ "$ACTION" = "status" ]; then
    if launchctl list "$PLIST_LABEL" >/dev/null 2>&1; then
        echo "INSTALLED:RUNNING"
    elif [ -f "$PLIST_PATH" ]; then
        echo "INSTALLED:STOPPED"
    else
        echo "NOT_INSTALLED"
    fi
    exit 0
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Must run as root (admin privileges required)." >&2
    exit 1
fi

if [ "$ACTION" = "uninstall" ]; then
    launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || launchctl unload -w "$PLIST_PATH" >/dev/null 2>&1 || true
    rm -f "$PLIST_PATH"
    echo "[OK] Uninstalled $PLIST_LABEL"
    exit 0
fi

if [ "$ACTION" = "restart" ]; then
    launchctl kickstart -k "system/${PLIST_LABEL}" >/dev/null 2>&1 || {
        launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true
        launchctl bootstrap system "$PLIST_PATH"
    }
    echo "[OK] Restarted $PLIST_LABEL"
    exit 0
fi

if [ "$ACTION" = "install" ]; then
    mkdir -p "$SYS_BIN_DIR" "$SYS_CORE_DIR" "$SYS_DATA_DIR" "${SYS_ROOT}/scripts"

    # Copy helper scripts alongside daemon so root daemon can refresh pf Kill-Switch table
    SCRIPT_SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
    for sf in killswitch_pf.sh disable_ipv6.sh disable_browser_doh.sh optimize_network.sh; do
        if [ -f "${SCRIPT_SELF_DIR}/${sf}" ]; then
            cp -f "${SCRIPT_SELF_DIR}/${sf}" "${SYS_ROOT}/scripts/${sf}"
            chmod 755 "${SYS_ROOT}/scripts/${sf}"
        fi
    done

    if [ -n "$SRC_DAEMON" ] && [ -f "$SRC_DAEMON" ]; then
        cp -f "$SRC_DAEMON" "$TARGET_DAEMON"
        chmod 755 "$TARGET_DAEMON"
    fi

    if [ ! -x "$TARGET_DAEMON" ]; then
        echo "[ERROR] Missing CareyClashDaemon binary at $TARGET_DAEMON" >&2
        exit 1
    fi

    if [ -n "$SRC_CORE_DIR" ] && [ -d "$SRC_CORE_DIR" ]; then
        for f in mihomo geoip.metadb Country.mmdb; do
            if [ -f "$SRC_CORE_DIR/$f" ]; then
                cp -f "$SRC_CORE_DIR/$f" "$SYS_CORE_DIR/$f"
            fi
        done
        [ -f "$SYS_CORE_DIR/mihomo" ] && chmod 755 "$SYS_CORE_DIR/mihomo"
    fi

    # Migrate user data on first install so subscriptions/rules/history carry over seamlessly
    if [ -n "$SRC_DATA_DIR" ] && [ -d "$SRC_DATA_DIR" ] && [ "$SRC_DATA_DIR" != "$SYS_DATA_DIR" ]; then
        for f in settings.json subscription_raw.yaml google_sub_raw.yaml runtime_config.yaml node_history.json habit_stats.json traffic_stats.json; do
            if [ -f "$SRC_DATA_DIR/$f" ] && [ ! -f "$SYS_DATA_DIR/$f" ]; then
                cp -f "$SRC_DATA_DIR/$f" "$SYS_DATA_DIR/$f"
            fi
        done
    fi

    # Copy offline GeoIP files into data dir as well
    for f in geoip.metadb Country.mmdb; do
        if [ -f "$SYS_CORE_DIR/$f" ] && [ ! -f "$SYS_DATA_DIR/$f" ]; then
            cp -f "$SYS_CORE_DIR/$f" "$SYS_DATA_DIR/$f"
        fi
    done

    # Allow GUI app (normal user) and LaunchDaemon (root) to share data/ cleanly
    chmod -R 777 "$SYS_DATA_DIR"

    cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${TARGET_DAEMON}</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>CAREYCLASH_DATA_DIR</key>
        <string>${SYS_DATA_DIR}</string>
        <key>CAREYCLASH_CORE_DIR</key>
        <string>${SYS_CORE_DIR}</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>3</integer>
    <key>StandardOutPath</key>
    <string>${SYS_DATA_DIR}/daemon_stdout.log</string>
    <key>StandardErrorPath</key>
    <string>${SYS_DATA_DIR}/daemon_stderr.log</string>
</dict>
</plist>
EOF

    chown root:wheel "$PLIST_PATH"
    chmod 644 "$PLIST_PATH"

    launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || launchctl unload "$PLIST_PATH" >/dev/null 2>&1 || true
    sleep 1
    launchctl bootstrap system "$PLIST_PATH" || launchctl load -w "$PLIST_PATH"
    sleep 1
    chmod -R 777 "$SYS_DATA_DIR" || true
    echo "[OK] Installed and started LaunchDaemon ${PLIST_LABEL}"
    exit 0
fi
