# Running JoshuaOS in the patched QEMU

This guide covers the patched QEMU 10.0.3 with the `i810-stub` display device (see
[`../qemu-i810-stub/BUILD.md`](../qemu-i810-stub/BUILD.md)). It was tested with a native Linux
build and with a Windows x86-64 build that uses the SDL display.

**You need your own legally obtained copy of JoshuaOS** (2004 UltraCade "Arcade Legends").
No JoshuaOS files, disk images or ISOs are included in this repository.
License/installation specifics intentionally omitted.

---

## 1. Files you need

| File | What it is |
|---|---|
| `qemu-system-i386` / `qemu-system-i386.exe` | The patched emulator |
| `*.dll` (Windows only) | MinGW runtime libraries the exe needs, kept next to it |
| `vgabios-i810stub.bin` | Option ROM for the `i810-stub` device (**required**). Generate it with `qemu-i810-stub/make-vgabios-i810stub.py` |
| `bios-256k.bin`, `bios.bin`, … | QEMU's own PC BIOS files |
| `keymaps/` | QEMU keyboard layout files |
| a bootable JoshuaOS ISO, and/or an installed JoshuaOS disk image (`*.img`) | From your own copy |

Keep the emulator, its libraries and the `.bin` files together in one folder.

### Why `-L .` needs the right working directory

`-L .` tells QEMU to look for BIOS files in the **current directory**. If you start QEMU from
somewhere else, it cannot find `vgabios-i810stub.bin`, and you get a black screen. Either
`cd` into the emulator folder first, or pass the folder explicitly, e.g. `-L /path/to/qemu-folder`.

---

## 2. Guest settings

These settings are the ones we tested. Keep them unless you have a reason to change them:

```
-M pc -cpu pentium3 -m 256 -vga none -device i810-stub -device AC97
```

| Option | What it does |
|---|---|
| `-M pc -cpu pentium3 -m 256` | Classic PC machine, Pentium III CPU, 256 MB RAM |
| `-L <dir>` | Folder holding `vgabios-i810stub.bin` and the other BIOS files |
| `-drive file=<disk>.img,format=raw,if=ide,index=0,media=disk` | Hard disk at IDE slot 0 |
| `-drive file=<cd>.iso,format=raw,if=ide,index=2,media=cdrom,readonly=on` | CD-ROM at IDE slot 2 (keep it at index 2) |
| `-boot order=d` | Boot from the CD first (boot CDs, custom-program CDs) |
| `-boot order=c` | Boot from the hard disk |
| `-device i810-stub` | Adds the fake Intel i810. JoshuaOS looks for an i810 and will not display without it |
| `-vga none` | Turns off QEMU's normal video card, so the i810 stub is the only display. Always use it together with `-device i810-stub` |
| `-device AC97` | Emulated AC'97 sound card |
| `-audiodev none,id=a` with `AC97,audiodev=a` | No host audio output |
| `-nic none` | No network card |
| `-display sdl` | Native window |
| `-display none` | Headless (use with QMP or VNC) |

### Display: window vs VNC
- Native window: `-display sdl`
- VNC instead: `-display none -vnc 127.0.0.1:0`, then connect a VNC viewer to `127.0.0.1:5900`.

### Mouse trapped in the window
Press **Ctrl+Alt+G** to release the mouse/keyboard grab. Click in the window to grab it again.

---

## 3. Run an installed disk (example)

Windows:

```bat
cd /d C:\path\to\qemu-i810-stub-folder
qemu-system-i386.exe -M pc -cpu pentium3 -m 256 -L . -drive file=C:\path\to\joshua-hdd.img,format=raw,if=ide,index=0,media=disk -boot order=c -vga none -device i810-stub -device AC97,audiodev=a -audiodev none,id=a -nic none -display sdl
```

Linux:

```sh
qemu-system-i386 -M pc -cpu pentium3 -m 256 -L /path/to/pc-bios \
  -drive file=/path/to/joshua-hdd.img,format=raw,if=ide,index=0,media=disk -boot order=c \
  -vga none -device i810-stub -device AC97,audiodev=a -audiodev none,id=a -nic none -display sdl
```

- Give the first boot a minute or two.
- Closing the QEMU window is like pulling the plug. Exit games to the menu first.
- **Back up your disk image** (with QEMU closed) before trying anything new.

To boot from a CD instead, add the CD drive and use `-boot order=d`.

To run your own `.JEX` programs from a CD without a hard disk, see
[`JOSHUA-JEX-DEV-RUNBOOK.md`](JOSHUA-JEX-DEV-RUNBOOK.md) §7 and
[`../examples/hello-joshua/`](../examples/hello-joshua/).

---

## 4. Keyboard controls

The original cabinet used a USB-to-JAMMA keyboard encoder (J-PAC / I-PAC style). These encoders
turn every joystick and button into a **keystroke**, so a keyboard stands in for the control
panel. Default map:

| Control | Keys |
|---|---|
| **P1 joystick** | Arrow keys |
| **P1 buttons 1–6** | Left Ctrl, Left Alt, Space, Left Shift, Right Ctrl, Right Shift |
| **P2 joystick** | R (up), F (down), D (left), G (right) |
| **P2 buttons 1–6** | A, S, Q, W, Z, X |
| **P1 Start / P2 Start** | 1 / 2 |
| **Coin 1 / Coin 2** | 3 / 4 |
| **Test / Tilt / Exit game / Service** | E / T / J / comma |
| **Menu confirm** | **Ctrl** (not Enter) |

To confirm the mapping on your build, open the operator menu and use its control test, where each
input lights up as you press it. (The debug-build notes list Right Ctrl and Right Shift as P1
buttons 5 and 6; some I-PAC defaults use Z and X instead.)

---

## 5. Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| **Black screen right at launch** | QEMU cannot find `vgabios-i810stub.bin`: `-L` points at the wrong folder. Also check that you passed both `-vga none` and `-device i810-stub`. |
| **"dsound: No sound driver is available" / AC97 warnings** | Harmless with `-audiodev none`. |
| **Stays on the boot logo** | First boot can take a minute or two. |
| **Can't type / mouse stuck** | **Ctrl+Alt+G** releases the grab. |
| **"Cannot find ... bios" error** | The folder contents got separated. Keep the exe, DLLs and `.bin` files together. |
| **Custom program: registers show `EIP=00011eb3`** | The program faulted or returned (kernel idle-hang). See the developer runbook §3. |
