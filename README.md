# JoshuaOS research: .JEX format, syscalls and video API

Reverse-engineering notes and tools for **JoshuaOS**, the proprietary operating system behind the
2004 UltraCade **"Arcade Legends"** arcade machine. The work was done for interoperability: to
understand the `.JEX` program format and the kernel's system-call interface well enough to write
and run our own programs on the JoshuaOS kernel.

The result is proven by **HELLO JOSHUA**, an original program that boots on the JoshuaOS kernel
inside a patched QEMU and draws text on screen through the OS's own display driver API:

![HELLO JOSHUA](examples/hello-joshua/HELLO-JOSHUA-screen.png)

## You need your own copy of JoshuaOS

**No JoshuaOS or UltraCade files are included here**: no kernel, drivers, programs, games, disk
images or ISOs. To use any of this you need a legally owned copy of JoshuaOS. Boot CDs for custom
programs are assembled from files on your own install media (see
[`examples/hello-joshua/README.md`](examples/hello-joshua/README.md)).

Reference images of UltraCade hardware and media can be found on [Archive.org](https://archive.org/search?query=ultracade).

This project is not affiliated with UltraCade. "UltraCade", "Arcade Legends" and "Joshua" are
names of their respective owners.

## Layout

```
.
├── README.md
├── LICENSE                         MIT license for the docs and example tools
├── docs/
│   ├── JEX-FORMAT-NOTES.md         Reverse-engineering notes: SAFF/JIFF container, HDR/DATA/FIX,
│   │                               entry stub, JFS filesystem, int 0x1f syscall map (Phases 1–2)
│   ├── JOSHUA-JEX-DEV-RUNBOOK.md   Developer runbook: container format, runtime model, syscall
│   │                               ABI, device model, video API, build → boot → debug loop
│   └── QEMU-I810-GUIDE.md          Running JoshuaOS in the patched QEMU (settings, options,
│                                   keyboard map, troubleshooting)
├── examples/
│   ├── hello-joshua/               "HELLO JOSHUA" source, font generator, .JEX builder,
│   │                               QEMU run/inspect scripts, screenshot
│   └── proof-programs/             Earlier minimal programs (no-op loop, reboot syscall)
└── qemu-i810-stub/                 Patch adding an "i810-stub" Intel i810 display device to
                                    QEMU 10.0.3, option-ROM generator, build scripts (GPL-2.0)
```

## Summary of findings

- **Container:** every loadable module starts with a 16-byte header (`SAFF` or `JIFF` magic,
  length, `JEXE`/`JDRV` type, version), followed by `HDR `, `DATA` and `FIX ` chunks. `DATA` is a
  flat 32-bit image. `FIX ` is a base-relocation table.
- **Runtime:** programs load at VA `0x10000000`, run in ring 3, and have no direct hardware access.
- **Syscalls:** `int 0x1f`, with `eax = group<<24 | func<<16 | sub16`. Arguments go in `ebx`, or
  `edx` points to a block of dwords. On error CF is set and the result is in `eax`.
  - Group `0x00`: kernel core (`0x00050000` reboots).
  - Group `0x01`: memory allocation.
  - Group `0x02`: filesystem.
  - Group `0x0F`: generic handle-based device interface (display `0x401`, input `0x202`, and a
    license device).
- **Video:** open the display (`0x0F020000 [0x401]`), enable it (`0x0F100000`), set the mode
  (`0x0F130000`), then write RGB555 pixels to the returned framebuffer at `0xF4000000`
  (pitch 4096). Text is drawn in software.
- **Emulation:** JoshuaOS expects an Intel i810/i815 graphics chip, so we added a minimal
  `i810-stub` PCI device to QEMU 10.0.3.

## License

The documentation and example tools in this repository are under the [MIT License](LICENSE).
The QEMU patch in [`qemu-i810-stub/`](qemu-i810-stub/BUILD.md) is a derivative of QEMU and is
under **GPL-2.0**.

License and installation specifics of the original OS are intentionally omitted from this
repository.
