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

TMP="$(mktemp -d "${ROOT_DIR}/.build/test-v105-e2e.XXXXXX")"
DAEMON_PID=""
MOCK_MIHOMO_PID=""
cleanup() {
    [ -n "$DAEMON_PID" ] && kill "$DAEMON_PID" 2>/dev/null || true
    [ -n "$MOCK_MIHOMO_PID" ] && kill "$MOCK_MIHOMO_PID" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/data" "$TMP/core"

# Fake mihomo binary that starts a tiny HTTP controller on port 29190 so we can test live PID adoption & auto-rollback
cat > "$TMP/core/mihomo" <<'PYEOF'
#!/usr/bin/env python3
import http.server, json, os, signal, sys, urllib.parse

DATA_DIR = os.environ.get("CAREYCLASH_DATA_DIR", ".")
PORT = int(os.environ.get("MOCK_MIHOMO_PORT", "29190"))
FAIL_FLAG = os.path.join(DATA_DIR, ".mock_mihomo_fail")

state = {
    "mode": "rule",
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
                self._send(200, {"delay": 42})
            else:
                self._send(200, {"type": "Selector", "now": state["selected"].get(grp, "")})
        elif p == "/rules":
            self._send(200, {"rules": [{"type": "DomainSuffix", "payload": "t3coderelay.com", "proxy": "DIRECT"}]})
        elif p == "/connections":
            self._send(200, {"connections": []})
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
        self._send(204, {})

server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
server.serve_forever()
PYEOF
chmod +x "$TMP/core/mihomo"

# Seed isolated settings (default agent disabled first to verify default-OFF security)
cat > "$TMP/data/settings.json" <<JSONEOF
{
  "SubscriptionUrl": "",
  "GoogleLandingSubUrl": "",
  "Mode": "rule",
  "TunEnabled": false,
  "DisableSystemProxy": false,
  "AutoHealEnabled": false,
  "SovereigntyGuardEnabled": false,
  "ServicePort": 29191,
  "ControllerPort": 29190,
  "MixedPort": 27990,
  "PrimaryGroupName": "CareyProxy",
  "AiGroupName": "CareyAI",
  "DefaultAiNode": "🇸🇬 Carey-新加坡（主力）",
  "DefaultDownloadNode": "🇯🇵日本高速04|BGP|CUCM",
  "AgentLocalEnabled": false,
  "AgentLocalPermission": "read_only",
  "AgentRemoteEnabled": false,
  "AgentRemotePermission": "read_only",
  "AgentAllowAiNodeChange": false,
  "AgentAutoRollbackSec": 5
}
JSONEOF

export CAREYCLASH_DATA_DIR="$TMP/data"
export CAREYCLASH_CORE_DIR="$TMP/core"
export CAREYCLASH_REMOTE_MCP_PORT="29193"
export MOCK_MIHOMO_PORT="29190"

start_daemon() {
    "$DAEMON_BIN" >"$TMP/daemon.out" 2>"$TMP/daemon.err" &
    DAEMON_PID=$!
    for _ in $(seq 1 30); do
        if curl -sS --noproxy '*' --max-time 1 http://127.0.0.1:29191/status >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.2
    done
    echo "[ERROR] Isolated daemon failed to start" >&2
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
    p = subprocess.run([cli_bin, *args], input=stdin_text, text=True, capture_output=True, timeout=15)
    return p.returncode, p.stdout, p.stderr

def update_settings(**kwargs):
    s = json.load(open(settings_path))
    s.update(kwargs)
    json.dump(s, open(settings_path, "w"), indent=2)

def http_req(url, method="GET", body=None, headers=None):
    req = urllib.request.Request(url, method=method, headers=headers or {})
    if body is not None:
        req.data = json.dumps(body).encode("utf-8")
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=8) as r:
            return r.status, json.loads(r.read().decode("utf-8") or "{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode("utf-8") or "{}")

# 1. CLI version, schema, skill
rc, out, _ = run_cli("--version")
ok(rc == 0 and "1.05" in out, f"version: {out}")
rc, out, _ = run_cli("schema")
ok(rc == 0 and "careyclash_routing" in out, "schema")
rc, out, _ = run_cli("skill", "install", "codex", "--dry-run")
ok(rc == 0 and '"dryRun" : true' in out, f"skill dry-run: {out}")

# 2. Default OFF check
rc, out, _ = run_cli("status", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["ok"] is False and obj["error"]["code"] == "agent_disabled", f"default off: {obj}")

# 3. Enable Local CLI/MCP in read_only -> status works, write denied
update_settings(AgentLocalEnabled=True, AgentLocalPermission="read_only")
rc, out, _ = run_cli("status", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["ok"] is True and obj["data"]["version"] == "1.05" and obj["data"]["skylineRegion"] == "SG", f"status: {obj}")

rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "test.example.org", "--target", "DIRECT", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["error"]["code"] == "permission_denied", f"read_only write block: {obj}")

# 4. Expired write lease -> lease_expired
update_settings(AgentLocalPermission="proxy_control", AgentLocalLeaseExpiresAt="2020-01-01T00:00:00Z")
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "test.example.org", "--target", "DIRECT", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["error"]["code"] == "lease_expired", f"lease_expired: {obj}")

# 5. Valid lease + proxy_control -> dryRun, sovereignty guard, CareyAI hard lock, real write + snapshot + rollback
update_settings(AgentLocalPermission="proxy_control", AgentLocalLeaseExpiresAt="2099-01-01T00:00:00Z")
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "t3coderelay.com", "--target", "REJECT", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["error"]["code"] == "sovereignty_protected", f"sovereignty guard: {obj}")

