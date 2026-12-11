# Earlier proof programs

These are the small programs we used before "HELLO JOSHUA" to confirm how the kernel loads and
runs a custom `.JEX`.

| Source | DATA | What it proves | Observed result |
|---|---|---|---|
| `hello_noop.asm` | `EB FE` (`jmp $`) | The loader runs custom code from byte 0 of DATA | EIP stayed at `0x10000000`, `CPL=3` |
| `hello3.asm` | `mov eax,0x00050000; int 0x1f; jmp $` | The `int 0x1f` syscall gate works | The machine reboots |

Build them like the main example: `nasm -f bin hello_noop.asm -o hello_noop.data`, then
`python3 ../hello-joshua/build_jexv.py hello_noop.data HELLO_NOOP.JEX`.

`build_jex.py` and `build_jex2.py` are the first container builders. They use fixed file names.
`build_jex.py` sets HDR dword 1 to `len(DATA)`; `build_jex2.py` uses `max(0x10000, len(DATA))`,
the same as `build_jexv.py`. Both work. Use `build_jexv.py` for new programs.

An even earlier test wrote text straight to VGA memory at `0xB8000`. It page-faulted because
programs run in ring 3, and the CPU ended up in the kernel idle-hang at `0x11eb3`.
