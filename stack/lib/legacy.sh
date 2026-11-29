#!/usr/bin/env bash
# legacy.sh — moves a server installed before roomkey had its own names
# (/opt/psm, the psm command, psm-agent, psm-* units, PSM_TRF …) to roomkey's.
#
# It runs once, as root, the first time roomkey's code runs from the old place.
# The usual way there is the panel's 升级 button: the old agent fetches the new
# scripts into /opt/psm and hands over to them (manager.sh agent upgrade), and
# manager.sh comes here before anything else. Then:
#
#   1. what runs on its own (psm-* timers and services, the agent) stops;
#      Xray's per-user counters are banked under the old names first
#   2. /opt/psm, /etc/psm, /var/log/psm, the camouflage site, psm-gost and the
#      binaries move to roomkey's names
#   3. the files that name the old ones are rewritten with lib/rebrand.sed:
#      units (and their enablement links), cron, nginx, fail2ban, sysctl,
#      limits, sshd markers, the cores' configs, saved firewall rules — and the
#      live firewall chains and comments, counters kept (iptables-save -c)
#   4. the stores (/opt/roomkey/config, /etc/roomkey) and acme.sh's renewal
#      settings get only their paths rewritten: names in them (users, tags)
#      are the panel's and must stay exactly as they are
#   5. psm-core becomes roomkey-core (same uid, so files stay readable)
#   6. the units come back under their new names, the cores restart on the
#      rewritten configs
#
# /opt/psm, /etc/psm and /usr/local/bin/psm stay behind as links until
# roomkey-agent itself is new (an old agent binary, renamed, still opens
# /etc/psm/agent.json and runs /usr/local/bin/psm); rk_legacy_cleanup removes
# them. Everything is idempotent: a move cut short is finished by the next run.
#
# RK_LEGACY_FS (tests only) puts every absolute path under a fake root and
# leaves the init system and firewall alone.

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

_LG="${RK_LEGACY_FS:-}"
RK_LEGACY_OLD_ROOT="${_LG}/opt/psm"
RK_LEGACY_NEW_ROOT="${_LG}/opt/roomkey"
RK_LEGACY_LOG="${_LG}/var/log/roomkey-move.log"

_lg_log() { printf '[roomkey move] %s\n' "$*" >&2; }

# Paths only: safe in stores, whose user names and tags are not ours to change.
_lg_paths_sed() {
    sed -E \
        -e 's#/opt/psm([^A-Za-z0-9_.-]|$)#/opt/roomkey\1#g' \
        -e 's#/etc/psm-gost#/etc/roomkey-gost#g' \
        -e 's#/etc/psm([^A-Za-z0-9_.-]|$)#/etc/roomkey\1#g' \
        -e 's#/var/log/psm([^A-Za-z0-9_.-]|$)#/var/log/roomkey\1#g' \
        -e 's#/var/log/psm-#/var/log/roomkey-#g' \
        -e 's#/var/www/psm-camouflage#/var/www/roomkey-camouflage#g' \
        -e 's#/usr/local/bin/psm-(agent|gost)#/usr/local/bin/roomkey-\1#g' \
        -e 's#/usr/local/bin/psm([^A-Za-z0-9_.-]|$)#/usr/local/bin/roomkey\1#g' \
        -e 's#/etc/mihomo/psm\.env#/etc/mihomo/roomkey.env#g' \
        -e 's#(^|[^A-Za-z0-9_-])psm-core([^A-Za-z0-9_-]|$)#\1roomkey-core\2#g' \
        -e 's#(^|[^A-Za-z0-9_-])psm-core([^A-Za-z0-9_-]|$)#\1roomkey-core\2#g'   # twice: "psm-core:psm-core"
}

# Everything roomkey renamed (lib/rebrand.sed): for files that hold nothing
# but roomkey's own words (units, cron, sysctl, fail2ban, sshd markers).
_lg_full_sed() { sed -E -f "$LIB_DIR/rebrand.sed"; }

