#!/bin/sh
# Build HELLOV.JEX from source (requires nasm and python3).
set -e
cd "$(dirname "$0")"
python3 font.py
nasm -f bin hellov.asm -o hellov.data
python3 build_jexv.py hellov.data HELLOV.JEX
