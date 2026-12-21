unit OodleDLL;

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  InitCode,
  Utils, LibImport,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  SysUtils, Types, IOUtils;

const
  OODLELZ_SCRATCH_MEM_NO_BOUND = NativeUInt(-1);
{$IFDEF CPU64}
  OODLELZ_ARCH = '_win64.dll';
{$ELSE}
  OODLELZ_ARCH = '_win32.dll';
{$ENDIF}

type
  POodleLZ_CompressOptions = ^TOodleLZ_CompressOptions;

  TOodleLZ_CompressOptions = record
    verbosity: Integer;
    minMatchLen: Integer;
    seekChunkReset: LongBool;
    seekChunkLen: Integer;
    profile: Cardinal;
    dictionarySize: Integer;
    spaceSpeedTradeoffBytes: Integer;
    maxHuffmansPerChunk: Integer;
    sendQuantumCRCs: LongBool;
    maxLocalDictionarySize: Integer;
    makeLongRangeMatcher: LongBool;
    matchTableSizeLog2: Integer;
    jobify: Integer;
    jobifyUserPtr: Pointer;
    farMatchMinLen: Integer;
    farMatchOffsetLog2: Integer;
    reserved: array [0 .. 3] of Integer;
  end;

var
  OldCompress, OldCompressOptions_GetDefault,
    OldGetCompressedBufferSizeNeeded: Boolean;
  Oodle_CheckVersion: function(oodle_header_version: Cardinal;
    pOodleLibVersion: PCardinal = nil): LongBool stdcall;
  OodleLZ_Compress_1: function(compressor: Integer; rawBuf: Pointer;
    rawLen: NativeUInt; compBuf: Pointer; compressSelect: Integer = 6;
    pOptions: POodleLZ_CompressOptions = nil; dictionaryBase: Pointer = nil;
    lrm: Pointer = nil): NativeUInt stdcall;
  OodleLZ_Compress_2: function(compressor: Integer; rawBuf: Pointer;
    rawLen: NativeUInt; compBuf: Pointer; compressSelect: Integer = 6;
    pOptions: POodleLZ_CompressOptions = nil; dictionaryBase: Pointer = nil;
    lrm: Pointer = nil; scratchMem: Pointer = nil; scratchSize: NativeUInt = 0)
    : NativeUInt stdcall;
  OodleLZ_Decompress: function(const compBuf: Pointer; compBufSize: NativeUInt;
    rawBuf: Pointer; rawLen: NativeUInt; OodleLZ_FuzzSafe: Integer = 0;
    OodleLZ_CheckCRC: Integer = 0; OodleLZ_Verbosity: Integer = 0;
    decBufBase: Pointer = nil; decBufSize: NativeUInt = 0;
    fpCallback: Pointer = nil; callbackUserData: Pointer = nil;
    decoderMemory: Pointer = nil; decoderMemorySize: NativeUInt = 0;
    threadPhase: Integer = 0): NativeUInt stdcall;
  OodleLZ_CompressOptions_GetDefault_1: function(compressor: Integer;
    lzLevel: Integer): POodleLZ_CompressOptions stdcall;
  OodleLZ_CompressOptions_GetDefault_2: function
    : POodleLZ_CompressOptions stdcall;
  OodleLZ_GetCompressedBufferSizeNeeded_1: function(rawSize: NativeUInt)
    : NativeUInt stdcall;
  OodleLZ_GetCompressedBufferSizeNeeded_2: function(compressor: Integer;
    rawSize: NativeUInt): NativeUInt stdcall;
  OodleLZ_GetCompressScratchMemBound: function(compressor: Integer;
    compressSelect: Integer; rawSize: NativeUInt;
    pOptions: POodleLZ_CompressOptions = nil): NativeUInt stdcall = nil;

  DLLLoaded: Boolean = False;

function OodleLZ_Compress(compressor: Integer; rawBuf: Pointer;
  rawLen: NativeUInt; compBuf: Pointer; compressSelect: Integer = 6;
  pOptions: POodleLZ_CompressOptions = nil; dictionaryBase: Pointer = nil;
  lrm: Pointer = nil; scratchMem: Pointer = nil; scratchSize: NativeUInt = 0)
  : NativeUInt;
