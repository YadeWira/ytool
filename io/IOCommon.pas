unit IOCommon;

interface

uses
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  Utils, Cleanup, DirUtils,
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  SysUtils, Classes, StrUtils, Types, Math, IOUtils,
  Generics.Defaults, Generics.Collections;

const
  YTOOL_IODEC = $314C5458;
  YTOOL_EXEC = $324C5458;
  YTOOL_MAPSUF1 = '-tmp';
  YTOOL_MAPSUF2 = '_mapped.io';
  YTOOL_MAPSUF3 = '.tmp';

type
  PEntryStruct1 = ^TEntryStruct1;

  TEntryStruct1 = packed record
    Filename: String[255];
    Position: Int64;
    Size: Integer;
  end;

  TEntryStructComparer = class(TComparer<TEntryStruct1>)
  public
    function Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TEntryStruct1): Integer; override;
  end;

  TPatchOp = (opNone, opDelete, opMissing, opDifferent);

  PEntryStruct2 = ^TEntryStruct2;

  TEntryStruct2 = packed record
    Op: TPatchOp;
    Filename: String[255];
    Size: Int64;
  end;

  // what a map lists for one big file
  TMapFile = record
    Name: String;
    Entries: TArray<TEntryStruct1>;
  end;

var
  EntryStructCmp: TEntryStructComparer;

// Map: [magic]([len][name][count][count x TEntryStruct1])...
// ReadMap: from after the magic to the end. Raises when it is damaged.
function ReadMap(Input: TStream): TArray<TMapFile>;
// Before a long search: raises when Path cannot be what Cmd writes (a folder,
// one of the files it reads, a file that is there and has another magic).
procedure CheckMapPath(const Cmd, Path: String; const Reads: array of String;
  Magic: Integer);
// Adds Data to the file, or makes it with Magic at its start. On an error the
// file is left as it was.
procedure AppendToMap(const Path: String; Magic: Integer; Data: TMemoryStream);
// what the map at Path has, if it is there
function LoadMap(const Cmd, Path: String): TArray<TMapFile>;
// Adds to the map what it does not have yet, and says it.
procedure WriteMap(const Cmd, Path: String; const Files: TArray<TMapFile>);
function NewEntry(const Name: String; Position: Int64;
  Size: Integer): TEntryStruct1;
function IsCompared(const Entry: TEntryStruct1): Boolean;
function IsDoubtful(const Entry: TEntryStruct1): Boolean;
// a name from a map, under Dir and not out of it
function MapPath(const Dir, Name: String): String;
// the folder the names in a map are relative to
function BaseDirOf(const Path: String): String;
function RelName(const Path, BaseDir: String): String;

const
  SMapCut = 'the map is damaged or cut short';

implementation

function TEntryStructComparer.Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TEntryStruct1)
  : Integer;
begin
  Result := Integer(CompareValue(Left.Position, Right.Position));
end;

const
  // In the last bytes of Filename, after a name of up to 251 characters, where
  // older versions wrote zeros and do not look: this entry was compared with
  // the file to its last byte. Until 0.9.9at only its first -c bytes were.
  ComparedMark: array [0 .. 3] of AnsiChar = 'cmp1';
  ComparedAt = 252;

function NewEntry(const Name: String; Position: Int64;
  Size: Integer): TEntryStruct1;
begin
  // The unused tail of Filename (String[255]) was written as it was on the
  // stack, so identical runs wrote different files. xtool 0.9.9 does the same;
  // zeroed here so the output is reproducible.
  FillChar(Result, SizeOf(Result), 0);
  Result.Filename := Name;
  Result.Position := Position;
  Result.Size := Size;
  if Length(Result.Filename) < ComparedAt then
    Move(ComparedMark, (PByte(@Result.Filename) + ComparedAt)^,
      SizeOf(ComparedMark));
end;

function IsCompared(const Entry: TEntryStruct1): Boolean;
begin
  Result := (Length(Entry.Filename) < ComparedAt) and
    CompareMem(PByte(@Entry.Filename) + ComparedAt, @ComparedMark,
    SizeOf(ComparedMark));
end;

// Until 0.9.9at only the first -c bytes of a file (16 MB, or 4 at least) were
// compared before it was put in the map
function IsDoubtful(const Entry: TEntryStruct1): Boolean;
begin
  Result := (Entry.Size >= 4 * 1024 * 1024) and not IsCompared(Entry);
