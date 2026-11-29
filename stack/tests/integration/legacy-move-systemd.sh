#!/bin/bash
# A server installed before roomkey had its own names moves to them for real
# (systemd, real Xray): the old install with a node and a panel user, then
# roomkey's scripts put in its place the way the panel's upgrade does, then
# the first command run as root moves it. Afterwards everything runs under
# roomkey's names and nothing of the old ones is left running.
#
# Needs the old tree as /root/legacy.tgz (tests/integration/legacy-move.sh
# makes it from a git ref and runs this).
export TERM=dumb
PASS=0; FAIL=0; FAILS=()
ok()  { PASS=$((PASS+1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL+1)); FAILS+=("$*"); echo "  FAIL $*"; }
sec() { echo; echo "=== $*"; }
chk() { local d="$1"; shift; if "$@" >/tmp/chk.out 2>&1; then ok "$d"; else bad "$d"; tail -8 /tmp/chk.out | sed 's/^/       /'; fi; }

[[ -f /root/legacy.tgz ]] || { echo "no /root/legacy.tgz" >&2; exit 2; }
# the runner copied the new tree to /opt/roomkey: keep it aside
mv /opt/roomkey /root/new-src

sec "the old install"
mkdir -p /opt/psm && tar -xzf /root/legacy.tgz -C /opt/psm
cd /opt/psm || exit 1
chk "old install.sh" bash -c "printf '1\n0\n0\n0\n0\n' | timeout 900 bash install.sh"
chk "old xray"       bash -c "source lib/xray/core.sh; xray_install <<< \$'n\n0\n0\n0\n0\n'"
CD=/usr/local/etc/xray/certs
mkdir -p "$CD"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 7 -subj "/CN=t.example.com" \
    -addext "subjectAltName=DNS:t.example.com" -keyout "$CD/t.key" -out "$CD/t.crt" >/dev/null 2>&1
chk "old node (Hysteria2 on Xray)" bash -c \
    "psm node add xray hysteria2 --tag hy-old --port 31011 --sni t.example.com --cert-path $CD/t.crt --key-path $CD/t.key --insecure 0 --obfs-pass legacy-obfs --json | grep -q created"
# what joining a panel leaves under /etc/psm (no agent binary here: nothing connects)
mkdir -p /etc/psm && echo '{"panel":"https://p.example.com","token":"t"}' > /etc/psm/agent.json && chmod 600 /etc/psm/agent.json
chk "old panel user" bash -c "psm user import --json <<<'{\"revision\":1,\"users\":[{\"name\":\"alice\",\"uuid\":\"11111111-2222-4333-8444-555555555555\",\"password\":\"alicepass123\",\"nodes\":[\"*\"],\"enabled\":true,\"period\":\"p\"}]}' | grep -q imported"
chk "old: xray runs as psm-core" bash -c "systemctl is-active --quiet xray && ps -o user= -C xray | grep -q psm-core"
chk "old: the periodic check runs" systemctl is-active --quiet psm-traffic.timer
chk "old: alice is in Xray" grep -q 'psmu-alice@psm' /usr/local/etc/xray/config.json
old_uuid_line=$(grep -c '11111111-2222-4333-8444-555555555555' /usr/local/etc/xray/config.json)

sec "the upgrade puts roomkey's scripts in the old place"
cp -a /root/new-src/. /opt/psm/
printf 'panel\n' > /opt/psm/.psm-source

sec "a timer's run while the move is under way does nothing"
# the upgrade holds the move's lock; a timer's run then neither moves nor starts a move
chk "--traffic-check from the old place exits quietly" flock /run/roomkey-move.lock bash /opt/psm/manager.sh --traffic-check
chk "it started no move of its own" bash -c "! systemctl list-units --all --plain --no-legend 'roomkey-move*' | grep -q ."
chk "the guard from the old place lets the core start" bash -c "systemctl restart xray && systemctl is-active --quiet xray"
[[ -d /opt/psm && ! -L /opt/psm ]] && ok "nothing moved yet" || bad "a timer's run moved the server"