function OodleLZ_CompressOptions_GetDefault(compressor: Integer;
  lzLevel: Integer): POodleLZ_CompressOptions;
function OodleLZ_GetCompressedBufferSizeNeeded(compressor: Byte;
  rawSize: NativeUInt): NativeUInt;

implementation

var
  Lib: TLibImport;

function Init(Filename: String): Boolean;
var
  I: Integer;
  C: Cardinal;
begin
  Result := False;
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(Filename, True));
  if not Lib.Loaded then
  begin
    Lib.Free;
    Lib := nil;
    Exit;
  end;
  Oodle_CheckVersion := Lib.GetProcAddr('Oodle_CheckVersion');
  if not Assigned(Oodle_CheckVersion) then
    for I := 0 to 49 do
    begin
      @Oodle_CheckVersion :=
        Lib.GetProcAddr(PAnsiChar('_Oodle_CheckVersion@' + (I * 2).ToString));
      if Assigned(Oodle_CheckVersion) then
        break;
    end;
  // 0.9.6 (-oodl#): only accept this candidate if it's a valid Oodle library
  // (Oodle_CheckVersion resolved). Otherwise, free it and return False so the caller
  // tries the next one; also avoids calling an unassigned Oodle_CheckVersion (crash).
  if not Assigned(Oodle_CheckVersion) then
  begin
    Lib.Free;
    Lib := nil;
    Exit;
  end;
  DLLLoaded := True;
  Result := True;
  begin
    Oodle_CheckVersion(0, @C);
    OldCompress := LongRec(C).Hi < $2E06;
    OldGetCompressedBufferSizeNeeded := LongRec(C).Hi < $2E08;
    OldCompressOptions_GetDefault := LongRec(C).Hi < $2E08;
    @OodleLZ_Compress_1 := Lib.GetProcAddr('OodleLZ_Compress');
    if not Assigned(OodleLZ_Compress_1) then
      for I := 0 to 49 do
      begin
        @OodleLZ_Compress_1 :=
          Lib.GetProcAddr(PAnsiChar('_OodleLZ_Compress@' + (I * 2).ToString));
        if Assigned(OodleLZ_Compress_1) then
          break;
      end;
    @OodleLZ_Compress_2 := @OodleLZ_Compress_1;
    OodleLZ_Decompress := Lib.GetProcAddr('OodleLZ_Decompress');
    if not Assigned(OodleLZ_Decompress) then
      for I := 0 to 49 do
      begin
        @OodleLZ_Decompress :=
          Lib.GetProcAddr(PAnsiChar('_OodleLZ_Decompress@' + (I * 2).ToString));
        if Assigned(OodleLZ_Decompress) then
          break;
      end;
    OodleLZ_CompressOptions_GetDefault_1 :=
      Lib.GetProcAddr('OodleLZ_CompressOptions_GetDefault');
    if not Assigned(OodleLZ_CompressOptions_GetDefault_1) then
      for I := 0 to 49 do
      begin
        @OodleLZ_CompressOptions_GetDefault_1 :=
          Lib.GetProcAddr(PAnsiChar('_OodleLZ_CompressOptions_GetDefault@' +
          (I * 2).ToString));
        if Assigned(OodleLZ_CompressOptions_GetDefault_1) then
          break;
      end;
    @OodleLZ_CompressOptions_GetDefault_2 :=
      @OodleLZ_CompressOptions_GetDefault_1;
    OodleLZ_GetCompressedBufferSizeNeeded_1 :=
      Lib.GetProcAddr('OodleLZ_GetCompressedBufferSizeNeeded');
    if not Assigned(OodleLZ_GetCompressedBufferSizeNeeded_1) then
      for I := 0 to 49 do
      begin
        @OodleLZ_GetCompressedBufferSizeNeeded_1 :=
          Lib.GetProcAddr(PAnsiChar('_OodleLZ_GetCompressedBufferSizeNeeded@' +
          (I * 2).ToString));
        if Assigned(OodleLZ_GetCompressedBufferSizeNeeded_1) then
          break;
      end;
    @OodleLZ_GetCompressedBufferSizeNeeded_2 :=
      @OodleLZ_GetCompressedBufferSizeNeeded_1;
    if not OldCompress then
    begin
      OodleLZ_GetCompressScratchMemBound :=
        Lib.GetProcAddr('OodleLZ_GetCompressScratchMemBound');
      if not Assigned(OodleLZ_GetCompressScratchMemBound) then
        for I := 0 to 49 do
        begin
          @OodleLZ_GetCompressScratchMemBound :=
            Lib.GetProcAddr(PAnsiChar('_OodleLZ_GetCompressScratchMemBound@' +
            (I * 2).ToString));
          if Assigned(OodleLZ_GetCompressScratchMemBound) then
            break;
        end;
    end;
  end;
