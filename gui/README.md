# ytool-gui

A window over `ytool` (0.9.9am). It runs the `ytool` next to it as a separate
process, so it does exactly what the command line does, a job can be
cancelled, and the window never freezes.

Every control in a row has the same height (fields, buttons, numbers,
choices, check boxes), fields and choices fill the column to the same right
edge, and the labels share one column per section.

Black theme with a coral red accent, in Ubuntu Mono (carried inside the
program, see THIRD_PARTY.md). Buttons, check boxes, tabs and number fields
are drawn by ytool-gui itself (`gui/GuiTheme.pas`), so they look the same on
Windows and Linux; text fields and scroll bars are darkened per platform
(GTK2 style; Windows 10 dark control themes and title bar; on Windows 7 they
stay light).

- **Pack**: a file or folder in, a `.ytp` out, and three columns:
  - Codecs, grouped by the kind of data they handle, plus a field for more
    (`kraken`, plugins). "Detect for this input" runs `ytool analyze` and
    ticks what it recommends.
  - The result: final compression (fast-lzma2 with level, `x`, dictionary
    and overlap; zpaq-std by level and block, or one of its algorithms with
    `:ma`; or a program, `-e`), repeated data (`-dd`, srep `-dd1..5` with
    `-sp` and `-seed`, OSREP `-ddo` with `-osp`; `-dm`, `-f`), `-chunk`, and
    memory and blocks (`-lm`, `-c`, `-p`, `-db`).
  - Advanced: `-t`, `-d`, `-T`, `-df`, `-r`, `-x`, `-X`, `-cfg`, `-o`,
    `-pa`, `-v`, and any other option.
  The columns scroll when the window is too low for them.
- **Unpack**: a `.ytp` in, the original out (never suggested over an
  existing file), and decode's options (`-t`, `-T`, `-dm`, `-p`, `-sp`, `-e`,
  `-v`).
- **Analyze**: the full `ytool analyze` report. "Decode within" (90s, 2m, 1h) asks for the smallest that decodes in that time (`-install`).
- **Tools**: find, extract, erase, replace, and put erased files back
  (`decode` with a map), each with a plain description and only the fields
  it needs. Erase, replace and put back change the file itself: by default
  they work on a copy ("name (modified).ext") and leave the original alone.

In English, Spanish, Portuguese and Russian (`gui/GuiLang.pas`): the
system's language at first, then the one chosen at the top right (EN ES PT
RU), kept in
`ytool-gui/ytool-gui.cfg` in the user's config folder (`%LOCALAPPDATA%` on
Windows, `~/.config` on Linux). Changing it keeps what was filled in. What
ytool itself prints (the log, analyze's report) stays in English.

The command each page would run is always shown at the bottom, and Copy puts
it on the clipboard. Drop a file on the window to pick it (a `.ytp` goes to
Unpack). Cancel asks ytool to stop as Ctrl+C does: it stops the programs it started and deletes its temporary files and the half-written output (if it has not stopped after 15 seconds, it is killed).

Build: `contrib/build-gui.sh` (Linux, GTK2, needs Lazarus), and on Windows
`contrib\winbuild-gui.ps1` (x64 and x86). The window is built in code
(`gui/GuiMain.pas`, no `.lfm`). `gui/ytool-gui-fonts.res` (the font) and
`gui/ytool-gui-win.res` are made from their `.rc` by `build-gui.sh` with
fpcres and kept in the repository for the Windows build.