end;

function MapPath(const Dir, Name: String): String;
begin
  try
    Result := Dir + SafeRelativeName(Name);
  except
    on E: EWriteError do
      raise Exception.CreateFmt('the map names a file that cannot be used, ' +
        '"%s": it is not a name inside the folder', [Name]);
  end;
end;

function BaseDirOf(const Path: String): String;
begin
  if DirectoryExists(Path) then
    Result := IncludeTrailingPathDelimiter(TPath.GetFullPath(Path))
  else
    Result := ExtractFilePath(TPath.GetFullPath(Path));
end;

function RelName(const Path, BaseDir: String): String;
begin
  if StartsText(BaseDir, Path) then
    Result := Copy(Path, Length(BaseDir) + 1, MaxInt)
  else
    Result := Path;
end;

function ReadMap(Input: TStream): TArray<TMapFile>;
var
  Map: TMemoryStream;
  Buf: array [0 .. 65535] of Byte;
  LBytes: TBytes;
  I, N: Integer;

  procedure Need(Count: Int64);
  begin
    if (Count < 0) or (Count > Map.Size - Map.Position) then
      raise Exception.Create(SMapCut);
  end;

begin
  SetLength(Result, 0);
  // the whole map in memory (it is small; the input may be a pipe)
  Map := TMemoryStream.Create;
  try
    repeat
      N := Input.Read(Buf, SizeOf(Buf));
      if N > 0 then
        Map.WriteBuffer(Buf, N);
    until N <= 0;
    Map.Position := 0;
    while (Map.Position < Map.Size) or (Length(Result) = 0) do
    begin
      Need(N.Size);
      Map.ReadBuffer(N, N.Size);
      Need(N);
      if N = 0 then
        Need(-1);
      SetLength(LBytes, N);
      Map.ReadBuffer(LBytes[0], N);
      SetLength(Result, Length(Result) + 1);
      with Result[High(Result)] do
      begin
        Name := StringOf(LBytes);
        Need(N.Size);
        Map.ReadBuffer(N, N.Size);
        Need(Int64(N) * SizeOf(TEntryStruct1));
        SetLength(Entries, N);
        if N > 0 then
          Map.ReadBuffer(Entries[0], N * SizeOf(TEntryStruct1));
        for I := 0 to High(Entries) do
          if (Entries[I].Position < 0) or (Entries[I].Size < 0) then
            Need(-1);
      end;
    end;
  finally
    Map.Free;
  end;
end;

procedure CheckMapPath(const Cmd, Path: String; const Reads: array of String;
  Magic: Integer);
var
  I, M: Integer;
  F: TFileStream;
  D: String;
begin
  if Path = '' then
    exit;
  if DirectoryExists(Path) then
    raise Exception.CreateFmt('%s: %s is a folder: give a file name to write',
      [Cmd, Path]);
  if FileExists(Path) then
    for I := Low(Reads) to High(Reads) do
      if SameFolder(Path, Reads[I]) then   // (it compares files too)
        raise Exception.CreateFmt('%s: %s is one of the files to read: give ' +
          'another name for what %0:s writes', [Cmd, Path]);
  // (a device or a pipe has no size)
  if FileExists(Path) and (FileSize(Path) > 0) then
  begin
    M := 0;
    F := TInputFile.Create(Path, fmShareDenyNone);
    try
      if F.Size >= M.Size then
        F.ReadBuffer(M, M.Size);
    finally
      F.Free;
    end;
    if M <> Magic then
      raise Exception.CreateFmt('%s: %s is there and was not made by ytool ' +
        '%0:s: it was not touched, give another name', [Cmd, Path]);
  end
  else
  begin
    D := ExtractFilePath(TPath.GetFullPath(Path));
    if not DirectoryExists(D) then
      raise Exception.CreateFmt('%s: cannot write %s: there is no folder %s',
        [Cmd, Path, D]);
  end;
end;

procedure AppendToMap(const Path: String; Magic: Integer; Data: TMemoryStream);
var
  F: TFileStream;
  Old: Int64;
  WasThere, Ok: Boolean;
