#!/usr/bin/env bash
# Each user's traffic on sing-box and mihomo nodes is counted, not only on Xray:
# - sing-box (roomkey's build): its stats API is switched on with the users,
#   and what it counted is banked through roomkey-agent;
# - mihomo: its controller is switched on (loopback, with a secret) for
#   roomkey-agent's sampler, whose running totals are banked by what they grew,
#   once each, a new epoch counting from zero;
# - an official sing-box counts nobody, and is not reported as counting;
# - with no users left, both APIs go again.

set -euo pipefail

RK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

# a copy of lib/ whose core restarts only merge the accounts, as the real ones do first
cp -R "$RK_ROOT/lib" "$tmp_dir/lib"
echo 'sb_test_restart() { rk_users_inject sing-box; }' > "$tmp_dir/lib/singbox/core.sh"
echo 'mh_test_restart() { rk_users_inject mihomo; }'   > "$tmp_dir/lib/mihomo/core.sh"
cat > "$tmp_dir/lib/traffic.sh" <<'EOF'
_trf_stats_enabled() { return 0; }
_trf_enable_stats() { return 0; }
_trf_timer_active() { return 0; }
_trf_install_timer() { return 0; }
EOF
export RK_ETC_DIR="$tmp_dir/etc" RK_AGENT_BIN="$tmp_dir/roomkey-agent"
mkdir -p "$RK_ETC_DIR"
source "$RK_ROOT/lib/common.sh"
# shellcheck disable=SC2034  # read by the sourced library
LIB_DIR="$tmp_dir/lib"
CFG_DIR="$tmp_dir/config"
# shellcheck disable=SC2034  # read by the sourced library
RK_STATE="$CFG_DIR/roomkey.state"
source "$RK_ROOT/lib/users.sh"
USERS_FILE="$CFG_DIR/users.json"
SINGBOX_CFG_DIR="$tmp_dir/sing-box"; MIHOMO_CFG_DIR="$tmp_dir/mihomo"
mkdir -p "$SINGBOX_CFG_DIR" "$MIHOMO_CFG_DIR"
SB="$SINGBOX_CFG_DIR/config.json"; MH="$MIHOMO_CFG_DIR/config.yaml"
echo '{"inbounds":[{"type":"vless","tag":"s-vless","users":[]}]}' > "$SB"
echo '{"listeners":[{"name":"m-vless","type":"vless","users":[]}]}' > "$MH"
_users_core_installed() { [[ "$1" == sing-box || "$1" == mihomo ]]; }

# sing-box: roomkey's build (it says it has the stats API), or an official one
SINGBOX_BIN="$tmp_dir/sing-box-bin"
sb_build() {
    printf '#!/bin/sh\necho "sing-box version 1.14.7"; echo "Tags: with_quic,with_utls%s"\n' "$1" > "$SINGBOX_BIN"
    chmod +x "$SINGBOX_BIN"
}
sb_build ",with_v2ray_api"
# roomkey-agent: its stats command answers 2000 bytes for bob since the last reset
cat > "$RK_AGENT_BIN" <<EOF
#!/bin/sh
[ "\$1" = stats ] || exit 2
case " \$* " in *" -h "*) echo "  -pattern string" >&2; exit 2 ;; esac
echo "\$*" >> "$tmp_dir/agent.calls"
echo '{"stat":[{"name":"user>>>${USERS_PREFIX}bob>>>traffic>>>downlink","value":1500},{"name":"user>>>${USERS_PREFIX}bob>>>traffic>>>uplink","value":500}]}'
EOF
chmod +x "$RK_AGENT_BIN"

fail() { echo "users-other-cores-usage: $*" >&2; exit 1; }
UUID=11111111-2222-4333-8444-555555555555
list='{"revision": 1, "users":[{"name":"bob","uuid":"'$UUID'","password":"bobpass12345","nodes":["*"],"enabled":true,"expires_at":null,"quota_bytes":null,"period":"p"}]}'
out=$(_users_cmd_import --json <<<"$list")
jq -e '.ok == true' <<<"$out" >/dev/null || fail "import: $out"

# the APIs are on, with the users, on loopback
jq -e --arg l "$USERS_SB_API" '.experimental.v2ray_api == {listen: $l, stats: {enabled: true, users: ["rku-bob"]}}' "$SB" >/dev/null \
    || fail "sing-box's stats API: $(jq -c .experimental "$SB")"
jq -e '.inbounds[0].users == [{name: "rku-bob", uuid: "'$UUID'"}]' "$SB" >/dev/null || fail "sing-box: bob not merged"
secret=$(jq -r '.secret' "$MH")
jq -e --arg l "$USERS_MH_API" '."external-controller" == $l and (.secret | test("^[A-Za-z0-9]{40}$"))' "$MH" >/dev/null \
    || fail "mihomo's controller: $(jq -c '{c: ."external-controller", s: .secret}' "$MH")"
