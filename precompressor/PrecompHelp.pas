unit PrecompHelp;

// precomp's and decode's help. A unit of its own because it asks each codec
// library whether it loaded, and their units all export the same names
// (DLLLoaded, Init...), which would shadow each other inside PrecompMain.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

type
  // A codec analyze can try: its -m name, the streams it competes for (one
  // codec per group ends up in a recommendation), and whether its library
  // loaded.
  TCodecInfo = record
    Name, Group: string;
    Available: Boolean;
    Lib: string; // the library it needs next to ytool ('' = built in)
  end;

procedure PrecompPrintHelp;
procedure DecodePrintHelp;
procedure InfoPrintHelp;
function CodecTable: TArray<TCodecInfo>;
// '' when the codec works here (or is not one of the table's); else the
// library it is missing. 0.9.9f: decode says so before it starts.
function CodecMissingLib(const Name: string): string;
// zpaq-std is there (-zsp; analyze's combinations use it)
function ZspAvailable: Boolean;
// One help line: an option, padded, and what it does.
procedure HelpOption(const Opt, Text: string; const Default: string = '');
procedure HelpSection(const Title: string);

implementation

uses
  SysUtils, Utils, CliUI,
  ZLibDLL, PreflateDLL, LibDeflateDLL, LZlibDLL, LZ4DLL, LZODLL, ZSTDDLL, OodleDLL, FLACDLL,
  WavPackDLL, BrunsliDLL, PJADLL, PMPADLL, POADLL, PPADLL, FLZMA2DLL, ZpaqStdLib;

const
  OPT_WIDTH = 20;

procedure HelpSection(const Title: string);
begin
  WriteLine('');
  WriteLine(UIBold(Title));
end;

procedure HelpOption(const Opt, Text: string; const Default: string = '');
var
  S: string;
begin
  S := '  ' + UIPad(UICyan(Opt), OPT_WIDTH) + ' ' + Text;
  if Default <> '' then
    S := S + ' ' + UIDim('[' + Default + ']');
  WriteLine(S);
end;

var
  Missing: Boolean;

function Codec(const Name: string; Available: Boolean): string;
begin
  if Available then
    Result := Name
  else
  begin
    Result := UIDim(Name + '*');
    Missing := True;
  end;
end;

procedure CodecRow(const Group: string; const Names: array of string;
  const Available: array of Boolean);
var
  I: Integer;
  S: string;
begin
  S := '  ' + UIPad(Group, 12);
  for I := Low(Names) to High(Names) do
    S := S + Codec(Names[I], Available[I]) + '  ';
  WriteLine(TrimRight(S));
end;

