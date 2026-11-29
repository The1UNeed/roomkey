#!/bin/bash
# Standalone Snell on Alpine: the official snell-server cannot run on musl, so
# roomkey refuses it there (Snell on Alpine is a sing-box or mihomo node) and
# never pulls a third-party image. A Docker install made by an older roomkey is
# still recognized: it is not updated, and uninstall removes it.
cd /opt/roomkey || exit 1
export TERM=dumb
PASS=0; FAIL=0; FAILS=()
ok()  { PASS=$((PASS+1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL+1)); FAILS+=("$*"); echo "  FAIL $*"; }
sec() { echo; echo "=== $*"; }
chk() { local d="$1"; shift; if "$@" >/tmp/chk.out 2>&1; then ok "$d"; else bad "$d"; tail -6 /tmp/chk.out | sed 's/^/       /'; fi; }
L() { bash -c "source lib/snell.sh; $*"; }

sec "install.sh"
chk "install.sh" bash -c "printf '1\n0\n0\n0\n0\n' | timeout 900 bash install.sh"

sec "snell_install on Alpine refuses"
out=$(L "snell_install" </dev/null 2>&1); rc=$?
[[ $rc != 0 ]] && ok "snell_install refuses (exit $rc)" || bad "snell_install succeeded on musl"
grep -qi 'musl' <<<"$out" && ok "says why (musl)" || { bad "no reason shown"; echo "$out" | tail -6 | sed 's/^/       /'; }
command -v docker >/dev/null && bad "docker was installed" || ok "no docker installed"
[[ -e /etc/init.d/snell ]] && bad "a snell service was written" || ok "no snell service"

sec "a Docker install from an older roomkey"
mkdir -p /etc/snell/users
printf '[snell-server]\nlisten = 0.0.0.0:23456\npsk = legacypsk1234\n' >/etc/snell/users/snell-main.conf
printf '#!/sbin/openrc-run\ncommand_args="run --rm --name roomkey-snell jinqians/snell-server:v5"\n' >/etc/init.d/snell
chmod 755 /etc/init.d/snell
chk "recognized as installed" L "_snell_installed && _snell_is_docker"
out=$(L "snell_update" </dev/null 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'sing-box' <<<"$out" && ok "update refuses and points at sing-box / mihomo" || bad "update: exit $rc: $out"
chk "snell_uninstall" L "snell_uninstall <<<\$'y\n'"
[[ -e /etc/init.d/snell ]] && bad "init script left" || ok "init script removed"
[[ -e /etc/snell ]] && bad "/etc/snell left" || ok "/etc/snell removed"

echo; echo "=== RESULT: $PASS ok, $FAIL failed"
for f in "${FAILS[@]}"; do echo "  - $f"; done

exit $(( FAIL > 0 ))
