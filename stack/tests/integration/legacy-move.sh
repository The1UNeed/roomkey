#!/usr/bin/env bash
# Runs legacy-move-systemd.sh: the old tree from a git ref of this repository
# (any commit from before the rename, e.g. the one before "Rename PSM to
# roomkey"), the new one from this checkout.
#
#   tests/integration/legacy-move.sh <git ref from before the rename> [debian|ubuntu24|ubuntu22]
#   LEGACY_CUT_SHORT=1 …: the move is started by a timer run instead (a move cut short)

set -euo pipefail
ref="${1:?usage: $0 <git ref from before the rename> [debian|ubuntu24|ubuntu22]}"
os="${2:-debian}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/integration/container.sh
source "$here/container.sh"   # it_start, it_copy_tree, root

repo="$(git -C "${root:?}" rev-parse --show-toplevel)"
old="$(mktemp)"
git -C "$repo" archive --format=tar.gz "$ref:stack" > "$old"

name="roomkey-it-legacy-$$"
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; rm -f "$old"; }
trap cleanup EXIT
it_start "$os" "$name"
it_copy_tree "$name"
docker cp "$old" "$name:/root/legacy.tgz"
echo "== $os / legacy move from $ref"
docker exec -e LEGACY_CUT_SHORT="${LEGACY_CUT_SHORT:-}" "$name" bash /opt/roomkey/tests/integration/legacy-move-systemd.sh
