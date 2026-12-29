#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BIN_DIR="$(swift build --show-bin-path)"
DAEMON_BIN="${BIN_DIR}/CareyClashDaemon"
CLI_BIN="${BIN_DIR}/careyclash-cli"

if [ ! -x "$DAEMON_BIN" ] || [ ! -x "$CLI_BIN" ]; then
    echo "[ERROR] Missing debug binaries in $BIN_DIR" >&2
    exit 1
fi

TMP="$(mktemp -d "${ROOT_DIR}/.build/test-v106-e2e.XXXXXX")"
DAEMON_PID=""
MOCK_MIHOMO_PID=""
cleanup() {
    [ -n "$DAEMON_PID" ] && kill "$DAEMON_PID" 2>/dev/null || true
    [ -n "$MOCK_MIHOMO_PID" ] && kill "$MOCK_MIHOMO_PID" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/data" "$TMP/core"

# Mock mihomo binary on isolated port 29290 supporting -t config dry-run, NetWatch connections, DNS, proxies, and live PID adoption
cat > "$TMP/core/mihomo" <<'PYEOF'
#!/usr/bin/env python3
import http.server, json, os, signal, sys, urllib.parse

# Support `mihomo -t -d ... -f ...` dry-run validation
if "-t" in sys.argv:
    if "-f" in sys.argv:
        idx = sys.argv.index("-f")
        if idx + 1 < len(sys.argv) and os.path.exists(sys.argv[idx + 1]):
            txt = open(sys.argv[idx + 1], encoding="utf-8", errors="ignore").read()
            if "INVALID_YAML_TRIGGER" in txt:
                sys.stderr.write("invalid yaml syntax\n")
                sys.exit(1)
    sys.exit(0)

DATA_DIR = os.environ.get("CAREYCLASH_DATA_DIR", ".")
PORT = int(os.environ.get("MOCK_MIHOMO_PORT", "29290"))
FAIL_FLAG = os.path.join(DATA_DIR, ".mock_mihomo_fail")

state = {
    "mode": "rule",
    "closed_ids": [],
    "selected": {
        "CareyAI": "🇸🇬 Carey-新加坡（主力）",
        "CareyProxy": "🇯🇵日本高速04|BGP|CUCM",
        "CareyRelay": "🇭🇰香港高速01"
    }
}

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def _send(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if os.path.exists(FAIL_FLAG):
            self._send(503, {"error": "simulated_unhealthy"})
            return
        p = urllib.parse.urlparse(self.path).path
        if p == "/version":
            self._send(200, {"version": "v1.19.36-mock"})
        elif p == "/proxies":
            self._send(200, {"proxies": {
                "CareyAI": {"type": "Selector", "now": state["selected"]["CareyAI"], "all": ["🇸🇬 Carey-新加坡（主力）", "🇺🇸 US-01"]},
                "CareyProxy": {"type": "Selector", "now": state["selected"]["CareyProxy"], "all": ["🇯🇵日本高速04|BGP|CUCM", "🇭🇰香港高速01"]},
                "CareyRelay": {"type": "Fallback", "now": state["selected"]["CareyRelay"], "all": ["🇭🇰香港高速01", "🇯🇵日本高速04|BGP|CUCM"]},
                "🇸🇬 Carey-新加坡（主力）": {"type": "Trojan"},
                "🇺🇸 US-01": {"type": "Trojan"},
                "🇯🇵日本高速04|BGP|CUCM": {"type": "Trojan"},
                "🇭🇰香港高速01": {"type": "Trojan"}
            }})
        elif p.startswith("/proxies/"):
            grp = urllib.parse.unquote(p[len("/proxies/"):])
            if grp.endswith("/delay"):
                self._send(200, {"delay": 38})
            else:
                self._send(200, {"type": "Selector", "now": state["selected"].get(grp, "")})
        elif p == "/rules":
            self._send(200, {"rules": [{"type": "DomainSuffix", "payload": "t3coderelay.com", "proxy": "DIRECT"}]})
        elif p == "/connections":
            conns = [
                {
                    "id": "conn-ai-off-1",
                    "upload": 1200,
                    "download": 8400,
                    "start": "2026-12-29T00:00:00Z",
                    "chains": ["DIRECT"],
                    "rule": "MATCH",
                    "rulePayload": "",
                    "metadata": {"process": "Claude", "host": "claude.ai", "destinationIP": "104.18.1.1", "destinationPort": "443", "network": "tcp"}
                },
                {
                    "id": "conn-dl-2",
                    "upload": 200,
                    "download": 64000,
                    "start": "2026-12-29T00:00:00Z",
                    "chains": ["CareyProxy"],
                    "rule": "DOMAIN-SUFFIX",
                    "rulePayload": "dl.google.com",
                    "metadata": {"process": "curl", "host": "dl.google.com", "destinationIP": "142.250.1.1", "destinationPort": "443", "network": "tcp"}
                }
            ]
            conns = [c for c in conns if c["id"] not in state["closed_ids"]]
            self._send(200, {"uploadTotal": 1400, "downloadTotal": 72400, "connections": conns})
        elif p == "/dns/query":
            self._send(200, {"Answer": [{"data": "93.184.216.34"}]})
        else:
            self._send(200, {"ok": True})

    def do_PUT(self):
        ln = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(ln) if ln > 0 else b"{}"
        obj = json.loads(raw.decode("utf-8") or "{}")
        p = urllib.parse.urlparse(self.path).path
        if p.startswith("/proxies/"):
            grp = urllib.parse.unquote(p[len("/proxies/"):])
            state["selected"][grp] = obj.get("name", "")
            self._send(204, {})
        elif p == "/configs":
            self._send(204, {})
        else:
            self._send(200, {"ok": True})

    def do_PATCH(self):
        ln = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(ln) if ln > 0 else b"{}"
        obj = json.loads(raw.decode("utf-8") or "{}")
        if "mode" in obj: state["mode"] = obj["mode"]
        self._send(204, {})

    def do_DELETE(self):
        p = urllib.parse.urlparse(self.path).path
        if p.startswith("/connections/"):
            cid = p[len("/connections/"):]
            state["closed_ids"].append(cid)
        self._send(204, {})

server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
server.serve_forever()
PYEOF
chmod +x "$TMP/core/mihomo"

# Seed isolated base YAML subscription so ConfigBuilder rebuilds clean dual-channel YAML with CareyAI + CareyProxy
cat > "$TMP/data/subscription_raw.yaml" <<'YAMLEOF'
proxies:
  - {name: "🇯🇵日本高速04|BGP|CUCM", type: http, server: 192.0.2.10, port: 8080}
  - {name: "🇭🇰香港高速01", type: http, server: 192.0.2.11, port: 8080}
proxy-groups:
  - name: CareyProxy
    type: select
    proxies:
      - "🇯🇵日本高速04|BGP|CUCM"
      - "🇭🇰香港高速01"
rules:
  - MATCH,CareyProxy
YAMLEOF

cat > "$TMP/data/google_sub_raw.yaml" <<'YAMLEOF'
proxies:
  - {name: "🇸🇬 Carey-新加坡（主力）", type: http, server: 192.0.2.20, port: 8443}
YAMLEOF

cat > "$TMP/data/settings.json" <<JSONEOF
{
  "SubscriptionUrl": "",
  "GoogleLandingSubUrl": "",
  "Mode": "rule",
  "TunEnabled": false,
  "DisableSystemProxy": false,
  "AutoHealEnabled": false,
  "SovereigntyGuardEnabled": false,
  "ServicePort": 29291,
  "ControllerPort": 29290,
  "MixedPort": 27992,
  "PrimaryGroupName": "CareyProxy",
  "AiGroupName": "CareyAI",
  "DefaultAiNode": "🇸🇬 Carey-新加坡（主力）",
  "DefaultDownloadNode": "🇯🇵日本高速04|BGP|CUCM",
  "AgentLocalEnabled": false,
  "AgentLocalPermission": "read_only",
  "AgentRemoteEnabled": false,
  "AgentRemotePermission": "read_only",
  "AgentAllowAiNodeChange": false,
  "AgentAutoRollbackSec": 5,
  "WarpEmergencyEnabled": false,
  "WarpMode": "wireguard",
  "WarpEndpoint": "engage.cloudflareclient.com:2408"
}
JSONEOF

export CAREYCLASH_DATA_DIR="$TMP/data"
export CAREYCLASH_CORE_DIR="$TMP/core"
export CAREYCLASH_REMOTE_MCP_PORT="29293"
export MOCK_MIHOMO_PORT="29290"

start_daemon() {
    "$DAEMON_BIN" >"$TMP/daemon.out" 2>"$TMP/daemon.err" &
    DAEMON_PID=$!
    for _ in $(seq 1 30); do
        if curl -sS --noproxy '*' --max-time 1 http://127.0.0.1:29291/status >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.2
    done
    echo "[ERROR] Isolated v1.06 daemon failed to start" >&2
    cat "$TMP/daemon.err" >&2 || true
    exit 1
}

start_daemon
sleep 1.0

python3 - "$CLI_BIN" "$TMP" <<'PYTEST'
import json, os, subprocess, sys, time, urllib.request, urllib.error

cli_bin, tmp = sys.argv[1], sys.argv[2]
data_dir = os.path.join(tmp, "data")
settings_path = os.path.join(data_dir, "settings.json")
checks = 0

def ok(cond, msg=""):
    global checks
    if not cond:
        raise AssertionError(f"FAIL: {msg}")
    checks += 1

def run_cli(*args, stdin_text=None):
    p = subprocess.run([cli_bin, *args], input=stdin_text, text=True, capture_output=True, timeout=20)
    return p.returncode, p.stdout, p.stderr

def update_settings(**kwargs):
    s = json.load(open(settings_path))
    s.update(kwargs)
    json.dump(s, open(settings_path, "w"), indent=2)

def http_req(url, method="GET", body=None, headers=None, raw_text=False):
    req = urllib.request.Request(url, method=method, headers=headers or {})
    if body is not None:
        req.data = json.dumps(body).encode("utf-8")
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=12) as r:
            raw = r.read().decode("utf-8")
            ctype = r.headers.get("Content-Type", "")
            if raw_text:
                return r.status, raw, ctype
            return r.status, json.loads(raw or "{}"), ctype
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8")
        ctype = e.headers.get("Content-Type", "")
        if raw_text:
            return e.code, raw, ctype
        try:
            return e.code, json.loads(raw or "{}"), ctype
        except Exception:
            return e.code, {"raw": raw}, ctype

# 1. CLI version, 7-tool schema, skill dry-run
rc, out, _ = run_cli("--version")
ok(rc == 0 and "1.06" in out, f"version: {out}")
rc, out, _ = run_cli("schema")
schema_obj = json.loads(out)
ok(rc == 0 and len(schema_obj["tools"]) == 7 and any(t["name"] == "careyclash_warp" for t in schema_obj["tools"]), f"schema 7 tools: {out}")
rc, out, _ = run_cli("skill", "install", "codex", "--dry-run")
ok(rc == 0 and '"dryRun" : true' in out, "skill dry-run")

# 2. Default OFF check
rc, out, _ = run_cli("status", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["ok"] is False and obj["error"]["code"] == "agent_disabled", f"default off: {obj}")

# 3. Enable Local CLI/MCP with proxy_control lease
update_settings(AgentLocalEnabled=True, AgentLocalPermission="proxy_control", AgentLocalLeaseExpiresAt="2099-01-01T00:00:00Z")
rc, out, _ = run_cli("status", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["data"]["version"] == "1.06" and obj["data"]["warpEnabled"] is False, f"status: {obj}")

# 4. Guardrails: sovereignty + CareyAI lock
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "t3coderelay.com", "--target", "REJECT", "--json")
ok(rc == 4 and json.loads(out)["error"]["code"] == "sovereignty_protected", "sovereignty guard")
rc, out, _ = run_cli("nodes", "select-ai", "--node", "🇺🇸 US-01", "--json")
ok(rc == 4 and json.loads(out)["error"]["code"] == "ai_node_locked", "CareyAI hard lock")

