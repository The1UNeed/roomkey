#!/usr/bin/env bash
# roomkey agent upgrade with roomkey-agent already at this version (only roomkey changed):
# the agent is restarted all the same, running or not, so the panel sees the
# new roomkey version and capabilities at the next sync rather than within the hour.

set -euo pipefail

RK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
fail() { echo "agent-upgrade: $*" >&2; exit 1; }

# $1: "active" or "inactive" → the service calls made, one per line (to a file:
# the helper sends the service manager's own output to /dev/null)
calls_for() {
    : >"$tmp_dir/calls"
    ( set -euo pipefail
      # shellcheck source=/dev/null
      source "$RK_ROOT/lib/agent.sh"
      log_ok() { :; }
      svc_is_active() { echo "is_active $1" >>"$tmp_dir/calls"; [[ "$state" == active ]]; }
      svc_restart() { echo "restart $1" >>"$tmp_dir/calls"; }
      state="$1"
      _agent_restart_same
    )
    cat "$tmp_dir/calls"
}

out=$(calls_for active)
grep -qx "restart roomkey-agent" <<<"$out" || fail "a running roomkey-agent was not restarted after a roomkey-only update: $out"
out=$(calls_for inactive)
grep -qx "restart roomkey-agent" <<<"$out" || fail "a stopped roomkey-agent was not started: $out"
[[ $(grep -c "^restart " <<<"$out") -eq 1 ]] || fail "restarted more than once: $out"

echo "ok: a roomkey-only upgrade restarts roomkey-agent, so the panel sees the new roomkey at once"
