#!/usr/bin/env python3
# Build HELLO.JEX from the flat DATA image, wrapping it in the JoshuaOS
# SAFF/JEXE container exactly like INSTALL.JEX (plaintext JEXE1.11).
import struct, sys
data = open('hello.data','rb').read()
LOAD_BASE = 0x8000
# chunk helpers
def chunk(tag, payload):
    return tag + struct.pack('<I', len(payload)) + payload
# HDR: [flags=0, runtime image size (=DATA, no BSS), DATA size, load base]
hdr = struct.pack('<4I', 0, len(data), len(data), LOAD_BASE)
# FIX: u32 count=0 (position-independent code, no base relocations)
fix = struct.pack('<I', 0)
body = chunk(b'HDR ', hdr) + chunk(b'DATA', data) + chunk(b'FIX ', fix)
# 16-byte module header: magic, u32 primary-length(=filesize-8), type, version
# primary-length = len(everything after the 8-byte SAFF+len prefix)
after = b'JEXE' + b'1.11' + body   # bytes from off 0x08 .. end
prim_len = len(after)              # == filesize - 8
out = b'SAFF' + struct.pack('<I', prim_len) + after
open('HELLO.JEX','wb').write(out)
print("HELLO.JEX built: %d bytes  (DATA=%d, prim_len=%d, fs-8=%d)"%(len(out),len(data),prim_len,len(out)-8))
# sanity re-parse
assert out[0:4]==b'SAFF' and out[8:12]==b'JEXE' and out[12:16]==b'1.11'
o=0x10
for _ in range(3):
    t=out[o:o+4]; sz=struct.unpack_from('<I',out,o+4)[0]
    print("  chunk %r size=%d @0x%x"%(t,sz,o)); o+=8+sz
