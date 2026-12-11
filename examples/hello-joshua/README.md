# "HELLO JOSHUA": a custom .JEX that draws text

This example is an original 32-bit assembly program that runs as a JoshuaOS `.JEX` and draws
**HELLO JOSHUA** on the screen through the display device API (group `0x0F`, device `0x401`).

![HELLO JOSHUA on screen](HELLO-JOSHUA-screen.png)

*640×480 screendump from the patched QEMU: dark-blue background, yellow "HELLO JOSHUA" in a white box.*

## Files

| File | Purpose |
|---|---|
| `hellov.asm` | Program source (NASM, flat binary, position-independent) |
| `font.py` | Hand-drawn 5×7 glyphs for the letters in "HELLO JOSHUA"; writes `font.inc` |
| `font.inc` | Generated glyph data, included by `hellov.asm` |
| `build_jexv.py` | Wraps a flat DATA image in a plaintext `SAFF`/`JEXE`/`1.11` container with `HDR`, `DATA` and an empty `FIX` |
| `build.sh` | Runs the three steps above |
| `JOSHUA.INI` | Boot config to put on the CD: `boot=HELLO.JEX`, `drvr=ULTRA.DRV` |
| `run.sh` | Starts the patched QEMU headless on a CD image, with a QMP socket |
| `q.sh` | Reads CPU registers or takes a screendump over QMP |

The built `HELLOV.JEX` is not committed. It rebuilds byte-for-byte from source:
724 bytes, MD5 `12348e8152763ca7ad92382dff104462`.

## Build

Needs `nasm` and `python3`.

```sh
./build.sh
```

## Make a boot CD

You need `boot.IMA`, `JOSHUA.SYS` and `ULTRA.DRV` from **your own** JoshuaOS install CD, plus
`xorrisofs` (or another ISO9660 tool that can make an El-Torito boot CD).

```sh
mkdir -p boot
cp /path/to/your/joshua-cd/boot.IMA /path/to/your/joshua-cd/JOSHUA.SYS /path/to/your/joshua-cd/ULTRA.DRV boot/
cp JOSHUA.INI boot/
cp HELLOV.JEX boot/HELLO.JEX
(cd boot && xorrisofs -o ../hellov.iso -V JBOOT -b boot.IMA -c boot.catalog \
    -omit-version-number -iso-level 1 --norock .)
```

## Run and check

Needs the patched QEMU with `i810-stub` and a ROM folder that holds `vgabios-i810stub.bin`
(see [`../../qemu-i810-stub/BUILD.md`](../../qemu-i810-stub/BUILD.md)). `q.sh` also needs `socat`.

```sh
QEMU=/path/to/qemu-system-i386 ROMDIR=/path/to/pc-bios ./run.sh hellov.iso a
sleep 20
./q.sh a regs          # expect EAX=600d600d, ESI=f4000000, CPL=3
./q.sh a shot my-screen
kill "$(cat qemu-a.pid)"
```

If `EAX=BAD0BAD0`, the program reached its failure path, and `ECX` says which step failed
(`BAD00001` open display, `BAD00013` set mode, `BAD000FB` null framebuffer). If `EIP=00011eb3`,
the program faulted. See the [developer runbook](../../docs/JOSHUA-JEX-DEV-RUNBOOK.md) §8.3.
