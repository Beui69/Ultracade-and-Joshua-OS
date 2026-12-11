# JoshuaOS ".JEX" / SAFF Container Format — Reverse-Engineering Notes

Interoperability study of the 2004 UltraCade "Arcade Legends" operating system (JoshuaOS).
No game content is reproduced and no UltraCade files are included.

> **Public edition.** This is a sanitized copy of our working notes covering Phase 1 (§1–§6)
> and Phase 2 (§7–§10). License/installation specifics, including the front-end file cipher
> analysis, are intentionally omitted. Sections written in later phases (program loader,
> memory allocation, the group `0x0F` device interface and the video API) are consolidated in
> [JOSHUA-JEX-DEV-RUNBOOK.md](JOSHUA-JEX-DEV-RUNBOOK.md).
>
> **Corrections found in later phases:**
> - `HDR ` dword 3 (`0x8000`) is **not** the load base. Programs are loaded at VA `0x10000000`;
>   the meaning of this field is unconfirmed.
> - Group `0x01` is **not** video. It is memory allocation (`0x01010000` malloc, `0x01030000`
>   free, `0x01050000` realloc helper).
> - Group `0x0F` is a **generic, handle-based device interface**. The first argument of
>   `0x0F020000` selects the device: `0x401` display, `0x202` input, `0x701` license.
>   Later functions are device-specific, so the same selector means different things
>   depending on the handle.

Specimens analyzed:
- `INSTALL.JEX`  95,247 B — installer, **plaintext** (JEXE 1.11)
- `ULTRA.JEX`    388,214 B — front-end+emulator, **encrypted** (JEXE 2.05)
- `ULTRA.DRV`    90,642 B — hardware driver + appended sub-modules (JDRV)
- `JOSHUA.SYS`   58,292 B — the kernel itself (NOT a SAFF file)

---

## 1. The "SAFF" container (shared by .JEX and .DRV)

Every loadable Joshua module begins with magic **`SAFF`** (`53 41 46 46`). The kernel
`JOSHUA.SYS` is the exception: it is a raw bootable image starting `eb 4e 90 90`, not SAFF.

### Fixed 16-byte module header

| Off  | Size | Field            | INSTALL.JEX     | ULTRA.JEX   | ULTRA.DRV   | Meaning |
|------|------|------------------|-----------------|-------------|-------------|---------|
| 0x00 | 4    | magic            | `SAFF`          | `SAFF`      | `SAFF`      | container magic |
| 0x04 | 4    | primary length   | 0x17407=95239   | 0x5EC6E=388206 | 0x42C2=17090 | LE. size of the primary module's own body (= offset of first *appended* sub-module minus 8). For a single-module file this equals **filesize − 8**. |
| 0x08 | 4    | type tag (4CC)   | `JEXE`          | `JEXE`      | `JDRV`      | module class: `JEXE`=Joshua EXecutable, `JDRV`=Joshua DRiVer |
| 0x0C | 4    | version string   | `1.11`          | `2.05`      | `00 00 00 00` | ASCII module version, or zeros |

`.JEX` = **Joshua EXecutable** is confirmed by the `JEXE` type tag at +0x08.

### Body = sequence of 4CC chunks (tag + LE size + payload)

After the 16-byte header the body is a stream of chunks:

```
+0  4CC tag  ("HDR ", "DATA", "FIX ", ...)
+4  u32 LE   payload size
+8  payload[size]
```

**INSTALL.JEX (plaintext) chunk layout — the Rosetta Stone:**
```
@0x10  "HDR "  size=16   -> HDR dwords [0x0, 0x173e8, 0x16cd4, 0x8000]
@0x28  "DATA"  size=0x16cd4 (93396)   payload 0x30..0x16d04   <- the flat code+data image
@0x16d04 "FIX " size=0x703  (1795)    payload 0x16d0c..0x1740f <- relocation table
```

**"HDR " payload = 4 dwords:**
| dword | INSTALL.JEX | likely meaning |
|-------|-------------|----------------|
| 0 | 0x0        | flags (0) |
| 1 | 0x173e8    | total loaded/image size (≈ filesize) — *unconfirmed* |
| 2 | 0x16cd4    | = DATA size (image byte count) — **confirmed** (matches DATA chunk) |
| 3 | 0x8000     | load/image base address — *probable, unconfirmed* |

**"DATA" chunk** = a single **flat, relocatable 32-bit image** (code+data mixed). It is
loaded at a base and executed from its first byte. It is NOT segmented (no multiple code/data
segment descriptors in the container).