# 5. Module A: NetWatch snapshot + anomaly detection + close-conn + traceroute safety
rc, out, _ = run_cli("diag", "netwatch", "--json")
nw = json.loads(out)
ok(rc == 0 and nw["ok"] is True and len(nw["data"]["connections"]) == 2, f"netwatch conns: {nw}")
ok(any(a["code"] == "ai_domain_off_channel" for a in nw["data"]["anomalies"]), f"ai_domain_off_channel missing: {nw}")

rc, out, _ = run_cli("diag", "close-conn", "--id", "conn-ai-off-1", "--json")
ok(rc == 0 and json.loads(out)["ok"] is True, f"close-conn: {out}")
rc, out, _ = run_cli("diag", "netwatch", "--json")
nw2 = json.loads(out)
ok(len(nw2["data"]["connections"]) == 1, f"conn count after close: {nw2}")

rc, out, _ = run_cli("diag", "traceroute", "--host", "1.1.1.1;whoami", "--json")
ok(rc != 0 and json.loads(out)["ok"] is False, f"traceroute injection must fail: {out}")

# 6. Module B: Mobile export + Ephemeral QR HTTP share
rc, out, _ = run_cli("mobile", "export", "--format", "shadowrocket", "--json")
sr = json.loads(out)
ok(rc == 0 and sr["ok"] is True and "[General]" in sr["content"] and "100.64.0.0/10,DIRECT" in sr["content"], "mobile export sr")
rc, out, _ = run_cli("mobile", "export", "--format", "stash", "--json")
st = json.loads(out)
ok(rc == 0 and st["ok"] is True and "rules:" in st["content"], "mobile export stash")

