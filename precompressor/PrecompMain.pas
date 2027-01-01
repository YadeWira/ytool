unit PrecompMain;

{$POINTERMATH ON}

interface

uses
{$IFDEF UNIX}
  BaseUnix, // first: the names of the others win
{$ENDIF}
  InitCode,
  Threading, Utils, Cleanup, CliUI, SynCommons, ParseClass, ParseExpr, FLZMA2DLL, XXHASHLIB,
  PrecompUtils, PrecompCrypto, PrecompZLib, PrecompLZ4, PrecompLZO, PrecompZSTD,
  PrecompOodle, PrecompMedia, PrecompPOA, PrecompLZMA, PrecompLZIP, PrecompINI, PrecompINIEx,
  SrepLibDLL, OsrepLib, ZpaqStdLib,
  PrecompSearch, PrecompDLL, PrecompEXE, PrecompHelp,
{$IFDEF MSWINDOWS}
  Windows, ShlObj,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math, Types,
  StrUtils, RTLConsts, TimeSpan, Diagnostics,
  Generics.Defaults, Generics.Collections, Character;

const
  // 'XTP1' -- formato de precomp, version 1. Bumpeado al agregar el checksum a
  // TStreamHeader: un .ytp nuevo leido por un ytool viejo cae en el else del
  // case de ytool.dpr y sale con error de magic desconocido, exit 1 y sin
  // dejar archivo (verificado). Sin el bump, el ytool viejo habria leido
  // headers de 14 bytes como si fueran de 30, y el fallo no habria tenido
  // atribucion posible.
  //
  // OJO CON LA SERIE 'XTL': el ultimo byte de 'XTL0'/'XTL1'/'XTL2' NO es un
  // digito de version, es un discriminador de TIPO de contenedor -- XTL1 ya
  // es YTOOL_IODEC y XTL2 es YTOOL_EXEC. Bumpear 'XTL0' a 'XTL1' habria hecho
  // que un .ytp nuevo se despachara al decodificador de iodec. Lo atrapo el
  // compilador como duplicate case label; si los tres no hubieran estado en
  // el mismo case, no lo habria atrapado nadie.
  YTOOL_PRECOMP = $31505458;
  // 'XTP2' (0.9.9b): each block ends with an XXH64 of its literal segments
  // (the bytes no codec took, and their lengths). XTP1 checked only the
  // streams: 40 of 40 one-byte corruptions of literal data decoded with exit 0
  // and wrong output. Decode reads XTP1 and XTP2; encode writes XTP2.
  YTOOL_PRECOMP2 = $32505458;
  // El formato anterior, conservado solo para reconocerlo.
  YTOOL_PRECOMP0 = $304C5458;
  YTOOL_BSIZE = 4194304;
{$IFDEF CPU64}
  YTOOL_MEMLIMIT = Int64.MaxValue;
{$ELSE}
  YTOOL_MEMLIMIT = $60000000;
{$ENDIF}
  YTOOL_FREEMEM = $40000000;

type
  PEncodeOptions = ^TEncodeOptions;

  TEncodeOptions = record
    Method: String;
    ChunkSize, Threads: Integer;
    Depth: Integer;
    LowMem: Boolean;
    LowMemLevel: Integer;
    DBaseFile, ExtractDir: String;
    CThreads, CLevel: Integer;
    CDict, COverlap: Integer;
    CHighCompress: Boolean;
  end;

  PDecodeOptions = ^TDecodeOptions;

  TDecodeOptions = record
    Method: String;
    Threads: Integer;
    Depth: Integer;
    DedupSysMem: Int64;
    DThreads: Integer;
    DMem: Int64;
  end;

var
  // Set by the caller before Encode/Decode, for the progress line: the input
  // file's size (0 when unknown, as for stdin) and the stream to read the
  // position from.
  UIInputTotal: Int64 = 0;
  // UIInputTotal is the size of a file or a folder (it may be 0)
  UIInputKnown: Boolean = False;
  UIInputStream: TStream = nil;
  // decode's output, whose Size is the bytes written so far
  UIOutputStream: TStream = nil;
  // precomp: set by the caller when the input is a folder or a pattern. The
  // .ytp then says so (a resource, RES_FOLDER), and decode sets DecFolder
  // from it, so that the caller can make the output folder (0.9.9i; files
  // from earlier versions do not say it)
  InputIsFolder: Boolean = False;
  DecFolder: Boolean = False;
  // the same for a file: its name (RES_NAME), so that decode can write it
  // into a folder given as the output under the name it had
  InputName: String = '';
  DecName: String = '';
  // 0.9.9ag: the size of what precomp reads, when known before it starts (not
  // stdin), and how many files a folder has. The .ytp says it (RES_SIZE), so
  // that decode has a total for its progress and a program can ask for the
  // space before it unpacks (ytool info). -1 = the .ytp does not say.
  InputFiles: Int64 = 0;
  DecSize: Int64 = -1;
  // precomp: where in its output that size is, to correct it if the input
  // changed while it was read (0.9.9au)
  SizePos: Int64 = -1;
  DecFiles: Int64 = -1;
  // srep's stderr during a decode, for the top-level error message: when srep
  // fails mid-stream, ytool's own error is only a read error.
  SrepDecodeErr: TStringStream = nil;
  // Set by the caller from the container's magic: XTP2 blocks carry a hash of
  // their literal data.
  LITHASH: Boolean = True;

procedure PrintHelp;
// the methods of a -m that are known; warns of the rest, raises when none is
function CheckMethods(const Method: String): String;
procedure PrintZspAlgorithms;
procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
  overload;
procedure Parse(ParamArg: TArray<string>; out Options: TDecodeOptions);
  overload;
procedure Encode(Input, Output: TStream; Options: TEncodeOptions);
// what srep or OSREP says it failed for, '' if it says nothing
function SrepMessage(Err: TStringStream): String;
// the bytes of the input that Encode has worked on
function EncodedSize: Int64;
procedure Decode(Input, Output: TStream; Options: TDecodeOptions);
// what the header of a .ytp says, on stdout, "name=value" lines (ytool info).
// Input is right after the container's magic.
procedure PrintInfo(Input: TStream);

function PrecompAllocator(Instance: Integer; Size: Integer): Pointer cdecl;
function PrecompReadFuture(Index: Integer; Position: NativeInt; Buffer: Pointer;
  Count: Integer): Integer cdecl;
procedure PrecompLogScan1(Codec: PChar; Position: Int64;
  InSize, OutSize: Integer)cdecl;
procedure PrecompLogScan2(Codec: PChar; InSize, OutSize: Integer)cdecl;
procedure PrecompLogProcess(Codec, Method: PChar; Size1, Size2, Size3: Integer;
  Status: Boolean)cdecl;
procedure PrecompLogRestore(Codec, Method: PChar; Size1, Size2, Size3: Integer;
  Status: Boolean)cdecl;
procedure PrecompLogPatch1(OldSize, NewSize, PatchSize: Integer;
  Status: Boolean)cdecl;
procedure PrecompLogPatch2(OldSize, NewSize, PatchSize: Integer;
  Status: Boolean)cdecl;

procedure PrecompOutput1(Instance: Integer; const Buffer: Pointer;
  Size: Integer)cdecl;
procedure PrecompOutput2(Instance: Integer; const Buffer: Pointer;
  Size: Integer)cdecl;
procedure PrecompOutput3(Instance: Integer; const Buffer: Pointer;
  Size: Integer)cdecl;
procedure PrecompAddStream(Instance: Integer; Info: PStrInfo1; Codec: PChar;
  Reserved: Pointer)cdecl;
procedure PrecompAddDepthStream(Instance: Integer; Position: Int64;
  OldSize, NewSize: Integer; Codec: PChar; Option, Resource: Integer)cdecl;
procedure PrecompTransfer(Instance: Integer; Codec: PChar)cdecl;
function PrecompStorage(Instance: Integer; Size: PInteger): Pointer cdecl;
function PrecompAddResourceEx(Data: Pointer; Size: Integer): Integer cdecl;

implementation

{$IFDEF CPU32}
const
  // what precomp's chunks may take in a 32-bit process: 2 GB of address
  // space on Windows, part of it already used by ytool, its libraries and
  // the other buffers
  X86_CHUNK_BUDGET = 1024 * 1024 * 1024;
{$ENDIF}

procedure EncInit(Input, Output: TStream; Options: PEncodeOptions); forward;
procedure EncFree; forward;
function EncData(Input, Output: TStream; Index, Depth: Integer)
  : Boolean; forward;

procedure DecInit(Input, Output: TStream; Options: PDecodeOptions); forward;
procedure DecFree; forward;
procedure DecChunk(Input, Output: TStream; Index, Depth: Integer); forward;
procedure SrepCheckVersion; forward;
procedure OsrepCheckVersion; forward;
function ZpaqStdHasProgress: Boolean; forward;
function ZspMemArg(DThreads: Integer = 0): String; forward;

var
  SrepVer: Integer = -1;   // srep 4.01 = 401, once SrepCheckVersion read it
const
  // header resources: a .ytp made from a folder, and the name of the file
  // a .ytp was made from
  RES_FOLDER = 'ytool:folder';
  RES_NAME = 'ytool:name';
  // Int64 size of the input, Int64 number of files (0 = not a folder)
  RES_SIZE = 'ytool:size';

// precomp's step (see EncStageLine)
const
  STAGE_PRECOMP = 0;
  STAGE_DEDUP = 1;
  STAGE_FINAL = 2;

var
  EncStage: Integer = STAGE_PRECOMP;

procedure SetEncStage(Stage: Integer); forward;

function DDName: String; forward;
function DDExe: String; forward;
procedure SrepDirRemove; forward;

type
  TEncInfo = record
    Processed, Count: Integer;
    DecMem0, DecMem1, DecMem2, DecMem3: Int64;
    DupSize0, DupSize1, DupSize2: Int64;
    DupCount: Integer;
    InSize, InflSize, SrepSize, CompSize: Int64;
    CovSize: Int64;
    PatchCount: Integer;
    PatchSize: Int64;
  end;

const
{$IFDEF MSWINDOWS}
  SREPEXE64 = 'srep64.exe';
  SREPEXE32 = 'srep-x86.exe';
{$ELSE}
  SREPEXE64 = 'srep64';
  SREPEXE32 = 'srep32';
{$ENDIF}

const
  { Intensity/srep encode mode. The "f" (future-LZ) suffix is load-bearing, not a
    tuning choice: the bare `-m<N>` form writes an index-LZ footer that the decoder
    reaches by SEEKING to end-of-file, so a stream produced that way can only be
    decompressed from a real file. DecChunk feeds srep through its stdin pipe and
    cannot seek, and then the decoder rejects it outright --
    "ERROR! Not found SREP compressed file footer in file -", exit 4.
    Measured against the 2014 binary (48f4b97) across every method: only -m1f and
    -m1o decode from a pipe; -m0/-m1/-m2/-m3 all fail. Future-LZ also produces a
    slightly smaller stream (123,592 vs 123,620 bytes on a 360 KB test input,
    because the index is not duplicated). It costs a scratch file: future-LZ
    re-reads the input, so stdin compression writes `srep-data.tmp` in the CWD
    (verified with strace; -temp= overrides the location). That is the reason the
    encode side must keep feeding srep a real writable working directory. }
  SREP_ENCODE_METHOD = '-m';
  { Metodo mas alto que srep conoce (SREP_METHOD_LAST en su srep.cpp). El digito
    de -dd<N> ES el metodo, asi que esto es el limite de -dd. }
  SREP_METHOD_MAX = 5;
  DD_OSREP = 16;

var
  GlobalSync: TCriticalSection;
  ThreadSync: TArray<TCriticalSection>;
  IntArray: array [0 .. 1] of Int64;
  Codecs: array of TPrecompressor;
  DBFile: String = '';
  ExtDir: String = '';
  SrepCfg: String;
  UseDB: Boolean = False;
  StoreDD: Integer = -2;
  // Sampled (not locked) at each srep spawn to divide the user's -t# budget
  // across concurrently-active srep subprocesses -- prevents each of
  // ytool's own N stream-workers from independently requesting the full N
  // threads from srep when several hit a -dd<N> stream at once (would ask
  // for up to N^2 threads). A stale sample just means a slightly-off split,
  // never wrong output -- srep's own -t is a performance hint, not
  // load-bearing for correctness.
  // (Name kept as OsrepActive from the omega-srep era; renaming it would touch
  // six call sites for no behavioural gain.)
  OsrepActive: Integer = 0;
  // Cheap detection-only mode (-scan): counts what the detection phase
  // (Scan1/Scan2 -- the same magic/structural checks that run before any
  // codec is ever actually invoked to recompress) already finds, then skips
  // Process (the expensive part) entirely. Tallied at the exact 2 places
  // that already increment EncInfo.Count for a real stream (PrecompAddStream's
  // immediate-accept branch, and its Scan2-confirmed-future-stream
  // equivalent) rather than in PrecompLogScan1/2's -v display text, which
  // looked like the right hook but isn't (see PrecompLogScan1's comment).
  // Per-codec-type breakdown was tried and dropped: the sub-type name for a
  // given Option bit-field is only resolvable inside each codec unit's own
  // private array (Names, the exported per-TPrecompressor list, is
  // enabled-codecs-only and not reliably index-aligned with it) -- doing
  // this properly needs a small accessor added to every codec unit, not
  // attempted here. A total count is what's needed to gate a full precomp
  // pass either way.
  SCANONLY: Boolean = False;
  ScanCount: Integer = 0;
  VERBOSE: Boolean = False;
  SHOWPROGRESS: Boolean = False;
  EXTRACT: Boolean = False;
  EXTRACT_UNPROCESSED: Boolean = False;
  REASSIGN: String = '';
  // -rA=B (0.9.7+): streams detected by codec A are processed with B instead
  // of A; entries separated by ';' as xtool's help shows
  // (-rzstd=zstd157;ue3=lz4hc). An entry without '=' is ytool's own: a codec
  // to retry a stream with when its detecting codec fails (REASSIGN).
  RMapSrc, RMapDst: TArray<String>;
  COMPRESS: Byte = 0;
  EXTCOMP: String = '';
  // -zsp#: zpaq-std's arguments for the final stage (COMPRESS = 3), its
  // compressor's ("c -m.. -t..")
  ZSPARGS: String = '';
  SREPEXE: String = {$IFDEF MSWINDOWS}'srep.exe'{$ELSE}'srep'{$ENDIF};
  // -ddo: OSREP (omega-srep, MIT) instead of srep, its parameters in -osp.
  // StoreDD = DD_OSREP in the container, so decode knows which to run.
  OSREPEXE: String = {$IFDEF MSWINDOWS}'osrep.exe'{$ELSE}'osrep'{$ENDIF};
  OsrepCfg: String = '';
  { Semilla fija para srep (SREP_SEED_HEX, parche propio en contrib/patch_srep.py).
    Sin ella cada ejecucion produce bytes distintos: la clave VMAC sale de
    systemRandomData()+time(). Con ella, el mismo input da el mismo .ytp, que es
    lo que permite comparar dos builds, fijar un test por hash y reproducir un
    archivo publicado. Vacia = comportamiento de siempre (aleatoria). }
  SrepSeed: String = '';
  SrepSeedEnv: TStringArray;
  CACHE: Int64 = 0;
  NULLOUT: Boolean = False;
  DupSysMem: Int64 = 0;
  DecodeMemBlock: Integer = 512 * 1024 * 1024;
  EncInfo: TEncInfo;
  EncFreed: Boolean = False;
  ConTask: TTask;
  Stopwatch: TStopwatch;
  ThrPty: TThreadPriority = TThreadPriority.tpNormal;

// -e's program and its options: up to ".exe" (xtool's form, with spaces in
// the name), else up to the first space. 0.9.9j: it took everything up to
// ".exe" only, and a name without it ("xz", any program on Linux) became its
// first three letters, not found, and -e was dropped without a word.
function ExtractExec(S: String): String;
var
  I: Integer;
begin
  S := Trim(S);
  I := Pos('.exe', LowerCase(S));
  if I > 0 then
    exit(Copy(S, 1, I + 3));
  I := Pos(' ', S);
  if I > 0 then
    Result := Copy(S, 1, I - 1)
  else
    Result := S;
end;

function ExtractParams(S: String): String;
begin
  S := Trim(S);
  Result := Trim(Copy(S, Length(ExtractExec(S)) + 1, MaxInt));
end;

// The program -e names, with its path: next to ytool (as before), as given,
// or in PATH. '' when it is nowhere.
function FindExec(S: String): String;
var
  Exe: String;
begin
  Result := '';
  Exe := ExtractExec(S);
  if Exe = '' then
    exit;
  if FileExists(ExpandPath(PluginsPath + Exe, True)) then
    exit(ExpandPath(PluginsPath + Exe, True));
  if (ExtractFilePath(Exe) <> '') and FileExists(Exe) then
    exit(ExpandFileName(Exe));
  Result := FileSearch(Exe, GetEnvironmentVariable('PATH'));
{$IFDEF MSWINDOWS}
  if Result = '' then
    Result := FileSearch(Exe + '.exe', GetEnvironmentVariable('PATH'));
{$ENDIF}
  if Result <> '' then
    Result := ExpandFileName(Result);
end;

procedure PrintHelp;
begin
  PrecompPrintHelp;
end;

// The codecs Encode works with, in their fixed order (a codec's number is
// in every .ytp). Their names, plugins' included, are known from start-up.
procedure RegisterCodecs;
begin
  SetLength(Codecs, 0);
  Insert(PrecompINI.Codec, Codecs, Length(Codecs));
  Insert(PrecompINIEx.Codec, Codecs, Length(Codecs));
  Insert(PrecompSearch.Codec, Codecs, Length(Codecs));
  Insert(PrecompDLL.Codec, Codecs, Length(Codecs));
  Insert(PrecompEXE.Codec, Codecs, Length(Codecs));
  Insert(PrecompCrypto.Codec, Codecs, Length(Codecs));
  Insert(PrecompZLib.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZ4.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZO.Codec, Codecs, Length(Codecs));
  Insert(PrecompZSTD.Codec, Codecs, Length(Codecs));
  Insert(PrecompOodle.Codec, Codecs, Length(Codecs));
  Insert(PrecompMedia.Codec, Codecs, Length(Codecs));
  // where PrecompPackPNG was (0.9.9y; see PrecompPOA)
  Insert(PrecompPOA.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZMA.Codec, Codecs, Length(Codecs));
  Insert(PrecompUtils.Codec, Codecs, Length(Codecs));
  // 0.9.9c; at the end, so no codec number already in a .ytp moves
  Insert(PrecompLZIP.Codec, Codecs, Length(Codecs));
end;

// The options each built-in codec reads from -m<codec>:<option>, one letter
// and its value: # an integer (StrToInt), $ a size (ConvertToBytes), * any.
// A codec not listed (INI, DLL and EXE plugins) takes whatever it is given.
// Keep in step with each codec's Init and Parse.
const
  CodecOptionSpecs: array [0 .. 27] of array [0 .. 1] of String = (
    ('ppa', 'l#'), ('fsb', ''), ('unity', ''),
    ('zlib', 'l#w#'), ('libdeflate', 'l#'), ('preflate', ''), ('png', ''),
    ('lz4', 's$a#b#'), ('lz4hc', 'l#s$b#'), ('lz4f', 'l#s$d#b#'),
    ('lzo1x', 'v*l#s$'), ('lzo2a', 'v*s$'), ('lzo1c', 'v*s$'),
    ('zstd', 'l#s$f$w#b#'), ('flac', 'l#'), ('wavpack', ''), ('pja', ''),
    ('pmpa', ''), ('poa', ''),
    ('brunsli', ''), ('lzma', ''), ('lzip', ''),
    ('lzna', 'l#s$w#n#t#b#c*'), ('kraken', 'l#s$w#n#t#b#c*'),
    ('mermaid', 'l#s$w#n#t#b#c*'), ('selkie', 'l#s$w#n#t#b#c*'),
    ('hydra', 'l#s$w#n#t#b#c*'), ('leviathan', 'l#s$w#n#t#b#c*'));

// 0.9.9h: -m was checked only in Encode (CodecInit), after the output had
// been opened, and a bad option value (-mzlib:lx) failed there too: an
// existing file given as the output was lost. Checked here, before anything
// is opened. Wira's rule: a method or option that is not known is skipped
// with a warning; if no method is left, precomp stops.

// The level range of the codecs whose levels are known (-m<codec>:l#).
function LevelRange(const Codec: String; out Lo, Hi: Integer): Boolean;
begin
  Result := True;
  if SameText(Codec, 'ppa') then
  begin
    Lo := 1;
    Hi := 5;
  end
  else if SameText(Codec, 'flac') then
  begin
    Lo := 0;
    Hi := 8;
  end
  else if SameText(Codec, 'zstd') then
  begin
    // (0.9.9af: the .ytp has no room for the sign: with l-3 it did not decode.
    // zstd's --fast levels are f1)
    Lo := 0;
    Hi := 22;
  end
  else if SameText(Codec, 'lz4hc') or SameText(Codec, 'lz4f') then
  begin
    Lo := 0;
    // (13 to 15 are 12 for lz4, and fit in the .ytp)
    Hi := 15;
  end
  else if (IndexText(Codec, ['lzo1x', 'lzna', 'kraken', 'mermaid', 'selkie',
    'hydra', 'leviathan']) >= 0) then
  begin
    Lo := 0;
    Hi := 9;
  end
  else if SameText(Codec, 'zlib') then
  begin
    // (level and memory level, each 1..9: l68)
    Lo := 11;
    Hi := 99;
  end
  else
    Result := False;
end;

// 0.9.9ab: '-mzlib-mlz4', as FreeArc writes the options when its arc.ini has
// {-moption} and not {-moption }. The second method was lost, with only a
// warning when the first had an option (-mzstd:l19-mlz4). S: a method or an
// option; stops if it holds '-m' and the name of a method.
procedure CheckGlued(const S: String; const Names: TStringDynArray);
var
  I, J: Integer;
  T: String;
