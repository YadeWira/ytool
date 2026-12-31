#!/usr/bin/env bash
# Makes the reference .ytp files of one PUBLISHED ytool release.
#
#   tests/golden/make.sh <version> <dir with that release's ytool> <corpus dir> [cases]
# [cases]: only those, a grep -E pattern of their names ("fsb|poa").
#
# <dir> is the unpacked release package (ytool-linux-x64/ from the GitHub release,
# not a rebuild: the point is what that version really wrote). <corpus dir> is what
# tests/gen_corpus.py writes. Output: tests/golden/<version>/<case>.ytp, and the
# originals in tests/golden/inputs/ (copied once; the corpus depends on the Python,
# Pillow and lz4 of the machine that makes it, so the originals are kept, not rebuilt).
#
# tests/regression.sh decodes every tests/golden/*/*.ytp with the ytool under test
# and compares it with its original: a release must keep decoding what earlier
# releases wrote (docs/ROADMAP-2.0.0.md, point 4). A case a version cannot make
# (a codec it did not have yet) is skipped and said so.
#
# The input of a case can also be made/<name>, a folder or a big file that
# gen_inputs.py builds from inputs/ here and in the suite, and @SDK@ in its options
# is a folder with the library plugin of contrib/plugin-sdk, built with gcc.
# A case is kept only if the release decodes it with -t1, with -t4 and from a pipe.
# If <dir> has ytool.exe and no ytool, it is run with Wine (no display needed; use a
# WINEPREFIX of your own) and <version> should say so: 0.9.9as-windows.
# Making only some [cases] keeps the other lines of the MANIFEST.
set -u
VER="$1"; DIR="$(cd "$2" && pwd)"; BIN="$DIR/ytool"; CORPUS="$(cd "$3" && pwd)"; WINE=""
[ -x "$BIN" ] || { [ -f "$BIN.exe" ] && command -v wine >/dev/null && BIN="$BIN.exe" && WINE=wine && export WINEDEBUG=-all; }
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/$VER"; IN="$HERE/inputs"
mkdir -p "$OUT" "$IN"
[ -f "$BIN" ] || { echo "no ytool at $BIN"; exit 2; }

# case name | input file | options
CASES='
empty|01_empty.bin|-mzlib
tiny_literal|03_tiny_text.bin|
zlib_nol|22_raw_deflate.bin|-mzlib
zlib_l3|20_zlib_streams.bin|-mzlib -l3
preflate_l3|20_zlib_streams.bin|-mpreflate -l3
zlib_many_t4_l3|21_zlib_many.bin|-mzlib -t4 -l3
raw_deflate_l3|22_raw_deflate.bin|-mzlib -l3
dedup_l3|23_dup_streams.bin|-mzlib -dd -l3
dedup_osrep_l3|23_dup_streams.bin|-mzlib -ddo -l3
mixed_l3|24_zlib_mixed.bin|-mzlib -l3
libdeflate_l3|25_libdeflate.bin|-mlibdeflate -l3
lzip_l3|26_lzip.bin|-mlzip -l3
png_l3|61_png_min.bin|-mpng -l3
lzma_l3|63_lzma_alone.bin|-mlzma -l3
pja_j2k_l3|64_jpeg2000.bin|-mpja -l3
pja_jpeg_l3|71_jpeg_min.bin|-mpja -l3
brunsli_l3|71_jpeg_min.bin|-mbrunsli -l3
flac_l3|60_wav_pcm.bin|-mflac -l3
wavpack_l3|60_wav_pcm.bin|-mwavpack -l3
lz4f_l3|70_lz4f.bin|-mlz4f -l3
lz4f_64k_l3|74_lz4f_64k.bin|-mlz4f -l3
lz4f_fast_l3|75_lz4f_fast.bin|-mlz4f -l3
zstd_l3|77_zstd_nocheck.bin|-mzstd -l3
lzo1x_l3|50_lzo1x.bin|-mlzo1x -l3
lzo2a_l3|50_lzo1x.bin|-mlzo2a -l3
unity_l3|78_unity_v7.bin|-munity -l3
unity_end_l3|79_unity_end.bin|-munity -l3
ppa_l3|62_png_photo.bin|-mppa -l3
pmpa_l3|72_mp3_min.bin|-mpmpa -l3
fsb_l3|80_fsb.bin|-mfsb -l3
poa_l3|81_flac_files.bin|-mpoa -l3
unity_112_l3|86_unity_112.bin|-munity -l3
lz4f_112_l3|87_lz4f_112.bin|-mlz4f -l3
lz4f_other_l3|88_lz4f_other.bin|-mlz4f -l3
folder_l3|made/tree|-mzlib+png -l3
folder_d1_osrep_zsp|made/tree|-mzlib+png -d1 -osrep -zsp2
depth1_l3|90_nested.bin|-mzlib -d1 -l3
zsp2|90_nested.bin|-mzlib -zsp2
zsp_ma_zstd|90_nested.bin|-mzlib -zsp:ma:zstd:19
zsp_ma_lzma|90_nested.bin|-mzlib -zsp:ma:lzma:5
osrep_m3_l3|92_near_dups.bin|-mzlib -osrep:m3 -l3
osrep_m6_l3|92_near_dups.bin|-mzlib -osrep:m6 -l3
osrep_m7_l3|92_near_dups.bin|-mzlib -osrep:m7 -l3
blocks_l3|made/blocks.bin|-mzlib+png -c4mb -t1 -l3
blocks_d1_osrep_zsp|made/blocks.bin|-mzlib+png -c4mb -t1 -d1 -osrep -zsp2
blocks_db_l3|21_zlib_many.bin|-mzlib -db4kb -t1 -l3
plugin_l3|91_xorblk.bin|-bd@SDK@ -mxorblk -l3
'
made=0; skipped=0
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
: > "$W/manifest"
for f in 90_nested.bin 91_xorblk.bin 92_near_dups.bin; do
  [ -f "$IN/$f" ] && continue
  mkdir -p "$W/new"; [ -f "$W/new/$f" ] || python3 "$HERE/gen_inputs.py" corpus "$W/new" || exit 2
  cp "$W/new/$f" "$IN/$f"
