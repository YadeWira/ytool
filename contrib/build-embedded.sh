#!/bin/bash
# build-embedded.sh <target>   target: linux.x64 linux.x86 win64.x64 win32.x86
#
# The resource with the libraries ytool's full build carries (0.9.9g,
# common/EmbeddedLib.pas), each compressed with zstd -19, into
# contrib/embedded/<FPC target>/embedded.res (fpcres):
# - preflate and brunsli (C++): the very libraries the -plugins packages ship,
#   taken from where build-plugins-*.sh leaves them;
# - libzpaqstd without bzip3 (-zsp; bzip3 is LGPL), downloaded from its
#   release (pin-repo.sh: fetch_zpaqstd ... nobzip3). Its licences stay next
#   to the resource as zpaqstd-LICENSE.txt and zpaqstd-THIRD-PARTY-LICENSES.txt:
#   they go in the full packages (package-release.sh).
# - POA's library (-mfsb, 0.9.9r), from its release (pin-repo.sh: fetch_poa);
#   its licences stay next to the resource as poa-LICENSES.txt.
# - PPA's library (-mppa, 0.9.9s), the same way (fetch_ppa, ppa-LICENSES.txt).
# - PMPA's library (-mpmpa, 0.9.9v), the same way (fetch_pmpa, pmpa-LICENSES.txt).
# A library that is not there is left out (CI builds no plugins): ytool then
# says that codec is missing.
set -euo pipefail
cd "$(dirname "$0")/.."               # repo root
ROOT="$(pwd)"
T="${1:?usage: build-embedded.sh <target>}"
case "$T" in
  linux.x64) FT=x86_64-linux; PF="$ROOT/libpreflate.so";           BR="$ROOT/libbrunsli.so";           ZP=linux-x64 ;;
  linux.x86) FT=i386-linux;   PF="$ROOT/build-x86/libpreflate.so"; BR="$ROOT/build-x86/libbrunsli.so"; ZP=linux-x86 ;;
  win64.x64) FT=x86_64-win64; PF="$ROOT/preflate_dll.dll";         BR="$ROOT/brunsli.dll";             ZP=windows-x64 ;;
  win32.x86) FT=i386-win32;   PF="$ROOT/preflate_dll-x86.dll";     BR="$ROOT/brunsli-x86.dll";         ZP=windows-x86 ;;
  *) echo "unknown target $T" >&2; exit 1 ;;
esac
O="$ROOT/contrib/embedded/$FT"; mkdir -p "$O"
rm -f "$O"/*.zst "$O/none.bin" "$O/embedded.rc" "$O/embedded.ref"
RC=""
REF=""
add() { # resource name, library, file
  zstd -q -f -19 "$2" -o "$O/$3"
  RC="$RC$1 RCDATA \"$3\"\n"
}
if [ -f "$PF" ] && [ -f "$BR" ]; then
  add YPREFLATE "$PF" preflate.zst
  add YBRUNSLI "$BR" brunsli.zst
else
  echo "   (no $PF or $BR: embedded.res without preflate/brunsli)" >&2
fi
export CSRC="$ROOT/contrib/.csrc"; mkdir -p "$CSRC"
. "$ROOT/contrib/pin-repo.sh"
ZT="$(mktemp -d)"; trap 'rm -rf "$ZT"' EXIT
if fetch_zpaqstd "$ZP" "$ZT/zpaqstd.lib" "$O" nobzip3 >/dev/null; then
  add YZPAQSTD "$ZT/zpaqstd.lib" zpaqstd.zst; REF="$REF zpaq-std $ZPAQSTD_VER"
else
  echo "   (no libzpaqstd without bzip3: embedded.res without zpaq-std)" >&2
  rm -f "$O"/zpaqstd-*.txt
fi
if fetch_poa "$ZP" "$ZT/poa.lib" "$O" >/dev/null; then
  add YPOA "$ZT/poa.lib" poa.zst; REF="$REF POA $POA_VER"
else
  echo "   (no POA library: embedded.res without POA)" >&2
  rm -f "$O"/poa-LICENSES.txt
fi
if fetch_ppa "$ZP" "$ZT/ppa.lib" "$O" >/dev/null; then
  add YPPA "$ZT/ppa.lib" ppa.zst; REF="$REF PPA $PPA_VER"
else
  echo "   (no PPA library: embedded.res without PPA)" >&2
  rm -f "$O"/ppa-LICENSES.txt
fi
if fetch_pmpa "$ZP" "$ZT/pmpa.lib" "$O" >/dev/null; then
  add YPMPA "$ZT/pmpa.lib" pmpa.zst; REF="$REF PMPA $PMPA_VER"
else
  echo "   (no PMPA library: embedded.res without PMPA)" >&2
  rm -f "$O"/pmpa-LICENSES.txt
fi
if [ -z "$RC" ]; then
  printf 'none' > "$O/none.bin"
  RC='YNONE RCDATA "none.bin"\n'
fi
printf "$RC" > "$O/embedded.rc"
( cd "$O" && fpcres embedded.rc -o embedded.res -of res >/dev/null )
# which versions are inside: winbuild-wine.sh stops if they are not the pinned
# ones (0.9.9an and 0.9.9ao for Windows, full, had 0.9.9am's: no ADPCM)
echo "${REF# }" > "$O/embedded.ref"
echo "   OK -> contrib/embedded/$FT/embedded.res ($(stat -c %s "$O/embedded.res") bytes: $(grep -o '^[A-Z]*' "$O/embedded.rc" | tr '\n' ' '))"
# FPC copies the .res next to EmbeddedLib's unit when it compiles it, and
# does not look at the .res again: a new resource reached the binary only
# after that unit happened to be rebuilt (0.9.9g: a build without zpaq-std
# inside). Newer source = the unit is compiled again, in every build folder.
touch "$ROOT/common/EmbeddedLib.pas"
