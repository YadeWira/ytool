#!/bin/bash
# winbuild-wine.sh <outdir>   The six Windows programs, built on Linux with
# FPC's own Windows compiler under Wine (0.9.9ac; before, on a Windows
# machine with contrib/winbuild*.ps1, which still work). <outdir> is what
# contrib/package-release.sh takes as --win-bin.
#
#   WINEPREFIX  a prefix with FPC 3.2.4 in C:\fpc324. The installer
#               fpc-3.2.4.win32.and.win64.exe has both compilers:
#                 wine fpc-3.2.4.win32.and.win64.exe /VERYSILENT \
#                   /SUPPRESSMSGBOXES /NORESTART /SP- '/DIR=C:\fpc324'
#   LCL         Lazarus sources (lcl/, components/lazutils, components/
#               freetype): their units are compiled here, with this FPC
#   DISPLAY     Wine needs one (Xvfb does)
#
# PJA's C objects and the libraries inside ytool.exe come from
# contrib/build-pja.sh win64.x64|win32.x86 c and contrib/build-embedded.sh.
# Building is not testing: the programs still have to run on real Windows.
set -euo pipefail
OUT="${1:?usage: winbuild-wine.sh <outdir>}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
cd "$(dirname "$0")/.."
: "${WINEPREFIX:?}" "${LCL:?LCL=<Lazarus sources>}" "${DISPLAY:?Wine needs a display}"
export WINEPREFIX WINEDEBUG=-all
unset PPC_CONFIG_PATH   # a Linux FPC's fpc.cfg: this one has its own
FPC="$WINEPREFIX/drive_c/fpc324/bin/i386-win32/fpc.exe"
[ -f "$FPC" ] || { echo "no $FPC" >&2; exit 1; }
[ -f "$LCL/lcl/forms.pp" ] || { echo "no Lazarus sources in $LCL" >&2; exit 1; }
REF="$(sed -n 's/^PJA_REF="\([0-9a-f]*\)".*/\1/p' contrib/build-pja.sh)"
pin() { sed -n "s/^$1_VER=\"\(.*\)\".*/\1/p" contrib/pin-repo.sh; }
EMB="zpaq-std $(pin ZPAQSTD) POA $(pin POA) PPA $(pin PPA) PMPA $(pin PMPA)"
run() { # log, fpc arguments
  local log="$1"; shift
  wine "$FPC" "$@" > "$log" 2>&1 || { echo "failed: $log" >&2; grep -E 'Error:|Fatal:|undefined' "$log" >&2; return 1; }; }
build() { # x64|x86
  local a="$1" T F X= S=
  if [ "$a" = x64 ]; then T=x86_64-win64; F="-Px86_64 -Twin64"; else T=i386-win32; F="-Pi386 -Twin32"; X=-dABSOLUTEPASCAL; S=-x86; fi
  local P="contrib/pja/out/$T" J=contrib/.csrc/pja-src/pas U=".fpcout-wine-$a"
  # the C objects must be of the PJA whose units are compiled here
  [ "$(cat "$P/c.ref" 2>/dev/null)" = "$REF" ] || { echo "PJA's C objects for $T are not of $REF: contrib/build-pja.sh" >&2; return 1; }
  # and the libraries inside, the pinned ones
  local E; E="$(cat "contrib/embedded/$T/embedded.ref" 2>/dev/null || true)"
  [ "$E" = "$EMB" ] || { echo "embedded.res for $T has '$E', not '$EMB': contrib/build-embedded.sh" >&2; return 1; }
  rm -rf "$P/u" "$U"; mkdir -p "$P/u" "$U/full" "$U/plugins" "$U/gui"
  rm -f "$OUT/ytool$S.exe" "$OUT/ytool$S-plugins.exe" "$OUT/ytool-gui$S.exe"
  run "$U/pja.log" $F -O3 -dPJA_FAST -Fu$J -Fi$J "-Fo$P/c" "-FU$P/u" contrib/pja/PjaBuiltin.pas
  local D="-Fucompat -Fucommon -Fuprecompressor -Fuio -Fuimports -Fusources -Fucontrib/mORMot
    -Fucontrib/LZ4Delphi -Fucontrib/ZSTD4Delphi -Fucontrib/XXHASH4Delphi -Fucontrib/ParseExpression
    -Fucontrib/LZMADelphi -Fucontrib/StaticLibs -Fucontrib/osrep -Fucontrib/plzo -Fucontrib/WinLibcShim
    -Fu$P/u -Fo$P/c"
  run "$U/full.log" $F -Mdelphi -Sg -O2 $X -FU$U/full $D "-o$U/full/ytool.exe" ytool.dpr
  run "$U/plugins.log" $F -Mdelphi -Sg -O2 $X -dYTOOL_PLUGINS -FU$U/plugins $D "-o$U/plugins/ytool.exe" ytool.dpr
  run "$U/gui.log" $F -Mobjfpc -Sh -Sc -Si -Sm -O2 -WG -dLCL -dLCLwin32 "-Fu$LCL/lcl" "-Fu$LCL/lcl/forms" \
    "-Fu$LCL/lcl/widgetset" "-Fu$LCL/lcl/interfaces/win32" "-Fu$LCL/components/lazutils" \
    "-Fu$LCL/components/freetype" "-Fi$LCL/lcl/include" "-Fi$LCL/lcl/interfaces/win32" \
    "-Fi$LCL/components/lazutils" -Fucompat "-FU$U/gui" "-o$PWD/$U/gui/ytool-gui.exe" gui/ytoolgui.lpr
  cp "$U/full/ytool.exe" "$OUT/ytool$S.exe"; cp "$U/plugins/ytool.exe" "$OUT/ytool$S-plugins.exe"
  cp "$U/gui/ytool-gui.exe" "$OUT/ytool-gui$S.exe"; echo "OK: $a"
}
build x64 & a=$!; build x86 & b=$!; r=0; wait $a || r=1; wait $b || r=1; exit $r
