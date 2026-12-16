#!/bin/sh
# $1 = TARGET_DIR, $2 = flavor suffix ("" = i686, "64" = x86_64)
set -e
T="$1"; B="$(dirname "$0")"; SFX="${2:-}"
EXT="$(cd "$B/../.." && pwd)"
install -D -m 0644 "$EXT/VERSION" "$T/etc/thinrdp/version"
install -D -m 0644 "$EXT/GITHUB_REPO" "$T/etc/thinrdp/github-repo"
case "$SFX" in "") echo i686 ;; 64) echo x86_64 ;; esac > "$T/etc/thinrdp/flavor"
install -D -m 0755 "$B/stage1/udhcpc.script" "$T/usr/share/thinrdp/udhcpc.script"
ln -sf ../run/thinrdp/resolv.conf "$T/etc/resolv.conf"
# we start dropbear ourselves only when an SSH key is configured
rm -f "$T/etc/init.d/S50dropbear" "$T/etc/init.d/S40network" "$T/etc/init.d/S02sysctl" "$T/etc/init.d/S01syslogd" "$T/etc/init.d/S02klogd" "$T/etc/init.d/S50httpd" "$T/etc/init.d/S40xorg" "$T/etc/init.d/S50crond"
# keep only radeon microcode for pre-GCN cards (r100..northern islands)
if [ -d "$T/lib/firmware/radeon" ]; then
    cd "$T/lib/firmware/radeon"
    for f in *; do
        case "$f" in
            R[1-7]*|r[1-7]*|RS*|RV*|rs*|rv*|SUMO*|PALM*|CEDAR*|REDWOOD*|JUNIPER*|CYPRESS*|HEMLOCK*|BARTS*|TURKS*|CAICOS*|CAYMAN*|ARUBA*|BTC*) ;;
            *) rm -f "$f" ;;
        esac
    done
    cd - >/dev/null
fi
# no docs, headers, static libs on a RAM-only box
rm -rf "$T/usr/share/man" "$T/usr/share/doc" "$T/usr/share/info" "$T/usr/include" \
       "$T/usr/share/gtk-doc" "$T/usr/lib/pkgconfig" "$T/usr/share/aclocal"
find "$T" -name '*.a' -delete
