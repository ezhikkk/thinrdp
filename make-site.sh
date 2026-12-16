#!/bin/sh
# Assemble the release site (GitHub Pages layout) into site/:
#   site/latest.txt, site/install.rsc, site/uninstall.rsc
#   site/v<ver>/tftp/...           (iPXE, pxelinux, kernel, initrd, packs)
#   site/v<ver>/thinrdp-mgr-<arch>.tar
set -e
cd "$(dirname "$0")"
VER=$(cat ext/VERSION); REPO=$(cat ext/GITHUB_REPO)
PAGES="https://$(echo ${REPO%%/*} | tr A-Z a-z).github.io/${REPO#*/}"
BASE=${BASE:-$PAGES}
D=site/v$VER
rm -rf "$D"; mkdir -p "$D/tftp"
cp -a out-tftp/. "$D/tftp/"                       # i686 flavor (+ pxelinux)
[ -d out-tftp64 ] && cp -a out-tftp64/. "$D/tftp/"  # x86_64 flavor: *64 files only, no clashes
cp ipxe/out/undionly.kpxe ipxe/out/ipxe.efi ipxe/out/grubia32.efi "$D/tftp/"
rm -rf "$D/tftp/thinrdp/thinrdp.conf" "$D/tftp/thinrdp/hosts"
[ -f "$D/tftp/thinrdp/VERSION" ] || echo "$VER" > "$D/tftp/thinrdp/VERSION"
[ -f "$D/tftp/thinrdp/SHA256SUMS" ] || ( cd "$D/tftp/thinrdp" && sha256sum vmlinuz initrd.xz *.sqfs > SHA256SUMS )          # site config is created on the router, never shipped
cp mgr/dist/thinrdp-mgr-*.tar "$D/"
# manifest for the router installer: "<class> <bytes> <path>"; boot = always stored on the router
( cd "$D/tftp" && find . -type f | sed 's|^\./||' | sort | while read -r f; do
    case "$f" in
        undionly.kpxe|ipxe.efi|grubia32.efi|thinrdp/VERSION) c=boot ;;
        thinrdp/*64|thinrdp/*64.*) c=x86_64 ;;
        *) c=i686 ;;
    esac
    echo "$c $(wc -c < "$f" | tr -d ' ') $f"
  done ) > "$D/files.txt"
sed "s|https://ezhikkk.github.io/thinrdp|$BASE|" mikrotik/thinrdp-install.rsc > site/install.rsc
cp site/install.rsc "$D/install.rsc"
cp mikrotik/thinrdp-uninstall.rsc site/uninstall.rsc; cp mikrotik/thinrdp-rollback.rsc site/rollback.rsc
echo "$VER" > site/latest.txt
( cd "$D" && find . -type f ! -name SHA256SUMS -exec sha256sum {} + | sed 's| \./| |' > SHA256SUMS.all )
du -sh "$D"; ls "$D" "$D/tftp" "$D/tftp/thinrdp"
