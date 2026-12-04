#!/bin/bash
# build-gui.sh [out]   Linux: ytool-gui (Lazarus LCL, GTK2) into the repo root
# (or <out>), next to ytool. Needs Lazarus (lazarus-ide / lcl units: Debian's
# "lazarus" package). The Windows build is contrib/winbuild-gui.ps1.
#
# gui/ytool-gui-win.res (the Windows manifest: themed controls, DPI) is made
# here from gui/ytool-gui.manifest with fpcres, and kept in the repo.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(cd "${1:-.}" && pwd)"   # absolute: FPC takes a relative -o from the source's folder
LAZ="${LAZARUS_DIR:-$(ls -d /usr/lib/lazarus/* 2>/dev/null | sort -V | tail -1)}"
[ -d "$LAZ/lcl/units" ] || { echo "no Lazarus LCL found (LAZARUS_DIR=<lazarus dir>)" >&2; exit 1; }
T=x86_64-linux
( cd gui && fpcres ytool-gui.rc -o ytool-gui-win.res -of res >/dev/null \
    && fpcres ytool-gui-fonts.rc -o ytool-gui-fonts.res -of res >/dev/null )
mkdir -p .fpcout-gui
fpc -Mobjfpc -Sh -O2 -Fu"$LAZ/lcl/units/$T" -Fu"$LAZ/lcl/units/$T/gtk2" \
  -Fu"$LAZ/components/lazutils/lib/$T" -Fu"$LAZ/packager/units/$T" -dLCL -dLCLgtk2 \
  -FU.fpcout-gui -o"$OUT/ytool-gui" gui/ytoolgui.lpr > .fpcout-gui/fpc.log 2>&1 \
  || { grep -E 'Error|Fatal' .fpcout-gui/fpc.log >&2; exit 1; }
echo "OK: $OUT/ytool-gui"
