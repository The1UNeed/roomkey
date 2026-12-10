#!/usr/bin/env bash
# agent.sh — roomkey agent: connect this server to the roomkey panel
#
#   roomkey agent join --panel URL --token TOKEN   download roomkey-agent, join, run it as a service
#   roomkey agent status [--json]                  installed, joined, running
#   roomkey agent upgrade                          update roomkey, then roomkey-agent itself
#   roomkey agent remove --yes                     stop it and forget the panel
#
# roomkey-agent (agent/ in this repository) opens no port: it connects out to the
# panel over HTTPS, takes tasks and runs them as roomkey commands. The binary comes
# from this repository's GitHub release agent-v$RK_AGENT_VERSION and is checked
# against that release's SHA256SUMS. The panel's install command
# (bootstrap.sh --panel URL --join TOKEN) ends with `roomkey agent join`.

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

RK_AGENT_VERSION="0.18.0"
RK_AGENT_BIN="/usr/local/bin/roomkey-agent"
RK_AGENT_CFG="/etc/roomkey/agent.json"
RK_AGENT_SERVICE="roomkey-agent"
RK_AGENT_UNIT="/etc/systemd/system/roomkey-agent.service"
# The release of the repository roomkey itself was cloned from: this roomkey-agent
# comes with this roomkey. A clone whose origin is not a GitHub repository has no
# release to download from: nothing is guessed (set RK_AGENT_BASE_URL). Tests
# point this at a local copy of the release.
_agent_release_base() {
    local origin
    origin=$(git -C "$(dirname "${BASH_SOURCE[0]}")/.." remote get-url origin 2>/dev/null || true)
    if [[ "$origin" =~ ^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]]; then
        printf 'https://github.com/%s/%s/releases/download/agent-v%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]%.git}" "$RK_AGENT_VERSION"
    fi
}
RK_AGENT_BASE_URL="${RK_AGENT_BASE_URL:-$(_agent_release_base)}"
# (installed from the panel: roomkey-agent comes from the panel's bundle too)

_agent_err() { printf 'roomkey agent: %s\n' "$*" >&2; }

_agent_usage() {
    cat <<'EOF'
Usage:
  roomkey agent join --panel URL --token TOKEN
  roomkey agent status [--json]
  roomkey agent upgrade
  roomkey agent remove --yes
EOF
}

_agent_asset() {
    case "$(get_arch)" in
        amd64) echo roomkey-agent-linux-amd64 ;;
        arm64) echo roomkey-agent-linux-arm64 ;;
        arm32) echo roomkey-agent-linux-armv7 ;;
        *) return 1 ;;
    esac
}

# Downloads the binary for this machine; installs it only if its sha256 matches.
_agent_download() {
    local asset tmp want got
    asset=$(_agent_asset) || { _agent_err "unsupported architecture: $(uname -m)"; return 1; }
    tmp=$(mktemp -d)
    if rk_from_panel && [[ -z "${RK_AGENT_BASE_URL_FORCED:-}" ]]; then
        if ! rk_panel_get "$asset" "$tmp/$asset" || ! rk_panel_get SHA256SUMS "$tmp/SHA256SUMS"; then
            rm -rf "$tmp"
            _agent_err "download from the panel failed: $asset"
            return 1
        fi
    else
        [[ -n "$RK_AGENT_BASE_URL" ]] || { rm -rf "$tmp"; _agent_err "roomkey was not cloned from a GitHub repository, so there is no release to download roomkey-agent from; set RK_AGENT_BASE_URL"; return 1; }
        if ! curl "${RK_DL[@]}" -fsSL -o "$tmp/$asset" "$RK_AGENT_BASE_URL/$asset" \
            || ! curl "${RK_DL[@]}" -fsSL -o "$tmp/SHA256SUMS" "$RK_AGENT_BASE_URL/SHA256SUMS"; then
            rm -rf "$tmp"
            _agent_err "download failed: $RK_AGENT_BASE_URL/$asset"
            return 1
        fi
    fi
    want=$(awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }' "$tmp/SHA256SUMS")
    got=$(sha256sum "$tmp/$asset" | awk '{ print $1 }')
    if [[ -z "$want" || "$want" != "$got" ]]; then
        rm -rf "$tmp"
        _agent_err "checksum mismatch for $asset: not installed"
        return 1
    fi
    svc_stop "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    install -m 755 "$tmp/$asset" "$RK_AGENT_BIN"
    rm -rf "$tmp"
}

