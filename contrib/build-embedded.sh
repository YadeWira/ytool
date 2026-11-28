#!/bin/bash
# build-embedded.sh <target>   target: linux.x64 linux.x86 win64.x64 win32.x86
#
# The resource with the C++ codec libraries ytool's full build carries
# (0.9.9g, common/EmbeddedLib.pas): the very preflate and brunsli libraries
# the -plugins packages ship (build-plugins-*.sh), each compressed with zstd
# -19, into contrib/embedded/<FPC target>/embedded.res (fpcres). The
# libraries are taken from where build-plugins-*.sh leaves them.
set -euo pipefail
cd "$(dirname "$0")/.."               # repo root
ROOT="$(pwd)"
T="${1:?usage: build-embedded.sh <target>}"
case "$T" in
  linux.x64) FT=x86_64-linux; PF="$ROOT/libpreflate.so";           BR="$ROOT/libbrunsli.so" ;;
  linux.x86) FT=i386-linux;   PF="$ROOT/build-x86/libpreflate.so"; BR="$ROOT/build-x86/libbrunsli.so" ;;
  win64.x64) FT=x86_64-win64; PF="$ROOT/preflate_dll.dll";         BR="$ROOT/brunsli.dll" ;;
  win32.x86) FT=i386-win32;   PF="$ROOT/preflate_dll-x86.dll";     BR="$ROOT/brunsli-x86.dll" ;;
  *) echo "unknown target $T" >&2; exit 1 ;;
esac
O="$ROOT/contrib/embedded/$FT"; mkdir -p "$O"
# Without the libraries (CI builds no plugins): a resource with nothing of
# them, so the build still works and ytool says those codecs are missing.
if [ ! -f "$PF" ] || [ ! -f "$BR" ]; then
  echo "   (no $PF or $BR: embedded.res without preflate/brunsli)" >&2
  printf 'none' > "$O/none.bin"
  printf 'YNONE RCDATA "none.bin"\n' > "$O/embedded.rc"
  ( cd "$O" && fpcres embedded.rc -o embedded.res -of res >/dev/null )
  exit 0
fi
zstd -q -f -19 "$PF" -o "$O/preflate.zst"
zstd -q -f -19 "$BR" -o "$O/brunsli.zst"
printf 'YPREFLATE RCDATA "preflate.zst"\nYBRUNSLI RCDATA "brunsli.zst"\n' > "$O/embedded.rc"
( cd "$O" && fpcres embedded.rc -o embedded.res -of res >/dev/null )
echo "   OK -> contrib/embedded/$FT/embedded.res ($(stat -c %s "$O/embedded.res") bytes)"
