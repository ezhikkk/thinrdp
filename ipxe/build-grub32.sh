#!/bin/sh
# grubia32.efi: GRUB for 32-bit UEFI firmware with grubia32.cfg embedded (see that file).
set -e
cd "$(dirname "$0")"; mkdir -p out
docker --context "${DOCKER_CONTEXT:-colima-thinbuild}" run --rm --platform linux/amd64 -v "$PWD":/w debian:trixie sh -ec '
  apt-get update -qq >/dev/null
  apt-get install -y -qq --no-install-recommends grub-efi-ia32-bin grub-common >/dev/null
  grub-mkimage -O i386-efi -o /w/out/grubia32.efi -p "" -c /w/grubia32.cfg \
    normal linux echo test sleep reboot net efinet tftp http efi_gop efi_uga all_video
  dpkg-query -W -f "\${Version}\n" grub-efi-ia32-bin > /w/out/grub-version'
ls -la out/grubia32.efi
