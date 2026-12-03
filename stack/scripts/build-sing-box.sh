#!/usr/bin/env bash
# Builds roomkey's sing-box: the official release tag, with the V2Ray stats API
# (with_v2ray_api) added to the official build tags, so a server can count each
# user's traffic on sing-box nodes. Static (CGO off): one binary per arch serves
# glibc and musl alike. Tarballs are laid out as the official ones, plus
# SHA256SUMS, which lib/singbox/core.sh checks.
#
#   scripts/build-sing-box.sh VERSION OUT_DIR [ARCH…]     ARCH: amd64 arm64 armv7 (default: all)
#
# Needs git and Go (the version sing-box's go.mod asks for, or newer).
set -euo pipefail

ver="${1:?usage: build-sing-box.sh VERSION OUT_DIR [ARCH…]}"; out="${2:?OUT_DIR}"; shift 2
[[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version: X.Y.Z, a stable release" >&2; exit 2; }
(( $# )) || set -- amd64 arm64 armv7
mkdir -p "$out"; out=$(cd "$out" && pwd)
src=$(mktemp -d); trap 'rm -rf "$src"' EXIT
git clone -q --depth 1 --branch "v$ver" https://github.com/SagerNet/sing-box "$src/sing-box"
cd "$src/sing-box"
tags="$(cat release/DEFAULT_BUILD_TAGS_OTHERS),with_v2ray_api"
ldflags="-X 'github.com/sagernet/sing-box/constant.Version=$ver' $(cat release/LDFLAGS) -s -w -buildid="
for arch in "$@"; do
    case "$arch" in
        amd64) goarch=amd64; goarm= ;;
        arm64) goarch=arm64; goarm= ;;
        armv7) goarch=arm;   goarm=7 ;;
        *) echo "unknown arch: $arch" >&2; exit 2 ;;
    esac
    name="sing-box-$ver-linux-$arch"
    mkdir -p "$src/$name"
    CGO_ENABLED=0 GOOS=linux GOARCH=$goarch GOARM=$goarm \
        go build -trimpath -tags "$tags" -ldflags "$ldflags" -o "$src/$name/sing-box" ./cmd/sing-box
    cp LICENSE "$src/$name/"
    tar -czf "$out/$name.tar.gz" -C "$src" "$name"
done
cd "$out" && sha256sum sing-box-*.tar.gz > SHA256SUMS && cat SHA256SUMS