rc, out, _ = run_cli("nodes", "select-ai", "--node", "🇺🇸 US-01", "--json")
obj = json.loads(out)
ok(rc == 4 and obj["error"]["code"] == "ai_node_locked", f"CareyAI lock: {obj}")

rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "custom.example.org", "--target", "DIRECT", "--dry-run", "--json")
obj = json.loads(out)
ok(rc == 0 and obj.get("dryRun") is True and obj.get("valid") is True, f"dryRun: {obj}")

rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "custom.example.org", "--target", "DIRECT", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["ok"] is True and bool(obj.get("snapshotId")), f"rule-add: {obj}")
snap_id = obj["snapshotId"]

rc, out, _ = run_cli("route", "explain", "--host", "sub.custom.example.org", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["data"]["outbound"] == "DIRECT" and obj["data"]["source"] == "custom_agent_rule", f"explain: {obj}")

rc, out, _ = run_cli("rollback", "apply", "--snapshot", snap_id, "--json")
obj = json.loads(out)
ok(rc == 0 and obj["ok"] is True, f"rollback: {obj}")

rc, out, _ = run_cli("rule", "list", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["data"]["count"] == 0, f"rule list after rollback: {obj}")

# 6. Stdio MCP JSON-RPC 2.0 end-to-end
mcp_input = "\n".join([
    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}}),
    json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 3, "method": "resources/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "careyclash_status", "arguments": {"action": "status"}}}),
]) + "\n"
rc, out, _ = run_cli("mcp", stdin_text=mcp_input)
lines = [json.loads(l) for l in out.strip().splitlines() if l.strip()]
ok(rc == 0 and len(lines) == 4, f"stdio mcp count: {len(lines)}")
ok(lines[0]["result"]["serverInfo"]["version"] == "1.05", "mcp init")
ok(len(lines[1]["result"]["tools"]) == 6, f"mcp tools count: {len(lines[1]['result']['tools'])}")
ok(len(lines[2]["result"]["resources"]) == 3, "mcp resources count")
ok('"skylineRegion":"SG"' in lines[3]["result"]["content"][0]["text"], "mcp status tool")

