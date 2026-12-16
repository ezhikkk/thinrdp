# ThinRDP

A small PXE thin client for old hardware (i686, no SSE2 needed, legacy BIOS PXE, down to ~2005
boards). Boots from a MikroTik router and starts an RDP session (FreeRDP 2) from its own Linux.

* ~37 MB in total, loaded over the network; nothing is installed on the client
* every common NIC driver built in; GPU drivers and firmware loaded only when the hardware needs them
* video that "just works": remembered driver → KMS/native → VESA → fbdev; resolution from EDID
* status page, logs, VNC, central dashboard and syslog on the router
* one-command MikroTik installer with backup, confirm timer and automatic rollback

## How it boots

```
BIOS PXE ─DHCP─> MikroTik ─TFTP─> undionly.kpxe (iPXE)
iPXE ─> vmlinuz + initrd.xz from the first source that answers:
          1. http://<management container>/thinrdp   (DHCP option 210)
          2. tftp://<next-server>/thinrdp
          3. https://ezhikkk.github.io/thinrdp/v<ver>/tftp/thinrdp
initrd (busybox, 1.5 MB) ─> NIC + DHCP ─> system.sqfs, modules.sqfs, fw-*.sqfs
          (same source order, SHA256 checked against the list baked into the initrd)
        ─> overlayfs ─> switch_root ─> Xorg ─> login dialog ─> xfreerdp
```

If the router is short on storage, use `tiny` mode: the router serves only iPXE (100 KB), and
everything else comes from GitHub Pages over HTTPS.

## MikroTik install (RouterOS 7)

```
/tool fetch url="https://ezhikkk.github.io/thinrdp/install.rsc" dst-path=thinrdp-install.rsc
:global trRdpServer "10.0.0.5"
/import thinrdp-install.rsc
```

The installer:

1. checks RouterOS version, clock, certificate trust store, DHCP networks, storage, architecture,
   container support; nothing is changed yet (`:global trDryRun "yes"` stops here and prints the plan)
2. downloads the release into `<storage>/thinrdp-data/rel/v<ver>/` (all or nothing)
3. saves `thinrdp-before-<date>.backup` + `.rsc` and a per-network DHCP restore script
4. sets DHCP (next-server = each network's gateway, boot file `undionly.kpxe`), TFTP, firewall,
   and in container mode the management container; any error rolls everything back
5. waits 10 minutes for `/system script run thinrdp-confirm`, otherwise rolls back by itself
   (also after a reboot)

Re-running it upgrades. Other commands:

```
/system script run thinrdp-confirm     # keep the changes
/system script run thinrdp-rollback    # back to the previous version
/system script run thinrdp-uninstall   # remove everything, restore DHCP
```

Settings (set with `:global <name> "<value>"` before `/import`):

| Name | Default | |
|---|---|---|
| `trRdpServer` | | RDP server written into a new `thinrdp.conf` |
| `trNetwork` | every DHCP network without PXE | e.g. `"10.1.0.0/24,10.2.0.0/23"` |
| `trMode` | auto | `container` (dashboard), `local` (TFTP only), `tiny` (iPXE only, rest from GitHub) |
| `trStorage` | biggest disk | `""` = internal flash, `usb1`, `sata1`... |
| `trMgrIp` | free address high in the LAN | management container IP |
| `trAdminPass` | random, printed | dashboard password (user `admin`) |
| `trConfirm` | yes | `no` disables the 10-minute auto-rollback |
| `trPrepare` | no | `yes` downloads the container package if missing |
| `trVersion`, `trBase` | latest / GitHub Pages | release and site to install from |

Container mode needs the `container` package and `/system device-mode update container=yes`
(this needs a physical button press or power cycle on real hardware, which no script can do).
Supported container architectures: arm, arm64, x86_64.

## Management (container mode)

`http://<container IP>/` (user `admin`): clients online, video driver, resolution, uptime;
reboot / power off / restart X; logs (syslog from every client); RDP settings editor
(`thinrdp.conf` and per-client `hosts/<mac>.conf`) with every previous version kept for restore.

## Client config (`thinrdp/thinrdp.conf`, shell syntax)

Per client: `thinrdp/hosts/aa-bb-cc-dd-ee-ff.conf`.

| Name | Default | |
|---|---|---|
| `RDP_SERVER` | | RDP server (required) |
| `RDP_PORT` | 3389 | |
| `RDP_LOGIN` | dialog | `dialog` own login dialog (NLA); `server` Windows logon screen (NLA off); `auto` kiosk with `RDP_USER`/`RDP_PASS` |
| `RDP_DOMAIN`, `RDP_DOMAIN_FIXED` | | domain; `1` hides the field |
| `RDP_BPP` | 16 | 24/32 look better but are slower on old CPUs |
| `RDP_SOUND` | 1 | sound and microphone (ALSA) |
| `RDP_OPTS` | | extra xfreerdp options, e.g. `"/drive:usb,/media /gfx"` |
| `VIDEO` | auto | `vesa`, `fbdev`, `sis`, `intel`, `modesetting`... |
| `RESOLUTION` | auto | `1280x1024`, `1440x900@75` |
| `XKB_LAYOUT` / `XKB_OPTIONS` | us,ru / grp:alt_shift_toggle | |
| `TZ`, `NTP_SERVER` | Europe/Moscow / DHCP or gateway | |
| `SYSLOG_SERVER` | | remote syslog (UDP 514), e.g. the management container |
| `WEB`, `WEB_PASSWORD` | 1 / none | status page `http://<client>/` (user admin) |
| `VNC_PASSWORD`, `VNC_VIEWONLY` | none / 0 | remote screen on VNC :5900 |
| `SSH_PUBKEY` | | enables dropbear (root, key only) |
| `DEBUG` | 0 | root shell on Ctrl+Alt+F2 and COM1 |
| `PACKS` | | extra `<name>.sqfs` packs |
| `MGMT_URL`, `MGMT_INTERVAL` | boot server / 60 | heartbeat target |

## Troubleshooting

* `http://<client IP>/`: state, syslog, Xorg, FreeRDP and hardware logs
* boot menu entry `debug` or `DEBUG=1` → root shell on Ctrl+Alt+F2
* `safe` / `safe800` boot entries force VESA at 1024x768 / 800x600
* if stage 1 fails (no network/DHCP/files) the reason is shown; Enter opens a shell

## Build

```sh
./build.sh                 # Buildroot 2026.02.3 in Docker (case-sensitive volume) → out-tftp/
ipxe/build-ipxe.sh         # undionly.kpxe with the embedded boot script
mgr/build-mgr.sh           # management container images for arm/arm64/amd64
BASE=https://ezhikkk.github.io/thinrdp ./make-site.sh   # site/ for GitHub Pages
```

The first build takes about an hour (gcc + glibc toolchain), later ones minutes.

Layout: `ext/` is the BR2_EXTERNAL tree (`configs/thinrdp_defconfig`, `board/thinrdp/`
with the kernel fragment, stage 1 init, rootfs overlay and image scripts, `package/thinlogin`
FLTK login dialog); `mikrotik/` installer scripts; `mgr/` management server (Go); `ipxe/`;
`test/` QEMU client, RouterOS CHR and xrdp test server.