**"FIX " chunk** = **base-relocation table**. Layout: `u32 count` (INSTALL = 1675 = 0x68B)
followed by a stream of **single-byte cumulative deltas**; each running sum is the offset of a
dword inside DATA holding an absolute address the kernel must patch by adding the load base.
(Escape/extension encoding for gaps >255 bytes is present but not yet fully decoded.)
This proves .JEX is a relocatable flat binary, not position-independent and not PE/ELF.

---

## 2. Entry mechanism (confirmed)

DATA begins (file 0x30) with a fixed entry stub:
```
00: e8 07 00 00 00   call +7      -> jumps over the guard to 0x0C
05: eb fe            jmp $         (hang guard if ever reached)
07: c3 c3 c3 c3 00   ret padding
0c: 56               push esi      <- real entry
0d: e8 4a 55 00 00   call main     (C entry; then sets 640x480: push 0x1e0/0x280 = 480/640)
```
So: **kernel loads DATA at base, applies FIX relocations, jumps to DATA+0**, which
`call`s into the C `main` at DATA+0x0C. Entry point is implicit (DATA start), not a header field.

---

## 3. Kernel syscall interface (confirmed: int 0x1f)

Services are requested with software interrupt **`int 0x1f`** (`CD 1F`). 67 call sites in
INSTALL.JEX. Convention: **`mov eax, <selector>; int 0x1f`**, selector packed as:

```
eax = (GROUP<<24) | (FUNC<<16) | SUBFUNC(16)
```

Observed selectors (grouped by high byte):

| Group 0xGG | Example selectors | apparent domain |
|-----------|-------------------|-----------------|
| 0x00 | 0004/0005/0006 0000, 00fe/00ff 0000 | basic console / early I/O |
| 0x01 | 0100..011a 0000 (incl. 01010001, 01190001) | guessed as display / graphics at this stage; later shown to be **memory allocation** (see correction above) |
| 0x02 | 0200..0219 0000, incl. 020c0001-4, 02130100, 02100003 | **filesystem / IDE** (format, open/read/write — installer-heavy) |
| 0x0f | 0f000000, 0f010000, 0f020000, 0f030000, **0f120000**, 0f130000, 0f160000 | **system / device services** (later shown to be the generic device interface) |

Group `0x0F` was first read as a "system / license" group; later phases showed it is the
generic device-driver interface. License/installation specifics intentionally omitted.

Other `int NN` opcodes found by naive scan (0x6f, 0x83, etc.) are **false positives** — the
`cd` bytes are operands of `mov`/`call` to absolute addresses (e.g. `88 15 cd 6f 01 00` =
`mov [0x16fcd],dl`). **int 0x1f is the only genuine syscall gate.**

---

## 4. Installer vs. runtime (.JEX) difference — key finding

| | INSTALL.JEX (1.11) | ULTRA.JEX (2.05) |
|---|---|---|
| body entropy (0x10..0x400) | 5.35 (code) | **7.83 (encrypted)** |
| chunks after SAFF header | plaintext `HDR `/`DATA`/`FIX ` | none visible — body is an **encrypted blob** right after the 16-byte header |
| studyability | fully disassemblable | encrypted |

So the **installer ships in the clear**; the **runtime front-end is encrypted**. The debug
build (below) provides a plaintext ULTRA.JEX. License/installation specifics intentionally omitted.

## 4b. ULTRA.DRV is a multi-module container

`JDRV` body: `HDR `(16) + `DATA`(0x4149) + `FIX `(0x149), then its 0x04 "primary length"
(0x42C2) points to **5 appended nested `SAFF` sub-modules**:
```
@0x42ca SAFF 2904 B   @0x4e2a SAFF 2068 B   @0x5646 SAFF 4845 B
@0x693b SAFF 5137 B   @0x7d54 SAFF 32792 B (0x8018 ≈ a 32 KB VGA BIOS + header)
```
The 32,792-byte sub-module is almost certainly the i810 video BIOS we extracted as
`vgabios-i810stub.bin`; the smaller ones are per-mode/per-chipset tables. So the driver is a
bundle: main `JDRV` + appended `SAFF` resource modules. First DATA bytes of the driver hold the
name string `"Joshua i810 Video Driver"`.

---

## 5. Confirmed vs. guessed