code, share, _ = http_req("http://127.0.0.1:29291/mobile/share_start", method="POST", body={"format": "shadowrocket", "ttlSec": 120})
ok(code == 200 and share["ok"] is True and share["localUrl"].startswith("http://127.0.0.1:"), f"share_start: {share}")
code, body_txt, ctype = http_req(share["localUrl"], raw_text=True)
ok(code == 200 and "text/plain" in ctype.lower() and "[Rule]" in body_txt, f"share fetch: {code} {ctype}")
code, _, _ = http_req("http://127.0.0.1:29291/mobile/share_stop", method="POST", body={})
ok(code == 200, "share_stop")

# 7. Module C: Rule Reorder + Guarded Config 3s Auto-Rollback & Manual Confirm
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "first.example.org", "--target", "DIRECT", "--json")
id1 = json.loads(out)["data"]["id"]
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "second.example.org", "--target", "DIRECT", "--json")
id2 = json.loads(out)["data"]["id"]
rc, out, _ = run_cli("rule", "reorder", "--ids", f"{id1},{id2}", "--json")
ro = json.loads(out)
ok(rc == 0 and ro["ok"] is True and ro["data"]["order"][:2] == [id1, id2], f"rule reorder: {ro}")

cur_s = json.load(open(settings_path))
orig_mode = cur_s["Mode"]
cur_s["Mode"] = "direct"
code, applied, _ = http_req("http://127.0.0.1:29291/config/apply_guarded", method="POST", body={"reason": "test-auto-rb", "timeoutSec": 3, "settings": cur_s})
ok(code == 200 and applied["ok"] is True and applied["pendingConfirm"]["active"] is True, f"apply_guarded auto-rb: {applied}")
time.sleep(4.2)
after_rb = json.load(open(settings_path))
ok(after_rb["Mode"] == orig_mode, f"expected auto-rollback to {orig_mode}, got {after_rb['Mode']}")

