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
cp -a out-tftp/. "$D/tftp/"
cp ipxe/out/undionly.kpxe "$D/tftp/"
rm -rf "$D/tftp/thinrdp/thinrdp.conf" "$D/tftp/thinrdp/hosts"
[ -f "$D/tftp/thinrdp/VERSION" ] || echo "$VER" > "$D/tftp/thinrdp/VERSION"
[ -f "$D/tftp/thinrdp/SHA256SUMS" ] || ( cd "$D/tftp/thinrdp" && sha256sum vmlinuz initrd.xz *.sqfs > SHA256SUMS )          # site config is created on the router, never shipped
cp mgr/dist/thinrdp-mgr-*.tar "$D/"
sed "s|https://ezhikkk.github.io/thinrdp|$BASE|" mikrotik/thinrdp-install.rsc > site/install.rsc
cp site/install.rsc "$D/install.rsc"
cp mikrotik/thinrdp-uninstall.rsc site/uninstall.rsc; cp mikrotik/thinrdp-rollback.rsc site/rollback.rsc
echo "$VER" > site/latest.txt
( cd "$D" && find . -type f ! -name SHA256SUMS -exec sha256sum {} + | sed 's| \./| |' > SHA256SUMS.all )
du -sh "$D"; ls "$D" "$D/tftp" "$D/tftp/thinrdp"