jq -e --arg s "$secret" --arg u "http://$USERS_MH_API" '. == {url: $u, secret: $s}' "$USERS_MH_API_FILE" >/dev/null \
    || fail "the sampler's file does not name the controller"
[[ "$(stat -c %a "$USERS_MH_API_FILE" 2>/dev/null || stat -f %Lp "$USERS_MH_API_FILE")" == 600 ]] || fail "the controller's secret is readable by others"

# the secret stays the same across merges (the sampler keeps working)
rk_users_inject mihomo
[[ "$(jq -r .secret "$MH")" == "$secret" ]] || fail "the secret changed on a merge"

counter() { jq --arg n bob '.users[] | select(.name == $n) | .counter_bytes' <<<"$1"; }
_USERS_LOCKED=""
# sing-box 2000; mihomo's sampler at 700 for bob (and some owner traffic, nobody's)
echo '{"epoch":"0000000001-aaaaaa","at":1,"users":{"rku-bob":700,"owner":99}}' > "$USERS_MH_USAGE"
out=$(_users_cmd_usage --json)
[[ "$(counter "$out")" == 2700 ]] || fail "first report: $(counter "$out"), want 2700"
grep -q -- "-core sing-box -s $USERS_SB_API -pattern user>>>rku- -reset" "$tmp_dir/agent.calls" || fail "sing-box not asked with a reset"
jq -e '.metered == ["xray", "sing-box", "mihomo"]' <<<"$out" >/dev/null || fail "metered: $(jq -c .metered <<<"$out")"

# same epoch: only what it grew by (1000 - 700); sing-box another 2000
echo '{"epoch":"0000000001-aaaaaa","at":2,"users":{"rku-bob":1000}}' > "$USERS_MH_USAGE"
out=$(_users_cmd_usage --json)
[[ "$(counter "$out")" == 5000 ]] || fail "second report: $(counter "$out"), want 5000"
# the same totals read again add nothing from mihomo
out=$(_users_cmd_usage --json)
[[ "$(counter "$out")" == 7000 ]] || fail "third report: $(counter "$out"), want 7000 (sing-box only)"
# the sampler started over (new epoch): its totals count from zero; a TUIC user is keyed by UUID
echo '{"epoch":"0000000002-bbbbbb","at":3,"users":{"rku-bob":40,"'$UUID'":10}}' > "$USERS_MH_USAGE"
out=$(_users_cmd_usage --json)
[[ "$(counter "$out")" == 9050 ]] || fail "new epoch: $(counter "$out"), want 9050"
jq -e '.users[] | select(.name == "bob") | .used_bytes == 9050' <<<"$out" >/dev/null || fail "this period's use differs from the counter"

# an official sing-box: not counting, not reported, and its API goes at the next merge
sb_build ""
out=$(_users_cmd_usage --json)
jq -e '.metered == ["xray", "mihomo"]' <<<"$out" >/dev/null || fail "official sing-box reported as counting: $(jq -c .metered <<<"$out")"
rk_users_inject sing-box
jq -e '.experimental == null' "$SB" >/dev/null || fail "official sing-box kept the stats API (it would refuse the config)"
users_counting_refresh
jq -e '.experimental == null' "$SB" >/dev/null || fail "refresh put the stats API back on an official sing-box"
sb_build ",with_v2ray_api"
users_counting_refresh
jq -e '.experimental.v2ray_api.stats.users == ["rku-bob"]' "$SB" >/dev/null || fail "refresh did not switch counting on for roomkey's build"

# an older roomkey-agent: nothing to ask the APIs with, nothing switched on
mv "$RK_AGENT_BIN" "$RK_AGENT_BIN.new"
printf '#!/bin/sh\necho "roomkey-agent: unknown command" >&2; exit 1\n' > "$RK_AGENT_BIN"; chmod +x "$RK_AGENT_BIN"
out=$(_users_cmd_usage --json)
jq -e '.metered == ["xray"]' <<<"$out" >/dev/null || fail "an old agent: $(jq -c .metered <<<"$out")"
mv -f "$RK_AGENT_BIN.new" "$RK_AGENT_BIN"

# no users left: both APIs and the sampler's file go
out=$(_users_cmd_purge --json)
jq -e '.ok == true' <<<"$out" >/dev/null || fail "purge: $out"
jq -e '.experimental == null' "$SB" >/dev/null || fail "sing-box's stats API stayed with no users"
jq -e 'has("external-controller") or has("secret") | not' "$MH" >/dev/null || fail "mihomo's controller stayed with no users"
[[ ! -e "$USERS_MH_API_FILE" ]] || fail "the sampler's file stayed with no users"

echo "ok: users' traffic on sing-box (roomkey's build) and mihomo nodes is counted; the APIs come and go with the users"
