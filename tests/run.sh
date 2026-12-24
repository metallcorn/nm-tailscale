#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Runs the plugin against a fake tailscaled on a private D-Bus bus and drives
# it the way NetworkManager does (Connect / Disconnect over D-Bus).
# Needs no root and touches nothing on the system.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$HERE/../src/nm-tailscale-service"
SERVICE=org.freedesktop.NetworkManager.tailscale
IFACE=org.freedesktop.NetworkManager.VPN.Plugin
OBJ=/org/freedesktop/NetworkManager/VPN/Plugin

WORK="$(mktemp -d)"
PIDS=()
cleanup() { kill "${PIDS[@]}" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

fail() { echo "FAIL: $*"; echo "--- plugin log"; cat "$WORK/plugin.log" 2>/dev/null; exit 1; }
pass() { echo "ok   $*"; }

# private bus that stands in for the system bus
eval "$(dbus-launch --sh-syntax)"
PIDS+=("$DBUS_SESSION_BUS_PID")
export DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS"
export NM_TAILSCALE_TEST=1 NM_TAILSCALE_SOCKET="$WORK/tailscaled.sock"

CONN="{'connection': {'id': <'Tailscale'>, 'uuid': <'6f1ff7d9-1c2e-4a5e-9a8e-111111111111'>, 'type': <'vpn'>}, 'vpn': {'service-type': <'$SERVICE'>, 'data': <@a{ss} {}>}}"

call() { gdbus call --system --dest "$SERVICE" --object-path "$OBJ" --method "$IFACE.$1" "${@:2}"; }
prop_state() { gdbus call --system --dest "$SERVICE" --object-path "$OBJ" \
  --method org.freedesktop.DBus.Properties.Get "$IFACE" State | sed -E 's/.*uint32 ([0-9]+).*/\1/'; }

start_fake() {
  python3 -I "$HERE/fake-tailscaled.py" "$NM_TAILSCALE_SOCKET" "$@" >"$WORK/fake.log" 2>&1 &
  FAKE_PID=$!; PIDS+=("$FAKE_PID")
  for _ in $(seq 50); do [ -S "$NM_TAILSCALE_SOCKET" ] && return; sleep 0.1; done
  fail "fake tailscaled did not start"
}

start_plugin() {
  python3 -I "$PLUGIN" --debug >"$WORK/plugin.log" 2>&1 &
  PLUGIN_PID=$!; PIDS+=("$PLUGIN_PID")
  for _ in $(seq 50); do
    gdbus call --system --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
      --method org.freedesktop.DBus.NameHasOwner "$SERVICE" 2>/dev/null | grep -q true && return
    sleep 0.1
  done
  fail "plugin did not register on D-Bus"
}

watch_signals() {
  gdbus monitor --system --dest "$SERVICE" >"$WORK/signals.log" 2>&1 &
  PIDS+=("$!"); sleep 0.3
}

wait_for() { # pattern file seconds
  for _ in $(seq $(( $3 * 10 ))); do grep -q "$1" "$2" && return 0; sleep 0.1; done
  return 1
}

# ---- 1. connect / config / disconnect ------------------------------------
start_fake
start_plugin
watch_signals

call NeedSecrets "$CONN" | grep -q "('',)" || fail "NeedSecrets should ask for nothing"
pass "NeedSecrets: no secrets needed"

call Connect "$CONN" >/dev/null || fail "Connect call failed"
wait_for "WantRunning': True" "$WORK/fake.log" 5 || fail "plugin did not ask tailscaled to go up"
pass "Connect: tailscaled asked to go up"

wait_for "Ip4Config" "$WORK/signals.log" 10 || fail "no Ip4Config signal"
grep -q "'tundev': <'tailscale0'>" "$WORK/signals.log" || fail "tundev missing in Config"
grep -q "'has-ip6': <true>" "$WORK/signals.log" || fail "has-ip6 not reported"
grep "Plugin.Config " "$WORK/signals.log" | grep -q "'gateway': <uint32 [1-9]" \
  || fail "no gateway in Config: NetworkManager rejects the connection without it"
python3 - "$WORK/signals.log" <<'EOF' || fail "wrong IPv4 address in Ip4Config"
import re, socket, struct, sys
m = re.search(r"Ip4Config \(\{.*?'address': <uint32 (\d+)>", open(sys.argv[1]).read())
assert m, "no address"
assert socket.inet_ntoa(struct.pack("=I", int(m.group(1)))) == "100.101.102.103", m.group(1)
EOF
wait_for "Ip6Config" "$WORK/signals.log" 5 || fail "no Ip6Config signal"
pass "Config/Ip4Config/Ip6Config reported (100.101.102.103 on tailscale0)"

wait_for "StateChanged (uint32 4,)" "$WORK/signals.log" 5 || fail "plugin never reported STARTED"
pass "plugin state: started"

call Disconnect >/dev/null || fail "Disconnect call failed"
wait_for "WantRunning': False" "$WORK/fake.log" 5 || fail "plugin did not ask tailscaled to go down"
pass "Disconnect: tailscaled asked to go down"

# ---- 2. tailscale down done outside NetworkManager ------------------------
: >"$WORK/signals.log"
call Connect "$CONN" >/dev/null
wait_for "Ip4Config" "$WORK/signals.log" 10 || fail "reconnect: no Ip4Config"
python3 -I - "$NM_TAILSCALE_SOCKET" <<'EOF'
import http.client, json, socket, sys
c = http.client.HTTPConnection("local-tailscaled.sock")
c.sock = socket.socket(socket.AF_UNIX); c.sock.connect(sys.argv[1])
c.request("PATCH", "/localapi/v0/prefs", json.dumps({"WantRunning": False, "WantRunningSet": True}),
          {"Host": "local-tailscaled.sock", "Content-Type": "application/json"})
c.getresponse().read()
EOF
wait_for "Failure" "$WORK/signals.log" 25 || fail "external 'tailscale down' not reported to NM"
pass "external 'tailscale down' -> Failure signal to NetworkManager"
kill "$PLUGIN_PID" "$FAKE_PID" 2>/dev/null; sleep 0.3

# ---- 3. not logged in ----------------------------------------------------
start_fake --needs-login
start_plugin
watch_signals
call Connect "$CONN" >/dev/null
wait_for "Failure" "$WORK/signals.log" 10 || fail "NeedsLogin should fail the connection"
grep -q "not logged in" "$WORK/plugin.log" || fail "no login hint in log"
pass "NeedsLogin -> Failure with login hint"
kill "$PLUGIN_PID" "$FAKE_PID" 2>/dev/null; sleep 0.3

# ---- 4. tailscaled not running -------------------------------------------
rm -f "$NM_TAILSCALE_SOCKET"
start_plugin
if call Connect "$CONN" >/dev/null 2>&1; then
  :  # CLI fallback may exist on the host; then the poll must time out instead
fi
grep -q "cannot reach tailscaled\|tailscale up" "$WORK/plugin.log" || fail "no error when tailscaled is missing"
pass "tailscaled missing -> error reported"

# ---- 5. settings from the connection are applied --------------------------
start_fake
start_plugin
watch_signals
CONN_DATA="{'connection': {'id': <'Tailscale'>, 'uuid': <'6f1ff7d9-1c2e-4a5e-9a8e-111111111111'>, 'type': <'vpn'>}, 'vpn': {'service-type': <'$SERVICE'>, 'data': <{'accept-dns': 'no', 'exit-node': '100.64.0.2', 'exit-node-allow-lan': 'yes', 'advertise-exit-node': 'yes', 'hostname': 'deck'}>}}"
call Connect "$CONN_DATA" >/dev/null
wait_for "'CorpDNS': False" "$WORK/fake.log" 5 || fail "accept-dns=no not applied"
grep -q "'ExitNodeIP': '100.64.0.2'" "$WORK/fake.log" || fail "exit node not applied"
grep -q "'ExitNodeAllowLANAccess': True" "$WORK/fake.log" || fail "exit-node-allow-lan not applied"
grep -q "'Hostname': 'deck'" "$WORK/fake.log" || fail "hostname not applied"
grep -q "AdvertiseRoutes" "$WORK/fake.log" && fail "must not offer an exit node while using one"
wait_for "Ip4Config" "$WORK/signals.log" 10 || fail "no Ip4Config after applying settings"
pass "connection settings applied as Tailscale preferences"
call Disconnect >/dev/null
kill "$PLUGIN_PID" "$FAKE_PID" 2>/dev/null; sleep 0.3

# ---- 6. interactive sign-in through the secret agent ----------------------
start_fake --needs-login
start_plugin
watch_signals
call ConnectInteractive "$CONN" "@a{sv} {}" >/dev/null || fail "ConnectInteractive failed"
wait_for "login-interactive" "$WORK/fake.log" 5 || fail "sign-in was not started"
wait_for "SecretsRequired" "$WORK/signals.log" 10 || fail "no SecretsRequired signal"
grep -q "x-tailscale-auth-url:https://login.tailscale.com/a/1a2b3c4d5e" "$WORK/signals.log" \
  || fail "sign-in URL missing in SecretsRequired hints"
pass "not signed in -> SecretsRequired with the sign-in link"
python3 -I - "$NM_TAILSCALE_SOCKET" <<'PY'
import http.client, socket, sys
c = http.client.HTTPConnection("local-tailscaled.sock")
c.sock = socket.socket(socket.AF_UNIX); c.sock.connect(sys.argv[1])
c.request("POST", "/test/login-done", headers={"Host": "local-tailscaled.sock"})
c.getresponse().read()
PY
call NewSecrets "$CONN" >/dev/null || fail "NewSecrets failed"
wait_for "Ip4Config" "$WORK/signals.log" 10 || fail "no Ip4Config after sign-in"
pass "after sign-in the connection comes up"
kill "$PLUGIN_PID" "$FAKE_PID" 2>/dev/null

echo "all tests passed"