begin
  WasThere := FileExists(Path);
  Old := 0;
  if WasThere then
    Old := FileSize(Path);
  if Old > 0 then
    F := TFileStream.Create(Path, fmOpenReadWrite or fmShareDenyNone)
  else
    F := CreateOutputFile(Path);
  Ok := False;
  try
    if Old > 0 then
      F.Position := Old
    else
      F.WriteBuffer(Magic, Magic.Size);
    F.WriteBuffer(Data.Memory^, Data.Size);
    // on the disk before the big file is changed: some disks say they are
    // full only now. (A device or some network folders cannot do this.)
    if not FileFlush(F.Handle) then
{$IFDEF UNIX}
      if (fpgeterrno = ESysEIO) or (fpgeterrno = ESysENOSPC) or
        (fpgeterrno = ESysEDQUOT) then
{$ELSE}
      if (GetLastOSError <> ERROR_INVALID_FUNCTION) and
        (GetLastOSError <> ERROR_INVALID_HANDLE) and
        (GetLastOSError <> ERROR_NOT_SUPPORTED) and
        (GetLastOSError <> ERROR_INVALID_PARAMETER) then
{$ENDIF}
        raise EWriteError.CreateFmt('cannot write %s: %s',
          [Path, SysErrorMessage(GetLastOSError)]);
    Ok := True;
  finally
    if not Ok and (Old > 0) then
      F.Size := Old;
    F.Free;
    if not Ok and not WasThere then
      DeleteFile(Path);
  end;
end;

function LoadMap(const Cmd, Path: String): TArray<TMapFile>;
var
  F: TFileStream;
begin
  SetLength(Result, 0);
  if not FileExists(Path) or (FileSize(Path) <= 0) then
    exit;
  F := TInputFile.Create(Path, fmShareDenyNone);
  try
    F.Position := SizeOf(Integer);
    try
      Result := ReadMap(F);
    except
      on E: Exception do
        raise Exception.CreateFmt('%s: %s: %s', [Cmd, Path, E.Message]);
    end;
  finally
    F.Free;
  end;
end;

procedure WriteMap(const Cmd, Path: String; const Files: TArray<TMapFile>);
var
  Had: TStringList;
  Old: TArray<TMapFile>;
  Data: TMemoryStream;
  LBytes: TBytes;
  New: TArray<TEntryStruct1>;
  I, J, N, Added, Total: Integer;

  function Key(const Big: String; const E: TEntryStruct1): String;
  begin
    Result := Big + '|' + E.Filename + '|' + IntToStr(E.Position) + '|' +
      IntToStr(E.Size);
    // one that only an older version saw does not stand for a compared one:
    // decode would go on warning
    if IsDoubtful(E) then
      Result := Result + '|?';
  end;

begin
  Had := TStringList.Create;
  Data := TMemoryStream.Create;
  try
    Old := LoadMap(Cmd, Path);
    for I := 0 to High(Old) do
      for J := 0 to High(Old[I].Entries) do
        Had.Add(Key(Old[I].Name, Old[I].Entries[J]));
    Had.CaseSensitive := True;
    Had.Sorted := True;
    Added := 0;
    Total := 0;
    for I := 0 to High(Files) do
    begin
      SetLength(New, Length(Files[I].Entries));
      N := 0;
      for J := 0 to High(Files[I].Entries) do
        if Had.IndexOf(Key(Files[I].Name, Files[I].Entries[J])) < 0 then
        begin
          New[N] := Files[I].Entries[J];
          Inc(N);
        end;
      Inc(Total, Length(Files[I].Entries));
      Inc(Added, N);
      if N = 0 then
        continue;
      LBytes := BytesOf(Files[I].Name);
      J := Length(LBytes);
      Data.WriteBuffer(J, J.Size);
      Data.WriteBuffer(LBytes[0], J);
      Data.WriteBuffer(N, N.Size);
      Data.WriteBuffer(New[0], N * SizeOf(TEntryStruct1));
    end;
    if Added > 0 then
      AppendToMap(Path, YTOOL_IODEC, Data);
    if Had.Count = 0 then
      WriteLine(Format('%s: map written: %s (%d entries)', [Cmd, Path, Added]))
    else
      WriteLine(Format('%s: added to the map %s: %d entries (it had %d, %d of ' +
        'these among them)', [Cmd, Path, Added, Had.Count, Total - Added]));
  finally
    Data.Free;
    Had.Free;
  end;
end;

initialization

EntryStructCmp := TEntryStructComparer.Create;

end.
