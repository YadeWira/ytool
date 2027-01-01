# ytool

Open-source recreation of **xtool**, the data precompressor by [Razor12911](https://github.com/Razor12911),
in Free Pascal, for **Linux and Windows** (x64 and x86).

A precompressor finds the compressed streams inside a file (deflate, JPEG, zstd, lz4…), unpacks them, and
stores them in a form a general compressor handles better. `decode` rebuilds the original **byte for byte**:
`decode(precomp(x)) == x` is the one rule nothing may break, so a stream ytool cannot rebuild exactly is
stored as it is.

xtool's source stopped at 0.7.9 (MIT). ytool starts from there and recreates the published changelog up to
**0.9.9** with open-source libraries. Details: [wiki](https://github.com/YadeWira/ytool/wiki).

## Download

Linux x64, Linux x86, Windows x64 and Windows x86 builds, with every codec library included, are on the
[Releases](https://github.com/YadeWira/ytool/releases) page.

## Usage

```bash
ytool precomp -mzlib+zstd+pja input output.ytp   # find and unpack streams
ytool decode output.ytp restored                 # the original, byte for byte
ytool analyze input                              # which options to use for it
```

Other commands: `generate` (a database of known streams), `find`, `extract`, `erase` and `replace`
(files inside a bigger one), `execute` (a program on chunks of a file, in parallel); `ytool` lists them.

**`analyze`** tries each codec on the input (a file or a folder; over 64 MB it
reads all of it to see where each kind of data is, and tries the codecs on samples of each kind)
and compares what is left after the final stage. Then it measures three combinations and checks that each
decodes back byte for byte: **fast** (the quick codecs and `-l6`), **balanced** (the best codec of each
kind, `-dd` if it helps, and `-l9`: the one it recommends) and **max** (all of them, slow ones
too, `-osrep`, and `-l10`). On the last two it then tries `-d`, `-c64mb` (up to 64 MB) and other final stages
(`-zsp:ma:lzma:9`, `-zsp46`...), and uses what leaves less. With `-install:2m` it recommends the smallest it finds that
decodes within that time, estimated for the PC it runs on. It adds `-c` when there are streams or files (WAV, zstd...) longer than the 16 MB `precomp`
reads at a time, and `-osrep` when there are repeats more than 64 MB apart. It prints the command, size, time and decode time of each, and
writes nothing. Where the codecs unpack a lot (a tenth of the input or more), it also runs the best ones on the whole input,
with `-osrep`, and goes by that: 15 minutes at most, with free disk space for it in the temporary folder (`TMP` or `TMPDIR`).
`-full` measures the whole input instead of samples.

Common options: `-m<codecs>` (joined with `+`), `-t#` threads, `-l#` final LZMA2 compression or
`-zsp#` final zpaq-std compression (or one of its 28 algorithms: `-zsp:ma:zstd:19`), `-chunk<size>`
output in parts (`-chunk4gb`), `-dd` deduplication, `-v` verbose. `ytool help precomp` (or `ytool precomp -h`) lists them all, by group,
with the codecs whose library was found; the
[CLI reference](https://github.com/YadeWira/ytool/wiki/CLI-Reference) explains each.

**Same input, same `.ytp`?** Byte for byte only with `-t1`. With several threads the `.ytp` can differ
between runs in a few bytes: zlib streams are rebuilt by trying levels, each thread tries first the
level that worked last for it, and a small stream that several levels rebuild exactly keeps whichever
was tried first. Every such `.ytp` decodes to the same original; only a comparison by hash tells
them apart. (With `-zsp`, the difference carries into the compressed result.)

**ytool-gui**, next to `ytool` in the Windows and Linux x64 packages, is a window over it: pack, unpack, analyze and the
tools, with a control for every `precomp` option and the command line it runs shown below. It runs
the `ytool` next to it, so it does exactly what the command line does. See [gui/README.md](gui/README.md).

**Folders**: `ytool precomp -mzlib folder folder.ytp` stores the whole tree (empty folders too) and
`ytool decode folder.ytp folder` rebuilds it. Links to a folder above, broken links, fifos and devices
are skipped with a warning; a file that gets shorter while ytool reads it
is an error, not a wrong `.ytp`; do not change the folder while ytool runs.

**Plugins**: ytool reads plugins from its folder (or `-bd<dir>`): stream `.ini` files, program
codecs in `ytool.ini`, and libraries (`.dll` on Windows, `.so` on Linux). How to write one, with a
C header and examples: [contrib/plugin-sdk](contrib/plugin-sdk/README.md). `ytool plugin-test
<plugin> <sample>` checks that a plugin gives the sample back byte for byte.

**From an installer** (0.9.9ag): `ytool info x.ytp` prints the unpacked size and more as `name=value`
lines, `decode -bar` reports bytes, and on Windows `-cancel:<name>` lets another program stop a run
cleanly (on Linux, send SIGTERM). An
Inno Setup example is in the [wiki](https://github.com/YadeWira/ytool/wiki/Inno-Setup).

**Stopping a run**: Ctrl+C (or SIGTERM, or Cancel in ytool-gui) stops it cleanly: the programs it
started (srep, OSREP, plugins) stop, and its temporary files and the unfinished output are deleted;
the exit code is 130. Temporary files are named `ytool_<pid>_...` and go next to the output (else the
current folder, else the system's temporary folder); a run that was killed outright leaves them, and
the next run there deletes them.

On a terminal, precomp and decode show one progress line (bar, speed, time left, streams) and then a
summary. Redirected to a file or a pipe they print only the summary, as plain text; `-bar` prints
`PROGRESS done total` lines for programs, and decode also `BYTES written total read total`. Colours follow `NO_COLOR`, and `-nocolor` turns them off for any command; before Windows 10 there are none.

## Codecs

| Streams | `-m` | Library |
|---|---|---|
| deflate (zlib, raw) | `zlib`, `libdeflate`, `preflate` | zlib 1.4, [libdeflate](https://github.com/ebiggers/libdeflate) 1.27, preflate |
| PNG | `png` | zlib + preflate (with `-d1` and `-mzlib` or `-mpreflate`) |
| PNG, APNG, MNG, JNG | `ppa` | [PPA](https://github.com/YadeWira/PPA) 0.9.5 (inside the full build, next to ytool-plugins): models the pixels, half the size of `-mpng`; slow, about 0.8 MB/s a thread; `-mppa:l1` to `l5` |
| JPEG, JPEG-LS, JPEG 2000 | `pja` | [PJA](https://github.com/YadeWira/PJA) 0.9.27 |
| JPEG | `brunsli` | brunsli |
| LZ4 frames / raw blocks | `lz4f` / `lz4`, `lz4hc` | lz4 1.11.1, then 1.12.0 (since 0.9.9ar: levels 9-10 of `lz4hc` and `lz4f`), 1.10.0 (since 0.9.9ap its lz4hc too, which Unity 2022 uses) and 1.7.5's lz4hc for data other versions wrote (raw blocks need their size: `-mlz4:s64kb`) |
| Unity asset bundles (UnityFS) | `unity` | the lz4/lz4hc blocks, found by the bundle's table (lzma blocks are left as they are) |
| Zstandard | `zstd` | zstd 1.6.0 |
| LZO | `lzo1x`, `lzo1c`, `lzo2a` | [plzo](https://github.com/YadeWira/plzo) (MIT, built in; byte-exact with LZO 2.10); `lzo1x` rebuilds what `lzo1x_1` (also `_1_11`, `_1_12`, `_1_15`; 0.9.9ao) and `lzo1x_999` write, the other two only their `999` |
| raw LZMA | `lzma` | LZMA SDK 26.07 |
| lzip (`.lz`, plzip, tarlz) | `lzip` | [lzlib](https://www.nongnu.org/lzip/lzlib.html) 1.16 (rebuilds lzip 1.22-1.26) |
| WAV | `flac`, `wavpack` | libFLAC 1.5, WavPack 5.9 |
| MPEG audio (MP3, MP2, MP1), with their tags and covers | `pmpa` | [PMPA](https://github.com/YadeWira/PMPA) 0.9.6 (inside the full build, next to ytool-plugins): about 17% smaller, the size of the `pmpa` program alone; about 0.5 MB/s a thread compressing, 1 MB/s decoding |
| FMOD sound banks (FSB5: Vorbis; IMA ADPCM since 0.9.9ao; PCM, the sound of a WAV, since 0.9.9ap; short Vorbis sounds together, and 117 more kinds of Vorbis setup header, since 0.9.9au) | `fsb` | PCM through libFLAC, fast; the others through [POA](https://github.com/YadeWira/POA) 0.8.3 (inside the full build, next to ytool-plugins); slow: about 300 KB/s a core compressing and 600 KB/s decoding |
| `.flac` and Ogg files (`.ogg`, `.opus`, `.spx`, `.ogv`; Ogg since 0.9.9ao), with their tags and covers | `poa` | POA 0.8.3: `.flac` about 9% smaller (24 real files, POA's figures), Ogg Vorbis 10 to 27% at normal quality; slow. A file longer than what ytool has read (16 to 32 MB with the default `-c16mb`) is taken up to there: give a larger `-c` |
| Oodle | `kraken`, `mermaid`, … | proprietary: bring your own, next to ytool (`oo2core_9_win64.dll` on Windows, `liboo2corelinux64.so.9` or `liboo2core.so.9` on Linux x64) or with `-oodle<path>` |
| duplicates | `-dd` | in memory; `-srep[:m#:…]` uses srep, not included ¹; `-osrep[:m#:…]` uses OSREP, included ² |
| final stage | `-l#` | fast-lzma2 1.2.2 ([ultra-fast-lzma2](https://github.com/YadeWira/ultra-fast-lzma2)) |
| final stage | `-zsp#` | [zpaq-std](https://github.com/YadeWira/zpaq-std) 2.28.2 (`libzpaqstd`; inside the full build without bzip3, next to ytool-plugins the normal one), levels 0-5 |

### Coming soon: the new pack family

[PJA](https://github.com/YadeWira/PJA), [POA](https://github.com/YadeWira/POA) (`-mfsb`, `-mpoa`), [PPA](https://github.com/YadeWira/PPA) (`-mppa`) and [PMPA](https://github.com/YadeWira/PMPA) (`-mpmpa`) are the first of a family of recompressors with the same rule (the
original comes back byte for byte, and nothing is written unless it verified). The others join ytool as
each one reaches a stable release:

| | Streams | Successor of |
|---|---|---|
| [PRA](https://github.com/YadeWira/PRA) | raster images (PNM, BMP, TIFF, PSD, HDR…) | packPNM |
| [PAIA](https://github.com/YadeWira/PAIA) | animated images (GIF, WebP, FLI/FLC, ANI…) | — |
| [PDA](https://github.com/YadeWira/PDA) | documents (PDF, Office, OpenDocument, EPUB, CHM…) | — |
| [PEA](https://github.com/YadeWira/PEA) | executables (x86 and x64 code) | — |

packJPG, packPNG and packMP3 were retired in 0.9.9a in favour of this family (PMPA succeeds packMP3 and packMP2).

¹ SREP's sources are "All rights reserved", so ytool does not ship it. Put `srep64`/`srep.exe` next to
ytool to use `-srep` ([personal builds](https://github.com/YadeWira/srep-builds), 3.94 or later:
3.93a can write archives that do not decompress, and ytool warns about it), or its library,
`libsrep.so`/`srep.dll` (3.97 or later), which runs srep inside ytool and is used first when both are
there; the archives are the same either way. Without either, ytool says so and uses `-dd`. If srep fails,
precomp and decode fail with srep's own message.

² **`-osrep`**: [OSREP](https://github.com/YadeWira/omega-srep) (MIT) as the deduplicator, its
method and parameters after `:` (`-osrep:m3:l64`, `-osrep:align=1`). Likewise `-srep:m5:l64` for srep
(method 3 when none is given). Since 0.9.9j; the older spelling still works: `-dd1`…`-dd5` = `-srep:m1`…`m5`,
`-ddo` = `-osrep`, with the parameters in `-sp<params>` / `-osp<params>`. Given next to `-srep`/`-osrep`,
the older options are ignored with a warning. OSREP 1.3.2
is built into ytool (nothing to put next to it). Its formats are frozen, so `.ytp` files made with them
keep decoding. The default is `-m6`; measured on 870 MB, it gives the size of srep's `-dd5`, with a slower
encode. `-osrep:m7` (0.9.9aj) also finds data that is almost the same, such as two versions of a program, and
stores the difference; its `.ytp` files need 0.9.9ai or later to decode. It is meant to be used with a final
compressor (`-l`, `-zsp`): without one, data full of tiny differences can take more than with `-m6`.
`-osrep:max-distance=64` (0.9.9ak; MB, or with `kb`/`mb`/`gb`; `m6` and `m7`) takes no repeat from further back
than that: decode needs less memory, and the repeats further away are lost.

## Differences from xtool 0.9.9

- **Own container format.** ytool's files are not xtool's and the two do not read each other's.
- **Missing:** the `ogg`, `bink` and `wwise` scanners, `gdeflate`,
  `-cfgoodle`, and the brute mode (`-b`) for Oodle. `-cfgzlib:st<n>` (the deflate strategy), `-cfgzstd`
  (all 13 of 0.9.9's keys), `-cfglz4` (acceleration, block size, favorDecSpeed…), `-b` for lz4, lz4f and
  zstd (the same candidates and lines as 0.9.9, minutes faster), and zipcrypto are there. How 0.9.9's `-b` and `-cfg` work, read from its binary:
  [xtool 0.9.9 brute and cfg](https://github.com/YadeWira/ytool/wiki/xtool-0.9.9-brute-and-cfg).
- **Prefetch** is `-p#` (0.9.9 renamed it `-pf#`).
- **`-rA=B`** works as in 0.9.9 (streams A detects are processed with B instead). A `-r<codec>` with no
  `=` does nothing in 0.9.9; in ytool it is a codec to retry failed streams with. Reassigning to `zlib`
  searches levels, where 0.9.9 loses every such stream.
- 0.9.9 loads several versions of a library at once; ytool loads one per library.

The flag-by-flag comparison, measured against the 0.9.9 binary:
[CLI reference](https://github.com/YadeWira/ytool/wiki/CLI-Reference); the longer notes that used to be in
this README: [Project Notes](https://github.com/YadeWira/ytool/wiki/Project-Notes).

## Building

Linux x86-64, from a clean clone. The first line installs what is needed on Debian and Ubuntu (their FPC,
3.2.2, works; the releases are built with 3.2.4):

```bash
sudo apt install fpc gcc g++ make cmake git curl unzip python3 zstd p7zip-full
bash contrib/build-linux.sh
```

It downloads the sources of the codecs, each at a pinned version, compiles them and leaves `./ytool`. If a
program is missing it says which. `bash contrib/build-linux.sh ytool-plugins` builds the variant that loads its
codecs from the libraries next to it.

Linux x86: `contrib/build-linux-x86.sh`, on an x86-64 host with FPC 3.2.4 for i386-linux and
gcc-multilib (the script says what it needs).

Windows: the C objects and DLLs are cross-compiled from Linux (`build-native-windows*.sh`,
`build-plugins-windows*.sh`), and `ytool.exe` with FPC's Windows compiler under Wine
(`contrib/winbuild-wine.sh`) or on Windows (`contrib/winbuild.ps1`, `winbuild-x86.ps1`). Every dependency is pinned and the pin is checked. Details:
[Installation and Building](https://github.com/YadeWira/ytool/wiki/Installation-and-Building).

## Testing

```bash
tests/regression.sh            # builds, generates a corpus, checks every round-trip
NO_BUILD=1 tests/regression.sh
```

Every case must come back byte for byte, and every codec must actually process streams: a codec that
silently stores everything as it is still round-trips, so the suite counts what each one processed.

## License

MIT (`LICENSE`): © 2016-2023 Razor12911, © 2026 Yade E. Bravo (YadeWira). Third-party components keep their
own terms: [`THIRD_PARTY.md`](THIRD_PARTY.md); every package carries their texts, in `LICENSES.txt`.

ytool is an independent continuation, not affiliated with or endorsed by xtool's author.
