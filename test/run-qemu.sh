#!/bin/sh
# usage: [env] run-qemu.sh <tftpdir> <vga: cirrus|std|vmware|virtio|none> <name> [extra qemu args]
#   ARCH=i386|x86_64  CPU=pentium3|core2duo|Haswell...  FW=bios|efi  MEM=256
#   FWARCH=i386 with ARCH=x86_64: 32-bit UEFI on a 64-bit CPU (Bay Trail style)
#   BOOTFILE (default: undionly.kpxe for bios, ipxe.efi / grubia32.efi for efi)
T=$1 VGA=$2 N=$3; shift 3
S=/private/tmp/claude-501/s/433594036512/scratchpad
ARCH=${ARCH:-i386}; CPU=${CPU:-pentium3}; FW=${FW:-bios}; MEM=${MEM:-256}
SH=/opt/homebrew/share/qemu
FWARGS=
if [ "$FW" = efi ]; then
    fwa=${FWARCH:-$ARCH}; [ "$fwa" = x86_64 ] || fwa=i386
    cp "$SH/edk2-i386-vars.fd" "$S/vars-$N.fd"
    FWARGS="-drive if=pflash,format=raw,readonly=on,file=$SH/edk2-$fwa-code.fd -drive if=pflash,format=raw,file=$S/vars-$N.fd"
    [ "$fwa" = x86_64 ] && def=ipxe.efi || def=grubia32.efi
    MACHINE="-machine q35"
else
    def=undionly.kpxe; MACHINE=
fi
exec qemu-system-$ARCH $MACHINE -cpu "$CPU" -m "$MEM" -smp 1 -vga "$VGA" -boot n $FWARGS \
  -nic user,model=${NIC:-e1000},tftp="$T",bootfile=${BOOTFILE:-$def},hostfwd=tcp:127.0.0.1:${WEBPORT:-18080}-:80 \
  -display none -vnc 127.0.0.1:${VNCN:-5} -monitor unix:$S/qmon-$N.sock,server,nowait \
  -serial file:$S/serial-$N.log "$@"
