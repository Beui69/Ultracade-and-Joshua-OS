#!/bin/sh
# Build a native Linux qemu-system-i386 with the i810-stub device from QEMU 10.0.3.
# Usage: ./build-linux.sh [workdir]   (default: ./qemu-i810-build)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
WORKDIR=${1:-$PWD/qemu-i810-build}
mkdir -p "$WORKDIR" && cd "$WORKDIR"
[ -f qemu-10.0.3.tar.xz ] || curl -LO https://download.qemu.org/qemu-10.0.3.tar.xz
[ -d qemu-10.0.3 ] || tar -xf qemu-10.0.3.tar.xz
cd qemu-10.0.3
patch -p1 -N --forward < "$HERE/i810-stub-qemu-10.0.3.patch" || true   # -N: skip if already applied
mkdir -p ../build && cd ../build
../qemu-10.0.3/configure --target-list=i386-softmmu --disable-docs
make -j"$(nproc 2>/dev/null || echo 4)"
python3 "$HERE/make-vgabios-i810stub.py" pc-bios/vgabios-stdvga.bin pc-bios/vgabios-i810stub.bin
echo "Built: $WORKDIR/build/qemu-system-i386  (use -L $WORKDIR/build/pc-bios)"