# Now apply + confirm -> should stick
cur_s2 = json.load(open(settings_path))
cur_s2["Mode"] = "global"
code, applied2, _ = http_req("http://127.0.0.1:29291/config/apply_guarded", method="POST", body={"reason": "test-confirm", "timeoutSec": 10, "settings": cur_s2})
ok(code == 200 and applied2["ok"] is True, "apply_guarded confirm")
code, conf, _ = http_req("http://127.0.0.1:29291/config/confirm", method="POST", body={})
ok(code == 200 and conf["ok"] is True, f"confirm: {conf}")
time.sleep(0.5)
ok(json.load(open(settings_path))["Mode"] == "global", "confirmed mode persisted")
update_settings(Mode="rule")

# 8. Module D: WARP Escape + CareyAI Hard Isolation
rc, out, _ = run_cli("warp", "status", "--json")
ws = json.loads(out)
ok(rc == 0 and ws["ok"] is True and ws["data"]["enabled"] is False and ws["data"]["aiProtected"] is True, f"warp status: {ws}")

rc, out, _ = run_cli("warp", "enable", "--dry-run", "--json")
ok(rc == 0 and json.loads(out)["dryRun"] is True, "warp enable dry-run")

# Seed mock valid 0600 WARP credentials and enable WARP -> verify CareyWarpEscape injected ONLY outside CareyAI!
creds_path = os.path.join(data_dir, ".warp_credentials.json")
json.dump({
    "deviceId": "dev-e2e-0001",
    "privateKey": "dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo=",
    "publicKey": "hSDwCYkwp1R0i33ctD73Wg2/Og0mOBr066SpjqqbTmo=",
    "peerPublicKey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
    "ipv4": "172.16.0.2",
    "ipv6": "",
    "reserved": [11, 22, 33],
    "endpoint": "engage.cloudflareclient.com:2408",
    "registeredAt": "2026-12-29T00:00:00Z"
}, open(creds_path, "w"))
os.chmod(creds_path, 0o600)

rc, out, _ = run_cli("warp", "enable", "--mode", "wireguard", "--json")
we = json.loads(out)
ok(rc == 0 and we["ok"] is True and we["enabled"] is True, f"warp enable: {we}")

