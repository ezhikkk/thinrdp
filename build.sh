#!/bin/sh
# Build inside Colima profile "thinbuild". Output stays on an ext4 docker volume.
set -e
cd "$(dirname "$0")"
export DOCKER_CONTEXT=colima-thinbuild
docker build -q -t thinrdp-builder . >/dev/null
docker volume create thinrdp-work >/dev/null
docker run --rm -u 0 -v thinrdp-work:/work thinrdp-builder chown builder /work
docker run --rm -v thinrdp-work:/work -v "$PWD":/src:ro thinrdp-builder sh -ec '
  rsync -a --delete --exclude /dl /src/buildroot-2026.02.3/ /work/br/; export BR2_DL_DIR=/work/dl
  rsync -a --delete /src/ext/ /work/ext/
  cd /work/br
  make O=/work/out BR2_EXTERNAL=/work/ext thinrdp_defconfig >/dev/null
  make O=/work/out BR2_EXTERNAL=/work/ext olddefconfig >/dev/null
  make O=/work/out BR2_JOBS=10 '"$*"'
'
rm -rf out-tftp && mkdir out-tftp
docker run --rm -v thinrdp-work:/work -v "$PWD/out-tftp":/o thinrdp-builder \
  sh -c 'cp -a /work/out/images/tftp/. /o/ && cat /work/out/images/tftp-sizes.txt'
