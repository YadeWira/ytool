unit PrecompDLL;

interface

uses
  InitCode,
  Utils, LibImport,
  PrecompUtils,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  SysUtils, Classes, StrUtils,
  Types, Math, IOUtils;

var
  Codec: TPrecompressor;

// whether the plugin a stream's Option names (by its number) is loaded
function HasPlugin(Option: Integer): Boolean;

implementation

uses
  PrecompMain;

type
  LStrInfo1 = ^TStrInfo1;

  TStrInfo1 = packed record
    Position: Int64;
    OldSize, NewSize: Integer;
    Resource: Integer;
    Option: Word;
  end;

  LStrInfo2 = ^TStrInfo2;

  TStrInfo2 = packed record
    OldSize, NewSize: Integer;
    Resource: Integer;
    Option: Word;
  end;

  LStrInfo3 = ^TStrInfo3;

  TStrInfo3 = packed record
    OldSize, NewSize, ExtSize: Integer;
    Resource: Integer;
    Option: Word;
  end;

  LPrecompFuncs = PPrecompFuncs;

  TPrecompFuncs = _PrecompFuncs;

  TPrecompOutput = procedure(Instance: Integer; const Buffer: Pointer;
    Size: Integer)cdecl;
  TPrecompAdd = procedure(Instance: Integer; Info: LStrInfo1; Codec: PChar;
    Reserved: Pointer)cdecl;

  TPrecompInit = function(Command: PChar; Count: Integer; Funcs: LPrecompFuncs)
    : Boolean cdecl;
  TPrecompFree = procedure(Funcs: LPrecompFuncs)cdecl;
  TPrecompCodec = function(Index: Integer): PChar cdecl;
  TPrecompScan1 = procedure(Instance: Integer; Input: Pointer;
    Size, SizeEx: NativeInt; Output: TPrecompOutput; Add: TPrecompAdd;
    Funcs: LPrecompFuncs)cdecl;
  TPrecompScan2 = function(Instance: Integer; Input: Pointer; Size: NativeInt;
    StreamInfo: LStrInfo2; Output: TPrecompOutput; Funcs: LPrecompFuncs)
    : Boolean cdecl;
  TPrecompProcess = function(Instance: Integer; OldInput, NewInput: Pointer;
    StreamInfo: LStrInfo2; Output: TPrecompOutput; Funcs: LPrecompFuncs)
    : Boolean cdecl;
  TPrecompRestore = function(Instance: Integer; Input, InputExt: Pointer;
    StreamInfo: TStrInfo3; Output: TPrecompOutput; Funcs: LPrecompFuncs)
    : Boolean cdecl;

type
  PDLLStruct = ^TDLLStruct;

  TDLLStruct = record
    Lib: TLibImport;
    FileName: String;
    Warned: Boolean;
    Names: TArray<String>;
    Init: TPrecompInit;
    Free: TPrecompFree;
    Codec: TPrecompCodec;
    Scan1: TPrecompScan1;
    Scan2: TPrecompScan2;
    Process: TPrecompProcess;
    Restore: TPrecompRestore;
  end;

var
  CodecIndex: TArray<Integer>;
  CodecAdd: TArray<_PrecompAdd>;

  CodecDLL: TArray<TDLLStruct>;

function HasPlugin(Option: Integer): Boolean;
begin
  Result := LongRec(Option).Hi < Length(CodecDLL);
end;

procedure AddStream(Instance: Integer; Info: LStrInfo1; Codec: PChar;
  Reserved: Pointer)cdecl;
var
  SI: _StrInfo1;
begin
  SI.Position := Info^.Position;
  SI.OldSize := Info^.OldSize;
  SI.NewSize := Info^.NewSize;
  SI.Resource := Info^.Resource;
  if System.Pos(SPrecompSep2, Codec) > 0 then
    SI.Status := TStreamStatus.Predicted
  else
    SI.Status := TStreamStatus.None;
  LongRec(SI.Option).Lo := Info^.Option;
  LongRec(SI.Option).Hi := CodecIndex[Instance];
  CodecAdd[Instance](Instance, @SI, Codec, nil)