begin
  I := System.Pos('-m', S);
  while I > 0 do
  begin
    J := I + 2;
    while (J <= Length(S)) and CharInSet(S[J], ['a' .. 'z', 'A' .. 'Z',
      '0' .. '9', '_']) do
      Inc(J);
    T := Copy(S, I + 2, J - I - 2);
    if (T <> '') and (IndexText(T, Names) >= 0) then
      raise Exception.CreateFmt('''%s'': a space is missing before ''-m%s'' ' +
        '(in FreeArc''s arc.ini, write {-moption } with a space before the })',
        [S, T]);
    I := PosEx('-m', S, I + 2);
  end;
end;

function CheckMethods(const Method: String): String;
var
  I, X, K, N, Lo, Hi: Integer;
  List: TStringDynArray;
  Head, Tail, Spec, V, Kept, Bad, S: String;
  Parts, Opts: TArray<String>;
  OkValue: Boolean;
begin
  Result := Method;
  if Method = '' then
    exit;
  RegisterCodecs;
  for X := Low(Codecs) to High(Codecs) do
    for I := Low(Codecs[X].Names) to High(Codecs[X].Names) do
      Insert(Codecs[X].Names[I], List, Length(List));
  // codec/depth-codec: only the first part names this level's methods
  I := System.Pos(SPrecompSep4, Method);
  if I > 0 then
  begin
    Head := Copy(Method, 1, I - 1);
    Tail := Copy(Method, I, MaxInt);
  end
  else
  begin
    Head := Method;
    Tail := '';
  end;
  Result := '';
  Bad := '';
  Parts := Head.Split([SPrecompSep1]);
  for X := Low(Parts) to High(Parts) do
  begin
    Opts := Parts[X].Split([SPrecompSep2]);
    if (Length(Opts) = 0) or (Opts[0] = '') then
      continue;
    if IndexText(Opts[0], List) < 0 then
    begin
      CheckGlued(Opts[0], List);
      if Bad = '' then
        Bad := Opts[0];
      if PrecompEXE.MissingExe.Values[Opts[0]] <> '' then
        WriteLine(Format('warning: method ''%s'': its program %s is not in ' +
          'the plugin folder (%s), skipped', [Opts[0],
          PrecompEXE.MissingExe.Values[Opts[0]], ExpandPath(PluginsPath, True)]))
      else
        WriteLine(Format('warning: method ''%s'' not found, skipped', [Opts[0]]));
      continue;
    end;
    // 0.9.9ah: a stream format (.ini) whose codec is not there did nothing,
    // without a word
    for V in PrecompINI.StreamCodecs(Opts[0], Parts[X]) +
      PrecompINIEx.StreamCodecs(Opts[0], Parts[X]) do
    begin
      // the first one of its list that is there takes them
      K := 0;
      S := String(PrecompGetCodec(PChar(V), 0, False));
      while (PrecompGetCodec(PChar(V), K, False) <> '') and
        (IndexText(String(PrecompGetCodec(PChar(V), K, False)), List) < 0) do
        Inc(K);
      if (K > 0) and (PrecompGetCodec(PChar(V), K, False) = '') then
        if PrecompEXE.MissingExe.Values[S] <> '' then
          WriteLine(Format('warning: %s: its codec ''%s'' needs the program ' +
            '%s, which is not in the plugin folder; those streams are left ' +
            'as they are', [Opts[0], S, PrecompEXE.MissingExe.Values[S]]))
        else
          WriteLine(Format('warning: %s: its codec ''%s'' is not known; those ' +
            'streams are left as they are', [Opts[0], S]));
    end;
    Kept := Opts[0];
    Spec := #0;
    for I := Low(CodecOptionSpecs) to High(CodecOptionSpecs) do
      if SameText(CodecOptionSpecs[I][0], Opts[0]) then
        Spec := CodecOptionSpecs[I][1];
    for I := Succ(Low(Opts)) to High(Opts) do
    begin
      if (Spec = #0) or (Opts[I] = '') or
        FileExists(ExpandPath(PluginsPath + Opts[I], True)) then
      begin
        if Opts[I] <> '' then
          Kept := Kept + SPrecompSep2 + Opts[I];
        continue;
      end;
      CheckGlued(Opts[I], List);
      K := System.Pos(LowerCase(Opts[I][1]), Spec);
      // (a file next to ytool is a resource, a dictionary: RegisterResources)
      // the letter must be in the spec as a letter, not as a value marker
      while (K > 0) and not Odd(K) do
        K := PosEx(LowerCase(Opts[I][1]), Spec, K + 1);
      if K = 0 then
      begin
        WriteLine(Format('warning: %s: unknown option ''%s'', skipped',
          [Opts[0], Opts[I]]));
        continue;
      end;
      V := Copy(Opts[I], 2, MaxInt);
      case Spec[K + 1] of
        '#':
          begin
            OkValue := TryStrToInt(V, N);
            // 0.9.9s: a level out of the codec's range went on silently
            // (-mppa:l9 ran as l5, testillo): said and skipped now
            if OkValue and (LowerCase(Opts[I][1]) = 'l') and
              LevelRange(Opts[0], Lo, Hi) and ((N < Lo) or (N > Hi) or
              (SameText(Opts[0], 'zlib') and (N mod 10 = 0))) then
            begin
              if SameText(Opts[0], 'zlib') then
              begin
                WriteLine(Format('warning: zlib: l%d is not a level and a ' +
                  'memory level, 1 to 9 each, as l68; skipped', [N]));
                continue;
              end;
              WriteLine(Format('warning: %s: level %d is out of %d..%d, ' +
                'skipped', [Opts[0], N, Lo, Hi]));
              continue;
            end;
          end;
        '$':
          try
            OkValue := (V <> '') and (ConvertToBytes(V) >= 0);
          except
            OkValue := False;
          end;
      else
        OkValue := True;
      end;
      if not OkValue then
      begin
        WriteLine(Format('warning: %s: option ''%s'' has a bad value, skipped',
          [Opts[0], Opts[I]]));
        continue;
      end;
      Kept := Kept + SPrecompSep2 + Opts[I];
    end;
    if Result <> '' then
      Result := Result + SPrecompSep1;
    Result := Result + Kept;
  end;
  if Result = '' then
    raise Exception.CreateFmt(SPrecompError1, [Bad]);
  Result := Result + Tail;
end;

// 0.9.9h: -sp<options> went to srep as they were. Some make a .ytp that
// does not decode, with exit 0 (-spindex=: the index goes to another file;
// -spm3: index-LZ, which decodes only by seeking, not through ytool's pipe),
// and others take over what ytool sets (-t, -temp=, --seed). Allowed: what
// tunes matching, memory and checksums (srep 3.99's -h); the rest is skipped
// with a warning, as an unknown -m is.
function SrepOptions(const Cfg: String): String;
const
  Allowed: array [0 .. 18] of String = ('l', 'c', 'a', 'ia-', 'b', 's',
    'dh', 'dc', 'dl', 'd', 'mem', 'vmfile=', 'vmblock=', 'hash=', 'hash-',
    'mmap', 'slp', 'v', 'pc');
var
  List: TStringDynArray;
  I, J: Integer;
  Ok: Boolean;
begin
  Result := '';
  if Cfg = '' then
    exit;
  List := DecodeStr(ReplaceText(Cfg, SPrecompSep3, SPrecompSep2), SPrecompSep2);
  for I := Low(List) to High(List) do
  begin
    if List[I] = '' then
      continue;
    Ok := False;
    for J := Low(Allowed) to High(Allowed) do
      if List[I].StartsWith(Allowed[J]) then
      begin
        Ok := True;
        // -mem and -mmap are allowed, -m<anything else> is srep's method
        // (ytool's -dd#); -d<N> is a dictionary size, -d alone decompresses;
        // -s<N> is a size, -s/-s+/-s- only progress (harmless, allowed)
        if (Allowed[J] = 'd') and ((Length(List[I]) = 1) or
          not CharInSet(List[I][2], ['0' .. '9'])) then
          Ok := False;
        // -v, -v0..2 is verbosity; -verify... is not
        if (Allowed[J] = 'v') and (Length(List[I]) > 1) and
          not CharInSet(List[I][2], ['0' .. '9']) then
          Ok := False;
        break;
      end;
    if Ok then
    begin
      if Result <> '' then
        Result := Result + SPrecompSep2;
      Result := Result + List[I];
    end
    else
      WriteLine(Format('warning: -sp: srep option ''-%s'' is not allowed ' +
        'here (it can make a file that does not decode, or ytool sets it), ' +
        'skipped', [List[I]]));
  end;
end;

// -zsp:ma:<algorithm>[:<level>]: zpaq-std's -ma algorithms, as its
// codecinfo lists them (2.21.0), with their levels and default; each one
// measured through the embedded library (a .ytp made, decoded, compared).
// Left out: bz2 (experimental), sylz/sylzec (plugins of zpaq-std's own).
// 2.23.0 added lz6hc2 (levels 1-15, 9 by default); 2.25.0 renamed it lz6hc
// (lz6hc2 still accepted) and the old lz6hc (LZ5 v1.5 profile) to lz6hc1.
// bzip3 (LGPL) is only in the library ytool-plugins carries.
const
  ZspAlgos: array [0 .. 29] of String = ('zstd:1:22:3', 'brotli:0:11:11',
    'lzma:0:9:6', 'flzma2:1:10:5', 'uflzma2:1:11:5', 'lz:0:9:6', 'bzip2:1:9:9',
    'deflate:0:12:6', 'lizard:10:49:17', 'lz5:1:15:9', 'lz5hc:1:15:9',
    'lz5f:1:15:9', 'snappy:1:2:2', 'lzfse:0:1:1', 'hs:0:2:1', 'bzip3:1:9:9',
    'bsc:1:10:3', 'lzh:1:4:4', 'ppmd:2:32:6', 'kanzi:1:9:2', 'lz6:1:13:7',
    'lz6hc:1:15:9', 'lz6hc1:0:15:0', 'lz6hc2:1:15:9', 'zxc:1:7:3', 'lz4:1:12:9', 'lz4hc:1:12:9', 'lz4f:1:12:9',
    'lzav:0:1:1', '');

// -zsp:ma:list, seen by ytool.dpr before anything is opened
procedure PrintZspAlgorithms;
var
  I: Integer;
  F: TArray<String>;
begin
  WriteLine('-zsp:ma:<algorithm>[:<level>], as -zsp:ma:zstd:19; levels [default]');
  WriteLine('');
  for I := Low(ZspAlgos) to High(ZspAlgos) do
  begin
    if ZspAlgos[I] = '' then
      continue;
    F := ZspAlgos[I].Split([':']);
    // (the old name of lz6hc)
    if F[0] = 'lz6hc2' then
      continue;
    WriteLine(Format('  %-9s %s-%s [%s]%s', [F[0], F[1], F[2], F[3],
      IfThen((F[0] = 'bzip3') and (System.Pos('without bzip3',
      ZpaqStdVersion) > 0), '  only in ytool-plugins', '')]));
  end;
end;

function ZspAlgorithm(const Spec: String): String;
var
  P, F: TArray<String>;
  I, Lo, Hi, Lv: Integer;
  Names: String;
begin
  // Spec: ma:<algorithm>[:<level>]
  P := LowerCase(Spec).Split([':']);
  if (Length(P) < 2) or (Length(P) > 3) or (P[0] <> 'ma') or (P[1] = '') then
    raise Exception.Create('-zsp:ma:<algorithm>[:<level>], as -zsp:ma:zstd:19');
  Names := '';
  for I := Low(ZspAlgos) to High(ZspAlgos) do
  begin
    if ZspAlgos[I] = '' then
      continue;
    F := ZspAlgos[I].Split([':']);
    Names := Names + IfThen(Names <> '', ' ', '') + F[0];
    if F[0] <> P[1] then
      continue;
    Lo := StrToInt(F[1]);
    Hi := StrToInt(F[2]);
    Lv := StrToInt(F[3]);
    if Length(P) = 3 then
      if not TryStrToInt(P[2], Lv) or not InRange(Lv, Lo, Hi) then
        raise Exception.CreateFmt('-zsp:ma:%s: the level is %d to %d (-zsp:ma:%s:%d)',
          [F[0], Lo, Hi, F[0], StrToInt(F[3])]);
    if (F[0] = 'bzip3') and (System.Pos('without bzip3', ZpaqStdVersion) > 0) then
      raise Exception.Create('-zsp:ma:bzip3: bzip3 (LGPL) is not in this ytool; ' +
        'ytool-plugins has it');
    exit(F[0] + ':' + Lv.ToString);
  end;
  raise Exception.CreateFmt('-zsp:ma:%s: zpaq-std has no such algorithm; ' +
    'it has %s', [P[1], Names]);
end;

// -osp / -osrep:...: the OSREP options a user may give, in the form DDParams
// turns into its command line (short ones bare, long ones with one dash:
// "align=16" -> "-align=16" -> " --align=16"). OSREP took anything before
// 0.9.9j: -ospd made it decode, -ospt4 fought ytool's own -t.
function OsrepOptions(const Cfg: String): String;
const
  Short: array [0 .. 5] of String = ('mem', 'b', 'l', 'c', 'a', 'hash');
  Long: array [0 .. 1] of String = ('align=', 'max-distance=');
var
  List: TStringDynArray;
  I, J, Method: Integer;
  S, Item: String;
begin
  Result := '';
  if Cfg = '' then
    exit;
  List := DecodeStr(ReplaceText(Cfg, SPrecompSep3, SPrecompSep2), SPrecompSep2);
  for I := Low(List) to High(List) do
  begin
    S := List[I];
    while S.StartsWith('-') do
      S := S.Substring(1);
    if S = '' then
      continue;
    Item := '';
    if (S.Length = 2) and (S[1] = 'm') and CharInSet(S[2], ['0' .. '7']) then
      Item := S
    else if (S = 'dup') or (S = 'hash-') or S.StartsWith('hash=') then
      Item := S
    else
    begin
      for J := Low(Long) to High(Long) do
        if S.StartsWith(Long[J]) then
          Item := '-' + S;
      if Item = '' then
        for J := Low(Short) to High(Short) do
          if S.StartsWith(Short[J]) and (S.Length > Short[J].Length) and
            CharInSet(S[Short[J].Length + 1], ['0' .. '9']) then
          begin
            Item := S;
            break;
          end;
    end;
    if (Item = '') and (S.Length >= 2) and (S[1] = 'm') and
      CharInSet(S[2], ['0' .. '9']) then
      raise Exception.CreateFmt('OSREP has the methods m0 .. m7, not %s', [S]);
    if Item = '' then
      WriteLine(Format('warning: OSREP option ''%s'' is not allowed here ' +
        '(ytool sets -t, --temp and --seed itself: -t, -seed), skipped', [S]))
    else
    begin
      if Result <> '' then
        Result := Result + SPrecompSep2;
      Result := Result + Item;
    end;
  end;
  // only m3 to m5 have a memory budget. Without m#, OSREP takes m6, or m3 with
  // dup
  List := DecodeStr(Result, SPrecompSep2);
  Method := 6;
  for I := Low(List) to High(List) do
    if List[I] = 'dup' then
      Method := 3;
  for I := Low(List) to High(List) do
    if (List[I].Length = 2) and (List[I][1] = 'm') then
      Method := StrToInt(List[I][2]);
  if not (Method in [3 .. 5]) then
    for I := Low(List) to High(List) do
      if List[I].StartsWith('mem') then
        if Method >= 6 then
          WriteLine(Format('warning: OSREP''s %s has no effect with m%d; ' +
            'max-distance=<size> lowers what decode needs', [List[I], Method]))
        else
          WriteLine(Format('warning: OSREP''s %s has no effect with m%d',
            [List[I], Method]));
end;

// 0.9.9j: -srep[:m#:<srep options>] and -osrep[:m#:<osrep options>], one
// option that chooses the deduplicator and carries its parameters (Wira's
// syntax). The old -dd1..5 / -ddo / -sp / -osp stay, as legacy: given
// together with the new one, they are ignored with a warning.
// srep's block size (-b, in srep's units: none = mb, b, k, m, g) from the
// options, or 0. The archive does not record it, and srep before 4.01 could
// not decode a block above 8 MB through a pipe, which is how ytool runs it:
// precomp made a .ytp that decode refused.
procedure SrepBlockCheck;
var
  List: TStringDynArray;
  I, J: Integer;
  S, U: String;
  N: Int64;
begin
  N := 0;
  List := DecodeStr(SrepCfg, SPrecompSep2);
  for I := Low(List) to High(List) do
    if (List[I].Length > 1) and (List[I][1] = 'b') and
      CharInSet(List[I][2], ['0' .. '9']) then
    begin
      S := List[I].Substring(1);
      J := 1;
      while (J <= S.Length) and CharInSet(S[J], ['0' .. '9']) do
        Inc(J);
      U := LowerCase(S.Substring(J - 1));
      N := StrToInt64Def(Copy(S, 1, J - 1), 0);
      if (U = '') or (U = 'm') or (U = 'mb') then
        N := N shl 20
      else if (U = 'k') or (U = 'kb') then
        N := N shl 10
      else if (U = 'g') or (U = 'gb') then
        N := N shl 30;
    end;
  if N <= 8 shl 20 then
    exit;
  SrepCheckVersion;
  if SrepVer < 0 then
    WriteLine('warning: srep with a block above 8mb needs srep 4.01 or later ' +
      'to decode, and its version could not be read')
  else if SrepVer < 401 then
    raise Exception.CreateFmt('srep %d.%.2d cannot decode a block above 8mb ' +
      'the way ytool runs it (through a pipe): use srep 4.01 or later, or a ' +
      'block of 8mb or less: https://github.com/YadeWira/srep-builds/releases',
      [SrepVer div 100, SrepVer mod 100]);
end;

function DDNewGiven(const ParamArg: TArray<string>): Boolean;
var
  A: String;
begin
  for A in ParamArg do
    if A.StartsWith('-srep', True) or A.StartsWith('-osrep', True) then
      exit(True);
  Result := False;
end;

// 0.9.9p: zpaq-std takes about k x its block per thread when it compresses
// (its own figures, 2.22.1: level 0 2, 1-4 6, 5 13, -ma 7; plus ~20 MB).
// On a machine with many cores and little memory -t50p ran it out of
// memory (TUNIC, -zsp36 -t32: 14 GB). The thread count does not change its
// output, so the threads are lowered to what fits in 70% of the free memory.
function ZspThreads(const Level: String; Ma: Boolean; Threads: Integer): Integer;
var
  L, N, K: Integer;
  Each, Free: Int64;
begin
  Result := Max(1, Threads);
  L := Ord(Level[1]) - Ord('0');
  if Length(Level) > 1 then
    N := StrToIntDef(Copy(Level, 2, 2), 6)
  else if L <= 1 then
    N := 4
  else
    N := 6;
  if Ma then
    K := 7
  else
    case L of
      0: K := 2;
      5: K := 13;
    else
      K := 6;
    end;
  Each := Int64(K) shl (20 + N) + 20 shl 20;
  Free := GetFreeSystemMemory;
  if (Free <= 0) or (Result <= 1) then
    exit;
  if Int64(Result) * Each > Free * 7 div 10 then
  begin
    N := Max(1, Integer(Free * 7 div 10 div Each));
    if (N < Result) and (IsLibrary = False) then
      WriteLine(Format('note: -zsp with %d threads, not %d: each takes ' +
        'about %s and %s is free (the output is the same)', [N, Result,
        UISize(Each), UISize(Free)]));
    Result := Min(Result, N);
  end;
end;

procedure ParseDDNew(const ParamArg: TArray<string>; Encode: Boolean);
var
  I, J, Method: Integer;
  A, Name, Rest, Legacy: String;
  Found: Boolean;
  List: TStringDynArray;
  Opts: String;
begin
  Name := '';
  Rest := '';
  Found := False;
  for I := Low(ParamArg) to High(ParamArg) do
  begin
    A := ParamArg[I];
    if A.StartsWith('-srep', True) or A.StartsWith('-osrep', True) then
    begin
      if A.StartsWith('-srep', True) then
        J := 5
      else
        J := 6;
      if Found and not SameText(Name, A.Substring(0, J)) then
        raise Exception.Create('-srep and -osrep: give one of them');
      Found := True;
      Name := LowerCase(A.Substring(0, J));
      Rest := A.Substring(J);
      if (Rest <> '') and (Rest[1] <> ':') then
        raise Exception.CreateFmt('%s: write %s, or %s:<options> ' +
          '(%s:m3:l64)', [A, Name, Name, Name]);
      Rest := Rest.Substring(1).ToLower;
    end;
  end;
  if not Found then
    exit;
  Legacy := '';
  for I := Low(ParamArg) to High(ParamArg) do
  begin
    A := LowerCase(ParamArg[I]);
    if A.StartsWith('-dd') or A.StartsWith('-sp') or A.StartsWith('-osp') then
      Legacy := Legacy + ' ' + ParamArg[I];
  end;
  if Legacy <> '' then
    WriteLine(Format('warning: %s is given, so%s %s ignored', [Name, Legacy,
      IfThen(Pos(' ', Legacy.Substring(1)) > 0, 'are', 'is')]));
  // method out of the list, the rest is the program's options
  Method := -1;
  Opts := '';
  List := DecodeStr(ReplaceText(Rest, SPrecompSep3, SPrecompSep2), SPrecompSep2);
  for I := Low(List) to High(List) do
  begin
    A := List[I];
    while A.StartsWith('-') do
      A := A.Substring(1);
    if (Name = '-srep') and (A.Length >= 2) and (A[1] = 'm') and
      (CharInSet(A[2], ['0' .. '9', 'x'])) and ((A.Length = 2) or (A.Substring(2) = 'f')) then
    begin
      if A[2] = 'x' then
        Method := SREP_METHOD_MAX
      else
        Method := Ord(A[2]) - Ord('0');
      if Method > SREP_METHOD_MAX then
        raise Exception.CreateFmt('-srep:%s: srep has the methods m0 .. m%d ' +
          '(m6 and m7 are OSREP''s: -osrep:m6)', [A, SREP_METHOD_MAX]);
    end
    else if A <> '' then
    begin
      if Opts <> '' then
        Opts := Opts + SPrecompSep2;
      Opts := Opts + A;
    end;
  end;
  if Name = '-srep' then
  begin
    SrepCfg := SrepOptions(Opts);
    OsrepCfg := '';
    if not Encode then
      exit;
    if Method < 0 then
      Method := 3;
    if SrepLibDLL.DLLLoaded or
      FileExists(ExpandPath(PluginsPath + SREPEXE, True)) then
    begin
      StoreDD := Method;
      if StoreDD > 0 then
        SrepCheckVersion;
    end
    else
    begin
      StoreDD := -1;
      WriteLine(Format('warning: -srep needs "%s" next to ytool; using ' +
        'in-memory dedup (-dd).', [SREPEXE{$IFDEF CPU32} + '" or "' +
        SREPEXE32{$ENDIF}]));
    end;
  end
  else
  begin
    // OSREP's method stays among its options (-m6 is its default)
    SrepCfg := '';
    if not Encode then
    begin
      if Rest <> '' then
        WriteLine('warning: decode: -osrep takes no options (what OSREP ' +
          'needs is in the file), ignored');
      OsrepCfg := '';
      exit;
    end;
    OsrepCfg := OsrepOptions(Rest);
    if OsrepLib.Available or
      FileExists(ExpandPath(PluginsPath + OSREPEXE, True)) then
    begin
      StoreDD := DD_OSREP;
      OsrepCheckVersion;
    end
    else
    begin
      StoreDD := -1;
      WriteLine(Format('warning: -osrep needs "%s" next to ytool; using ' +
        'in-memory dedup (-dd).', [OSREPEXE]));
    end;
  end;
end;

{$IFDEF CPU32}
// 0.9.9am: both programs are called ytool, and which one it was did not show
function Use64Hint: String;
{$IFDEF UNIX}
var
  U: UtsName;
{$ENDIF}
begin
  Result := '';
{$IFDEF UNIX}
  if (FpUname(U) = 0) and (StrPas(PChar(@U.Machine[0])) = 'x86_64') then
    Result := '; the 64-bit ytool (ytool-linux-x64) can use more';
{$ELSE}
  if IsWow64 then
    Result := '; the 64-bit ytool (ytool-windows-x64) can use more';
{$ENDIF}
end;
{$ENDIF}

procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  List: TStringDynArray;
  I, J, DDMethod: Integer;
  I64: Int64;
  S, A, F: String;
  B: Boolean;
begin
  FillChar(Options, SizeOf(TEncodeOptions), 0);
  Options.Depth := 1;
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    I := 0;
    while True do
    begin
      S := ArgParse.AsString('-m', I);
      if S = '' then
        break;
      S := ReplaceStr(S, SPrecompSep3, SPrecompSep2);
      if Options.Method <> '' then
        Options.Method := Options.Method + '+' + S
      else
        Options.Method := S;
      Inc(I);
    end;
    S := ChangeFileExt(ExtractFileName(Utils.GetModuleName), '');
    if FORCEDMETHOD then
      if Options.Method <> '' then
        Options.Method := Options.Method + '+' + S
      else
        Options.Method := S;
    S := ArgParse.AsString('-c', 0, '16mb');
    // Misma guarda que -p: AsString matchea por prefijo, asi que -cfg... cae
    // aca y su resto se evalua como tamaÃ±o. Sin esto -cfgzstd dejaba S='fgzstd'
    // y el evaluador tiraba EParserException.
    if (Length(S) = 0) or (S[1] < '0') or (S[1] > '9') then
      S := '16mb';
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    Options.ChunkSize := EnsureRange(Round(ExpParse.Evaluate(S)),
      4 * 1024 * 1024, $7FFFFFFF);
    // 0.9.9p: said nothing when -c was below its minimum (testillo: -c0)
    if (IsLibrary = False) and (Round(ExpParse.Evaluate(S)) < 4 * 1024 * 1024)
    then
      WriteLine('note: -c is below the smallest chunk: 4 MB is used');
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
{$IFDEF CPU32}
    // 0.9.9g. Every thread holds a chunk: (threads + 1) x -c in one block.
    // At -c128mb on a 64-core machine that was 4.2 GB, past what a 32-bit
    // process can address, and precomp stopped with an access violation.
    // Without -t there are fewer (only slower: the .ytp restores the same);
    // with -t, it says what fits.
    if (Int64(Options.Threads) + 1) * Options.ChunkSize > X86_CHUNK_BUDGET then
    begin
      I := Max(0, X86_CHUNK_BUDGET div Options.ChunkSize - 1);
      if I < 1 then
        raise Exception.CreateFmt('-c%dmb is too big for this ytool, the ' +
          '32-bit one: use at most -c%dmb%s',
          [Options.ChunkSize div (1024 * 1024),
          X86_CHUNK_BUDGET div 2 div (1024 * 1024), Use64Hint]);
      if ArgParse.AsString('-t', 0, #1) <> #1 then
        raise Exception.CreateFmt('-c%dmb with -t%d needs %d MB, more than ' +
          'this ytool, the 32-bit one, can use: at -c%dmb use at most -t%d, ' +
          'or a smaller -c%s',
          [Options.ChunkSize div (1024 * 1024), Options.Threads,
          (Int64(Options.Threads) + 1) * Options.ChunkSize div (1024 * 1024),
          Options.ChunkSize div (1024 * 1024), I, Use64Hint]);
      WriteLine(Format('note: -c%dmb on the 32-bit ytool: %d %s instead ' +
        'of %d (only slower)', [Options.ChunkSize div (1024 * 1024),
        I, IfThen(I = 1, 'thread', 'threads'), Options.Threads]));
      Options.Threads := I;
    end;
{$ENDIF}
    ThrPty := TThreadPriority(EnsureRange(ArgParse.AsInteger('-T', 0,
      Integer(tpNormal)), Integer(tpIdle), Integer(tpTimeCritical)));
    StoreDD := -2;
    I := 0;
    while True do
    begin
      S := ArgParse.AsString('-d', I);
      if S = '' then
        break;
      case S[1] of
        'b':
          begin
            S := S.Substring(1);
            S := ReplaceText(S, 'KB', '* 1024^1');
            S := ReplaceText(S, 'MB', '* 1024^2');
            S := ReplaceText(S, 'GB', '* 1024^3');
            S := ReplaceText(S, 'K', '* 1024^1');
            S := ReplaceText(S, 'M', '* 1024^2');
            S := ReplaceText(S, 'G', '* 1024^3');
            DecodeMemBlock := EnsureRange(Round(ExpParse.Evaluate(S)), 0,
              $7FFFFFFF);
          end;
        'd':
          if DDNewGiven(ParamArg) then
            // -srep/-osrep decide (ParseDDNew, below): -dd* is ignored
          else
          begin
            StoreDD := -1;
            if S.StartsWith('do') then
            begin
              // -ddo: OSREP. Without it next to ytool, the same fallback as
              // srep's: say so and deduplicate in memory.
              // 0.9.9f: OSREP is built in (OsrepLib)
              if OsrepLib.Available or
                FileExists(ExpandPath(PluginsPath + OSREPEXE, True)) then
              begin
                StoreDD := DD_OSREP;
                OsrepCheckVersion;
              end
              else
                WriteLine(Format('%s: -ddo needs "%s" next to ytool; using ' +
                  'in-memory dedup (-dd).', ['warning', OSREPEXE]));
            end
            else if S.Length > 1 then
            begin
              // El numero ES el metodo de srep (-dd3 -> srep -m3f), y srep solo
              // tiene del 0 al 5. Con -dd9 el helper salia con error y quedaba
              // un .ytp de 34 bytes con exit 0. Se valida ANTES de mirar si
              // srep esta: sin srep, -dd9 se aceptaba y degradaba a -dd, y
              // -dd12 se leia como -dd1 (solo se miraba el primer digito).
              DDMethod := StrToIntDef(S.Substring(1), -1);
              if not InRange(DDMethod, 0, SREP_METHOD_MAX) then
                raise Exception.CreateFmt
                  ('-dd%s does not exist: srep has methods 1..%d ' +
                  '(the number is the method: -dd3 = srep -m3f)',
                  [S.Substring(1), SREP_METHOD_MAX]);
              // La degradacion a dedup en memoria era silenciosa: pedias -dd1
              // y obtenias -dd sin una linea de aviso. Si una etapa no puede
              // correr, que se vea.
              // libsrep next to ytool counts as srep (and is used first)
              if SrepLibDLL.DLLLoaded or
                FileExists(ExpandPath(PluginsPath + SREPEXE, True)) then
              begin
                StoreDD := DDMethod;
                if StoreDD > 0 then
                  SrepCheckVersion;
              end
              else
                WriteLine(Format('%s: -dd%s needs "%s" next to ytool; using ' +
                  'in-memory dedup (-dd).', ['warning', S.Substring(1),
                  SREPEXE{$IFDEF CPU32} + '" or "' + SREPEXE32{$ENDIF}]));
            end;
          end;
        'f':
          begin
            S := S.Substring(1);
            S := ReplaceText(S, SPrecompSep3, SPrecompSep2);
            List := DecodeStr(S, SPrecompSep2);
            for J := Low(List) to High(List) do
            begin
              S := List[J];
              if J = 0 then
              begin
                S := ReplaceText(S, 'KB', '* 1024^1');
                S := ReplaceText(S, 'MB', '* 1024^2');
                S := ReplaceText(S, 'GB', '* 1024^3');
                S := ReplaceText(S, 'K', '* 1024^1');
                S := ReplaceText(S, 'M', '* 1024^2');
                S := ReplaceText(S, 'G', '* 1024^3');
                S := ReplaceText(S, 'p', '%');
                S := ReplaceText(S, SPrecompSep3, SPrecompSep2);
                DIFF_TOLERANCE := Max(0.00, ExpParse.Evaluate(S));
              end
              else
              begin
                if List[J].StartsWith('l', False) then
                  DIFF_CLEVEL :=
                    EnsureRange(ConvertToBytes(List[J].Substring(1)), 1, 22);
              end;
            end;
          end;
      else
        if (S[1] in ['0' .. '9']) then
          Options.Depth := EnsureRange(Succ(S.ToInteger), 1, 10);
      end;
      Inc(I);
    end;
    UseDB := True;
    I := 0;
    while True do
    begin
      S := ArgParse.AsString('-l', I);
      if S = '' then
        break;
      case S[1] of
        'm':
          begin
            Options.LowMem := True;
            // 0.9.2: -lm[0..3] low-memory levels; bare -lm is 1. xtool's help
            // says "(0-3) [0]", so -lm0 is the default: off.
            if (Length(S) > 1) and (S[2] in ['0' .. '3']) then
              Options.LowMemLevel := Ord(S[2]) - Ord('0')
            else
              Options.LowMemLevel := 1;
            Options.LowMem := Options.LowMemLevel > 0;
          end;
        // -lz4<lib>, -lzo<lib>: a library for that codec (LZ4DLL, LZODLL)
        'z':
          ;
      else
        // 0.9.9h: -l0, -l11, -lx and a bad :d/:o were accepted without a word,
        // and the .ytp came out with no final compression. Wira: an error.
        if not CharInSet(S[1], ['0' .. '9']) then
          raise Exception.CreateFmt('-l%s: fast-lzma2 takes a level 1 to 10 ' +
            '(-l9, -l9x, -l9x:d256mb:o4)', [S]);
        if not FLZMA2DLL.DLLLoaded then
          raise Exception.Create('-l: fast-lzma2 is not in this ytool');
        S := ReplaceText(S, SPrecompSep3, SPrecompSep2);
        List := DecodeStr(S, SPrecompSep2);
        Options.CThreads := Options.Threads;
        Options.CHighCompress := List[0].EndsWith('x');
        if Options.CHighCompress then
          Options.CLevel := StrToIntDef(Copy(List[0], 1, List[0].Length - 1), 0)
        else
          Options.CLevel := StrToIntDef(List[0], 0);
        if not InRange(Options.CLevel, 1, 10) then
          raise Exception.CreateFmt('-l%s: the level is 1 to 10, with an ' +
            'optional x after it (-l9, -l9x)', [List[0]]);
        Options.COverlap := 2;
        for J := Succ(Low(List)) to High(List) do
        begin
          I64 := -1;
          if (List[J].Length > 1) and CharInSet(List[J][1], ['d', 'o']) then
            try
              I64 := ConvertToBytes(List[J].Substring(1));
            except
              I64 := -1;
            end;
          if (I64 >= FL2_DICTSIZE_MIN) and (I64 <= FL2_DICTSIZE_MAX) and
            (List[J][1] = 'd') then
            Options.CDict := I64
          else if (I64 >= FL2_BLOCK_OVERLAP_MIN) and
            (I64 <= FL2_BLOCK_OVERLAP_MAX) and (List[J][1] = 'o') then
            Options.COverlap := I64
          else
            raise Exception.CreateFmt('-l: ''%s'' is not a fast-lzma2 option: ' +
              ':d<dictionary> %dmb to %dmb, :o<overlap> %d to %d',
              [List[J], FL2_DICTSIZE_MIN div (1024 * 1024), FL2_DICTSIZE_MAX div (1024 * 1024),
              FL2_BLOCK_OVERLAP_MIN, FL2_BLOCK_OVERLAP_MAX]);
        end;
        COMPRESS := 1;
      end;
      Inc(I);
    end;
    I := 0;
    while True do
    begin
      S := ArgParse.AsString('-s', I);
      if S = '' then
      begin
        if ArgParse.AsBoolean('-s', I) then
          // it skipped the call that finds a stream's level too, and no .ytp
          // made with it decoded (up to 0.9.9an)
          WriteLine('warning: -s is ignored: without the check of each ' +
            'stream the .ytp would not decode')
        else
          break;
      end
      else
        case S[1] of
          'p':
            if not DDNewGiven(ParamArg) then
              SrepCfg := SrepOptions(S.Substring(1).ToLower);
        end;
      Inc(I);
    end;
    // -b[expr][:n<count>][:s<size>], read as 0.9.9 does: -b alone, or -b and
    // a value (-bar and -bd are other options). The first field is the share
    // of each codec's candidates to try (5p, 0.1, 1000), then n (matches per
    // stream before stopping) and s (largest stream, a size).
    for A in ParamArg do
    begin
      if not (SameText(A, '-b') or ((Length(A) > 2) and A.StartsWith('-b') and
        CharInSet(A[3], ['0' .. '9', '.', ':']))) then
        continue;
      BRUTE := True;
      J := 0;
      for F in A.Substring(2).Split([':']) do
      begin
        S := F;
        if (J = 0) and (S <> '') then
        begin
          S := ReplaceText(S, 'KB', '* 1024^1');
          S := ReplaceText(S, 'MB', '* 1024^2');
          S := ReplaceText(S, 'GB', '* 1024^3');
          S := ReplaceText(S, 'K', '* 1024^1');
          S := ReplaceText(S, 'M', '* 1024^2');
          S := ReplaceText(S, 'G', '* 1024^3');
          S := ReplaceText(S, 'p', '%');
          BRUTE_FACTOR := Max(0, ExpParse.Evaluate(S));
        end
        else if (Length(S) > 1) and (S[1] = 'n') then
          BRUTE_MATCHES := Max(1, StrToIntDef(S.Substring(1), BRUTE_MATCHES))
        else if (Length(S) > 1) and (S[1] = 's') then
          BRUTE_MAXSIZE := EnsureRange(ConvertToBytes(S.Substring(1)), 1,
            MaxInt);
        Inc(J);
      end;
    end;
    SCANONLY := ArgParse.AsBoolean('-scan');
    if not DDNewGiven(ParamArg) then
      OsrepCfg := OsrepOptions(ArgParse.AsString('-osp', 0, ''));
    SrepSeed := ArgParse.AsString('-seed', 0, '').ToLower;
    if SrepSeed <> '' then
    begin
      // Se valida aca y no alla porque srep ignora en silencio una semilla
      // malformada y vuelve a la aleatoria: el usuario creeria que su build es
      // reproducible cuando no lo es.
      B := Length(SrepSeed) = 64;
      if B then
        for I := 1 to Length(SrepSeed) do
          if not CharInSet(SrepSeed[I], ['0' .. '9', 'a' .. 'f']) then
            B := False;
      if not B then
        raise Exception.CreateFmt
          ('-seed needs exactly 64 hex digits (32 bytes, the size of ' +
          'srep''s VMAC key); got "%s" (%d characters)',
          [SrepSeed, Length(SrepSeed)]);
      // Se le pasa al hijo como variable de entorno, no por la linea de
      // comandos: srep no tiene opcion para esto y agregarla tocaria su parser.
      SetLength(SrepSeedEnv, 1);
      SrepSeedEnv[0] := 'SREP_SEED_HEX=' + SrepSeed;
    end
    else
      SrepSeedEnv := nil;
    ParseDDNew(ParamArg, True);
    if InRange(StoreDD, 1, SREP_METHOD_MAX) then
      SrepBlockCheck;
{$IFDEF CPU64}
    S := ArgParse.AsString('-p', 0, '0mb');
    // AsString hace prefix-match, asi que cualquier flag que empiece con -p cae
    // aca y su resto se toma como tamaÃ±o de cache. Con -pa eso dejaba S='a',
    // que la cadena de ReplaceText no toca y termina evaluandose como un
    // tamaÃ±o invalido: precomp salia con exit 1 y un .ytp de 22 bytes. Si lo
    // que sigue a -p no arranca con digito no es un tamaÃ±o sino otro flag.
    if (Length(S) = 0) or (S[1] < '0') or (S[1] > '9') then
      S := '0mb';
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    S := ReplaceText(S, 'p', '%');
    S := ReplaceText(S, '%', '%*' + GetTotalSystemMemory.ToString);
    B := Pos('%', S) = 0;
    CACHE := Round(ExpParse.Evaluate(S));
    if not B then
      CACHE := Max(0, CACHE - GetUsedSystemMemory);
    if CACHE > Max(0, GetFreeSystemMemory - YTOOL_FREEMEM) then
      CACHE := Max(0, GetFreeSystemMemory - YTOOL_FREEMEM);
{$ELSE}
    CACHE := 0;
{$ENDIF}
    // 0.9.2: low-memory levels (RAM vs speed). N1 already reduces the
    // scanning structures to 1 thread (in EncInit). N2 trims the I/O cache;
    // N3 removes it and forces the minimum ChunkSize. All are valid
    // configurations -> does not affect reversibility.
    if Options.LowMem then
    begin
      if Options.LowMemLevel >= 2 then
        CACHE := CACHE div 4;
      if Options.LowMemLevel >= 3 then
      begin
        CACHE := 0;
        Options.ChunkSize := 4 * 1024 * 1024;
      end;
    end;
    VERBOSE := ArgParse.AsBoolean('-v') and (IsLibrary = False);
    SHOWPROGRESS := ArgParse.AsBoolean('-bar') and (IsLibrary = False);
    OPTIMISE_DEC := ArgParse.AsBoolean('-o');
    FULLSCAN := ArgParse.AsBoolean('-f');
    PATCH_ALL := ArgParse.AsBoolean('-pa');
    // -x<dir> / -X<dir> used to be ignored, silently, when dir did not exist:
    // the run went on and wrote nothing there. Now dir is created, and a dir
    // that cannot be created is an error.
    Options.ExtractDir := ArgParse.AsString('-x');
    if Options.ExtractDir <> '' then
      EXTRACT := True;
    // 0.8.5: -X<dir> extracts ONLY the streams that could not be processed.
    if not EXTRACT then
    begin
      Options.ExtractDir := ArgParse.AsString('-X');
      if Options.ExtractDir <> '' then
      begin
        EXTRACT := True;
        EXTRACT_UNPROCESSED := True;
      end;
    end;
    if EXTRACT and not DirectoryExists(Options.ExtractDir) and
      not ForceDirectories(Options.ExtractDir) then
      raise Exception.CreateFmt('cannot create the folder %s', [Options.ExtractDir]);
    EXTCOMP := ArgParse.AsString('-e');
    if EXTCOMP <> '' then
    begin
      if FindExec(EXTCOMP) = '' then
        raise Exception.CreateFmt('-e: the program %s is not next to ytool ' +
          'nor in PATH', [ExtractExec(EXTCOMP)]);
      COMPRESS := 2;
    end;
    // 0.9.9g: -zsp[level[block]], zpaq-std as the final compressor (COMPRESS
    // = 3): its level 0-5 (bare -zsp: 2), and a second number, the block,
    // 2^n MiB (0-11), as zpaq-std's -m. Threads: ytool's -t.
    // (present or not by a sentinel: AsBoolean reads -zsp0 as false)
    // 0.9.9h: -zsp[#[#]]:ma:<algorithm>[:<level>], one of zpaq-std's
    // algorithms (its -ma) instead of its levels; the block still counts,
    // the level number does not (zpaq-std ignores -m's level with -ma).
    S := ArgParse.AsString('-zsp', 0, #1);
    if S <> #1 then
    begin
      A := '';
      I := System.Pos(':ma', LowerCase(S));
      if I > 0 then
      begin
        A := ZspAlgorithm(Copy(S, I + 1, MaxInt));
        S := Copy(S, 1, I - 1);
      end;
      if S = '' then
        S := '2';
      if not ((Length(S) in [1 .. 3]) and CharInSet(S[1], ['0' .. '5']) and
        ((Length(S) = 1) or (StrToIntDef(Copy(S, 2, 2), -1) in [0 .. 11]))) then
        raise Exception.CreateFmt('-zsp%s: the level is 0 to 5, and an optional ' +
          'block size 0 to 11 after it (-zsp, -zsp4, -zsp36, -zsp:ma:zstd:19)', [S]);
      if (COMPRESS = 1) or (EXTCOMP <> '') then
        raise Exception.Create('-zsp, -l and -e are each a final compression: ' +
          'choose one');
      if not ZpaqStdLib.Available then
        raise Exception.CreateFmt('-zsp needs zpaq-std''s library, %s, next to ytool',
          [ZPAQSTD_LIB]);
      // 32 bits: zpaq-std runs in ytool's own address space (under 4 GB) and
      // takes about 250 MB a thread on top of ytool's own. With 32 threads it
      // ran out of memory now and then (texture.pak, 154 MB, all codecs: 2.9
      // GB alone; 4 runs at once failed); with 8 too, at times. 4 passed
      // every time (2.4 GB), at a cost: 62 s against 39 s with 32.
      ZSPARGS := Format('c -m%s%s -t%d', [S, IfThen(A <> '', ' -ma:' + A, ''),
        ZspThreads(S, A <> '', {$IFDEF CPU32}Min(Options.Threads, 4)
        {$ELSE}Options.Threads{$ENDIF})]);
      // 2.22.1: its progress, for the final stage's bar (same bytes)
      if ZpaqStdHasProgress then
        ZSPARGS := ZSPARGS + ' -progress';
      // 2.22.2: its own count of the threads that fit (the note above stays)
      ZSPARGS := ZSPARGS + ZspMemArg;
      COMPRESS := 3;
    end
    else if (COMPRESS = 1) and (EXTCOMP <> '') then
      raise Exception.Create('-l and -e are each a final compression: choose one');
    // 0.9.7: the reassign stream feature now uses -r (was -a). -r became free when
    // recompress stream was removed in 0.9.1 (see task #18).
    REASSIGN := '';
    SetLength(RMapSrc, 0);
    SetLength(RMapDst, 0);
    for S in ArgParse.AsString('-r').Split([';']) do
      if System.Pos('=', S) > 0 then
      begin
        Insert(Trim(Copy(S, 1, Pred(System.Pos('=', S)))), RMapSrc,
          Length(RMapSrc));
        Insert(ReplaceStr(Trim(Copy(S, Succ(System.Pos('=', S)), MaxInt)),
          SPrecompSep3, SPrecompSep2), RMapDst, Length(RMapDst));
      end
      else if Trim(S) <> '' then
        REASSIGN := IfThen(REASSIGN = '', '', REASSIGN + SPrecompSep1) +
          ReplaceStr(Trim(S), SPrecompSep3, SPrecompSep2);
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
  if VERBOSE or EXTRACT then
    Options.Threads := 1;
  Options.Method := CheckMethods(Options.Method);
end;

procedure Parse(ParamArg: TArray<string>; out Options: TDecodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  I: Integer;
  S: String;
  B: Boolean;
  I64: Int64;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    Options.Method := ArgParse.AsString('-m');
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
    Options.DThreads := Options.Threads;
    ThrPty := TThreadPriority(EnsureRange(ArgParse.AsInteger('-T', 0,
      Integer(tpNormal)), Integer(tpIdle), Integer(tpTimeCritical)));
    S := ArgParse.AsString('-dm', 0, '75p');
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    S := ReplaceText(S, 'p', '%');
    S := ReplaceText(S, '%', '%*' + GetTotalSystemMemory.ToString);
    B := Pos('%', S) = 0;
    Options.DedupSysMem := Max(0, Round(ExpParse.Evaluate(S)));
    if B then
      Options.DedupSysMem := -Options.DedupSysMem;
    if not DDNewGiven(ParamArg) then
      SrepCfg := SrepOptions(ArgParse.AsString('-sp', 0, '').ToLower);
    OsrepCfg := '';
    ParseDDNew(ParamArg, False);
    // -seed<hex>: semilla fija para srep. Se valida aca y no alla porque srep
    // ignora en silencio una semilla malformada (vuelve a la aleatoria), y
    // entonces el usuario creeria que su build es reproducible cuando no lo es.
{$IFDEF CPU64}
    S := ArgParse.AsString('-p', 0, '0mb');
    // AsString hace prefix-match, asi que cualquier flag que empiece con -p cae
    // aca y su resto se toma como tamaÃ±o de cache. Con -pa eso dejaba S='a',
    // que la cadena de ReplaceText no toca y termina evaluandose como un
    // tamaÃ±o invalido: precomp salia con exit 1 y un .ytp de 22 bytes. Si lo
    // que sigue a -p no arranca con digito no es un tamaÃ±o sino otro flag.
    if (Length(S) = 0) or (S[1] < '0') or (S[1] > '9') then
      S := '0mb';
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    S := ReplaceText(S, 'p', '%');
    S := ReplaceText(S, '%', '%*' + GetTotalSystemMemory.ToString);
    B := Pos('%', S) = 0;
    CACHE := Round(ExpParse.Evaluate(S));
    if not B then
      CACHE := Max(0, CACHE - GetUsedSystemMemory);
    if CACHE > Max(0, GetFreeSystemMemory - YTOOL_FREEMEM) then
      CACHE := Max(0, GetFreeSystemMemory - YTOOL_FREEMEM);
{$ELSE}
    CACHE := 0;
{$ENDIF}
    VERBOSE := ArgParse.AsBoolean('-v') and (IsLibrary = False);
    SHOWPROGRESS := ArgParse.AsBoolean('-bar') and (IsLibrary = False);
    EXTCOMP := ArgParse.AsString('-e');
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
  if VERBOSE then
    Options.Threads := 1;
end;

type
  TCommonVarsEnc = record
    MemStream: TArray<TMemoryStream>;
    DataStore: TDataStore;
    MemOutput1, MemOutput2, MemOutput3: TArray<TMemoryStreamEx>;
    // 0.9.9af: what the codecs' Process give (patches, preflate's data). It
    // went to MemOutput1, whose streams other threads read: when it grew,
    // they read freed memory. Under ThreadSync, for EncData reads it too.
    MemPatch: TArray<TMemoryStreamEx>;
    CurPos1, CurPos2, CurPosP: TArray<Int64>;
    CurTransfer: TArray<String>;
    InfoStore1: TArray<TListEx<TEncodeSI>>;
    InfoStore2: TArray<TArray<TListEx<TFutureSI>>>;
    ISIndex: TArray<Boolean>;
    StrIdx: TArray<Integer>;
    DepthIdx1, DepthIdx2: TArray<Integer>;
  end;

var
  DBInfo: TArray<TArray<TDatabase>>;
  DBCount: TArray<Integer>;
  DDInfo1: TArray<TArray<TDuplicate1>>;
  DDInfo2: TArray<Int64>;
  DDCount1: TArray<Integer>;
  DDList1: TArray<Int64>;
  DDIndex, DDInit: Integer;
  // 0.8.3: live counts to grow DDList1/DDInfo2 geometrically. Length(array) becomes
  // the CAPACITY; it is trimmed to the count (SetLength) before consuming them at finalization.
  DDList1Count, DDInfo2Count: Integer;
  ComVars1: TArray<TCommonVarsEnc>;
  Tasks: TArray<TTask>;
  CurCodec: TArray<Byte>;
  CurDepth: TArray<Integer>;
  // in a codec's Process: PrecompOutput1 writes to MemPatch
  InProcess: TArray<Boolean>;
  // Verificacion del stream restaurado contra el digest del header. Se hace
  // incremental porque en el camino no-MT los bytes se escriben directo al
  // stream de salida y nunca quedan en un buffer contiguo que se pueda hashear
  // despues.
  // XXH3's state must be 64-byte aligned (its C struct says so, and the SSE2
  // code relies on it): FPC's heap gives 16 on x86-64 but only 8 on i386,
  // where an array of records crashed in XXH3_128bits_reset. So each state
  // lives in its own block, aligned by hand; VerifyMem keeps what to free.
  VerifySt: TArray<PXXH3_state_t>;
  VerifyMem: TArray<Pointer>;
  VerifyOn: TArray<Boolean>;
  // 0.9.9d: bytes the codec gave for the stream being restored; they have to
  // be the stream's OldSize (see Restore)
  RestoredBytes: TArray<Int64>;
  ThrIdx: TArray<Integer>;
  WorkStream: TArray<TMemoryStreamEx2>;
  WorkLastSize: TArray<NativeInt>;
  Scanned1, Scanned2, Processed, Helping: TArray<Boolean>;
  DoScan2: Boolean;
  LogInt: Integer;
  LogInt64: Int64;
  LogPtr: Pointer;
  // -x/-X: PrecompLogProcess runs once per ATTEMPT (every level a codec tries),
  // so it only records what to extract; Process writes the file once, after the
  // stream's final outcome is known. Threads are forced to 1 when extracting.
  ExtCodec: String;
  ExtSize: Integer;
  // 0.9.9 "detailed stream composition": one row per codec:level, in order of
  // first appearance, as xtool prints it ("- zlib:l98 = 2 (49.51%)"). The
  // percentage is the streams' own size (OldSize) over the input size.
  CompNames: TArray<String>;
  CompCounts: TArray<Integer>;
  CompSizes: TArray<Int64>;
  // Where each row's first stream sits (depth, then offset), so the rows come
  // out in file order whatever order the threads finish in.
  CompFirst: TArray<Int64>;
  // Not GlobalSync: EncFree frees that before the stats thread's last refresh.
  CompSync: TCriticalSection;

threadvar
  // Label of the attempt that succeeded, set by PrecompLogProcess on the
  // thread that runs the codec; Process reads it right after the call.
  CompLabel: String;

function CompAdd(const Name: String; Size: Integer; First: Int64): Integer;
var
  I: Integer;
begin
  CompSync.Acquire;
  try
    Result := -1;
    for I := Low(CompNames) to High(CompNames) do
      if CompNames[I] = Name then
      begin
        Result := I;
        break;
      end;
    if Result < 0 then
    begin
      Result := Length(CompNames);
      SetLength(CompNames, Succ(Result));
      SetLength(CompCounts, Succ(Result));
      SetLength(CompSizes, Succ(Result));
      SetLength(CompFirst, Succ(Result));
      CompNames[Result] := Name;
      CompFirst[Result] := First;
      CompCounts[Result] := 0;
      CompSizes[Result] := 0;
    end;
    Inc(CompCounts[Result]);
    Inc(CompSizes[Result], Size);
    if First < CompFirst[Result] then
      CompFirst[Result] := First;
    Inc(Result);
  finally
    CompSync.Release;
  end;
end;

procedure CompSub(Comp, Size: Integer);
begin
  if Comp <= 0 then
    exit;
  CompSync.Acquire;
  try
    Dec(CompCounts[Pred(Comp)]);
    Dec(CompSizes[Pred(Comp)], Size);
  finally
    CompSync.Release;
  end;
end;

var
  // decode: the methods the .ytp names that this ytool does not have
  DecMissing: TStringDynArray;

procedure CodecInit(Count: Integer; Method: String; Strict: Boolean = True);
var
  I, X, Y: Integer;
  S: String;
  List: TStringDynArray;
begin
  for X := Low(Codecs) to High(Codecs) do
    for Y := Low(Codecs[X].Names) to High(Codecs[X].Names) do
      Insert(Codecs[X].Names[Y], List, Length(List));
  I := 0;
  while PrecompGetCodec(PChar(Method), I, False) <> '' do
  begin
    S := PrecompGetCodec(PChar(Method), I, False);
    if IndexText(PrecompGetCodec(PChar(Method), I, False), List) < 0 then
      // Decode reads the method list from the container, and it names every
      // method the encode had (an INI plugin's codec among them) whether
      // a stream used it or not. Stopping there made a container nothing
      // in it needed the method for undecodable ("Method 'x' not found",
      // exit 1, no output). xtool 0.8.x: "executable plugins are no longer
      // required when decoding if they were never used". A stream that does
      // need it still fails, in its own Restore.
      if Strict then
        raise Exception.CreateFmt(SPrecompError1, [S])
      else
      begin
        Insert(S, DecMissing, Length(DecMissing));
        WriteLine(Format('warning: method ''%s'' is not available; only '
          + 'streams that used it would need it', [S]));
      end;
    Inc(I);
  end;
  for X := Low(Codecs) to High(Codecs) do
  begin
    S := '';
    for Y := Low(Codecs[X].Names) to High(Codecs[X].Names) do
    begin
      I := 0;
      while PrecompGetCodec(PChar(Method), I, False) <> '' do
      begin
        if SameText(PrecompGetCodec(PChar(Method), I, False), Codecs[X].Names[Y])
        then
          S := S + PrecompGetCodec(PChar(Method), I, True) + SPrecompSep1;
        Inc(I);
      end;
    end;
    SetLength(S, Length(S) - 1);
    for I := Low(CurCodec) to High(CurCodec) do
    begin
      CurCodec[I] := X;
      CurDepth[I] := 0;
    end;
    Codecs[X].Initialised := Codecs[X].Init(PChar(S), Count, @PrecompFunctions);
  end;
end;

procedure CodecFree(Count: Integer);
var
  I, X: Integer;
begin
  for I := Low(CurCodec) to High(CurCodec) do
  begin
    CurCodec[I] := 0;
    CurDepth[I] := 0;
  end;
  for I := Low(Codecs) to High(Codecs) do
    if Codecs[I].Initialised then
    begin
      Codecs[I].Free(@PrecompFunctions);
      Codecs[I].Initialised := False;
    end;
end;

function PrecompAllocator(Instance: Integer; Size: Integer): Pointer;
var
  LSize: NativeInt;
begin
  if Size < 0 then
    LSize := WorkLastSize[Instance] + Abs(Size)
  else
    LSize := Size;
  if WorkStream[Instance].Size < LSize then
    WorkStream[Instance].Size := LSize;
  if Size < 0 then
  begin
    Result := PByte(WorkStream[Instance].Memory) + WorkLastSize[Instance];
    Inc(WorkLastSize[Instance], Abs(Size));
  end
  else
  begin
    Result := WorkStream[Instance].Memory;
    WorkLastSize[Instance] := Size;
  end;
end;

function PrecompReadFuture(Index: Integer; Position: NativeInt; Buffer: Pointer;
  Count: Integer): Integer;
var
  X: NativeInt;
begin
  Result := 0;
  with ComVars1[CurDepth[Index]] do
  begin
    if CurDepth[Index] > 0 then
    begin
      X := TDataStore2(ComVars1[CurDepth[Index]].DataStore).ActualSize(Index);
      if Position < X then
      begin
        X := Min(X - Position, Count);
        Move(TDataStore2(ComVars1[CurDepth[Index]].DataStore).Slot(Index)
          .Memory^, Buffer^, X);
        Result := X;
      end;
    end
    else
      Result := TDataStore1(ComVars1[CurDepth[Index]].DataStore).
        Read(Index, Position, Buffer^, Count);
  end;
end;

procedure PrecompLogScan1(Codec: PChar; Position: Int64;
  InSize, OutSize: Integer);
var
  S: String;
begin
  if not VERBOSE then
    exit;
  with ComVars1[CurDepth[0]] do
  begin
    if OutSize < 0 then
      S := '(%d)'
    else
      S := '(%d >> %d)';
    if (OutSize > 0) and (Position < DataStore.Size(0)) and
      (MemOutput1[0].Position - CurPos1[0] = OutSize) then
      WriteLine(Format('[%d] Actual %s stream found at %s ' + S,
        [CurDepth[0], Codec, (DataStore.Position(0) + Position).ToHexString,
        InSize, OutSize]))
    else
      WriteLine(Format('[%d] Possible %s stream located at %s ' + S,
        [CurDepth[0], Codec, (DataStore.Position(0) + Position).ToHexString,
        InSize, OutSize]));
  end;
end;

procedure PrecompLogScan2(Codec: PChar; InSize, OutSize: Integer);
var
  S: String;
begin
  if not VERBOSE then
    exit;
  if OutSize < 0 then
    S := '(%d)'
  else
    S := '(%d >> %d)';
  WriteLine(Format('[%d] Confirmed %s stream at %s ' + S, [CurDepth[0], Codec,
    LogInt64.ToHexString, InSize, OutSize]));
end;

procedure PrecompLogProcess(Codec, Method: PChar; Size1, Size2, Size3: Integer;
  Status: Boolean);
var
  S1, S2: String;
begin
  if VERBOSE then
  begin
    if Size2 < 0 then
      S1 := '(%d)'
    else if Size3 < 0 then
      S1 := '(%d >> %d)'
    else
      S1 := '(%d >> %d >> %d)';
    if Status then
      S2 := '[%d] Processed %s stream at %s ' + S1 +
        IfThen(String(Method) <> '', ' using ' + String(Method), '') +
        ' successfully'
    else
      S2 := '[%d] Processing %s stream at %s ' + S1 +
        IfThen(String(Method) <> '', ' using ' + String(Method), '') +
        ' has failed';
    WriteLine(Format(S2, [CurDepth[0], Codec, LogInt64.ToHexString, Size1,
      Size2, Size3]));
  end;
  if Status then
  begin
    // xtool labels a row with the codec and the first field of its
    // parameters: "l98:w15" -> "zlib:l98".
    S1 := String(Method);
    if System.Pos(':', S1) > 0 then
      S1 := Copy(S1, 1, Pred(System.Pos(':', S1)));
    CompLabel := String(Codec) + IfThen(S1 <> '', ':' + S1, '');
  end;
  if EXTRACT and (CurDepth[0] = 0) then
  begin
    ExtCodec := String(Codec);
    ExtSize := Size1;
  end;
end;

procedure PrecompLogRestore(Codec, Method: PChar; Size1, Size2, Size3: Integer;
  Status: Boolean);
var
  S1, S2: String;
begin
  if not VERBOSE then
    exit;
  if Size2 < 0 then
    S1 := '(%d)'
  else if Size3 < 0 then
    S1 := '(%d >> %d)'
  else
    S1 := '(%d >> %d >> %d)';
  if Status then
    S2 := '[%d] Restored %s stream at %s ' + S1 + IfThen(String(Method) <> '',
      ' using ' + String(Method), '') + ' successfully'
  else
    S2 := '[%d] Restoring %s stream at %s ' + S1 + IfThen(String(Method) <> '',
      ' using ' + String(Method), '') + ' has failed';
  WriteLine(Format(S2, [CurDepth[0], Codec, LogInt64.ToHexString, Size1,
    Size2, Size3]));
end;

procedure PrecompLogPatch1(OldSize, NewSize, PatchSize: Integer;
  Status: Boolean);
var
  S: String;
begin
  if Status then
  begin
    AtomicIncrement(EncInfo.PatchCount);
    Inc(EncInfo.PatchSize, PatchSize);
  end;
  if not VERBOSE then
    exit;
  if Status then
    S := '[%d] - Patched stream at %s (%d >> %d) [%d] successfully'
  else
    S := '[%d] - Patching stream at %s (%d >> %d) [%d] has failed';
  WriteLine(Format(S, [CurDepth[0], LogInt64.ToHexString, OldSize, NewSize,
    PatchSize]));
end;

procedure PrecompLogPatch2(OldSize, NewSize, PatchSize: Integer;
  Status: Boolean);
var
  S: String;
begin
  if not VERBOSE then
    exit;
  if Status then
    S := '[%d] - Patched stream at %s (%d >> %d) [%d] successfully'
  else
    S := '[%d] - Patching stream at %s (%d >> %d) [%d] has failed';
  WriteLine(Format(S, [CurDepth[0], LogInt64.ToHexString, OldSize, NewSize,
    PatchSize]));
end;

procedure PrecompOutput1(Instance: Integer; const Buffer: Pointer;
  Size: Integer);
begin
  with ComVars1[CurDepth[Instance]] do
  begin
    if InProcess[Instance] then
    begin
      ThreadSync[Instance].Acquire;
      try
        if Assigned(Buffer) and (Size >= 0) then
          MemPatch[Instance].WriteBuffer(Buffer^, Size)
        else
          MemPatch[Instance].Position := CurPosP[Instance];
      finally
        ThreadSync[Instance].Release;
      end;
      exit;
    end;
    if Assigned(Buffer) and (Size >= 0) then
      MemOutput1[Instance].WriteBuffer(Buffer^, Size)
    else
      MemOutput1[Instance].Position := CurPos1[Instance];
  end;
end;

function PrecompGetCodecIndex(Codec: PChar; Index: PByte;
  Option: PInteger): Boolean;
var
  I, X, Y: Integer;
  S: String;
begin
  Result := False;
  I := 0;
  while PrecompGetCodec(Codec, I, False) <> '' do
  begin
    for X := Low(Codecs) to High(Codecs) do
    begin
      for Y := Low(Codecs[X].Names) to High(Codecs[X].Names) do
        if SameText(PrecompGetCodec(Codec, I, False), Codecs[X].Names[Y]) then
        begin
          Index^ := X;
          S := PrecompGetCodec(Codec, I, True);
          if Codecs[X].Initialised then
            if Codecs[X].Parse(PChar(S), Option, @PrecompFunctions) then
            begin
              Result := True;
              break;
            end;
        end;
      if Result then
        break;
    end;
    Inc(I);
  end;
end;

procedure PrecompAddStream(Instance: Integer; Info: PStrInfo1; Codec: PChar;
  Reserved: Pointer);
var
  SI1: TEncodeSI;
  SI2: TFutureSI;
  LValid: Boolean;
  LCodec: Byte;
  LOption: Integer;
  I: Integer;
begin
  if CurDepth[Instance] > 0 then
    Inc(Info^.Position, Integer.Size);
  with ComVars1[CurDepth[Instance]] do
  begin
    if (Info^.Position < 0) then
    begin
      MemOutput1[Instance].Position := CurPos1[Instance];
      exit;
    end;
    if Codec <> '' then
    begin
      LValid := PrecompGetCodecIndex(Codec, @LCodec, @LOption);
      if not LValid then
      begin
        MemOutput1[Instance].Position := CurPos1[Instance];
        exit;
      end
      else if LCodec = CurCodec[Instance] then
        LOption := Info^.Option;
    end
    else
    begin
      LCodec := CurCodec[Instance];
      LOption := Info^.Option;
    end;
    // A stream must also end inside the data that is really there. A codec
    // that reported a wrong size (lz4's scan kept the previous attempt's
    // sizes when the decoder raised) made the container hash and store the
    // zeros past the end of the input, and decode then wrote them out:
    // decode(precomp(x)) was x plus 50,285 zero bytes. Only for a stream
    // whose output is already here (the branch below that hashes it from
    // memory now); a future stream is read from the input later.
    if (CurDepth[Instance] = 0) and (Info^.NewSize > 0) and
      (MemOutput1[Instance].Position - CurPos1[Instance] = Info^.NewSize) and
      ((Info^.OldSize <= 0) or (Info^.Position + Info^.OldSize >
      DataStore.ActualSize(Instance))) then
    begin
      MemOutput1[Instance].Position := CurPos1[Instance];
      exit;
    end;
    if (Info^.NewSize > 0) and (Info^.Position < DataStore.Size(Instance)) and
      (MemOutput1[Instance].Position - CurPos1[Instance] = Info^.NewSize) and
      (MemOutput1[Instance].Position - CurPos1[Instance] < Integer.MaxValue)
    then
    begin
      AtomicIncrement(EncInfo.Count);
      // -scan's tally point: this branch is the real "a stream was just
      // accepted" moment (see the comment by SCANONLY's declaration for why
      // PrecompLogScan1's -v display text looked like the right hook, but
      // isn't -- its Actual/Possible split doesn't reliably match this).
      if SCANONLY then
        AtomicIncrement(ScanCount);
      SetLength(SI1.DepthStreams, 0);
      FillChar(SI1, SizeOf(TEncodeSI), 0);
      SI1.ActualPosition := Info^.Position;
      SI1.StorePosition := CurPos1[Instance];
      SI1.OldSize := Info^.OldSize;
      SI1.NewSize := Info^.NewSize;
      SI1.Resource := Info^.Resource;
      SI1.Thread := Instance;
      SI1.Codec := LCodec;
      SI1.Scan2 := False;
      SI1.Option := LOption;
      PrecompHash('xxh3_128', PByte(DataStore.Slot(Instance).Memory) +
        SI1.ActualPosition, SI1.OldSize, @SI1.Checksum, SizeOf(SI1.Checksum));
      SI1.Status := Info^.Status;
      DepthIdx1[Instance] := -1;
      DepthIdx2[Instance] := InfoStore1[Instance].Add(SI1);
    end
    else if (MemOutput1[Instance].Position - CurPos1[Instance] <
      Integer.MaxValue) then
    begin
      MemOutput1[Instance].Position := CurPos1[Instance];
      SetLength(SI2.DepthStreams, 0);
      FillChar(SI2, SizeOf(TFutureSI), 0);
      SI2.Position := DataStore.Position(Instance) + Info^.Position;
      SI2.OldSize := Info^.OldSize;
      SI2.NewSize := Info^.NewSize;
      SI2.Resource := Info^.Resource;
      SI2.Codec := LCodec;
      SI2.Scan2 := True;
      SI2.Option := LOption;
      SI2.Status := Info^.Status;
      if CurDepth[Instance] = 0 then
        I := (SI2.Position div IntArray[0]) mod IntArray[1]
      else
        I := Instance;
      ThreadSync[I].Acquire;
      try
        DepthIdx1[Instance] := I;
        DepthIdx2[Instance] := InfoStore2[I, ISIndex[I].ToInteger].Add(SI2);
      finally
        ThreadSync[I].Release;
      end;
    end;
    CurPos1[Instance] := MemOutput1[Instance].Position;
  end;
end;

procedure PrecompAddDepthStream(Instance: Integer; Position: Int64;
  OldSize, NewSize: Integer; Codec: PChar; Option, Resource: Integer);
var
  I, X: Integer;
  LValid: Boolean;
  LCodec: Byte;
  LOption: Integer;
  SI1: TEncodeSI;
  SI2: TFutureSI;
begin
  with ComVars1[CurDepth[Instance]] do
  begin
    if Codec <> '' then
    begin
      LValid := PrecompGetCodecIndex(Codec, @LCodec, @LOption);
      if not LValid then
        exit
      else if LCodec = CurCodec[Instance] then
        LOption := Option;
    end
    else
    begin
      LCodec := CurCodec[Instance];
      LOption := Option;
    end;
    if DepthIdx2[Instance] >= 0 then
    begin
      if DepthIdx1[Instance] < 0 then
      begin
        SI1 := InfoStore1[Instance][DepthIdx2[Instance]];
        X := Length(SI1.DepthStreams);
        SetLength(SI1.DepthStreams, Succ(X));
        SI1.DepthStreams[X].Position := Position;
        SI1.DepthStreams[X].OldSize := OldSize;
        SI1.DepthStreams[X].NewSize := NewSize;
        SI1.DepthStreams[X].Resource := Resource;
        SI1.DepthStreams[X].Codec := LCodec;
        SI1.DepthStreams[X].Option := LOption;
        InfoStore1[Instance][DepthIdx2[Instance]] := SI1;
      end
      else
      begin
        I := DepthIdx1[Instance];
        ThreadSync[I].Acquire;
        try
          SI2 := InfoStore2[I, ISIndex[I].ToInteger][DepthIdx2[Instance]];
          X := Length(SI2.DepthStreams);
          SetLength(SI2.DepthStreams, Succ(X));
          SI2.DepthStreams[X].Position := Position;
          SI2.DepthStreams[X].OldSize := OldSize;
          SI2.DepthStreams[X].NewSize := NewSize;
          SI2.DepthStreams[X].Resource := Resource;
          SI2.DepthStreams[X].Codec := LCodec;
          SI2.DepthStreams[X].Option := LOption;
          InfoStore2[I, ISIndex[I].ToInteger][DepthIdx2[Instance]] := SI2;
        finally
          ThreadSync[I].Release;
        end;
      end;
    end;
  end;
end;

procedure PrecompTransfer(Instance: Integer; Codec: PChar);
begin
  with ComVars1[CurDepth[Instance]] do
    CurTransfer[Instance] := String(Codec);
end;

function PrecompStorage(Instance: Integer; Size: PInteger): Pointer;
begin
  with ComVars1[CurDepth[Instance]] do
  begin
    if InProcess[Instance] then
    begin
      Size^ := MemPatch[Instance].Position - CurPosP[Instance];
      Result := PByte(MemPatch[Instance].Memory) + CurPosP[Instance];
      exit;
    end;
    Size^ := MemOutput1[Instance].Position - CurPos1[Instance];
    Result := PByte(MemOutput1[Instance].Memory) + CurPos1[Instance];
  end;
end;

function PrecompAddResourceEx(Data: Pointer; Size: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  GlobalSync.Acquire;
  try
    EnterCriticalSection(ResLock);
    try
      // 0.9.9ah: one added by a plugin's Init is in the header, and Init adds
      // it again here: a second one moved the indices of all that came after
      if ResDecode then
        for I := Low(Resources) to High(Resources) do
          if (Resources[I].Size = Size) and
            (Copy(Resources[I].Name, 1, 6) <> 'ytool:') and
            CompareMem(Resources[I].Data, Data, Size) then
            exit(I);
      if not ResourceFits(Size) then
        exit;
      I := Length(Resources);
      SetLength(Resources, Succ(I));
      Resources[I].Name := Utils.Hash32(0, Data, Size).ToHexString;
      Resources[I].Size := Size;
      GetMem(Resources[I].Data, Resources[I].Size);
      Move(Data^, Resources[I].Data^, Resources[I].Size);
      Result := I;
    finally
      LeaveCriticalSection(ResLock);
    end;
  finally
    GlobalSync.Release;
  end;
end;

function CheckDB(StreamInfo: TEncodeSI; Database: PDatabase): Boolean;
var
  A: Word;
  I: Integer;
  LCount: Integer;
  DB: PDatabase;
begin
  Result := False;
  Move(StreamInfo.Checksum, A, A.Size);
  // 0.9.9af: locked, AddDB on another thread may move the array
  GlobalSync.Acquire;
  try
    LCount := DBCount[A];
    for I := 0 to LCount - 1 do
    begin
      DB := @DBInfo[A, I];
      if (DB^.Size = StreamInfo.OldSize) and CompareMem(@DB^.Checksum,
        @StreamInfo.Checksum, SizeOf(DB^.Checksum)) then
      begin
        // 0.9.9ao: an FSB5 sound's channels and rate are not in its bytes: the
        // same ones with others are another stream (which was first depended
        // on the threads)
        if (DB^.Codec = StreamInfo.Codec) and (DB^.Option <> StreamInfo.Option)
          and (@Codecs[DB^.Codec].Process = @PrecompMedia.Codec.Process) and
          (GetBits(DB^.Option, 0, 3) = FSB_CODEC) then
          continue;
        if Assigned(Database) then
          Move(DB^, Database^, SizeOf(TDatabase));
        Result := True;
        break;
      end;
    end;
  finally
    GlobalSync.Release;
  end;
end;

procedure AddDB(StreamInfo: TEncodeSI);
var
  A: Word;
  I: Integer;
  DB: TDatabase;
begin
  Move(StreamInfo.Checksum, A, A.Size);
  if not CheckDB(StreamInfo, nil) then
  begin
    GlobalSync.Acquire;
    try
      DB.Size := StreamInfo.OldSize;
      DB.Codec := StreamInfo.Codec;
      DB.Option := StreamInfo.Option;
      DB.Resource := StreamInfo.Resource;
      Move(StreamInfo.Checksum, DB.Checksum, SizeOf(DB.Checksum));
      DB.Status := StreamInfo.Status;
      // 0.8.3: same as DDInfo1 â geometric growth; the live count is DBCount[A]
      // (the consumer at ~2410 writes DBInfo[W,K] for K:=0..DBCount[W]-1, does not use Length).
      if DBCount[A] >= Length(DBInfo[A]) then
        SetLength(DBInfo[A], Max(4, Length(DBInfo[A]) * 2));
      DBInfo[A][DBCount[A]] := DB;
      Inc(DBCount[A]);
    finally
      GlobalSync.Release;
    end;
  end;
end;

function CheckDD(StreamInfo: TEncodeSI; Database: PDuplicate1;
  Index: PInteger): Boolean;
var
  A: Word;
  I: Integer;
  LCount: Integer;
  DD: PDuplicate1;
begin
  Result := False;
  Move(StreamInfo.Checksum, A, A.Size);
  LCount := DDCount1[A];
  for I := 0 to LCount - 1 do
  begin
    DD := @DDInfo1[A, I];
    if (DD^.Size = StreamInfo.OldSize) and CompareMem(@DD^.Checksum,
      @StreamInfo.Checksum, SizeOf(DD^.Checksum)) then
    begin
      if Assigned(Database) then
        Move(DD^, Database^, SizeOf(TDuplicate1));
      if Assigned(Index) then
        Index^ := I;
      Result := True;
      break;
    end;
  end;
end;

function FindDD(StreamInfo: TEncodeSI; Index1, Index2, Count: PInteger)
  : Boolean;
var
  A: Word;
  I: Integer;
  DD: PDuplicate1;
begin
  Result := False;
  if CheckDD(StreamInfo, nil, @I) then
  begin
    Move(StreamInfo.Checksum, A, A.Size);
    DD := @DDInfo1[A, I];
    if Assigned(Index1) then
      Index1^ := DD^.Index1;
    if Assigned(Index2) then
      Index2^ := DD^.Index2;
    if Assigned(Count) then
      Count^ := DD^.Count;
    Result := True;
  end;
end;

function FindOrAddDD(StreamInfo: TEncodeSI;
  Index1, Index2, Count: PInteger): Boolean;
var
  A: Word;
  I: Integer;
  DD: TDuplicate1;
  I64: Int64;
begin
  Result := False;
  Inc(DDIndex);
  Move(StreamInfo.Checksum, A, A.Size);
  if not CheckDD(StreamInfo, nil, @I) then
  begin
    Inc(DDInit);
    DD.Size := StreamInfo.OldSize;
    Move(StreamInfo.Checksum, DD.Checksum, SizeOf(DD.Checksum));
    DD.Index1 := DDIndex;
    DD.Index2 := DDInit;
    DD.Count := 0;
    // 0.8.3 (faster encode): FPC's Insert reallocates to the EXACT size on each
    // append (no slack) => N insertions into a bucket are O(N^2). Geometric
    // growth: the bucket's live count is DDCount1[A] (CheckDD iterates 0..DDCount1[A]-1
    // and the serializer indexes via DDList1.Hi, both = DDCount1; nobody reads Length(DDInfo1[A]))
    // => over-allocating capacity is invisible to the output. Write slot = DDCount1[A].
    I := DDCount1[A];
    if I >= Length(DDInfo1[A]) then
      SetLength(DDInfo1[A], Max(4, Length(DDInfo1[A]) * 2));
    DDInfo1[A][I] := DD;
    Int64Rec(I64).Words[0] := A;
    Int64Rec(I64).Hi := DDCount1[A];
    // 0.8.3: DDList1 grows geometrically (live count DDList1Count); it is trimmed before
    // consuming it at finalization (Low/High/Length at ~2436-2459).
    if DDList1Count >= Length(DDList1) then
      SetLength(DDList1, Max(8, Length(DDList1) * 2));
    DDList1[DDList1Count] := I64;
    Inc(DDList1Count);
    Inc(DDCount1[A]);
    Result := True;
  end
  else
    Inc(DDInfo1[A, I].Count);
  if Assigned(Index1) then
    Index1^ := DDInfo1[A, I].Index1;
  if Assigned(Index2) then
    Index2^ := DDInfo1[A, I].Index2;
  if Assigned(Count) then
    Count^ := DDInfo1[A, I].Count;
end;

procedure Scan1(Index, Depth: Integer);
var
  I: Integer;
  LPtr: Pointer;
  LSize, LSizeEx: NativeInt;
begin
  with ComVars1[Depth] do
    for I := Low(Codecs) to High(Codecs) do
    begin
      CurPos1[Index] := MemOutput1[Index].Position;
      CurCodec[Index] := I;
      CurDepth[Index] := Depth;
      if Depth = 0 then
      begin
        LPtr := DataStore.Slot(Index).Memory;
        LSize := DataStore.Size(Index);
        LSizeEx := DataStore.ActualSize(Index);
      end
      else
      begin
        LPtr := PByte(DataStore.Slot(Index).Memory) + Integer.Size;
        LSize := PInteger(DataStore.Slot(Index).Memory)^;
        LSizeEx := LSize;
      end;
      try
        Codecs[I].Scan1(Index, Depth, LPtr, LSize, LSizeEx, @PrecompOutput1,
          @PrecompAddStream, @PrecompFunctions);
      except
        on E: Exception do
        begin
          // what it had written stayed before the next streams (0.9.9ak)
          MemOutput1[Index].Position := CurPos1[Index];
          WriteLine(Format('Scan1 codec %s failed: %s',
            [IfThen(Length(Codecs[I].Names) > 0, Codecs[I].Names[0],
            I.ToString), E.Message]));
        end;
      end;
      CurTransfer[Index] := '';
    end;
end;

procedure Scan2(Index, Depth: Integer);
var
  I, J, K: Integer;
  X: NativeInt;
  SI1: _StrInfo2;
  SI2: TFutureSI;
  SI3: TEncodeSI;
  LValid: Boolean;
  LCodec: Byte;
  LOption: Integer;
begin
  with ComVars1[Depth] do
    try
      InfoStore2[Index, (not ISIndex[Index]).ToInteger].Count := 0;
      InfoStore2[Index, ISIndex[Index].ToInteger].Sort;
      InfoStore2[Index, ISIndex[Index].ToInteger].Index := 0;
      I := InfoStore2[Index, ISIndex[Index].ToInteger].Get(SI2);
      while I >= 0 do
      begin
        if SI2.Scan2 and InRange(SI2.Position, DataStore.Position(Index),
          Pred(DataStore.Position(Index) + DataStore.Size(Index))) then
        begin
          CurPos1[Index] := MemOutput1[Index].Position;
          CurCodec[Index] := SI2.Codec;
          CurDepth[Index] := Depth;
          SI1.OldSize := SI2.OldSize;
          SI1.NewSize := SI2.NewSize;
          SI1.Resource := SI2.Resource;
          SI1.Option := SI2.Option;
          SI1.Status := SI2.Status;
          J := 0;
          X := DataStore.ActualSize(Index) -
            NativeInt(SI2.Position - DataStore.Position(Index));
          LogInt64 := SI2.Position;
          LogPtr := PByte(DataStore.Slot(Index).Memory) +
            NativeInt(SI2.Position - DataStore.Position(Index));
          try
            if (SI1.OldSize <= X) and Codecs[SI2.Codec].Scan2(Index, Depth,
              PByte(DataStore.Slot(Index).Memory) +
              NativeInt(SI2.Position - DataStore.Position(Index)), X, @SI1, @J,
              @PrecompOutput1, @PrecompFunctions) then
            begin
              LValid := True;
              if CurTransfer[Index] <> '' then
              begin
                LValid := PrecompGetCodecIndex(PChar(CurTransfer[Index]),
                  @LCodec, @LOption);
                if LValid then
                begin
                  SI2.Codec := LCodec;
                  SI1.Option := LOption;
                  if System.Pos(SPrecompSep2, CurTransfer[Index]) > 0 then
                    SI1.Status := TStreamStatus.Predicted
                  else
                    SI1.Status := TStreamStatus.None;
                end;
                CurTransfer[Index] := '';
              end;
              if LValid and InRange(SI2.Position + J, DataStore.Position(Index),
                DataStore.Position(Index) + DataStore.Size(Index)) and
                InRange(SI2.Position + J + SI1.OldSize,
                DataStore.Position(Index), DataStore.Position(Index) +
                DataStore.ActualSize(Index)) and
                (MemOutput1[Index].Position - CurPos1[Index] = SI1.NewSize) then
              begin
                AtomicIncrement(EncInfo.Count);
                // -scan's tally point for a deferred (chunk-boundary-crossing)
                // stream, confirmed here after Scan2 -- see the equivalent
                // comment at PrecompAddStream's immediate-accept branch.
                if SCANONLY then
                  AtomicIncrement(ScanCount);
                SetLength(SI3.DepthStreams, 0);
                FillChar(SI3, SizeOf(TEncodeSI), 0);
                SI3.ActualPosition :=
                  NativeInt(SI2.Position - DataStore.Position(Index)) + J;
                SI3.StorePosition := CurPos1[Index];
                SI3.OldSize := SI1.OldSize;
                SI3.NewSize := SI1.NewSize;
                SI3.Resource := SI1.Resource;
                SI3.Thread := Index;
                SI3.Codec := SI2.Codec;
                SI3.Scan2 := False;
                SI3.Option := SI1.Option;
                SI3.Status := SI1.Status;
                SetLength(SI3.DepthStreams, Length(SI2.DepthStreams));
                Move(SI2.DepthStreams[0], SI3.DepthStreams[0],
                  SizeOf(TDepthStream) * Length(SI2.DepthStreams));
                SI3.DepthStreams := SI2.DepthStreams;
                PrecompHash('xxh3_128', PByte(DataStore.Slot(Index).Memory) +
                  SI3.ActualPosition, SI3.OldSize, @SI3.Checksum,
                  SizeOf(SI3.Checksum));
                InfoStore1[Index].Add(SI3);
              end
              else
                MemOutput1[Index].Position := CurPos1[Index];
            end
            else
            begin
              LValid := False;
              if CurTransfer[Index] <> '' then
              begin
                LValid := PrecompGetCodecIndex(PChar(CurTransfer[Index]),
                  @LCodec, @LOption);
                if LValid then
                begin
                  SI2.Codec := LCodec;
                  SI2.Option := LOption;
                  if System.Pos(SPrecompSep2, CurTransfer[Index]) > 0 then
                    SI2.Status := TStreamStatus.Predicted
                  else
                    SI2.Status := TStreamStatus.None;
                end;
                CurTransfer[Index] := '';
              end;
              MemOutput1[Index].Position := CurPos1[Index];
              if LValid then
                continue;
            end;
          except
            on E: Exception do
            begin
              // what it had written stayed before the next streams (0.9.9ak)
              MemOutput1[Index].Position := CurPos1[Index];
              WriteLine(Format('Scan2 codec %s failed: %s',
                [IfThen(Length(Codecs[SI2.Codec].Names) > 0,
                Codecs[SI2.Codec].Names[0], IntToStr(SI2.Codec)), E.Message]));
            end;
          end;
        end
        else
          InfoStore2[Index, (not ISIndex[Index]).ToInteger].Add(SI2);
        I := InfoStore2[Index, ISIndex[Index].ToInteger].Get(SI2);
      end;
    finally
      ISIndex[Index] := not ISIndex[Index];
    end;
end;

function Process(ThreadIndex, StreamIndex, Index, Depth: Integer;
  Reassigned: Boolean = False): Boolean;
var
  SI1: _StrInfo2;
  SI2: TEncodeSI;
  SI3: TFutureSI;
  DBTyp: TDatabase;
  DBBool: Boolean;
  LValid: Boolean;
  LCodec: Byte;
  LOption: Integer;
  I, RIdx: Integer;

begin
  Result := False;
  // -scan mode: detection (Scan1/Scan2, already tallied by the time Process
  // is reached) is all that's wanted -- skip the actual codec call, DB
  // lookup, and depth recursion, all of which only happen from here down.
  if SCANONLY then
    exit;
  // 0.9.1 (fixes reassign): DBBool is only assigned inside "if UseDB and (Codec>2)"
  // (~1431) but is read in "if not DBBool" (~1505); with UseDB and Codec<=2 (reachable when
  // reassigning/transferring to a low-index codec) it was read uninitialized -> AddDB was not
  // deterministic. FPC does not zero locals. Initializing removes the UB.
  DBBool := False;
  with ComVars1[Depth] do
  begin
    SI2 := InfoStore1[ThreadIndex][StreamIndex];
    SI1.OldSize := SI2.OldSize;
    SI1.NewSize := SI2.NewSize;
    SI1.Resource := SI2.Resource;
    SI1.Option := SI2.Option;
    SI1.Status := SI2.Status;
    LogInt64 := DataStore.Position(ThreadIndex) + SI2.ActualPosition;
    LogPtr := PByte(DataStore.Slot(ThreadIndex).Memory) + SI2.ActualPosition;
    ExtCodec := '';
    if UseDB and (SI2.Codec > 2) then
    begin
      DBBool := CheckDB(SI2, @DBTyp);
      if DBBool and (SI2.Codec = DBTyp.Codec) then
      begin
        if DBTyp.Status = TStreamStatus.Invalid then
          exit
        else
        begin
          SI1.Option := DBTyp.Option;
          // 0.9.9af: it was forgotten, and what zstd keeps there (a frame
          // written from a pipe, -cfgzstd) is needed to rebuild the stream:
          // the second copy of such a frame could not be decoded
          // (a plugin's is its own: it is given back what its scan found)
          if @Codecs[SI2.Codec].Process <> @PrecompDLL.Codec.Process then
            SI1.Resource := DBTyp.Resource;
          SI1.Status := TStreamStatus.Database;
        end;
      end;
    end;
    // -rA=B: a stream A detected goes to B, and A is not tried at all
    // (measured on xtool 0.9.9: -mzlib -rzlib=preflate gives "preflate = 6"
    // where plain -mzlib gives four zlib rows). A B that cannot be used
    // leaves the stream as it is, as 0.9.9 does (-rzlib=lzo1x: 0 / 6).
    if (not Reassigned) and (Length(RMapSrc) > 0) then
    begin
      I := GetBits(SI2.Option, 0, 3);
      if not InRange(I, 0, Pred(Length(Codecs[SI2.Codec].Names))) then
        I := 0;
      for RIdx := Low(RMapSrc) to High(RMapSrc) do
        if (Length(Codecs[SI2.Codec].Names) > 0) and
          SameText(Codecs[SI2.Codec].Names[I], RMapSrc[RIdx]) then
        begin
          if not PrecompGetCodecIndex(PChar(RMapDst[RIdx]), @LCodec, @LOption)
          then
            exit;
          SI2.Codec := LCodec;
          SI2.Option := LOption;
          if System.Pos(SPrecompSep2, RMapDst[RIdx]) > 0 then
            SI2.Status := TStreamStatus.Predicted
          else
            SI2.Status := TStreamStatus.None;
          InfoStore1[ThreadIndex][StreamIndex] := SI2;
          Result := Process(ThreadIndex, StreamIndex, Index, Depth, True);
          exit;
        end;
    end;
    CurPosP[Index] := MemPatch[Index].Position;
    CurCodec[Index] := SI2.Codec;
    CurDepth[Index] := Depth;
    CompLabel := '';
    InProcess[Index] := True;
    try
      Result := Codecs[SI2.Codec].Process(Index, Depth,
          PByte(DataStore.Slot(ThreadIndex).Memory) + SI2.ActualPosition,
          PByte(MemOutput1[ThreadIndex].Memory) + SI2.StorePosition, @SI1,
          @PrecompOutput1, @PrecompFunctions);
    except
      on E: Exception do
        Result := False;
    end;
    InProcess[Index] := False;
    LValid := False;
    if (Result = False) and (REASSIGN <> '') and (Reassigned = False) then
    begin
      LValid := PrecompGetCodecIndex(PChar(REASSIGN), @LCodec, @LOption);
      if LValid then
      begin
        SI2.Codec := LCodec;
        SI2.Option := LOption;
        if System.Pos(SPrecompSep2, REASSIGN) > 0 then
          SI2.Status := TStreamStatus.Predicted
        else
          SI2.Status := TStreamStatus.None;
        InfoStore1[ThreadIndex][StreamIndex] := SI2;
      end;
    end;
    // 0.9.1 (fixes reassign): the transfer branch had NO recursion guard (only the
    // REASSIGN one checked Reassigned). A codec/plugin that re-arms CurTransfer on every
    // failed Process would recurse endlessly (stack overflow). Adding (Reassigned = False)
    // limits it to a SINGLE fallback (reassign OR transfer) per stream.
    if (Result = False) and (CurTransfer[Index] <> '') and (LValid = False) and
      (Reassigned = False) then
    begin
      LValid := PrecompGetCodecIndex(PChar(CurTransfer[Index]), @LCodec,
        @LOption);
      if LValid then
      begin
        SI2.Codec := LCodec;
        SI2.Option := LOption;
        if System.Pos(SPrecompSep2, CurTransfer[Index]) > 0 then
          SI2.Status := TStreamStatus.Predicted
        else
          SI2.Status := TStreamStatus.None;
        InfoStore1[ThreadIndex][StreamIndex] := SI2;
      end;
    end;
    CurTransfer[Index] := '';
    if LValid then
    begin
      MemPatch[Index].Position := CurPosP[Index];
      // 0.9.1: the retry is marked Reassigned=True unconditionally (previously it was
      // REASSIGN<>'', which did not cover the transfer-without-REASSIGN case). We only get
      // here if a fallback was armed (LValid), so the next attempt must not re-fallback.
      Result := Process(ThreadIndex, StreamIndex, Index, Depth, True);
      exit;
    end;
    // 0.8.5: -x extracts every stream a codec attempted; -X only the ones whose
    // FINAL outcome is a failure. Deciding here, not per attempt, is what makes
    // -X match xtool (a stream that fails at l1 and succeeds at l6 is processed)
    // and writes each file once instead of once per level tried.
    if EXTRACT and (Depth = 0) and (ExtCodec <> '') and
      ((not EXTRACT_UNPROCESSED) or (not Result)) then
      with TFileStream.Create(ExtDir + Format('%s_%s.raw',
        [LogInt64.ToHexString, ExtCodec]), fmCreate) do
        try
          WriteBuffer(LogPtr^, ExtSize);
        finally
          Free;
        end;
    if UseDB then
      if not DBBool then
      begin
        if Result then
        begin
          SI2.Option := SI1.Option;
          SI2.Resource := SI1.Resource;
          SI2.Status := TStreamStatus.Predicted
        end
        else
          SI2.Status := TStreamStatus.Invalid;
        AddDB(SI2);
      end;
    if Result then
    begin
      AtomicIncrement(EncInfo.Processed);
      if CompLabel = '' then
        CompLabel := Codecs[SI2.Codec].Names
          [EnsureRange(GetBits(SI1.Option, 0, 3), 0,
          Pred(Length(Codecs[SI2.Codec].Names)))];
      SI2.Comp := CompAdd(CompLabel, SI1.OldSize, (Int64(Depth) shl 56) +
        DataStore.Position(ThreadIndex) + SI2.ActualPosition);
      SI2.OldSize := SI1.OldSize;
      SI2.NewSize := SI1.NewSize;
      SI2.Resource := SI1.Resource;
      SI2.Option := SI1.Option;
      SI2.Status := TStreamStatus.Success;
      SI2.ExtPosition := CurPosP[Index];
      SI2.ExtSize := MemPatch[Index].Position - CurPosP[Index];
      SI2.ExtThread := Index;
      InfoStore1[ThreadIndex][StreamIndex] := SI2;
      CurPos2[Index] := MemOutput2[Index].Position;
      if Succ(Depth) < Length(ComVars1) then
      begin
        with ComVars1[Succ(Depth)].DataStore as TDataStore2 do
        begin
          Reset(Index);
          Load(Index, @SI2.NewSize, SI2.NewSize.Size);
          Load(Index, PByte(MemOutput1[ThreadIndex].Memory) + SI2.StorePosition,
            SI2.NewSize);
          Load(Index, @SI2.ExtSize, SI2.ExtSize.Size);
          Load(Index, PByte(MemPatch[Index].Memory) + SI2.ExtPosition,
            SI2.ExtSize);
        end;
        ComVars1[Succ(Depth)].InfoStore2[Index, 0].Count := 0;
        ComVars1[Succ(Depth)].InfoStore2[Index, 1].Count := 0;
        ComVars1[Succ(Depth)].ISIndex[Index] := True;
        for I := Low(SI2.DepthStreams) to High(SI2.DepthStreams) do
        begin
          SetLength(SI3.DepthStreams, 0);
          FillChar(SI3, SizeOf(TFutureSI), 0);
          SI3.Position := SI2.NewSize.Size + SI2.DepthStreams[I].Position;
          SI3.OldSize := SI2.DepthStreams[I].OldSize;
          SI3.NewSize := SI2.DepthStreams[I].NewSize;
          SI3.Resource := SI2.DepthStreams[I].Resource;
          SI3.Codec := SI2.DepthStreams[I].Codec;
          SI3.Scan2 := True;
          SI3.Option := SI2.DepthStreams[I].Option;
          ComVars1[Succ(Depth)].InfoStore2
            [Index, ISIndex[Index].ToInteger].Add(SI3);
        end;
        MemOutput3[Index].Position := 0;
        if EncData(nil, MemOutput3[Index], Index, Succ(Depth)) then
        begin
          ThreadSync[Index].Acquire;
          try
            MemOutput2[Index].WriteBuffer(MemOutput3[Index].Memory^,
              MemOutput3[Index].Position);
          finally
            ThreadSync[Index].Release;
          end;
          SI2.StorePosition := CurPos2[Index];
          SI2.NewSize := MemOutput2[Index].Position - CurPos2[Index];
          SI2.Thread := Index;
          SI2.ExtPosition := 0;
          SI2.ExtSize := -1;
          SI2.ExtThread := 0;
          InfoStore1[ThreadIndex][StreamIndex] := SI2;
          CurPos2[Index] := MemOutput2[Index].Position;
        end;
      end;
    end
    else
      MemPatch[Index].Position := CurPosP[Index];
  end;
end;

var
  // 0.9.9aa, SpareThread: threads on a stream, and threads lent to a library
  SpareBusy, SpareLent: Integer;
  SpareLock: TRTLCriticalSection;

function EncSpareThread: Boolean;
var
  I, N: Integer;
begin
  Result := False;
{$IFDEF CPU64}
  EnterCriticalSection(SpareLock);
  try
    // each block still being scanned and each stream nobody has taken wants a
    // thread; what is left over can be lent. The counts move while they are
    // read: they decide only the time, never the bytes.
    N := SpareBusy + SpareLent;
    with ComVars1[0] do
      for I := Low(InfoStore1) to High(InfoStore1) do
        if not Scanned2[I] then
          Inc(N)
        else
          Inc(N, Max(0, InfoStore1[I].Count - Succ(StrIdx[I])));
    if N < Length(Tasks) then
    begin
      Inc(SpareLent);
      Result := True;
    end;
  finally
    LeaveCriticalSection(SpareLock);
  end;
{$ENDIF}
end;

procedure EncSpareThreadBack;
begin
  EnterCriticalSection(SpareLock);
  try
    Dec(SpareLent);
  finally
    LeaveCriticalSection(SpareLock);
  end;
end;

procedure EncThreadEx(ThreadIndex, Index, Depth: IntPtr);
var
  X: Integer;
begin
  AtomicIncrement(SpareBusy);
  with ComVars1[Depth] do
  begin
    try
      X := AtomicIncrement(StrIdx[ThreadIndex]);
      while X < InfoStore1[ThreadIndex].Count do
      begin
        Process(ThreadIndex, X, Index, Depth);
        X := AtomicIncrement(StrIdx[ThreadIndex]);
      end;
    finally
      AtomicDecrement(SpareBusy);
      ThreadSync[Index].Acquire;
      try
        Helping[Index] := False;
      finally
        ThreadSync[Index].Release;
      end;
    end;
  end;
end;

procedure EncCallThreads(ThreadIndex, Index, Depth: Integer);
var
  I: Integer;
begin
  for I := Low(Tasks) to High(Tasks) do
    if I <> Index then
    begin
      ThreadSync[I].Acquire;
      try
        if (Tasks[I].Status = TThreadStatus.tsReady) and (Processed[I] = True)
          and (Helping[I] = False) then
        begin
          Helping[I] := True;
          Tasks[I].Update(ThreadIndex, I, Depth);
          Tasks[I].Perform(EncThreadEx);
          Tasks[I].Start;
        end;
      finally
        ThreadSync[I].Release;
      end;
    end;
end;

procedure EncThread(Y, W: IntPtr);

  function GetIndex: Integer;
  var
    I: Integer;
  begin
    if BoolArray(Processed, True) then
    begin
      Result := -2;
      exit;
    end
    else
      Result := -1;
    for I := Low(Scanned2) to High(Scanned2) do
    begin
      if (Scanned2[I] = True) and (Processed[I] = False) then
      begin
        Result := I;
        break;
      end;
    end;
  end;

var
  X, Z: Integer;
begin
  with ComVars1[W] do
  begin
    if InRange(Y, Low(InfoStore1), High(InfoStore1)) then
    begin
      if VERBOSE then
        WriteLine(Format('[%d] Performing scan from block %s to %s (%d)',
          [W, DataStore.Position(0).ToHexString,
          (DataStore.Position(0) + Pred(DataStore.Size(0))).ToHexString,
          DataStore.Size(0)]));
      Scan1(Y, W);
      if VERBOSE then
        WriteLine('');
      if W = 0 then
      begin
        Scanned1[Y] := True;
        if DoScan2 then
          while not BoolArray(Scanned1, True) do
            Sleep(10);
      end;
      if DoScan2 then
        Scan2(Y, W);
      InfoStore1[Y].Sort;
      if W = 0 then
        Scanned2[Y] := True;
    end;
    while True do
    begin
      if W = 0 then
      begin
        Z := GetIndex;
        while Z = -1 do
        begin
          Sleep(10);
          Z := GetIndex;
        end;
        ThrIdx[Y] := Z;
        if Z < -1 then
          break;
      end
      else
        Z := Y;
      if VERBOSE and (InfoStore1[Z].Count > 0) then
        WriteLine(Format('[%d] Processing streams on block %s to %s (%d)',
          [W, DataStore.Position(0).ToHexString,
          (DataStore.Position(0) + Pred(DataStore.Size(0))).ToHexString,
          DataStore.Size(0)]));
      X := AtomicIncrement(StrIdx[Z]);
      while X < InfoStore1[Z].Count do
      begin
        if (Succ(W) = Length(ComVars1)) and (Length(Tasks) > 1) then
          EncCallThreads(Z, Y, W);
        // (a deeper level runs inside its stream's thread: already counted)
        if W = 0 then
          AtomicIncrement(SpareBusy);
        try
          Process(Z, X, Y, W);
        finally
          if W = 0 then
            AtomicDecrement(SpareBusy);
        end;
        if W = 0 then
        begin
          Z := GetIndex;
          while Z = -1 do
          begin
            Sleep(10);
            Z := GetIndex;
          end;
          ThrIdx[Y] := Z;
          if Z < -1 then
            break;
        end;
        X := AtomicIncrement(StrIdx[Z]);
      end;
      while not BoolArray(Helping, False) do
        Sleep(10);
      if VERBOSE and (InfoStore1[Z].Count > 0) then
        WriteLine('');
      if W = 0 then
      begin
        if Z < -1 then
          break;
        if X >= InfoStore1[Z].Count then
          Processed[Z] := True;
      end
      else
        break;
    end;
  end;
end;

procedure EncInit(Input, Output: TStream; Options: PEncodeOptions);
var
  UI32: UInt32;
  I, J, K: Integer;
  B: Byte;
  W: Word;
  Bytes: TBytes;
  NI: NativeInt;
  S: String;
  DupMethod: Boolean;
begin
  GlobalSync := TCriticalSection.Create;
  _Init(Options^.Threads);
  SetLength(ThreadSync, Options^.Threads);
  for I := Low(ThreadSync) to High(ThreadSync) do
    ThreadSync[I] := TCriticalSection.Create;
  I := YTOOL_PRECOMP2;
  Output.WriteBuffer(I, I.Size);
  if UseDB then
  begin
    SetLength(DBInfo, $10000);
    SetLength(DBCount, $10000);
    for I := Low(DBInfo) to High(DBInfo) do
      DBCount[I] := 0;
  end;
  if StoreDD > -2 then
  begin
    SetLength(DDInfo1, $10000);
    SetLength(DDInfo2, 0);
    SetLength(DDCount1, $10000);
    SetLength(DDList1, 0);
    DDList1Count := 0;
    DDInfo2Count := 0;
    for I := Low(DDInfo1) to High(DDInfo1) do
      DDCount1[I] := 0;
    DDIndex := -1;
    DDInit := -1;
  end;
  SetLength(Tasks, Options^.Threads);
  SpareBusy := 0;
  SpareLent := 0;
  SpareThread := EncSpareThread;
  SpareThreadBack := EncSpareThreadBack;
  SetLength(CurCodec, Options^.Threads);
  SetLength(CurDepth, Options^.Threads);
  SetLength(InProcess, Options^.Threads);
  SetLength(ThrIdx, Options^.Threads);
  SetLength(WorkStream, Options^.Threads);
  SetLength(WorkLastSize, Options^.Threads);
  for I := Low(Tasks) to High(Tasks) do
  begin
    if Length(Tasks) > 1 then
    begin
      Tasks[I] := TTask.Create;
      Tasks[I].Priority := ThrPty;
    end;
{$IFDEF MSWINDOWS}
    SetPriorityClass(GetCurrentProcess, CaseInt(Integer(ThrPty),
      [IDLE_PRIORITY_CLASS, IDLE_PRIORITY_CLASS, BELOW_NORMAL_PRIORITY_CLASS,
      NORMAL_PRIORITY_CLASS, ABOVE_NORMAL_PRIORITY_CLASS, HIGH_PRIORITY_CLASS,
      REALTIME_PRIORITY_CLASS]));
    SetThreadPriority(GetCurrentThread, CaseInt(Integer(ThrPty),
      [THREAD_PRIORITY_IDLE, THREAD_PRIORITY_LOWEST,
      THREAD_PRIORITY_BELOW_NORMAL, THREAD_PRIORITY_NORMAL,
      THREAD_PRIORITY_ABOVE_NORMAL, THREAD_PRIORITY_HIGHEST,
      THREAD_PRIORITY_TIME_CRITICAL]));
{$ENDIF}

    WorkStream[I] := TMemoryStreamEx2.Create;
    WorkLastSize[I] := 0;
  end;
  if Options^.LowMem then
    I := 1
  else
    I := Options^.Threads;
  SetLength(Scanned1, I);
  SetLength(Scanned2, I);
  SetLength(Processed, I);
  SetLength(Helping, I);
  SetLength(ComVars1, Options^.Depth);
  for J := Low(ComVars1) to High(ComVars1) do
    with ComVars1[J] do
    begin
      SetLength(MemStream, Options^.Threads);
      SetLength(MemOutput1, Options^.Threads);
      SetLength(MemOutput2, Options^.Threads);
      SetLength(MemOutput3, Options^.Threads);
      SetLength(CurPos1, Options^.Threads);
      SetLength(CurPos2, Options^.Threads);
      SetLength(MemPatch, Options^.Threads);
      SetLength(CurPosP, Options^.Threads);
      SetLength(CurTransfer, Options^.Threads);
      if Options^.LowMem and (J = 0) then
        I := 1
      else
        I := Options^.Threads;
      SetLength(InfoStore1, I);
      SetLength(InfoStore2, I, 2);
      SetLength(ISIndex, I);
      SetLength(StrIdx, I);
      SetLength(DepthIdx1, I);
      SetLength(DepthIdx2, I);
      for I := Low(Tasks) to High(Tasks) do
      begin
        if (J = 0) and (I > 0) then
          MemStream[I] := MemStream[0]
        else
          MemStream[I] := TMemoryStream.Create;
        MemOutput1[I] := TMemoryStreamEx.Create;
        MemOutput2[I] := TMemoryStreamEx.Create;
        MemOutput3[I] := TMemoryStreamEx.Create;
        MemPatch[I] := TMemoryStreamEx.Create;
        MemPatch[I].Step := $100000;
      end;
      for I := Low(InfoStore1) to High(InfoStore1) do
      begin
        InfoStore1[I] := TListEx<TEncodeSI>.Create(EncodeSICmp);
        for K := Low(InfoStore2[I]) to High(InfoStore2[I]) do
          InfoStore2[I, K] := TListEx<TFutureSI>.Create(FutureSICmp);
        ISIndex[I] := False;
      end;
      if J = 0 then
      begin
        DataStore := TDataStore1.Create(Input, True, Length(InfoStore1),
          Options^.ChunkSize,
          // The process ID keeps two ytool runs in one folder apart: Random
          // alone is not seeded in every build, so both drew the same name.
          CleanupTempName('storage'));
        IntArray[0] := Options^.ChunkSize;
        // The number of chunk slots. This was "I", the variable of the for
        // loop just above, whose value after the loop is undefined; it came
        // out as the last index, 0 at -t1, and PrecompAddStream's
        // "(Position div IntArray[0]) mod IntArray[1]" then divided by
        // zero: every stream a plugin passed on for Scan2 was lost at -t1
        // ("Scan1 codec ... failed: Division by zero"), and at -tN they were
        // spread over N-1 slots instead of N.
        IntArray[1] := Length(InfoStore1);
      end
      else
        DataStore := TDataStore2.Create(Length(InfoStore1));
    end;
  CodecInit(Options^.Threads, Options^.Method);
  DBFile := ExpandPath(Options^.DBaseFile);
  if FileExists(DBFile) then
  begin
    with TInputFile.Create(DBFile, fmShareDenyNone) do
    begin
      Position := 0;
      if WorkStream[0].Size < Size then
        WorkStream[0].Size := Size;
      ReadBuffer(WorkStream[0].Memory^, Size);
      Free;
    end;
    with WorkStream[0] do
    begin
      Position := 0;
      while Position < Size do
      begin
        ReadBuffer(W, W.Size);
        ReadBuffer(J, J.Size);
        DBCount[W] := J;
        SetLength(DBInfo[W], J);
        for K := 0 to J - 1 do
          ReadBuffer(DBInfo[W, K], SizeOf(TDatabase));
      end;
    end;
  end;
  ExtDir := IncludeTrailingBackSlash(Options^.ExtractDir);
  Output.WriteBuffer(Options^.Depth, Options^.Depth.Size);
  if REASSIGN <> '' then
    AddMethod(REASSIGN);
  for I := Low(RMapDst) to High(RMapDst) do
    AddMethod(RMapDst[I]);
  DoScan2 := True;
  for J := 0 to ExternalMethods.Count - 1 do
  begin
    I := 0;
    while PrecompGetCodec(PChar(Options^.Method), I, False) <> '' do
    begin
      if PrecompGetCodec(PChar(S), I, False) = ExternalMethods[J] then
      begin
        DoScan2 := True;
        break;
      end;
      Inc(I);
    end;
    if DoScan2 then
      break;
  end;
  S := '';
  I := 0;
  while PrecompGetCodec(PChar(Options^.Method), I, False) <> '' do
  begin
    if (IndexText(PrecompGetCodec(PChar(Options^.Method), I, False),
      PrecompINI.Codec.Names) < 0) and
      (IndexText(PrecompGetCodec(PChar(Options^.Method), I, False),
      PrecompINIEx.Codec.Names) < 0) and
      (IndexText(PrecompGetCodec(PChar(Options^.Method), I, False),
      PrecompSearch.Codec.Names) < 0) then
    begin
      if S = '' then
        S := PrecompGetCodec(PChar(Options^.Method), I, True)
      else
        S := S + SPrecompSep1 + PrecompGetCodec(PChar(Options^.Method),
          I, True);
    end;
    Inc(I);
  end;
  for J := 0 to ExternalMethods.Count - 1 do
  begin
    DupMethod := False;
    I := 0;
    while PrecompGetCodec(PChar(S), I, False) <> '' do
    begin
      DupMethod := PrecompGetCodec(PChar(S), I, False) = ExternalMethods[J];
      if DupMethod then
        break;
      Inc(I);
    end;
    if not DupMethod then
      if S = '' then
        S := ExternalMethods[J]
      else
        S := S + SPrecompSep1 + ExternalMethods[J];
  end;
  // 0.9.1 (removes recompress): the file header is now always written (previously it was
  // omitted under "if REPROCESS=''" because -r mode did not produce a decodable .ytp).
  begin
    // a resource no codec asks for: earlier versions read it and go on
    if InputIsFolder then
    begin
      SetLength(Resources, Length(Resources) + 1);
      with Resources[High(Resources)] do
      begin
        Name := RES_FOLDER;
        Size := 1;
        GetMem(Data, 1);
        PByte(Data)^ := 1;
      end;
    end
    else if InputName <> '' then
    begin
      Bytes := BytesOf(ExtractFileName(InputName));
      SetLength(Resources, Length(Resources) + 1);
      with Resources[High(Resources)] do
      begin
        Name := RES_NAME;
        Size := Length(Bytes);
        GetMem(Data, Size);
        Move(Bytes[0], Data^, Size);
      end;
    end;
    if UIInputKnown then
    begin
      SetLength(Resources, Length(Resources) + 1);
      with Resources[High(Resources)] do
      begin
        Name := RES_SIZE;
        Size := 2 * SizeOf(Int64);
        GetMem(Data, Size);
        PInt64(Data)^ := UIInputTotal;
        PInt64(PByte(Data) + SizeOf(Int64))^ := InputFiles;
      end;
    end;
    Bytes := BytesOf(S);
    B := Length(Bytes);
    Output.WriteBuffer(B, B.Size);
    Output.WriteBuffer(Bytes[0], B);
    I := Length(Resources);
    Output.WriteBuffer(I, I.Size);
    for J := Low(Resources) to High(Resources) do
    begin
      Bytes := BytesOf(Resources[J].Name);
      B := Length(Bytes);
      Output.WriteBuffer(B, B.Size);
      Output.WriteBuffer(Bytes[0], B);
      Output.WriteBuffer(Resources[J].Size, Resources[J].Size.Size);
      if (Resources[J].Name = RES_SIZE) and (Output is TBufferedStream) then
        SizePos := TBufferedStream(Output).Size;
      Output.WriteBuffer(Resources[J].Data^, Resources[J].Size);
    end;
    ResCount := Length(Resources);
    Output.WriteBuffer(StoreDD, StoreDD.Size);
  end;
end;

procedure EncFree;
var
  UI32: UInt32;
  I, J, K: Integer;
begin
  EncFreed := True;
  if Length(Tasks) > 1 then
    WaitForAll(Tasks);
  CodecFree(Length(Tasks));
  for J := Low(ComVars1) to High(ComVars1) do
    with ComVars1[J] do
    begin
      // each by its own length: EncInit may have stopped half way (no memory)
      for I := Low(MemOutput1) to High(MemOutput1) do
        MemOutput1[I].Free;
      for I := Low(MemOutput2) to High(MemOutput2) do
        MemOutput2[I].Free;
      for I := Low(MemOutput3) to High(MemOutput3) do
        MemOutput3[I].Free;
      for I := Low(MemPatch) to High(MemPatch) do
        MemPatch[I].Free;
      for I := Low(MemStream) to High(MemStream) do
        if (J > 0) or (I = 0) then
          MemStream[I].Free;
      for I := Low(InfoStore1) to High(InfoStore1) do
        InfoStore1[I].Free;
      for I := Low(InfoStore2) to High(InfoStore2) do
      begin
        for K := Low(InfoStore2[I]) to High(InfoStore2[I]) do
          InfoStore2[I, K].Free;
      end;
      DataStore.Free;
    end;
  for I := Low(Tasks) to High(Tasks) do
  begin
    if Length(Tasks) > 1 then
      Tasks[I].Free;
    if I <= High(WorkStream) then
      WorkStream[I].Free;
  end;
  FreeResources;
  _Free;
  GlobalSync.Free;
  for I := Low(ThreadSync) to High(ThreadSync) do
    ThreadSync[I].Free;
end;

// --- srep as an external program (-dd1..-dd5) -------------------------------
//
// srep names its own scratch files: srep-data.tmp (future-LZ re-reads its input,
// so compressing from stdin keeps a copy) and srep-virtual-memory.tmp (decode,
// when matches spill to disk), both in its working directory. Several workers,
// or two ytool runs in the same folder, would share them. Each run gets its own
// directory under the system temp dir, every srep starts there, and it is
// removed at the end. It used to be ytool's own folder for -temp= (often not
// writable: Program Files) and the user's current directory for the rest.
var
  SrepDirLock: TCriticalSection;
  SrepDirName: String = '';
  SrepVersionChecked: Boolean = False;

function SrepDir: String;
begin
  SrepDirLock.Acquire;
  try
    if SrepDirName = '' then
    begin
      // 0.9.9k: next to the output (what srep or OSREP keeps there can be
      // large), and in Cleanup's list
      SrepDirName := ExcludeTrailingPathDelimiter(CleanupTempName('srep', True));
      if not ForceDirectories(SrepDirName) then
      begin
        Result := SrepDirName;
        SrepDirName := '';
        raise Exception.CreateFmt('cannot make the temporary folder %s',
          [Result]);
      end;
    end;
    Result := IncludeTrailingPathDelimiter(SrepDirName);
  finally
    SrepDirLock.Release;
  end;
end;

procedure SrepDirRemove;
var
  SR: TSearchRec;
begin
  if SrepDirName = '' then
    exit;
  if FindFirst(IncludeTrailingPathDelimiter(SrepDirName) + '*', faAnyFile, SR) = 0
  then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then
        DeleteFile(IncludeTrailingPathDelimiter(SrepDirName) + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(SrepDirName);
  if not DirectoryExists(SrepDirName) then
    CleanupRemove(IncludeTrailingPathDelimiter(SrepDirName));
  SrepDirName := '';
end;

// 0.9.9m: srep's and OSREP's own progress, read from their stderr as it
// comes, for the status line (and -bar's DEDUP lines). srep, first pass:
// "45%: 1,234 -> 1,200: ..." after a CR; second pass: "Second pass: 31.8%"
// then "65.4%" after backspaces. OSREP with -v2: CR "OSREP:  45 %  3.2 s".
// DDPermille: -1 none yet; DDPass: 0 one measure (OSREP), 1 or 2 srep's pass.
var
  DDPermille: Integer = -1;
  DDPass: Integer = 0;
  // the final compressor's process (-e, -zsp), for its output so far
  FinalProc: TProcessStream = nil;
  // 0.9.9p: FinalProc is read by the status thread and cleared, then freed,
  // by the main one: both under this lock (it was read after being freed)
  FinalLock: TCriticalSection;
  // zpaq-std's -progress (2.22.1): input bytes of the blocks it has written
  // so far, -1 until its first PROGRESS line
  ZspDone: Int64 = -1;

type
  TDDErrStream = class(TStringStream)
  private
    FTail: String;
    procedure Parse(const Seg: String; Complete: Boolean);
  public
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;

// the number at the start of S ("45", "31.8"), in tenths; -1 if none
function LeadTenths(const S: String; out Rest: String): Integer;
var
  I, F: Integer;
begin
  Result := -1;
  Rest := S;
  I := 1;
  while (I <= Length(S)) and (S[I] in ['0' .. '9']) do
    Inc(I);
  if I = 1 then
    exit;
  Result := StrToIntDef(Copy(S, 1, I - 1), -1) * 10;
  if Result < 0 then
    exit(-1);
  if (I < Length(S)) and (S[I] = '.') and (S[I + 1] in ['0' .. '9']) then
  begin
    F := Ord(S[I + 1]) - Ord('0');
    Inc(Result, F);
    Inc(I, 2);
    while (I <= Length(S)) and (S[I] in ['0' .. '9']) do
      Inc(I);
  end;
  Rest := Copy(S, I, MaxInt);
end;

procedure TDDErrStream.Parse(const Seg: String; Complete: Boolean);
var
  S, Rest: String;
  T: Integer;
begin
  S := Trim(Seg);
  if S = '' then
    exit;
  // "Sorting matches...  Second pass: 31.8%   Remains 00:00"
  T := Pos('Second pass:', S);
  if T > 0 then
  begin
    DDPass := 2;
    DDPermille := 0;
    S := Trim(Copy(S, T + 12, MaxInt));
  end;
  if Copy(S, 1, 6) = 'OSREP:' then
  begin
    // "OSREP:  45 %  3.2 s"; an unfinished one only once its " %" is there
    T := LeadTenths(TrimLeft(Copy(S, 7, MaxInt)), Rest);
    if (T >= 0) and (Copy(TrimLeft(Rest), 1, 1) = '%') then
    begin
      DDPass := 0;
      DDPermille := Min(1000, T);
    end;
    exit;
  end;
  if not Complete then
    exit; // srep ends each of its own with CR or backspaces
  T := LeadTenths(S, Rest);
  if (T < 0) or (Copy(Rest, 1, 1) <> '%') then
    exit;
  if Copy(Rest, 1, 2) = '%:' then
  begin
    if DDPass <> 2 then
      DDPass := 1;
    if DDPass = 1 then
      DDPermille := Min(1000, T);
  end
  else if DDPass = 2 then
    DDPermille := Min(1000, T);
end;

function TDDErrStream.Write(const Buffer; Count: LongInt): LongInt;
var
  S: String;
  I, J: Integer;
begin
  Result := inherited Write(Buffer, Count);
  SetString(S, PAnsiChar(@Buffer), Count);
  S := FTail + S;
  J := 1;
  for I := 1 to Length(S) do
    if S[I] in [#8, #10, #13] then
    begin
      if I > J then
        Parse(Copy(S, J, I - J), True);
      J := I + 1;
    end;
  FTail := Copy(S, J, MaxInt);
  if Length(FTail) > 4096 then
    FTail := '';
  Parse(FTail, False);
end;

type
  // zpaq-std's stderr with -progress: "PROGRESS <done> <read>" lines set
  // ZspDone and are not kept, so an error message is only its own lines
  TZspErrStream = class(TStringStream)
  private
    FLine: String;
  public
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;

function TZspErrStream.Write(const Buffer; Count: LongInt): LongInt;
var
  S, L: String;
  I, J: Integer;
  W: TArray<String>;
begin
  Result := Count;
  SetString(S, PAnsiChar(@Buffer), Count);
  S := FLine + S;
  J := 1;
  for I := 1 to Length(S) do
    if S[I] = #10 then
    begin
      L := Copy(S, J, I - J + 1);
      J := I + 1;
      if Copy(L, 1, 9) = 'PROGRESS ' then
      begin
        W := Trim(L).Split([' ']);
        if Length(W) >= 3 then
          ZspDone := StrToInt64Def(W[1], ZspDone);
      end
      else if L <> '' then
        inherited Write(L[1], Length(L));
    end;
  FLine := Copy(S, J, MaxInt);
  // a line with no end is kept as it is (an error message's last line)
  if (Length(FLine) > 4096) or ((FLine <> '') and
    (Copy(FLine, 1, Min(9, Length(FLine))) <> Copy('PROGRESS ', 1,
    Min(9, Length(FLine))))) then
  begin
    inherited Write(FLine[1], Length(FLine));
    FLine := '';
  end;
end;

// zpaq-std's version as 2022001 for 2.22.1 (0 if unknown)
function ZpaqStdVer: Integer;
var
  W: TArray<String>;
  I: Integer;
  S: String;
begin
  Result := 0;
  for S in ZpaqStdVersion.Split([' ', '(', ')', ',']) do
  begin
    W := S.Split(['.']);
    if (Length(W) <> 3) or (StrToIntDef(W[0], -1) < 0) then
      continue;
    for I := 0 to 2 do
      Result := Result * 1000 + StrToIntDef(W[I], 0);
    exit;
  end;
end;

// zpaq-std 2.22.1 or later: it takes -progress
function ZpaqStdHasProgress: Boolean;
begin
  Result := ZpaqStdVer >= 2022001;
end;

// zpaq-std 2.22.2 or later takes -mem<MiB>: fewer threads than -t when they
// would not fit (same bytes). ytool gives it 70% of the free memory; in 32
// bits zpaq-std shares ytool's address space, so no more than 1.5 GB.
// Decoding (DThreads > 0) only from 2.22.3: 2.22.2 decoded the first block
// alone with -mem before it started the others, which doubled the time when
// there were fewer blocks than threads (300 MB, -zsp36 -t16: 52 s, 28 s
// without); 2.22.3 reads that block's header instead.
function ZspMemArg(DThreads: Integer): String;
var
  Free: Int64;
begin
  Result := '';
  if ZpaqStdVer < 2022002 then
    exit;
  Free := GetFreeSystemMemory;
  if Free <= 0 then
    exit;
  Free := Free * 7 div 10 shr 20;
  {$IFDEF CPU32}
  Free := Min(Free, 1536);
  {$ENDIF}
  if (DThreads > 0) and (ZpaqStdVer < 2022003) and (Free div DThreads >= 1024) then
    exit;
  Result := Format(' -mem%d', [EnsureRange(Free, 64, 9999999)]);
end;

// "OSREP:  45 %  3.2 s" or "OSREP: 123 -> 100 bytes (...)": not a failure
function OsrepInfoLine(const S: String): Boolean;
var
  T: Integer;
  Rest: String;
begin
  T := LeadTenths(TrimLeft(Copy(S, 7, MaxInt)), Rest);
  Rest := TrimLeft(Rest);
  Result := (T >= 0) and ((Copy(Rest, 1, 1) = '%') or (Copy(Rest, 1, 2) = '->'));
end;

// The line srep ("ERROR! ...") or osrep ("OSREP: ...") reports a failure with,
// or the last line.
function SrepMessage(Err: TStringStream): String;
var
  S: String;
  I, J: Integer;
  L: TArray<String>;
begin
  Result := '';
  if Err = nil then
    exit;
  S := StringReplace(Err.DataString, #13, #10, [rfReplaceAll]);
  I := Pos('ERROR!', S);            // srep
  if I = 0 then
  begin
    // osrep; 0.9.9m: past its -v2 progress ("OSREP:  45 %") and summary
    // ("OSREP: 123 -> 100 bytes") lines
    I := 0;
    repeat
      I := PosEx('OSREP:', S, I + 1);
    until (I = 0) or not OsrepInfoLine(Copy(S, I, 60));
    // 0.9.9p: no error line of its own (killed: exit 137, or a runtime
    // error): the last line that is not progress, not the first line,
    // which since -v2 is "OSREP:   0 %"
    if (I = 0) and (Pos('OSREP:', S) > 0) then
    begin
      L := S.Split([#10]);
      S := '';
      for J := High(L) downto 0 do
        if (Trim(L[J]) <> '') and not OsrepInfoLine(Copy(Trim(L[J]), 1, 60))
        then
        begin
          S := Trim(L[J]);
          break;
        end;
    end;
  end;
  if I > 0 then
    S := Copy(S, I, MaxInt);
  S := Trim(S);
  I := Pos(#10, S);
  if I > 0 then
    S := Trim(Copy(S, 1, I - 1));
  Result := S;
end;

// srep's exit code used to go unread: a failed srep left a broken .ytp with
// exit 0, or a decode that stopped at a read error with no word of why.
procedure SrepFinish(P: TProcessStream; Err: TStringStream; const What: String);
begin
  if not P.Done then
    raise Exception.CreateFmt('%s failed while %s (exit %d)%s',
      [DDName, What, P.ExitCode, IfThen(SrepMessage(Err) <> '', ': ' +
      SrepMessage(Err), '')]);
end;

// SREP 3.93a can write a Future-LZ archive that does not decompress (a block
// with another block's checksum, exit 0); 3.94 fixes it. ytool's own stream
// digests catch it at decode, too late, so an older srep gets a warning up
// front. Once per run; an srep whose banner it cannot read is left alone.
procedure SrepCheckVersion;
var
  P: TProcessStream;
  InS: TMemoryStream;
  OutS: TNullStream;
  Err: TStringStream;
  S: String;
  I, Major, Minor: Integer;
begin
  if SrepVersionChecked or IsLibrary then
    exit;
  SrepVersionChecked := True;
  InS := TMemoryStream.Create;
  OutS := TNullStream.Create;
  Err := TStringStream.Create;
  try
    // libsrep is used first when it is there, so its version is the one that counts
    if SrepLibDLL.DLLLoaded then
      S := SrepLibVersion
    else
    begin
      try
        P := TProcessStream.Create(ExpandPath(PluginsPath + SREPEXE, True), '- -',
          SrepDir, InS, OutS, Err);
        try
          P.Execute;
          P.Done;
        finally
          P.Free;
        end;
      except
        exit;
      end;
      S := Err.DataString;
    end;
    I := Pos('SREP ', S);
    if I = 0 then
      exit;
    S := Copy(S, I + 5, 10);
    Major := StrToIntDef(Copy(S, 1, Pos('.', S) - 1), -1);
    Delete(S, 1, Pos('.', S));
    I := 1;
    while (I <= Length(S)) and CharInSet(S[I], ['0' .. '9']) do
      Inc(I);
    Minor := StrToIntDef(Copy(S, 1, I - 1), -1);
    if (Major < 0) or (Minor < 0) then
      exit;
    SrepVer := Major * 100 + Minor;
    if (Major < 3) or ((Major = 3) and (Minor < 94)) then
      WriteLine(Format('warning: %s is SREP %d.%d, which can write archives ' +
        'that do not decompress (-dd3..-dd5); use 3.94 or later: ' +
        'https://github.com/YadeWira/srep-builds/releases', [SREPEXE, Major,
        Minor]));
  finally
    Err.Free;
    OutS.Free;
    InS.Free;
  end;
end;

var
  OsrepChecked: Boolean = False;
  OsrepTemp: Boolean = False;   // osrep 0.0.17+: --temp=<dir>

// osrep --version, once. 0.0.17 added --temp=<dir>: what comes through a pipe
// beyond 32 MiB goes to a file there instead of memory. Older ones keep the
// whole stream in memory (and do not know the option), so they get a warning.
procedure OsrepCheckVersion;
var
  P: TProcessStream;
  InS: TMemoryStream;
  OutS: TStringStream;
  S: String;
  A, B, C: Integer;
  Parts: TStringDynArray;
begin
  if OsrepChecked or IsLibrary then
    exit;
  OsrepChecked := True;
  InS := TMemoryStream.Create;
  OutS := TStringStream.Create;
  try
    try
      P := TProcessStream.Create(ExpandPath(PluginsPath + OSREPEXE, True),
        '--version', SrepDir, InS, OutS, nil);
      try
        P.Execute;
        P.Done;
      finally
        P.Free;
      end;
    except
      exit;
    end;
    S := OutS.DataString;
    A := Pos('OSREP ', S);
    if A = 0 then
      exit;
    S := Copy(S, A + 6, 20);
    A := Pos(' ', S);
    if A > 0 then
      S := Copy(S, 1, A - 1);
    Parts := DecodeStr(S, '.');
    if Length(Parts) < 3 then
      exit;
    A := StrToIntDef(Parts[0], -1);
    B := StrToIntDef(Parts[1], -1);
    C := StrToIntDef(Parts[2], -1);
    if (A < 0) or (B < 0) or (C < 0) then
      exit;
    OsrepTemp := (A > 0) or (B > 0) or (C >= 17);
    if not OsrepTemp then
      WriteLine(Format('warning: %s is OSREP %s, which holds what comes ' +
        'through a pipe in memory (decode: the whole deduplicated stream); ' +
        'use 0.0.17 or later: https://github.com/YadeWira/omega-srep/releases',
        [OSREPEXE, S]));
  finally
    OutS.Free;
    InS.Free;
  end;
end;

// srep or OSREP, whichever the container (StoreDD) says.
function DDExe: String;
begin
  if StoreDD = DD_OSREP then
    Result := OSREPEXE
  else
    Result := SREPEXE;
end;

function DDName: String;
begin
  if StoreDD = DD_OSREP then
    Result := 'osrep'
  else
    Result := 'srep';
end;

// -sp / -osp: parameters joined with ':', each passed with a '-' in front
// (-osp-align=1:l64 -> --align=1 -l64).
function DDParams(const Cfg: String): String;
var
  List: TStringDynArray;
  I: Integer;
  T: String;
begin
  Result := '';
  T := ReplaceText(Cfg, SPrecompSep3, SPrecompSep2);
  if T = '' then
    exit;
  List := DecodeStr(T, SPrecompSep2);
  for I := Low(List) to High(List) do
    if List[I] <> '' then
      Result := Result + ' -' + List[I];
end;

// Encode command line, after the executable. Input is '-' (stdin) or a
// file's whole name (quoted here); output is stdout. srep: -m<N>f, -sp, -temp= (stdin only).
// OSREP: its default method (-m6) unless -osp names one, --seed from -seed.
function DDEncodeArgs(Index, Threads: Integer; const Input: String): String;
begin
  if StoreDD = DD_OSREP then
  begin
    OsrepCheckVersion;
    Result := Trim(DDParams(OsrepCfg));
    if OsrepTemp then
      Result := Result + ' "--temp=' + ExcludeTrailingPathDelimiter(SrepDir) + '"';
    if SrepSeed <> '' then
      Result := Result + ' --seed=0x' + Copy(SrepSeed, 1, 16);
    // osrep 0.0.18 runs -m6 on up to 8 threads; more barely changes the time
    // and costs memory (measured by osrep on 1 GB of ytool's output)
    // 0.9.9m: -v2, its progress on stderr (TDDErrStream), for ytool's line
    Result := Result + ' -v2 -t' + Min(Threads, 8).ToString + ' ' +
      IfThen(Input = '-', '-', '"' + Input + '"') + ' -';
  end
  else
  begin
    Result := SREP_ENCODE_METHOD + StoreDD.ToString + 'f' + DDParams(SrepCfg);
    // -temp= one per worker, in this run's own directory (SrepDir):
    // future-LZ re-reads its input, so compressing from stdin keeps a copy,
    // named srep-data.tmp in the working directory unless told otherwise.
    // 0.9.9n: names relative to SrepDir, where srep starts (the library
    // makes them whole again, SrepLibDLL): srep is a C program and takes its
    // arguments in the ANSI code page, and "salida 日本\ytool_..-dd.tmp" or,
    // for the library, any accent was a file it could not open. Relative to
    // SrepDir they are plain ASCII: "..\ytool_..-dd.tmp", "srep0.tmp".
    if Input = '-' then
      Result := Result + ' "-temp=srep' + Index.ToString + '.tmp"';
    if Input = '-' then
      Result := Result + ' -t' + Threads.ToString + ' - -'
    else
      Result := Result + ' -t' + Threads.ToString + ' "' +
        ExtractRelativePath(SrepDir, Input) + '" -';
  end;
end;

function DDDecodeArgs: String;
begin
  if StoreDD = DD_OSREP then
  begin
    OsrepCheckVersion;
    if OsrepTemp then
      Result := '-d "--temp=' + ExcludeTrailingPathDelimiter(SrepDir) + '" - -'
    else
      Result := '-d - -';
  end
  else
    Result := '-d' + DDParams(SrepCfg) + ' - -';
end;

// The program a container made with -dd1..5 / -ddo needs, with a message that
// says so when it is missing (it used to be a bare read error).
procedure DDRequire;
begin
  if (StoreDD <> DD_OSREP) and SrepLibDLL.DLLLoaded then
    exit;
  if (StoreDD = DD_OSREP) and OsrepLib.Available then
    exit;
  if not FileExists(ExpandPath(PluginsPath + DDExe, True)) then
    raise Exception.CreateFmt('this file was made with %s (-dd%s): put "%s" ' +
      'next to ytool to decode it', [DDName, IfThen(StoreDD = DD_OSREP, 'o',
      StoreDD.ToString), DDExe]);
end;

function EncData(Input, Output: TStream; Index, Depth: Integer): Boolean;

  function FSMode(OpenAndUse: Boolean): Word;
  begin
    if OpenAndUse then
      Result := fmOpenReadWrite or fmShareDenyNone
    else
      Result := fmCreate;
  end;

var
  TempOutput, LStream: TStream;
  StreamInfo: TEncodeSI;
  StreamHeader: TStreamHeader;
  StreamCount1, StreamCount2: Integer;
  BlockSize: Int64;
  UI32: UInt32;
  I, J, K, L, X, Y, Z: Integer;
  S, T: String;
  W: Word;
  I64: Int64;
  LastStream, LastPos: Int64;
  LastIndex: Integer;
  CurrSize: Cardinal;
  DupBool: Boolean;
  DupIdx1, DupIdx2, DupIdx3, DupCount: Integer;
  DupTyp1: TDuplicate2;
  DupTyp2: TDuplicate3;
  ErrStream: TStringStream;
  SrepProc: TProcessStream;
  LitState: XXH64_state_t;
  LitHash: XXH64_hash_t;
  LOutput, LCache: TStream;
  List: TStringDynArray;
  procedure SaveResources;
  var
    C, D: Integer;
    B: Byte;
    Bytes: TBytes;
    List: array of TResData;
  begin
    if Depth = 0 then
    begin
      // 0.9.9ah: what there is now. One that a thread added while these were
      // written was counted as written too, and the .ytp did not have it
      EnterCriticalSection(ResLock);
      try
        C := Length(Resources) - ResCount;
        SetLength(List, C);
        for D := 0 to Pred(C) do
          List[D] := Resources[ResCount + D];
        ResCount := Length(Resources);
      finally
        LeaveCriticalSection(ResLock);
      end;
      TempOutput.WriteBuffer(C, C.Size);
      for D := Low(List) to High(List) do
      begin
        Bytes := BytesOf(List[D].Name);
        B := Length(Bytes);
        TempOutput.WriteBuffer(B, B.Size);
        TempOutput.WriteBuffer(Bytes[0], B);
        TempOutput.WriteBuffer(List[D].Size, List[D].Size.Size);
        TempOutput.WriteBuffer(List[D].Data^, List[D].Size);
      end;
    end;
  end;

  procedure UpdateInfo;
  begin
    if NULLOUT then
      if StoreDD > 0 then
        EncInfo.SrepSize := TProcessStream(TBufferedStream(LOutput)
          .Instance).OutSize;
    if COMPRESS = 1 then
      EncInfo.CompSize := TLZMACompressStream(Output).OutSize
    else if COMPRESS = 2 then
      EncInfo.CompSize := TProcessStream(TBufferedStream(Output)
        .Instance).OutSize;
  end;

begin
  if (Depth = 0) then
  begin
    LCache := nil;
    I64 := CACHE div 2;
    if (I64 > 0) and ((NULLOUT = False) or (COMPRESS > 0)) then
    begin
      LCache := TMemoryStreamEx.Create(True, GetMemory(I64), I64);
      LCache.Size := I64;
    end;
    // 0.9.9m: reads srep's/OSREP's progress as it comes
    ErrStream := TDDErrStream.Create;
    DDPermille := -1;
    DDPass := 0;
    if NULLOUT then
    begin
      if StoreDD > 0 then
      begin
        LOutput := TBufferedStream.Create
          (TProcessStream.Create(ExpandPath(PluginsPath + DDExe, True),
          DDEncodeArgs(Index, Max(1, Length(Tasks) div
          AtomicIncrement(OsrepActive)), '-'), SrepDir, nil, Output,
          ErrStream, SrepSeedEnv), False, YTOOL_BSIZE);
        TProcessStream(TBufferedStream(LOutput).Instance).Execute;
      end
      else
        LOutput := Output;
    end
    else if StoreDD > -2 then
    begin
      // Was ytool-dd.tmp for every run: two precomps with -dd in one folder
      // wrote into each other's file, and the result did not decode (the
      // XTP2 check caught it). Not in the system's temp folder: it is as big
      // as the output, and /tmp is often in memory. 0.9.9k: next to the
      // output, not in the current folder (which may be one ytool cannot
      // write to, as the GUI's in Program Files), and in Cleanup's list.
      S := CleanupTempName('dd');
      LOutput := TInputFile.Create(S, fmCreate or fmShareDenyNone);
      CleanupSetHandle(S, TFileStream(LOutput).Handle);
      LOutput := TBufferedStream.Create(LOutput, False, YTOOL_BSIZE);
    end
    else
      LOutput := Output;
    TempOutput := TCacheWriteStream.Create(LOutput, LCache);
  end
  else
    TempOutput := Output;
  if NULLOUT then
    LStream := TempOutput
  else
    LStream := Output;
  Result := False;
  DupIdx1 := 0;
  with ComVars1[Depth] do
  begin
    LastStream := 0;
    if Depth = 0 then
    begin
      StreamCount2 := 0;
      TDataStore1(DataStore).Load;
    end;
    while not DataStore.Done do
    begin
      if (Depth = 0) and (Length(Tasks) > 1) then
        if IsErrored(Tasks) then
          for I := Low(Tasks) to High(Tasks) do
            Tasks[I].RaiseError;
      for I := Low(InfoStore1) to High(InfoStore1) do
      begin
        if (Depth > 0) and (I <> Index) then
          continue;
        InfoStore1[I].Count := 0;
        StrIdx[I] := -1;
        DepthIdx1[I] := -1;
        DepthIdx2[I] := -1;
        if Depth = 0 then
        begin
          Scanned1[I] := False;
          Scanned2[I] := False;
          Processed[I] := False;
          Helping[I] := False;
        end;
      end;
      for I := Low(Tasks) to High(Tasks) do
      begin
        if (Depth > 0) and (I <> Index) then
          continue;
        if Depth = 0 then
          ThrIdx[I] := 0;
        MemOutput1[I].Position := 0;
        MemOutput2[I].Position := 0;
        MemPatch[I].Position := 0;
        CurPosP[I] := 0;
        CurPos1[I] := 0;
        CurPos2[I] := 0;
        CurTransfer[I] := '';
        if (Depth = 0) and (Length(Tasks) > 1) then
        begin
          Tasks[I].Update(I, Depth);
          Tasks[I].Perform(EncThread);
          Tasks[I].Start;
        end
        else
          EncThread(Index, Depth);
      end;
      for I := Low(InfoStore1) to High(InfoStore1) do
      begin
        if Depth = 0 then
        begin
          while Processed[I] = False do
          begin
            if Length(Tasks) > 1 then
              if IsErrored(Tasks) then
                for X := Low(Tasks) to High(Tasks) do
                  Tasks[X].RaiseError;
            Sleep(10);
          end;
          for J := Low(ThrIdx) to High(ThrIdx) do
            while ThrIdx[J] = I do
            begin
              if Length(Tasks) > 1 then
                if IsErrored(Tasks) then
                  for X := Low(Tasks) to High(Tasks) do
                    Tasks[X].RaiseError;
              Sleep(10);
            end;
          // Counted once the slot is processed, not when its wait starts: the
          // progress line reads it as the bytes done.
          Inc(EncInfo.InSize, TDataStore1(DataStore).Size(I));
        end
        else if I <> Index then
          continue;
        LastIndex := 0;
        // -t>1 non-determinism (real bug, found investigating a request from
        // zpaq-std for thread-count-independent output): when Threads doesn't
        // evenly divide the real chunk count, the last read round has "phantom"
        // slots with zero real chunk bytes (TDataStore1.Done is keyed only on
        // slot 0, so the round still runs for every slot -- see
        // common/Utils.pas's Load/LoadEx). Without this guard, a phantom slot
        // still runs the block below once (its InfoStore1[I] is empty, so the
        // stream-walking loops inside are no-ops) and emits a fully valid but
        // pointless 20-byte all-zero record (4B resource-diff count + 12B
        // empty stream-count/blocksize header + 4B zero tail-literal count) --
        // harmless to decode, but its presence (and how many phantom slots
        // exist) depends on Threads, making output bytes vary with -t# even
        // though nothing of substance differs. LastStream/LoadEx below stay
        // unconditional: LastStream's update is already a no-op here (Size(I)
        // is 0), and LoadEx's own internal FIndex advances once per I>0
        // regardless of which I triggered it, not tied to this slot's content.
        if (Depth > 0) or (TDataStore1(DataStore).Size(I) > 0) then
        repeat
          LastPos := LastStream;
          MemStream[I].Position := 0;
          StreamCount1 := 0;
          BlockSize := 0;
          CurrSize := 0;
          MemStream[I].WriteBuffer(StreamCount1, StreamCount1.Size);
          MemStream[I].WriteBuffer(BlockSize, BlockSize.Size);
          InfoStore1[I].Index := LastIndex;
          J := InfoStore1[I].Get(StreamInfo);
          while J >= 0 do
          begin
            if (Depth = 0) and (StreamCount1 > 0) and
              (CurrSize + Max(StreamInfo.OldSize, StreamInfo.NewSize) >=
              DecodeMemBlock) then
            begin
              InfoStore1[I].Index := InfoStore1[I].Index - 1;
              break;
            end;
            if (StreamInfo.Status <> TStreamStatus.Success) or
              (LastStream > StreamInfo.ActualPosition) or
              (StreamInfo.ActualPosition >= DataStore.Size(I)) then
            begin
              if LastStream > StreamInfo.ActualPosition then
              begin
                if StreamInfo.Status = TStreamStatus.Success then
                begin
                  AtomicDecrement(EncInfo.Processed);
                  CompSub(StreamInfo.Comp, StreamInfo.OldSize);
                end;
                AtomicDecrement(EncInfo.Count);
              end;
              InfoStore1[I].Delete(J);
            end
            else
            begin
              Inc(StreamCount1);
              if Depth = 0 then
              begin
                Inc(StreamCount2);
                Inc(EncInfo.DupSize0, StreamInfo.NewSize + StreamInfo.ExtSize);
              end;
              DupBool := False;
              if (Depth = 0) and (StoreDD > -2) then
                DupBool := not FindOrAddDD(StreamInfo, @DupIdx2, @DupIdx3,
                  @DupCount);
              if DupBool then
              begin
                Int64Rec(I64).Lo := StreamCount2 - 1;
                Int64Rec(I64).Hi := DupIdx3;
                // 0.8.3: DDInfo2 grows geometrically (live count DDInfo2Count); it is trimmed
                // before consuming it at finalization (Length/indexing at ~2452-2487).
                if DDInfo2Count >= Length(DDInfo2) then
                  SetLength(DDInfo2, Max(8, Length(DDInfo2) * 2));
                DDInfo2[DDInfo2Count] := I64;
                Inc(DDInfo2Count);
                Inc(EncInfo.DupCount);
                if DupCount = 1 then
                  Inc(EncInfo.DecMem2, StreamInfo.OldSize);
                Inc(EncInfo.DupSize1, StreamInfo.OldSize);
                Inc(EncInfo.DupSize2, StreamInfo.NewSize + StreamInfo.ExtSize);
                FillChar(StreamHeader, SizeOf(TStreamHeader), 0);
                StreamHeader.Kind := DUPLICATED_STREAM;
                StreamHeader.Option := DupIdx2;
              end
              else
              begin
                StreamHeader.Kind := DEFAULT_STREAM;
                if StreamInfo.ExtSize > 0 then
                  StreamHeader.Kind := StreamHeader.Kind or EXTENDED_STREAM;
                if StreamInfo.ExtSize < 0 then
                  StreamHeader.Kind := StreamHeader.Kind or NESTED_STREAM;
                StreamHeader.OldSize := StreamInfo.OldSize;
                StreamHeader.NewSize := StreamInfo.NewSize;
                StreamHeader.Resource := StreamInfo.Resource;
                if StreamInfo.ExtSize > 0 then
                begin
                  Inc(StreamHeader.NewSize, StreamInfo.ExtSize);
                  Inc(StreamHeader.NewSize, StreamInfo.ExtSize.Size);
                end;
                StreamHeader.Codec := StreamInfo.Codec;
                StreamHeader.Checksum := StreamInfo.Checksum;
                StreamHeader.Option := StreamInfo.Option;
                Inc(BlockSize, StreamHeader.NewSize);
                EncInfo.DecMem0 := Max(EncInfo.DecMem0,
                  Max(StreamHeader.OldSize, StreamHeader.NewSize));
                Inc(CurrSize, Max(StreamHeader.OldSize, StreamHeader.NewSize));
              end;
              MemStream[I].WriteBuffer(StreamHeader, SizeOf(TStreamHeader));
              LastStream := Int64(StreamInfo.ActualPosition) +
                StreamInfo.OldSize;
            end;
            // 0.9.9ao: only with a stream in it (-db0: a block with none came
            // out wrong, and the .ytp did not decode)
            if (Depth = 0) and (StreamCount1 > 0) and
              (CurrSize >= DecodeMemBlock) then
              break;
            J := InfoStore1[I].Get(StreamInfo);
          end;
          EncInfo.DecMem1 := Max(EncInfo.DecMem1, CurrSize);
          if InfoStore1[I].Count > 0 then
            Result := True
          else if Depth > 0 then
            exit;
          I64 := MemStream[I].Position;
          MemStream[I].Position := 0;
          MemStream[I].WriteBuffer(StreamCount1, StreamCount1.Size);
          MemStream[I].WriteBuffer(BlockSize, BlockSize.Size);
          begin
            SaveResources;
            TempOutput.WriteBuffer(MemStream[I].Memory^, I64);
          end;
          if Depth = 0 then
            Inc(EncInfo.InflSize, I64);
          InfoStore1[I].Index := LastIndex;
          J := InfoStore1[I].Get(StreamInfo);
          while J >= 0 do
          begin
            DupBool := False;
            if (Depth = 0) and (StoreDD > -2) then
              DupBool := FindDD(StreamInfo, @DupIdx2, nil, @DupCount);
            if (DupBool = False) or (DupIdx1 = DupIdx2) then
            begin
              if StreamInfo.ExtSize < 0 then
              begin
                ThreadSync[StreamInfo.Thread].Acquire;
                try
                  TempOutput.WriteBuffer
                    ((PByte(MemOutput2[StreamInfo.Thread].Memory) +
                    StreamInfo.StorePosition)^, StreamInfo.NewSize);
                finally
                  ThreadSync[StreamInfo.Thread].Release;
                end;
              end
              else
                TempOutput.WriteBuffer
                  ((PByte(MemOutput1[StreamInfo.Thread].Memory) +
                  StreamInfo.StorePosition)^, StreamInfo.NewSize);
              if Depth = 0 then
                Inc(EncInfo.InflSize, StreamInfo.NewSize);
              if StreamInfo.ExtSize > 0 then
              begin
                // (that thread may still be adding to it)
                ThreadSync[StreamInfo.ExtThread].Acquire;
                try
                  TempOutput.WriteBuffer
                    ((PByte(MemPatch[StreamInfo.ExtThread].Memory) +
                    StreamInfo.ExtPosition)^, StreamInfo.ExtSize);
                finally
                  ThreadSync[StreamInfo.ExtThread].Release;
                end;
                TempOutput.WriteBuffer(StreamInfo.ExtSize,
                  StreamInfo.ExtSize.Size);
                if Depth = 0 then
                  Inc(EncInfo.InflSize, StreamInfo.ExtSize +
                    StreamInfo.ExtSize.Size);
              end;
            end;
            Inc(DupIdx1);
            if Succ(J - LastIndex) = StreamCount1 then
              break;
            J := InfoStore1[I].Get(StreamInfo);
          end;
          InfoStore1[I].Index := LastIndex;
          XXH64_reset(LitState, 0);
          J := InfoStore1[I].Get(StreamInfo);
          while J >= 0 do
          begin
            UI32 := StreamInfo.ActualPosition - LastPos;
            TempOutput.WriteBuffer(UI32, UI32.Size);
            XXH64_update(LitState, @UI32, UI32.Size);
            if UI32 > 0 then
            begin
              TempOutput.WriteBuffer
                ((PByte(DataStore.Slot(I).Memory) + LastPos)^, UI32);
              XXH64_update(LitState, PByte(DataStore.Slot(I).Memory) + LastPos,
                UI32);
            end;
            if Depth = 0 then
              Inc(EncInfo.InflSize, UI32 + UI32.Size);
            LastPos := StreamInfo.ActualPosition + StreamInfo.OldSize;
            // stream coverage (0.9.6): sum of the original size (in the
            // file) of each confirmed stream, for the % vs raw data.
            if Depth = 0 then
              Inc(EncInfo.CovSize, StreamInfo.OldSize);
            if Succ(J - LastIndex) = StreamCount1 then
              break;
            J := InfoStore1[I].Get(StreamInfo);
          end;
          Inc(LastIndex, StreamCount1);
          if LastIndex = InfoStore1[I].Count then
            UI32 := Max(DataStore.Size(I) - LastPos, 0)
          else
            UI32 := 0;
          TempOutput.WriteBuffer(UI32, UI32.Size);
          XXH64_update(LitState, @UI32, UI32.Size);
          if UI32 > 0 then
          begin
            TempOutput.WriteBuffer
              ((PByte(DataStore.Slot(I).Memory) + LastPos)^, UI32);
            XXH64_update(LitState, PByte(DataStore.Slot(I).Memory) + LastPos,
              UI32);
          end;
          LitHash := XXH64_digest(LitState);
          TempOutput.WriteBuffer(LitHash, LitHash.Size);
          if Depth = 0 then
            Inc(EncInfo.InflSize, UI32 + UI32.Size + LitHash.Size);
        until LastIndex = InfoStore1[I].Count;
        LastStream := Max(LastStream - DataStore.Size(I), 0);
        if Depth = 0 then
          if I > 0 then
            TDataStore1(DataStore).LoadEx;
      end;
      if Depth = 0 then
      begin
        UpdateInfo;
        TDataStore1(DataStore).LoadEx;
        if Length(Tasks) > 1 then
          WaitForAll(Tasks);
      end
      else
        break;
    end;
    begin
      SaveResources;
      StreamCount1 := StreamCount1.MinValue;
      TempOutput.WriteBuffer(StreamCount1, StreamCount1.Size);
    end;
    if Depth = 0 then
      Inc(EncInfo.InflSize, StreamCount1.Size);
  end;
  if Depth = 0 then
  begin
    Input.Free;
    if DBFile <> '' then
    begin
      with WorkStream[0] do
      begin
        Position := 0;
        for W := Low(DBInfo) to High(DBInfo) do
        begin
          J := DBCount[W];
          if J > 0 then
          begin
            WriteBuffer(W, W.Size);
            WriteBuffer(J, J.Size);
            for K := 0 to J - 1 do
              WriteBuffer(DBInfo[W, K], SizeOf(TDatabase));
          end;
        end;
      end;
      with TFileStream.Create(DBFile, fmCreate) do
      begin
        WriteBuffer(WorkStream[0].Memory^, WorkStream[0].Position);
        Free;
      end;
    end;
    if StoreDD > -2 then
    begin
      // 0.8.3: trims DDList1/DDInfo2 from geometric capacity to their live count before
      // iterating them via Low/High/Length; restores lengths identical to the previous code.
      SetLength(DDList1, DDList1Count);
      SetLength(DDInfo2, DDInfo2Count);
      WorkStream[0].Position := 0;
      ComVars1[0].MemStream[0].Position := 0;
      UI32 := 0;
      for I := Low(DDList1) to High(DDList1) do
      begin
        J := Int64Rec(DDList1[I]).Words[0];
        X := Int64Rec(DDList1[I]).Hi;
        DupTyp1.Index := DDInfo1[J, X].Index1;
        DupTyp1.Count := DDInfo1[J, X].Count;
        DupTyp2.Size := DDInfo1[J, X].Size;
        DupTyp2.Index := DDInfo1[J, X].Index1;
        DupTyp2.Count := DDInfo1[J, X].Count;
        if DupTyp1.Count > 0 then
        begin
          WorkStream[0].WriteBuffer(DupTyp1, SizeOf(TDuplicate2));
          Inc(UI32);
        end;
        ComVars1[0].MemStream[0].WriteBuffer(DupTyp2, SizeOf(TDuplicate3));
      end;
      LStream.WriteBuffer(UI32, UI32.Size);
      LStream.WriteBuffer(WorkStream[0].Memory^, WorkStream[0].Position);
      SetLength(DDCount1, 0);
      EncInfo.DecMem3 := 0;
      K := Length(DDList1);
      L := Length(DDInfo2);
      X := 0;
      Y := 0;
      for I := 0 to StreamCount2 - 1 do
      begin
        if X < K then
        begin
          DupTyp2 := (PDuplicate3(ComVars1[0].MemStream[0].Memory) + X)^;
          if DupTyp2.Index = I then
          begin
            if DupTyp2.Count > 0 then
            begin
              DupBool := False;
              for J := Low(DDCount1) to High(DDCount1) do
              begin
                if DDCount1[J] < 0 then
                  if DupTyp2.Size <= -DDCount1[J] then
                  begin
                    DupBool := True;
                    DDCount1[J] := -DDCount1[J];
                    break;
                  end;
              end;
              if not DupBool then
              begin
                J := Length(DDCount1);
                Insert(DupTyp2.Size, DDCount1, J);
                Inc(EncInfo.DecMem3, DupTyp2.Size);
              end;
              (PDuplicate3(ComVars1[0].MemStream[0].Memory) + X)^.Size := J;
            end;
            Inc(X);
          end;
        end;
        if Y < L then
          if Int64Rec(DDInfo2[Y]).Lo = I then
          begin
            Z := Int64Rec(DDInfo2[Y]).Hi;
            Dec((PDuplicate3(ComVars1[0].MemStream[0].Memory) + Z)^.Count);
            if (PDuplicate3(ComVars1[0].MemStream[0].Memory) + Z)^.Count = 0
            then
            begin
              J := (PDuplicate3(ComVars1[0].MemStream[0].Memory) + Z)^.Size;
              DDCount1[J] := -DDCount1[J];
            end;
            Inc(Y);
          end;
      end;
      LStream.WriteBuffer(EncInfo.DecMem3, EncInfo.DecMem3.Size);
      try
        EncFree;
      finally
      end;
      if NULLOUT then
      begin
        if StoreDD > 0 then
        begin
          (TempOutput as TCacheWriteStream).Finish;
          TempOutput.Free;
          TBufferedStream(LOutput).Flush;
          TProcessStream(TBufferedStream(LOutput).Instance)
            .WriteBuffer(StoreDD, 0);
          TProcessStream(TBufferedStream(LOutput).Instance).Wait;
          try
            SrepFinish(TProcessStream(TBufferedStream(LOutput).Instance),
              ErrStream, 'compressing');
          finally
            AtomicDecrement(OsrepActive);
          end;
          UpdateInfo;
          LOutput.Free;
        end;
      end
      else
      begin
        S := TFileStream(TBufferedStream(LOutput).Instance).FileName;
        // about to be closed: a cancel must not close that handle number
        CleanupSetHandle(S, 0);
        (TempOutput as TCacheWriteStream).Finish;
        TempOutput.Free;
        TBufferedStream(LOutput).Flush;
        if StoreDD > 0 then
        begin
          // Closed before the deduplicator opens it: on Windows a file ytool
          // still holds cannot be opened by osrep ("being used by another
          // process", exit 3); srep's fopen happened to share it.
          FreeAndNil(LOutput);
          SetEncStage(STAGE_DEDUP);
          // S is relative to the user's directory; srep starts in SrepDir.
          SrepProc := TProcessStream.Create(ExpandPath(PluginsPath + DDExe,
            True), DDEncodeArgs(Index, Max(1, Length(Tasks) div
            AtomicIncrement(OsrepActive)), ExpandFileName(S)),
            SrepDir, nil, Output, ErrStream, SrepSeedEnv);
          try
            try
              if not SrepProc.Execute then
                raise Exception.Create(DDName + ' could not be started: ' +
                  ExpandPath(PluginsPath + DDExe, True));
              while SrepProc.Running do
              begin
                EncInfo.SrepSize := SrepProc.OutSize;
                Sleep(100);
              end;
              SrepFinish(SrepProc, ErrStream, 'compressing');
              EncInfo.SrepSize := SrepProc.OutSize;
            finally
              AtomicDecrement(OsrepActive);
              SrepProc.Free;
            end;
          except
            // also when the deduplicator failed: the scratch copy is not
            // left behind. An except block, not "ExceptObject <> nil" in the
            // finally: on i386-win32 that is nil there, and every failure
            // left the copy (measured on Windows 10, x86 only).
            DeleteFile(S);
            CleanupRemove(S);
            raise;
          end;
        end
        else
          Output.CopyFrom(TBufferedStream(LOutput).Instance, 0);
        LOutput.Free;
        DeleteFile(S);
        CleanupRemove(S);
      end;
    end
    else
    begin
      UpdateInfo;
      (TempOutput as TCacheWriteStream).Finish;
      TempOutput.Free;
      try
        EncFree;
      finally
      end;
    end;
    // Aca habia un scrape del stderr de srep buscando el literal
    // 'Decompression memory is ' para llenar EncInfo.SrepMem. Sacado por tres
    // razones medidas, no por estilo:
    //
    // 1. El valor era SIEMPRE 0, comprobado con el osrep64 de omega-srep que
    //    se shipeaba entonces (1.0.5) en -m3, -m4 y -m5 con 8 MB de entrada
    //    con duplicados reales. El unico consumo era una linea que le mostraba
    //    ese cero al usuario.
    // 2. El literal depende de la version: omega-srep lo cambio en 1.0.6 a
    //    'Decompression memory with -m<N> is ', asi que subir el pin lo
    //    rompia, y en 2.x la linea no existe en compresion. Con el
    //    Intensity/srep actual la linea SI existe y trae un valor real
    //    ('Decompression memory is 0 mb' en -m3 sobre 1 MB), pero el texto
    //    sigue siendo un printf condicional del binario, no una interfaz.
    // 3. Ese texto nunca fue interfaz. No hay a quien pedirle estabilidad.
    //
    // El stderr se sigue capturando: no cuesta nada y es de donde habria que
    // sacar los errores del hijo el dia que se reporten. Hoy no se reportan, y
    // el call site de descompresion de este archivo ni siquiera lo pide.
    ErrStream.Free;
  end;
end;

type
  PStreamInfo = ^TStreamInfo;

  TStreamInfo = record
    Count: Integer;
    Pos: TArray<Int64>;
    Completed: TArray<Byte>; // SI_*
    procedure Init;
    procedure Free;
    procedure SetCount(ACount: Integer);
  end;

  TCommonVarsDec = record
    DecInput, DecOutput: TArray<TStream>;
    MemStream1: TArray<TMemoryStream>;
    MemStream2: TArray<TMemoryStreamEx>;
    MemInput: TArray<TMemoryStream>;
    MemOutput1, MemOutput2: TArray<TMemoryStream>;
    StreamCount: TArray<PInteger>;
    StreamInfo: TArray<PStreamInfo>;
    StreamIdx: TArray<PInteger>;
    LitState: TArray<XXH64_state_t>;   // per Index: this block's literal hash
    // nested blocks only, per Index: the tasks in the block being restored,
    // and its number
    Helpers, BlockGen: TArray<Integer>;
  end;

const
  // a stream of an open block: waiting or being restored, done, or left for
  // later by a task with no memory for it
  SI_OPEN = 0;
  SI_DONE = 1;
  SI_AGAIN = 2;
  SI_FAILED = 3;  // its error is in DecFails

procedure TStreamInfo.Init;
begin
  Count := 0;
  SetLength(Pos, 0);
  SetLength(Completed, 0);
end;

procedure TStreamInfo.Free;
begin
  Init;
end;

procedure TStreamInfo.SetCount(ACount: Integer);
begin
  if ACount > Count then
  begin
    SetLength(Pos, ACount);
    SetLength(Completed, ACount);
  end;
  Count := ACount;
end;

function CalcDupSysMem(Ahead: Int64): Int64;
begin
  if DupSysMem <= 0 then
    Result := Max(0, Abs(DupSysMem) - GetUsedProcessMemory({$IFDEF MSWINDOWS}GetCurrentProcess{$ELSE}0{$ENDIF}))
  else
    Result := Max(0, DupSysMem - GetUsedSystemMemory);
  Result := Min(Result,
    Max(0, Min(YTOOL_MEMLIMIT - GetUsedProcessMemory({$IFDEF MSWINDOWS}GetCurrentProcess{$ELSE}0{$ENDIF}),
    GetFreeSystemMemory - YTOOL_FREEMEM) - Ahead));
end;

{$IFDEF LINUX}
// the address space in use
function DecVmSize: Int64;
var
  F: TextFile;
  L: String;
begin
  Result := 0;
  AssignFile(F, '/proc/self/statm');
  {$I-}
  Reset(F);
  if IOResult <> 0 then
    exit;
  ReadLn(F, L);
  CloseFile(F);
  {$I+}
  if IOResult = 0 then
    Result := StrToInt64Def(L.Split([' '])[0], 0) * 4096;
end;
{$ENDIF}

// How much of the blocks that follow decode keeps in memory (DecAhead). Files
// with fast streams do not fill it: it reads ahead only while it waits.
// YTOOL_AHEAD=<MB> sets it, for tests; 0 is one block at a time.
function DecAheadSize(Threads: Integer; Nested: Boolean): Int64;
var
  N: Integer;
  Room: Int64;
{$IFDEF LINUX}
  Lim: TRLimit;
{$ENDIF}
begin
  if Threads < 2 then
    exit(0);
  if TryStrToInt(GetEnvironmentVariable('YTOOL_AHEAD'), N) and (N >= 0) then
    exit(Int64(N) shl 20);
{$IFDEF CPU64}
  Result := EnsureRange(Int64(Threads) shl 25, Int64(1) shl 26,
    Int64(1) shl 29);
{$ELSE}
  Result := EnsureRange(Int64(Threads) shl 22, Int64(1) shl 24,
    Int64(1) shl 26);
  Result := Min(Result, Max(0, YTOOL_MEMLIMIT - GetUsedProcessMemory(
    {$IFDEF MSWINDOWS}GetCurrentProcess{$ELSE}0{$ENDIF})) div 8);
{$ENDIF}
  Room := GetFreeSystemMemory;
{$IFDEF LINUX}
  // ulimit -v
  if (FpGetRLimit(RLIMIT_AS, @Lim) = 0) and (Lim.rlim_cur > 0) and
    (Lim.rlim_cur < High(PtrInt)) then
    // nested streams and duplicates take memory of their own, and cannot
    // give it back half way
    if Nested or (StoreDD > -2) then
      Result := 0
    else
      Result := Min(Result, Max(0, Int64(Lim.rlim_cur) - DecVmSize) div 4);
{$ENDIF}
  if Room <= 0 then
    Result := Min(Result, Int64(1) shl 26)
  else
    Result := Min(Result, Max(0, Room - YTOOL_FREEMEM) div 4);
end;

type
  TDecFail = record
    Slot, Stream: Integer;
    Cls: ExceptClass;
    Msg: String;
  end;

var
  NStream: TArrayStream;
  DataMgr: TDataManager;
  ComVars2: TArray<TCommonVarsDec>;
  DDList2: TArray<TDuplicate2>;
  DDCount2: Integer;
  DDIndex1, DDIndex2: Integer;

  // 0.9.9ai: decode with several tasks restores the streams of the blocks
  // that follow while the first one is finished (DecAhead). A block took
  // 16 MB of the input and ended before the next was read: with slow streams
  // of very different sizes (-mfsb) one of them kept the other threads
  // waiting (TUNIC, -t16: 4.5 threads busy, 12 minutes).
  // At depth 0 the arrays of ComVars2 that hold a block go by slot; block Q
  // is in slot Q mod DecSlots.
  DecSlots: Integer = 1;
  DecClosed, DecOpened: Integer;       // the blocks between them are open
  // Streams are given to tasks only when all their data is in memory. DecLock
  // guards these (and DecClosed, DecOpened); nothing else is locked, read,
  // written or restored while it is held.
  DecLock: TCriticalSection = nil;
  DecPending: Integer = 0;             // read and not taken, in all slots
  DecReady, DecNext: TArray<Integer>;  // per slot: streams read, taken
  DecWindow: Int64 = 0;                // bytes of blocks in memory
  DecTrim: Int64 = 0;                  // what a task keeps between streams
  // the main thread restores a stream itself, as task 0
  DecDirect: Boolean = False;
  // what is written of what was read, in millionths: the position in the input
  // runs ahead of the output (InputDone)
  DecShare: Integer = 1000000;
  DecShown: Int64 = 0;
  // a task had no memory for its stream (DecAheadTask)
  DecNoMem: Boolean = False;
  // per task: its stream may have been changed in place, so it cannot be
  // restored again (the crypto codecs, plugins)
  DecTouched: TArray<Boolean>;
  // Streams of depth 0 with an error (DecLock). The main thread raises it when
  // it gets there: of several, the first of the file, as when one block was
  // read at a time.
  DecFails: TArray<TDecFail>;

procedure PrecompOutput2(Instance: Integer; const Buffer: Pointer;
  Size: Integer);
begin
  // Alimenta el digest del stream que se esta restaurando. Va aca y no
  // despues de Restore porque en el camino no-MT estos bytes se escriben
  // directo a la salida y no quedan en ningun buffer.
  if VerifyOn[Instance] then
    XXH3_128bits_update(VerifySt[Instance]^, Buffer, Size);
  Inc(RestoredBytes[Instance], Size);
  with ComVars2[CurDepth[Instance]] do
    DecOutput[Instance].WriteBuffer(Buffer^, Size);
  if (StoreDD > -2) and (CurDepth[Instance] = 0) then
    if ((DDIndex2 < DDCount2) and (DDIndex1 = DDList2[DDIndex2].Index)) then
    begin
      // 0.8.3 (removes the decode memory calc from dedup): previously
      // CalcDupSysMem (2-4 /proc memory queries) was recalculated on EVERY output chunk of a
      // duplicate stream to readjust the RAM budget for the duplicate cache.
      // The budget is already set once in DecChunk (NStream.Add ... CalcDupSysMem);
      // the disk slot (TPrecompVMStream, ~1TB) absorbs any excess => removing
      // the per-chunk readjustment only changes RAM-vs-disk, not the decoded bytes.
      DataMgr.Write(DDIndex1, Buffer, Size);
    end;
end;

procedure PrecompOutput3(Instance: Integer; const Buffer: Pointer;
  Size: Integer);
begin
  // Alimenta el digest del stream que se esta restaurando. Va aca y no
  // despues de Restore porque en el camino no-MT estos bytes se escriben
  // directo a la salida y no quedan en ningun buffer.
  if VerifyOn[Instance] then
    XXH3_128bits_update(VerifySt[Instance]^, Buffer, Size);
  Inc(RestoredBytes[Instance], Size);
  with ComVars2[CurDepth[Instance]] do
    MemOutput1[Instance].WriteBuffer(Buffer^, Size);
end;

procedure DecThread(X, Y, Z: IntPtr); forward;
procedure DecTask(X, Y, Z, G: IntPtr); forward;
procedure DecAheadTask(Y: IntPtr); forward;

// 0.9.9d: what the decoder reads from a container is checked before it is
// used. A damaged header field (a size, a count, a codec number) was trusted
// and became an access violation, a range error, a hang or, for a negative
// stream count, a decode that wrote nothing and exited 0 (found by fuzzing
// the decoder: about 40 of 1,000 damaged .ytp files).
const
  DEC_MAXSTREAMS = 1 shl 24;     // streams in one block
  DEC_MAXBLOCK = Int64(1) shl 34;  // bytes of one block's data
  DEC_MAXDUPS = 1 shl 26;

procedure Damaged(const What: String);
begin
  raise Exception.Create('the container is damaged: ' + What);
end;

var
  // set by DecFree: no task is started and those running leave (an error in
  // the middle of a block)
  DecStopping: Boolean = False;
  // srep or OSREP while decode reads from it
  DecDDStream: TProcessStream = nil;

procedure DecCallThreads(Index, Depth: Integer);
var
  I: Integer;
begin
  for I := Low(Tasks) to High(Tasks) do
    // (0.9.9ai: not task 0 while the main thread works in its place: a stream
    // inside two others could start it, on the same buffers)
    if (I <> Index) and not (DecDirect and (I = 0)) then
    begin
      ThreadSync[I].Acquire;
      try
        if not DecStopping and (Tasks[I].Status = TThreadStatus.tsReady) then
        begin
          Tasks[I].Update(Index, I, Depth, ComVars2[Depth].BlockGen[Index]);
          Tasks[I].Perform(DecTask);
          Tasks[I].Start;
        end;
      finally
        ThreadSync[I].Release;
      end;
    end;
end;

// One literal segment of a block: its length and bytes, copied to the output
// and, in XTP2, added to the block's hash.
procedure LitCopy(Index, Depth: Integer);
var
  UI32: UInt32;
  Buf: array [0 .. 65535] of Byte;
  N: Integer;
begin
  with ComVars2[Depth] do
  begin
    DecInput[Index].ReadBuffer(UI32, UI32.Size);
    if not LITHASH then
    begin
      if UI32 > 0 then
        CopyStreamEx(DecInput[Index], DecOutput[Index], UI32);
      exit;
    end;
    XXH64_update(LitState[Index], @UI32, UI32.Size);
    while UI32 > 0 do
    begin
      N := Min(UI32, SizeOf(Buf));
      DecInput[Index].ReadBuffer(Buf, N);
      XXH64_update(LitState[Index], @Buf, N);
      DecOutput[Index].WriteBuffer(Buf, N);
      Dec(UI32, N);
    end;
  end;
end;

// End of a block in XTP2: the hash written by encode against the one of the
// literal data just copied.
procedure LitCheck(Index, Depth: Integer);
var
  Stored: XXH64_hash_t;
begin
  if not LITHASH then
    exit;
  with ComVars2[Depth] do
  begin
    DecInput[Index].ReadBuffer(Stored, Stored.Size);
    if Stored <> XXH64_digest(LitState[Index]) then
      raise Exception.Create('the container is damaged: literal data of a ' +
        'block does not match its checksum');
  end;
end;

// A task gives back what a big stream made it take: the largest one of each
// kind stayed in every task until the end.
procedure DecTrimTask(T: IntPtr);
begin
  with ComVars2[0] do
  begin
    if MemOutput1[T].Size > DecTrim then
      MemOutput1[T].Clear;
    if MemOutput2[T].Size > DecTrim then
      MemOutput2[T].Clear;
  end;
  if WorkStream[T].Size > DecTrim then
  begin
    WorkStream[T].Size := 0; // Clear does not free it (TMemoryStreamEx2)
    WorkLastSize[T] := 0;
  end;
end;

// 0.9.9au: the error of a stream whose plugin is not here ('' if it is). It was
// an access violation, or "Error in the method '#4'". A program's plugin (<ytool>
// .ini) is told by the hash of its name; a library's only by its number among
// those precomp used, so with others here (Failed) it may have been one of them.
function PluginNeeded(Codec, Option: Integer; Failed: Boolean): String;
var
  I: Integer;
  Bytes: TBytes;
  S: String;
begin
  Result := '';
  if @Codecs[Codec].Restore = @PrecompEXE.Codec.Restore then
  begin
    for I := Low(DecMissing) to High(DecMissing) do
    begin
      Bytes := BytesOf(DecMissing[I]);
      if (Integer(Utils.Hash32(0, @Bytes[0], Length(Bytes))) xor Option) and
        $7FFFFFFF = 0 then
      begin
        S := PrecompEXE.MissingExe.Values[DecMissing[I]];
        if S <> '' then
          exit(Format('this file needs the plugin %s, whose program %s is not ' +
            'there', [DecMissing[I], S]));
        exit(Format('this file needs the plugin %s: its program and its entry ' +
          'in ytool.ini, next to ytool or in the folder of -bd<folder>',
          [DecMissing[I]]));
      end;
    end;
  end
  else if (@Codecs[Codec].Restore = @PrecompDLL.Codec.Restore) and
    (DecMissing <> nil) and (Failed or not PrecompDLL.HasPlugin(Option)) then
  begin
    for I := Low(DecMissing) to High(DecMissing) do
      S := S + IfThen(I > 0, ' or ', '') + DecMissing[I];
    Result := Format('this file needs the plugin %s: put it next to ytool, or ' +
      'give its folder with -bd<folder>', [S]);
  end;
end;

// Stream X of the block Index1, by task Index2. Pos: where it is in the
// block; not MT, moved to the next one.
procedure RestoreStream(MT: Boolean; X: Integer; var Pos: Int64;
  Index1, Index2, Depth: Integer);
var
  Y: Integer;
  SI: _StrInfo3;
  SH: PStreamHeader;
  UI32: UInt32;
  Ptr1, Ptr2: PByte;
  LOutput: _PrecompOutput;
  VerifyHash: XXH128_hash_t;
  S: String;
begin
  with ComVars2[Depth] do
  begin
    SH := PStreamHeader(MemStream1[Index1].Memory) + X;
    if MT then
    begin
      LOutput := @PrecompOutput3;
      MemOutput1[Index2].Position := 0;
    end
    else
    begin
      if (StoreDD > -2) and (Depth = 0) then
      begin
        Inc(DDIndex1);
        if ((DDIndex2 < DDCount2) and (DDIndex1 = DDList2[DDIndex2].Index))
        then
          DataMgr.Add(DDIndex1, SH^.OldSize, DDList2[DDIndex2].Count);
      end;
      LOutput := @PrecompOutput2;
      LitCopy(Index1, Depth);
    end;
    SI.OldSize := SH^.OldSize;
    SI.NewSize := SH^.NewSize;
    SI.Resource := SH^.Resource;
    SI.Option := SH^.Option;
    if Pos + SH^.NewSize > MemInput[Index1].Size then
      Damaged(Format('stream #%d runs past its block', [X]));
    Ptr1 := PByte(MemInput[Index1].Memory) + Pos;
    if SH^.Kind and EXTENDED_STREAM = EXTENDED_STREAM then
    begin
      if SI.NewSize < SI.NewSize.Size then
        Damaged(Format('stream #%d: extended data', [X]));
      SI.ExtSize := PInteger(Ptr1 + SI.NewSize - SI.NewSize.Size)^;
      if not InRange(SI.ExtSize, 0, SI.NewSize - SI.NewSize.Size) then
        Damaged(Format('stream #%d: extended size %d', [X, SI.ExtSize]));
      SI.NewSize := SI.NewSize - SI.ExtSize - SI.ExtSize.Size;
      Ptr2 := PByte(MemInput[Index1].Memory) + Pos + SI.NewSize;
    end
    else
    begin
      // a stale ExtSize from the previous stream let a codec read a patch
      // through a nil pointer (damaged Option asking for one)
      SI.ExtSize := 0;
      Ptr2 := nil;
    end;
    if SH^.Kind and NESTED_STREAM = NESTED_STREAM then
    begin
      MemStream2[Index2].Update(Ptr1, SI.NewSize);
      MemStream2[Index2].Size := SI.NewSize;
      MemStream2[Index2].Position := 0;
      MemOutput2[Index2].Position := 0;
      DecChunk(MemStream2[Index2], MemOutput2[Index2], Index2, Succ(Depth));
      if MemOutput2[Index2].Position < 2 * SI.NewSize.Size then
        Damaged(Format('nested stream #%d', [X]));
      SI.NewSize := PInteger(MemOutput2[Index2].Memory)^;
      if not InRange(SI.NewSize, 0, MemOutput2[Index2].Position - 2 *
        SI.NewSize.Size) then
        Damaged(Format('nested stream #%d: size %d', [X, SI.NewSize]));
      Ptr1 := PByte(MemOutput2[Index2].Memory) + SI.NewSize.Size;
      SI.ExtSize := PInteger(PByte(MemOutput2[Index2].Memory) +
        SI.NewSize.Size + SI.NewSize)^;
      if not InRange(SI.ExtSize, 0, MemOutput2[Index2].Position - 2 *
        SI.NewSize.Size - SI.NewSize) then
        Damaged(Format('nested stream #%d: extended size %d', [X, SI.ExtSize]));
      Ptr2 := PByte(MemOutput2[Index2].Memory) + SI.NewSize.Size + SI.NewSize
        + SI.ExtSize.Size;
    end;
    if SH^.Kind and DUPLICATED_STREAM = DUPLICATED_STREAM then
    begin
      if not MT then
        DataMgr.CopyData(SH^.Option, DecOutput[Index1]);
      AtomicIncrement(EncInfo.Processed);
      if MT then
      begin
        ReadWriteBarrier;
        StreamInfo[Index1]^.Completed[X] := SI_DONE;
      end;
      exit;
    end;
    // (0.9.9ai: of the task. Index1 is a block)
    CurCodec[Index2] := SH^.Codec;
    CurDepth[Index2] := Depth;
    Y := GetBits(SI.Option, 0, 3);
    if not InRange(Y, 0, Pred(Length(Codecs[SH^.Codec].Names))) then
      Y := 0;
    // Verificacion de contenido. Solo a profundidad 0: un stream anidado se
    // restaura dentro de la restauracion del padre y sus bytes ya entran en
    // el digest del padre, asi que hashearlo aparte contaria dos veces.
    VerifyOn[Index2] := (Depth = 0) and
      not((SH^.Checksum.low64 = 0) and (SH^.Checksum.high64 = 0));
    // XTP2 (0.9.9b on) writes every stream's checksum, and a 128-bit hash
    // of 0 does not happen: a zero there is damage that turned the check off
    if (Depth = 0) and LITHASH and not VerifyOn[Index2] then
      Damaged(Format('stream #%d: no checksum', [X]));
    if VerifyOn[Index2] then
      XXH3_128bits_reset(VerifySt[Index2]^);
    RestoredBytes[Index2] := 0;
    if MT and (Depth = 0) then
    begin
      // room for the result now: with no memory for it, the stream has not
      // been touched (DecAheadTask). The block has a place as large.
      if MemOutput1[Index2].Size < SH^.OldSize then
      begin
        MemOutput1[Index2].Clear;
        MemOutput1[Index2].Size := SH^.OldSize;
        MemOutput1[Index2].Position := 0;
      end;
      // (a plugin may write to its input too)
      DecTouched[Index2] := (@Codecs[SH^.Codec].Restore =
        @PrecompCrypto.Codec.Restore) or (@Codecs[SH^.Codec].Restore =
        @PrecompDLL.Codec.Restore) or (@Codecs[SH^.Codec].Restore =
        @PrecompEXE.Codec.Restore);
    end;
    // its library missing, a codec called a nil function (preflate: an
    // access violation in 0.9.9f); this way it gets the error that names
    // the library, below
    if (Length(Codecs[SH^.Codec].Names) > 0) and
      (CodecMissingLib(Codecs[SH^.Codec].Names[Y]) <> '') then
      raise Exception.CreateFmt('stream #%d needs ''%s'', whose library ' +
        '%s is not next to ytool', [X, Codecs[SH^.Codec].Names[Y],
        CodecMissingLib(Codecs[SH^.Codec].Names[Y])]);
    S := PluginNeeded(SH^.Codec, SI.Option, False);
    if S <> '' then
      raise Exception.Create(S);
    if (Codecs[SH^.Codec].Restore(Index2, Depth, Ptr1, Ptr2, SI, LOutput,
      @PrecompFunctions) = False) then
    begin
      VerifyOn[Index2] := False;
      S := PluginNeeded(SH^.Codec, SI.Option, True);
      if S <> '' then
        raise Exception.Create(S);
      // a codec slot with no names (a retired codec) has nothing at [Y]
      // (an if, not IfThen: IfThen evaluates both)
      if (Length(Codecs[SH^.Codec].Names) > 0) and
        (CodecMissingLib(Codecs[SH^.Codec].Names[Y]) <> '') then
        raise Exception.CreateFmt('stream #%d needs ''%s'', whose library ' +
          '%s is not next to ytool', [X, Codecs[SH^.Codec].Names[Y],
          CodecMissingLib(Codecs[SH^.Codec].Names[Y])])
      else if Length(Codecs[SH^.Codec].Names) > 0 then
        raise Exception.CreateFmt(SPrecompError3,
          [Codecs[SH^.Codec].Names[Y], X, Pos, Depth])
      else
        raise Exception.CreateFmt(SPrecompError3,
          ['#' + SH^.Codec.ToString, X, Pos, Depth]);
    end;
    if VerifyOn[Index2] then
    begin
      VerifyOn[Index2] := False;
      VerifyHash := XXH3_128bits_digest(VerifySt[Index2]^);
      // Esto es lo que antes no existia: hasta ahora el decode aceptaba un
      // stream restaurado comparando SOLO el tamano, asi que una corrupcion
      // en el cuerpo salia con exit 0 y datos distintos. Medido: 40 de 40
      // flips de un byte pasaban sin error.
      if (VerifyHash.low64 <> SH^.Checksum.low64) or
        (VerifyHash.high64 <> SH^.Checksum.high64) then
      begin
        S := PluginNeeded(SH^.Codec, SI.Option, True);
        if S <> '' then
          raise Exception.Create(S);
        raise Exception.CreateFmt(SPrecompError4,
          [Codecs[SH^.Codec].Names[Y], X, Pos, Depth]);
      end;
    end;
    // The stream's size is in its header, which the checksum above does not
    // cover: with OldSize damaged, the bytes checked were right but -t>1
    // wrote OldSize bytes of the block (exit 0, other bytes; found by
    // fuzzing), and copied past the restored data.
    if RestoredBytes[Index2] <> SH^.OldSize then
      Damaged(Format('stream #%d: %d bytes restored, header says %d',
        [X, RestoredBytes[Index2], SH^.OldSize]));
    if MT then
    begin
      Ptr1 := PByte(MemInput[Index1].Memory) + Pos;
      Move(MemOutput1[Index2].Memory^, Ptr1^, SI.OldSize);
      if Depth = 0 then
        DecTrimTask(Index2);
      AtomicIncrement(EncInfo.Processed);
      // the last a task does with the block: its slot may take another one
      ReadWriteBarrier;
      StreamInfo[Index1]^.Completed[X] := SI_DONE;
    end
    else
    begin
      AtomicIncrement(EncInfo.Processed);
      if (StoreDD > -2) and (Depth = 0) then
        if ((DDIndex2 < DDCount2) and (DDIndex1 = DDList2[DDIndex2].Index))
        then
          Inc(DDIndex2);
      Inc(Pos, SH^.NewSize);
    end;
  end;
end;

procedure Restore(MT: Boolean; Index1, Index2, Depth: Integer);
var
  X: Integer;
  Pos: Int64;
begin
  with ComVars2[Depth] do
  begin
    CurDepth[Index2] := Depth;
    Pos := 0;
    X := AtomicIncrement(StreamIdx[Index1]^);
    while X < StreamCount[Index1]^ do
    begin
      if DecStopping then
        exit;
      // (not MT: the block's only stream, nothing to help with, and nobody
      // closes the block: the tasks took streams of the next)
      if MT and (Succ(Depth) = Length(ComVars2)) and (Length(Tasks) > 1) then
        DecCallThreads(Index1, Depth);
      AtomicIncrement(EncInfo.Count);
      if MT then
        Pos := StreamInfo[Index1]^.Pos[X];
      RestoreStream(MT, X, Pos, Index1, Index2, Depth);
      X := AtomicIncrement(StreamIdx[Index1]^);
    end;
  end;
end;


procedure DecThread(X, Y, Z: IntPtr);
begin
  Restore(True, X, Y, Z);
end;

// What a task runs: the streams of a block, unless the block ended before the
// task began (G is the block's number; see DecChunk).
procedure DecTask(X, Y, Z, G: IntPtr);
begin
  with ComVars2[Z] do
  begin
    AtomicIncrement(Helpers[X]);
    try
      if AtomicIncrement(BlockGen[X], 0) = G then
        DecThread(X, Y, Z);
    finally
      AtomicDecrement(Helpers[X]);
    end;
  end;
  DecAheadTask(Y);
end;

// Streams X..N-1 of the slot S, for a task: the oldest that nobody has. Small
// ones go together, not to lock for each.
function DecTake(out S, X, N: Integer): Boolean;
var
  Q: Integer;
begin
  Result := False;
  if DecStopping or (DecPending = 0) then
    exit; // (seen late it is no harm: the main thread calls again)
  DecLock.Acquire;
  try
    for Q := DecClosed to DecOpened - 1 do
    begin
      S := Q mod DecSlots;
      if DecNext[S] < DecReady[S] then
      begin
        X := DecNext[S];
        N := X;
        with ComVars2[0].StreamInfo[S]^ do
          repeat
            Inc(N);
          until (N >= DecReady[S]) or (N - X >= 32) or
            (Pos[N] - Pos[X] >= 65536);
        DecNext[S] := N;
        Dec(DecPending, N - X);
        exit(True);
      end;
    end;
  finally
    DecLock.Release;
  end;
end;

// what the tasks run at depth 0: streams of any open block until none is left
procedure DecAheadTask(Y: IntPtr);
var
  S, X, N: Integer;
  Pos: Int64;
  Fail: TDecFail;
begin
  while DecTake(S, X, N) do
    while X < N do
    begin
      if DecStopping then
        exit;
      AtomicIncrement(EncInfo.Count);
      Pos := ComVars2[0].StreamInfo[S]^.Pos[X];
      DecTouched[Y] := False;
      try
        RestoreStream(True, X, Pos, S, Y, 0);
      except
        on E: Exception do
        begin
          // (to be told where it was: common/Threading.pas)
          if GetEnvironmentVariable('YTOOL_TRACE') <> '' then
            raise;
          if DecTouched[Y] or (Length(ComVars2) > 1) then
          begin
            Fail.Slot := S;
            Fail.Stream := X;
            Fail.Cls := ExceptClass(E.ClassType);
            Fail.Msg := E.Message;
            DecLock.Acquire;
            try
              Insert(Fail, DecFails, Length(DecFails));
            finally
              DecLock.Release;
            end;
            VerifyOn[Y] := False;
            ReadWriteBarrier;
            ComVars2[0].StreamInfo[S]^.Completed[X] := SI_FAILED;
            Inc(X);
            continue;
          end;
          // Damage, or no memory because of what was read ahead: a library may
          // not say which of the two (POA). The stream's data
          // is whole (the result is copied over it last), so it is left, with
          // those taken along, for the main thread (Again). Not with nested
          // streams: other tasks may be inside this one.
          AtomicDecrement(EncInfo.Count);
          VerifyOn[Y] := False;
          DecNoMem := True;
          ReadWriteBarrier;
          while X < N do
          begin
            ComVars2[0].StreamInfo[S]^.Completed[X] := SI_AGAIN;
            Inc(X);
          end;
          exit;
        end;
      end;
      Inc(X);
    end;
end;

// Starts idle tasks for the streams that wait. Main thread only.
procedure DecKick;
var
  I, N: Integer;
begin
  N := DecPending;
  for I := Low(Tasks) to High(Tasks) do
  begin
    if N <= 0 then
      exit;
    ThreadSync[I].Acquire;
    try
      // 0.9.9j: the status is looked at and the task started under one lock,
      // the one of DecCallThreads. Apart, Perform came to a task already
      // running: it clears the procedure first, and the task called nil.
      if not DecStopping and (Tasks[I].Status = TThreadStatus.tsReady) then
      begin
        Tasks[I].Update(I);
        Tasks[I].Perform(DecAheadTask);
        Tasks[I].Start;
        Dec(N);
      end;
    finally
      ThreadSync[I].Release;
    end;
  end;
end;

// what ytool itself keeps in the header's resources
procedure DecResource(const Res: TResData);
var
  Bytes: TBytes;
begin
  if Res.Name = RES_FOLDER then
    DecFolder := True
  else if (Res.Name = RES_NAME) and (Res.Size > 0) then
  begin
    SetLength(Bytes, Res.Size);
    Move(Res.Data^, Bytes[0], Res.Size);
    // a name only: nothing that climbs out of the folder it goes in
    DecName := ExtractFileName(StringReplace(StringOf(Bytes), '\', '/',
      [rfReplaceAll]));
    if (DecName = '.') or (DecName = '..') then
      DecName := '';
  end
  else if (Res.Name = RES_SIZE) and (Res.Size >= 2 * SizeOf(Int64)) then
  begin
    // only told, never trusted: nothing is reserved nor written by it
    DecSize := Max(-1, PInt64(Res.Data)^);
    DecFiles := Max(-1, PInt64(PByte(Res.Data) + SizeOf(Int64))^);
  end;
end;

procedure DecInit(Input, Output: TStream; Options: PDecodeOptions);
var
  I, J, K: Integer;
  S: String;
  I64: Int64;
  B: Byte;
  Bytes: TBytes;
  UI32: UInt32;
  LResData: TResData;
begin
  DecStopping := False;
  DecClosed := 0;
  DecOpened := 0;
  DecPending := 0;
  DecDirect := False;
  DecShare := 1000000;
  DecShown := 0;
  DecNoMem := False;
  DecFails := nil;
  DecMissing := nil;
  DecTouched := nil;
  SetLength(DecTouched, Options^.Threads);
  DecLock := TCriticalSection.Create;
  ResDecode := True;
  GlobalSync := TCriticalSection.Create;
  _Init(Options^.Threads);
  SetLength(ThreadSync, Options^.Threads);
  for I := Low(ThreadSync) to High(ThreadSync) do
    ThreadSync[I] := TCriticalSection.Create;
  Input.ReadBuffer(Options^.Depth, Options^.Depth.Size);
  if not InRange(Options^.Depth, 1, 10) then
    Damaged('depth ' + Options^.Depth.ToString);
  Input.ReadBuffer(B, B.Size);
  SetLength(Bytes, B);
  Input.ReadBuffer(Bytes[0], B);
  Options^.Method := StringOf(Bytes);
  Input.ReadBuffer(I, I.Size);
  if not InRange(I, 0, DEC_MAXRESOURCES) then
    Damaged('resource count ' + I.ToString);
  for J := 0 to I - 1 do
  begin
    Input.ReadBuffer(B, B.Size);
    SetLength(Bytes, B);
    Input.ReadBuffer(Bytes[0], B);
    LResData.Name := StringOf(Bytes);
    Input.ReadBuffer(LResData.Size, LResData.Size.Size);
    if not InRange(LResData.Size, 0, DEC_MAXRESSIZE) then
      Damaged('resource size ' + LResData.Size.ToString);
    GetMem(LResData.Data, LResData.Size);
    Input.ReadBuffer(LResData.Data^, LResData.Size);
    Insert(LResData, Resources, Length(Resources));
    DecResource(LResData);
  end;
  if Options^.Threads > 1 then
    SetLength(Tasks, Options^.Threads);
  SetLength(CurCodec, Options^.Threads);
  SetLength(VerifySt, Options^.Threads);
  SetLength(VerifyMem, Options^.Threads);
  for I := 0 to Pred(Options^.Threads) do
  begin
    GetMem(VerifyMem[I], SizeOf(XXH3_state_t) + 128);
    VerifySt[I] := Pointer((PtrUInt(VerifyMem[I]) + 63) and not PtrUInt(63));
  end;
  SetLength(VerifyOn, Options^.Threads);
  SetLength(RestoredBytes, Options^.Threads);
  SetLength(CurDepth, Options^.Threads);
  SetLength(WorkStream, Options^.Threads);
  SetLength(WorkLastSize, Options^.Threads);
  for I := Low(ThreadSync) to High(ThreadSync) do
  begin
    if Length(Tasks) > 1 then
    begin
      Tasks[I] := TTask.Create;
      Tasks[I].Priority := ThrPty;
    end;
{$IFDEF MSWINDOWS}
    SetPriorityClass(GetCurrentProcess, CaseInt(Integer(ThrPty),
      [IDLE_PRIORITY_CLASS, IDLE_PRIORITY_CLASS, BELOW_NORMAL_PRIORITY_CLASS,
      NORMAL_PRIORITY_CLASS, ABOVE_NORMAL_PRIORITY_CLASS, HIGH_PRIORITY_CLASS,
      REALTIME_PRIORITY_CLASS]));
    SetThreadPriority(GetCurrentThread, CaseInt(Integer(ThrPty),
      [THREAD_PRIORITY_IDLE, THREAD_PRIORITY_LOWEST,
      THREAD_PRIORITY_BELOW_NORMAL, THREAD_PRIORITY_NORMAL,
      THREAD_PRIORITY_ABOVE_NORMAL, THREAD_PRIORITY_HIGHEST,
      THREAD_PRIORITY_TIME_CRITICAL]));
{$ENDIF}

    WorkStream[I] := TMemoryStreamEx2.Create;
    WorkLastSize[I] := 0;
  end;
  CodecInit(Options^.Threads, Options^.Method, False);
  // 0.9.9f: name the missing library before the decode starts, instead of
  // "Error in the method 'pja'" half way. The method list names everything
  // the encode was asked for, used or not: a warning here, the error comes
  // only if a stream needs it (in Restore).
  I := 0;
  while PrecompGetCodec(PChar(Options^.Method), I, False) <> '' do
  begin
    S := CodecMissingLib(PrecompGetCodec(PChar(Options^.Method), I, False));
    if S <> '' then
      WriteLine(Format('warning: this file names ''%s'', whose library %s is ' +
        'not next to ytool: a stream that used it cannot be restored',
        [PrecompGetCodec(PChar(Options^.Method), I, False), S]));
    Inc(I);
  end;
  DecSlots := IfThen(Options^.Threads > 1, Max(64, 4 * Options^.Threads), 1);
  SetLength(DecReady, DecSlots);
  SetLength(DecNext, DecSlots);
  SetLength(ComVars2, Options^.Depth);
  for J := Low(ComVars2) to High(ComVars2) do
    with ComVars2[J] do
    begin
      // per block: a slot at depth 0, the task that opened it in the others
      K := IfThen(J = 0, Max(DecSlots, Options^.Threads), Options^.Threads);
      SetLength(DecInput, K);
      SetLength(DecOutput, K);
      SetLength(MemStream1, K);
      SetLength(MemInput, K);
      SetLength(StreamCount, K);
      SetLength(StreamInfo, K);
      SetLength(StreamIdx, K);
      SetLength(LitState, K);
      for I := 0 to K - 1 do
      begin
        MemStream1[I] := TMemoryStream.Create;
        if (J > 0) or (DecSlots = 1) then
          MemInput[I] := TMemoryStream.Create; // else DecAhead gives it
        New(StreamCount[I]);
        New(StreamInfo[I]);
        StreamInfo[I]^.Init;
        New(StreamIdx[I]);
      end;
      // per task
      SetLength(MemStream2, Options^.Threads);
      SetLength(MemOutput1, Options^.Threads);
      SetLength(MemOutput2, Options^.Threads);
      SetLength(Helpers, Options^.Threads);
      SetLength(BlockGen, Options^.Threads);
      for I := 0 to Options^.Threads - 1 do
      begin
        MemStream2[I] := TMemoryStreamEx.Create(False);
        MemOutput1[I] := TMemoryStream.Create;
        MemOutput2[I] := TMemoryStream.Create;
      end;
    end;
  DupSysMem := Options^.DedupSysMem;
  Input.ReadBuffer(StoreDD, StoreDD.Size);
end;

procedure DecFree;
// 0.9.9d: also after a DecInit that stopped half way (a damaged header): only
// what was created is freed. It indexed arrays not yet sized, and that access
// violation replaced the real error.
var
  I, J: Integer;
begin
  // after this no task is started: DecCallThreads looks under the same lock
  DecStopping := True;
  for I := Low(ThreadSync) to High(ThreadSync) do
    if Assigned(ThreadSync[I]) then
    begin
      ThreadSync[I].Acquire;
      ThreadSync[I].Release;
    end;
  WaitForAll(Tasks);
  CodecFree(Length(ThreadSync));
  for I := Low(VerifyMem) to High(VerifyMem) do
    FreeMem(VerifyMem[I]);
  VerifyMem := nil;
  VerifySt := nil;
  for J := Low(ComVars2) to High(ComVars2) do
    with ComVars2[J] do
    begin
      for I := Low(MemStream2) to High(MemStream2) do
        FreeAndNil(MemStream2[I]);
      for I := Low(MemOutput1) to High(MemOutput1) do
        FreeAndNil(MemOutput1[I]);
      for I := Low(MemOutput2) to High(MemOutput2) do
        FreeAndNil(MemOutput2[I]);
      for I := Low(MemStream1) to High(MemStream1) do
        FreeAndNil(MemStream1[I]);
      for I := Low(MemInput) to High(MemInput) do
        FreeAndNil(MemInput[I]);
      for I := Low(StreamCount) to High(StreamCount) do
        if Assigned(StreamCount[I]) then
          Dispose(StreamCount[I]);
      for I := Low(StreamInfo) to High(StreamInfo) do
        if Assigned(StreamInfo[I]) then
        begin
          StreamInfo[I]^.Free;
          Dispose(StreamInfo[I]);
        end;
      for I := Low(StreamIdx) to High(StreamIdx) do
        if Assigned(StreamIdx[I]) then
          Dispose(StreamIdx[I]);
    end;
  ComVars2 := nil;
  for I := Low(ThreadSync) to High(ThreadSync) do
  begin
    if (Length(Tasks) > 1) and (I < Length(Tasks)) then
      FreeAndNil(Tasks[I]);
    if I < Length(WorkStream) then
      FreeAndNil(WorkStream[I]);
  end;
  FreeAndNil(DecLock);
  FreeResources;
  _Free;
  FreeAndNil(GlobalSync);
  for I := Low(ThreadSync) to High(ThreadSync) do
    FreeAndNil(ThreadSync[I]);
end;

// What the container has between blocks, read the same by DecChunk and
// DecAhead: the resources new since the last block, the next block's count of
// streams, and its headers.
procedure DecLoadResources(Src: TStream);
var
  C, D: Integer;
  B: Byte;
  Bytes: TBytes;
  LResData: TResData;
begin
  Src.ReadBuffer(C, C.Size);
  if not InRange(C, 0, DEC_MAXRESOURCES) then
    Damaged('resource count ' + C.ToString);
  for D := 0 to C - 1 do
  begin
    Src.ReadBuffer(B, B.Size);
    SetLength(Bytes, B);
    Src.ReadBuffer(Bytes[0], B);
    LResData.Name := StringOf(Bytes);
    Src.ReadBuffer(LResData.Size, LResData.Size.Size);
    if not InRange(LResData.Size, 0, DEC_MAXRESSIZE) then
      Damaged('resource size ' + LResData.Size.ToString);
    GetMem(LResData.Data, LResData.Size);
    Src.ReadBuffer(LResData.Data^, LResData.Size);
    EnterCriticalSection(ResLock);
    Insert(LResData, Resources, Length(Resources));
    ResCount := Length(Resources);
    LeaveCriticalSection(ResLock);
  end;
end;

function DecReadCount(Src: TStream): Integer;
begin
  Src.ReadBuffer(Result, Result.Size);
  // Integer.MinValue ends the container (what EncData writes); any other
  // negative count is damage (it ended the decode early, exit 0 and nothing
  // written)
  if (Result <> Integer.MinValue) and not InRange(Result, 0, DEC_MAXSTREAMS)
  then
    Damaged('stream count ' + Result.ToString);
end;

procedure DecReadHeaders(Src: TStream; Index, Depth, Count: Integer;
  out BlockSize: Int64);
var
  J: Integer;
  StreamHeader: PStreamHeader;
begin
  with ComVars2[Depth] do
  begin
    Src.ReadBuffer(BlockSize, BlockSize.Size);
    if not InRange(BlockSize, 0, DEC_MAXBLOCK) then
      Damaged('block size ' + BlockSize.ToString);
    XXH64_reset(LitState[Index], 0);
    if Count = 0 then
      exit;
    MemStream1[Index].Position := 0;
    CopyStreamEx(Src, MemStream1[Index], Count * SizeOf(TStreamHeader));
    // every stream header, before anything is sized or indexed from it
    for J := 0 to Count - 1 do
    begin
      StreamHeader := PStreamHeader(MemStream1[Index].Memory) + J;
      if (StreamHeader^.OldSize < 0) or (StreamHeader^.NewSize < 0) or
        (StreamHeader^.NewSize > BlockSize) then
        Damaged(Format('stream #%d: sizes %d, %d', [J, StreamHeader^.OldSize,
          StreamHeader^.NewSize]));
      if (StreamHeader^.Kind and DUPLICATED_STREAM <> DUPLICATED_STREAM) and
        ((StreamHeader^.Codec > High(Codecs)) or
        not Assigned(Codecs[StreamHeader^.Codec].Restore)) then
        Damaged(Format('stream #%d: codec %d', [J, StreamHeader^.Codec]));
    end;
  end;
end;

// Depth 0 with several tasks (0.9.9ai). The main thread is the only one that
// reads, writes, and opens and closes blocks. It writes the first open block
// in order, and while it waits for one of its streams it reads on: the rest
// of the newest block (its literals, kept in a queue, and its end), then the
// next one, as long as they fit in DecWindow; the tasks restore streams of any
// open block. It never waits for room: a block that does not fit is opened when
// it is the first, and literals with no room go from the input to the output.
//
// An error in a task stops decode at once, as it did. One found reading ahead
// is kept, and raised when what comes before it has been written.
procedure DecAhead(Src, Output: TStream);
const
  LITCHUNK = 1 shl 20;
var
  Count: Integer;              // streams of the next block, < 0: no more
  HdrRead: Boolean;            // its headers are in its slot
  BlockSize, Need: Int64;      // its size, and what its streams take
  Window, Held: Int64;         // the limit and what is in memory
  HdrHeld: TArray<Int64>;
  Spare: TArray<TMemoryStream>;
  LitBuf: TArray<PByte>;       // literals read ahead, from LitR to LitW
  LitR, LitW: Int64;
  LitLen: TArray<TArray<UInt32>>; // per slot: the length of each segment
  // the newest block, while its literals and its end are still in Src:
  // its slot, the next segment, and what is left of the one before
  Tail: Boolean;
  TailSlot, RSeg: Integer;
  RLeft: UInt32;
  KeptClass: ExceptClass;
  KeptMsg: String;
  InBytes, OutBytes, Shown: Int64;
  Reclaimed: Boolean;

  procedure RaiseKept;
  begin
    if KeptClass <> nil then
      raise KeptClass.Create(KeptMsg);
  end;

  procedure RaiseTask;
  var
    I: Integer;
  begin
    if IsErrored(Tasks) then
      for I := Low(Tasks) to High(Tasks) do
        Tasks[I].RaiseError;
  end;

  // The error of stream J of the first block. One alone in its block was
  // restored by the main thread before 0.9.9ai: its error keeps its class.
  procedure RaiseStream(S: Integer; Cls: ExceptClass; const Msg: String);
  begin
    if ComVars2[0].StreamCount[S]^ = 1 then
      raise Cls.Create(Msg);
    raise EThreadException.Create(Msg);
  end;

  procedure RaiseFail(S, J: Integer);
  var
    I: Integer;
    F: TDecFail;
  begin
    F.Slot := -1;
    DecLock.Acquire;
    try
      for I := Low(DecFails) to High(DecFails) do
        if (DecFails[I].Slot = S) and (DecFails[I].Stream = J) then
          F := DecFails[I];
    finally
      DecLock.Release;
    end;
    if F.Slot = S then
      RaiseStream(S, F.Cls, F.Msg);
  end;

  // Progress. Taking is called before the bytes are read: after, the position
  // would be seen with the share of before, and a bar does not go back.
  procedure Share(Force: Boolean);
  begin
    if Force or (InBytes + OutBytes - Shown >= 262144) then
    begin
      Shown := InBytes + OutBytes;
      DecShare := Round(OutBytes / Max(1, InBytes) * 1000000);
    end;
  end;

  procedure Taking(N: Int64);
  begin
    Inc(InBytes, N);
    Share(N >= 65536);
  end;

  procedure Written(N: Int64);
  begin
    Inc(OutBytes, N);
    Share(False);
  end;

  procedure FreeSpares;
  var
    K: Integer;
  begin
    for K := Low(Spare) to High(Spare) do
    begin
      Dec(Held, Spare[K].Size);
      Spare[K].Free;
    end;
    Spare := nil;
  end;

  // All the memory that can be given back, with no task at work; from here
  // one block at a time, and nothing kept between streams.
  procedure Reclaim;
  var
    I: Integer;
    Kept: DWord;
  begin
    WaitForAll(Tasks);
    RaiseTask;
    Window := 0;
    FreeSpares;
    DecTrim := 65536;
    Reclaimed := True;
    // each task its own: what a thread took from FPC's heap and another one
    // frees is only free when the first asks for more; and the heap keeps
    // four of the freed pieces for each thread, whatever their size
    Kept := MaxKeptOSChunks;
    MaxKeptOSChunks := 0;
    for I := Low(Tasks) to High(Tasks) do
    begin
      Tasks[I].Update(I);
      Tasks[I].Perform(DecTrimTask);
      Tasks[I].Start;
    end;
    WaitForAll(Tasks);
    MaxKeptOSChunks := Kept;
    RaiseTask;
  end;

  // A buffer of N bytes. Must: over the limit too (the first block)
  function GetBuf(N: Int64; Must: Boolean; out B: TMemoryStream): Boolean;
  var
    K, Best: Integer;
  begin
    // the smallest that fits, and not much larger: one of twice the size went
    // round and left no room for reading ahead
    Best := -1;
    for K := Low(Spare) to High(Spare) do
      if (Spare[K].Size >= N) and (Spare[K].Size <= N + N div 4 + LITCHUNK) and
        ((Best < 0) or (Spare[K].Size < Spare[Best].Size)) then
        Best := K;
    if Best >= 0 then
    begin
      B := Spare[Best];
      Delete(Spare, Best, 1);
      exit(True);
    end;
    B := nil;
    if Held + N > Window then
      FreeSpares;
    if not Must and (Held + N > Window) then
      exit(False);
    B := TMemoryStream.Create;
    try
      B.Size := N;
    except
      on E: Exception do
      begin
        FreeAndNil(B);
        // no memory for more: one block at a time from here
        if not Must then
        begin
          Window := 0;
          exit(False);
        end;
        if Reclaimed then
          raise;
        Reclaim;
        exit(GetBuf(N, True, B));
      end;
    end;
    Inc(Held, N);
    Result := True;
  end;

  // room for literals at LitW; 0: none now
  function LitSpace: Integer;
  var
    K: Integer;
  begin
    K := (LitW div LITCHUNK) mod Length(LitBuf);
    if LitW mod LITCHUNK = 0 then
    begin
      if LitBuf[K] <> nil then
        exit(0);
      if Held + LITCHUNK > Window then
        FreeSpares;
      if Held + LITCHUNK > Window then
        exit(0);
      try
        GetMem(LitBuf[K], LITCHUNK);
      except
        on E: EOutOfMemory do
        begin
          LitBuf[K] := nil;
          Window := 0;
          exit(0);
        end;
      end;
      Inc(Held, LITCHUNK);
    end;
    Result := LITCHUNK - LitW mod LITCHUNK;
  end;

  // Room for the next block's headers, before any of them is read. False:
  // not now
  function HeaderRoom: Boolean;
  var
    H: Integer;
    N: Int64;
  begin
    N := Int64(Count) * (SizeOf(TStreamHeader) + 16);
    if Held + N > Window then
      FreeSpares;
    if Held + N > Window then
      exit(False);
    H := DecOpened mod DecSlots;
    try
      if ComVars2[0].MemStream1[H].Size < Int64(Count) * SizeOf(TStreamHeader)
      then
        ComVars2[0].MemStream1[H].Size := Int64(Count) * SizeOf(TStreamHeader);
      ComVars2[0].StreamInfo[H]^.SetCount(Count);
      SetLength(LitLen[H], Count + 1);
      Result := True;
    except
      on E: EOutOfMemory do
      begin
        Window := 0;
        FreeSpares;
        Result := False;
      end;
    end;
  end;

  // the next block's headers, into the slot it will have (a free one)
  procedure ReadHeader;
  var
    H, K: Integer;
    SH: PStreamHeader;
  begin
    H := DecOpened mod DecSlots;
    Taking(Int64(Count) * SizeOf(TStreamHeader));
    DecReadHeaders(Src, H, 0, Count, BlockSize);
    with ComVars2[0] do
    begin
      StreamCount[H]^ := Count;
      StreamInfo[H]^.SetCount(Count);
      Need := 0;
      for K := 0 to Count - 1 do
      begin
        SH := PStreamHeader(MemStream1[H].Memory) + K;
        StreamInfo[H]^.Pos[K] := Need;
        StreamInfo[H]^.Completed[K] := SI_OPEN;
        Inc(Need, Max(SH^.OldSize, SH^.NewSize));
      end;
    end;
    SetLength(LitLen[H], Count + 1);
    HdrHeld[H] := Int64(Count) * (SizeOf(TStreamHeader) + 16);
    Inc(Held, HdrHeld[H]);
    HdrRead := True;
  end;

  // One stream larger than the window (-c1gb and a large file): restored by
  // the main thread straight to the output, not through one more buffer.
  // Also one whose size is not its block's: damage, which is told by the
  // stream, not by what comes after it.
  function Solo: Boolean;
  begin
    Result := (Count = 1) and ((Need > Window) or (PStreamHeader(
      ComVars2[0].MemStream1[DecOpened mod DecSlots].Memory)^.NewSize <>
      BlockSize));
  end;

  // the headers' memory of a closed block, if it was large
  procedure ReleaseSlot(S: Integer);
  begin
    Dec(Held, HdrHeld[S]);
    Inc(OutBytes, Int64(ComVars2[0].StreamCount[S]^) * SizeOf(TStreamHeader));
    if HdrHeld[S] > LITCHUNK then
    begin
      ComVars2[0].MemStream1[S].Clear;
      ComVars2[0].StreamInfo[S]^.Free;
      LitLen[S] := nil;
    end;
    HdrHeld[S] := 0;
  end;

  // Reads the next block's streams, each for the tasks as soon as it is
  // in. False: no room now, and nothing was read.
  function OpenBlock(Must: Boolean): Boolean;
  var
    B: TMemoryStream;
    H, K: Integer;
    SH: PStreamHeader;
    Acc: Int64;
  begin
    if not GetBuf(Need, Must, B) then
      exit(False);
    H := DecOpened mod DecSlots;
    ComVars2[0].MemInput[H] := B;
    HdrRead := False;
    DecLock.Acquire;
    DecReady[H] := 0;
    DecNext[H] := 0;
    Inc(DecOpened);
    DecLock.Release;
    Acc := 0;
    for K := 0 to Count - 1 do
    begin
      SH := PStreamHeader(ComVars2[0].MemStream1[H].Memory) + K;
      Taking(SH^.NewSize);
      if SH^.NewSize > 0 then
        Src.ReadBuffer((PByte(B.Memory) + ComVars2[0].StreamInfo[H]^.Pos[K])^,
          SH^.NewSize);
      Inc(Acc, SH^.NewSize);
      if (Acc >= 262144) or (K = Count - 1) then
      begin
        DecLock.Acquire;
        Inc(DecPending, K + 1 - DecReady[H]);
        DecReady[H] := K + 1;
        DecLock.Release;
        DecKick;
        Acc := 0;
      end;
    end;
    TailSlot := H;
    RSeg := 0;
    RLeft := 0;
    Tail := True;
    Result := True;
  end;

  // the length of the newest block's next literal segment
  procedure BeginSeg;
  var
    N: UInt32;
  begin
    Src.ReadBuffer(N, N.Size);
    if LITHASH then
      XXH64_update(ComVars2[0].LitState[TailSlot], @N, N.Size);
    LitLen[TailSlot][RSeg] := N;
    RLeft := N;
    Inc(RSeg);
  end;

  // The newest block's end. The hash first: what follows a damaged length is
  // not a block.
  procedure ReadEnd;
  begin
    LitCheck(TailSlot, 0);
    DecLoadResources(Src);
    Count := DecReadCount(Src);
    Tail := False;
  end;

  // up to about Limit bytes of the newest block's literals, or its end
  function ReadTail(Limit: Integer): Boolean;
  var
    N: Integer;
    P: PByte;
  begin
    Result := False;
    while Limit > 0 do
      if RLeft > 0 then
      begin
        N := Min(RLeft, Min(LitSpace, Limit));
        if N = 0 then
          exit;
        P := LitBuf[(LitW div LITCHUNK) mod Length(LitBuf)] +
          LitW mod LITCHUNK;
        Taking(N);
        Src.ReadBuffer(P^, N);
        if LITHASH then
          XXH64_update(ComVars2[0].LitState[TailSlot], P, N);
        Inc(LitW, N);
        Dec(RLeft, N);
        Dec(Limit, N);
        Result := True;
      end
      else if RSeg <= ComVars2[0].StreamCount[TailSlot]^ then
      begin
        BeginSeg;
        Dec(Limit, 64);
        Result := True;
      end
      else
      begin
        ReadEnd;
        exit(True);
      end;
  end;

  // one step of reading ahead; False: nothing to do now
  function AheadStep: Boolean;
  begin
    Result := False;
    if (KeptClass <> nil) or (DecFails <> nil) then
      exit;
    try
      if Tail then
        Result := ReadTail(LITCHUNK)
      else if (Count >= 0) and (DecOpened - DecClosed < DecSlots) then
      begin
        if not HdrRead then
        begin
          if not HeaderRoom then
            exit;
          ReadHeader;
        end;
        if not Solo then
          Result := OpenBlock(False);
      end;
    except
      on E: Exception do
      begin
        // (the class and the text: the object itself is not kept well on
        // i386-win32)
        KeptClass := ExceptClass(E.ClassType);
        KeptMsg := E.Message;
      end;
    end;
  end;

  // segment J of the first block's literals
  procedure WriteLit(S, J: Integer);
  var
    Left: UInt32;
    K, N: Integer;
    Buf: array [0 .. 65535] of Byte;
  begin
    if Tail and (S = TailSlot) and (RSeg = J) then
    begin
      RaiseKept;
      BeginSeg;
    end;
    Left := LitLen[S][J];
    while Left > 0 do
    begin
      if LitR < LitW then
      begin
        K := (LitR div LITCHUNK) mod Length(LitBuf);
        N := Min(Left, Min(LITCHUNK - LitR mod LITCHUNK, LitW - LitR));
        Output.WriteBuffer((LitBuf[K] + LitR mod LITCHUNK)^, N);
        Inc(LitR, N);
        if LitR mod LITCHUNK = 0 then
        begin
          FreeMem(LitBuf[K]);
          LitBuf[K] := nil;
          Dec(Held, LITCHUNK);
        end;
      end
      else
      begin
        // not read yet: straight through
        RaiseKept;
        N := Min(Left, SizeOf(Buf));
        Taking(N);
        Src.ReadBuffer(Buf, N);
        if LITHASH then
          XXH64_update(ComVars2[0].LitState[S], @Buf, N);
        Dec(RLeft, N);
        Output.WriteBuffer(Buf, N);
      end;
      Dec(Left, N);
      Written(N);
    end;
  end;

  // Stream J of the first block, which a task left for lack of memory: with
  // nothing else at work, and all that can be given back given back.
  procedure Again(S, J: Integer);
  var
    Pos: Int64;
  begin
    if Reclaimed then
    begin
      WaitForAll(Tasks);
      RaiseTask;
    end
    else
      Reclaim;
    AtomicIncrement(EncInfo.Count);
    Pos := ComVars2[0].StreamInfo[S]^.Pos[J];
    DecDirect := True;
    try
      RestoreStream(True, J, Pos, S, 0, 0);
    except
      on E: Exception do
        RaiseStream(S, ExceptClass(E.ClassType), E.Message);
    end;
    DecDirect := False;
  end;

  procedure DirectBlock;
  var
    H: Integer;
    B: TMemoryStream;
  begin
    H := DecOpened mod DecSlots;
    // no task may be at work: this one is done with the buffers of task 0
    WaitForAll(Tasks);
    RaiseTask;
    FreeSpares;
    GetBuf(BlockSize, True, B);
    ComVars2[0].MemInput[H] := B;
    B.Position := 0;
    Taking(BlockSize);
    CopyStreamEx(Src, B, BlockSize);
    ComVars2[0].StreamIdx[H]^ := -1;
    DecDirect := True;
    try
      Restore(False, H, 0, 0);
    finally
      DecDirect := False;
    end;
    // (tasks that helped in a nested one are done with it)
    LitCopy(H, 0);
    LitCheck(H, 0);
    DecLoadResources(Src);
    Count := DecReadCount(Src);
    HdrRead := False;
    Written(BlockSize);
    ReleaseSlot(H);
    ComVars2[0].MemInput[H] := nil;
    Dec(Held, B.Size);
    B.Free;
  end;

var
  I, S, J: Integer;
  StreamHeader: PStreamHeader;
begin
  Window := DecWindow;
  Held := 0;
  HdrRead := False;
  Tail := False;
  TailSlot := -1;
  RSeg := 0;
  RLeft := 0;
  LitR := 0;
  LitW := 0;
  KeptClass := nil;
  KeptMsg := '';
  InBytes := 0;
  OutBytes := 0;
  Shown := 0;
  Reclaimed := False;
  DecShare := 0;
  Spare := nil;
  SetLength(HdrHeld, DecSlots);
  SetLength(LitLen, DecSlots);
  SetLength(LitBuf, Window div LITCHUNK + 2);
  try
    try
      DecLoadResources(Src);
      Count := DecReadCount(Src);
      while True do
      begin
        if DecClosed = DecOpened then
        begin
          RaiseKept;
          if Count < 0 then
            break;
          if not HdrRead then
            ReadHeader;
          if Solo then
          begin
            DirectBlock;
            continue;
          end;
          OpenBlock(True);
        end;
        S := DecClosed mod DecSlots;
        with ComVars2[0] do
        begin
          if DecReady[S] < StreamCount[S]^ then
            RaiseKept;
          for J := 0 to StreamCount[S]^ - 1 do
          begin
            StreamHeader := PStreamHeader(MemStream1[S].Memory) + J;
            WriteLit(S, J);
            while StreamInfo[S]^.Completed[J] <> SI_DONE do
            begin
              RaiseTask;
              if DecNoMem then
              begin
                DecNoMem := False;
                Window := 0; // one block at a time from here
                FreeSpares;
              end;
              if StreamInfo[S]^.Completed[J] = SI_FAILED then
                RaiseFail(S, J);
              if StreamInfo[S]^.Completed[J] = SI_AGAIN then
              begin
                Again(S, J);
                continue;
              end;
              DecKick;
              if not AheadStep then
                Sleep(1);
            end;
            ReadBarrier;
            if StoreDD > -2 then
            begin
              Inc(DDIndex1);
              if ((DDIndex2 < DDCount2) and (DDIndex1 = DDList2[DDIndex2].Index))
              then
              begin
                DataMgr.Add(DDIndex1, StreamHeader^.OldSize,
                  DDList2[DDIndex2].Count);
                DataMgr.Write(DDIndex1,
                  (PByte(MemInput[S].Memory) + StreamInfo[S]^.Pos[J]),
                  StreamHeader^.OldSize);
                Inc(DDIndex2);
              end;
            end;
            if StreamHeader^.Kind and DUPLICATED_STREAM = DUPLICATED_STREAM then
              DataMgr.CopyData(StreamHeader^.Option, Output)
            else
              Output.WriteBuffer
                ((PByte(MemInput[S].Memory) + StreamInfo[S]^.Pos[J])^,
                StreamHeader^.OldSize);
            Written(StreamHeader^.NewSize);
          end;
          WriteLit(S, StreamCount[S]^);
          if Tail and (S = TailSlot) then
          begin
            RaiseKept;
            ReadEnd;
          end;
          // every stream is Completed: no task is in the block
          DecLock.Acquire;
          Inc(DecClosed);
          DecLock.Release;
          Insert(MemInput[S], Spare, Length(Spare));
          MemInput[S] := nil;
          ReleaseSlot(S);
        end;
        if Held > Window then
          FreeSpares;
      end;
      WaitForAll(Tasks);
      RaiseTask;
      DecShare := 1000000;
    except
      // no slow stream is begun while Decode closes everything
      DecStopping := True;
      raise;
    end;
  finally
    // (MemInput is DecFree's, when the tasks have ended)
    for I := Low(LitBuf) to High(LitBuf) do
      if LitBuf[I] <> nil then
        FreeMem(LitBuf[I]);
    FreeSpares;
  end;
end;


procedure DecChunk(Input, Output: TStream; Index, Depth: Integer);
var
  StreamHeader: PStreamHeader;
  BlockSize: Int64;
  CurrPos: Int64;
  UI32: UInt32;
  DDMemSize: Int64;
  I, J: Integer;
  LStream1: TStream;
  LStream2: TProcessStream;
  SrepErr: TStringStream;
  LCache: TStream;
  T: String;
  List: TStringDynArray;
begin
  // a damaged stream flagged as nested asks for a depth the header did not
  // set up (ComVars2 has Options^.Depth entries): access violation
  if Depth >= Length(ComVars2) then
    Damaged('nesting deeper than the header says');
  if Depth = 0 then
  begin
    UI32 := 0;
    DDMemSize := 0;
    if (StoreDD > -2) then
    begin
      Input.ReadBuffer(UI32, UI32.Size);
      if UI32 > DEC_MAXDUPS then
        Damaged('duplicate count ' + UI32.ToString);
      SetLength(DDList2, UI32);
      DDCount2 := UI32;
      // 0.8.0 (faster decode): the DDList2 table is UI32 contiguous
      // records packed 8 bytes; reading it in one shot instead of one at a time avoids
      // UI32 reads (critical on the Compressed=2/srep path, unbuffered pipe).
      if UI32 > 0 then
        Input.ReadBuffer(DDList2[0], Int64(UI32) * SizeOf(TDuplicate2));
      DDIndex1 := -1;
      DDIndex2 := 0;
      Input.ReadBuffer(DDMemSize, DDMemSize.Size);
    end;
    DecWindow := DecAheadSize(Length(Tasks), Length(ComVars2) > 1);
    DecTrim := Max(Int64(1) shl 20, DecWindow div Max(1, Length(Tasks)));
    NStream.Add(TypeInfo(TMemoryStream), CalcDupSysMem(DecWindow));
    NStream.Add(TypeInfo(TPrecompVMStream));
    DataMgr := TDataManager.Create(NStream);
    LogInt64 := 0;
    LCache := nil;
    if CACHE > 0 then
    begin
      LCache := TMemoryStreamEx.Create(True, GetMemory(CACHE), CACHE);
      LCache.Size := CACHE;
    end;
  end;
  with ComVars2[Depth] do
  begin
    if (Depth = 0) and (StoreDD > 0) then
    begin
      DDRequire;
      if StoreDD <> DD_OSREP then
        SrepCheckVersion;
      // stderr kept: srep says why it failed ("checksum ... is not the same").
      SrepErr := TStringStream.Create;
      SrepDecodeErr := SrepErr;
      LStream2 := TProcessStream.Create(ExpandPath(PluginsPath + DDExe, True),
        DDDecodeArgs, SrepDir, Input, nil, SrepErr, SrepSeedEnv);
      DecDDStream := LStream2;
      if not LStream2.Execute then
        raise EReadError.CreateRes(@SReadError);
      if Assigned(LCache) then
        DecInput[Index] := TCacheReadStream.Create(LStream2, LCache)
      else
        DecInput[Index] := TBufferedStream.Create(LStream2, True, YTOOL_BSIZE);
    end
    else if Depth = 0 then
      DecInput[Index] := TCacheReadStream.Create(Input, LCache)
    else
      DecInput[Index] := Input;
    DecOutput[Index] := Output;
    if (Depth = 0) and (Length(Tasks) > 1) then
    begin
      for I := Low(DecInput) to High(DecInput) do
      begin
        DecInput[I] := DecInput[Index];
        DecOutput[I] := Output;
      end;
      DecAhead(DecInput[Index], Output);
      StreamCount[Index]^ := Integer.MinValue;
    end
    else
    begin
      if Depth = 0 then
        DecLoadResources(DecInput[Index]);
      StreamCount[Index]^ := DecReadCount(DecInput[Index]);
    end;
    while StreamCount[Index]^ >= 0 do
    begin
      if IsErrored(Tasks) then
        for I := Low(Tasks) to High(Tasks) do
          Tasks[I].RaiseError;
      DecReadHeaders(DecInput[Index], Index, Depth, StreamCount[Index]^,
        BlockSize);
      if StreamCount[Index]^ > 0 then
      begin
        CurrPos := 0;
        // (depth 0 with tasks is DecAhead's)
        if Length(Tasks) > 1 then
        begin
          StreamInfo[Index]^.SetCount(StreamCount[Index]^);
          for J := 0 to StreamCount[Index]^ - 1 do
          begin
            StreamInfo[Index]^.Pos[J] := CurrPos;
            StreamInfo[Index]^.Completed[J] := SI_OPEN;
            StreamHeader := PStreamHeader(MemStream1[Index].Memory) + J;
            Inc(CurrPos, Max(StreamHeader^.OldSize, StreamHeader^.NewSize));
          end;
        end
        else
          CurrPos := BlockSize;
        if MemInput[Index].Size < CurrPos then
          MemInput[Index].Size := CurrPos;
        MemInput[Index].Position := 0;
        StreamIdx[Index]^ := -1;
        if Length(Tasks) > 1 then
        begin
          // 0.9.9k: each task restores the streams of the block it is given
          // (Index), with its own number as the second argument: mixed up,
          // a .ytp made with -d1 or more decoded to wrong bytes.
          for J := 0 to StreamCount[Index]^ - 1 do
          begin
            StreamHeader := PStreamHeader(MemStream1[Index].Memory) + J;
            MemInput[Index].Position := StreamInfo[Index]^.Pos[J];
            if CopyStream(DecInput[Index], MemInput[Index],
              StreamHeader^.NewSize) <> StreamHeader^.NewSize then
              raise EReadError.CreateRes(@SReadError);
          end;
          try
            DecThread(Index, Index, Depth);
            for J := 0 to StreamCount[Index]^ - 1 do
            begin
              StreamHeader := PStreamHeader(MemStream1[Index].Memory) + J;
              LitCopy(Index, Depth);
              while (StreamInfo[Index]^.Completed[J] = SI_OPEN) and
                (IsErrored(Tasks) = False) and not DecStopping do
                Sleep(1);
              // (only a task gets here: the main thread is in DecFree)
              if DecStopping then
                raise Exception.Create('stopped');
              if IsErrored(Tasks) then
                for I := Low(Tasks) to High(Tasks) do
                  Tasks[I].RaiseError;
              ReadBarrier;
              // (duplicates are of depth 0 only)
              if StreamHeader^.Kind and DUPLICATED_STREAM <> DUPLICATED_STREAM
              then
                DecOutput[Index].WriteBuffer((PByte(MemInput[Index].Memory) +
                  StreamInfo[Index]^.Pos[J])^, StreamHeader^.OldSize);
            end;
          finally
            // 0.9.9af: a task started for this block may not have begun yet, and
            // it took its stream from the next block, half read: with -d1 and
            // up decode failed or never ended. (WaitForAll was not done for
            // nested blocks, and a task it has passed can be started again by
            // one still running.) The block is closed: a task that comes late
            // leaves, and those already in it are waited for. Also after an
            // error (0.9.9ai): this task goes on with other streams, and its
            // next nested block uses the same buffers.
            AtomicExchange(StreamIdx[Index]^, StreamCount[Index]^);
            AtomicIncrement(BlockGen[Index]);
            while AtomicIncrement(Helpers[Index], 0) > 0 do
              Sleep(0);
          end;
        end
        else
        begin
          CopyStreamEx(DecInput[Index], MemInput[Index], BlockSize);
          Restore(False, Index, 0, Depth);
        end;
      end;
      LitCopy(Index, Depth);
      LitCheck(Index, Depth);
      if Depth = 0 then
        DecLoadResources(DecInput[Index]);
      StreamCount[Index]^ := DecReadCount(DecInput[Index]);
    end;
    // nothing may follow the end marker: data after it means the marker was
    // made by damage, and what follows was never decoded
    if Depth = 0 then
      if DecInput[Index].Read(UI32, 1) > 0 then
        Damaged('data after the end');
    if (Depth = 0) and (StoreDD > 0) then
    begin
      DecDDStream := nil;
      LStream2.Wait;
      SrepFinish(LStream2, SrepErr, 'decompressing');
    end;
    if Depth = 0 then
    begin
      DecInput[Index].Free;
      DataMgr.Free;
      if StoreDD > 0 then
        if Assigned(LCache) then
          LStream2.Free;
    end;
  end;
end;

// Windows only: the process's CPU time, appended to the Time line.
function CPUTimeStr: string;
{$IFDEF MSWINDOWS}
var
  CreationTime, ExitTime, KernelTime, UserTime: TFileTime;
  TT: TSystemTime;
{$ENDIF}
begin
  Result := '';
{$IFDEF MSWINDOWS}
  GetProcessTimes(GetCurrentProcess, CreationTime, ExitTime, KernelTime,
    UserTime);
  FileTimeToSystemTime(TFileTime(Int64(UserTime) + Int64(KernelTime)), TT);
  Result := ' (CPU ' + Format('%0:.2d:%1:.2d:%2:.2d',
    [TT.wHour + Pred(TT.wDay) * 24, TT.wMinute, TT.wSecond]) + ')';
{$ENDIF}
end;

function TimeLine: string;
var
  TS: TTimeSpan;
begin
  TS := Stopwatch.Elapsed;
  Result := 'Time: ' + Format('%0:.2d:%1:.2d:%2:.2d',
    [TS.Hours + TS.Days * 24, TS.Minutes, TS.Seconds]) + CPUTimeStr;
end;

function SpeedStr(Bytes: Int64): string;
var
  Secs: Double;
begin
  Secs := Stopwatch.Elapsed.TotalMilliseconds / 1000;
  if (Secs >= 0.5) and (Bytes > 0) then
    Result := UISize(Round(Bytes / Secs)) + '/s'
  else
    Result := '';
end;

// What is working now, for the status line and -bar's STAGE lines.
// precomp: 0 finding and unpacking streams (the final compressor takes the
// result as it comes, unless srep/OSREP has to see it all first), 1 srep or
// OSREP on that result (the final compressor takes theirs as it comes),
// 2 the final compressor finishing. decode runs every step at once.
// the final stage's name: fast-lzma2, zpaq-std, or the -e program's
function FinalName(Method: Integer): String;
begin
  case Method of
    1:
      Result := 'fast-lzma2';
    2:
      Result := StringReplace(ChangeFileExt(ExtractFileName(ExtractExec(EXTCOMP)),
        ''), ' ', '_', [rfReplaceAll]);
    3:
      Result := 'zpaq-std';
  else
    Result := '';
  end;
end;

// -bar: "STAGE precomp [final]", "STAGE dedup srep|osrep [final]",
// "STAGE final <final>"; for decode "STAGE decode [final] [srep|osrep]",
// in the order the data goes through them
function EncStageLine: String;
begin
  case EncStage of
    STAGE_DEDUP:
      Result := 'STAGE dedup ' + DDName;
    STAGE_FINAL:
      Result := 'STAGE final';
  else
    Result := 'STAGE precomp';
  end;
  // the final compressor works along with precomp only without srep/OSREP
  // in between (with them it starts on their output)
  if (COMPRESS > 0) and ((EncStage <> STAGE_PRECOMP) or (StoreDD <= 0)) then
    Result := Result + ' ' + FinalName(COMPRESS);
end;

// the same for people: "precomp + fast-lzma2", "srep + zpaq-std",
// "fast-lzma2: finishing"
function EncStageText: String;
var
  F: String;
begin
  F := FinalName(COMPRESS);
  case EncStage of
    STAGE_DEDUP:
      Result := DDName;
    STAGE_FINAL:
      exit(F + ': finishing');
  else
    Result := 'precomp';
  end;
  if (COMPRESS > 0) and ((EncStage <> STAGE_PRECOMP) or (StoreDD <= 0)) then
    Result := Result + ' + ' + F;
end;

// a new step: -bar says so at once (the stats thread looks only twice a
// second, and a short step would go unseen)
procedure SetEncStage(Stage: Integer);
begin
  EncStage := Stage;
  if SHOWPROGRESS and not SCANONLY then
    WriteLine(EncStageLine);
end;

var
  DecStageNames: String = '';

// "fast-lzma2 > srep > restore": decode's steps, all running at once
function DecStageText: String;
begin
  Result := StringReplace(Trim(DecStageNames), ' ', ' > ', [rfReplaceAll]);
  if Result <> '' then
    Result := Result + ' > restore';
end;

// The line that redraws itself while a terminal watches:
// [=========>     ]  45%  12.3 MB/s  ETA 0:12  streams 340/512  out 45.2 MB
// Without a known input size (stdin) it shows the bytes read instead of a bar.
var
  // When Done last moved. precomp's counter moves a block at a time, so the
  // speed is taken at that moment instead of sagging until the next block.
  StatusDone: Int64 = 0;
  StatusSecs: Double = 0;
  // 0.9.9m: when the measure shown started (srep's pass, OSREP), for its speed
  StatusBase: Double = 0;
  StatusBaseDone: Int64 = 0;

function StatusLine(Done, Total, OutSize: Int64; Processed, Count: Integer;
  const OutLabel, Stage: string): string;
var
  Secs, Speed: Double;
begin
  Secs := Stopwatch.Elapsed.TotalMilliseconds / 1000;
  if Done <> StatusDone then
  begin
    StatusDone := Done;
    StatusSecs := Secs;
  end;
  if StatusSecs - StatusBase >= 0.5 then
    Speed := (StatusDone - StatusBaseDone) / (StatusSecs - StatusBase)
  else
    Speed := 0;
  // Total < 0: nothing to measure (the step's own output is not seen)
  if Total > 0 then
    Result := UIBar(Done / Total, 24) + Format(' %3d%%',
      [Min(100, Done * 100 div Total)])
  else if Total = 0 then
    Result := UISize(Done)
  else
    Result := '';
  if Speed >= 1 then
    Result := Result + '  ' + UISize(Round(Speed)) + '/s';
  if (Total > 0) and (Speed >= 1) and (Done < Total) and (Done > 0) then
    Result := Result + '  ETA ' + UIDuration(Ceil((Total - Done) / Speed))
  else
    Result := Result + '  ' + UIDuration(Trunc(Secs));
  Result := Result + Format('  streams %d/%d', [Processed, Count]);
  if OutSize > 0 then
    Result := Result + '  ' + OutLabel + ' ' + UISize(OutSize);
  if Stage <> '' then
    Result := UICyan('[' + Stage + ']') + ' ' + TrimLeft(Result);
end;

function EncodedSize: Int64;
begin
  Result := EncInfo.InSize;
end;

// Bytes read so far from the input file, for decode, whose own counters are
// streams, not bytes. 0 when it cannot be read (stdin).
function InputDone: Int64;
begin
  Result := 0;
  if UIInputStream = nil then
    exit;
  try
    Result := UIInputStream.Position;
  except
    Result := 0;
  end;
  if Result < 0 then
    Result := 0;
  // decode reads ahead of what it writes: as if it did not, and never back
  Result := Max(DecShown, Round(Result * (DecShare / 1000000)));
  DecShown := Result;
end;

function OutputDone: Int64;
begin
  Result := 0;
  if UIOutputStream <> nil then
    try
      Result := UIOutputStream.Size;
    except
      Result := 0;
    end;
end;

// Closing summary of precomp. "Streams: X / Y", "  - codec = n (p%)" and
// "Size: A >> B" keep the wording scripts and the test suite read.
procedure EncodeSummary;
var
  I, J: Integer;
  Order: TArray<Integer>;
  Pct: Double;
  S: string;
begin
  if EncInfo.InSize > 0 then
    S := Format(' (%.2f%%)', [EncInfo.CovSize / EncInfo.InSize * 100])
  else
    S := '';
  WriteLine(UIBold('Streams: ' + EncInfo.Processed.ToString + ' / ' +
    EncInfo.Count.ToString + S));
  CompSync.Acquire;
  try
    SetLength(Order, Length(CompNames));
    for I := Low(Order) to High(Order) do
    begin
      // insertion sort by first position; a handful of rows
      J := I;
      while (J > 0) and (CompFirst[Order[Pred(J)]] > CompFirst[I]) do
      begin
        Order[J] := Order[Pred(J)];
        Dec(J);
      end;
      Order[J] := I;
    end;
    for J := Low(Order) to High(Order) do
      if CompCounts[Order[J]] > 0 then
      begin
        if EncInfo.InSize > 0 then
          Pct := CompSizes[Order[J]] / EncInfo.InSize * 100
        else
          Pct := 0;
        WriteLine(Format('  - %s = %d (%.2f%%)', [CompNames[Order[J]],
          CompCounts[Order[J]], Pct]));
      end;
  finally
    CompSync.Release;
  end;
  if EncInfo.PatchCount > 0 then
    WriteLine('Patched: ' + EncInfo.PatchCount.ToString + ' (' +
      ConvertKB2TB(EncInfo.PatchSize div 1024) + ')');
  if StoreDD > -2 then
    WriteLine('Duplicates: ' + EncInfo.DupCount.ToString + ' (' +
      ConvertKB2TB(EncInfo.DecMem2 div 1024) + ') [' +
      ConvertKB2TB(EncInfo.DupSize1 div 1024) + ' >> ' +
      ConvertKB2TB(EncInfo.DupSize2 div 1024) + ']');
  WriteLine(UIBold('Size: ' + ConvertKB2TB(EncInfo.InSize div 1024) +
    IfThen(StoreDD > -2, ' >> ' + ConvertKB2TB((EncInfo.InflSize +
    EncInfo.DupSize2) div 1024), '') + ' >> ' +
    ConvertKB2TB(EncInfo.InflSize div 1024) + IfThen(StoreDD > 0,
    ' >> ' + ConvertKB2TB((EncInfo.SrepSize) div 1024), '') +
    IfThen(COMPRESS > 0, ' >> ' + ConvertKB2TB((EncInfo.CompSize) div 1024),
    '')));
  S := SpeedStr(EncInfo.InSize);
  WriteLine(TimeLine + IfThen(S <> '', ', ' + S, ''));
  WriteLine('');
end;

procedure DecodeSummary;
var
  S: string;
begin
  WriteLine(UIBold('Streams: ' + EncInfo.Processed.ToString + ' / ' +
    EncInfo.Count.ToString));
  if OutputDone > 0 then
    WriteLine(UIBold('Size: ' + ConvertKB2TB(InputDone div 1024) + ' >> ' +
      ConvertKB2TB(OutputDone div 1024)));
  S := SpeedStr(OutputDone);
  WriteLine(TimeLine + IfThen(S <> '', ', ' + S, ''));
  WriteLine('');
end;

// srep's pass (or OSREP's measure) as bytes of its input, for StatusLine's
// bar, speed and ETA; a new pass starts the speed over
var
  DDShownPass: Integer = -1;
  DDDone, DDTotal: Int64;

procedure DDMeasure;
var
  Secs: Double;
begin
  if (EncStage <> STAGE_DEDUP) or (DDPermille < 0) then
    exit;
  DDTotal := Max(1, EncInfo.InflSize);
  DDDone := DDTotal * DDPermille div 1000;
  if DDPass <> DDShownPass then
  begin
    DDShownPass := DDPass;
    Secs := Stopwatch.Elapsed.TotalMilliseconds / 1000;
    StatusDone := DDDone;
    StatusSecs := Secs;
    StatusBase := Secs;
    StatusBaseDone := DDDone;
  end;
end;

// zpaq-std's -progress in the final stage: the speed starts over there (it
// compressed while precomp fed it, so its count does not start at 0)
var
  FinalShown: Boolean = False;

procedure FinalMeasure;
var
  Secs: Double;
begin
  if (EncStage <> STAGE_FINAL) or (ZspDone < 0) or FinalShown then
    exit;
  FinalShown := True;
  Secs := Stopwatch.Elapsed.TotalMilliseconds / 1000;
  StatusDone := ZspDone;
  StatusSecs := Secs;
  StatusBase := Secs;
  StatusBaseDone := ZspDone;
end;

// what the final compressor (-e, -zsp) wrote so far
function FinalOutSize: Int64;
begin
  Result := 0;
  FinalLock.Acquire;
  try
    if FinalProc <> nil then
      Result := FinalProc.OutSize;
  finally
    FinalLock.Release;
  end;
end;

// what the final compressor was fed so far, or -1 with none
function FinalInSize: Int64;
begin
  Result := -1;
  FinalLock.Acquire;
  try
    if FinalProc <> nil then
      Result := FinalProc.InSize;
  finally
    FinalLock.Release;
  end;
end;

// Runs on its own thread while precomp works. On a terminal it redraws one
// status line every half second; elsewhere it stays quiet. Either way the
// summary is printed once, at the end. -bar's PROGRESS lines are for a
// program reading stderr, so with -bar there is no status line to mix in.
procedure EncodeStats;
var
  Live: Boolean;
  Tick: Integer;
begin
  // -scan prints its own one-line report at the end (see Encode).
  if SCANONLY then
    exit;
  Live := UIIsTTY and not SHOWPROGRESS and not VERBOSE;
  Tick := 0;
  StatusDone := 0;
  StatusSecs := 0;
  StatusBase := 0;
  StatusBaseDone := 0;
  DDShownPass := -1;
  FinalShown := False;
  while Stopwatch.IsRunning do
  begin
    if Tick mod 5 = 0 then
    begin
      // stderr (not stdout): "-" as input/output means real stdin/stdout
      // piping of the actual payload -- stdout must stay clean for that.
      if SHOWPROGRESS then
      begin
        WriteLine(Format('PROGRESS %d %d', [EncInfo.CovSize, EncInfo.InSize]));
        // 0.9.9m: "DEDUP <per mille> <pass>": srep's/OSREP's own progress
        // (pass 0: OSREP's one measure; 1, 2: srep's passes)
        if (EncStage = STAGE_DEDUP) and (DDPermille >= 0) then
          WriteLine(Format('DEDUP %d %d', [DDPermille, DDPass]));
        // "FINAL <per mille>": zpaq-std's -progress against what it was fed
        if (EncStage = STAGE_FINAL) and (ZspDone >= 0) and (FinalInSize >= 0)
        then
          WriteLine(Format('FINAL %d', [Min(1000, ZspDone * 1000 div
            Max(1, FinalInSize))]));
      end;
      DDMeasure;
      FinalMeasure;
      // srep/OSREP and the final compressor's end have no measure of their
      // own: what they wrote so far
      if Live then
        case EncStage of
          STAGE_DEDUP:
            if DDPermille >= 0 then
              UIStatus(StatusLine(DDDone, DDTotal, EncInfo.SrepSize,
                EncInfo.Processed, EncInfo.Count, 'out', EncStageText +
                IfThen(DDPass > 0, Format(', pass %d/2', [DDPass]), '')))
            else
              UIStatus(StatusLine(EncInfo.SrepSize, IfThen(EncInfo.SrepSize > 0,
                0, -1), 0, EncInfo.Processed, EncInfo.Count, 'out', EncStageText));
          STAGE_FINAL:
            if (ZspDone >= 0) and (FinalInSize >= 0) then
              UIStatus(StatusLine(ZspDone, Max(1, FinalInSize),
                FinalOutSize, EncInfo.Processed, EncInfo.Count, 'out',
                EncStageText))
            else
              UIStatus(StatusLine(0, -1, FinalOutSize, EncInfo.Processed,
                EncInfo.Count, 'out', EncStageText));
        else
          UIStatus(StatusLine(EncInfo.InSize, UIInputTotal, EncInfo.InflSize,
            EncInfo.Processed, EncInfo.Count, 'out', EncStageText));
        end;
    end;
    Inc(Tick);
    Sleep(100);
  end;
  if SHOWPROGRESS then
    WriteLine(Format('PROGRESS %d %d', [EncInfo.CovSize, EncInfo.InSize]));
  if Live then
    UIStatusClear;
  EncodeSummary;
end;

// decode's -bar lines. PROGRESS counts streams, and its total grows as blocks
// are read. BYTES (0.9.9ag) is the one for a bar: written, what it will write,
// read (what the written part takes, InputDone), the .ytp's size; a total is 0 when not known (a .ytp made before
// 0.9.9ag or from stdin; a .ytp read from stdin).
procedure DecodeProgress;
begin
  WriteLine(Format('PROGRESS %d %d', [EncInfo.Processed, EncInfo.Count]));
  WriteLine(Format('BYTES %d %d %d %d', [OutputDone, Max(0, DecSize),
    InputDone, UIInputTotal]));
end;

procedure DecodeStats;
var
  Live: Boolean;
  Tick: Integer;
  Done: Int64;
begin
  Live := UIIsTTY and not SHOWPROGRESS and not VERBOSE;
  Tick := 0;
  StatusDone := 0;
  StatusSecs := 0;
  StatusBase := 0;
  StatusBaseDone := 0;
  DDShownPass := -1;
  while Stopwatch.IsRunning do
  begin
    if Tick mod 5 = 0 then
    begin
      if SHOWPROGRESS then
        DecodeProgress;
      if Live then
      begin
        // 0.9.9am: half of it is what is read and half what is written, if
        // the .ytp says how much that will be (0.9.9ag on). With zpaq-std and
        // OSREP nearly all is read first and then written: by the reading
        // alone, the bar was at 100% for half the time
        Done := OutputDone;
        if (DecSize > 0) and (UIInputTotal > 0) then
          UIStatus(StatusLine(Round(DecSize * (Min(1, InputDone / UIInputTotal)
            + Min(1, Done / DecSize)) / 2), DecSize, Done,
            EncInfo.Processed, EncInfo.Count, 'out', DecStageText))
        else if DecSize > 0 then
          UIStatus(StatusLine(Min(Done, DecSize), DecSize, Done,
            EncInfo.Processed, EncInfo.Count, 'out', DecStageText))
        else
          UIStatus(StatusLine(InputDone, UIInputTotal, Done,
            EncInfo.Processed, EncInfo.Count, 'out', DecStageText));
      end;
    end;
    Inc(Tick);
    Sleep(100);
  end;
  if SHOWPROGRESS then
    DecodeProgress;
  if Live then
    UIStatusClear;
  DecodeSummary;
end;

// One line to stderr, machine-parseable like -bar's PROGRESS lines: the
// motivating use case (a wrapping tool deciding whether a container blob is
// worth a full precomp pass) wants this without scraping human-formatted
// text. Total count only, not broken down by codec/type: that needs a
// small accessor in every codec unit to resolve an Option bit-field to a
// name correctly (the already-exported Names array is enabled-codecs-only,
// not reliably aligned with the raw bit value) -- not attempted here.
procedure PrintScanReport;
begin
  WriteLine(Format('SCAN %d streams', [ScanCount]));
end;

procedure Encode(Input, Output: TStream; Options: TEncodeOptions);
var
  Compressed: Byte;
  LInput, LOutput: TStream;
  LCache: TStream;
  I64: Int64;
  // what -e's program or zpaq-std writes on its stderr, for the error below
  FinalErr: TStringStream;
  FinalOk, FinalWrite: Boolean;
  FinalExit: Integer;
  // 0.9.9ah: ytool's write to a final compressor that has ended fails first;
  // its error hid what the program said
  WriteErr: String;
begin
  WriteErr := '';
  FinalWrite := False;
  FinalErr := nil;
  FinalOk := True;
  FinalExit := 0;
  RegisterCodecs;
  if Output is TBufferedStream then
    NULLOUT := TBufferedStream(Output).Instance is TNullStream;
  // NULLOUT should already be True here for -scan: the caller (ytool.dpr)
  // is responsible for passing a real TNullStream as Output when -scan is
  // set, precisely so this derivation needs no special-casing.
  if SCANONLY then
    ScanCount := 0;
  I64 := CACHE div IfThen(NULLOUT and (COMPRESS = 0), 1, 2);
  LCache := nil;
  if I64 > 0 then
  begin
    LCache := TMemoryStreamEx.Create(True, GetMemory(I64), I64);
    LCache.Size := I64;
  end;
  LInput := TCacheReadStream.Create(Input, LCache, ccNone);
  FillChar(EncInfo, SizeOf(EncInfo), 0);
  EncFreed := False;
  SetEncStage(STAGE_PRECOMP);
  ConTask := TTask.Create;
  ConTask.Priority := tpIdle;
  Stopwatch := TStopwatch.Create;
  Stopwatch.Start;
  ConTask.Perform(EncodeStats);
  if (VERBOSE = False) and (IsLibrary = False) then
    ConTask.Start;
  // an error in EncInit reached the finally with LOutput unset, and
  // flushed and freed whatever it pointed to
  LOutput := nil;
  try
    EncInit(LInput, Output, @Options);
    Compressed := COMPRESS;
    Output.WriteBuffer(Compressed, Compressed.Size);
    if COMPRESS > 0 then
    begin
      case COMPRESS of
        1:
          begin
            LOutput := TLZMACompressStream.Create(Output);
            with LOutput as TLZMACompressStream do
            begin
              Level := Options.CLevel;
              Threads := Options.CThreads;
              Dictionary := Options.CDict;
              Overlap := Options.COverlap;
              HighCompress := Options.CHighCompress
            end;
          end;
        2:
          begin
            FinalErr := TStringStream.Create('');
            LOutput := TBufferedStream.Create
              (TProcessStream.Create(FindExec(EXTCOMP), ExtractParams(EXTCOMP),
              GetCurrentDir, nil, Output, FinalErr), False, YTOOL_BSIZE);
            TProcessStream(TBufferedStream(LOutput).Instance).Execute;
            FinalProc := TProcessStream(TBufferedStream(LOutput).Instance);
          end;
        3:
          begin
            // zpaq-std in this process (ZpaqStdLib), through the same pipes
            FinalErr := TZspErrStream.Create('');
            ZspDone := -1;
            LOutput := TBufferedStream.Create
              (TProcessStream.Create(ZPAQSTD_EXE, ZSPARGS, GetCurrentDir, nil,
              Output, FinalErr), False, YTOOL_BSIZE);
            TProcessStream(TBufferedStream(LOutput).Instance).Execute;
            FinalProc := TProcessStream(TBufferedStream(LOutput).Instance);
          end;
      end;
    end
    else
      LOutput := Output;
    try
      EncData(LInput, LOutput, 0, 0);
    except
      // (with -osrep it is OSREP that cannot write, another exception)
      on E: Exception do
        if (COMPRESS in [2, 3]) and not CleanupCancelled and
          TProcessStream(TBufferedStream(LOutput).Instance).InputFailed then
          WriteErr := E.Message
        else
          raise;
    end;
  finally
    if (COMPRESS > 0) and Assigned(LOutput) then
    begin
      SetEncStage(STAGE_FINAL);
      case COMPRESS of
        1:
          TLZMACompressStream(LOutput).Flush;
        2, 3:
          begin
            try
              if WriteErr = '' then
                TBufferedStream(LOutput).Flush;
            except
              on E: EWriteError do
                WriteErr := E.Message;
            end;
            if WriteErr <> '' then
              TBufferedStream(LOutput).Discard;
            TProcessStream(TBufferedStream(LOutput).Instance)
              .WriteBuffer(StoreDD, 0);
            TProcessStream(TBufferedStream(LOutput).Instance).Wait;
            // 0.9.9j: the result was not looked at. zpaq-std failing (out of
            // memory on 32 bits, several runs at once) left a .ytp cut short
            // and exit 0; decode then failed with "Stream read error".
            FinalOk := TProcessStream(TBufferedStream(LOutput).Instance).Done;
            FinalWrite := TProcessStream(TBufferedStream(LOutput).Instance)
              .OutputFailed;
            FinalExit := TProcessStream(TBufferedStream(LOutput).Instance)
              .ExitCode;
          end;
      end;
      if COMPRESS = 1 then
        EncInfo.CompSize := TLZMACompressStream(LOutput).OutSize
      else if COMPRESS in [2, 3] then
        EncInfo.CompSize := TProcessStream(TBufferedStream(LOutput)
          .Instance).OutSize;
      FinalLock.Acquire;
      try
        FinalProc := nil;
      finally
        FinalLock.Release;
      end;
      LOutput.Free;
    end;
    try
      if not EncFreed then
        EncFree;
    finally
      Stopwatch.Stop;
      ConTask.Wait;   // as in Decode: also on an error
    end;
  end;
  // after the stats thread is stopped; ytool.dpr removes the output
  if not FinalOk or (WriteErr <> '') then
  begin
    I64 := FinalExit;
    try
      raise Exception.CreateFmt('the final compressor (%s) %s (exit %d)%s',
        [FinalName(COMPRESS), IfThen(FinalOk, 'ended before it had read ' +
        'everything', 'failed'), I64, IfThen(FinalWrite, ': its output could ' +
        'not be written (disk full?)', '') +
        IfThen(Trim(FinalErr.DataString) <> '',
        ': ' + Trim(FinalErr.DataString), '')]);
    finally
      FreeAndNil(FinalErr);
    end;
  end;
  FreeAndNil(FinalErr);
  if SCANONLY then
    PrintScanReport
  else if VERBOSE then
    EncodeStats;
  ConTask.Free;
  // After the last redraw of the stats block: printed earlier, the block's
  // cursor-up redraw wrote over it.
  if IsLibrary = False then
    BruteReport;
  if (EncInfo.DecMem3 > 0) and (IsLibrary = False) then
  begin
    WriteLine('Additional decoding memory is ' +
      ConvertKB2TB(EncInfo.DecMem3 div 1024));
    WriteLine('Decoding speed improved by up to ' + Format('%.2n',
      [EncInfo.DupSize0 / (EncInfo.DupSize0 - EncInfo.DupSize2)]) + 'x');
    WriteLine('');
  end;
end;

procedure PrintInfo(Input: TStream);
var
  B, Final: Byte;
  I, J, Depth, DD: Integer;
  Bytes: TBytes;
  Method: String;
  Res: TResData;

  procedure Line(const Name, Value: String);
  var
    V: String;
    C: Integer;
  begin
    // a line is a line: the name in the .ytp could hold a line break, and
    // the rest of it would read as another name=value
    V := Value;
    for C := 1 to Length(V) do
      if (V[C] < ' ') or (V[C] = #127) then
        V[C] := '?';
    // stdout, for a program to read; the banner is on stderr
    WriteLn(System.Output, Name + '=' + V);
  end;

  function Known(N: Int64): String;
  begin
    if N < 0 then
      Result := 'unknown'
    else
      Result := IntToStr(N);
  end;

begin
  DecFolder := False;
  DecName := '';
  DecSize := -1;
  DecFiles := -1;
  Input.ReadBuffer(Depth, Depth.Size);
  if not InRange(Depth, 1, 10) then
    Damaged('depth ' + Depth.ToString);
  Input.ReadBuffer(B, B.Size);
  SetLength(Bytes, B);
  Input.ReadBuffer(Bytes[0], B);
  Method := StringOf(Bytes);
  Input.ReadBuffer(I, I.Size);
  if not InRange(I, 0, DEC_MAXRESOURCES) then
    Damaged('resource count ' + I.ToString);
  for J := 0 to I - 1 do
  begin
    Input.ReadBuffer(B, B.Size);
    SetLength(Bytes, B);
    Input.ReadBuffer(Bytes[0], B);
    Res.Name := StringOf(Bytes);
    Input.ReadBuffer(Res.Size, Res.Size.Size);
    if not InRange(Res.Size, 0, DEC_MAXRESSIZE) then
      Damaged('resource size ' + Res.Size.ToString);
    GetMem(Res.Data, Res.Size);
    try
      Input.ReadBuffer(Res.Data^, Res.Size);
      DecResource(Res);
    finally
      FreeMem(Res.Data);
    end;
  end;
  Input.ReadBuffer(DD, DD.Size);
  Input.ReadBuffer(Final, Final.Size);
  if Final > 3 then
    Damaged('final-stage method ' + Final.ToString);
  if DecFolder then
    Line('type', 'folder')
  else
    Line('type', 'file');
  Line('name', DecName);
  Line('size', Known(DecSize));
  Line('files', Known(IfThen(DecFolder, DecFiles, 1)));
  Line('packed', Known(IfThen(UIInputTotal > 0, UIInputTotal, -1)));
  Line('codecs', Method);
end;

type
  // the end of what a program writes: a chatty one filled the memory
  TTailStream = class(TStream)
  private
    FText: RawByteString;
  public
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;

function TTailStream.Write(const Buffer; Count: LongInt): LongInt;
const
  Keep = 4096;
var
  S: RawByteString;
begin
  Result := Count;
  if Count <= 0 then
    exit;
  if Count >= Keep then
    SetString(FText, PAnsiChar(@Buffer) + (Count - Keep), Keep)
  else
  begin
    SetString(S, PAnsiChar(@Buffer), Count);
    FText := FText + S;
    if Length(FText) > Keep then
      Delete(FText, 1, Length(FText) - Keep);
  end;
end;

// ": " and the last line a program wrote, '' if it wrote none
function LastSaid(const S: String): String;
var
  I: Integer;
begin
  Result := TrimRight(S);
  for I := Length(Result) downto 1 do
    if Result[I] in [#10, #13] then
    begin
      Result := Copy(Result, I + 1, MaxInt);
      break;
    end;
  if Result <> '' then
    Result := ': ' + Copy(Result, 1, 500);
end;

procedure Decode(Input, Output: TStream; Options: TDecodeOptions);
var
  Compressed: Byte;
  LInput: TStream;
  LErr: TTailStream;
  LFail: String;
  LByte: Byte;
  LRun: Boolean;
begin
  LInput := nil;
  LErr := nil;
  LFail := '';
  LRun := False;
  DecDDStream := nil;
  Compressed := 0;
  DecFolder := False;
  DecName := '';
  DecSize := -1;
  DecFiles := -1;
  SetLength(Codecs, 0);
  Insert(PrecompINI.Codec, Codecs, Length(Codecs));
  Insert(PrecompINIEx.Codec, Codecs, Length(Codecs));
  Insert(PrecompSearch.Codec, Codecs, Length(Codecs));
  Insert(PrecompDLL.Codec, Codecs, Length(Codecs));
  Insert(PrecompEXE.Codec, Codecs, Length(Codecs));
  Insert(PrecompCrypto.Codec, Codecs, Length(Codecs));
  Insert(PrecompZLib.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZ4.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZO.Codec, Codecs, Length(Codecs));
  Insert(PrecompZSTD.Codec, Codecs, Length(Codecs));
  Insert(PrecompOodle.Codec, Codecs, Length(Codecs));
  Insert(PrecompMedia.Codec, Codecs, Length(Codecs));
  // where PrecompPackPNG was (0.9.9y; see PrecompPOA)
  Insert(PrecompPOA.Codec, Codecs, Length(Codecs));
  Insert(PrecompLZMA.Codec, Codecs, Length(Codecs));
  Insert(PrecompUtils.Codec, Codecs, Length(Codecs));
  // 0.9.9c; at the end, so no codec number already in a .ytp moves
  Insert(PrecompLZIP.Codec, Codecs, Length(Codecs));
  FillChar(EncInfo, SizeOf(EncInfo), 0);
  ConTask := TTask.Create;
  ConTask.Priority := tpIdle;
  Stopwatch := TStopwatch.Create;
  Stopwatch.Start;
  ConTask.Perform(DecodeStats);
  if (VERBOSE = False) and (IsLibrary = False) then
    ConTask.Start;
  NStream := TArrayStream.Create;
  try
  try
    DecInit(Input, Output, @Options);
    Input.ReadBuffer(Compressed, Compressed.Size);
    // 0 stored, 1 fast-lzma2 (-l#), 2 an external program (-e), 3 zpaq-std
    // (-zsp#, 0.9.9g): a damaged byte here freed the caller's input stream as
    // if it were a wrapper
    if Compressed > 3 then
      Damaged('final-stage method ' + Compressed.ToString);
    // what the data goes through, in order, before ytool restores the streams
    DecStageNames := '';
    if Compressed > 0 then
      DecStageNames := ' ' + FinalName(Compressed);
    if StoreDD > 0 then
      DecStageNames := DecStageNames + ' ' + DDName;
    if SHOWPROGRESS then
      WriteLine('STAGE decode' + DecStageNames);
    if Compressed = 1 then
    begin
      // -l#: without the library the stream called a nil FL2_ function, an
      // access violation (0.9.9a-f), for nearly every file made with -l
      if not FLZMA2DLL.DLLLoaded then
        raise Exception.Create('this file was compressed with -l (fast-lzma2), ' +
          'whose library ' + {$IFDEF MSWINDOWS}'fast-lzma2.dll'{$ELSE}
          'libfast-lzma2.so'{$ENDIF} + ' is not next to ytool');
      LInput := TLZMADecompressStream.Create(Input);
      with LInput as TLZMADecompressStream do
        Threads := Options.DThreads;
    end
    else if Compressed = 2 then
    begin
      if FindExec(EXTCOMP) = '' then
        raise Exception.Create(IfThen(EXTCOMP = '', 'this file was ' +
          'compressed with -e<program>: give decode the program that unpacks ' +
          'it, with -e', Format('-e: the program %s is not next to ytool ' +
          'nor in PATH', [ExtractExec(EXTCOMP)])));
      LErr := TTailStream.Create;
      LInput := TProcessStream.Create(FindExec(EXTCOMP),
        ExtractParams(EXTCOMP), GetCurrentDir, Input, nil, LErr);
      TProcessStream(LInput).Execute;
      LRun := True;
    end
    else if Compressed = 3 then
    begin
      if not ZpaqStdLib.Available then
        raise Exception.CreateFmt('this file was compressed with -zsp (zpaq-std), ' +
          'whose library %s is not next to ytool', [ZPAQSTD_LIB]);
      LErr := TTailStream.Create;
      LInput := TProcessStream.Create(ZPAQSTD_EXE,
        Format('d -t%d', [Options.DThreads]) + ZspMemArg(Options.DThreads),
        GetCurrentDir, Input, nil, LErr);
      TProcessStream(LInput).Execute;
      LRun := True;
    end
    else
      LInput := Input;
    DecChunk(LInput, Output, 0, 0);
  finally
    // The stats thread first, before anything it reads is freed: freeing
    // LInput can free the input file it shows the position of, and an error
    // here left it reading a freed stream (an access violation in that
    // thread, found by fuzzing).
    Stopwatch.Stop;
    ConTask.Wait;
    UIInputStream := nil;
    // 0.9.9af: after an error (a full disk, the reader gone) srep and the
    // final stage's program still have output to write and nobody reads it:
    // decode waited for them for ever. (srep first: it reads the other's.)
    if Assigned(DecDDStream) then
    begin
      DecDDStream.CloseOutput;
      DecDDStream.Done;
      DecDDStream := nil;
    end;
    if (Compressed > 0) and Assigned(LInput) and (LInput <> Input) then
    begin
      if Compressed in [2, 3] then
        with LInput as TProcessStream do
        begin
          // 0.9.9am: did it end by itself? Then its exit code and what it said
          // are the cause of an error, which was only "Stream read error"
          LByte := 0;
          // (not if it could not be started: that error is the cause)
          if LRun and (Read(LByte, 1) <= 0) then
            LFail := '?';
          CloseOutput;
          Wait;
          Done;
          if (LFail <> '') and (ExitCode <> 0) then
            LFail := IfThen(InputName <> '', InputName + ': ', '') +
              Format('the program that unpacks it (%s) failed (exit %d)%s',
              [FinalName(Compressed), ExitCode, LastSaid(LErr.FText)])
          else
            LFail := '';
        end;
      LInput.Free;
    end;
    LErr.Free;
    NStream.Free;
    DecFree;
  end;
  except
    if LFail <> '' then
      raise Exception.Create(LFail);
    raise;
  end;
  // everything was read, and yet zpaq-std found something wrong (a checksum)
  if (LFail <> '') and (Compressed = 3) then
    raise Exception.Create(LFail);
  if VERBOSE then
    DecodeStats;
  ConTask.Free;
end;

initialization

InitCriticalSection(SpareLock);

CompSync := TCriticalSection.Create;
SrepDirLock := TCriticalSection.Create;
FinalLock := TCriticalSection.Create;

PrecompFunctions.GetCodec := @PrecompGetCodec;
PrecompFunctions.GetParam := @PrecompGetParam;
PrecompFunctions.Allocator := @PrecompAllocator;
PrecompFunctions.AddDepthStream := @PrecompAddDepthStream;
PrecompFunctions.COMPRESS := @PrecompCompress;
PrecompFunctions.Decompress := @PrecompDecompress;
PrecompFunctions.Encrypt := @PrecompEncrypt;
PrecompFunctions.Decrypt := @PrecompDecrypt;
PrecompFunctions.Hash := @PrecompHash;
PrecompFunctions.EncodePatch := @PrecompEncodePatch;
PrecompFunctions.DecodePatch := @PrecompDecodePatch;
PrecompFunctions.AddResource := @PrecompAddResource;
PrecompFunctions.GetResource := @PrecompGetResource;
PrecompFunctions.SearchBinary := @PrecompSearchBinary;
PrecompFunctions.SwapBinary := @PrecompSwapBinary;
PrecompFunctions.Swap16 := @PrecompSwap16;
PrecompFunctions.Swap32 := @PrecompSwap32;
PrecompFunctions.Swap64 := @PrecompSwap64;
PrecompFunctions.FileOpen := @PrecompFileOpen;
PrecompFunctions.FileClose := @PrecompFileClose;
PrecompFunctions.FileSeek := @PrecompFileSeek;
PrecompFunctions.FileSize := @PrecompFileSize;
PrecompFunctions.FileRead := @PrecompFileRead;
PrecompFunctions.FileWrite := @PrecompFileWrite;
PrecompFunctions.IniRead := @PrecompIniRead;
PrecompFunctions.IniWrite := @PrecompIniWrite;
PrecompFunctions.Exec := @PrecompExec;
PrecompFunctions.ExecStdin := @PrecompExecStdin;
PrecompFunctions.ExecStdout := @PrecompExecStdout;
PrecompFunctions.ExecStdio := @PrecompExecStdio;
PrecompFunctions.ExecStdioSync := @PrecompExecStdioSync;
PrecompFunctions.GetDepthCodec := @PrecompGetDepthCodec;
PrecompFunctions.ReadFuture := @PrecompReadFuture;
PrecompFunctions.LogScan1 := PrecompLogScan1;
PrecompFunctions.LogScan2 := PrecompLogScan2;
PrecompFunctions.LogProcess := PrecompLogProcess;
PrecompFunctions.LogRestore := PrecompLogRestore;
PrecompFunctions.LogPatch1 := PrecompLogPatch1;
PrecompFunctions.LogPatch2 := PrecompLogPatch2;
PrecompFunctions.AcceptPatch := PrecompAcceptPatch;
PrecompFunctions.Transfer := PrecompTransfer;
PrecompFunctions.Storage := PrecompStorage;
PrecompFunctions.AddResourceEx := PrecompAddResourceEx;

{$IFDEF CPU64}
if FileExists(ExpandPath(PluginsPath + SREPEXE64, True)) then
  SREPEXE := SREPEXE64;
{$ENDIF}
// 0.9.9h: srep-builds names its 32-bit program srep32 (Linux) and
// srep-x86.exe (Windows); they had to be renamed to srep / srep.exe.
{$IFDEF CPU32}
if not FileExists(ExpandPath(PluginsPath + SREPEXE, True)) and
  FileExists(ExpandPath(PluginsPath + SREPEXE32, True)) then
  SREPEXE := SREPEXE32;
{$ENDIF}

finalization

DoneCriticalSection(SpareLock);

SrepDirRemove;
FreeAndNil(SrepDecodeErr);

end.
