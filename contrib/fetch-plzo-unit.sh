#!/usr/bin/env bash
# Vendors plzo's Pascal units (github.com/YadeWira/plzo, MIT): LZO 2.10's
# compressors and decoders rewritten from black-box observation, byte-exact
# with LZO 2.10 (its doc/STABILITY.md). ytool's -mlzo1x/-mlzo1c/-mlzo2a run
# them in its own binary since 0.9.9g, instead of loading LZO (GPL-2.0).
#
#   bash contrib/fetch-plzo-unit.sh
#
# The five units ytool needs (plzo1x, plzo999, plzo1bc, plzo2a, plzodec) and
# the licence, from the pinned commit, copied as they are into contrib/plzo/.
# The result is committed; change PLZO_REF and rerun to move to another one.
set -euo pipefail
cd "$(dirname "$0")"                 # contrib/
PLZO_REF="63c6c67276f154d536c0c53986d716e6a5c6c65e"  # v0.2.1
OUT="$(pwd)/plzo"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
git -C "$TMP" init -q
git -C "$TMP" fetch -q --depth 1 https://github.com/YadeWira/plzo "$PLZO_REF"
git -C "$TMP" checkout -q FETCH_HEAD
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$TMP/LICENSE" "$OUT/"
for u in plzo1x plzo999 plzo1bc plzo2a plzodec; do
  cp "$TMP/pas/$u.pas" "$OUT/"
done
echo "$PLZO_REF" > "$OUT/VERSION"
echo "plzo $PLZO_REF -> contrib/plzo/"
