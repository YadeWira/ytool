#!/usr/bin/env bash
# Builds ytool for Linux x86 (i386) on an x86-64 Linux host, into build-x86/:
# the binary and its codec libraries, like the repo root holds for x86-64.
#
# Needs:
#  - FPC 3.2.4 (or 3.2.2) for i386-linux. Distributions ship only their native compiler,
#    so this uses the official build (fpc-3.2.4.i386-linux.tar from
#    freepascal.org, unpacked: its binary.i386-linux.tar holds base.*.tar.gz
#    and units-*.tar.gz, each extracted into one prefix). FPC386=<that prefix>
#    /lib/fpc/3.2.4, the folder with ppc386 and units/.
#  - gcc-multilib and g++-multilib (gcc -m32). Since 0.9.9f zlib is built in
#    (contrib/StaticLibs): no 32-bit libz is needed (ZLIB32 is still read, as
#    an extra library path, if set).
#
# FPC 3.2.2's i386 startup code (si_c21) still refers to __libc_csu_init and
# __libc_csu_fini, which glibc 2.34 removed; the link fails without them.
# glibc ignores what a program passes there, so empty ones are linked in
# (FPC 3.2.4 does not need them; Debian patches its own packages the same way).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
OUT="$ROOT/build-x86"
FPC386="${FPC386:?FPC386=<prefix>/lib/fpc/3.2.4 of an FPC i386-linux install}"
PPC="$FPC386/ppc386"
[ -x "$PPC" ] || { echo "no ppc386 in $FPC386" >&2; exit 1; }
gcc -m32 -print-libgcc-file-name >/dev/null 2>&1 || { echo "gcc -m32 does not work (gcc-multilib)" >&2; exit 1; }
ZL=""
[ -n "${ZLIB32:-}" ] && ZL="-Fl$ZLIB32"

mkdir -p "$OUT/fu"
echo "==> C objects (i386)"
ARCH=x86 bash contrib/build-native-linux.sh >/dev/null
echo "==> codec libraries (i386)"
ARCH=x86 OUT="$OUT" bash contrib/build-plugins-linux.sh | grep -E 'OK ->|fallo|fail' || true
echo "==> embedded libraries (i386)"
bash contrib/build-embedded.sh linux.x86

CSU=""
if [ "$("$PPC" -iV)" = 3.2.2 ]; then
printf 'void __libc_csu_init(void) {}\nvoid __libc_csu_fini(void) {}\n' > "$OUT/csu.c"
gcc -m32 -O2 -c "$OUT/csu.c" -o "$OUT/csu.o"
CSU="-k$OUT/csu.o"
fi

GL="$(dirname "$(gcc -m32 -print-libgcc-file-name)")"
# ytool (everything built in) and ytool-plugins (-dYTOOL_PLUGINS: FLAC and
# WavPack loaded from libraries, the -plugins packages). Units apart: FPC
# does not recompile a unit because a define changed.
for v in ytool ytool-plugins; do
  echo "==> $v (i386)"
  D=""; FU="$OUT/fu"
  [ "$v" = ytool-plugins ] && { D="-dYTOOL_PLUGINS"; FU="$OUT/fu-plugins"; }
  mkdir -p "$FU"
  "$PPC" -n -Xs -Mdelphi -Sg -O2 $D -Fu"$FPC386/units/i386-linux/*" -Fl/usr/lib32 $ZL -Fl"$GL" \
    $CSU -FU"$FU" -Fucompat -Fucommon -Fuprecompressor -Fuio -Fuimports \
    -Fusources -Fudbgenerator -Fucontrib/mORMot -Fucontrib/LZ4Delphi -Fucontrib/ZSTD4Delphi \
    -Fucontrib/XXHASH4Delphi -Fucontrib/ParseExpression -Fucontrib/LZMADelphi -Fucontrib/StaticLibs -Fucontrib/osrep -Fucontrib/plzo \
    '-Fucontrib/pja/out/$FPCTARGET/u' '-Focontrib/pja/out/$FPCTARGET/c' \
    -o"$OUT/$v" ytool.dpr >"$OUT/fpc-$v.log" 2>&1 || { grep -E 'Error|Fatal|undefined' "$OUT/fpc-$v.log" >&2; exit 1; }
  file "$OUT/$v" | grep -q 'Intel 80386\|Intel i386' || { echo "build-x86/$v is not i386" >&2; exit 1; }
  echo "OK: $OUT/$v"
done
