import struct,sys
src=sys.argv[1]; dst=sys.argv[2]
data=open(src,'rb').read()
hdr=struct.pack('<4I',0,max(0x10000,len(data)),len(data),0x8000)
def ch(t,p): return t+struct.pack('<I',len(p))+p
after=b'JEXE'+b'1.11'+ch(b'HDR ',hdr)+ch(b'DATA',data)+ch(b'FIX ',struct.pack('<I',0))
open(dst,'wb').write(b'SAFF'+struct.pack('<I',len(after))+after)
print(dst,len(after)+8)
