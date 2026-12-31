#!/usr/bin/env bash
# readme-build.sh <empty folder>
#
# Follows README.md's "Building" to the letter in a clean clone of this
# repository's last commit, made in <empty folder>, and checks that the ytool
# that comes out works with the codecs that need each part of the build. The
# regression suite cannot see this: it runs where everything is already built.
# SKIP_APT=1: without the lines that install packages (no root).
# Downloads the codecs' sources: minutes. CI: .github/workflows/readme.yml.
set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
D="${1:?usage: readme-build.sh <empty folder>}"
mkdir -p "$D"; D="$(cd "$D" && pwd)"
[ -z "$(ls -A "$D")" ] || { echo "$D is not empty" >&2; exit 2; }
git clone -q --no-hardlinks "$SRC" "$D/ytool"
cd "$D/ytool"
# the first bash block of the section, as a reader would paste it
awk '/^## /{s=($0=="## Building")} s&&/^```bash/{b=1;next} b&&/^```/{exit} b' README.md > "$D/steps.sh"
[ -s "$D/steps.sh" ] || { echo "README.md has no bash block in its Building section" >&2; exit 1; }
[ "${SKIP_APT:-0}" = 1 ] && sed -i '/^sudo apt/d' "$D/steps.sh"
echo "-- README.md, Building:"; sed 's/^/   /' "$D/steps.sh"
bash -e "$D/steps.sh"
[ -x ytool ] || { echo "the steps of README.md left no ./ytool" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "the build changes files of the repository:" >&2; git status --short >&2; exit 1; }
cp ytool "$D/alone"   # with no library next to it
bad=0
for c in "zlib 20_zlib_streams.bin" "zstd 77_zstd_nocheck.bin" "flac 60_wav_pcm.bin" "wavpack 60_wav_pcm.bin" \
         "pja 71_jpeg_min.bin" "brunsli 71_jpeg_min.bin" "preflate 20_zlib_streams.bin" "fsb 80_fsb.bin" \
         "poa 81_flac_files.bin" "ppa 62_png_photo.bin" "pmpa 72_mp3_min.bin" "zlib -zsp2 20_zlib_streams.bin"; do
  m="${c% *}"; f="tests/golden/inputs/${c##* }"
  "$D/alone" precomp -m$m "$f" "$D/a.ytp" > "$D/log" 2>&1 && "$D/alone" decode "$D/a.ytp" "$D/a.out" >> "$D/log" 2>&1 \
    && cmp -s "$f" "$D/a.out" && grep -E 'Streams: *[1-9]' "$D/log" >/dev/null \
    && echo "   ok: -m$m" || { bad=1; echo "   FAIL: -m$m"; tail -n 5 "$D/log"; }
done
[ $bad = 0 ] && echo "README BUILD: PASS" || { echo "README BUILD: FAIL"; exit 1; }