# The cores', nginx's and the firewall's configs also hold the panel's names
# (node tags, user names, domains), which may contain anything: only the exact
# names roomkey itself wrote there change, and the paths.
_lg_core_sed() {
    local L='(^|[^A-Za-z0-9_.-])' E='([^A-Za-z0-9_-]|$)'
    _lg_paths_sed | sed -E \
        -e "s#${L}psmu-#\\1rku-#g" \
        -e "s#@psm${E}#@roomkey\\1#g" \
        -e "s#${L}psm-(in|out|pause|abuse)-#\\1roomkey-\\2-#g" \
        -e "s#${L}psm-(hop|allow|sub|provider|camouflage|snell|gost|vpngate|vpngate-up|vpngate-down|honeypot|honeypot-alert|forwards|disabled|core|local)${E}#\\1roomkey-\\2\\3#g" \
        -e "s#[\$]psm_(backend|rules)${E}#\$rk_\\1\\2#g" \
        -e "s#${L}PSM_TRF${E}#\\1RK_TRF\\2#g" \
        -e "s#${L}PSM-(managed|owned|written)#\\1roomkey-\\2#g" \
        -e "s#${L}PSM-(HONEYPOT|PORT|HANDLER|WARN)${E}#\\1RK-\\2\\3#g" \
        -e "s#${L}psm\\.env${E}#\\1roomkey.env\\2#g" \
        -e "s#${L}psmvg0${E}#\\1roomkeyvg0\\2#g" \
        -e "s#${L}PSM:ENTRIES:(BEGIN|END)#\\1roomkey:ENTRIES:\\2#g" \
        -e "s#\\.psm-disabled${E}#.roomkey-disabled\\1#g"
}

_lg_has_old() { grep -qE 'psm|PSM' "$1" 2>/dev/null; }

# Rewrites one regular text file in place through <filter>, keeping its mode
# and owner; files with nothing to change are left untouched.
_lg_rewrite() {   # <file> <filter function>
    local f="$1" filter="$2" tmp
    [[ -f "$f" && ! -L "$f" ]] || return 0
    grep -Iq . "$f" 2>/dev/null || return 0          # binary or empty
    _lg_has_old "$f" || return 0
    tmp=$(mktemp "${f}.roomkey-new.XXXXXX") || return 1
    if "$filter" <"$f" >"$tmp"; then
        if cmp -s "$f" "$tmp"; then rm -f "$tmp"; return 0; fi
        chmod --reference="$f" "$tmp" 2>/dev/null || true
        chown --reference="$f" "$tmp" 2>/dev/null || true
        mv -f "$tmp" "$f"
    else
        rm -f "$tmp"; return 1
    fi
}

# The new name of one path's last part, or nothing when it keeps its name.
_lg_new_base() {   # <name> <filter>
    local b="$1" n
    [[ "$b" =~ psm|PSM ]] || return 0
    n=$(printf '%s\n' "$b" | "$2")
    # a bare "psm" (no prefix rule matched): roomkey
    [[ "$n" == psm ]] && n=roomkey
    [[ "$n" != "$b" ]] && printf '%s' "$n"
    return 0
}