**Confirmed:** SAFF magic; type 4CC `JEXE`/`JDRV`; version string at 0x0C; chunked body
(`HDR `/`DATA`/`FIX `); DATA = flat relocatable image; FIX = base-reloc with u32 count +
byte-delta stream; entry at DATA+0 via `call` stub into C main; **int 0x1f** syscall gate with
`eax=(group<<24|func<<16|sub)` encoding; group 0x0F = system/device services;
installer plaintext vs runtime encrypted; ULTRA.DRV = JDRV + 5 appended SAFF sub-modules.

**Guessed / unconfirmed:** HDR dword1 (0x173e8) exact meaning; HDR dword3 (0x8000) as load base;
exact FIX escape encoding for >255 gaps; full syscall selector table semantics (domains inferred
from context, not from symbols).

---

## 6. Prioritized unknowns / next steps

1. License/installation specifics intentionally omitted.
2. **Debug build as ground truth** — its ULTRA.JEX should be *plaintext*; compare its
   `HDR `/`DATA`/`FIX ` layout against the retail layout to map any extra chunk tags.
3. **Decode FIX fully** — determine the >255-gap escape; then we can relocate/relink a .JEX and
   even inject code, enabling a custom `.JEX` for `boot=` experiments.
4. **Build the int 0x1f syscall map** — disassemble JOSHUA.SYS's int 0x1f handler (it has the
   dispatch table) to turn inferred selector domains into a real syscall reference. This is the
   gating artifact for writing native JoshuaOS programs.
5. **HDR semantics** — confirm dword1/dword3 by watching the kernel loader consume them (step in
   QEMU with gdb stub, breakpoint the loader, inspect how HDR is read).

<!-- Evidence hex is inline above; all offsets are file offsets unless noted as DATA-relative. -->

---
---

# PHASE 2 — Debug-build ground truth and int 0x1f syscall map

Source: a public 9.95 GB raw IDE disk image of the Ultracade 3.91.3 debug build (from a 7.3 GB
`.7z` on the Internet Archive). Study-only; no game content reproduced.

## 7. Debug-image carving results

The volume is a **custom "JFS" (Joshua FS)**, not FAT — no standard 8.3 directory entries (a scan
for `ULTRA   JEX` etc. found 0 hits). Instead the directory is a chain of **`FNOD`** records,
0x200 bytes each:

```
FNOD record (0x200 B):
 +0x00  "FNOD" magic
 +0x04  u16 node id        (+0x06 u16 = 0x7e flags)
 +0x08  u32                (hash / parent id)
 +0x10  filename, ASCII, NUL-padded ("ULTRA.JEX", "JOSHUA.SYS", ...)
 +0x50  u32 file size (bytes)
 +0x54  timestamps
 +0x70  extent list: [?, ?, u32 alloc_size, u32 n_extents, (u32 block, u32 count) * n]
         blocks are ABSOLUTE 512-byte LBAs from image start. Verified:
         UCSPRT.DRV block 0x179 -> 0x179*0x200 = 0x2f200 = its on-disk SAFF header.
```

Root `/ultra/` directory (FNODs @0xfc00240 0x...): JOSHUA.INI, JOSHUA.SYS, UCSPRT.DRV, ULTRA.DRV
(133270 B), ULTRA, SCREEN.PHT, **ULTRA.JEX (416702 B)**. **No INSTALL.JEX** on this image — it is an
installed HDD, and `JOSHUA.INI` reads `boot=ultra/ultra.jex` / `drvr=ultra.drv` / `drvr=debug.drv`
/ `hostname=ultracade`.

**ULTRA.JEX is fragmented into 2 JFS extents** (block 0x1fb×290 + block 0x3c1×524 = 0x3f600 and
0x78200); reassembling them yields the full 416702-byte file. This is why a flat `SAFF`-magic scan
missed it. Carved + saved: `debug-ULTRA.JEX` (= `debug-ULTRA.JEX.plain.bin`), `debug-JOSHUA.SYS.bin`.

A SAFF-magic scan of the whole image found **185 SAFF JEXE/JDRV modules** (the game emulator cores,
versions `3.77/3.80/3.84/3.85/3.86/BETA`, plus drivers). notes.txt confirms 263 games and the full
keymap (see §9).

## 8. Debug ULTRA.JEX is PLAINTEXT