procedure PrecompPrintHelp;
begin
  WriteLine(UIBold('precomp') + ' - find compressed streams and unpack them');
  WriteLine('');
  WriteLine('Usage: ytool precomp [options] input output');
  WriteLine('');
  WriteLine('  Finds the compressed streams inside input (deflate, JPEG, zstd, lz4...),');
  WriteLine('  unpacks them and writes output, which a general compressor packs better.');
  WriteLine('  ''ytool decode'' rebuilds input from it byte for byte. input or output');
  WriteLine('  can be - (stdin, stdout). input can be a folder (with its subfolders)');
  WriteLine('  or a pattern in quotes, "Folder/*.pak" (also in subfolders), so that the');
  WriteLine('  shell does not expand it, or an http:// address (of a server that can send');
  WriteLine('  parts of a file).');

  HelpSection('Examples');
  WriteLine('  ytool precomp -mzlib+zstd+pja game.pak game.ytp');
  WriteLine('  ytool precomp -mpreflate+png -t8 -dd -l9 data.bin data.ytp');
  WriteLine('  ytool precomp -mzlib+pja -zsp2 -chunk4gb MyGame MyGame.ytp');
  WriteLine('  ytool precomp -mzlib "MyGame/*.pak" paks.ytp');
  WriteLine('  ytool decode game.ytp game.pak');

  Missing := False;
  HelpSection('Codecs (-m, several joined with +)');
  CodecRow('deflate', ['zlib', 'libdeflate', 'preflate', 'png'],
    [ZLibDLL.DLLLoaded, LibDeflateDLL.DLLLoaded, PreflateDLL.DLLLoaded,
    ZLibDLL.DLLLoaded or PreflateDLL.DLLLoaded]);
  CodecRow('JPEG', ['pja', 'brunsli'], [PJADLL.DLLLoaded,
    BrunsliDLL.DLLLoaded]);
  CodecRow('PNG', ['ppa'], [PPADLL.DLLLoaded]);
  CodecRow('lz4', ['lz4', 'lz4hc', 'lz4f'], [LZ4DLL.DLLLoaded,
    LZ4DLL.DLLLoaded, LZ4DLL.DLLLoaded]);
  CodecRow('Unity', ['unity'], [LZ4DLL.DLLLoaded]);
  CodecRow('zstd', ['zstd'], [ZSTDDLL.DLLLoaded]);
  CodecRow('lzo', ['lzo1x', 'lzo1c', 'lzo2a'], [LZODLL.DLLLoaded,
    LZODLL.DLLLoaded, LZODLL.DLLLoaded]);
  CodecRow('lzma', ['lzma', 'lzip'], [True, LZlibDLL.DLLLoaded]);
  CodecRow('audio', ['flac', 'wavpack', 'fsb', 'pmpa', 'poa'], [FLACDLL.DLLLoaded,
    WavPackDLL.DLLLoaded, POADLL.DLLLoaded, PMPADLL.DLLLoaded,
    POADLL.DLLLoaded]);
  CodecRow('Oodle', ['kraken', 'mermaid', 'selkie', 'hydra', 'leviathan',
    'lzna'], [OodleDLL.DLLLoaded, OodleDLL.DLLLoaded, OodleDLL.DLLLoaded,
    OodleDLL.DLLLoaded, OodleDLL.DLLLoaded, OodleDLL.DLLLoaded]);
  if Missing then
    WriteLine('  ' + UIYellow('*') +
      ' library not found next to ytool: that codec does nothing');
  WriteLine('  Also plugins (.ini, .dll on Windows, .so on Linux, programs) from ytool''s folder');
  WriteLine('  or -bd<dir>, by name; how to write one: contrib/plugin-sdk, ytool plugin-test.');

  HelpSection('Scanning');
  HelpOption('-m<codecs>', 'codecs to use (-mzlib+zstd, -mzstd:l19); an unknown one is skipped with a warning');
  HelpOption('-d#', 'depth: also scan inside unpacked streams', '0');
  HelpOption('-c#', 'how much of the input is scanned at a time', '16mb');
  HelpOption('-r<a>=<b>', 'process the streams codec a finds with codec b');
  HelpOption('-scan', 'detect only, write nothing: prints "SCAN n streams"');

  HelpSection('Speed and memory');
  HelpOption('-t#', 'threads (a number, or a share of the CPUs)', '50p');
  HelpOption('', 'byte-identical .ytp for the same input: only with -t1');
  HelpOption('-lm#', 'low memory mode, 0-3', '0');
  HelpOption('-p#', 'prefetch cache', '0mb');
  HelpOption('-T#', 'priority, 0 idle .. 6 time critical', '3');
  HelpOption('-db#', 'decode block size', '512mb');

  HelpSection('Deduplication');
  HelpOption('-dd', 'store repeated streams once (in memory)');
  HelpOption('-srep[:m#:..]', 'the same with srep (next to ytool), method m0-m5 and');
  HelpOption('', 'its options: -srep, -srep:m5:l64 (method 3 if not given)');
  HelpOption('-osrep[:m#:..]', 'the same with OSREP, built into ytool (MIT), method m0-m7');
  HelpOption('', 'and its options: -osrep, -osrep:m3:l64, -osrep:align=1');
  HelpOption('', '(method 6 if not given; m7: also data almost equal;');
  HelpOption('', 'max-distance=64: repeats from 64 MB back at most)');
  HelpOption('-dm#', 'deduplication memory limit', '75p');
  HelpOption('-f', 'full scan: no early exit in the dedup hash search');
  HelpOption('', 'legacy, still read: -dd1..5 = -srep:m1..5, -ddo = -osrep,');
  HelpOption('', '-sp<a:b> and -osp<a:b> their options; ignored next to -srep/-osrep');

  HelpSection('Output');
  HelpOption('-l#[x][:d#][:o#]', 'compress the result with fast-lzma2, level 1-10', '0');
  HelpOption('', 'x high compression, d dictionary, o overlap');
  HelpOption('-zsp[#[#]]', 'compress the result with zpaq-std, level 0-5 (bare: 2),', '');
{$IFDEF YTOOL_PLUGINS}
  HelpOption('', 'and the block, 2^n MiB 0-11 (-zsp36); needs its library');
{$ELSE}
  HelpOption('', 'and the block, 2^n MiB 0-11 (-zsp36); built in (without bzip3)');
{$ENDIF}
  HelpOption('-zsp:ma:<a>[:#]', 'zpaq-std with one of its algorithms instead of its');
  HelpOption('', 'levels: -zsp:ma:zstd:19, -zsp36:ma:lzma:9 (zstd brotli lzma');
  HelpOption('', 'flzma2 lz bzip2 deflate ppmd bsc lz4 lzav and more: -zsp:ma:list)');
  // "zsp*" is also what ytool-gui reads to leave zpaq-std's levels out
  if not ZpaqStdLib.Available then
    HelpOption('', Codec('zsp', False) + ': ' + ZPAQSTD_LIB + ' is not next to ytool');
  HelpOption('-e<program>', 'compress the result with a program instead, reading');
  HelpOption('', 'stdin, writing stdout: "-exz -9" (next to ytool or in PATH)');
  HelpOption('', '-l, -zsp and -e: one of them at most');
  HelpOption('-chunk<size>', 'write the result in parts of that size: output.001,');
  HelpOption('', 'output.002... (-chunk700mb, -chunk4gb)');
  HelpOption('-x<dir>', 'also write every stream found to dir');
  HelpOption('-X<dir>', 'write only the streams that could not be processed');
  HelpOption('-o', 'optimise decode: drop codec variants already verified');

  HelpSection('Verification and patching');
  HelpOption('-df#[:l#]', 'accept a stream that differs by up to #, as a patch', '5p');
  HelpOption('', 'l patch compression level 1-22 [1]');
  HelpOption('-pa', 'patch every stream the level search could not reproduce');

  HelpSection('Tuning');
  HelpOption('-cfg<codec>[:key#]', 'codec settings: zlib st; zstd wl hl cl sl mm tl st');
  HelpOption('', 'cs ldm lhl lmm lbs lhr; lz4 x b ac ds af (see the wiki)');
  HelpOption('-b[#][:n#][:s#]', 'brute: find the lz4/lz4f/zstd settings of the streams,');
  HelpOption('', 'process nothing [5p of the candidates, n5 matches]');
  HelpOption('-lz4<lib>', 'use that library (also -zstd<lib>, -lzo<lib>, -oodle<lib>)');
  HelpOption('-seed<hex>', 'srep/OSREP seed, 64 hex digits, for reproducible -srep/-osrep');

  HelpSection('Display');
  HelpOption('-v', 'verbose: log each stream');
  HelpOption('-bar', 'print "PROGRESS done total" lines on stderr, for programs');
  HelpOption('-cancel:<name>', 'Windows: stop cleanly when the event');
  WriteLine('  Local\ytool-cancel-<name> is set, for installers');
  WriteLine('');
  HelpOption('-nocolor', 'no colours (also NO_COLOR=1); none before Windows 10');
  WriteLine('');
  WriteLine('Sizes take kb, mb, gb; shares take p (50p = 50%).');
  WriteLine('More: https://github.com/YadeWira/ytool/wiki/CLI-Reference');
  WriteLine('');
