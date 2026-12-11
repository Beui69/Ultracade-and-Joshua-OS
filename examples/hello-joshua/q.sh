#!/bin/bash
# q.sh <tag> regs|shot <name>
TAG=$1
if [ "$2" = regs ]; then
 { printf '{"execute":"qmp_capabilities"}\n'; sleep 0.2; printf '{"execute":"human-monitor-command","arguments":{"command-line":"info registers"}}\n'; sleep 0.5; } | socat - unix-connect:/tmp/qmp-v-$TAG | tail -1 | python3 -c 'import sys,json; print(json.loads(sys.stdin.read())["return"].replace("\\r",""))' | head -8
else
 { printf '{"execute":"qmp_capabilities"}\n'; sleep 0.2; printf '{"execute":"screendump","arguments":{"filename":"%s"}}\n' "$PWD/$3.ppm"; sleep 0.8; } | socat - unix-connect:/tmp/qmp-v-$TAG >/dev/null; convert $3.ppm $3.png 2>/dev/null || python3 -c "from PIL import Image;Image.open('$3.ppm').save('$3.png')"; rm -f $3.ppm; ls -l $3.png
fi