### The debug front-end is plaintext, and uses a different magic: `JIFF`
```
debug ULTRA.JEX: magic='JIFF'  size@4=416694 (=fs-8)  type@8='JEXE'  ver@C=03 5b 00 03
  @0x10 "HDR " size=16  HDR dwords [0x0, 0x6c5dc, 0x63f8c, 0x8000]   <- same HDR layout
  @0x28 "DATA" size=409484
  @0x63fbc "FIX " size=7162
  body entropy(0x18+) = 6.62   (normal code/data, NOT encrypted)
```
So the Phase-1 chunk format (`HDR `/`DATA`/`FIX `, HDR dword2=DATA size) is
**confirmed on a real front-end**, and HDR dword1 (0x6c5dc=443356 > DATA 409484) supports "runtime
image size = DATA + BSS".

**Two container magics now seen:** `SAFF` (retail INSTALL/ULTRA/games; debug games+drivers) and
`JIFF` (debug front-end ULTRA.JEX). Both carry the same `JEXE`/`JDRV` type tag at +0x08 and the same
`HDR/DATA/FIX` body. Magic does **not** by itself mean encrypted: retail SAFF ULTRA.JEX *is*
encrypted, but retail SAFF INSTALL.JEX and every debug SAFF module are plaintext. The reliable
encryption marker is the **version/layout**: `JEXE2.05`/`JEXE3.xx` carry extra header bytes at 0x10
and an encrypted body from 0x18; `JEXE1.11` and the debug `JIFF` front-end have `HDR ` directly at 0x10.
*(Hypothesis, unconfirmed: `JIFF` = the decrypted form the loader consumes, i.e. a retail
SAFF/JEXE2 is decrypted to a JIFF-equivalent image at load; the debug author simply shipped the JIFF
directly.)*

The retail front-end's encryption is not needed to write custom programs: custom `.JEX` files use
the plaintext `SAFF`/`JEXE`/`1.11` form, which the loader runs. License/installation specifics
intentionally omitted.

## 9. GOAL 2 — int 0x1f syscall map (from JOSHUA.SYS)

Kernel loads at **VA base 0x10000** (file offset + 0x10000 = VA; verified by the absolute refs).

### The int 0x1f handler — file **0x270** (VA **0x10270**), CONFIRMED by disassembly
```
10270  f6 44 24 09 02   test byte [esp+9],2     ; was IF set in caller EFLAGS?
10275  74 01            jz  +1
10277  fb               sti                      ; re-enable interrupts if caller had them
10278  55               push ebp
10279  8b e8            mov  ebp,eax             ; ebp = selector
1027b  c1 ed 18         shr  ebp,24              ; ebp = GROUP  (eax bits 24-31)
1027e  2e ff 14 ad 2c 02 01 00  call cs:[ebp*4 + 0x1022c]   ; dispatch via GROUP table
10286  5d               pop  ebp
10287  72 06            jc  +6                   ; CF = error
10289  80 64 24 08 fe   and  byte [esp+8],0xFE   ; clear CF in saved EFLAGS  (success)
1028e  cf               iret
1028f  80 4c 24 08 01   or   byte [esp+8],1      ; set   CF in saved EFLAGS  (error)
10294  cf               iret
```
- **Dispatch table:** `0x1022c` (file 0x22c), **16 dword slots** indexed by the group byte. Only two
  refs exist: this dispatch read, and the installer-write below. The table is **populated at runtime**
  (subsystems/drivers register their own group handler), not a static table in the file.
- **ABI:** `eax = (GROUP<<24) | (FUNC<<16) | SUB16`; return value in **eax**; **CF = error**.
  Arguments: a single handle/value in **ebx**, OR `edx = esp` pointing at a stack-built arg block
  (multi-arg). Examples below.

### Group handler registration = group 0x00's own handler (file 0x295, VA 0x10295)
```
10295 push eax; shr eax,16 (-> FUNC byte in AL)
      cmp al,4 / 5 / 6  -> dedicated group-0 funcs (je)
      cmp al,0xF0, jae  -> high/system funcs (0xFE,0xFF)
      else: movzx eax,al; mov [eax*4 + 0x1022c], edx   ; INSTALL edx as handler for group AL
```
This matches INSTALL.JEX's group-0 selectors exactly: `0x00040000/0x050000/0x060000` (funcs 4/5/6)
and `0x00fe0000/0x00ff0000` (>=0xF0). So **group 0x00 = kernel core / handler-registration**; its
default path lets each subsystem register the handler for its own group number.

