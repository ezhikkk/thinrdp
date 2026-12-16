#!/bin/sh
# Split TARGET_DIR into: tiny stage1 initrd + squashfs packs; lay out a TFTP root.
# $2 = flavor suffix: "" for i686, "64" for x86_64. Every file this flavor ships carries it
# (vmlinuz64, initrd64.xz, system64.sqfs, fw-amdgpu64.sqfs...), so both flavors share one
# directory, one TFTP rule set and one site config.
set -e
B="$(dirname "$(readlink -f "$0")")"; X="${2:-}"
T="$TARGET_DIR"; O="$BINARIES_DIR/tftp"; H="$HOST_DIR/bin"
rm -rf "$O" "$BINARIES_DIR/stage1"; mkdir -p "$O/thinrdp/hosts"
SQ="-noappend -all-root -comp xz -Xbcj x86 -b 256K -no-progress -quiet"

# --- packs ---
GPUFW="radeon amdgpu i915 xe"
EXC=""; for g in $GPUFW; do EXC="$EXC -e lib/firmware/$g"; done
"$H/mksquashfs" "$T" "$O/thinrdp/system$X.sqfs" $SQ -wildcards -e 'lib/modules' $EXC
rm -rf "$BINARIES_DIR/pk"; mkdir -p "$BINARIES_DIR/pk/modules/lib"
cp -a "$T/lib/modules" "$BINARIES_DIR/pk/modules/lib/"
"$H/mksquashfs" "$BINARIES_DIR/pk/modules" "$O/thinrdp/modules$X.sqfs" $SQ
mkpack() {  # mkpack <pack> <firmware dirs...>
    p=$1; shift; d="$BINARIES_DIR/pk/$p/lib/firmware"; mkdir -p "$d"; n=0
    for f in "$@"; do [ -d "$T/lib/firmware/$f" ] && { cp -a "$T/lib/firmware/$f" "$d/"; n=1; }; done
    [ $n = 1 ] && "$H/mksquashfs" "$BINARIES_DIR/pk/$p" "$O/thinrdp/$p$X.sqfs" $SQ
    return 0
}
mkpack fw-radeon radeon
mkpack fw-amdgpu amdgpu
mkpack fw-intel i915 xe

# --- stage1 initrd: busybox + its libs + NIC firmware + /init ---
S="$BINARIES_DIR/stage1"
mkdir -p "$S/bin" "$S/lib" "$S/etc" "$S/proc" "$S/sys" "$S/dev" "$S/run" "$S/newroot" "$S/lib/firmware"
cp -a "$T/bin/busybox" "$S/bin/"
for l in ld-linux.so.2 ld-linux-x86-64.so.2 libc.so.6 libm.so.6 libresolv.so.2 libcrypt.so.1; do
    [ -e "$T/lib/$l" ] && cp -L "$T/lib/$l" "$S/lib/"
done
[ -e "$S/lib/ld-linux-x86-64.so.2" ] && ln -s lib "$S/lib64"
for fw in rtl_nic tigon bnx2; do
    [ -d "$T/lib/firmware/$fw" ] && cp -a "$T/lib/firmware/$fw" "$S/lib/firmware/"
done
install -m 0755 "$B/stage1/init" "$S/init"
mkdir -p "$S/etc/thinrdp"
cp "$T/etc/thinrdp/version" "$T/etc/thinrdp/github-repo" "$T/etc/thinrdp/flavor" "$S/etc/thinrdp/"
echo "$X" > "$S/etc/thinrdp/suffix"
( cd "$O/thinrdp" && sha256sum *"$X".sqfs ) > "$S/etc/thinrdp/SHA256SUMS"
ln -sf ../run/thinrdp/resolv.conf "$S/etc/resolv.conf"
printf 'hosts: files dns\n' > "$S/etc/nsswitch.conf"
printf '127.0.0.1 localhost\n' > "$S/etc/hosts"
install -m 0755 "$B/stage1/udhcpc.script" "$S/etc/udhcpc.script"
install -m 0644 "$B/stage1/packs.map" "$S/etc/packs.map"
( cd "$S" && find . | cpio -o -H newc -R 0:0 --quiet ) | xz --check=crc32 -9e > "$O/thinrdp/initrd$X.xz"
cp "$BINARIES_DIR/bzImage" "$O/thinrdp/vmlinuz$X"

# --- PXE menu (i686 only: pxelinux is the no-iPXE fallback) + sample config ---
if [ -z "$X" ]; then
    cp "$BINARIES_DIR/syslinux/pxelinux.bin" "$O/pxelinux.0" 2>/dev/null || cp "$BINARIES_DIR/pxelinux.bin" "$O/pxelinux.0"
    for c in ldlinux.c32; do
        f=$(find "$BINARIES_DIR" "$BUILD_DIR"/syslinux-*/ -name $c -path '*bios*' 2>/dev/null | head -1)
        [ -n "$f" ] || f=$(find "$BINARIES_DIR" "$BUILD_DIR"/syslinux-* -name $c | head -1)
        cp "$f" "$O/"
    done
    mkdir -p "$O/pxelinux.cfg"
    cp "$B/tftp/pxelinux.cfg" "$O/pxelinux.cfg/default"
    cp "$B/tftp/boot.msg" "$O/boot.msg"
fi
cp "$B/tftp/thinrdp.conf" "$O/thinrdp/thinrdp.conf"
cp "$B/tftp/host-example.conf" "$O/thinrdp/hosts/00-11-22-33-44-55.conf.example"
( cd "$O/thinrdp" && sha256sum vmlinuz$X initrd$X.xz *"$X".sqfs ) > "$O/thinrdp/SHA256SUMS$X"
cp "$T/etc/thinrdp/version" "$O/thinrdp/VERSION"
( cd "$O" && ls -la . thinrdp && du -sh . ) > "$BINARIES_DIR/tftp-sizes.txt"
cat "$BINARIES_DIR/tftp-sizes.txt"
