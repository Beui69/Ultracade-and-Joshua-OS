#!/bin/sh
# Cross-build qemu-system-i386.exe (Windows x86-64, SDL display) with the i810-stub
# device, using Fedora's MinGW packages. Run inside a Fedora container/VM, e.g.:
#   podman run --rm -v "$PWD":/src -w /src fedora:41 sh qemu-i810-stub/build-windows-cross.sh
set -ex
HERE=$(cd "$(dirname "$0")" && pwd)
WORKDIR=${WORKDIR:-$PWD/win-build}
dnf install -y mingw64-gcc mingw64-gcc-c++ mingw64-glib2 mingw64-glib2-static mingw64-pixman \
  mingw64-zlib mingw64-gettext mingw64-pkg-config mingw64-winpthreads mingw64-SDL2 \
  mingw64-SDL2_image meson ninja-build python3 python3-pip make gcc git flex bison \
  glib2-devel findutils which diffutils perl tar xz python3-tomli python3-distlib \
  python3-setuptools patch curl
mkdir -p "$WORKDIR" && cd "$WORKDIR"
[ -f qemu-10.0.3.tar.xz ] || curl -LO https://download.qemu.org/qemu-10.0.3.tar.xz
[ -d qemu-10.0.3 ] || tar -xf qemu-10.0.3.tar.xz
cd qemu-10.0.3
patch -p1 -N < "$HERE/i810-stub-qemu-10.0.3.patch" || true
cd ..
mkdir -p build && cd build
../qemu-10.0.3/configure --cross-prefix=x86_64-w64-mingw32- --target-list=i386-softmmu \
  --enable-vnc --disable-gtk --enable-sdl --disable-docs --disable-tools \
  --disable-guest-agent --disable-capstone --disable-slirp --disable-tpm --disable-spice \
  --disable-opengl --disable-virglrenderer --disable-gnutls --disable-nettle \
  --disable-gcrypt --disable-curl --disable-libusb --disable-usb-redir --disable-vde \
  --disable-brlapi --disable-vnc-sasl --disable-png --disable-werror --disable-fdt \
  --disable-download
ninja qemu-system-i386.exe
mkdir -p ../dist
cp qemu-system-i386.exe ../dist/
x86_64-w64-mingw32-strip ../dist/qemu-system-i386.exe
cp pc-bios/*.bin pc-bios/keymaps -r ../dist/ 2>/dev/null || cp pc-bios/*.bin ../dist/
cp -r pc-bios/keymaps ../dist/ 2>/dev/null || true
python3 "$HERE/make-vgabios-i810stub.py" ../qemu-10.0.3/pc-bios/vgabios-stdvga.bin ../dist/vgabios-i810stub.bin
# Copy the MinGW runtime DLLs that the exe needs next to it, e.g. with:
#   for each DLL named by: x86_64-w64-mingw32-objdump -p ../dist/qemu-system-i386.exe
# from /usr/x86_64-w64-mingw32/sys-root/mingw/bin (repeat for each DLL's own dependencies).
echo "Built: $WORKDIR/dist/qemu-system-i386.exe"
