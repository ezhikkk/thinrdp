#!/bin/sh
# Cross-compile thinrdp-mgr and produce RouterOS-importable image tarballs:
#   dist/thinrdp-mgr-{amd64,arm64,armv7}.tar   (docker save format)
set -e
cd "$(dirname "$0")"
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-colima-thinbuild}
VER=${VER:-$(cat ../VERSION 2>/dev/null || echo dev)}
mkdir -p bin dist
docker run --rm -v "$PWD":/src -w /src golang:1.24-alpine sh -ec "
  for t in amd64: arm64: arm:7; do
    a=\${t%%:*}; v=\${t#*:}; suf=\$a; [ -n \"\$v\" ] && suf=\${a}v\$v
    CGO_ENABLED=0 GOOS=linux GOARCH=\$a GOARM=\$v go build -trimpath \
      -ldflags '-s -w -X main.version=$VER' -o bin/thinrdp-mgr-\$suf .
  done"
# RouterOS-friendly classic docker-save tarballs (uncompressed layer)
python3 mkrosimage.py bin/thinrdp-mgr-amd64 amd64 - dist/thinrdp-mgr-amd64.tar
python3 mkrosimage.py bin/thinrdp-mgr-arm64 arm64 v8 dist/thinrdp-mgr-arm64.tar
python3 mkrosimage.py bin/thinrdp-mgr-armv7 arm v7 dist/thinrdp-mgr-arm.tar
rm -f dist/thinrdp-mgr-armv7.tar
ls -la dist
