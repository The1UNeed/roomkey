#!/usr/bin/env bash
# bootstrap.sh — roomkey's installer on a server.
#
# Run by the panel's install command (Servers → Add server), which passes
# where it comes from and which panel to join: from the panel's own bundle
# (--bundle), or from a git repository (--repo, with RK_BOOTSTRAP_URL for the
# piped `| sh` form). There is no third-party default: nothing installs from
# an address the panel did not give.

# ── POSIX shim: get onto bash first ───────────────────────────────────────────
# Everything below this block is bash. This block alone is plain POSIX sh, so
# `… | sh` works on a bare Alpine: it installs bash through apk and re-runs this
# installer under bash. When piped, stdin is the script itself, so the re-run
# takes the keyboard from /dev/tty (the installer asks questions).
if [ -z "${BASH_VERSION:-}" ]; then
    if ! command -v bash >/dev/null 2>&1; then
        if command -v apk >/dev/null 2>&1; then
            apk add --no-cache bash curl || exit 1
        else
            echo "bash is required: install bash, then re-run this command." >&2
            exit 1
        fi
    fi
    case "$0" in
        *bootstrap.sh) exec bash "$0" "$@" ;;   # run from a file: no download needed
    esac
    RK_BOOTSTRAP_TMP="$(mktemp)" || exit 1
    export RK_BOOTSTRAP_TMP
    # curl, or BusyBox / GNU wget where curl is missing
    [ -n "${RK_BOOTSTRAP_URL:-}" ] || { echo "roomkey: use the install command the panel gives (Servers → Add server)." >&2; rm -f "$RK_BOOTSTRAP_TMP"; exit 1; }
    if command -v curl >/dev/null 2>&1; then
        curl --retry 5 --connect-timeout 15 -fsSL "$RK_BOOTSTRAP_URL" -o "$RK_BOOTSTRAP_TMP"
    else
        wget -qO "$RK_BOOTSTRAP_TMP" "$RK_BOOTSTRAP_URL"
    fi || { rm -f "$RK_BOOTSTRAP_TMP"; exit 1; }
    if (: </dev/tty) 2>/dev/null; then
        exec bash "$RK_BOOTSTRAP_TMP" "$@" </dev/tty
    fi
    exec bash "$RK_BOOTSTRAP_TMP" "$@"
fi
# bash already holds the file open, so the shim's temp copy can go right away.
[[ -n "${RK_BOOTSTRAP_TMP:-}" ]] && rm -f "$RK_BOOTSTRAP_TMP"

set -euo pipefail

# ── Config ────────────────────────────────────────────────────────────────────
STACK_REPO="${STACK_REPO:-}"   # from --repo (the panel's install command)
RK_BRANCH="${RK_BRANCH:-main}"
RK_DIR="${RK_DIR_OVERRIDE:-/opt/roomkey}"   # (override: tests only)

# ── Colors ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
log_step() { echo -e "${CYAN}[STEP]${NC}  $*"; }
log_ok()   { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error(){ echo -e "${RED}[ERROR]${NC} $*" >&2; }
die()      { log_error "$*"; exit 1; }

# ── Language ──────────────────────────────────────────────────────────────────
# bootstrap runs via `curl | bash` before the repo (and lib/i18n.sh) exists, so it
# carries its own tiny zh/en map. RK_LANG overrides; otherwise infer from the
# system locale, falling back to English (installer reach / unknown locale).
_bt_lang="${RK_LANG:-}"
if [[ -z "$_bt_lang" ]]; then
    case "${LC_ALL:-}${LC_MESSAGES:-}${LANG:-}" in *[Zz][Hh]*) _bt_lang=zh ;; *) _bt_lang=en ;; esac
fi
bt() { [[ "$_bt_lang" == zh ]] && printf '%s' "$1" || printf '%s' "$2"; }

