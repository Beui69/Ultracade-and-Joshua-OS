# QEMU 10.0.3 `i810-stub` patch — build notes

## License

The files in this directory are a patch against **QEMU 10.0.3** and the scripts that apply it.
QEMU is licensed under the **GNU General Public License, version 2** (see [`COPYING`](COPYING)),
and this patch is distributed under the same license, **GPL-2.0**. The MIT license in the
repository root covers only the documentation and the example tools, not this directory.

## What the patch does

`i810-stub-qemu-10.0.3.patch` adds one new PCI display device, `i810-stub`, to QEMU 10.0.3:

- new file `hw/display/i810-stub.c`
- one line in `hw/display/meson.build` that builds it when `CONFIG_VGA_PCI` is set:
  `system_ss.add(when: 'CONFIG_VGA_PCI', if_true: files('i810-stub.c'))`

The patch applies cleanly to an unmodified QEMU 10.0.3 source tree, and the result matches the
tree we built from.

### Why it is needed

JoshuaOS's hardware driver (`ULTRA.DRV`, "Joshua i810 Video Driver") looks for an Intel
i810/i815 graphics chip (PCI IDs `8086:7121`, `8086:7123`, `8086:7125`, `8086:1132`). Stock QEMU
does not emulate one, so the driver has nothing to talk to.

### What the device models

- PCI vendor/device `8086:7121` (Intel 82810). The `devid` property can change the device ID.
- Legacy VGA through QEMU's VGA core, so text mode and mode sets work as on a normal VGA.
- **BAR0**: a 64 MB graphics aperture, translated through the GTT (at MMIO offset `0x10000`) to
  guest RAM. GTT entries that point past the end of RAM are backed by 16 MB of device memory,
  which stands in for the i810's stolen UMA memory.
- **BAR1**: a 512 KB MMIO register file. A few registers have real behaviour, including the
  blitter ring: 2D fills and copies, plus a minimal textured-triangle path.
- Display output comes from the front buffer described by the registers and ring commands.
- Debug aids: `I810_LOG=<file>` logs accesses to MMIO offsets the model does not handle, and
  `I810_DUMP="gaddr:len:path,..."` dumps graphics memory when QEMU exits.

This is a minimal model that is good enough for JoshuaOS's driver. It is not a cycle-accurate
i810.

## The option ROM: `vgabios-i810stub.bin`

The device loads `vgabios-i810stub.bin` as its PCI option ROM. This file is QEMU's own
SeaVGABIOS image for stdvga, `vgabios-stdvga.bin`, with the PCI IDs in its PCIR data structure
changed from `1234:1111` to `8086:7121` and the checksum byte fixed. It is **not included**
here. Generate it from the copy that ships with QEMU:

```sh
python3 make-vgabios-i810stub.py /path/to/qemu/pc-bios/vgabios-stdvga.bin vgabios-i810stub.bin
# -> vgabios-i810stub.bin: 39424 bytes, PCI 8086:7121, MD5 969f5e63b6ed68df88e1f6c5ad5a1915
```

Put the result in the directory you pass to QEMU with `-L`, next to the other `pc-bios` files.

## Building

### Linux (native)

Needs the usual QEMU build dependencies: gcc, make, meson, ninja, pkg-config, glib2-devel,
pixman-devel, python3, and optionally bison/flex.

```sh
./build-linux.sh            # downloads qemu-10.0.3.tar.xz, patches, builds
./qemu-i810-build/build/qemu-system-i386 -device help | grep i810
```

Or by hand:

```sh
curl -LO https://download.qemu.org/qemu-10.0.3.tar.xz
tar -xf qemu-10.0.3.tar.xz && cd qemu-10.0.3
patch -p1 < ../i810-stub-qemu-10.0.3.patch
mkdir ../build && cd ../build
../qemu-10.0.3/configure --target-list=i386-softmmu --disable-docs
make -j"$(nproc)"
python3 ../make-vgabios-i810stub.py pc-bios/vgabios-stdvga.bin pc-bios/vgabios-i810stub.bin
```

### Windows x86-64 (MinGW cross-build from Fedora)

`build-windows-cross.sh` reproduces the cross-build we used: Fedora MinGW-w64 packages, SDL
display, `i386-softmmu` only. After it finishes, copy the MinGW runtime DLLs the exe depends on
next to it (listed by `x86_64-w64-mingw32-objdump -p qemu-system-i386.exe`, repeated for each
DLL's own dependencies). The Windows build needs Windows 10 or newer, 64-bit.

The fixed guest settings for JoshuaOS are
`-M pc -cpu pentium3 -m 256 -vga none -device i810-stub -device AC97`. See
[../docs/QEMU-I810-GUIDE.md](../docs/QEMU-I810-GUIDE.md).
