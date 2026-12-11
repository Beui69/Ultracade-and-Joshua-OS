#!/bin/bash
# run.sh <iso> <tag> [extra qemu args]
# Starts the patched QEMU headless with a QMP control socket at /tmp/qmp-v-<tag>.
# Override QEMU (path to the patched qemu-system-i386) and ROMDIR (folder that holds
# vgabios-i810stub.bin plus the stock QEMU pc-bios files) via environment variables.
ISO=$1; TAG=$2; shift 2
QEMU=${QEMU:-qemu-system-i386}
ROMDIR=${ROMDIR:-$PWD/roms}
rm -f /tmp/qmp-v-$TAG
"$QEMU" -M pc -cpu pentium3 -m 256 -L "$ROMDIR" \
 -device i810-stub -device AC97,audiodev=a -audiodev none,id=a -vga none -nic none \
 -drive file=$ISO,format=raw,if=ide,index=2,media=cdrom,readonly=on -boot order=d \
 -display none -qmp unix:/tmp/qmp-v-$TAG,server,nowait "$@" > qemu-$TAG.log 2>&1 &
echo $! > qemu-$TAG.pid
