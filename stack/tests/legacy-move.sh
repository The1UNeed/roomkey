#!/usr/bin/env bash
# lib/legacy.sh on a fake server from before the rename (RK_LEGACY_FS: no init
# system, no firewall): what moves, what is rewritten, and what is left alone —
# the names in the stores are the panel's.

set -euo pipefail

RK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
R="$tmp_dir/root"

fail() { echo "legacy-move: $*" >&2; exit 1; }

# ── a server as the old install left it ──────────────────────────────────────
mkdir -p "$R/opt/psm/config/nodes" "$R/opt/psm/lib" "$R/etc/psm/certs" "$R/etc/systemd/system/multi-user.target.wants" \
    "$R/etc/systemd/system/nginx.service.d" "$R/usr/local/etc/xray" "$R/etc/nginx/conf.d" "$R/etc/cron.d" "$R/usr/local/bin" \
    "$R/var/www/psm-camouflage/psm-sub/tok" "$R/root/.acme.sh/n1.example.com" "$R/etc/fail2ban/jail.d" "$R/etc/ssh"
echo '#!/bin/bash' > "$R/opt/psm/manager.sh"
printf 'panel\n' > "$R/opt/psm/.psm-source"
# a user and a node whose names happen to look like the old prefix: the panel's names, kept
cat > "$R/opt/psm/config/users.json" <<'EOF'
{"users":[{"name":"psm-fan","uuid":"u","password":"p","managed":true,"counter_bytes":5}]}
EOF
cat > "$R/opt/psm/config/nodes/xray.json" <<'EOF'
{"tag":"psm-hk","cert":"/etc/psm/certs/x.crt","key":"/etc/psm/certs/x.key"}
EOF
echo '{"panel":"https://p.example.com","token":"t","psm":"/usr/local/bin/psm"}' > "$R/etc/psm/agent.json"
echo 'KEY psm-' > "$R/etc/psm/certs/x.key"
echo bin > "$R/usr/local/bin/psm-agent"; chmod 755 "$R/usr/local/bin/psm-agent"
ln -s /opt/psm/manager.sh "$R/usr/local/bin/psm"
cat > "$R/etc/systemd/system/psm-agent.service" <<'EOF'
[Service]
ExecStart=/usr/local/bin/psm-agent run
EOF
ln -s /etc/systemd/system/psm-agent.service "$R/etc/systemd/system/multi-user.target.wants/psm-agent.service"
cat > "$R/etc/systemd/system/xray.service" <<'EOF'
[Service]
User=psm-core
ExecStartPre=+/bin/bash /opt/psm/lib/coreperm.sh xray
ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json
EOF
echo '[Service]' > "$R/etc/systemd/system/nginx.service.d/psm-forwards.conf"
echo '* * * * * root /opt/psm/manager.sh --traffic-check >/dev/null 2>&1' > "$R/etc/cron.d/psm-traffic"
cat > "$R/usr/local/etc/xray/config.json" <<'EOF'
{"routing":{"rules":[{"ruleTag":"psm-abuse-bt","outboundTag":"blocked"}]},
 "inbounds":[{"tag":"psm-hk","settings":{"clients":[{"id":"u","email":"psmu-psm-fan@psm"}]},
 "streamSettings":{"tlsSettings":{"certificates":[{"certificateFile":"/etc/psm/certs/x.crt"}]}}}]}
EOF
mkdir -p "$R/etc/nginx/stream.d"
printf '# PSM:ENTRIES:BEGIN\n    psm-fan.example.com 127.0.0.1:20001;\n# PSM:ENTRIES:END\n' > "$R/etc/nginx/stream.d/00-sni-map.conf"
echo '# was stream.conf' > "$R/etc/nginx/conf.d/stream.conf.psm-disabled"
printf 'psm_lang=en\nsni_engine=xray\n' > "$R/opt/psm/config/psm.state"
touch "$R/opt/psm/.psm-users.lock"; mkdir -p "$R/opt/psm/.psm-restore"; touch "$R/opt/psm/.psm-restore/incomplete"
cat > "$R/etc/nginx/conf.d/stream.conf" <<'EOF'
# PSM-managed
map $ssl_preread_server_name $psm_backend { default 127.0.0.1:1; }
root /var/www/psm-camouflage;
EOF
echo '[psm-sshd]' > "$R/etc/fail2ban/jail.d/psm-sshd.conf"
printf 'Port 22\n# PSM-SSH-HARDENING-BEGIN\nPasswordAuthentication no\n# PSM-SSH-HARDENING-END\n' > "$R/etc/ssh/sshd_config"
printf 'root:x:0:0::/root:/bin/bash\npsm-core:x:990:990::/nonexistent:/usr/sbin/nologin\n' > "$R/etc/passwd"
printf 'root:x:0:\npsm-core:x:990:\n' > "$R/etc/group"
reload='id -u psm-core >/dev/null 2>&1 && chgrp psm-core /etc/nginx/ssl/n1/privkey.pem; /bin/bash /opt/psm/lib/nginx_forwards.sh && systemctl reload nginx'
cat > "$R/root/.acme.sh/n1.example.com/n1.example.com.conf" <<EOF
Le_Domain='n1.example.com'
Le_RealKeyPath='/etc/psm/certs/n1.key'
Le_ReloadCmd='__ACME_BASE64__START_$(printf '%s' "$reload" | base64 | tr -d '\n')__ACME_BASE64__END_'
EOF