rt_yaml = open(os.path.join(data_dir, "runtime_config.yaml")).read()
ok('name: "CareyWarpEscape"' in rt_yaml and 'reserved: [11, 22, 33]' in rt_yaml, "warp proxy injected")
ai_start = rt_yaml.find('  - name: "CareyAI"\n')
ok(ai_start != -1, "CareyAI section present")
ai_next = rt_yaml.find('\n  - name:', ai_start + 10)
if ai_next == -1: ai_next = rt_yaml.find('\nrules:', ai_start + 10)
ai_section = rt_yaml[ai_start:ai_next]
ok("CareyWarpEscape" not in ai_section, f"HARD INVARIANT VIOLATION: CareyWarpEscape in CareyAI! {ai_section}")

rc, out, _ = run_cli("warp", "disable", "--json")
ok(rc == 0 and json.loads(out)["enabled"] is False, "warp disable")

# 9. Stdio MCP (7 tools, 3 resources)
mcp_input = "\n".join([
    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}}),
    json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 3, "method": "resources/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "careyclash_warp", "arguments": {"action": "status"}}}),
]) + "\n"
rc, out, _ = run_cli("mcp", stdin_text=mcp_input)
lines = [json.loads(l) for l in out.strip().splitlines() if l.strip()]
ok(rc == 0 and len(lines) == 4, f"stdio mcp count: {len(lines)}")
ok(lines[0]["result"]["serverInfo"]["version"] == "1.06", "mcp version 1.06")
ok(len(lines[1]["result"]["tools"]) == 7, f"mcp 7 tools expected, got {len(lines[1]['result']['tools'])}")
ok(len(lines[2]["result"]["resources"]) == 3, "mcp 3 resources")
ok('"aiProtected":true' in lines[3]["result"]["content"][0]["text"], "mcp warp status")

# 10. Remote Streamable HTTP MCP on :29293
update_settings(AgentRemoteEnabled=True, AgentRemotePermission="read_only")
meta_code, meta, _ = http_req("http://127.0.0.1:29291/agent/meta")
ok(meta_code == 200 and len(meta["remoteToken"]) == 64, "agent meta")
remote_tok = meta["remoteToken"]
ready = False
for _ in range(30):
    try:
        code, _, _ = http_req("http://127.0.0.1:29293/health")
        if code == 401:
            ready = True
            break
    except Exception:
        pass
    time.sleep(0.3)
ok(ready, "remote MCP 401 without token")
code, rpc_resp, _ = http_req("http://127.0.0.1:29293/mcp", method="POST",
    body={"jsonrpc": "2.0", "id": 20, "method": "tools/list", "params": {}},
    headers={"Authorization": f"Bearer {remote_tok}"})
ok(code == 200 and len(rpc_resp["result"]["tools"]) == 7, f"remote mcp 7 tools: {rpc_resp}")

print(f"V106_E2E_PART1_PASS {checks}")
PYTEST

# 11. Seamless 0ms Same-PID Hot-Upgrade Handoff
STATUS_BEFORE="$(curl -sS --noproxy '*' http://127.0.0.1:29291/status)"
PID_BEFORE="$(python3 -c 'import sys,json; print(json.loads(sys.argv[1])["corePid"])' "$STATUS_BEFORE")"
echo "Core PID before seamless upgrade: $PID_BEFORE"
[ "$PID_BEFORE" -gt 0 ]

curl -sS --noproxy '*' -X POST http://127.0.0.1:29291/prepare_upgrade -d '{}' | grep -q '"ok":true'
kill -TERM "$DAEMON_PID"
wait "$DAEMON_PID" 2>/dev/null || true
DAEMON_PID=""

kill -0 "$PID_BEFORE"
echo "Verified mihomo PID $PID_BEFORE remained alive during daemon stop (0ms downtime)!"

start_daemon
sleep 1.0
STATUS_AFTER="$(curl -sS --noproxy '*' http://127.0.0.1:29291/status)"
PID_AFTER="$(python3 -c 'import sys,json; print(json.loads(sys.argv[1])["corePid"])' "$STATUS_AFTER")"
echo "Core PID after seamless upgrade: $PID_AFTER"
[ "$PID_BEFORE" = "$PID_AFTER" ]
MOCK_MIHOMO_PID="$PID_AFTER"

echo "PASS ALL MAC V1.06 E2E TESTS (7 MCP Tools, NetWatch, Mobile QR Share, Guarded 60s Confirm/Rollback, WARP CareyAI Isolation, 0ms PID Adoption)!"
