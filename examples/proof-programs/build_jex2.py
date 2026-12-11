import struct
data=open('hello2.data','rb').read()
RESERVE=0x10000   # reserve 64KB image (stack/heap headroom) in HDR dword1
hdr=struct.pack('<4I',0,max(RESERVE,len(data)),len(data),0x8000)
fix=struct.pack('<I',0)
def ch(t,p): return t+struct.pack('<I',len(p))+p
after=b'JEXE'+b'1.11'+ch(b'HDR ',hdr)+ch(b'DATA',data)+ch(b'FIX ',fix)
out=b'SAFF'+struct.pack('<I',len(after))+after
open('HELLO.JEX','wb').write(out)
print("HELLO.JEX(v2)=%d DATA=%d"%(len(out),len(data)))
