# Writing a ytool plugin

A plugin teaches ytool a stream it does not know: a game's own container, a
compressor ytool has no codec for. There are three kinds; pick the simplest
that does the job.

| Kind | What you write | When |
|---|---|---|
| **Stream INI** (`name.ini`) | a few lines that describe the container: signature, where the sizes are | the data inside uses a codec ytool or a program already has |
| **Program codec** (`ytool.ini`) | a section that says how to run a program that compresses and decompresses | you have a command-line compressor |
| **Library** (`name.dll` / `name.so`) | C (or any language with a C ABI) against [`ytool_plugin.h`](ytool_plugin.h) | you need to find streams yourself, or want it fast |

Plugins go next to ytool, or in the folder given with `-bd<dir>`. A plugin's
codec name is its file name (a library can give its own names), and it is used
when that name is in `-m`: `ytool precomp -mxorblk in out`.

**Test it before you use it:**

```
ytool plugin-test ./xorblk.so sample.bin     # or a .dll, or a .ini
```

It says what the plugin exports and its codec names, runs precomp and decode
with it on the sample with 1 thread and with 4, and says how many streams it
found and took and whether decode gives the sample back byte for byte (exit 0)
or not (exit 1, with ytool's messages).

A `.ytp` made with a plugin needs the same plugin to decode. ytool checks every
restored stream against a hash of the original, so a wrong plugin gives an
error at decode, never wrong data.

## Library plugins

See [`example/xorblk.c`](example/xorblk.c) (about 100 lines): a made-up
format, `XBK1` + length + XORed bytes. Build it with
[`build-example.sh`](build-example.sh) (Linux `.so`; Windows `.dll` x64 and
x86 with mingw).

- **Exports** (cdecl): `PrecompInit` and `PrecompCodec` are required;
  `PrecompScan1`, `PrecompProcess`, `PrecompRestore` do the work;
  `PrecompScan2` and `PrecompFree` are optional. The header describes each.
- **Flow:** Scan1 finds a stream, decodes it, writes the decoded bytes with
  `Output` and calls `Add` (position, size in the input, decoded size, 16 bits
  of your own in `Option`). Process re-encodes the decoded bytes and returns
  true only if that gives the stream back exactly. Restore, at decode, writes
  the original stream with `Output`.
- **Threads:** every function can run on several threads at once; `Instance`
  is the thread (0 to Count-1). Use `Funcs->Allocator(Instance, size)` for
  buffers, and keep per-thread state in arrays indexed by `Instance`.
- **Options:** `-mxorblk:k90` reaches `PrecompInit` as the command;
  `Funcs->GetParam(Command, 0, "k")` gives `"90"`. Store in `Option` what
  decode needs: decode does not get your `-m` options.
- **Architecture:** build it for the ytool that loads it (64-bit for
  `ytool`, 32-bit for `ytool-x86`). A library for the wrong one is skipped
  with a warning, and `plugin-test` says why.
- **Linux** loads `.so` plugins since ytool 0.9.9t; Windows loads `.dll`.
- If a plugin raises or crashes in Scan2 or Process, ytool keeps that stream
  as it is and warns once; in Restore it is an error that names the plugin.

The API is xtool 0.7.9's, with 8-bit strings (xtool's Delphi builds passed
16-bit ones, so their plugins may need rebuilding against this header).

## Stream INI

[`example/toy.ini`](example/toy.ini) finds `TOY1` streams: a signature, two
sizes, then the data, and gives the data to the codec `toyx`.

```ini
[Stream1]
Name=toy                    ; the -m name
Codec=toyx                  ; the codec for the data (ytool's or a program's)
BigEndian=0
Signature=0x31594F54        ; "TOY1", read as a 32-bit number
Structure=Signature(4),CSize(4),DSize(4),Stream
CompressedSize=CSize
DecompressedSize=DSize
```

`Structure` lists the fields in order with their sizes, ending in `Stream`;
the size keys are expressions over the fields. Up to `[StreamN]` sections, and
`Condition1=...` lines to reject false matches. Any other key becomes a
variable the expressions can use, so a misspelled key is not an error: test
with `plugin-test`.

## Program codecs

[`example/ytool.ini`](example/ytool.ini) defines `toyx` with
[`example/rle.c`](example/rle.c). The file is named after the binary that
reads it: `ytool.ini` for `ytool`, `ytool-plugins.ini` for `ytool-plugins`.

```ini
[toyx]
Encode=rle d <stdin> <stdout>
Decode=rle c <stdin> <stdout>
```

- `Encode=` runs in `precomp` and unpacks the stream; `Decode=` runs in
  `decode` and packs it again (also in `precomp`, to check it).
- `<stdin>` / `<stdout>`: the data goes through pipes.
- `[filein]` / `[fileout]`: through temporary files whose names are passed.
- `<library>`: one process is started and kept running; for each stream ytool
  writes `int32 insize, int32 outsize, insize bytes` to its stdin, and it
  answers `int32 size, size bytes` on stdout (a size of 0 or less: failed). Much
  faster for many small streams. `rle L d <library>` and `rle L c <library>` in the example.

The section is used only if the program in `Decode=` is in the plugin folder;
if it is missing, `-m` says so.

## What is next

ytool 2.0.0 will record in the `.ytp` which plugin (and which version) made
it, so decode can say "this needs plugin X" before it starts, and will have
one documented manifest instead of the two INI dialects.
