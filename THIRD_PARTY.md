# Third-party components

`LICENSE` (MIT) covers ytool's own code: xtool by Razor12911 and the work added
in this port. The components below are other people's work. Each keeps its own
author and terms, and nothing in this repository relicenses them.

What each entry says about its terms was read from the component's own files
(its `LICENSE`/`COPYING` or its source headers) on 2026-11-25, not assumed.
"None declared" means exactly that: no licence file and no licence header was
found, and no grant of rights should be read into the silence.

Every package carries this file, `LICENSE` and `LICENSES.txt`, the full text of
each licence. `contrib/collect-licenses.py` makes it from
`contrib/licenses/COMPONENTS`: a component added here needs its line there, and
the build of the packages and the tests stop without it.

## Compiled into the ytool binary

| Component | Where | Author | Terms |
|---|---|---|---|
| lz4 (`lib/`) | built by `contrib/build-native-*.sh` and `build-plugins-*.sh` from github.com/lz4/lz4 (1.11.1; also 1.12.0, 1.10.0 and 1.7.5, `build_lz4_legacy` in `contrib/pin-repo.sh`) | Yann Collet | BSD 2-Clause |
| Zstandard | idem, github.com/facebook/zstd: v1.5.2 objects for ytool's own use; v1.6.0 for `-mzstd`, built in since 0.9.9g with every symbol prefixed `z16_` (`contrib/pin-repo.sh` build_zstd16; until 0.9.9f the shipped `libzstd`) | Facebook, Inc. (now Meta) | BSD 3-Clause (dual GPL-2.0; used under BSD) |
| xxHash | idem, github.com/Cyan4973/xxHash | Yann Collet | BSD 2-Clause |
| lz4.pas | `sources/lz4.pas`, its header calls it LZ4Delphi too | Jose Pascoa, after Yann Collet's lz4 | BSD 2-Clause |
| LZMA SDK | `contrib/LZMADelphi/` | Igor Pavlov | Public domain |
| mORMot (8 units) | `contrib/mORMot/` | Arnaud Bouchez / Synopse | MPL 1.1 / GPL 2.0+ / LGPL 2.1+ tri-licence (per file headers) |
| LZ4Delphi, ZSTD4Delphi, XXHASH4Delphi, LIBC | `contrib/` | YWtheGod (github.com/YWtheGod) | **None declared** (no licence file in the upstream repositories) |
| ParseExpression | `contrib/ParseExpression/` | Egbert van Nes | "Freeware with source" (its `readme.txt`) |
| zlib | `contrib/StaticLibs/`, built by `contrib/build-native-*.sh` from github.com/madler/zlib (1.4, commit 99623ef); since 0.9.9f (no system libz, no zlib1.dll) | Jean-loup Gailly, Mark Adler | zlib licence |
| libdeflate (compressor) | idem, github.com/ebiggers/libdeflate (v1.27; v1.26 in 0.9.9f, same output); since 0.9.9f | Eric Biggers | MIT |
| lzlib | idem, nongnu.org/lzip/lzlib.html (1.16, SHA-256 checked); since 0.9.9f | Antonio Diaz Diaz | BSD 2-Clause |
| fast-lzma2 1.2.2 | `contrib/StaticLibs/flzma2*`, built by `contrib/build-native-*.sh` (`contrib/pin-repo.sh` build_flzma2) from github.com/YadeWira/ultra-fast-lzma2 (its `fast-lzma2/` folder), maintained fork of github.com/conor42/fast-lzma2; every symbol prefixed `yfl2_`; built in since 0.9.9g (until 0.9.9f the shipped `fast-lzma2` library) | Conor McCarthy; fork by YadeWira | BSD 3-Clause (dual GPL-2.0; used under BSD) |
| libFLAC | `contrib/StaticLibs/flac*`, built by `contrib/build-native-*.sh` (`contrib/pin-repo.sh` build_flac) from github.com/xiph/flac (pinned commit), every symbol prefixed `yflac_`; built in since 0.9.9g. The `-plugins` packages load it as a library instead (`libFLAC.so` / `libFLAC_dynamic.dll`, shipped) | Josh Coalson, Xiph.Org Foundation | BSD 3-Clause (Xiph) for libFLAC |
| WavPack | idem (build_wavpack), github.com/dbry/WavPack (pinned commit), prefixed `ywv_`; built in since 0.9.9g, a library in the `-plugins` packages | David Bryant | BSD 3-Clause |
| mingw-w64 runtime (Windows only) | `contrib/WinLibcShim/crt_*` and `crt.*.inc`, taken from mingw-w64's own `libmsvcrt.a`, `libmingwex.a`, `libmingw32.a` and libgcc by `contrib/mingw-closure.py`: the math (exp, log, pow, lround...) and helpers the C code above is linked with, as in the DLLs it replaces | mingw-w64 project | ZPL 2.1 / public domain parts (its COPYING.MinGW-w64-runtime) |
| GCC run-time libraries (Windows only) | libgcc, in `ytool.exe` (with the objects above) and the DLLs; libstdc++, in the preflate and brunsli DLLs (`-static-libgcc -static-libstdc++`). On Linux they are the system's | Free Software Foundation | GPL 3 with the GCC Runtime Library Exception, which allows linking them into any program |
| Free Pascal run-time library | the RTL and packages of the compiler (3.2.4 in the releases), in ytool and ytool-gui | Free Pascal team | LGPL 2.1 with an exception that allows linking it into any program (its COPYING.FPC) |
| PJA 0.9.27 | Built in since 0.9.9g: its units and C objects from github.com/YadeWira/PJA at the release's commit (63b2386), compiled with its own flags by `contrib/build-pja.sh`, through its `pas/pjaembed.pas` (`contrib/pja/PjaBuiltin.pas` only renames). The `-plugins` packages load its released library (`libpja` / `pja.dll`) instead | Yade E. Bravo (YadeWira) | MIT. Its `NOTICE`: the arithmetic-coded JPEG coder follows libjpeg (IJG); JPEG-LS follows CharLS 2.4.2 (BSD 3-Clause) |
| OSREP | `contrib/osrep/`: its embeddable unit 1.3.2 (`contrib/fetch-osrep-unit.sh`); `-ddo` runs it in process since 0.9.9f | YadeWira | MIT (`contrib/osrep/LICENSE`) |