# ── Arguments ─────────────────────────────────────────────────────────────────
# --panel URL --join TOKEN (the roomkey panel's install command): after installing
# or updating roomkey, connect this server to the panel (roomkey agent join). The
# install then asks no questions and opens no menu. --repo URL: the git
# repository roomkey is installed from (roomkey's panel passes its own); roomkey-agent
# then comes from that repository's releases too (lib/agent.sh).
RK_PANEL=""; RK_JOIN=""; STACK_REPO_GIVEN=""; RK_BUNDLE=""
while (( $# )); do
    case "$1" in
        --panel) RK_PANEL="${2:-}"; shift; shift || true ;;
        # --bundle FILE (the panel's own install script): roomkey from this tarball,
        # downloaded from the panel and checked against its SHA256SUMS, not from
        # git (roomkey's repository is private); updates come from the panel too
        --bundle) RK_BUNDLE="${2:-}"; shift; shift || true ;;
        --join)  RK_JOIN="${2:-}";  shift; shift || true ;;
        --repo)
            if [[ "${2:-}" =~ ^https://[A-Za-z0-9.-]+/[A-Za-z0-9._/-]+$ ]]; then STACK_REPO="$2"; STACK_REPO_GIVEN=1
            else echo "--repo: an https:// git URL" >&2; exit 2; fi
            shift; shift || true ;;
        *) shift ;;   # other arguments are ignored, as before
    esac
done
if [[ -n "$RK_PANEL" || -n "$RK_JOIN" ]] && [[ -z "$RK_PANEL" || -z "$RK_JOIN" ]]; then
    echo "$(bt "--panel 和 --join 要一起使用（面板给出的安装命令里两个都有）。" "--panel and --join go together (the panel's install command has both).")" >&2
    exit 2
fi
export RK_LANG="${RK_LANG:-$_bt_lang}"

banner() {
    local BC='\033[96m' BB='\033[94m' WH='\033[97m' DM='\033[2m'
    local L1='     _    ___          ____    ____    __  __ '
    local L2='    | |  / _ \        |  _ \  / ___| |  \/  |'
    local L3=" _  | | | | | |       | |_) | \___ \ | |\/| |"
    local L4='| |_| | | |_| |       |  __/   ___) | | |  | |'
    local L5=' \___/   \__\_|       |_|     |____/ |_|  |_|'
    echo ""
    printf "  ${BOLD}${BC}%s${NC}\n"  "$L1"
    printf "  ${BOLD}${BC}%s${NC}\n"  "$L2"
    printf "  ${BOLD}${BB}%s${NC}\n"  "$L3"
    printf "  ${BOLD}${BB}%s${NC}\n"  "$L4"
    printf "  ${BOLD}${BC}%s${NC}\n"  "$L5"
    printf "\n"
    printf "  ${BOLD}${WH}roomkey${NC}  ${DM}·····${NC}  ${YELLOW}◆ github.com/The1UNeed/roomkey${NC}\n"
    echo ""
}

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -eq 0 ]] || die "$(bt "请以 root 身份运行：  sudo bash <(curl -fsSL <url>)" "Please run as root:  sudo bash <(curl -fsSL <url>)")"

banner

# ── Helper: install packages via available package manager ────────────────────
_pkg_install() {
    if command -v apt-get &>/dev/null; then
        apt-get update -qq && apt-get install -y "$@"
    elif command -v dnf &>/dev/null; then
        dnf install -y "$@"
    elif command -v yum &>/dev/null; then
        yum install -y "$@"
    elif command -v apk &>/dev/null; then
        # --no-cache refreshes the index for this transaction and removes it
        # afterwards, which is the usual Alpine server convention.
        apk add --no-cache "$@"
    else
        die "$(bt "无法自动安装软件包，请手动安装： $*" "Cannot install packages automatically. Please install manually: $*")"
    fi
}

# ── Ensure curl is available (may already be installed) ───────────────────────
if ! command -v curl &>/dev/null; then
    log_step "$(bt "正在安装 curl..." "Installing curl...")"
    _pkg_install curl
    log_ok "$(bt "curl 已安装。" "curl installed.")"
fi

# ── Install git if missing ────────────────────────────────────────────────────
if [[ -z "$RK_BUNDLE" ]] && ! command -v git &>/dev/null; then
    log_step "$(bt "正在安装 git..." "Installing git...")"
    _pkg_install git
    log_ok "$(bt "git 已安装。" "git installed.")"
fi

# ── Slim checkout ─────────────────────────────────────────────────────────────
# 服务器只需要脚本：README、截图、CI 配置和测试不放进 $RK_DIR（sparse checkout），
# 之后 pull 也不下载它们的内容（partial clone 过滤）。老的完整克隆在这里就地转换。
# 与 lib/common.sh 的 rk_repo_slim 相同（菜单自动更新和 update.sh 用那份），两处同步修改。
_rk_slim() {   # <repo dir>
    local d="$1" want
    want=$(printf '%s\n' '/*' '!/README*.md' '!/.github/' '!/tests/')
    if [[ "$(git -C "$d" config --get core.sparseCheckout || true)" != true \
          || "$(cat "$d/.git/info/sparse-checkout" 2>/dev/null)" != "$want" ]]; then
        mkdir -p "$d/.git/info"
        printf '%s\n' "$want" > "$d/.git/info/sparse-checkout"
        git -C "$d" config core.sparseCheckout true
        git -C "$d" read-tree -mu HEAD
    fi
    if [[ -z "$(git -C "$d" config --get remote.origin.promisor || true)" ]]; then
        git -C "$d" config remote.origin.promisor true
        git -C "$d" config remote.origin.partialclonefilter blob:none
        # git 2.24 之前只认这个扩展项，之后的 fetch 过滤条件也只读 core.partialCloneFilter
        git -C "$d" config core.repositoryformatversion 1
        git -C "$d" config extensions.partialClone origin
        git -C "$d" config core.partialCloneFilter blob:none
    fi
}