end;

function DLLInit(Command: PChar; Count: Integer; Funcs: PPrecompFuncs): Boolean;
var
  I, X: Integer;
  S: String;
  Used: Boolean;
begin
  SetLength(CodecIndex, Count);
  SetLength(CodecAdd, Count);
  for I := High(CodecDLL) downto Low(CodecDLL) do
  begin
    Used := False;
    X := 0;
    while (Used = False) and (Funcs^.GetCodec(Command, X, False) <> '') do
    begin
      Used := IndexText(Funcs^.GetCodec(Command, X, False),
        CodecDLL[I].Names) >= 0;
      Inc(X);
    end;
    for X := 0 to ExternalMethods.Count - 1 do
      if not Used then
        Used := IndexText(ExternalMethods[X], CodecDLL[I].Names) >= 0;
    S := Command;
    if Used and (CodecDLL[I].Init(PChar(S), Count, @PrecompFunctions) = False)
    then
    begin
      // 0.9.9t: asked for, and its PrecompInit said no: said
      WriteLine(Format('warning: plugin %s: PrecompInit refused "%s"; its ' +
        'codecs are not used', [CodecDLL[I].FileName, S]));
      Used := False;
    end;
    if not Used then
      Delete(CodecDLL, I, 1);
  end;
  Result := Length(CodecDLL) > 0;
end;

procedure DLLFree(Funcs: PPrecompFuncs);
var
  I: Integer;
begin
  for I := Low(CodecDLL) to High(CodecDLL) do
  begin
    if Assigned(CodecDLL[I].Free) then
      CodecDLL[I].Free(@PrecompFunctions);
  end;
end;

// 0.9.9t: a plugin that raises (or crashes into an exception) in Scan2 or
// Process leaves that stream as it is, with one warning per plugin; in
// Restore it is an error that names the plugin.
procedure PluginFailed(I: Integer; const Where: String; E: Exception);
begin
  if not CodecDLL[I].Warned then
  begin
    CodecDLL[I].Warned := True;
    WriteLine(Format('warning: plugin %s failed in %s (%s): the stream is ' +
      'kept as it is', [CodecDLL[I].FileName, Where, E.Message]));
  end;
end;

function DLLParse(Command: PChar; Option: PInteger;
  Funcs: PPrecompFuncs): Boolean;
var
  I, J: Integer;
begin
  Result := False;
  for I := Low(CodecDLL) to High(CodecDLL) do
  begin
    J := IndexText(Funcs^.GetCodec(Command, 0, False), CodecDLL[I].Names);
    if J >= 0 then
    begin
      LongRec(Option^).Lo := J;
      LongRec(Option^).Hi := I;
      Result := True;
      break;
    end;
  end;
end;

procedure DLLScan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  I: Integer;
begin
  for I := Low(CodecDLL) to High(CodecDLL) do
  begin
    try
      CodecIndex[Instance] := I;
      CodecAdd[Instance] := Add;
      if Assigned(CodecDLL[I].Scan1) then
        CodecDLL[I].Scan1(Instance, Input, Size, SizeEx, TPrecompOutput(Output),
          @AddStream, @PrecompFunctions);
    except
      on E: Exception do
        begin
        if not CodecDLL[I].Warned then
          WriteLine(Format('warning: plugin %s failed in PrecompScan1: %s',
            [CodecDLL[I].FileName, E.Message]));
        CodecDLL[I].Warned := True;
      end;
    end;
  end;
end;

function DLLScan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
var
  SI: TStrInfo2;