end;

procedure Deinit;
begin
  Lib.Free;
end;

function OodleLZ_Compress(compressor: Integer; rawBuf: Pointer;
  rawLen: NativeUInt; compBuf: Pointer; compressSelect: Integer;
  pOptions: POodleLZ_CompressOptions; dictionaryBase: Pointer; lrm: Pointer;
  scratchMem: Pointer; scratchSize: NativeUInt): NativeUInt;
begin
  if OldCompress then
    Result := OodleLZ_Compress_1(compressor, rawBuf, rawLen, compBuf,
      compressSelect, pOptions, dictionaryBase, lrm)
  else
    Result := OodleLZ_Compress_2(compressor, rawBuf, rawLen, compBuf,
      compressSelect, pOptions, dictionaryBase, lrm, scratchMem, scratchSize);
end;

function OodleLZ_CompressOptions_GetDefault(compressor: Integer;
  lzLevel: Integer): POodleLZ_CompressOptions;
begin
  if OldCompressOptions_GetDefault then
    Result := OodleLZ_CompressOptions_GetDefault_1(compressor, lzLevel)
  else
    Result := OodleLZ_CompressOptions_GetDefault_2;
end;

function OodleLZ_GetCompressedBufferSizeNeeded(compressor: Byte;
  rawSize: NativeUInt): NativeUInt;
begin
  if OldGetCompressedBufferSizeNeeded then
    Result := OodleLZ_GetCompressedBufferSizeNeeded_1(rawSize)
  else
    Result := OodleLZ_GetCompressedBufferSizeNeeded_2(compressor, rawSize);
end;

const
  DLLParam = '-oodle';

var
  I: Integer;
  Candidates: TArray<String>;

initialization

// 0.9.6 (-oodl#): tries several Oodle libraries IN ORDER; the first one that loads
// AND resolves Oodle_CheckVersion wins. Candidates: each -oodle<path> given (in the
// order given) and then the default names oo2core_9..3 / oo2ext_9..3 in PluginsPath
// (and on Linux x64, liboo2corelinux64.so.9..3 / liboo2core.so.9..3).
// Previously only ONE was tried (-oodle or the default oo2core_9), without checking
// that it was actually a valid Oodle library.
SetLength(Candidates, 0);
for I := 1 to ParamCount do
  if ParamStr(I).StartsWith(DLLParam) then
    Insert(ParamStr(I).Substring(Length(DLLParam)), Candidates,
      Length(Candidates));
for I := 9 downto 3 do
  Insert(PluginsPath + 'oo2core_' + I.ToString + OODLELZ_ARCH, Candidates,
    Length(Candidates));
for I := 9 downto 3 do
  Insert(PluginsPath + 'oo2ext_' + I.ToString + OODLELZ_ARCH, Candidates,
    Length(Candidates));
{$IF not defined(MSWINDOWS) and defined(CPU64)}
// 0.9.9v: Linux's own Oodle library, as games and Unreal ship it
// (liboo2corelinux64.so.9) or as the SDK names it (liboo2core.so.9). Before,
// Linux only looked for the Windows names, which never load there, so Oodle
// needed -oodle<path>. x86_64 has one calling convention, so the stdcall
// declarations above fit the .so as they are.
for I := 9 downto 3 do
begin
  Insert(PluginsPath + 'liboo2corelinux64.so.' + I.ToString, Candidates,
    Length(Candidates));
  Insert(PluginsPath + 'liboo2core.so.' + I.ToString, Candidates,
    Length(Candidates));
end;
{$ENDIF}
for I := Low(Candidates) to High(Candidates) do
  if Init(Candidates[I]) then
    break;

finalization

Deinit;

end.