# Renames, deepest first, every file, link and directory under <dir> whose
# name carries an old name; a link's target is renamed the same way.
_lg_rename_tree() {   # <dir> <filter>
    local d="$1" filter="$2" p base new target
    [[ -e "$d" ]] || return 0
    while IFS= read -r -d '' p; do
        base=${p##*/}
        new=$(_lg_new_base "$base" "$filter")
        [[ -n "$new" ]] || {
            # a link that keeps its name may still point at a renamed file
            if [[ -L "$p" ]]; then
                target=$(readlink "$p")
                [[ "$target" =~ psm|PSM ]] && ln -sfn "$(printf '%s\n' "$target" | "$filter")" "$p"
            fi
            continue
        }
        if [[ -e "${p%/*}/$new" || -L "${p%/*}/$new" ]]; then
            # already there under the new name (a move cut short): the old one goes
            if [[ -d "$p" && ! -L "$p" ]]; then
                cp -an "$p/." "${p%/*}/$new/" 2>/dev/null || true
                rm -rf "$p"
            else
                rm -f "$p"
            fi
            continue
        fi
        if [[ -L "$p" ]]; then
            target=$(readlink "$p")
            ln -sfn "$(printf '%s\n' "$target" | "$filter")" "${p%/*}/$new" && rm -f "$p"
        else
            mv -f "$p" "${p%/*}/$new"
        fi
    done < <(find "$d" -depth -mindepth 1 \( -name '*psm*' -o -name '*PSM*' \) -print0 2>/dev/null)
}

# Rewrites the contents of every text file under <dir> (or <file>) with <filter>.
_lg_rewrite_tree() {   # <dir|file> <filter>
    local d="$1" filter="$2" f
    [[ -e "$d" ]] || return 0
    while IFS= read -r -d '' f; do
        _lg_rewrite "$f" "$filter" || _lg_log "could not rewrite $f"
    done < <(find "$d" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.crt' -o -name '*.p12' \) -prune -o -type f -print0 2>/dev/null)
}

# Moves <old> to <new> (a directory or file); when both exist, what is missing
# under <new> is copied over first and <old> goes.
_lg_move() {   # <old> <new>
    local old="$1" new="$2"
    [[ -e "$old" && ! -L "$old" ]] || return 0
    mkdir -p "$(dirname "$new")"
    if [[ -e "$new" ]]; then
        [[ -d "$old" ]] && cp -an "$old/." "$new/" 2>/dev/null
        rm -rf "$old"
    else
        mv -f "$old" "$new"
    fi
}

# acme.sh keeps each certificate's install paths and reload command in
# <domain>/<domain>.conf, the command base64-encoded: both get the new paths.
_lg_acme() {
    local f line key b64 dec
    for f in "${_LG}"/root/.acme.sh/*/*.conf; do
        [[ -f "$f" ]] || continue
        _lg_rewrite "$f" _lg_paths_sed
        grep -q '__ACME_BASE64__START_' "$f" || continue
        local out; out=$(mktemp) || continue
        while IFS= read -r line || [[ -n "$line" ]]; do
            if [[ "$line" =~ ^([A-Za-z_]+)=\'__ACME_BASE64__START_([A-Za-z0-9+/=]*)__ACME_BASE64__END_\'$ ]]; then
                key=${BASH_REMATCH[1]} b64=${BASH_REMATCH[2]}
                dec=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || dec=""
                if [[ -n "$dec" && "$dec" == *psm* ]]; then
                    b64=$(printf '%s' "$dec" | _lg_paths_sed | base64 | tr -d '\n')
                    line="${key}='__ACME_BASE64__START_${b64}__ACME_BASE64__END_'"
                fi
            fi
            printf '%s\n' "$line"
        done <"$f" >"$out"
        if ! cmp -s "$f" "$out"; then chmod --reference="$f" "$out" 2>/dev/null; cat "$out" >"$f"; fi
        rm -f "$out"
    done
}

# psm-core → roomkey-core in the account files (same uid and gid). Edited
# directly: usermod refuses to rename a user whose processes run (the cores).
_lg_core_user() {
    local f
    for f in "${_LG}"/etc/passwd "${_LG}"/etc/shadow "${_LG}"/etc/group "${_LG}"/etc/gshadow; do
        [[ -f "$f" ]] && grep -q 'psm-core' "$f" || continue
        grep -qE '(^|[:,])roomkey-core([:,]|$)' "$f" && continue   # already renamed
        sed -E -i 's/(^|[:,])psm-core([:,]|$)/\1roomkey-core\2/g; s/(^|[:,])psm-core([:,]|$)/\1roomkey-core\2/g' "$f"
    done
}

# The live firewall: chains (PSM_TRF), comments (psm-in-TAG, psm-pause-TAG …)
# and anything else of the old names, each table restored whole with its
# counters, so the traffic counted so far is kept.
_lg_firewall() {
    [[ -z "$_LG" ]] || return 0
    local save restore t dump
    for save in iptables-save ip6tables-save; do
        command -v "$save" &>/dev/null || continue
        restore=${save%-save}-restore
        for t in filter mangle nat raw; do
            dump=$("$save" -c -t "$t" 2>/dev/null) || continue
            grep -qE 'psm|PSM' <<<"$dump" || continue
            printf '%s\n' "$dump" | _lg_core_sed | "$restore" -c 2>/dev/null \
                || _lg_log "the $t table ($save) could not be renamed; roomkey sets its rules up again at the next check"
        done
    done
}

# Old unit names that are running or set to start, not counting the
# transient one this very move may run in (psm-agent-upgrade …).
_lg_old_units() {
    [[ -z "$_LG" ]] || return 0
    if _uses_systemd; then
        systemctl list-units --all --plain --no-legend --type=service,timer 'psm-*' 2>/dev/null \
            | awk '{print $1}' | while read -r u; do
                [[ "$(systemctl show -p Transient --value "$u" 2>/dev/null)" == yes ]] && continue
                systemctl is-active --quiet "$u" && printf '%s\n' "$u"
            done
    elif _uses_openrc; then
        local s
        for s in "${_LG}"/etc/init.d/psm-*; do
            [[ -x "$s" ]] || continue
            rc-service "${s##*/}" status &>/dev/null && printf '%s\n' "${s##*/}"
        done
    fi
    return 0
}

_lg_stop() { _uses_systemd && systemctl stop "$1" 2>/dev/null || { _uses_openrc && rc-service "$1" stop &>/dev/null; } || true; }

# Timers first (so nothing new starts), then the services.
_lg_stop_units() {
    local u
    for u in $1; do [[ "$u" == *.timer ]] && _lg_stop "$u"; done
    for u in $1; do [[ "$u" != *.timer ]] && _lg_stop "$u"; done
    return 0
}

_lg_start_units() {
    local u n
    [[ -z "$_LG" ]] || return 0
    for u in $1; do
        n=$(printf '%s\n' "$u" | _lg_full_sed)
        if _uses_systemd; then systemctl start "$n" 2>/dev/null || _lg_log "$n did not start"
        elif _uses_openrc; then rc-service "$n" start &>/dev/null || _lg_log "$n did not start"; fi
    done
}

# Banks what Xray counted per user under the old account names, before the
# cores restart on the new ones (a restart starts Xray's counters over).
_lg_bank_users() {
    [[ -f "$RK_LEGACY_NEW_ROOT/config/users.json" && -z "$_LG" ]] || return 0
    ( CFG_DIR="$RK_LEGACY_NEW_ROOT/config"
      source "$LIB_DIR/users.sh"
      USERS_FILE="$CFG_DIR/users.json"
      USERS_PREFIX="psmu-"
      _USERS_LOCKED=1
      _users_checkpoint ) >/dev/null 2>&1 || _lg_log "Xray's per-user counters could not be banked; up to a minute of use may go uncounted"
}

# The node meters too (Xray's inbound counters start over with the restart;
# the firewall's were kept with their chains).
_lg_bank_meters() {
    [[ -z "$_LG" ]] || return 0
    ( source "$LIB_DIR/traffic.sh"; _trf_init && _trf_checkpoint_all ) >/dev/null 2>&1 || true
}

_lg_ver_ge() { [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]; }   # <have> <want>

# The cores and nginx come back on their rewritten configs.
_lg_restart_cores() {
    [[ -z "$_LG" ]] || return 0
    local s
    for s in xray sing-box mihomo hysteria-server snell realm nginx; do
        svc_is_active "$s" 2>/dev/null || continue
        if [[ "$s" == nginx ]]; then
            nginx -t &>/dev/null && svc_reload nginx >/dev/null 2>&1 || _lg_log "nginx did not take its rewritten config"
        else
            svc_restart "$s" >/dev/null 2>&1 || _lg_log "$s did not restart on its rewritten config"
        fi
    done
    # its jails, filters and the honeypot's log prefix were renamed
    if svc_is_active fail2ban 2>/dev/null; then
        fail2ban-client reload >/dev/null 2>&1 || svc_restart fail2ban >/dev/null 2>&1 || _lg_log "fail2ban did not take its renamed jails"
    fi
}

# Whether the old layout is there to move.
# A move begun and not finished (cut short after /opt/psm moved) leaves its
# mark in the code directory, which travels with it: that counts too.
RK_LEGACY_MARK=".roomkey-moving"
rk_legacy_present() {
    [[ -d "$RK_LEGACY_OLD_ROOT" && ! -L "$RK_LEGACY_OLD_ROOT" && -f "$RK_LEGACY_OLD_ROOT/manager.sh" ]] || [[ -f "$RK_LEGACY_NEW_ROOT/$RK_LEGACY_MARK" ]]
}

rk_legacy_move() {
    local units p
    # every step is checked where it matters and logged; one that fails must
    # not leave the move half done (the caller may run under set -eu)
    set +eu
    # the init system kills what a stopped service started; a move begun from
    # one of the old services' own processes would die halfway
    trap '' HUP PIPE
    [[ -n "$_LG" || -t 2 ]] || { mkdir -p "$(dirname "$RK_LEGACY_LOG")"; exec 2>>"$RK_LEGACY_LOG"; }
    _lg_log "moving this server to roomkey's names ($(date '+%F %T'))"

    units=$(_lg_old_units)
    # the agent, for an upgrade that is not running inside it
    [[ -z "$_LG" ]] && ! grep -qx 'psm-agent.service' <<<"$units" && _uses_systemd \
        && systemctl is-active --quiet psm-agent 2>/dev/null && units+=$'\n'psm-agent.service
    # The mark, before anything stops: from here on a move cut short is taken
    # up again, and it holds what was running, so the units a first try
    # stopped come back after a later one (which finds them stopped).
    local mark="$RK_LEGACY_OLD_ROOT/$RK_LEGACY_MARK"
    [[ -d "$RK_LEGACY_OLD_ROOT" && ! -L "$RK_LEGACY_OLD_ROOT" ]] || mark="$RK_LEGACY_NEW_ROOT/$RK_LEGACY_MARK"
    [[ -f "$mark" ]] && units=$(printf '%s\n%s\n' "$(cat "$mark")" "$units" | sed '/^$/d' | sort -u)
    # written whole, then renamed into place: a try cut short while writing
    # leaves the previous list, never an empty one; nothing stops without it
    if [[ -d "$(dirname "$mark")" ]]; then
        # (a mark that is not a plain file would take the list inside it)
        { [[ ! -e "$mark" || ( -f "$mark" && ! -L "$mark" ) ]] && printf '%s\n' "$units" > "$mark.new" && mv -f "$mark.new" "$mark"; } \
            || { rm -f "$mark.new"; _lg_log "could not write $mark: nothing was changed"; return 1; }
    fi
    _lg_stop_units "$units"

    # 2. the directories and binaries; the roomkey command first, so it works
    # the moment the code directory has its new name
    mkdir -p "${_LG}/usr/local/bin"
    ln -sfn "/opt/roomkey/manager.sh" "${_LG}/usr/local/bin/roomkey"
    _lg_move "$RK_LEGACY_OLD_ROOT" "$RK_LEGACY_NEW_ROOT"
    # code still running from the old place (this very shell) keeps finding its files
    [[ -e "$RK_LEGACY_OLD_ROOT" ]] || ln -sfn "$RK_LEGACY_NEW_ROOT" "$RK_LEGACY_OLD_ROOT"
    _lg_move "${_LG}/etc/psm" "${_LG}/etc/roomkey"
    _lg_move "${_LG}/etc/psm-gost" "${_LG}/etc/roomkey-gost"
    _lg_move "${_LG}/var/log/psm" "${_LG}/var/log/roomkey"
    _lg_move "${_LG}/var/www/psm-camouflage" "${_LG}/var/www/roomkey-camouflage"
    _lg_move "${_LG}/usr/local/bin/psm-gost" "${_LG}/usr/local/bin/roomkey-gost"
    _lg_move "${_LG}/usr/local/bin/psm-agent" "${_LG}/usr/local/bin/roomkey-agent"
    mkdir -p "${_LG}/usr/local/bin"
    ln -sfn "/opt/roomkey/manager.sh" "${_LG}/usr/local/bin/roomkey"
    # until roomkey-agent itself is new (rk_legacy_cleanup)
    [[ -L "${_LG}/usr/local/bin/psm" || ! -e "${_LG}/usr/local/bin/psm" ]] && ln -sfn roomkey "${_LG}/usr/local/bin/psm"
    [[ -e "${_LG}/etc/psm" ]] || { [[ -d "${_LG}/etc/roomkey" ]] && ln -sfn /etc/roomkey "${_LG}/etc/psm"; }

    _lg_bank_users

    # 3. what only roomkey writes: names and contents, everything renamed
    for p in /etc/systemd/system /etc/init.d /etc/conf.d /etc/local.d /etc/runlevels /etc/cron.d \
             /etc/sysctl.d /etc/security/limits.d /etc/fail2ban /etc/logrotate.d /etc/ssh/sshd_config /etc/ssh/sshd_config.d; do
        _lg_rename_tree "${_LG}$p" _lg_full_sed
        _lg_rewrite_tree "${_LG}$p" _lg_full_sed
    done
    # configs that also hold the panel's names: only roomkey's own words change
    for p in /usr/local/etc/xray /etc/sing-box /etc/mihomo /etc/hysteria /etc/realm /etc/roomkey-gost /etc/snell \
             /etc/snell-server /etc/openvpn /etc/nginx /etc/iptables /etc/sysconfig/iptables /etc/sysconfig/ip6tables \
             /var/www/roomkey-camouflage; do
        _lg_rename_tree "${_LG}$p" _lg_core_sed
        _lg_rewrite_tree "${_LG}$p" _lg_core_sed
    done
    _lg_rename_tree "$RK_LEGACY_NEW_ROOT/compose" _lg_core_sed
    _lg_rewrite_tree "$RK_LEGACY_NEW_ROOT/compose" _lg_core_sed
    _lg_firewall
    _lg_bank_meters

    # 4. the stores: paths only; file names that are roomkey's own
    for p in "$RK_LEGACY_NEW_ROOT/config" "${_LG}/etc/roomkey"; do
        _lg_rewrite_tree "$p" _lg_paths_sed
    done
    _lg_move "$RK_LEGACY_NEW_ROOT/config/psm.state" "$RK_LEGACY_NEW_ROOT/config/roomkey.state"
    # its one key with the old prefix: the language picked in the menu
    [[ -f "$RK_LEGACY_NEW_ROOT/config/roomkey.state" ]] && sed -i 's/^psm_lang=/rk_lang=/' "$RK_LEGACY_NEW_ROOT/config/roomkey.state"
    _lg_move "$RK_LEGACY_NEW_ROOT/.psm-source" "$RK_LEGACY_NEW_ROOT/.roomkey-source"
    # beside the config directory: a restore cut short keeps its marks
    _lg_move "$RK_LEGACY_NEW_ROOT/.psm-restore" "$RK_LEGACY_NEW_ROOT/.roomkey-restore"
    _lg_move "$RK_LEGACY_NEW_ROOT/.psm-restore-services" "$RK_LEGACY_NEW_ROOT/.roomkey-restore-services"
    rm -f "$RK_LEGACY_NEW_ROOT/.psm-users.lock"
    _lg_acme

    # 5. the cores' user
    _lg_core_user

    # 6. back up
    [[ -z "$_LG" ]] && svc_daemon_reload
    _lg_restart_cores
    _lg_start_units "$units"
    rm -f "$RK_LEGACY_NEW_ROOT/$RK_LEGACY_MARK"
    _lg_log "done: this server runs roomkey's names now"
    return 0
}

# Links left for an old roomkey-agent binary go once roomkey-agent is new (or
# gone); the link to the old code directory goes once nothing runs from it.
rk_legacy_cleanup() {
    [[ -L "$RK_LEGACY_OLD_ROOT" && "$(readlink "$RK_LEGACY_OLD_ROOT")" == */opt/roomkey ]] && rm -f "$RK_LEGACY_OLD_ROOT"
    [[ -L "${_LG}/etc/psm" || -L "${_LG}/usr/local/bin/psm" ]] || return 0
    local bin="${_LG}/usr/local/bin/roomkey-agent" v=""
    [[ -x "$bin" ]] && v=$("$bin" version 2>/dev/null || true)
    if [[ ! -x "$bin" ]] || { [[ -n "$v" ]] && _lg_ver_ge "$v" "${RK_LEGACY_AGENT:-0.16.0}"; }; then
        [[ -L "${_LG}/etc/psm" ]] && rm -f "${_LG}/etc/psm"
        [[ -L "${_LG}/usr/local/bin/psm" ]] && rm -f "${_LG}/usr/local/bin/psm"
    fi
    return 0
}

# The move, on its own (a transient unit), when none is running: from a
# timer's run, or a command inside one of the old services the move stops.
_lg_spawn_move() {
    command -v systemd-run &>/dev/null || return 0
    if command -v flock &>/dev/null; then
        local probe
        { exec {probe}>"/run/roomkey-move.lock"; } 2>/dev/null || return 0
        flock -n "$probe" || { exec {probe}>&-; return 0; }   # one is running
        exec {probe}>&-
    fi
    local m="$RK_LEGACY_OLD_ROOT/manager.sh"
    [[ -f "$m" ]] || m="$RK_LEGACY_NEW_ROOT/manager.sh"   # a move cut short after /opt/psm moved
    systemd-run --unit roomkey-move --collect --quiet /bin/bash "$m" legacy-move >/dev/null 2>&1 || true
}

# manager.sh runs from /opt/psm: the move comes first. A timer's run, or a
# command from inside one of the old services (which the move stops), does
# not move the server itself: the move is started on its own, and the command
# is asked again later.
rk_legacy_entry() {
    set +e
    case "${1:-}" in
        # a timer's run: nothing this time (the next one runs as roomkey); a
        # move cut short (a reboot) is started again from here
        --*) [[ $EUID -eq 0 ]] && rk_legacy_present && _lg_spawn_move; exit 0 ;;
    esac
    [[ $EUID -eq 0 ]] || { echo "roomkey: this server is moving to roomkey's names; run this as root once" >&2; exit 1; }
    local _lg_fd=""
    { exec {_lg_fd}>"/run/roomkey-move.lock"; } 2>/dev/null || _lg_fd=""
    command -v flock &>/dev/null && [[ -n "$_lg_fd" ]] && flock -w 600 "$_lg_fd"
    if rk_legacy_present; then
        if grep -qE '/psm-[a-z0-9-]+\.service' /proc/self/cgroup 2>/dev/null \
            && ! grep -qE '/psm-agent-(upgrade|remove)\.service' /proc/self/cgroup 2>/dev/null; then
            [[ -n "$_lg_fd" ]] && exec {_lg_fd}>&-   # the move takes the lock itself
            _lg_spawn_move
            echo "roomkey: this server is moving to roomkey's names; try again in a minute" >&2
            exit 75
        fi
        # in a subshell: its log redirection and traps stay there, and the
        # command run afterwards keeps this one's stderr
        ( rk_legacy_move ) || exit 1
    fi
    [[ -n "$_lg_fd" ]] && exec {_lg_fd}>&-
    RK_LEGACY_DONE=1 exec /bin/bash "${_LG}/opt/roomkey/manager.sh" "$@"
}
