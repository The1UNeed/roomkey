#!/usr/bin/env bash
# update.sh — roomkey self-update and component upgrade

set -euo pipefail

RK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$RK_ROOT/lib"

source "$LIB_DIR/common.sh"

RK_VERSION_FILE="$RK_ROOT/.version"
CURRENT_VERSION=$(cat "$RK_VERSION_FILE" 2>/dev/null || echo "dev")

rk_check_version() {
    log_info "$(t update.current_ver "$CURRENT_VERSION")"
    if [[ -d "$RK_ROOT/.git" ]]; then
        # compare with the remote branch: fetch --dry-run's output (errors
        # included, as it was counted) said "update available" when offline
        if timeout 20 git -C "$RK_ROOT" fetch -q 2>/dev/null; then
            local behind
            behind=$(git -C "$RK_ROOT" rev-list --count 'HEAD..@{upstream}' 2>/dev/null || echo 0)
            (( behind > 0 )) && log_info "$(t update.available)" \
                             || log_info "$(t update.uptodate)"
        else
            log_warn "$(t update.check_failed)"
        fi
    elif rk_from_panel; then
        log_info "roomkey comes from the panel: 服务器 → 升级 agent / 更新 roomkey updates it."
    else
        log_info "$(t update.not_git)"
    fi
}

rk_update_scripts() {
    log_step "$(t update.backing_up)"
    source "$LIB_DIR/backup.sh"
    do_quick_backup "pre-update" &>/dev/null

    log_step "$(t update.pulling)"
    if [[ -d "$RK_ROOT/.git" ]]; then
        # roomkey's state (config/, backup/, logs/) is ignored by git (.gitignore), so
        # only edits to the scripts are reverted — saved as a patch first.
        # The chmod +x below is not a local change: ignore file modes.
        git -C "$RK_ROOT" config core.fileMode false 2>/dev/null || true
        if ! git -C "$RK_ROOT" diff --quiet HEAD -- 2>/dev/null; then
            local patch; patch="${HOME:-/root}/roomkey-local-changes-$(date +%Y%m%d%H%M%S).patch"
            git -C "$RK_ROOT" diff HEAD > "$patch" 2>/dev/null && log_warn "$(t update.local_saved "$patch")"
        fi
        timeout 5 git -C "$RK_ROOT" reset -q --hard HEAD 2>/dev/null || true
        rk_repo_slim "$RK_ROOT" 2>/dev/null || true
        # --no-stat: a diffstat would download the files the slim checkout skips
        timeout 30 git -C "$RK_ROOT" pull --ff-only --no-stat \
            && log_ok "$(t update.git_done)" \
            || log_error "$(t update.git_fail)"
    elif rk_from_panel; then
        # installed from the panel (roomkey's private install): updated from it
        if rk_panel_update; then log_ok "roomkey updated from the panel ($(stack_version))."
        else log_error "roomkey could not be updated from the panel; the installed version stays."; return 1; fi
    else
        log_warn "$(t update.not_git_reinstall)"
    fi
    # Recursively chmod — covers lib/xray/, lib/tgbot/, lib/expiry/ etc.
    find "$RK_ROOT" -name "*.sh" -exec chmod +x {} +
}

rk_update_xray() {
    log_step "$(t update.xray)"
    source "$LIB_DIR/xray/core.sh"
    xray_upgrade
}

rk_update_singbox() {
    # 未安装则跳过：sb_upgrade 会走完整安装流程，避免「更新所有组件」意外装上第二内核
    if [[ ! -f "$SINGBOX_BIN" ]]; then
        log_info "$(t update.singbox_not_installed)"
        return 0
    fi
    log_step "$(t update.singbox)"
    source "$LIB_DIR/singbox/core.sh"
    sb_upgrade
}

rk_update_mihomo() {
    if [[ ! -f "$MIHOMO_BIN" ]]; then
        log_info "$(t update.mihomo_not_installed)"
        return 0
    fi
    log_step "$(t update.mihomo)"
    source "$LIB_DIR/mihomo/core.sh"
    mh_upgrade
}