## Plugins (separate libraries, loaded at run time, not linked)

| Component | Source | Author | Terms |
|---|---|---|---|
| zpaq-std (`libzpaqstd`, released binary) | github.com/YadeWira/zpaq-std 2.28.0, downloaded and SHA-256 checked (`contrib/pin-repo.sh` fetch_zpaqstd); the `-zsp` final compressor since 0.9.9g, run in ytool's process (`imports/ZpaqStdLib.pas`). The full build carries its build **without bzip3** inside (`contrib/build-embedded.sh`); ytool-plugins has the normal library next to it. Its LICENSE and THIRD-PARTY-LICENSES (of the build it ships) go in each package as `zpaqstd-*.txt` | YadeWira (zpaq-std); zpaq by Matt Mahoney; zpaqfranz by Franco Corbelli | MIT. Its codecs: MIT, BSD, ISC, Apache 2.0, public domain; the normal library also has **bzip3 under LGPL 3.0** (hence separate, in ytool-plugins only) |
| POA (`libpoa`, released binary) | github.com/YadeWira/POA 0.8.3, downloaded and SHA-256 checked (`contrib/pin-repo.sh` fetch_poa); `-mfsb` since 0.9.9r and `-mpoa` since 0.9.9y (`imports/POADLL.pas`). Carried inside the full build the same way as zpaq-std; next to ytool-plugins as `libpoa.so` / `poa.dll`. Its licences and those of what it carries go in each package as `poa-LICENSES.txt` | Yade E. Bravo (YadeWira) | MIT. It carries PPA and PJA (MIT), libopus (BSD 3-Clause), libdeflate (MIT) and zopfli (Apache 2.0), and follows libtheora and libspeex (BSD 3-Clause) |
| PPA (`libppa`, released binary) | github.com/YadeWira/PPA 0.9.5, downloaded and SHA-256 checked (`contrib/pin-repo.sh` fetch_ppa); `-mppa` since 0.9.9s (`imports/PPADLL.pas`). Carried inside the full build like POA; next to ytool-plugins as `libppa.so` / `ppa.dll`. Its licences and those of what it carries go in each package as `ppa-LICENSES.txt` | Yade E. Bravo (YadeWira) | MIT. It carries PJA (MIT), libdeflate (MIT) and zopfli (Apache 2.0) |
| PMPA (`libpmpa`, released binary) | github.com/YadeWira/PMPA 0.9.6, downloaded and SHA-256 checked (`contrib/pin-repo.sh` fetch_pmpa); `-mpmpa` since 0.9.9v (`imports/PMPADLL.pas`). Carried inside the full build like PPA; next to ytool-plugins as `libpmpa.so` / `pmpa.dll`. Its licences and those of what it carries go in each package as `pmpa-LICENSES.txt` | Yade E. Bravo (YadeWira) | MIT. It carries PJA and PPA (MIT), libdeflate (MIT), zlib-ng (zlib licence) and zopfli (Apache 2.0) |
| preflate | `contrib/preflate/`, github.com/deus-libri/preflate. Since 0.9.9g the full build carries this same library inside the binary, compressed (resource, `contrib/build-embedded.sh`, `common/EmbeddedLib.pas`), and loads it from memory when used | Dirk Steinke | Apache 2.0 (it has no NOTICE file). ytool's changes: `contrib/patch_preflate.py` |
| brunsli | github.com/google/brunsli. Carried inside the full build the same way as preflate (0.9.9g) | Google LLC | MIT |
| Vorbis setup headers | `imports/VorbisSetups.inc`, the list of github.com/HearthSim/python-fsb5 (commit 5acfaed, `fsb5/vorbis_headers.py`), compressed by `contrib/vorbis-setups.py`; for `-mfsb` since 0.9.9au | Simon Pinfold | MIT |
| Brotli | github.com/google/brotli, at the commit brunsli's own build downloads (4508218); linked into the brunsli library | The Brotli Authors | MIT |
| plzo (LZO 2.10 rewritten) | github.com/YadeWira/plzo, v0.3.1 (commit 56cc855), its Pascal units vendored in `contrib/plzo/` (`contrib/fetch-plzo-unit.sh`); built into ytool since 0.9.9g for `-mlzo1x`, `-mlzo1c`, `-mlzo2a` (`imports/LZODLL.pas`). Written from black-box observation of LZO 2.10, byte-exact with it for every function ytool calls | YadeWira (plzo) | MIT |

