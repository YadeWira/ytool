# ytool-gui

A window over `ytool` (0.9.9g). It runs the `ytool` next to it as a separate
process, so it does exactly what the command line does, a job can be
cancelled, and the window never freezes.

- **Pack**: a file or folder in, a `.ytp` out. "Detect for this file" runs
  `ytool analyze` and ticks the codecs it recommends. Codecs are grouped by
  the kind of data they handle. Two plain choices (compress the result,
  repeated data); threads, depth and raw options under "Advanced options".
- **Unpack**: a `.ytp` in, the original out (never suggested over an
  existing file).
- **Analyze**: the full `ytool analyze` report.

The command each page would run is always shown at the bottom, and Copy puts
it on the clipboard. Drop a file on the window to pick it (a `.ytp` goes to
Unpack). Cancel stops ytool and removes the half-written output.

Build: `contrib/build-gui.sh` (Linux, GTK2, needs Lazarus), and on Windows
`contrib\winbuild-gui.ps1` (x64 and x86). The window is built in code
(`gui/GuiMain.pas`, no `.lfm`).
