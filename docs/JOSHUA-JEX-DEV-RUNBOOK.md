# JoshuaOS .JEX Developer Runbook

**How to build and run custom programs on the JoshuaOS kernel**

Scope: this is a developer reference for writing your own `.JEX` programs that run on the
JoshuaOS kernel (Brian's licensed 2004 UltraCade "Arcade Legends" OS) inside the patched QEMU.
It covers the container format, the runtime model, the `int 0x1f` syscall ABI, the device/video
API, and a full build → boot → debug loop.

- **Not covered here:** installing or running the arcade itself. For building and running the
  patched QEMU, see [QEMU-I810-GUIDE.md](QEMU-I810-GUIDE.md).
- **No game content:** this document has no ROMs, game data, or license-file contents, and you
  don't need any of them to follow it.
- **Source of truth:** our master reverse-engineering notes (Phases 1–4, §1–§19); the published
  [JEX-FORMAT-NOTES.md](JEX-FORMAT-NOTES.md) contains the sanitized Phase 1–2 part.
  Section references like "notes §17" point there. Anything the notes mark as
  inferred or unverified is labelled **UNTESTED**, **INFERRED**, or **UNCONFIRMED** below.

---

## 0. Quick start (TL;DR)

```bash
# from examples/hello-joshua in this repository
cd examples/hello-joshua
python3 font.py                                  # writes font.inc (glyph bitmaps)
nasm -f bin hellov.asm -o hellov.data            # flat 32-bit image (org 0, PIC)
python3 build_jexv.py hellov.data HELLOV.JEX     # wrap in SAFF/JEXE container

# boot tree: copy boot.IMA, JOSHUA.SYS and ULTRA.DRV from YOUR OWN JoshuaOS install CD
mkdir -p boot
cp /path/to/your/joshua-cd/{boot.IMA,JOSHUA.SYS,ULTRA.DRV} boot/
cp JOSHUA.INI boot/                              # boot=HELLO.JEX, drvr=ULTRA.DRV
cp HELLOV.JEX boot/HELLO.JEX
(cd boot && xorrisofs -o ../hellov.iso -V JBOOT -b boot.IMA -c boot.catalog \
    -omit-version-number -iso-level 1 --norock .)
./run.sh hellov.iso a                            # headless QEMU + QMP socket /tmp/qmp-v-a
sleep 20; ./q.sh a regs                          # expect EAX=600d600d, CPL=3
./q.sh a shot HELLO-JOSHUA-screen                # PNG screendump
kill $(cat qemu-a.pid)
```

Rebuilding `HELLOV.JEX` from `hellov.asm` + `font.py` + `build_jexv.py` gives a byte-identical
file (724 bytes, MD5 `12348e8152763ca7ad92382dff104462`). This was re-checked when the runbook
was written.

---

## 1. Overview and toolchain

### 1.1 What JoshuaOS is

| Component | File | Notes |
|---|---|---|
| Kernel | `JOSHUA.SYS` (58,292 B) | Raw bootable image starting with `eb 4e 90 90`. It is **not** a SAFF module. It loads at **VA `0x10000`** (file offset + `0x10000` = VA). |
| Boot config | `JOSHUA.INI` | `boot=<program>.JEX`, `drvr=<driver>.DRV` (also `hostname=` on the debug build). |
| Hardware driver | `ULTRA.DRV` (90,642 B) | A `JDRV` SAFF module plus 5 appended nested SAFF sub-modules (one ~32 KB sub-module is almost certainly the i810 video BIOS). Its first DATA bytes name it `"Joshua i810 Video Driver"`. |
| Programs | `*.JEX` | SAFF/JIFF container with type `JEXE` = "Joshua EXecutable". |

Boot chain (notes §12): the ISO is El-Torito-booted from `boot.IMA`, a FAT12 floppy image that
holds only `JOSHUA.SYS`. The kernel then reads `JOSHUA.INI`, the boot `.JEX`, and the `drvr=`
driver from the **CD (ISO9660)**.

### 1.2 Toolchain

| Tool | Path / version | Purpose |
|---|---|---|
| Patched QEMU | `qemu-system-i386` built from QEMU 10.0.3 plus the patch in [`qemu-i810-stub/`](../qemu-i810-stub/BUILD.md) (native Linux, or cross-built for Windows) | Emulator with the custom **`i810-stub`** display device |
| i810-stub source | `hw/display/i810-stub.c` (added to `hw/display/meson.build` under `CONFIG_VGA_PCI`) | Fake Intel i810 that JoshuaOS's driver accepts |
| VGA BIOS / ROM dir | The `-L` directory must hold `vgabios-i810stub.bin` next to the stock SeaBIOS ROMs. Generate it from QEMU's own `vgabios-stdvga.bin` with `qemu-i810-stub/make-vgabios-i810stub.py` | PCI option ROM for the stub device |
| Assembler | `nasm` (`-f bin`) | Builds the flat DATA image |
| Container builder | `python3` + `build_jex.py` / `build_jex2.py` / `build_jexv.py` | Wraps DATA in SAFF/JEXE |
| ISO builder | `xorrisofs` | Builds the El-Torito boot CD |
| QMP client | `socat` + `python3` (`json`), plus `convert` or PIL for PPM→PNG | Register dumps and screenshots |

The QEMU command line that works (from `examples/hello-joshua/run.sh`, where `QEMU` and `ROMDIR`
can be overridden):

```bash
$QEMU -M pc -cpu pentium3 -m 256 \
  -L $ROMDIR \
  -device i810-stub -device AC97,audiodev=a -audiodev none,id=a -vga none -nic none \
  -drive file=$ISO,format=raw,if=ide,index=2,media=cdrom,readonly=on -boot order=d \
  -display none -qmp unix:/tmp/qmp-v-$TAG,server,nowait
```

Use `-vga none` together with `-device i810-stub`. **No hard disk is needed** for custom
programs.

---

## 2. The .JEX / SAFF container format

All values are little-endian. Every loadable module (`.JEX` and `.DRV`) uses this container.
`JOSHUA.SYS` is the only exception.

### 2.1 Fixed 16-byte module header

| Off | Size | Field | Values seen | Meaning |
|---|---|---|---|---|
| `0x00` | 4 | magic | `SAFF` (retail and debug modules), `JIFF` (debug-build front-end `ULTRA.JEX`) | Container magic. Use `SAFF`. |
| `0x04` | 4 | primary length (u32 LE) | e.g. `0x17407` | Size of the primary module body. For a single-module file this is **filesize − 8**. In multi-module files (e.g. `ULTRA.DRV`) it is the offset of the first appended sub-module minus 8. |
| `0x08` | 4 | type tag (4CC) | `JEXE`, `JDRV` | `JEXE` = executable, `JDRV` = driver |
| `0x0C` | 4 | version (ASCII) | `1.11`, `2.05`, zeros, or binary on JIFF | Module version |

> **Plaintext vs encrypted (notes §4, §8):** the reliable marker is the version/layout, not the
> magic. `JEXE1.11` and the debug `JIFF` front-end have the `HDR ` chunk directly at `0x10`
> (plaintext). `JEXE2.05`/`JEXE3.xx` retail modules carry extra header bytes at `0x10` and an
> encrypted body from `0x18`. **For custom programs, always emit plaintext `SAFF` + `JEXE` + `1.11`,
> exactly like `INSTALL.JEX`.** The loader runs that form, and every custom build so far uses it.

### 2.2 Body = chunk stream (starts at `0x10`)

```
+0  4CC tag      ("HDR ", "DATA", "FIX ")
+4  u32 LE size  (payload byte count)
+8  payload[size]
```

Required chunks, in this order:

#### `HDR ` (size 16): 4 dwords

| dword | Meaning | Status | What the builders write |
|---|---|---|---|
| 0 | flags | Always `0` in every sample | `0` |
| 1 | runtime image size (= DATA + BSS / reserve) | **INFERRED**: debug ULTRA.JEX has `0x6c5dc` > DATA `0x63f8c`, which supports DATA+BSS | `len(DATA)` (v1) or `max(0x10000, len(DATA))` (v2 / video) |
| 2 | DATA size | **CONFIRMED**: matches the DATA chunk | `len(DATA)` |
| 3 | `0x8000` in every sample | **CORRECTED, meaning UNCONFIRMED**: Phase 1 guessed "load base", but Phase 3 proved the load VA is hard-coded to `0x10000000` (§3). The value is probably a stack/heap reserve. | `0x8000` (copy it as-is) |

#### `DATA`: the program image

- A single **flat 32-bit image** (code and data mixed, no segments, no PE/ELF).
- It is loaded at VA `0x10000000` and **executed from byte 0**. There is no entry-point field.
- `INSTALL.JEX` starts with a stub: `E8 07 00 00 00` (call +7) / `EB FE` (jmp $ guard) /
  `C3 C3 C3 C3 00` (pad), then the real entry at `+0x0C` (`push esi; call main`). You **don't
  need** this stub. A plain instruction at byte 0 (even `jmp $`) runs.

#### `FIX `: base-relocation table

- Layout: `u32 count`, followed by a stream of **single-byte cumulative deltas**. Each running sum
  is the DATA offset of a dword holding an absolute address that the loader patches by adding the
  load base.
- The escape encoding for gaps over 255 bytes is **NOT yet decoded** (notes §1, §6).
- **`count = 0` (a 4-byte payload `00 00 00 00`) is accepted** (Phase 3, CONFIRMED). The practical
  rule is therefore: **write position-independent code and emit an empty FIX.** Until the escape
  encoding is decoded, don't depend on relocations.

### 2.3 Byte layout of a minimal custom .JEX

```
00  "SAFF"
04  u32 primary_length          = filesize - 8
08  "JEXE"
0C  "1.11"
10  "HDR "  u32 16   [0, image_size, data_size, 0x8000]
28  "DATA"  u32 N    <N bytes of flat code, executed from byte 0 at VA 0x10000000>
30+N "FIX " u32 4    [u32 count = 0]
```

Total size = N + 0x3C. Example: `HELLO_NOOP.JEX` has N = 2 (`EB FE`), so it is 62 bytes.
`HELLOV.JEX` has N = 664, so it is 724 bytes.

---

## 3. Runtime model

| Fact | Detail | Evidence |
|---|---|---|
| Load address | **VA `0x10000000`**, hard-coded by the kernel program loader (VA `0x10e1e`; `[ebp-4]=0x10000000`) | notes §11 |
| Mapped size | **`0x20000` bytes (128 KB)** of pages are mapped for the program (loader at `0x10e3b`) | notes §11 |
| Privilege | **Ring 3 (user mode).** Pages are mapped with flags `0x7` = Present\|Write\|User (`0x10ed7`). Live register dumps show `CPL=3`. | notes §11, §14, §19 |
| Hardware access | **None.** No writes to VGA `0xB8000`, no `in`/`out`, no kernel memory. Everything goes through `int 0x1f`. | notes §11 |
| Exit / crash | No exit call has been identified yet. A program that faults or returns ends up in the kernel **idle-hang at EIP `0x11eb3`**: routine `0x11e97` runs `int 0x1f eax=0x02080081`, delays, and loops. | notes §11 |
| Framebuffer | After set-mode, the framebuffer at **`0xF4000000`** is mapped **user-writable** for the program (§6). | notes §17, §19 |

**Debug rule:** if EIP is parked at `0x11eb3`, your program **crashed**. It is not "still
loading". The first `hello.asm`, which wrote text straight to `0xB8000`, page-faulted
(supervisor page, ring-3 access) and landed there. That file is kept in `hello/` as the
reminder.

Because pages beyond the 128 KB mapping are not guaranteed, keep image + data + stack needs small, or use
the heap syscalls (§4.3). The stack is kernel-provided. Its exact size is **UNCONFIRMED**, but
HELLOV uses a few dozen bytes without trouble.

---

## 4. Syscall ABI: `int 0x1f`

`int 0x1f` (`CD 1F`) is the **only** real syscall gate. Other `cd xx` bytes found in naive scans
are operand bytes, not instructions (notes §3).

### 4.1 Calling convention

```
eax = (GROUP << 24) | (FUNC << 16) | SUB16        ; selector
args: single value in EBX,  OR  EDX -> dword arg block (usually built on the stack: push...; mov edx,esp)
int 0x1f
result: EAX          error: CF set (jc fail)
```

Caller pattern (from HELLOV):

```nasm
push    dword 0x401         ; arg block = [0x401]
mov     eax, 0x0F020000     ; group 0x0F, func 0x02
mov     edx, esp
int     0x1f
lea     esp, [esp+4]        ; pop the arg block WITHOUT touching flags
jc      fail                ; CF = error
```

Use `lea esp,[esp+N]` (not `add esp,N`) to drop the arg block before `jc`, because `add` would
overwrite CF.

### 4.2 Kernel side (for reference)

- **Handler:** VA `0x10270` (`JOSHUA.SYS` file `0x270`). It re-enables IF if the caller had it,
  sets `ebp = eax >> 24`, calls `cs:[ebp*4 + 0x1022c]`, then sets or clears CF in the saved EFLAGS
  and runs `iret`.
- **Group dispatch table:** VA **`0x1022c`**, **16 dword slots** indexed by the group byte.
  The table is **filled at runtime**: group 0x00's handler (VA `0x10295`) writes
  `[func*4 + 0x1022c] = edx` for its generic funcs, so each subsystem or driver registers its own
  group handler.

### 4.3 Group map

| Group | Role | Known selectors | Status |
|---|---|---|---|
| `0x00` | **Kernel core** / group-handler registration | `0x00040000`, **`0x00050000` = reboot** (tested), `0x00060000`, `0x00FE0000`, `0x00FF0000`; other funcs register group handlers | Reboot **TESTED** (HELLO.JEX). Funcs 4/6/0xFE/0xFF: semantics **UNKNOWN** |
| `0x01` | **Memory allocation (heap)** | `0x01010000` = **malloc** (`edx` = size, returns `eax` = ptr, 0 on failure); `0x01030000` = **free** (`edx` = ptr); `0x01050000` = realloc / msize helper (`edx` = ptr) | Mapped from INSTALL call sites (`0x3e24`, `0x3e08`, `0xe8xx`). **UNTESTED from a custom JEX.** |
| `0x02` | **Filesystem / IDE** (open/read/write/format) | `0x02000000`, `0x02110000` (`ebx` arg), `0x020c0001..4`, `0x02130100`, `0x02100003`; `0x02080081` is used by the kernel idle loop | Domain **INFERRED** from installer use. Per-func semantics **UNMAPPED** |
| `0x03` | Large edx→cdecl-args thunk family `0x0310..0x033e` | — | **UNMAPPED** |
| `0x0F` | **Generic device-driver interface** (handle-based) | See §5 and §6 | Display path **TESTED** |

> **Correction note:** Phase 1/2 guessed group `0x01` = video. That was **wrong** (notes §16).
> Video goes through the group `0x0F` device API, and `0x01` is the heap. Ignore older
> references to "0x0103/0x0105 draw calls".

---

## 5. Device-driver model (group 0x0F)

Group `0x0F` is a generic, handle-based driver interface:

1. **Open a device by type code:** `eax=0x0F020000`, `edx→[u32 type]`, which returns a **handle** in
   `eax`. INSTALL pushes a word, but a dword works (tested).
2. Call further functions with `edx→[handle, …]`. **The same function numbers mean different
   things depending on the device type** behind the handle.

| Device type | Device | Evidence | Notes |
|---|---|---|---|
| `0x401` | **Display** | INSTALL `0x555c` (handle stored at its global `0x1704c`). Live handle `0x0003e51f`. | **TESTED** (§6) |
| `0x202` | **Cabinet / input** | INSTALL `0x185c`. The device name is compared to `"Ultracade"`. | **UNTESTED** |
| `0x701` | **License** | INSTALL `0xf128` | A license device exists. License/installation specifics intentionally omitted. Not needed for custom programs. |

Other group-0F selectors seen in INSTALL (`0x0F000000` / `0x0F010000` with `ebx` arg,
`0x0F030000`, `0x0F160000`, `0x0F170000`, plus thunk variants `0x0F10000x`): semantics
**UNMAPPED**.

---

## 6. Video API (display device `0x401`)

All calls use `edx →` a dword arg block. CF = error, result in `eax`.

### 6.1 Display syscall map (notes §17)

| `eax` | Args (`edx →`) | Meaning | Status |
|---|---|---|---|
| `0x0F020000` | `[0x401]` | **Open display** → handle | **TESTED** (live `EBX=0003e51f`) |
| `0x0F100000` | `[handle]` | **Enable / init device** (call right after open) | **TESTED** (called by HELLOV; return value not checked) |
| `0x0F120000` | `[handle, &timing]` | **Set monitor (CRT) timing.** INSTALL tables at `0xf1b4`/`0xf1d4`/`0xf1f4` (u16 fields: flags, hActive 640, hTotal 800/864, hSync…, vActive 480/240/384, vTotal 525/262/416, …, refresh×100 = 6000) for **31 / 15 / 25 kHz** arcade monitors | Mapped. **Not needed in QEMU** (HELLOV skips it) |
| `0x0F130000` | `[handle, &S]` | **Set video mode → returns framebuffer in `S`** | **TESTED** |
| `0x0F140000` | `[handle, x]` | Display-start / page-flip offset (y·pitch·page) | **UNTESTED**. Mapped from call sites only (INSTALL `0x577c`/`0x57dc`) |
| `0x0F1C0000` | `[handle, size]` | Allocate video memory (INSTALL falls back to heap malloc) | **UNTESTED**. Call site only (INSTALL `0x8b5c`) |
| `0x0F200000` | `[handle, 0x10001, surf, x0, y0, x1, y1, …]` | Blit / rect operation on a surface | **UNTESTED**. Call site only (INSTALL `0x529b`) |
| `0x0F180000` | `[handle, &args]` | Miscellaneous display op (wrapper INSTALL `0x553c`) | **UNTESTED / UNKNOWN** |

### 6.2 Mode struct `S` (16 bytes) for `0x0F130000`

| Off | Type | In (what you set) | Out (observed live) |
|---|---|---|---|
| `+0x0` | u16 | bpp requested: `15` | bpp actual = **15 (RGB555)** |
| `+0x2` | u16 | width: `640` | |
| `+0x4` | u16 | height: `480` | |
| `+0x6` | u16 | pitch in bytes: `0x1000` (4096) | pitch = **`0x1000`** (INSTALL uses it as the row stride) |
| `+0x8` | u32 | `0` | **Framebuffer VA = `0xF4000000`**, mapped **ring-3 writable** |
| `+0xC` | u32 | `0` (HELLOV zeroes it) | — |

> **UNVERIFIED:** the notes say INSTALL copies fields "`+0xA/+0xC`" to its visible-width/height
> globals (`0x17054`/`0x17058`). That overlaps the u32 at `+0x8`, so the exact layout of the upper
> fields is unresolved. Zero bytes `+0x8..+0xF` on input and read only `+0x0`, `+0x6`, and `+0x8`
> on output.

### 6.3 Drawing

There is **no kernel draw-text or draw-pixel call** that we know of. INSTALL renders text itself
using compiled-in bitmap fonts. After set-mode, you draw with plain memory writes:

```
bytes_per_pixel = (S.bpp + 7) >> 3            ; 15 -> 2
pixel_addr(x,y) = S.fb + y*S.pitch + x*bytes_per_pixel
                = 0xF4000000 + y*4096 + x*2   ; for 640x480x15
color (RGB555)  = (R5<<10) | (G5<<5) | B5
```

| Color | RGB555 | Verified in screendump |
|---|---|---|
| White | `0x7FFF` | (255,255,255) |
| Yellow | `0x7FE0` | yellow |
| Dark blue | `0x0010` | (0,0,132) |

Text needs a **software font**. Bundle your own glyph bitmaps (see `font.py` in §8) and draw
them with rectangle fills.

### 6.4 Minimal sequence

```nasm
push 0x401 ; mov edx,esp ; mov eax,0x0F020000 ; int 0x1f      ; eax = handle
push handle; mov edx,esp ; mov eax,0x0F100000 ; int 0x1f      ; enable
; S = {bpp=15, w=640, h=480, pitch=0x1000, fb=0, 0}
push &S ; push handle ; mov edx,esp ; mov eax,0x0F130000 ; int 0x1f
fb = [S+8] ; pitch = word [S+6] ; Bpp = (word [S+0] + 7) >> 3  ; draw
```

---

## 7. Step by step: build, boot, debug

### 7.1 Write position-independent code

- `BITS 32`, `org 0`, assembled with `nasm -f bin`.
- Because FIX is empty, **never use absolute addresses of your own labels.** Get the load base at
  run time and address data relative to it:

  ```nasm
  start:  call .gb
  .gb:    pop  ebp
          sub  ebp, .gb          ; ebp = runtime base (0x10000000)
          mov  [ebp+v_handle], eax
          lea  edi, [ebp+S]
  ```
- Keep data in the image (zero-initialised `dd`/`times` blocks) because there is no BSS
  handling. Size image + data to fit in the 128 KB mapping.
- End with a deliberate spin loop (`jmp $`) after you set a marker register. Don't `ret` out of
  byte 0, because the result is the idle-hang.

### 7.2 Wrap it in a container (the builder scripts)

| Script | Location | Usage | HDR dword1 |
|---|---|---|---|
| `build_jex.py` | earlier test dir (not published) | Fixed paths: reads `hello.data`, writes `HELLO.JEX`, then re-parses the chunks as a check | `len(DATA)` |
| `build_jex2.py` | earlier test dir (not published) | Fixed paths: reads `hello2.data`, writes `HELLO.JEX` | `max(0x10000, len(DATA))` (64 KB reserve) |
| `build_jexv.py` | `examples/hello-joshua/` | **Generic, recommended:** `python3 build_jexv.py <in.data> <out.JEX>` | `max(0x10000, len(DATA))` |

All three emit `SAFF` / primary_length = filesize−8 / `JEXE` / `1.11` / `HDR [0, size, len, 0x8000]`
/ `DATA` / `FIX [0]`. Core of `build_jexv.py`:

```python
hdr = struct.pack('<4I', 0, max(0x10000, len(data)), len(data), 0x8000)
def ch(t, p): return t + struct.pack('<I', len(p)) + p
after = b'JEXE' + b'1.11' + ch(b'HDR ', hdr) + ch(b'DATA', data) + ch(b'FIX ', struct.pack('<I', 0))
out = b'SAFF' + struct.pack('<I', len(after)) + after
```

### 7.3 Minimal boot tree (no HDD)

Reference tree: `boot/` (assembled locally; the JoshuaOS files come from your own install CD)

| File | Source | Purpose |
|---|---|---|
| `boot.IMA` | FAT12 floppy image holding `JOSHUA.SYS` (from your own install CD) | El-Torito boot image |
| `JOSHUA.SYS` | Kernel (58,292 B) | Read from the CD |
| `ULTRA.DRV` | Driver (90,642 B) | **Required for graphics.** It provides the display device and switches the i810 to 640×480. |
| `JOSHUA.INI` | Two lines: `boot=HELLO.JEX` and `drvr=ULTRA.DRV` | Boot config |
| `HELLO.JEX` | Your program (any 8.3 name, as long as it matches `boot=`) | The program |

Notes (§12):
- The loader doesn't care about the filename. An INI with only `boot=` (no `drvr=`) still loads
  and runs the program. Without the driver the display stays in VGA text mode. Presumably no display
  device is registered either (**UNTESTED**), so always include `drvr=ULTRA.DRV` when you use the video API. HELLOV was
  only tested with it.
- Build the ISO with the recipe that matches the working install ISO:

  ```bash
  cd isov
  xorrisofs -o ../out.iso -V JBOOT -b boot.IMA -c boot.catalog -omit-version-number -iso-level 1 --norock .
  ```

### 7.4 Boot in QEMU (`examples/hello-joshua/run.sh`)

```bash
./run.sh <iso> <tag> [extra qemu args]
# starts qemu headless in the background, log -> qemu-<tag>.log, pid -> qemu-<tag>.pid,
# QMP socket -> /tmp/qmp-v-<tag>
```

Add `-vnc :N` as an extra argument if you want to watch it live. Phase 3 used `-vnc` with a
headless display. Stop the VM with `kill $(cat qemu-<tag>.pid)`. The log will then show
"terminating on signal 15", which is normal.

### 7.5 Capture registers and screenshots (`examples/hello-joshua/q.sh`)

```bash
./q.sh <tag> regs           # QMP human-monitor-command "info registers" -> first 8 lines (EAX..EIP, CPL)
./q.sh <tag> shot <name>    # QMP screendump -> <name>.ppm -> <name>.png
```

Raw QMP pattern (what `q.sh` sends over `socat - unix-connect:/tmp/qmp-v-<tag>`):

```json
{"execute":"qmp_capabilities"}
{"execute":"human-monitor-command","arguments":{"command-line":"info registers"}}
{"execute":"screendump","arguments":{"filename":"/abs/path/out.ppm"}}
```

### 7.6 Reading the result

| What you see | Meaning |
|---|---|
| `EIP` inside `0x10000000…` and `CPL=3` | Your program is running (or spinning at its end marker) |
| `EIP=00011eb3` (kernel idle-hang) | Your program **faulted or returned**: a ring-3 violation, a bad pointer, or `ret` from the entry |
| EIP cycling through `0x000eXXXX` (SeaBIOS) | The machine rebooted, which is expected for the `0x00050000` reboot test |
| Marker register value (`EAX=600d600d` / `BAD0BAD0`) | Your own status protocol (§8.3) |

---

## 8. Worked example: `HELLOV.JEX` ("HELLO JOSHUA")

Files in [`examples/hello-joshua/`](../examples/hello-joshua/): `hellov.asm` (source),
`font.py` → `font.inc` (glyphs), `build_jexv.py`, `build.sh`, `JOSHUA.INI`, `run.sh`, `q.sh`,
`HELLO-JOSHUA-screen.png` (640×480 screendump). The built `HELLOV.JEX` (724 B) is copied into the
boot tree as `HELLO.JEX`; it is not committed because it rebuilds from source.

### 8.1 What it does

1. Computes the PIC base with `call/pop`, so `ebp = 0x10000000`.
2. **Opens the display:** `0x0F020000 [0x401]`. On CF or handle 0 → fail, step `0xBAD00001`.
3. **Enables it:** `0x0F100000 [handle]`. The return value is saved to `v_r10` and not checked.
4. **Sets the mode:** fills `S = {15, 640, 480, 0x1000, 0, 0}` and calls `0x0F130000 [handle, &S]`.
   On CF → fail, step `0xBAD00013`. If `S+8` (fb) is 0 → fail, step `0xBAD000FB`.
5. Reads pitch from `S+6` and computes bytes/pixel `= (S.bpp+7)>>3`.
6. Draws with a `fillrect(x, y, w, h, color)` helper (`rep stosw` per row, or `stosd` if 4 Bpp):
   - a full-screen dark-blue (`0x0010`) background
   - a white (`0x7FFF`) box at (80,170) 480×100 with a blue inner box at (84,174) 472×92
   - the text `HELLO JOSHUA`: 12 glyphs of 5×7 bits, each pixel drawn as a 6×6 yellow (`0x7FE0`)
     square. Glyph origin x = `104 + idx*36 + col*6`, y = `199 + row*6`.
7. Sets the success marker and spins.

### 8.2 Software font (`font.py`)

`font.py` holds hand-drawn 5×7 glyphs (original artwork) for `H E L O J S U A` and space. It
writes `font.inc`:

```
msg_len equ 12
glyphs: db 0x11,0x11,0x11,0x1f, ...   ; 7 bytes per char, bit4 = leftmost column
```

`hellov.asm` pulls this in with `%include "font.inc"`. To show other text, add glyphs to `G`,
change `msg`, regenerate, and adjust the layout constants in the asm.

### 8.3 Status-marker debugging pattern

A ring-3 program can't print, so it reports status **in registers** and you read them with
`info registers`:

| Outcome | Registers at the spin loop |
|---|---|
| **Success** | `EAX=0x600D600D`, `EBX` = display handle, `ECX` = pitch, `EDX` = bytes/pixel, `ESI` = framebuffer VA, `EDI` = bpp |
| **Failure** | `EAX=0xBAD0BAD0`, **`ECX` = failing step id** (`0xBAD00001` open, `0xBAD00013` set-mode, `0xBAD000FB` null framebuffer), `EBX` = handle (if obtained) |

Use the same convention in new programs: one unique `ECX` step id per syscall, and a distinct
EIP for the success spin and the fail spin.

### 8.4 Evidence (notes §19)

```
EAX=600d600d (success)   EBX=0003e51f (display handle)   ECX=00001000 (pitch)
EDX=00000002 (Bpp)       ESI=f4000000 (framebuffer VA)    EDI=0000000f (bpp)
EIP=100001b7 (.spin)     CPL=3
```

There was no fault: EIP was not `0x11eb3`. The screendump shows a blue screen, a white box, and
yellow "HELLO JOSHUA".

### 8.5 Earlier proof programs

| Program | DATA | Proves | Result |
|---|---|---|---|
| `HELLO_NOOP.JEX` (62 B) | `EB FE` (`jmp $`) | The loader runs custom code | EIP held at `0x10000000`, `CPL=3` for an 84 s poll |
| `HELLO.JEX` (69 B, from `hello3.asm`) | `mov eax,0x00050000; int 0x1f; jmp $` | The syscall gate works | Machine reboots (EIP in SeaBIOS `0x000eXXXX`) |
| `hello.asm` / `hello2.asm` | Direct `0xB8000` text writes | Ring 3 can't touch hardware | Page fault → idle-hang `0x11eb3` |

---

## 9. Known-open and untested items

| Item | Status | Where to look |
|---|---|---|
| FIX escape encoding for gaps > 255 bytes | **Not decoded.** Use PIC + `count=0`. | notes §1, §6 |
| HDR dword1 / dword3 exact semantics | dword1 ≈ DATA+BSS (**inferred**). dword3 `0x8000` is not the load base; its meaning is **unconfirmed** | notes §1, §8, §11 |
| Program exit / return-to-kernel syscall | **Unknown.** Programs spin at the end. Reboot is `0x00050000`. | notes §9, §11 |
| Stack size / heap limits | **Unconfirmed** | notes §11 |
| Heap calls `0x0101/0x0103/0x0105` | Mapped from INSTALL. **Untested** from a custom JEX. | notes §16 |
| Video `0x0F14` / `0x0F18` / `0x0F1C` / `0x0F20` | Call sites only. **UNTESTED.** | notes §17 |
| Struct S fields above `+0x8` (`+0xA/+0xC`) | **Unverified** / layout ambiguous | notes §17, §19 |
| `0x0F120000` timing on real arcade monitors (31/15/25 kHz) | Mapped. Not exercised in QEMU. | notes §17 |
| Input / cabinet device `0x202` (joystick, buttons, coin) | Open path seen. Function semantics **unmapped**. | notes §16 |
| Group `0x02` filesystem/IDE per-function semantics | **Unmapped** | notes §3, §9 |
| Group `0x03` thunk family `0x0310..0x033e` | **Unmapped** | notes §16 |
| Group `0x00` funcs 4/6/0xFE/0xFF | **Unknown** | notes §9 |

Suggested next steps (from the notes): gdbstub-trace the loader to pin down HDR and FIX; disassemble
`ULTRA.DRV` init to recover the full group→handler registrations; build small probe JEXs for the
input device (`0x202`) and the untested display calls, each with its own `BAD0` step ids.

### Where everything lives in this repository

| Path | Contents |
|---|---|
| [`docs/JEX-FORMAT-NOTES.md`](JEX-FORMAT-NOTES.md) | Reverse-engineering notes, Phases 1–2 (sanitized) |
| [`docs/JOSHUA-JEX-DEV-RUNBOOK.md`](JOSHUA-JEX-DEV-RUNBOOK.md) | This runbook (consolidates Phases 3–4) |
| [`docs/QEMU-I810-GUIDE.md`](QEMU-I810-GUIDE.md) | Running JoshuaOS in the patched QEMU |
| [`examples/hello-joshua/`](../examples/hello-joshua/) | "HELLO JOSHUA": `hellov.asm`, `font.py`/`font.inc`, `build_jexv.py`, `build.sh`, `JOSHUA.INI`, `run.sh`, `q.sh`, screenshot |
| [`examples/proof-programs/`](../examples/proof-programs/) | Earlier minimal proof programs (no-op loop, reboot syscall) and the first container builders |
| [`qemu-i810-stub/`](../qemu-i810-stub/BUILD.md) | QEMU 10.0.3 patch adding `hw/display/i810-stub.c`, plus build notes |
