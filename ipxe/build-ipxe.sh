#!/bin/sh
# Build undionly.kpxe (BIOS PXE chainloader) with the ThinRDP script embedded.
set -e
cd "$(dirname "$0")"
VER=$(cat ../ext/VERSION); REPO=$(cat ../ext/GITHUB_REPO)
PAGES="https://$(echo ${REPO%%/*} | tr A-Z a-z).github.io/${REPO#*/}"
sed -e "s|@VER@|$VER|g" -e "s|@PAGES@|$PAGES|g" embed.ipxe.in > embed.ipxe
mkdir -p out
docker --context "${DOCKER_CONTEXT:-colima-thinbuild}" run --rm -v "$PWD":/w -w /tmp debian:trixie sh -ec '
  apt-get update -qq >/dev/null
  apt-get install -y -qq --no-install-recommends git ca-certificates make perl liblzma-dev \
      gcc libc6-dev gcc-x86-64-linux-gnu binutils-x86-64-linux-gnu >/dev/null
  git clone -q --depth 1 https://github.com/ipxe/ipxe.git
  cp /w/general.h ipxe/src/config/local/general.h
  cd ipxe/src
  make -s -j8 CROSS=x86_64-linux-gnu- EMBED=/w/embed.ipxe bin-i386-pcbios/undionly.kpxe
  cp bin-i386-pcbios/undionly.kpxe /w/out/
  git rev-parse --short HEAD > /w/out/ipxe-commit'
ls -la out
