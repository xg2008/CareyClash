#!/bin/bash
set -euo pipefail

ACTION="${1:-install}"
SRC_ARG2="${2:-}"
SRC_ARG3="${3:-}"
SRC_ARG4="${4:-}"
SRC_ARG5="${5:-}"
SRC_DAEMON="${SRC_ARG2}"
SRC_CORE_DIR="${SRC_ARG3}"
SRC_DATA_DIR="${SRC_ARG4}"

PLIST_LABEL="com.careyclash.daemon"
PLIST_PATH="/Library/LaunchDaemons/${PLIST_LABEL}.plist"
SYS_ROOT="/Library/Application Support/CareyClash"
SYS_BIN_DIR="${SYS_ROOT}/bin"
SYS_CORE_DIR="${SYS_ROOT}/core"
SYS_DATA_DIR="${SYS_ROOT}/data"
TARGET_DAEMON="${SYS_BIN_DIR}/CareyClashDaemon"
TARGET_CLI="${SYS_BIN_DIR}/careyclash-cli"
CLI_SYMLINK="/usr/local/bin/careyclash-cli"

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

if [ "$ACTION" = "upgrade" ]; then
    # Seamless zero-downtime upgrade:
    # install_daemon.sh upgrade <staged_app> <src_daemon> <src_cli> <src_core_dir>
    STAGED_APP="$SRC_ARG2"
    UP_DAEMON="$SRC_ARG3"
    UP_CLI="$SRC_ARG4"
    UP_CORE_DIR="$SRC_ARG5"
    mkdir -p "$SYS_BIN_DIR" "$SYS_CORE_DIR" "$SYS_DATA_DIR" "${SYS_ROOT}/scripts" "/usr/local/bin"

    # 1. Ask running v1.05+ daemon to snapshot live mihomo PID & SHA-256 into upgrade_handoff.json
    curl -sS --noproxy '*' --max-time 3 -X POST "http://127.0.0.1:29091/prepare_upgrade" -d '{}' >/dev/null 2>&1 || true

    # 2. Backup existing binaries for instant automatic rollback
    [ -f "$TARGET_DAEMON" ] && cp -f "$TARGET_DAEMON" "${TARGET_DAEMON}.bak"
    [ -f "$TARGET_CLI" ] && cp -f "$TARGET_CLI" "${TARGET_CLI}.bak"
    if [ -n "$STAGED_APP" ] && [ -d "$STAGED_APP" ] && [ -d "/Applications/CareyClash.app" ]; then
        rm -rf "/Applications/CareyClash.app.bak"
        cp -R "/Applications/CareyClash.app" "/Applications/CareyClash.app.bak"
    fi

    # 3. Atomic swap of binaries (only replace mihomo if SHA-256 actually changed!)
    if [ -n "$UP_DAEMON" ] && [ -f "$UP_DAEMON" ]; then
        cp -f "$UP_DAEMON" "${TARGET_DAEMON}.new"
        chmod 755 "${TARGET_DAEMON}.new"
        mv -f "${TARGET_DAEMON}.new" "$TARGET_DAEMON"
    fi
    if [ -n "$UP_CLI" ] && [ -f "$UP_CLI" ]; then
        cp -f "$UP_CLI" "${TARGET_CLI}.new"
        chmod 755 "${TARGET_CLI}.new"
        mv -f "${TARGET_CLI}.new" "$TARGET_CLI"
        ln -sf "$TARGET_CLI" "$CLI_SYMLINK"
    fi
    if [ -n "$UP_CORE_DIR" ] && [ -d "$UP_CORE_DIR" ]; then
        if [ -f "$UP_CORE_DIR/mihomo" ]; then
            OLD_SHA="$(shasum -a 256 "${SYS_CORE_DIR}/mihomo" 2>/dev/null | awk '{print $1}' || true)"
            NEW_SHA="$(shasum -a 256 "$UP_CORE_DIR/mihomo" | awk '{print $1}')"
            if [ "$OLD_SHA" != "$NEW_SHA" ]; then
                cp -f "$UP_CORE_DIR/mihomo" "${SYS_CORE_DIR}/mihomo.new"
                chmod 755 "${SYS_CORE_DIR}/mihomo.new"
                mv -f "${SYS_CORE_DIR}/mihomo.new" "${SYS_CORE_DIR}/mihomo"
            fi
        fi
        for f in geoip.metadb Country.mmdb; do
            [ -f "$UP_CORE_DIR/$f" ] && cp -f "$UP_CORE_DIR/$f" "${SYS_CORE_DIR}/$f"
        done
    fi

    # 4. Swap /Applications/CareyClash.app atomically if staged app provided
    if [ -n "$STAGED_APP" ] && [ -d "$STAGED_APP" ]; then
        rm -rf "/Applications/CareyClash.app.new"
        cp -R "$STAGED_APP" "/Applications/CareyClash.app.new"
        rm -rf "/Applications/CareyClash.app"
        mv -f "/Applications/CareyClash.app.new" "/Applications/CareyClash.app"
    fi

    # 4.5 Ensure LaunchDaemon plist has AbandonProcessGroup=true so future v1.05+ upgrades never kill adopted mihomo
    if [ -f "$PLIST_PATH" ] && ! grep -q "AbandonProcessGroup" "$PLIST_PATH"; then
        sed -i '' 's|<key>ThrottleInterval</key>|<key>AbandonProcessGroup</key>\n    <true/>\n    <key>ThrottleInterval</key>|' "$PLIST_PATH" || true
        chown root:wheel "$PLIST_PATH"
        chmod 644 "$PLIST_PATH"
    fi

    # 5. Kickstart daemon (v1.05+ daemon sees upgrade_handoff.json -> 0ms core preservation & adoption!)
    if [ -f "$PLIST_PATH" ]; then
        launchctl kickstart -k "system/${PLIST_LABEL}" >/dev/null 2>&1 || {
            launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true
            launchctl bootstrap system "$PLIST_PATH"
        }
    fi

    # 6. 10-second health verification with automatic rollback on failure
    HEALTHY=0
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if curl -sS --noproxy '*' --max-time 1 "http://127.0.0.1:29091/status" >/dev/null 2>&1; then
            HEALTHY=1
            break
        fi
        sleep 1
    done
    if [ "$HEALTHY" -ne 1 ]; then
        echo "[WARN] New daemon failed health check within 10s; rolling back..." >&2
        [ -f "${TARGET_DAEMON}.bak" ] && mv -f "${TARGET_DAEMON}.bak" "$TARGET_DAEMON"
        [ -f "${TARGET_CLI}.bak" ] && mv -f "${TARGET_CLI}.bak" "$TARGET_CLI"
        if [ -d "/Applications/CareyClash.app.bak" ]; then
            rm -rf "/Applications/CareyClash.app"
            mv -f "/Applications/CareyClash.app.bak" "/Applications/CareyClash.app"
        fi
        launchctl kickstart -k "system/${PLIST_LABEL}" >/dev/null 2>&1 || true
        exit 1
    fi
    rm -f "${TARGET_DAEMON}.bak" "${TARGET_CLI}.bak"
    rm -rf "/Applications/CareyClash.app.bak"
    echo "[OK] Seamless upgrade completed cleanly."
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
        SRC_CLI_CANDIDATE="$(dirname "$SRC_DAEMON")/careyclash-cli"
        if [ -f "$SRC_CLI_CANDIDATE" ]; then
            cp -f "$SRC_CLI_CANDIDATE" "$TARGET_CLI"
            chmod 755 "$TARGET_CLI"
            mkdir -p /usr/local/bin
            ln -sf "$TARGET_CLI" "$CLI_SYMLINK"
        fi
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
    <key>AbandonProcessGroup</key>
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
