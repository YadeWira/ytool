#!/bin/bash
# build-pja.sh <target> [c|units|all]   target: linux.x64 linux.x86 win64.x64 win32.x86
#
# PJA built into ytool (0.9.9g; the -plugins packages still load libpja):
# PJA's sources at the pinned release (PJA_REF, the release whose libpja
# ytool shipped), its C objects from its own pas/build_c.sh and its units,
# with contrib/pja/PjaBuiltin.pas, compiled with its own flags (-O3
# -dPJA_FAST, as its pas/lib/build.sh does) into contrib/pja/out/<fpc
# target>/c and /u; ytool's command line takes them with
# -Fucontrib/pja/out/$FPCTARGET/u -Focontrib/pja/out/$FPCTARGET/c. (A
# {$UNITPATH} in PJADLL.pas does not do: FPC then finds PjaBuiltin but not
# the PJA units it uses.)
#
# Linux: everything here (linux.x86 needs FPC386, as build-linux-x86.sh).
# Windows: the C objects here, cross-compiled with mingw ("c"); the units on
# Windows, with Windows' FPC (contrib/winbuild*.ps1 do it: a .ppu is tied to
# the RTL it was compiled against).
set -euo pipefail
cd "$(dirname "$0")"                 # contrib/
CSRC="$(pwd)/.csrc"
. "$(pwd)/pin-repo.sh"
T="${1:?usage: build-pja.sh <target> [c|units|all]}"
WHAT="${2:-all}"
PJA_REF="29a1b6aeea31ae5f5a6ef4e2316df28a57845ae8"   # PJA v0.9.22 (pas/pjaembed.pas)
pin_repo https://github.com/YadeWira/PJA "$CSRC/pja-src" "$PJA_REF" >/dev/null || exit 1
P="$CSRC/pja-src/pas"
case "$T" in   # FPC's names for the targets: $FPCTARGET in ytool's -Fu
  linux.x64) FT=x86_64-linux ;; linux.x86) FT=i386-linux ;;
  win64.x64) FT=x86_64-win64 ;; win32.x86) FT=i386-win32 ;;
esac
O="$(pwd)/pja/out/$FT"
case "$T" in
  linux.x64) CC=gcc; FPCC=(fpc) ;;
  linux.x86) CC="gcc -m32"
             FPC386="${FPC386:?FPC386=<prefix>/lib/fpc/3.2.4 (see build-linux-x86.sh)}"
             FPCC=("$FPC386/ppc386" "-Fu$FPC386/units/i386-linux/*") ;;
  win64.x64) CC=x86_64-w64-mingw32-gcc; FPCC=() ;;
  win32.x86) CC=i686-w64-mingw32-gcc; FPCC=() ;;
  *) echo "unknown target $T" >&2; exit 1 ;;
esac
if [ "$WHAT" != units ]; then
  rm -rf "$O/c" "$O/c.ref"; mkdir -p "$O/c"
  CC="$CC" sh "$P/build_c.sh" "$O/c" >/dev/null
  # which PJA the objects are of: winbuild*.ps1 stops if it is not PJA_REF.
  # 0.9.9u and 0.9.9v for Windows had 0.9.19's units with 0.9.18's objects:
  # big photos stayed raw, and a .ytp with them made elsewhere did not decode
  echo "$PJA_REF" > "$O/c.ref"
  echo "   OK -> pja/out/$FT/c ($(ls "$O/c" | wc -l) objects)"
fi
if [ "$WHAT" != c ]; then
  [ ${#FPCC[@]} -gt 0 ] || { echo "units for $T are built on Windows (winbuild*.ps1)" >&2; exit 1; }
  rm -rf "$O/u"; mkdir -p "$O/u"
  "${FPCC[@]}" -O3 -dPJA_FAST -Fu"$P" -Fi"$P" -Fo"$O/c" -FU"$O/u" pja/PjaBuiltin.pas > "$O/fpc.log" 2>&1 \
    || { grep -E 'Error|Fatal' "$O/fpc.log" >&2; exit 1; }
  echo "   OK -> pja/out/$FT/u"
fi