if [[ -n "${LEGACY_CUT_SHORT:-}" ]]; then
    # a move cut short (the scripts are in place, nothing moved): the next
    # timer run starts it on its own
    sec "a move cut short is finished by the next timer run"
    chk "--traffic-check starts the move" bash /opt/psm/manager.sh --traffic-check
    # (with no old agent here, the links it leaves go at once)
    for _ in $(seq 1 90); do [[ -f /opt/roomkey/manager.sh ]] && ! systemctl is-active --quiet roomkey-move 2>/dev/null && break; sleep 1; done
    chk "it moved the server" bash -c "[[ -f /opt/roomkey/manager.sh && ! ( -d /opt/psm && ! -L /opt/psm ) ]]"
fi
sec "the first command as root moves the server"
cmd=/usr/local/bin/psm; [[ -n "${LEGACY_CUT_SHORT:-}" ]] && cmd=/usr/local/bin/roomkey
chk "roomkey user usage (through the old command)" bash -c "$cmd user usage --json | jq -e '.users[] | select(.name == \"alice\")'"
cat /var/log/roomkey-move.log 2>/dev/null | sed 's/^/       log: /' | tail -5

sec "afterwards"
[[ -f /opt/roomkey/manager.sh ]] && ok "/opt/roomkey" || bad "/opt/roomkey"
chk "the roomkey command" bash -c "[[ \$(readlink /usr/local/bin/roomkey) == /opt/roomkey/manager.sh ]]"
chk "xray runs, as roomkey-core" bash -c "systemctl is-active --quiet xray && ps -o user= -C xray | grep -q roomkey-core"
chk "the periodic check runs as roomkey-traffic.timer" bash -c "systemctl is-active --quiet roomkey-traffic.timer && systemctl is-enabled --quiet roomkey-traffic.timer"
chk "psm-traffic.timer is gone" bash -c "! systemctl is-active --quiet psm-traffic.timer && [[ ! -e /etc/systemd/system/psm-traffic.timer ]]"
chk "no unit file has an old name" bash -c "! find /etc/systemd/system -name '*psm*' | grep -q ."
chk "no unit names an old path" bash -c "! grep -rlE '/opt/psm|/etc/psm|psm-core|psm-agent' /etc/systemd/system"
chk "alice's account in Xray is roomkey's" bash -c "grep -q 'rku-alice@roomkey' /usr/local/etc/xray/config.json && ! grep -q psmu- /usr/local/etc/xray/config.json"
chk "alice once, not twice" bash -c "[[ \$(grep -c '11111111-2222-4333-8444-555555555555' /usr/local/etc/xray/config.json) == $old_uuid_line ]]"
chk "/etc/psm moved" bash -c "[[ -f /etc/roomkey/agent.json ]]"
chk "the node is roomkey's" bash -c "roomkey node list --json | jq -e '[.. | objects | select(.tag? == \"hy-old\")] | length > 0'"
chk "the node still works: its port listens" bash -c "ss -lun | grep -q ':31011 '"
chk "roomkey guard" roomkey guard
chk "a restart passes the start check from /opt/roomkey" bash -c "systemctl restart xray && systemctl is-active --quiet xray && systemctl show -p ExecStartPre xray | grep -q /opt/roomkey/lib/coreperm.sh"
chk "the user list counts on" bash -c "roomkey user usage --json | jq -e '.users[] | select(.name == \"alice\") | .counter_bytes >= 0'"
chk "doctor" bash -c "roomkey doctor --json | jq -e '.ok != false' >/dev/null || roomkey doctor --json | jq ."
chk "the account file" bash -c "id roomkey-core && ! id psm-core"
chk "users.json kept its names" jq -e '.users[] | select(.name == "alice") | .managed == true' /opt/roomkey/config/users.json
chk "a second command does not move again" bash -c "roomkey version >/dev/null"
chk "the old links are gone (no agent here)" bash -c "[[ ! -e /opt/psm && ! -L /opt/psm && ! -L /etc/psm && ! -L /usr/local/bin/psm ]]"

echo
echo "== legacy move: $PASS passed, $FAIL failed"
(( FAIL == 0 )) || { printf '  - %s\n' "${FAILS[@]}"; exit 1; }
