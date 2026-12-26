#!/usr/bin/env bash
# Vendors OSREP's embeddable unit (github.com/YadeWira/omega-srep, MIT) into
# contrib/osrep/: ytool links OSREP into its own binary (-ddo runs it in
# process, docs/ROADMAP-2.0.0.md point 3) instead of starting the osrep program.
#
#   bash contrib/fetch-osrep-unit.sh
#
# The release's osrep-unit-<ver>.tar.gz, checked against the SHA-256 of that
# release's SHA256SUMS. Since 0.0.22 its units pick the objects of the target
# they are compiled for (obj/osrep_X-<target>.o), so units and objects are
# copied as they are into one folder: one -Fucontrib/osrep serves every build.
# The result is committed; rerun this to move to another release.
set -euo pipefail
cd "$(dirname "$0")"                 # contrib/
OSREP_UNIT_VER="1.3.0"
OSREP_UNIT_SHA256="a5f00ddb609f5f2c326d5e75ac40f860b883f0341eb25e9d9aacdaa98b43245a"
OUT="$(pwd)/osrep"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
TGZ="$TMP/osrep-unit.tar.gz"
curl -sfL -o "$TGZ" \
  "https://github.com/YadeWira/omega-srep/releases/download/osrep-v$OSREP_UNIT_VER/osrep-unit-$OSREP_UNIT_VER.tar.gz"
echo "$OSREP_UNIT_SHA256  $TGZ" | sha256sum -c --status \
  || { echo "osrep-unit: download failed or SHA-256 differs" >&2; exit 1; }
tar xzf "$TGZ" -C "$TMP"
SRC="$TMP/osrep-unit-$OSREP_UNIT_VER"
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$SRC/LICENSE" "$SRC/VERSION" "$OUT/"
cp "$SRC"/obj/*.o "$SRC"/src/pascal/*.pas "$OUT/"
echo "OK: OSREP $OSREP_UNIT_VER unit in $OUT"
