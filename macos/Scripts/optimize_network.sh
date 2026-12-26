#!/bin/bash
set -euo pipefail

ACTION="${1:-apply}"
DATA_DIR="${2:-/Library/Application Support/CareyClash/data}"
mkdir -p "$DATA_DIR"
BACKUP_FILE="${DATA_DIR}/mac_pmset_backup.txt"

if [ "$ACTION" = "apply" ]; then
    if [ ! -f "$BACKUP_FILE" ]; then
        pmset -g custom > "$BACKUP_FILE" 2>/dev/null || true
    fi
    pmset -c tcpkeepalive 1 >/dev/null 2>&1 || true
    pmset -c womp 1 >/dev/null 2>&1 || true
    pmset -c networkoversleep 1 >/dev/null 2>&1 || true
    pmset -c powernap 1 >/dev/null 2>&1 || true
    echo "[OK] Applied macOS AC network keep-alive optimization (backup saved to $BACKUP_FILE)."
elif [ "$ACTION" = "apply-server" ]; then
    if [ ! -f "$BACKUP_FILE" ]; then
        pmset -g custom > "$BACKUP_FILE" 2>/dev/null || true
    fi
    # Mac mini 7x24 Always-On Server Mode (aligned with CareyDock: never sleep, never display-sleep/lock, auto-boot after power loss)
    pmset -a sleep 0 >/dev/null 2>&1 || true
    pmset -a disksleep 0 >/dev/null 2>&1 || true
    pmset -a displaysleep 0 >/dev/null 2>&1 || true
    pmset -a disablesleep 1 >/dev/null 2>&1 || true
    pmset -a autorestart 1 >/dev/null 2>&1 || true
    pmset -a womp 1 >/dev/null 2>&1 || true
    pmset -a tcpkeepalive 1 >/dev/null 2>&1 || true
    pmset -a powernap 0 >/dev/null 2>&1 || true
    echo "[OK] Applied Mac mini 7x24 Always-On Server Mode (sleep=0, displaysleep=0, disablesleep=1, disksleep=0, autorestart=1, powernap=0)."
elif [ "$ACTION" = "restore" ]; then
    pmset -a disablesleep 0 >/dev/null 2>&1 || true
    pmset -c sleep 10 >/dev/null 2>&1 || true
    pmset -c displaysleep 10 >/dev/null 2>&1 || true
    pmset -c disksleep 10 >/dev/null 2>&1 || true
    pmset -c networkoversleep 0 >/dev/null 2>&1 || true
    pmset -c powernap 1 >/dev/null 2>&1 || true
    echo "[OK] Restored standard macOS power management defaults."
else
    pmset -g custom
fi