# ── Joining a panel ───────────────────────────────────────────────────────────
# roomkey agent join downloads roomkey-agent (checked against the release's SHA256SUMS),
# trades the one-time token for this server's own and runs it as a service. It
# opens no port: it connects out to the panel.
_rk_join_panel() {
    log_step "$(bt "正在接入面板 ${RK_PANEL} ..." "Connecting to the panel at ${RK_PANEL} ...")"
    # the token in the environment, not on roomkey's command line (ps shows those)
    RK_PANEL_URL="$RK_PANEL" RK_AGENT_TOKEN="$RK_JOIN" bash "$RK_DIR/manager.sh" agent join --panel "$RK_PANEL"
}

# An install from before roomkey had its own names (/opt/psm): it moves with
# its own upgrade (服务器 → 升级 agent), not by installing again over it.
if [[ -z "${RK_DIR_OVERRIDE:-}" && -f /opt/psm/manager.sh && ! -L /opt/psm ]]; then
    die "$(bt "这台服务器装的是改名前的版本（/opt/psm）：在面板「服务器」页点「升级」，它会自己换成 roomkey 的名字。不要再运行安装命令。" "This server has the install from before the rename (/opt/psm): use Upgrade on the panel's Servers page and it moves to roomkey's names by itself. Don't run the install command again.")"
fi

# ── From the panel's bundle (roomkey's private install) ───────────────────────
if [[ -n "$RK_BUNDLE" ]]; then
    [[ -n "$RK_PANEL" && -f "$RK_BUNDLE" ]] || die "$(bt "--bundle 要和 --panel、--join 一起使用。" "--bundle goes with --panel and --join.")"
    # a git checkout here is another install (upstream's, an older one): roomkey
    # joins fresh servers, so it is left alone and said
    if [[ -d "$RK_DIR/.git" ]]; then
        die "$(bt "${RK_DIR} 里已经有一个用 git 安装的 roomkey：roomkey 只接入全新的服务器。请重装系统后再运行安装命令。" "${RK_DIR} already holds a roomkey installed with git: roomkey joins fresh servers only. Reinstall the OS, then run the install command again.")"
    fi
    log_step "$(bt "正在从面板安装 roomkey 到 $RK_DIR ..." "Installing roomkey from the panel into $RK_DIR ...")"
    mkdir -p "$RK_DIR" && tar -xzf "$RK_BUNDLE" -C "$RK_DIR" && [[ -f "$RK_DIR/install.sh" ]] \
        || die "$(bt "解包失败：$RK_DIR 中没有 install.sh。" "Unpacking failed: no install.sh in $RK_DIR.")"
    printf 'panel\n' > "$RK_DIR/.roomkey-source"
    find "$RK_DIR" -name '*.sh' -exec chmod +x {} + 2>/dev/null || true
    log_ok "$(bt "roomkey 已解包。" "roomkey unpacked.")"
    RK_UNATTENDED=1 bash "$RK_DIR/install.sh"
    _rk_join_panel
    exit $?
fi