# 7. Remote Streamable HTTP MCP on :29193
update_settings(AgentRemoteEnabled=True, AgentRemotePermission="read_only")
# Wait up to 7s for RemoteMcpListeners 5s refresh timer
meta_code, meta = http_req("http://127.0.0.1:29191/agent/meta")
ok(meta_code == 200 and len(meta["remoteToken"]) == 64, f"agent meta: {meta}")
remote_tok = meta["remoteToken"]
ready = False
for _ in range(30):
    try:
        code, _ = http_req("http://127.0.0.1:29193/health")
        if code == 401:
            ready = True
            break
    except Exception:
        pass
    time.sleep(0.3)
ok(ready, "remote MCP 401 without token")

code, health = http_req("http://127.0.0.1:29193/health", headers={"Authorization": f"Bearer {remote_tok}"})
ok(code == 200 and health["ok"] is True and health["transport"] == "streamable-http", f"remote health: {health}")

code, rpc_resp = http_req("http://127.0.0.1:29193/mcp", method="POST",
    body={"jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": {"name": "careyclash_status", "arguments": {"action": "status"}}},
    headers={"Authorization": f"Bearer {remote_tok}"})
ok(code == 200 and rpc_resp["result"]["isError"] is False, f"remote mcp call: {rpc_resp}")

# 8. Disconnect auto-rollback watchdog test (AgentAutoRollbackSec=5)
fail_flag = os.path.join(data_dir, ".mock_mihomo_fail")
rc, out, _ = run_cli("rule", "add", "--type", "DOMAIN-SUFFIX", "--value", "rollback-test.org", "--target", "DIRECT", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["ok"] is True, f"pre-watchdog rule-add: {obj}")
open(fail_flag, "w").write("1")
time.sleep(6.5)
os.remove(fail_flag)
time.sleep(0.5)
rc, out, _ = run_cli("rule", "list", "--json")
obj = json.loads(out)
ok(rc == 0 and obj["data"]["count"] == 0, f"auto-rollback should restore 0 rules, got: {obj}")

print(f"E2E_PART1_PASS {checks}")
PYTEST

# 9. Seamless Zero-Downtime Upgrade Handoff (Same live mihomo PID adopted across daemon restart!)
STATUS_BEFORE="$(curl -sS --noproxy '*' http://127.0.0.1:29191/status)"
PID_BEFORE="$(python3 -c 'import sys,json; print(json.loads(sys.argv[1])["corePid"])' "$STATUS_BEFORE")"
echo "Core PID before seamless upgrade: $PID_BEFORE"
[ "$PID_BEFORE" -gt 0 ]

curl -sS --noproxy '*' -X POST http://127.0.0.1:29191/prepare_upgrade -d '{}' | grep -q '"ok":true'
kill -TERM "$DAEMON_PID"
wait "$DAEMON_PID" 2>/dev/null || true
DAEMON_PID=""

# Verify mihomo stayed alive while daemon stopped!
kill -0 "$PID_BEFORE"
echo "Verified mihomo PID $PID_BEFORE remained alive during daemon stop (0ms downtime)!"

# Restart new daemon and verify it adopts the EXACT SAME mihomo PID!
start_daemon
sleep 1.0
STATUS_AFTER="$(curl -sS --noproxy '*' http://127.0.0.1:29191/status)"
PID_AFTER="$(python3 -c 'import sys,json; print(json.loads(sys.argv[1])["corePid"])' "$STATUS_AFTER")"
echo "Core PID after seamless upgrade: $PID_AFTER"
[ "$PID_BEFORE" = "$PID_AFTER" ]
MOCK_MIHOMO_PID="$PID_AFTER"

echo "PASS ALL MAC V1.05 E2E TESTS (CLI, stdio MCP, Remote HTTP MCP, Guardrails, Auto-Rollback, 0ms PID Adoption)!"