end;

function CodecTable: TArray<TCodecInfo>;

  procedure Add(const Name, Group: string; Available: Boolean;
    const Lib: string = '');
  var
    C: TCodecInfo;
  begin
    C.Name := Name;
    C.Group := Group;
    C.Available := Available;
    C.Lib := Lib;
    Insert(C, Result, Length(Result));
  end;

begin
  Result := nil;
  Add('zlib', 'deflate', ZLibDLL.DLLLoaded);
  Add('libdeflate', 'deflate', LibDeflateDLL.DLLLoaded and ZLibDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'libdeflate.dll'{$ELSE}'libdeflate.so'{$ENDIF});
  Add('preflate', 'deflate', PreflateDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'preflate_dll.dll'{$ELSE}'libpreflate.so'{$ENDIF});
  Add('png', 'deflate', ZLibDLL.DLLLoaded or PreflateDLL.DLLLoaded);
  // 0.9.9s: PNG, APNG, MNG and JNG through PPA: competes with png/preflate
  Add('ppa', 'deflate', PPADLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'ppa.dll'{$ELSE}'libppa.so'{$ENDIF});
  Add('pja', 'jpeg', PJADLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'pja.dll'{$ELSE}'libpja.so'{$ENDIF});
  Add('brunsli', 'jpeg', BrunsliDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'brunsli.dll'{$ELSE}'libbrunsli.so'{$ENDIF});
  Add('lz4f', 'lz4f', LZ4DLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'liblz4.dll'{$ELSE}'liblz4.so'{$ENDIF});
  Add('lz4', 'lz4', LZ4DLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'liblz4.dll'{$ELSE}'liblz4.so'{$ENDIF});
  Add('lz4hc', 'lz4', LZ4DLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'liblz4.dll'{$ELSE}'liblz4.so'{$ENDIF});
  // the lz4/lz4hc blocks of Unity bundles (UnityFS), by their table
  Add('unity', 'unity', LZ4DLL.DLLLoaded);
  Add('zstd', 'zstd', ZSTDDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'libzstd.dll'{$ELSE}'libzstd.so'{$ENDIF});
  Add('lzo1x', 'lzo', LZODLL.DLLLoaded,
    'the -lzo library'); // plzo, built in (0.9.9g)
  Add('lzo1c', 'lzo', LZODLL.DLLLoaded,
    'the -lzo library'); // plzo, built in (0.9.9g)
  Add('lzo2a', 'lzo', LZODLL.DLLLoaded,
    'the -lzo library'); // plzo, built in (0.9.9g)
  Add('lzma', 'lzma', True);
  Add('lzip', 'lzip', LZlibDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'lzlib.dll'{$ELSE}'liblz.so'{$ENDIF});
  Add('flac', 'wav', FLACDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'libFLAC_dynamic.dll'{$ELSE}'libFLAC'{$ENDIF});
  Add('wavpack', 'wav', WavPackDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'wavpackdll.dll'{$ELSE}'libwavpack.so.1'{$ENDIF});
  // 0.9.9s: FMOD banks through POA (slow: analyze keeps it for its
  // largest combination unless it gains much)
  Add('fsb', 'fsb', POADLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'poa.dll'{$ELSE}'libpoa.so'{$ENDIF});
  // 0.9.9v: MPEG audio (MP3, MP2, MP1) through PMPA
  Add('pmpa', 'mpa', PMPADLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'pmpa.dll'{$ELSE}'libpmpa.so'{$ENDIF});
  // 0.9.9y: .flac files through POA; 0.9.9ao: Ogg files too
  Add('poa', 'flacfile', POADLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'poa.dll'{$ELSE}'libpoa.so'{$ENDIF});
  Add('kraken', 'oodle', OodleDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'Oodle (oo2core_9' + OodleDLL.OODLELZ_ARCH + ')'{$ELSE}'Oodle (liboo2corelinux64.so.9)'{$ENDIF});
  Add('mermaid', 'oodle', OodleDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'Oodle (oo2core_9' + OodleDLL.OODLELZ_ARCH + ')'{$ELSE}'Oodle (liboo2corelinux64.so.9)'{$ENDIF});
  Add('selkie', 'oodle', OodleDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'Oodle (oo2core_9' + OodleDLL.OODLELZ_ARCH + ')'{$ELSE}'Oodle (liboo2corelinux64.so.9)'{$ENDIF});
  Add('leviathan', 'oodle', OodleDLL.DLLLoaded,
    {$IFDEF MSWINDOWS}'Oodle (oo2core_9' + OodleDLL.OODLELZ_ARCH + ')'{$ELSE}'Oodle (liboo2corelinux64.so.9)'{$ENDIF});