### Group map (group = eax>>24), with evidence
| Group | Role (inferred) | Evidence |
|-------|-----------------|----------|
| 0x00 | kernel core / register group handlers / early console-IO | group-0 handler @0x295 installs `[grp*4+0x1022c]`; funcs 4/5/6, 0xFE/0xFF |
| 0x01 | guessed as video / display at this stage (later corrected: memory allocation) | INSTALL sets 640×480 right after entry (push 0x280=640,0x1e0=480); selectors 0x0100..0x011a |
| 0x02 | filesystem / IDE (open/read/write/format) | installer-heavy; 0x02000000, 0x02110000 (`mov ebx,[ebp+8];int 1f`), 0x020c000x family |
| 0x0F | system / device services | handle-based API below |

### Group 0x0F detail — pinned from INSTALL.JEX call sites
All group-0F calls are thin C wrappers; `eax`=selector, args in `ebx` or via `edx=esp`→argblock:

| selector      | call shape (INSTALL.JEX file) | meaning |
|---------------|-------------------------------|---------|
| **0x0f020000** | `push 0x701; mov eax,0f020000; mov edx,esp; int1f; mov [0x16cd0],eax` (file 0xf128) | **open device** → returns a **handle** stored at DATA `0x16cd0`; arg 0x701 is the **device type** (later identified as the license device; later phases showed the same call with `0x401` opens the display) |
| 0x0f000000 | `mov eax,0f000000; mov ebx,[ebp+8]; int1f` (0x7bc4) | init/open sub-service (ebx arg) |
| 0x0f010000 | `mov eax,0f010000; mov ebx,[ebp+8]; int1f` (0x7bd4) | sibling of 0x0f00 |
| **0x0f120000** | `push [ebp+10];push[ebp+c];push[ebp+8]; push [0x16cd0]; mov edx,esp; mov eax,0f120000; int1f; add esp,0x14` (file **0xf0d7**) | handle + 3 args via edx→argblock; device-specific function (see note below) |
| **0x0f130000** | identical wrapper (file **0xf113**) | identical wrapper; same handle+3-arg block; device-specific function (see note below) |
| 0x0f100000/..01/..02, 0x0f170000, 0x0f180000 | jump-table of thunks (file 0x8b25+) | further group-0F functions (status/close/etc.) |

The flow seen here is: **0x0f02 opens a device (handle→0x16cd0)**, then 0x0f12/0x0f13 operate on
that handle. Later phases showed that group 0x0F is the generic device interface and that the
meaning of 0x0F12/0x0F13 depends on the device behind the handle: on the display device (`0x401`),
`0x0F120000` sets monitor timing and `0x0F130000` sets the video mode (see the developer runbook §6).
A license device (type `0x701`) exists; its specifics are intentionally omitted.

## 10. Phase-2 status / remaining unknowns
- **Confirmed:** JFS `FNOD` directory + absolute-512B-block extents (files can be fragmented);
  debug ULTRA.JEX is plaintext (`JIFF`, HDR/DATA/FIX); int 0x1f handler @0x10270, group table @0x1022c,
  ABI `eax=(grp<<24|func<<16|sub)`, CF=error; group 0x0F handle-based device API
  (device open 0x0f02, functions 0x0f12/0x0f13).
- **Still unknown:** the full
  per-function semantics of groups 0x01/0x02 (only conventions + a few funcs pinned); whether
  `JIFF` is literally "decrypted SAFF" (loader behavior) — needs a gdbstub trace of the loader.
- **Next steps:** (a) gdbstub-trace the debug build's loader on the plaintext `JIFF`
  ULTRA.JEX to watch HDR/DATA/FIX consumption and lock down the HDR dword1/dword3 semantics and the
  FIX escape encoding; (b) disassemble each driver's init to recover the runtime group→handler
  registrations for a complete syscall table.

> Later phases did part of this by writing and booting custom `.JEX` programs; results are in
> [JOSHUA-JEX-DEV-RUNBOOK.md](JOSHUA-JEX-DEV-RUNBOOK.md).

### Debug-image keyboard map (from notes.txt, authoritative for this build)
P1 arrows + L-Ctrl/L-Alt/Space/L-Shift/**R-Ctrl/R-Shift** (btns 1–6), 1=P1 start.
P2 R/F/D/G + A/S/Q/W/Z/X, 2=P2 start. Coins 3/4. **Test=E, Tilt=T, Exit Game=J, Service=comma.**
(The OS toggles NumLock ~every 10 s to drive a USB "JAMMA linx"; plain keyboards work too.)