LZO itself (oberhumer.com, lzo-2.10, by Markus F.X.J. Oberhumer, **GPL 2.0**) is **not shipped since
0.9.9g**, plzo replaces it; 0.9.9f and earlier shipped its library next to ytool. `-lzo<library>` still
loads a user's own LZO library instead of plzo.

## In ytool-gui

| Component | Where | Author | Terms |
|---|---|---|---|
| Ubuntu Mono (Regular, Bold) | `gui/fonts/`, from github.com/google/fonts (`ufl/ubuntumono`); carried inside ytool-gui (`gui/ytool-gui-fonts.res`) and loaded for its own process only, nothing is installed | Canonical Ltd. (Dalton Maag) | Ubuntu Font Licence 1.0 (`gui/fonts/UFL.txt`), which allows bundling and embedding |
| Lazarus LCL and LazUtils | the window's library, compiled into ytool-gui (`contrib/build-gui.sh`, `contrib/winbuild-gui.ps1`); on Linux it uses the system's GTK2 | Lazarus team | LGPL 2.0 with an exception that allows linking it into any program (its COPYING.modifiedLGPL) |

## Not included: SREP

`-dd<N>` (external dedup) runs **SREP 3.93a beta** by Bulat Ziganshin as a
separate program. Its sources say "Copyright (C) 2009-2014 Bulat Ziganshin. All
rights reserved." and offer a commercial licence; no licence grants
redistribution or modification. So this repository does not contain SREP's
source or binaries (it did until 2026-11-25). Personal builds are kept, with
that notice, in [YadeWira/srep-builds](https://github.com/YadeWira/srep-builds).
ytool builds and runs without it.
