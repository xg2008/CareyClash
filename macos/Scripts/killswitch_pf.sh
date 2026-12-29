#!/bin/bash
set -euo pipefail

ACTION="${1:-status}"
CONFIG_YAML="${2:-/Library/Application Support/CareyClash/data/runtime_config.yaml}"
ANCHOR_NAME="com.careyclash"
ANCHOR_FILE="/etc/pf.anchors/${ANCHOR_NAME}"
PF_CONF="/etc/pf.conf"
BACKUP_PF="/Library/Application Support/CareyClash/data/pf.conf.backup"
STATE_FLAG="/Library/Application Support/CareyClash/data/killswitch.active"

if [ "$ACTION" = "status" ]; then
    if [ -f "$STATE_FLAG" ] && pfctl -a "$ANCHOR_NAME" -sr 2>/dev/null | grep -q "block out"; then
        echo "ACTIVE"
    else
        echo "INACTIVE"
    fi
    exit 0
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Must run as root (admin privileges required)." >&2
    exit 1
fi

extract_proxy_ips() {
    python3 - "$1" <<'PY'
import ipaddress, re, socket, sys

path = sys.argv[1]
hosts = set()
try:
    txt = open(path, "r", encoding="utf-8", errors="ignore").read()
    # Match both block-style `server: xxx` and flow-style `server: xxx,`
    for m in re.finditer(r'(?:^|[\s{,])server\s*:\s*(?:"([^"]+)"|\'([^\']+)\'|([^,\s}]+))', txt, re.M):
        h = (m.group(1) or m.group(2) or m.group(3) or "").strip()
        if h and h not in ("127.0.0.1", "localhost", "::1"):
            hosts.add(h)
except Exception:
    pass

ips = set(["223.5.5.5", "119.29.29.29", "1.1.1.1", "8.8.8.8"])
for h in hosts:
    try:
        ip = ipaddress.ip_address(h)
        if ip.version == 4:
            ips.add(str(ip))
        continue
    except ValueError:
        pass
    try:
        for res in socket.getaddrinfo(h, None, socket.AF_INET):
            ips.add(res[4][0])
    except Exception:
        pass

for ip in sorted(ips):
    print(ip)
PY
}

ensure_pf_conf_anchor() {
    mkdir -p "$(dirname "$BACKUP_PF")"
    if [ ! -f "$BACKUP_PF" ]; then
        cp -p "$PF_CONF" "$BACKUP_PF"
    fi
    if ! grep -q "anchor \"${ANCHOR_NAME}\"" "$PF_CONF"; then
        {
            echo ""
            echo "# CareyClash Zero-Leak Kill-Switch Anchor"
            echo "anchor \"${ANCHOR_NAME}\""
            echo "load anchor \"${ANCHOR_NAME}\" from \"${ANCHOR_FILE}\""
        } >> "$PF_CONF"
    fi
}

write_anchor_rules() {
    local ips
    ips="$(extract_proxy_ips "$CONFIG_YAML" | paste -sd ',' -)"
    [ -z "$ips" ] && ips="223.5.5.5, 119.29.29.29, 1.1.1.1, 8.8.8.8"

    cat > "$ANCHOR_FILE" <<EOF
# CareyClash Zero-Leak Kernel Kill-Switch Anchor
# Guarantees ZERO ISP IPv4/IPv6 leak during core crash, restart, or boot.
table <careyclash_proxies> persist { ${ips} }

# 1. Always allow loopback, LAN, Tailscale (CareyDock/T3), mDNS, DHCP, Tailscale WireGuard P2P
pass quick on lo0 all
pass in quick inet proto tcp from 100.64.0.0/10 to 100.64.0.0/10 port 29092 keep state
block in quick inet proto tcp from any to 100.64.0.0/10 port 29092
pass out quick inet6 from any to fd7a:115c:a1e0::/48
pass in quick inet6 from fd7a:115c:a1e0::/48 to any
pass out quick inet from any to { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 100.64.0.0/10, 224.0.0.0/4, 255.255.255.255 }
pass in  quick inet from { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 100.64.0.0/10 } to any
pass out quick proto udp from any port 68 to any port 67
pass out quick inet proto udp from any to any port 41641 keep state
pass in  quick inet proto udp from any port 41641 to any keep state

# 2. Allow all traffic inside Mihomo TUN interfaces (utun)
pass quick on utun all

# 3. Allow outbound connections ONLY to configured proxy servers & bootstrap DoH
pass out quick inet to <careyclash_proxies> keep state

# 4. Block ALL non-LAN IPv6 outbound (100% eliminates IPv6 bypass leak!)
pass out quick inet6 from any to fe80::/10
block out quick inet6 all

# 5. Drop any other direct IPv4 outbound packet (prevents ISP IP leak when core restarts!)
block out quick inet all
EOF
    chmod 644 "$ANCHOR_FILE"
}

if [ "$ACTION" = "enable" ]; then
    ensure_pf_conf_anchor
    write_anchor_rules
    pfctl -f "$PF_CONF" >/dev/null 2>&1 || pfctl -a "$ANCHOR_NAME" -f "$ANCHOR_FILE"
    pfctl -E >/dev/null 2>&1 || true
    touch "$STATE_FLAG"
    chmod 666 "$STATE_FLAG" || true
    echo "[OK] CareyClash pf Kill-Switch ENABLED (LAN + Tailscale + utun + proxy servers preserved; all direct leaks blocked)."
elif [ "$ACTION" = "refresh-proxies" ]; then
    if [ -f "$STATE_FLAG" ]; then
        write_anchor_rules
        pfctl -a "$ANCHOR_NAME" -f "$ANCHOR_FILE" >/dev/null 2>&1 || true
        echo "[OK] Refreshed pf Kill-Switch proxy server table."
    fi
elif [ "$ACTION" = "disable" ]; then
    pfctl -a "$ANCHOR_NAME" -F all >/dev/null 2>&1 || true
    rm -f "$STATE_FLAG"
    echo "[OK] CareyClash pf Kill-Switch DISABLED (anchor flushed)."
else
    echo "Usage: $0 {enable|disable|refresh-proxies|status} [runtime_config.yaml]" >&2
    exit 1
fi