rk_update_hysteria2() {
    log_step "$(t update.hy2)"
    source "$LIB_DIR/hysteria2.sh"
    hy2_install
}

rk_update_nginx() {
    log_step "$(t update.nginx)"
    source "$LIB_DIR/nginx.sh"
    nginx_upgrade
}

# The rule data Xray routes by. Each file is checked against the .sha256sum
# the release publishes next to it before it replaces the one in use; a
# download that fails or does not match leaves the old one (and a failure no
# longer ends the whole update, nor does a missing Xray directory).
rk_update_geofiles() {
    log_step "$(t update.geo)"
    local base="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download"
    local dir=/usr/local/share/xray f tmp want got ok=1
    mkdir -p "$dir"
    tmp=$(mktemp -d) || return 1
    for f in geoip.dat geosite.dat; do
        if curl "${RK_DL[@]}" -fsSL "$base/$f" -o "$tmp/$f" \
            && curl "${RK_DL[@]}" -fsSL "$base/$f.sha256sum" -o "$tmp/$f.sha256sum"; then
            want=$(awk '{ print $1; exit }' "$tmp/$f.sha256sum")
            got=$(sha256sum "$tmp/$f" | awk '{ print $1 }')
            if [[ -n "$want" && "$want" == "$got" ]]; then
                install -m 644 "$tmp/$f" "$dir/$f"
                continue
            fi
        fi
        ok=0; log_warn "$(t update.geo_failed "$f")"
    done
    rm -rf "$tmp"
    (( ok )) && log_ok "$(t update.geo_done)"
    svc_restart xray 2>/dev/null || true
    return 0
}

# shellcheck disable=SC2120  # optional target; the menu calls it without one
rk_update() {
    require_root

    echo -e "\n${BOLD}${CYAN}$(t update.header)${NC}\n"
    rk_check_version

    # `roomkey --update <what>`: no questions, for roomkey-agent, the panel and cron.
    # Without it the menu below reads from a stdin that is not there, and the
    # caller gets the menu and a non-zero exit instead of an update.
    local target="${1:-}"
    if [[ -n "$target" ]]; then
        case "$target" in
            scripts|roomkey)        rk_update_scripts ;;
            xray)               rk_update_xray ;;
            singbox|sing-box)   rk_update_singbox ;;
            mihomo)             rk_update_mihomo ;;
            hysteria2|hy2)      rk_update_hysteria2 ;;
            nginx)              rk_update_nginx ;;
            geo|geofiles)       rk_update_geofiles ;;
            all)
                rk_update_scripts
                rk_update_xray
                rk_update_singbox
                rk_update_mihomo
                rk_update_hysteria2
                rk_update_nginx
                rk_update_geofiles
                ;;
            *)  printf 'roomkey update: unknown target: %s (scripts, xray, singbox, mihomo, hysteria2, nginx, geo, all)\n' "$target" >&2
                return 2 ;;
        esac
        return $?
    fi

    show_menu "$(t update.menu.title)" \
        "$(t update.menu.scripts)" \
        "$(t update.menu.xray)" \
        "$(t update.menu.singbox)" \
        "$(t update.menu.mihomo)" \
        "$(t update.menu.hy2)" \
        "$(t update.menu.nginx)" \
        "$(t update.menu.geo)" \
        "$(t update.menu.all)"

    case "$MENU_CHOICE" in
        1) rk_update_scripts ;;
        2) rk_update_xray ;;
        3) rk_update_singbox ;;
        4) rk_update_mihomo ;;
        5) rk_update_hysteria2 ;;
        6) rk_update_nginx ;;
        7) rk_update_geofiles ;;
        8)
            rk_update_scripts
            rk_update_xray
            rk_update_singbox
            rk_update_mihomo
            rk_update_hysteria2
            rk_update_nginx
            rk_update_geofiles
            ;;
        0) return ;;
    esac
}

# If called directly (not sourced)
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    rk_update
fi