done
{ [ -f "$IN/22_raw_deflate.bin" ] || cp "$CORPUS/22_raw_deflate.bin" "$IN/"; } &&
{ [ -f "$IN/61_png_min.bin" ] || cp "$CORPUS/61_png_min.bin" "$IN/"; } &&
python3 "$HERE/gen_inputs.py" made "$IN" "$W" || exit 2
SDK=""
if [ -z "$WINE" ]; then
  m=""; file -L "$BIN" | grep -q "32-bit" && m=-m32
  mkdir "$W/sdk" && gcc $m -O2 -shared -fPIC -o "$W/sdk/xorblk.so" "$HERE/../../contrib/plugin-sdk/example/xorblk.c" 2>/dev/null && SDK="$W/sdk"
fi

run() { $WINE "$BIN" "$@"; }
# same <original> <decoded>: a file, or a folder with its empty folders
same() { if [ -d "$1" ]; then diff -r "$1" "$2" >/dev/null 2>&1; else cmp -s "$1" "$2"; fi; }

while IFS='|' read -r name file opts; do
  [ -n "$name" ] || continue
  [ -z "${4:-}" ] || grep -qE "^($4)" <<< "$name" || continue
  case "$file" in
    made/*) src="$W/$file" ;;
    9[0-2]_*) src="$IN/$file" ;;
    *)
      src="$CORPUS/$file"
      [ -f "$src" ] || { echo "   skip $name: $file not in the corpus"; skipped=$((skipped+1)); continue; }
      [ -f "$IN/$file" ] || cp "$src" "$IN/$file"
      cmp -s "$src" "$IN/$file" || { echo "   skip $name: $file differs from inputs/$file"; skipped=$((skipped+1)); continue; }
      src="$IN/$file" ;;
  esac
  ropts="$opts"; bd=""
  case "$opts" in *@SDK@*)
    [ -n "$SDK" ] || { echo "   skip $name: no plugin for this ytool"; skipped=$((skipped+1)); continue; }
    ropts="${opts//@SDK@/$SDK}"; bd="-bd$SDK" ;;
  esac
  rm -rf "$W/o.ytp" "$W/o.out"
  # shellcheck disable=SC2086
  ( cd "$W" && run precomp $ropts "$src" o.ytp > log 2>&1 < /dev/null ) || { echo "   skip $name: $VER cannot ($(tail -1 "$W/log"))"; skipped=$((skipped+1)); continue; }
  # the release itself has to decode it, or it is not a reference
  bad=""
  for how in -t1 -t4 pipe; do
    rm -rf "$W/o.out"
    # shellcheck disable=SC2086
    if [ $how = pipe ]; then ( cd "$W" && run decode $bd - o.out < o.ytp > /dev/null 2>&1 )
    else ( cd "$W" && run decode $bd $how o.ytp o.out > /dev/null 2>&1 < /dev/null ); fi && same "$src" "$W/o.out" || bad="$bad $how"
  done
  [ -z "$bad" ] || { echo "   skip $name: $VER does not decode its own file ($bad )"; skipped=$((skipped+1)); continue; }
  # a codec the release lacked processes nothing: say it (the file is still kept,
  # it is a valid file of that version)
  st=$(tr '\r' '\n' < "$W/log" | grep -oE "Streams: [0-9]+ / [0-9]+" | tail -1)
  cp "$W/o.ytp" "$OUT/$name.ytp"
  echo "$name|$file|$opts|$st" >> "$W/manifest"
  made=$((made+1))
done <<< "$CASES"
# the lines of the cases not made now stay
[ -f "$OUT/MANIFEST" ] && awk -F'|' 'NR==FNR { n[$1]; next } !($1 in n)' "$W/manifest" "$OUT/MANIFEST" > "$W/kept"
cat "$W/manifest" "$W/kept" 2>/dev/null | LC_ALL=C sort > "$W/all" && cp "$W/all" "$OUT/MANIFEST"
echo "$VER: $made files, $skipped skipped -> $OUT"
