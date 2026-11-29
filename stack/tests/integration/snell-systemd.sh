#!/bin/bash
# Standalone Snell and ss-rust from the menus on systemd: the official builds
# (dl.nssurge.com, shadowsocks-rust's GitHub releases) run as roomkey's own
# units. No third-party install script is downloaded or run.
cd /opt/roomkey || exit 1
export TERM=dumb
PASS=0; FAIL=0; FAILS=()
ok()  { PASS=$((PASS+1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL+1)); FAILS+=("$*"); echo "  FAIL $*"; }
sec() { echo; echo "=== $*"; }
chk() { local d="$1"; shift; if "$@" >/tmp/chk.out 2>&1; then ok "$d"; else bad "$d"; tail -6 /tmp/chk.out | sed 's/^/       /'; fi; }
CONF=/etc/snell/users/snell-main.conf
sport() { awk -F: '/^listen/ { gsub(/[^0-9]/,"",$NF); print $NF; exit }' $CONF; }
spsk()  { sed -n 's/^psk = //p' $CONF; }
listening() { local i; for i in $(seq 1 20); do ss -Hltn "sport = :$1" | grep -q . && return 0; sleep 1; done; return 1; }

sec "install.sh"
chk "install.sh" bash -c "printf '1\n0\n0\n0\n0\n' | timeout 900 bash install.sh"

sec "Snell from the menu"
out=$(bash -c "source lib/snell.sh; snell_install" </dev/null 2>&1); rc=$?
[[ $rc == 0 ]] && ok "snell_install exit 0" || { bad "snell_install exit $rc"; echo "$out" | tail -12 | sed 's/^/       /'; }
chk "the official binary" test -x /usr/local/bin/snell-server
chk "roomkey's own unit" grep -q 'managed by roomkey' /etc/systemd/system/snell.service
chk "the unit runs snell-main.conf" grep -q "ExecStart=/usr/local/bin/snell-server -c $CONF" /etc/systemd/system/snell.service
chk "snell active" systemctl is-active --quiet snell
chk "port $(sport) listening" listening "$(sport)"
grep -q "version = 5" <<<"$out" && ok "Surge line printed (version = 5)" || bad "no Surge line"
P0=$(sport); K0=$(spsk)
chk "snell_update" bash -c "source lib/snell.sh; snell_update </dev/null"
[[ $(sport) == "$P0" && $(spsk) == "$K0" ]] && ok "update kept port and PSK" || bad "update changed port/PSK"
chk "listening after update" listening "$P0"

sec "ss-rust from the menu"
out=$(bash -c "source lib/ssrust.sh; ssrust_install" </dev/null 2>&1); rc=$?
[[ $rc == 0 ]] && ok "ssrust_install exit 0" || { bad "ssrust_install exit $rc"; echo "$out" | tail -12 | sed 's/^/       /'; }
chk "the official binary" test -x /usr/local/bin/ss-rust
chk "roomkey's own unit" grep -q 'managed by roomkey' /etc/systemd/system/ss-rust.service
chk "ss-rust active" systemctl is-active --quiet ss-rust
SP=$(jq -r .server_port /etc/ss-rust/config.json)
chk "port $SP listening" listening "$SP"
chk "config is root-only" bash -c '[[ $(stat -c %a /etc/ss-rust/config.json) == 600 ]]'
PW=$(jq -r .password /etc/ss-rust/config.json)
chk "ssrust_update" bash -c "source lib/ssrust.sh; ssrust_update </dev/null"
[[ $(jq -r .server_port /etc/ss-rust/config.json) == "$SP" && $(jq -r .password /etc/ss-rust/config.json) == "$PW" ]] \
    && ok "update kept port and key" || bad "update changed port/key"
chk "listening after update" listening "$SP"

sec "nothing from a third party"
grep -q 'raw.githubusercontent.com' lib/snell.sh lib/ssrust.sh && bad "snell.sh / ssrust.sh still fetch a script" || ok "snell.sh and ssrust.sh fetch no script"

sec "uninstall"
chk "snell_uninstall" bash -c "source lib/snell.sh; snell_uninstall <<<\$'y\n'"
chk "ssrust_uninstall" bash -c "source lib/ssrust.sh; ssrust_uninstall <<<\$'y\n'"
[[ -e /etc/systemd/system/snell.service || -e /usr/local/bin/snell-server ]] && bad "snell left" || ok "snell removed"
[[ -e /etc/systemd/system/ss-rust.service || -e /usr/local/bin/ss-rust ]] && bad "ss-rust left" || ok "ss-rust removed"

echo; echo "=== RESULT: $PASS ok, $FAIL failed"
for f in "${FAILS[@]}"; do echo "  - $f"; done

exit $(( FAIL > 0 ))
