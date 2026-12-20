#!/bin/bash
# Builds the example plugin: xorblk.so (Linux, this machine's architecture)
# and, if mingw is installed, xorblk.dll (Windows x64) and xorblk-x86.dll.
# Usage: contrib/plugin-sdk/build-example.sh [outdir]   (default: ./out)
set -e
cd "$(dirname "$0")"
OUT="${1:-out}"; mkdir -p "$OUT"
gcc -O2 -shared -fPIC -fvisibility=hidden -o "$OUT/xorblk.so" example/xorblk.c
echo "$OUT/xorblk.so"
if command -v x86_64-w64-mingw32-gcc >/dev/null; then
  x86_64-w64-mingw32-gcc -O2 -shared -static-libgcc -o "$OUT/xorblk.dll" example/xorblk.c
  echo "$OUT/xorblk.dll"
fi
if command -v i686-w64-mingw32-gcc >/dev/null; then
  mkdir -p "$OUT/x86"
  i686-w64-mingw32-gcc -O2 -shared -static-libgcc -Wl,--kill-at -o "$OUT/x86/xorblk.dll" example/xorblk.c
  echo "$OUT/x86/xorblk.dll"
fi