# roomkey guard: the cores this server already runs come under roomkey's start
# check (an upstream install's cores started before it existed). Only a core
# verified stopped (10) lets the join/upgrade go on, with a warning; anything
# else — a core still running or startable unchecked, or a guard that did not
# finish — stops it.
_agent_guard() {   # [join]: joining also needs every proxy listener to be one of roomkey's nodes
    local rc=0
    RK_GUARD_JOIN="${1:+1}" bash "$(dirname "${BASH_SOURCE[0]}")/../manager.sh" guard >&2 || rc=$?
    case "$rc" in
        0) return 0 ;;
        10) _agent_err "roomkey guard: a core failed roomkey's start check and was stopped (see above); fix its nodes in the panel"; return 0 ;;
        *) _agent_err "roomkey guard: a core could not be shown to be under roomkey's start check (see above); stop it by hand, then run this again"; return 1 ;;
    esac
}

_agent_write_service() {
    if _uses_systemd; then
        cat > "$RK_AGENT_UNIT" <<EOF
[Unit]
Description=roomkey agent (connects this server to its roomkey panel; opens no port)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=${RK_AGENT_BIN} run -config ${RK_AGENT_CFG}
Restart=always
RestartSec=5
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
    else
        rk_write_openrc_service "$RK_AGENT_SERVICE" "roomkey agent" "$RK_AGENT_BIN" "run -config $RK_AGENT_CFG"
    fi
}

_agent_join() {
    # the token may come in the environment (bootstrap passes it that way): a
    # command line is there for every local user to read in ps
    local panel="" token="${RK_AGENT_TOKEN:-}" allow_http="${RK_AGENT_ALLOW_HTTP:-}" have i
    while (( $# )); do
        case "$1" in
            --panel) panel="${2:-}"; shift 2 ;;
            --token|--join) token="${2:-}"; shift 2 ;;
            --allow-http) allow_http=1; shift ;;
            *) _agent_err "unknown option: $1"; return 2 ;;
        esac
    done
    [[ -n "$panel" && -n "$token" ]] || { _agent_usage >&2; return 2; }
    [[ $EUID -eq 0 ]] || { _agent_err 'run as root'; return 1; }
    _rk_detect_init
    [[ "$_RK_INIT" != none ]] || { _agent_err 'roomkey-agent runs as a service: systemd or OpenRC is needed'; return 1; }

    # the cores this server already runs come under roomkey's start check,
    # and its relays come down, before anything else (an upstream install's
    # cores started before it existed): a server that can't be made safe does
    # not join, its token stays unused, and nothing of roomkey-agent is replaced
    _agent_guard join || return 1
    have=$("$RK_AGENT_BIN" version 2>/dev/null || true)
    if [[ "$have" != "$RK_AGENT_VERSION" ]]; then
        log_step "roomkey-agent ${RK_AGENT_VERSION}"
        # (installed from the panel: the join token authenticates this download)
        RK_PANEL_URL="$panel" RK_AGENT_TOKEN="$token" _agent_download || return 1
    fi
    local -a args=(join -panel "$panel" -config "$RK_AGENT_CFG")
    [[ -z "$allow_http" ]] || args+=(-allow-http)
    if ! RK_AGENT_TOKEN="$token" "$RK_AGENT_BIN" "${args[@]}"; then
        _agent_err 'the panel did not accept the join token (used already, older than 24 h, or mistyped?): make a new install command in the panel'
        return 1
    fi
    _agent_write_service || return 1
    svc_enable "$RK_AGENT_SERVICE" || true
    svc_restart "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    for i in $(seq 1 10); do
        svc_is_active "$RK_AGENT_SERVICE" && break
        sleep 1
    done
    if ! svc_is_active "$RK_AGENT_SERVICE"; then
        _agent_err 'roomkey-agent did not start'
        svc_log_tail "$RK_AGENT_SERVICE" 15 >&2
        return 1
    fi
    log_ok "Connected to ${panel}: roomkey-agent is running (it opens no port) and the panel shows this server online."
}

# Updates roomkey, then roomkey-agent itself. The panel's 升级 agent button makes
# roomkey-agent run this detached (restarting the service kills its own cgroup, so
# an upgrade started inside it would not survive its first step).
#
# roomkey is updated first because the release to install — RK_AGENT_VERSION — is
# named in this very file: a shell that sourced the old copy would faithfully
# reinstall the old agent. Hence the re-exec after the pull, so that the
# download below reads the new value.
# roomkey-agent is already this version, but roomkey was just updated: restart it all
# the same. It looks roomkey's version and capabilities up once an hour, so until
# then the panel would show the old roomkey (and miss what the new one can do).
_agent_restart_same() {
    log_ok "roomkey-agent is already ${RK_AGENT_VERSION}; restarting it to pick up the updated roomkey."
    svc_restart "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
}

