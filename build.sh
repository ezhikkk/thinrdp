#!/bin/sh
# Build inside Colima profile "thinbuild". Output stays on an ext4 docker volume.
#   ./build.sh [make targets]             i686 flavor   -> out-tftp/
#   FLAVOR=x86_64 ./build.sh [targets]    x86_64 flavor -> out-tftp64/
set -e
cd "$(dirname "$0")"
case "${FLAVOR:-i686}" in
    i686)   CFG=thinrdp_defconfig;   OUT=/work/out;   DST=out-tftp ;;
    x86_64) CFG=thinrdp64_defconfig; OUT=/work/out64; DST=out-tftp64 ;;
    *) echo "FLAVOR must be i686 or x86_64" >&2; exit 1 ;;
esac
export DOCKER_CONTEXT=colima-thinbuild
docker build -q -t thinrdp-builder . >/dev/null
docker volume create thinrdp-work >/dev/null
docker run --rm -u 0 -v thinrdp-work:/work thinrdp-builder chown builder /work
docker run --rm -e CFG=$CFG -e OUT=$OUT -v thinrdp-work:/work -v "$PWD":/src:ro thinrdp-builder sh -ec '
  # per-flavor copies of the sources: two flavors can build at the same time
  rsync -a --delete --exclude /dl /src/buildroot-2026.02.3/ $OUT-br/; export BR2_DL_DIR=/work/dl
  rsync -a --delete /src/ext/ $OUT-ext/
  cd $OUT-br
  make O=$OUT BR2_EXTERNAL=$OUT-ext $CFG >/dev/null
  make O=$OUT BR2_EXTERNAL=$OUT-ext olddefconfig >/dev/null
  make O=$OUT BR2_JOBS=${JOBS:-10} '"$*"'
'
rm -rf $DST && mkdir $DST
docker run --rm -v thinrdp-work:/work -v "$PWD/$DST":/o thinrdp-builder \
  sh -c "cp -a $OUT/images/tftp/. /o/ && cat $OUT/images/tftp-sizes.txt"
