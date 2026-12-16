#!/bin/sh
# The i686 flavor builds FreeRDP's SSE2/SSSE3 code (WITH_SSE2=ON) for CPUs that have it,
# but must still run on a Pentium III / Athlon XP. The SIMD files are compiled with
# -msse2/-mssse3, including their *_init_* functions, which run on every CPU before the
# feature check. This fails if the compiler put any SSE instruction into one of them.
set -e
cd "$(dirname "$0")/.."
DOCKER_CONTEXT=colima-thinbuild docker run --rm -v thinrdp-work:/work thinrdp-builder sh -ec '
  OD=$(ls /work/out/host/bin/*-objdump | head -1)
  L=$(ls /work/out/staging/usr/lib/libfreerdp2.so.2.* | head -1)
  fns=$($OD -t "$L" | awk "{print \$NF}" | grep -E "^(rfx_init_sse2|nsc_init_sse2|primitives_init_[A-Za-z0-9]+_opt)\$" | sort -u)
  bad=0; n=0
  for f in $fns; do
    n=$((n+1))
    hits=$($OD -d --no-show-raw-insn --disassemble="$f" "$L" | grep -E "%xmm|%ymm|\\b(movdq|pxor|pshuf|movq|movap|movup|lddqu)" || true)
    if [ -n "$hits" ]; then echo "SSE in $f:"; echo "$hits" | head -5; bad=1; fi
  done
  echo "checked $n init functions in $(basename $L)"
  [ $n -gt 5 ] || { echo "too few functions found - symbols stripped?"; exit 1; }
  [ $bad = 0 ] && echo "OK: no SSE before the run-time CPU check"
  exit $bad'