_agent_upgrade() {
    local pull=1 have
    while (( $# )); do
        case "$1" in
            --yes) shift ;;              # accepted for symmetry: nothing is destroyed
            --no-pull) pull=0; shift ;;  # set by the re-exec below
            *) _agent_err "unknown option: $1"; return 2 ;;
        esac
    done
    [[ $EUID -eq 0 ]] || { _agent_err 'run as root'; return 1; }
    [[ -f "$RK_AGENT_CFG" ]] || { _agent_err 'this server has not joined a panel: nothing to upgrade'; return 1; }
    _rk_detect_init
    [[ "$_RK_INIT" != none ]] || { _agent_err 'roomkey-agent runs as a service: systemd or OpenRC is needed'; return 1; }

    if (( pull )); then
        # shellcheck source=/dev/null
        source "$RK_ROOT/update.sh"
        rk_update_scripts || _agent_err 'roomkey could not be updated; keeping the version already checked out'
        exec bash "$RK_ROOT/manager.sh" agent upgrade --no-pull
    fi

    # every upgrade, whether or not roomkey-agent itself changes
    _agent_guard || return 1
    # sing-box as roomkey's build, which counts each user's traffic (an
    # official one stays when it is newer or refuses the config)
    if [[ -x "$SINGBOX_BIN" ]]; then
        ( source "$LIB_DIR/singbox/core.sh" && sb_use_rk_build ) || true
    fi
    have=$("$RK_AGENT_BIN" version 2>/dev/null || true)
    if [[ "$have" == "$RK_AGENT_VERSION" ]]; then
        _agent_restart_same
        _agent_counting_refresh
        return 0
    fi
    log_step "roomkey-agent ${have:-not installed} → ${RK_AGENT_VERSION}"
    _agent_download || return 1       # stops the service, checks sha256, installs
    _agent_write_service || return 1  # the unit itself may have changed between versions
    svc_enable "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    svc_restart "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    for _ in $(seq 1 10); do
        svc_is_active "$RK_AGENT_SERVICE" && break
        sleep 1
    done
    if ! svc_is_active "$RK_AGENT_SERVICE"; then
        _agent_err 'roomkey-agent did not start after the upgrade'
        svc_log_tail "$RK_AGENT_SERVICE" 15 >&2
        return 1
    fi
    _agent_counting_refresh
    log_ok "roomkey-agent ${RK_AGENT_VERSION} is running; the panel shows the new version at the next sync."
}

# With this roomkey-agent in place, sing-box and mihomo get the counting it can
# do (lib/users.sh); best effort: a core that refuses keeps running as it was.
_agent_counting_refresh() {
    ( source "$LIB_DIR/users.sh" && users_counting_refresh ) >/dev/null 2>&1 || true
}

_agent_status_json() {
    local installed=false joined=false active=false version="" panel=""
    if [[ -x "$RK_AGENT_BIN" ]]; then installed=true; version=$("$RK_AGENT_BIN" version 2>/dev/null || true); fi
    if [[ -f "$RK_AGENT_CFG" ]]; then joined=true; panel=$(jq -r '.panel // ""' "$RK_AGENT_CFG" 2>/dev/null || true); fi
    svc_is_active "$RK_AGENT_SERVICE" 2>/dev/null && active=true
    jq -nc --argjson i "$installed" --argjson j "$joined" --argjson a "$active" --arg v "$version" --arg p "$panel" \
        '{installed: $i, version: $v, joined: $j, panel: $p, active: $a}'
}

_agent_remove() {
    [[ "${1:-}" == --yes ]] || { _agent_err 'remove needs --yes'; return 2; }
    [[ $EUID -eq 0 ]] || { _agent_err 'run as root'; return 1; }
    svc_stop "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    svc_disable "$RK_AGENT_SERVICE" >/dev/null 2>&1 || true
    if _uses_systemd; then
        rm -f "$RK_AGENT_UNIT"
        systemctl daemon-reload || true
    else
        rk_remove_openrc_service "$RK_AGENT_SERVICE"
    fi
    # its state beside the config goes too: a later enrollment starts clean
    local d; d=$(dirname "$RK_AGENT_CFG")
    rm -f "$RK_AGENT_BIN" "$RK_AGENT_CFG" "$d/agent-tasks.json" "$d/agent-events.json" "$d/agent-codes.json"
    log_ok 'roomkey-agent removed; the nodes on this server are unchanged.'
}

rk_agent_cli() {
    local cmd="${1:-}"
    shift || true
    case "$cmd" in
        join) _agent_join "$@" ;;
        status)
            if [[ "${1:-}" == --json ]]; then _agent_status_json
            else _agent_status_json | jq -r 'to_entries[] | "\(.key): \(.value)"'; fi ;;
        upgrade|update) _agent_upgrade "$@" ;;
        remove|uninstall) _agent_remove "$@" ;;
        help|--help|-h) _agent_usage ;;
        *) _agent_usage >&2; return 2 ;;
    esac
}