# ── the move ─────────────────────────────────────────────────────────────────
export RK_LEGACY_FS="$R"
source "$RK_ROOT/lib/legacy.sh"
rk_legacy_present || fail "the old layout was not recognised"
rk_legacy_move 2>"$tmp_dir/log" || fail "the move failed: $(cat "$tmp_dir/log")"
[[ -z "${LEGACY_DEBUG:-}" ]] || cat "$tmp_dir/log" >&2

# directories and binaries
[[ -f "$R/opt/roomkey/manager.sh" ]] || fail "/opt/psm did not move"
[[ -L "$R/opt/psm" ]] || fail "/opt/psm should be a link while the old code may still run"
rk_legacy_present && fail "the moved layout still counts as old"
[[ -f "$R/etc/roomkey/agent.json" && -L "$R/etc/psm" ]] || fail "/etc/psm did not move (or no link was left for the old agent)"
[[ -x "$R/usr/local/bin/roomkey-agent" && ! -e "$R/usr/local/bin/psm-agent" ]] || fail "the agent binary"
[[ "$(readlink "$R/usr/local/bin/roomkey")" == /opt/roomkey/manager.sh ]] || fail "the roomkey command"
[[ -d "$R/var/www/roomkey-camouflage/roomkey-sub/tok" ]] || fail "the camouflage site and its subscription folder"
[[ -f "$R/opt/roomkey/config/roomkey.state" && -f "$R/opt/roomkey/.roomkey-source" ]] || fail "roomkey's own files in the store"

# units: renamed, enablement kept, contents rewritten
[[ -f "$R/etc/systemd/system/roomkey-agent.service" && ! -e "$R/etc/systemd/system/psm-agent.service" ]] || fail "agent unit"
grep -q '^ExecStart=/usr/local/bin/roomkey-agent run$' "$R/etc/systemd/system/roomkey-agent.service" || fail "agent unit content"
[[ "$(readlink "$R/etc/systemd/system/multi-user.target.wants/roomkey-agent.service")" == /etc/systemd/system/roomkey-agent.service ]] \
    || fail "the agent's enablement link"
grep -q '^User=roomkey-core$' "$R/etc/systemd/system/xray.service" || fail "xray unit user"
grep -q 'ExecStartPre=+/bin/bash /opt/roomkey/lib/coreperm.sh xray' "$R/etc/systemd/system/xray.service" || fail "xray unit start check"
[[ -f "$R/etc/systemd/system/nginx.service.d/roomkey-forwards.conf" ]] || fail "nginx drop-in"
grep -q '/opt/roomkey/manager.sh --traffic-check' "$R/etc/cron.d/roomkey-traffic" || fail "cron"

# configs only roomkey writes: every name
grep -q '"email":"rku-psm-fan@roomkey"' "$R/usr/local/etc/xray/config.json" || fail "xray accounts: $(cat "$R/usr/local/etc/xray/config.json")"
grep -q '/etc/roomkey/certs/x.crt' "$R/usr/local/etc/xray/config.json" || fail "xray cert path"
grep -q '"tag":"psm-hk"' "$R/usr/local/etc/xray/config.json" || fail "a node's tag in the core's config changed"
grep -q '"ruleTag":"roomkey-abuse-bt"' "$R/usr/local/etc/xray/config.json" || fail "the abuse rule's tag"
grep -q 'roomkey-managed' "$R/etc/nginx/conf.d/stream.conf" && grep -q '\$rk_backend' "$R/etc/nginx/conf.d/stream.conf" \
    && grep -q '/var/www/roomkey-camouflage' "$R/etc/nginx/conf.d/stream.conf" || fail "nginx: $(cat "$R/etc/nginx/conf.d/stream.conf")"
