#!/bin/sh
# usage: run-qemu.sh <tftpdir> <vga: cirrus|std|vmware|none> <name> [extra qemu args]
T=$1 VGA=$2 N=$3; shift 3
exec qemu-system-i386 -cpu pentium3 -m 256 -smp 1 -vga "$VGA" -boot n \
  -nic user,model=rtl8139,tftp="$T",bootfile=pxelinux.0,hostfwd=tcp:127.0.0.1:18080-:80,hostfwd=tcp:127.0.0.1:15900-:5900 \
  -display none -vnc 127.0.0.1:${VNCN:-5} -monitor unix:/private/tmp/claude-501/s/433594036512/scratchpad/qmon-$N.sock,server,nowait \
  -serial file:/private/tmp/claude-501/s/433594036512/scratchpad/serial-$N.log "$@"
