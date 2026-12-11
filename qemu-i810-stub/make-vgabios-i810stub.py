#!/usr/bin/env python3
"""Create vgabios-i810stub.bin from QEMU's stock vgabios-stdvga.bin.

The i810-stub PCI device loads "vgabios-i810stub.bin" as its option ROM.
That ROM is QEMU's own SeaVGABIOS image for stdvga with the PCI IDs in its
PCIR data structure changed from 1234:1111 (QEMU stdvga) to 8086:7121
(Intel i810) and the ROM checksum byte fixed so the image still sums to 0.

Usage:
    python3 make-vgabios-i810stub.py <qemu>/pc-bios/vgabios-stdvga.bin vgabios-i810stub.bin

Expected output MD5: 969f5e63b6ed68df88e1f6c5ad5a1915 (QEMU 10.0.3 input).
The SeaVGABIOS image itself is LGPL-3.0 (SeaBIOS project); it is not
redistributed here.
"""
import hashlib
import struct
import sys

VENDOR, DEVICE = 0x8086, 0x7121


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    rom = bytearray(open(sys.argv[1], "rb").read())
    if rom[0:2] != b"\x55\xaa":
        sys.exit("input is not a PCI option ROM (missing 55 AA signature)")
    pcir = struct.unpack_from("<H", rom, 0x18)[0]
    if rom[pcir:pcir + 4] != b"PCIR":
        sys.exit("PCIR data structure not found")
    vid, did = struct.unpack_from("<HH", rom, pcir + 4)
    if (vid, did) != (0x1234, 0x1111):
        print("warning: input PCI IDs are %04x:%04x, expected 1234:1111" % (vid, did))
    struct.pack_into("<HH", rom, pcir + 4, VENDOR, DEVICE)
    size = rom[2] * 512
    rom[-1] = 0
    rom[-1] = (-sum(rom[:size])) & 0xFF
    data = bytes(rom)
    open(sys.argv[2], "wb").write(data)
    print("%s: %d bytes, PCI %04x:%04x, MD5 %s" % (
        sys.argv[2], len(data), VENDOR, DEVICE, hashlib.md5(data).hexdigest()))


if __name__ == "__main__":
    main()
