#!/bin/bash
set -euo pipefail

ACTION="${1:-check}"

list_services() {
    /usr/sbin/networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | sed '/^$/d' | \
        grep -viE '(tailscale|shadowrocket|clash|surge|wireguard|openvpn|vpn|sing-box|hiddify|v2ray|mihomo)' || true
}

if [ "$ACTION" = "check" ]; then
    RISKY=()
    TOTAL=0
    while IFS= read -r svc; do
        [ -z "$svc" ] && continue
        TOTAL=$((TOTAL + 1))
        INFO="$(/usr/sbin/networksetup -getinfo "$svc" 2>/dev/null || true)"
        if echo "$INFO" | grep -E "^IPv6:" | grep -vq "Off"; then
            RISKY+=("$svc")
        fi
    done < <(list_services)

    if [ "${#RISKY[@]}" -eq 0 ]; then
        echo "SAFE:已全部关闭 (${TOTAL} 个网卡)"
        exit 0
    else
        JOINED="$(IFS='、'; echo "${RISKY[*]}")"
        echo "RISKY:开启中 (${JOINED})"
        exit 0
    fi
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Must run as root to change macOS network IPv6 settings." >&2
    exit 1
fi

if [ "$ACTION" = "disable" ]; then
    COUNT=0
    while IFS= read -r svc; do
        [ -z "$svc" ] && continue
        /usr/sbin/networksetup -setv6off "$svc" >/dev/null 2>&1 && COUNT=$((COUNT + 1)) || true
    done < <(list_services)
    echo "[OK] Disabled IPv6 on ${COUNT} macOS network service(s) to prevent IPv6 bypass leaks."
elif [ "$ACTION" = "restore" ]; then
    COUNT=0
    while IFS= read -r svc; do
        [ -z "$svc" ] && continue
        /usr/sbin/networksetup -setv6automatic "$svc" >/dev/null 2>&1 && COUNT=$((COUNT + 1)) || true
    done < <(list_services)
    echo "[OK] Restored automatic IPv6 on ${COUNT} macOS network service(s)."
else
    echo "Usage: $0 {check|disable|restore}" >&2
    exit 1
fi