begin
  Result := False;
  SI.OldSize := StreamInfo^.OldSize;
  SI.NewSize := StreamInfo^.NewSize;
  SI.Resource := StreamInfo^.Resource;
  SI.Option := LongRec(StreamInfo^.Option).Lo;
  if Assigned(CodecDLL[LongRec(StreamInfo^.Option).Hi].Scan2) then
    try
      Result := CodecDLL[LongRec(StreamInfo^.Option).Hi].Scan2(Instance, Input,
        Size, @SI, TPrecompOutput(Output), @PrecompFunctions);
    except
      on E: Exception do
      begin
        PluginFailed(LongRec(StreamInfo^.Option).Hi, 'PrecompScan2', E);
        Result := False;
      end;
    end;
  if Result then
  begin
    StreamInfo^.OldSize := SI.OldSize;
    StreamInfo^.NewSize := SI.NewSize;
    StreamInfo^.Resource := SI.Resource;
    LongRec(StreamInfo^.Option).Lo := SI.Option;
  end;
end;

function DLLProcess(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  SI: TStrInfo2;
begin
  Result := False;
  SI.OldSize := StreamInfo^.OldSize;
  SI.NewSize := StreamInfo^.NewSize;
  SI.Resource := StreamInfo^.Resource;
  SI.Option := LongRec(StreamInfo^.Option).Lo;
  if Assigned(CodecDLL[LongRec(StreamInfo^.Option).Hi].Process) then
    try
      Result := CodecDLL[LongRec(StreamInfo^.Option).Hi].Process(Instance,
        OldInput, NewInput, @SI, TPrecompOutput(Output), @PrecompFunctions);
    except
      on E: Exception do
      begin
        PluginFailed(LongRec(StreamInfo^.Option).Hi, 'PrecompProcess', E);
        Result := False;
      end;
    end;
  if Result then
  begin
    StreamInfo^.OldSize := SI.OldSize;
    StreamInfo^.NewSize := SI.NewSize;
    StreamInfo^.Resource := SI.Resource;
    LongRec(StreamInfo^.Option).Lo := SI.Option;
  end;
end;

function DLLRestore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  SI: TStrInfo3;
begin
  Result := False;
  // 0.9.9au: without the plugin, or a damaged number: it was an access violation
  if not HasPlugin(StreamInfo.Option) then
    exit;
  SI.OldSize := StreamInfo.OldSize;
  SI.NewSize := StreamInfo.NewSize;
  SI.ExtSize := StreamInfo.ExtSize;
  SI.Resource := StreamInfo.Resource;
  SI.Option := LongRec(StreamInfo.Option).Lo;
  if Assigned(CodecDLL[LongRec(StreamInfo.Option).Hi].Restore) then
    try
      Result := CodecDLL[LongRec(StreamInfo.Option).Hi].Restore(Instance, Input,
        InputExt, SI, TPrecompOutput(Output), @PrecompFunctions);
    except
      on E: Exception do
        raise Exception.CreateFmt('plugin %s failed in PrecompRestore: %s',
          [CodecDLL[LongRec(StreamInfo.Option).Hi].FileName, E.Message]);
    end;
end;

{$IFDEF MSWINDOWS}
type
  PIMAGE_NT_HEADERS = ^IMAGE_NT_HEADERS;
  PIMAGE_EXPORT_DIRECTORY = ^IMAGE_EXPORT_DIRECTORY;

function ImageNtHeader(Base: Pointer): PIMAGE_NT_HEADERS; stdcall;
  external 'dbghelp.dll';
function ImageRvaToVa(NtHeaders: Pointer; Base: Pointer; Rva: ULONG;
  LastRvaSection: Pointer): Pointer; stdcall; external 'dbghelp.dll';

procedure ImageExportedFunctionNames(const ImageName: string;
  NamesList: TStrings)overload;
var
  I: Integer;
  FileHandle: THandle;
  ImageHandle: THandle;
  ImagePointer: Pointer;
  Header: PIMAGE_NT_HEADERS;
  ExportTable: PIMAGE_EXPORT_DIRECTORY;
  NamesPointer: Pointer;
  Names: PAnsiChar;
  NamesDataLeft: Integer;
begin
  NamesList.Clear;
  FileHandle := CreateFileW(PWideChar(UnicodeString(ImageName)), GENERIC_READ, FILE_SHARE_READ, nil,
    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if FileHandle = INVALID_HANDLE_VALUE then
    exit;
  try
    ImageHandle := CreateFileMapping(FileHandle, nil, PAGE_READONLY, 0, 0, nil);
    if ImageHandle = 0 then
      exit;
    try
      ImagePointer := MapViewOfFile(ImageHandle, FILE_MAP_READ, 0, 0, 0);
      if not Assigned(ImagePointer) then
        exit;
      try
        Header := ImageNtHeader(ImagePointer);
        if not Assigned(Header) then
          exit;
        if Header.Signature <> $00004550 then
          exit;
        ExportTable := ImageRvaToVa(Header, ImagePointer,
          Header.OptionalHeader.DataDirectory[0].VirtualAddress, nil);
        if not Assigned(ExportTable) then
          exit;
        NamesPointer := ImageRvaToVa(Header, ImagePointer,
          Cardinal(ExportTable.AddressOfNames), nil);
        if not Assigned(NamesPointer) then
          exit;
        Names := ImageRvaToVa(Header, ImagePointer,
          Cardinal(NamesPointer^), nil);
        if not Assigned(Names) then
          exit;
        NamesDataLeft := Header.OptionalHeader.DataDirectory[0].Size;
        for I := 0 to ExportTable.NumberOfNames - 1 do
        begin
          NamesList.Add(Names);
          while (Names^ <> chr(0)) and (NamesDataLeft > 0) do
          begin
            Inc(Names);
            dec(NamesDataLeft);
          end;
          Inc(Names);
        end;
      finally
        UnmapViewOfFile(ImagePointer);
      end;
    finally
      CloseHandle(ImageHandle);
    end;
  finally
    CloseHandle(FileHandle);
  end;
end;

procedure ImageExportedFunctionNames(const ImageName: TCustomMemoryStream;
  NamesList: TStrings)overload;
var
  I: Integer;
  Header: PIMAGE_NT_HEADERS;
  ExportTable: PIMAGE_EXPORT_DIRECTORY;
  NamesPointer: Pointer;
  Names: PAnsiChar;
  NamesDataLeft: Integer;
begin
  NamesList.Clear;
  Header := ImageNtHeader(ImageName.Memory);
  if not Assigned(Header) then
    exit;
  if Header.Signature <> $00004550 then
    exit;
  ExportTable := ImageRvaToVa(Header, ImageName.Memory,
    Header.OptionalHeader.DataDirectory[0].VirtualAddress, nil);
  if not Assigned(ExportTable) then
    exit;
  NamesPointer := ImageRvaToVa(Header, ImageName.Memory,
    Cardinal(ExportTable.AddressOfNames), nil);
  if not Assigned(NamesPointer) then
    exit;
  Names := ImageRvaToVa(Header, ImageName.Memory, Cardinal(NamesPointer^), nil);
  if not Assigned(Names) then
    exit;
  NamesDataLeft := Header.OptionalHeader.DataDirectory[0].Size;
  for I := 0 to ExportTable.NumberOfNames - 1 do
  begin
    NamesList.Add(Names);
    while (Names^ <> chr(0)) and (NamesDataLeft > 0) do
    begin
      Inc(Names);
      dec(NamesDataLeft);
    end;
    Inc(Names);
  end;
end;
{$ELSE}
{ 0.9.9t: Linux reads the exported functions of an ELF shared object from
  its .dynsym, without loading it (the libraries ytool itself uses sit in
  the same folder: loading each to ask would run their constructors).
  ELF32 and ELF64, little endian; a file that is not one gives no names. }
procedure ElfExportedNames(const Data: TBytes; NamesList: TStrings);
var
  Is64: Boolean;
  ShOff: Int64;
  ShEntSize, ShNum, I, NameOff: Integer;
  SecType, Link: Cardinal;
  SymOff, SymSize, SymEnt, StrOff, StrSize, P: Int64;
  Info: Byte;
  Shndx: Word;
  S: AnsiString;

  function U16(O: Int64): Word;
  begin
    if O + 2 > Length(Data) then
      exit(0);
    Result := PWord(@Data[O])^;
  end;
  function U32(O: Int64): Cardinal;
  begin
    if O + 4 > Length(Data) then
      exit(0);
    Result := PCardinal(@Data[O])^;
  end;
  function U64(O: Int64): Int64;
  begin
    if O + 8 > Length(Data) then
      exit(0);
    Result := PInt64(@Data[O])^;
  end;
  function Sec(J: Integer; F32, F64: Integer; Wide: Boolean): Int64;
  var
    B: Int64;
  begin
    B := ShOff + Int64(J) * ShEntSize;
    if Is64 then
    begin
      if Wide then
        Result := U64(B + F64)
      else
        Result := U32(B + F64);
    end
    else
      Result := U32(B + F32);
  end;

begin
  NamesList.Clear;
  if (Length(Data) < 52) or (Data[0] <> $7F) or (Data[1] <> Ord('E')) or
    (Data[2] <> Ord('L')) or (Data[3] <> Ord('F')) or (Data[5] <> 1) then
    exit;
  Is64 := Data[4] = 2;
  if Is64 then
  begin
    ShOff := U64($28);
    ShEntSize := U16($3A);
    ShNum := U16($3C);
  end
  else
  begin
    ShOff := U32($20);
    ShEntSize := U16($2E);
    ShNum := U16($30);
  end;
  if (ShOff <= 0) or (ShEntSize = 0) or
    (ShOff + Int64(ShNum) * ShEntSize > Length(Data)) then
    exit;
  for I := 0 to ShNum - 1 do
  begin
    SecType := U32(ShOff + Int64(I) * ShEntSize + 4);
    if SecType <> 11 then // SHT_DYNSYM
      continue;
    SymOff := Sec(I, $10, $18, True);
    SymSize := Sec(I, $14, $20, True);
    Link := U32(ShOff + Int64(I) * ShEntSize + IfThen(Is64, $28, $18));
    SymEnt := Sec(I, $24, $38, True);
    if (Link >= Cardinal(ShNum)) or (SymEnt <= 0) then
      exit;
    StrOff := Sec(Link, $10, $18, True);
    StrSize := Sec(Link, $14, $20, True);
    if (SymOff + SymSize > Length(Data)) or (StrOff + StrSize > Length(Data))
    then
      exit;
    P := SymOff;
    while P + SymEnt <= SymOff + SymSize do
    begin
      NameOff := U32(P);
      if Is64 then
      begin
        Info := Data[P + 4];
        Shndx := U16(P + 6);
      end
      else
      begin
        Info := Data[P + 12];
        Shndx := U16(P + 14);
      end;
      // defined (not SHN_UNDEF), a function, global or weak
      if (Shndx <> 0) and ((Info and $F) = 2) and ((Info shr 4) in [1, 2]) and
        (NameOff > 0) and (NameOff < StrSize) then
      begin
        S := PAnsiChar(@Data[StrOff + NameOff]);
        NamesList.Add(String(S));
      end;
      Inc(P, SymEnt);
    end;
    exit;
  end;
end;

procedure ImageExportedFunctionNames(const ImageName: string;
  NamesList: TStrings); overload;
var
  F: TFileStream;
  Data: TBytes;
begin
  NamesList.Clear;
  try
    F := TFileStream.Create(ImageName, fmOpenRead or fmShareDenyNone);
    try
      // a plugin is small; a huge file is not one (and is not read whole)
      if F.Size > 256 * 1024 * 1024 then
        exit;
      SetLength(Data, F.Size);
      if F.Size > 0 then
        F.ReadBuffer(Data[0], F.Size);
    finally
      F.Free;
    end;
  except
    exit;
  end;
  ElfExportedNames(Data, NamesList);
end;

procedure ImageExportedFunctionNames(const ImageName: TCustomMemoryStream;
  NamesList: TStrings); overload;
var
  Data: TBytes;
begin
  SetLength(Data, ImageName.Size);
  if ImageName.Size > 0 then
    Move(ImageName.Memory^, Data[0], ImageName.Size);
  ElfExportedNames(Data, NamesList);
end;
{$ENDIF}

var
  I, J, X: Integer;
  S: String;
  DLLList: TStringDynArray;
  FuncList: TStringList;
  RStream: TResourceStream;

initialization

FuncList := TStringList.Create;
FuncList.Clear;
// 0.9.9t: shared objects on Linux too (the same API; see
// contrib/plugin-sdk/ytool_plugin.h)
DLLList := TDirectory.GetFiles(ExpandPath(PluginsPath, True),
  {$IFDEF MSWINDOWS}'*.dll'{$ELSE}'*.so'{$ENDIF},
  TSearchOption.soTopDirectoryOnly);
for I := Low(DLLList) to High(DLLList) do
begin
  ImageExportedFunctionNames(DLLList[I], FuncList);
  if (FuncList.IndexOf('PrecompInit') >= 0) and
    (FuncList.IndexOf('PrecompCodec') >= 0) then
  begin
    X := Length(CodecDLL);
    SetLength(CodecDLL, Succ(X));
    CodecDLL[X].Lib := TLibImport.Create;
    CodecDLL[X].FileName := ExtractFileName(DLLList[I]);
    CodecDLL[X].Warned := False;
    CodecDLL[X].Lib.LoadLib(PChar(DLLList[I]));
    if CodecDLL[X].Lib.Loaded then
    begin
      CodecDLL[X].Init := CodecDLL[X].Lib.GetProcAddr('PrecompInit');
      Assert(@CodecDLL[X].Init <> nil);
      @CodecDLL[X].Free := CodecDLL[X].Lib.GetProcAddr('PrecompFree');
      @CodecDLL[X].Codec := CodecDLL[X].Lib.GetProcAddr('PrecompCodec');
      @CodecDLL[X].Scan1 := CodecDLL[X].Lib.GetProcAddr('PrecompScan1');
      @CodecDLL[X].Scan2 := CodecDLL[X].Lib.GetProcAddr('PrecompScan2');
      @CodecDLL[X].Process := CodecDLL[X].Lib.GetProcAddr('PrecompProcess');
      @CodecDLL[X].Restore := CodecDLL[X].Lib.GetProcAddr('PrecompRestore');
      J := 0;
      while Assigned(CodecDLL[X].Codec(J)) do
      begin
        S := String(CodecDLL[X].Codec(J));
        if SameText(ChangeFileExt(ExtractFileName(S), ''),
          ChangeFileExt(ExtractFileName(Utils.GetModuleName), '')) then
          FORCEDMETHOD := True;
        Insert(S, CodecDLL[X].Names, Length(CodecDLL[X].Names));
        Insert(S, Codec.Names, Length(Codec.Names));
        Inc(J);
      end;
      if J = 0 then
      begin
        Insert(ChangeFileExt(ExtractFileName(DLLList[I]), ''),
          CodecDLL[X].Names, Length(CodecDLL[X].Names));
        Insert(ChangeFileExt(ExtractFileName(DLLList[I]), ''), Codec.Names,
          Length(Codec.Names));
      end;
    end
    else
    begin
      // it exports the plugin API but does not load (wrong architecture, a
      // missing library it needs): said, not skipped silently
      WriteLine(Format('warning: plugin %s exports PrecompInit but does not ' +
        'load: skipped', [ExtractFileName(DLLList[I])]));
      CodecDLL[X].Lib.Free;
      SetLength(CodecDLL, X);
    end;
  end;
end;

Codec.Initialised := False;
Codec.Init := @DLLInit;
Codec.Free := @DLLFree;
Codec.Parse := @DLLParse;
Codec.Scan1 := @DLLScan1;
Codec.Scan2 := @DLLScan2;
Codec.Process := @DLLProcess;
Codec.Restore := @DLLRestore;

finalization

for I := High(CodecDLL) downto Low(CodecDLL) do
  CodecDLL[I].Lib.Free;

end.
