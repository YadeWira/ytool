#!/usr/bin/env bash
# build-linux.sh [--no-plugins] [ytool] [ytool-plugins]
#
# Builds ytool for Linux x86-64 from a clean clone, into the repo root: what
# README.md's "Building", tests/regression.sh and package-release.sh all run,
# so that none of them has steps the others lack (0.9.9au: README's left
# build-embedded.sh out, and FPC stopped without its embedded.res).
#
# Without names, ytool. ytool-plugins is the variant that loads its codecs from
# the libraries next to it (-dYTOOL_PLUGINS).
# --no-plugins: does not build preflate and brunsli (C++, the slowest part);
# ytool then says that -mpreflate and -mbrunsli are missing. For the tests on
# each push.
# JOBS=<n>: threads for make (4).
# Debian and Ubuntu: apt install fpc gcc g++ make cmake git curl unzip python3 zstd p7zip-full
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS=1; VARIANTS=()
for a in "$@"; do
  case "$a" in
    --no-plugins) PLUGINS=0 ;;
    ytool|ytool-plugins) VARIANTS+=("$a") ;;
    *) echo "usage: build-linux.sh [--no-plugins] [ytool] [ytool-plugins]" >&2; exit 2 ;;
  esac
done
[ ${#VARIANTS[@]} -gt 0 ] || VARIANTS=(ytool)

# everything the scripts below call: say all that is missing now, not one by
# one after minutes of compiling
MISSING=""
for t in fpc fpcres gcc g++ make cmake git curl unzip python3 zstd objcopy; do
  command -v "$t" >/dev/null 2>&1 || MISSING="$MISSING $t"
done
command -v 7z >/dev/null 2>&1 || command -v 7za >/dev/null 2>&1 || MISSING="$MISSING 7z"
if [ -n "$MISSING" ]; then
  echo "ERROR: these programs are needed to build ytool and are not here:$MISSING" >&2
  echo "       Debian and Ubuntu: sudo apt install fpc gcc g++ make cmake git curl unzip python3 zstd p7zip-full" >&2
  exit 1
fi
mkdir -p contrib/.csrc
LOG="$PWD/contrib/.csrc/build-linux.log"
run() { # what, command...
  local what="$1"; shift
  echo "==> $what"
  "$@" > "$LOG" 2>&1 || { tail -n 25 "$LOG" >&2; echo "ERROR: $what failed (all its output: $LOG)" >&2; exit 1; }
}

run "C objects linked into ytool, and PJA" bash contrib/build-native-linux.sh
if [ $PLUGINS = 1 ]; then
  run "codec libraries" bash contrib/build-plugins-linux.sh
  # that script goes on when one fails, and ytool would come out without it
  for f in libpreflate.so libbrunsli.so; do
    [ -f $f ] || { grep -v '^ *OK' "$LOG" | tail -n 25 >&2; echo "ERROR: $f was not built (all the output: $LOG)" >&2; exit 1; }
  done
fi
run "libraries carried inside ytool" bash contrib/build-embedded.sh linux.x64
if [ $PLUGINS = 1 ] && grep '^ *(no ' "$LOG" >&2; then
  echo "ERROR: ytool would come out without the libraries above" >&2; exit 1
fi
for v in "${VARIANTS[@]}"; do
  D=(); U=.fpcout
  [ "$v" = ytool-plugins ] && { D=(-dYTOOL_PLUGINS); U=.fpcout-plugins; }
  mkdir -p $U
  run "$v" fpc -Mdelphi -Sg -O2 "${D[@]}" -FU$U -Fucompat -Fucommon -Fuprecompressor -Fuio \
    -Fuimports -Fusources -Fucontrib/mORMot -Fucontrib/LZ4Delphi -Fucontrib/ZSTD4Delphi \
    -Fucontrib/XXHASH4Delphi -Fucontrib/ParseExpression -Fucontrib/LZMADelphi -Fucontrib/StaticLibs -Fucontrib/osrep -Fucontrib/plzo \
    '-Fucontrib/pja/out/$FPCTARGET/u' '-Focontrib/pja/out/$FPCTARGET/c' \
    -o$v ytool.dpr
  echo "OK: $PWD/$v"
done
