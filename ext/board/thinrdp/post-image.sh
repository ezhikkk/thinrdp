#!/bin/sh
# Split TARGET_DIR into: tiny stage1 initrd + squashfs packs; lay out a TFTP root.
set -e
B="$(dirname "$(readlink -f "$0")")"
T="$TARGET_DIR"; O="$BINARIES_DIR/tftp"; H="$HOST_DIR/bin"
rm -rf "$O" "$BINARIES_DIR/stage1"; mkdir -p "$O/thinrdp/hosts" "$O/pxelinux.cfg"
SQ="-noappend -all-root -comp xz -Xbcj x86 -b 256K -no-progress -quiet"

# --- packs ---
"$H/mksquashfs" "$T" "$O/thinrdp/system.sqfs" $SQ -wildcards \
    -e 'lib/modules' -e 'lib/firmware/radeon' -e 'lib/firmware/amdgpu'
mkdir -p "$BINARIES_DIR/pk/modules/lib" "$BINARIES_DIR/pk/fw-radeon/lib/firmware"
rm -rf "$BINARIES_DIR/pk/modules/lib/modules" "$BINARIES_DIR/pk/fw-radeon/lib/firmware/radeon"
cp -a "$T/lib/modules" "$BINARIES_DIR/pk/modules/lib/"
"$H/mksquashfs" "$BINARIES_DIR/pk/modules" "$O/thinrdp/modules.sqfs" $SQ
if [ -d "$T/lib/firmware/radeon" ]; then
    cp -a "$T/lib/firmware/radeon" "$BINARIES_DIR/pk/fw-radeon/lib/firmware/"
    "$H/mksquashfs" "$BINARIES_DIR/pk/fw-radeon" "$O/thinrdp/fw-radeon.sqfs" $SQ
fi

# --- stage1 initrd: busybox + its libs + NIC firmware + /init ---
S="$BINARIES_DIR/stage1"
mkdir -p "$S/bin" "$S/lib" "$S/etc" "$S/proc" "$S/sys" "$S/dev" "$S/run" "$S/newroot" "$S/lib/firmware"
cp -a "$T/bin/busybox" "$S/bin/"
for l in ld-linux.so.2 libc.so.6 libm.so.6 libresolv.so.2 libcrypt.so.1; do
    [ -e "$T/lib/$l" ] && cp -L "$T/lib/$l" "$S/lib/"
done
for fw in rtl_nic tigon bnx2; do
    [ -d "$T/lib/firmware/$fw" ] && cp -a "$T/lib/firmware/$fw" "$S/lib/firmware/"
done
install -m 0755 "$B/stage1/init" "$S/init"
mkdir -p "$S/etc/thinrdp"
cp "$T/etc/thinrdp/version" "$T/etc/thinrdp/github-repo" "$S/etc/thinrdp/"
( cd "$O/thinrdp" && sha256sum *.sqfs ) > "$S/etc/thinrdp/SHA256SUMS"
ln -sf ../run/thinrdp/resolv.conf "$S/etc/resolv.conf"
printf 'hosts: files dns\n' > "$S/etc/nsswitch.conf"
printf '127.0.0.1 localhost\n' > "$S/etc/hosts"
install -m 0755 "$B/stage1/udhcpc.script" "$S/etc/udhcpc.script"
install -m 0644 "$B/stage1/packs.map" "$S/etc/packs.map"
( cd "$S" && find . | cpio -o -H newc -R 0:0 --quiet ) | xz --check=crc32 -9e > "$O/thinrdp/initrd.xz"
cp "$BINARIES_DIR/bzImage" "$O/thinrdp/vmlinuz"

# --- PXE loader + menu + sample config ---
cp "$BINARIES_DIR/syslinux/pxelinux.bin" "$O/pxelinux.0" 2>/dev/null || cp "$BINARIES_DIR/pxelinux.bin" "$O/pxelinux.0"
for c in ldlinux.c32; do
    f=$(find "$BINARIES_DIR" "$BUILD_DIR"/syslinux-*/ -name $c -path '*bios*' 2>/dev/null | head -1)
    [ -n "$f" ] || f=$(find "$BINARIES_DIR" "$BUILD_DIR"/syslinux-* -name $c | head -1)
    cp "$f" "$O/"
done
cp "$B/tftp/pxelinux.cfg" "$O/pxelinux.cfg/default"
cp "$B/tftp/boot.msg" "$O/boot.msg"
cp "$B/tftp/thinrdp.conf" "$O/thinrdp/thinrdp.conf"
cp "$B/tftp/host-example.conf" "$O/thinrdp/hosts/00-11-22-33-44-55.conf.example"
( cd "$O/thinrdp" && sha256sum vmlinuz initrd.xz *.sqfs ) > "$O/thinrdp/SHA256SUMS"
cp "$T/etc/thinrdp/version" "$O/thinrdp/VERSION"
( cd "$O" && ls -la . thinrdp && du -sh . ) > "$BINARIES_DIR/tftp-sizes.txt"
cat "$BINARIES_DIR/tftp-sizes.txt"