# the SNI map's markers (nginx.sh finds its entries by them); a domain in it is the panel's
grep -q '^# roomkey:ENTRIES:BEGIN$' "$R/etc/nginx/stream.d/00-sni-map.conf" && grep -q '^# roomkey:ENTRIES:END$' "$R/etc/nginx/stream.d/00-sni-map.conf" \
    && grep -q 'psm-fan.example.com' "$R/etc/nginx/stream.d/00-sni-map.conf" || fail "SNI map: $(cat "$R/etc/nginx/stream.d/00-sni-map.conf")"
[[ -f "$R/etc/nginx/conf.d/stream.conf.roomkey-disabled" ]] || fail "the disabled stream.conf keeps roomkey's name"
grep -qx 'rk_lang=en' "$R/opt/roomkey/config/roomkey.state" && grep -qx 'sni_engine=xray' "$R/opt/roomkey/config/roomkey.state" || fail "state keys"
[[ ! -e "$R/opt/roomkey/.psm-users.lock" && -f "$R/opt/roomkey/.roomkey-restore/incomplete" ]] || fail "lock and restore marks"
[[ -f "$R/etc/fail2ban/jail.d/roomkey-sshd.conf" ]] && grep -q 'roomkey-sshd' "$R/etc/fail2ban/jail.d/roomkey-sshd.conf" || fail "fail2ban"
grep -q 'RK-SSH-HARDENING-BEGIN' "$R/etc/ssh/sshd_config" && grep -q '^Port 22$' "$R/etc/ssh/sshd_config" || fail "sshd markers"

# the stores: paths only — the panel's names stay exactly as they were
jq -e '.users[0].name == "psm-fan" and .users[0].counter_bytes == 5' "$R/opt/roomkey/config/users.json" >/dev/null || fail "a user's name changed"
jq -e '.tag == "psm-hk" and .cert == "/etc/roomkey/certs/x.crt"' "$R/opt/roomkey/config/nodes/xray.json" >/dev/null || fail "node store: $(cat "$R/opt/roomkey/config/nodes/xray.json")"
grep -q '"/usr/local/bin/roomkey"' "$R/etc/roomkey/agent.json" || fail "agent config path"
[[ "$(cat "$R/etc/roomkey/certs/x.key")" == 'KEY psm-' ]] || fail "a key file was rewritten"

# the cores' user, same ids
grep -q '^roomkey-core:x:990:990:' "$R/etc/passwd" && grep -q '^roomkey-core:x:990:$' "$R/etc/group" || fail "core user"

# acme.sh: install paths and the encoded reload command
grep -q "Le_RealKeyPath='/etc/roomkey/certs/n1.key'" "$R/root/.acme.sh/n1.example.com/n1.example.com.conf" || fail "acme key path"
b64=$(sed -nE "s/^Le_ReloadCmd='__ACME_BASE64__START_(.*)__ACME_BASE64__END_'$/\1/p" "$R/root/.acme.sh/n1.example.com/n1.example.com.conf")
dec=$(printf '%s' "$b64" | base64 -d)
[[ "$dec" == *"chgrp roomkey-core"* && "$dec" == *"/opt/roomkey/lib/nginx_forwards.sh"* && "$dec" != *psm* ]] || fail "acme reload command: $dec"

# a second run changes nothing and does not fail
before=$(cd "$R" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null | md5sum)
rk_legacy_move 2>/dev/null || fail "a second run failed"
after=$(cd "$R" && find . -print0 | sort -z | xargs -0 ls -ld 2>/dev/null | md5sum)
[[ "$before" == "$after" ]] || fail "a second run changed something"