end;

function ZspAvailable: Boolean;
begin
  Result := ZpaqStdLib.Available;
end;

function CodecMissingLib(const Name: string): string;
var
  C: TCodecInfo;
begin
  Result := '';
  for C in CodecTable do
    if SameText(C.Name, Name) then
    begin
      if not C.Available then
        Result := C.Lib;
      exit;
    end;
end;

procedure DecodePrintHelp;
begin
  WriteLine(UIBold('decode') + ' - rebuild the original from a .ytp file');
  WriteLine('');
  WriteLine('Usage: ytool decode [options] input output');
  WriteLine('');
  WriteLine('  Writes back exactly what precomp read. Codecs and settings come from the');
  WriteLine('  file: none of precomp''s options are needed. input or output can be -.');
  WriteLine('  A file written in parts (-chunk) is read from its first part, x.ytp.001,');
  WriteLine('  or from its name without the number.');
  WriteLine('  A .ytp made from a folder is rebuilt in the folder given as output, made');
  WriteLine('  if it is not there. A .ytp of one file goes into an existing folder under');
  WriteLine('  the name it had (.ytp files from 0.9.9i on).');
  WriteLine('');
  WriteLine('  With a map of erase or replace, puts the files back where they were:');
  WriteLine('  ytool decode map streams original. All of them have to be in streams.');
  WriteLine('  With the output of execute: ytool decode input output program [arguments].');

  HelpSection('Examples');
  WriteLine('  ytool decode game.ytp game.pak');
  WriteLine('  ytool decode MyGame.ytp D:\Games\MyGame');
  WriteLine('  ytool decode game.ytp D:\Restored');
  WriteLine('  ytool decode -t4 game.ytp - | sha256sum');
  WriteLine('  ytool decode game.ytp.001 game.pak');

  HelpSection('Options');
  HelpOption('-t#', 'threads (a number, or a share of the CPUs)', '50p');
  HelpOption('-T#', 'priority, 0 idle .. 6 time critical', '3');
  HelpOption('-dm#', 'deduplication memory limit', '75p');
  HelpOption('-p#', 'prefetch cache', '0mb');
  HelpOption('-srep:<params>', 'srep decode parameters: -srep:mem600mb (legacy: -sp)');
  HelpOption('-e<program>', 'the program that unpacks what precomp -e packed: "-exz -d"');
  HelpOption('-v', 'verbose: log each stream');
  HelpOption('-bar', 'progress lines on stderr, for programs: "PROGRESS done total"');
  WriteLine('  (streams) and "BYTES written total read total" (0: total not known)');
  HelpOption('-cancel:<name>', 'Windows: stop cleanly when the event');
  WriteLine('  Local\ytool-cancel-<name> is set, for installers');
  WriteLine('');
end;

procedure InfoPrintHelp;
begin
  WriteLine(UIBold('info') + ' - say what a .ytp holds, without unpacking it');
  WriteLine('');
  WriteLine('Usage: ytool info file.ytp');
  WriteLine('');
  WriteLine('  Reads the header only. Prints name=value lines on stdout, for programs:');
  WriteLine('    type     folder or file');
  WriteLine('    name     the file''s name (empty for a folder)');
  WriteLine('    size     bytes once unpacked, for a folder with its list of names');
  WriteLine('    files    how many files (and empty folders)');
  WriteLine('    packed   the .ytp''s size, all its parts together');
  WriteLine('    codecs   the methods precomp was given');
  WriteLine('  A value the file does not carry is "unknown": size and files are in');
  WriteLine('  .ytp files from 0.9.9ag on, except those made from stdin or a URL.');

  HelpSection('Examples');
  WriteLine('  ytool info game.ytp');
  WriteLine('  ytool info game.ytp.001');
  WriteLine('');
end;

end.
