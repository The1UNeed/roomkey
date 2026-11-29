#!/usr/bin/env bash
# A user with no quota and no expiry still has their traffic counted: the
# periodic check is set up for any user, and a usage report banks what Xray
# counted first. (Before, such users always reported 0 B to the panel.)

set -euo pipefail

RK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

# a copy of lib/ whose Xray restart always works and whose traffic module only
# records what it was asked to do
cp -R "$RK_ROOT/lib" "$tmp_dir/lib"
cat > "$tmp_dir/lib/xray/core.sh" <<'EOF'
xray_test_restart() { return 0; }
EOF
cat > "$tmp_dir/lib/traffic.sh" <<EOF
XRAY_API_ADDR=127.0.0.1:1
_trf_stats_enabled() { return 0; }
_trf_enable_stats() { return 0; }
_trf_timer_active() { [[ -f "$tmp_dir/timer" ]]; }
_trf_install_timer() { touch "$tmp_dir/timer"; }
EOF
source "$RK_ROOT/lib/common.sh"
# shellcheck disable=SC2034  # read by the sourced library
LIB_DIR="$tmp_dir/lib"
CFG_DIR="$tmp_dir/config"
# shellcheck disable=SC2034  # read by the sourced library
RK_STATE="$CFG_DIR/roomkey.state"
source "$RK_ROOT/lib/users.sh"
USERS_FILE="$CFG_DIR/users.json"
XRAY_CFG_DIR="$tmp_dir/xray-cfg"
mkdir -p "$XRAY_CFG_DIR"; echo '{}' > "$XRAY_CFG_DIR/config.json"
# Xray's stats API: 1500 bytes for bob since the last reset, every time it is asked
XRAY_BIN="$tmp_dir/xray"
cat > "$XRAY_BIN" <<EOF
#!/bin/sh
echo '{"stat":[{"name":"user>>>${USERS_PREFIX}bob@roomkey>>>traffic>>>downlink","value":"1000"},{"name":"user>>>${USERS_PREFIX}bob@roomkey>>>traffic>>>uplink","value":"500"}]}'
EOF
chmod +x "$XRAY_BIN"
_users_core_installed() { [[ "$1" == xray ]]; }

fail() { echo "users-unlimited-usage: $*" >&2; exit 1; }

# bob: no quota, no expiry date
list='{"revision": 1, "users":[{"name":"bob","uuid":"11111111-2222-4333-8444-555555555555","password":"bobpass12345","nodes":["*"],"enabled":true,"expires_at":null,"quota_bytes":null,"period":"p"}]}'
out=$(_users_cmd_import --json <<<"$list")
jq -e '.ok == true' <<<"$out" >/dev/null || fail "import: $out"
[[ -f "$tmp_dir/timer" ]] || fail "the periodic check was not set up for a user with no quota and no expiry"

# the report banks Xray's counters before it reads the store
_USERS_LOCKED=""
before=$(jq '.users[] | select(.name == "bob") | .counter_bytes // 0' "$USERS_FILE")
out=$(_users_cmd_usage --json)
jq -e --argjson b "$before" '.users[] | select(.name == "bob") | .counter_bytes == ($b + 1500) and .used_bytes >= 1500' <<<"$out" >/dev/null \
    || fail "the usage report did not include what Xray counted: $out"

echo "ok: users with no quota and no expiry have their traffic counted"