# a move cut short after /opt/psm moved: its mark makes it count as unfinished,
# and running it again finishes what was left
rk_legacy_present && fail "a finished move still counts as unfinished"
# (the first try had stopped the traffic timer: the mark holds it)
printf 'psm-traffic.timer\n' > "$R/opt/roomkey/.roomkey-moving"
printf '[Service]\nExecStart=/opt/psm/manager.sh --hop\n' > "$R/etc/systemd/system/psm-hop.service"
rk_legacy_present || fail "a move cut short (mark left) does not count as unfinished"
_lg_start_units() { printf '%s\n' "$1" > "$tmp_dir/started"; }
rk_legacy_move 2>/dev/null || fail "taking up a move cut short failed"
grep -qx 'psm-traffic.timer' "$tmp_dir/started" || fail "what the first try stopped does not come back: $(cat "$tmp_dir/started" 2>/dev/null)"
[[ -f "$R/etc/systemd/system/roomkey-hop.service" && ! -e "$R/etc/systemd/system/psm-hop.service" ]] \
    && grep -q '/opt/roomkey/manager.sh --hop' "$R/etc/systemd/system/roomkey-hop.service" || fail "the rest of a move cut short"
[[ ! -e "$R/opt/roomkey/.roomkey-moving" ]] && ! rk_legacy_present || fail "the mark stays after the move is finished"

# the list in the mark is never lost: a try that cannot write it stops before
# anything changes, and the list it had stays
printf 'psm-traffic.timer\n' > "$R/opt/roomkey/.roomkey-moving"
mkdir "$R/opt/roomkey/.roomkey-moving.new"   # the write fails
if rk_legacy_move 2>/dev/null; then fail "a move that could not write its mark went on"; fi
grep -qx 'psm-traffic.timer' "$R/opt/roomkey/.roomkey-moving" || fail "the mark's list was lost"
rmdir "$R/opt/roomkey/.roomkey-moving.new"; rm -f "$R/opt/roomkey/.roomkey-moving"
# nor when the mark itself is not a plain file (nothing stops)
mkdir "$R/opt/roomkey/.roomkey-moving"
_lg_stop_units() { echo stopped > "$tmp_dir/stopped"; }
if rk_legacy_move 2>/dev/null; then fail "a move whose mark is a directory went on"; fi
[[ ! -e "$tmp_dir/stopped" ]] || fail "a move whose mark is a directory stopped units"
rmdir "$R/opt/roomkey/.roomkey-moving"

# cleanup: the old code link goes; the agent links stay while the agent is old
RK_LEGACY_AGENT=0.16.0
printf '#!/bin/sh\necho 0.15.0\n' > "$R/usr/local/bin/roomkey-agent"
rk_legacy_cleanup
[[ ! -e "$R/opt/psm" && ! -L "$R/opt/psm" ]] || fail "the old code link stayed"
[[ -L "$R/etc/psm" && -L "$R/usr/local/bin/psm" ]] || fail "the links an old agent needs went too early"
printf '#!/bin/sh\necho 0.16.0\n' > "$R/usr/local/bin/roomkey-agent"
rk_legacy_cleanup
[[ ! -L "$R/etc/psm" && ! -L "$R/usr/local/bin/psm" ]] || fail "the old agent's links stayed after the upgrade"

# a backup taken before the rename restores with roomkey's names
B="$tmp_dir/bak/2026-11-01_pre-update"
mkdir -p "$B/psm_config" "$B/xray"
echo '{"users":[{"name":"psm-fan"}],"cert":"/etc/psm/certs/x.crt"}' > "$B/psm_config/users.json"
printf 'psm_lang=en\nsni_engine=xray\n' > "$B/psm_config/psm.state"
echo '{"clients":[{"email":"psmu-alice@psm"}],"tag":"psm-hk"}' > "$B/xray/config.json"
( source "$RK_ROOT/lib/backup.sh" 2>/dev/null; _restore_legacy_names "$B" )
[[ -d "$B/rk_config" && ! -e "$B/psm_config" ]] || fail "the backup's store folder"
jq -e '.users[0].name == "psm-fan" and .cert == "/etc/roomkey/certs/x.crt"' "$B/rk_config/users.json" >/dev/null || fail "backup store: $(cat "$B/rk_config/users.json")"
jq -e '.clients[0].email == "rku-alice@roomkey" and .tag == "psm-hk"' "$B/xray/config.json" >/dev/null || fail "backup xray: $(cat "$B/xray/config.json")"
[[ ! -e "$B/rk_config/psm.state" ]] && grep -qx 'rk_lang=en' "$B/rk_config/roomkey.state" && grep -qx 'sni_engine=xray' "$B/rk_config/roomkey.state" \
    || fail "the backup's state file: $(ls "$B/rk_config")"

echo "ok: a server from before the rename moves to roomkey's names; the panel's names in its stores stay"