# ── Clone or update ───────────────────────────────────────────────────────────
if [[ -d "$RK_DIR/.git" ]]; then
    # --repo names where roomkey must come from: a checkout of another repository
    # (upstream's, say) is not quietly kept and updated from there
    rk_origin=$(git -C "$RK_DIR" remote get-url origin 2>/dev/null || true)
    if [[ -n "$STACK_REPO_GIVEN" && "${rk_origin%.git}" != "${STACK_REPO%.git}" ]]; then
        echo "$(bt "已安装的 roomkey（${RK_DIR}）来自 ${rk_origin:-未知}，不是 ${STACK_REPO}。迁移：git -C ${RK_DIR} remote set-url origin ${STACK_REPO} && git -C ${RK_DIR} fetch origin && git -C ${RK_DIR} reset --hard origin/${RK_BRANCH}，然后重新运行安装命令。" "roomkey in ${RK_DIR} comes from ${rk_origin:-unknown}, not ${STACK_REPO}. To move it: git -C ${RK_DIR} remote set-url origin ${STACK_REPO} && git -C ${RK_DIR} fetch origin && git -C ${RK_DIR} reset --hard origin/${RK_BRANCH}, then run the install command again.")" >&2
        exit 1
    fi
    log_step "$(bt "正在更新已安装的 roomkey（${RK_DIR}）..." "Updating existing roomkey installation at ${RK_DIR} ...")"
    # 用户数据（config/、backup/、logs/）不受 git 管理（.gitignore）。手动改过的脚本会让 git pull 拒绝合并、
    # 整次更新直接中止 —— 先把改动存成补丁（不丢），再还原到 HEAD。未跟踪文件不动。
    # 安装/更新都会 chmod +x 脚本，仓库里记为 100644 的文件因此显示为"已修改"，
    # 上游一改到它们 pull 就失败。权限不算本地修改：关掉 core.fileMode。
    git -C "$RK_DIR" config core.fileMode false
    if ! git -C "$RK_DIR" diff --quiet HEAD -- 2>/dev/null; then
        rk_patch="${HOME:-/root}/roomkey-local-changes-$(date +%Y%m%d%H%M%S).patch"
        git -C "$RK_DIR" diff HEAD > "$rk_patch"
        git -C "$RK_DIR" reset -q --hard HEAD
        log_warn "$(bt "$RK_DIR 中有本地修改，已保存到 $rk_patch 并还原，以便更新。" "Local changes in $RK_DIR were saved to $rk_patch and reverted so the update can proceed.")"
    fi
    _rk_slim "$RK_DIR" || log_warn "$(bt "精简检出失败，按完整检出继续更新。" "Could not slim the checkout; updating the full checkout instead.")"
    # --no-stat: the diffstat after a fast-forward reads every changed file,
    # which would download the READMEs and screenshots the slim checkout skips.
    if ! git -C "$RK_DIR" pull --ff-only --no-stat; then
        # 历史分叉（本地提交、被改写的浅克隆等）：以远端为准，本地提交仍可从 git reflog 找回
        log_warn "$(bt "无法快进更新，正在重置到远端 ${RK_BRANCH}（本地提交可用 git reflog 找回）..." "Cannot fast-forward; resetting to remote ${RK_BRANCH} (local commits stay in git reflog)...")"
        git -C "$RK_DIR" fetch origin "$RK_BRANCH"
        git -C "$RK_DIR" reset -q --hard FETCH_HEAD
    fi
    find "$RK_DIR" -name '*.sh' -not -path '*/.git/*' -exec chmod +x {} + 2>/dev/null || true
    log_ok "$(bt "roomkey 已更新。" "roomkey updated.")"

    rk_cmd_target="$(readlink -f /usr/local/bin/roomkey 2>/dev/null || true)"
    if [[ ! -x /usr/local/bin/roomkey || "$rk_cmd_target" != "$RK_DIR/manager.sh" || ! -d "$RK_DIR/config" ]]; then
        log_warn "$(bt "现有安装不完整，正在运行安装程序修复..." "Existing checkout is incomplete; running installer to repair it...")"
        [[ -n "$RK_PANEL" ]] || exec bash "$RK_DIR/install.sh"
        RK_UNATTENDED=1 bash "$RK_DIR/install.sh"
    fi
    if [[ -n "$RK_PANEL" ]]; then
        _rk_join_panel
        exit $?
    fi

    echo ""
    echo -e "  $(bt "运行 ${BOLD}roomkey${NC} 打开菜单。" "Run ${BOLD}roomkey${NC} to open the menu.")"
    echo ""
    exit 0
fi

log_step "$(bt "正在克隆 roomkey 到 $RK_DIR ..." "Cloning roomkey to $RK_DIR ...")"
[[ -n "$STACK_REPO" ]] || die "$(bt "请用面板给出的安装命令（服务器 → 添加服务器）。" "Use the install command the panel gives (Servers → Add server).")"
git clone --depth=1 --filter=blob:none --no-checkout -b "$RK_BRANCH" "$STACK_REPO" "$RK_DIR"
# the slim checkout is what writes the files here: when it fails, a plain
# checkout does it instead (an old git without sparse checkout, say)
_rk_slim "$RK_DIR" || {
    log_warn "$(bt "精简检出失败，改为完整检出。" "Could not slim the checkout; checking out in full.")"
    git -C "$RK_DIR" config core.sparseCheckout false 2>/dev/null || true
    git -C "$RK_DIR" checkout -q -f "$RK_BRANCH" || true
}
[[ -f "$RK_DIR/install.sh" ]] || die "$(bt "检出失败：$RK_DIR 中没有 install.sh。" "Checkout failed: no install.sh in $RK_DIR.")"
log_ok "$(bt "仓库已下载。" "Repository downloaded.")"

# ── Hand off to the real installer ───────────────────────────────────────────
if [[ -n "$RK_PANEL" ]]; then
    RK_UNATTENDED=1 bash "$RK_DIR/install.sh"
    _rk_join_panel
    exit $?
fi
exec bash "$RK_DIR/install.sh"
