#!/usr/bin/env bash
# Which version the Release workflow (.github/workflows/release.yml) publishes.
#
#   INPUT_VERSION  the version asked for (x.y.z or vx.y.z), or empty
#   INPUT_BUMP     patch | minor | major: with no version, the part to raise when
#                  PANEL_VERSION is already released
#   RELEASE_REPO   owner/name of the repository releases are published in
#                  (default: GITHUB_REPOSITORY, the one the workflow runs in)
#   RELEASED_TAGS  (tests) the tags taken as released, one per line, instead of
#                  that repository's
#
# Prints key=value lines for $GITHUB_OUTPUT:
#   version, tag      what is released (vX.Y.Z)
#   code_version      PANEL_VERSION as committed
#   bump              true when PANEL_VERSION has to be changed to version
#   latest            the newest vX.Y.Z already released, or empty
#   agent_version     roomkey-agent's version (AGENT_VERSION = agentVersion = RK_AGENT_VERSION)
#   agent_tag         agent-vA.B.C when that roomkey-agent is not released yet, else empty
set -euo pipefail
RELEASE_REPO=${RELEASE_REPO:-${GITHUB_REPOSITORY:-}}

die() { echo "release: $*" >&2; exit 1; }

root=$(git rev-parse --show-toplevel)
index="$root/panel/worker/src/index.ts"
code=$(sed -n "s/^const PANEL_VERSION = '\(.*\)'/\1/p" "$index")
agent=$(sed -n "s/^const AGENT_VERSION = '\(.*\)'/\1/p" "$index")
agent_go=$(sed -n 's/^const agentVersion = "\(.*\)"/\1/p' "$root/stack/agent/main.go")
agent_sh=$(sed -n 's/^RK_AGENT_VERSION="\(.*\)"/\1/p' "$root/stack/lib/agent.sh")

# x.y.z without leading zeros (bash would read 08 as octal)
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
[[ $code =~ $semver ]] || die "PANEL_VERSION in panel/worker/src/index.ts is not x.y.z: '$code'"
[[ -n $agent && $agent == "$agent_go" && $agent == "$agent_sh" ]] \
    || die "roomkey-agent's versions differ: AGENT_VERSION '$agent' (panel/worker/src/index.ts), agentVersion '$agent_go' (stack/agent/main.go), RK_AGENT_VERSION '$agent_sh' (stack/lib/agent.sh)"

if [[ -n ${RELEASED_TAGS+x} ]]; then
    tags=$RELEASED_TAGS
else
    [[ -n ${RELEASE_REPO:-} ]] || die "RELEASE_REPO (or GITHUB_REPOSITORY) is not set"
    tags=$(git ls-remote --tags --refs "https://github.com/$RELEASE_REPO.git" | sed 's#.*refs/tags/##') \
        || die "could not list the tags of $RELEASE_REPO"
fi
released() { grep -Fqx "$1" <<<"$tags"; }
# a > b, both x.y.z
newer() { [[ $1 != "$2" && $(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1) == "$1" ]]; }

latest=$(sed -n 's/^v//p' <<<"$tags" | grep -E "$semver" | sort -V | tail -n 1 || true)

if [[ -n ${INPUT_VERSION:-} ]]; then
    version=${INPUT_VERSION#v}
    [[ $version =~ $semver ]] || die "'$INPUT_VERSION' is not a version x.y.z (the panel's updater takes only those)"
elif [[ -z $latest ]] || newer "$code" "$latest"; then
    version=$code
else
    IFS=. read -r major minor patch <<<"$latest"
    case ${INPUT_BUMP:-patch} in
        major) version="$((major + 1)).0.0" ;;
        minor) version="$major.$((minor + 1)).0" ;;
        patch) version="$major.$minor.$((patch + 1))" ;;
        *) die "bump is patch, minor or major, not '$INPUT_BUMP'" ;;
    esac
fi

released "v$version" && die "v$version is already released"
[[ -z $latest ]] || newer "$version" "$latest" || die "v$version is not newer than the latest release, v$latest"
[[ $version == "$code" ]] || newer "$version" "$code" || die "v$version is older than PANEL_VERSION $code in the code"

agent_tag=""
if ! released "agent-v$agent"; then
    agent_tag="agent-v$agent"
elif [[ -z ${RELEASED_TAGS+x} ]]; then
    status=$(curl -sSLI -o /dev/null -w '%{http_code}' "https://github.com/$RELEASE_REPO/releases/download/agent-v$agent/SHA256SUMS" || true)
    case $status in
        200) ;;
        # the tag went up but its release workflow failed: pushing it again would not run it
        404) die "agent-v$agent is tagged on $RELEASE_REPO but has no release: re-run its roomkey-agent release run, then release again" ;;
        *) die "could not check agent-v$agent's release on $RELEASE_REPO (HTTP ${status:-no answer}): run Release again" ;;
    esac
fi

bump=false
[[ $version == "$code" ]] || bump=true

cat <<EOF
version=$version
tag=v$version
code_version=$code
bump=$bump
latest=${latest:+v$latest}
agent_version=$agent
agent_tag=$agent_tag
EOF
