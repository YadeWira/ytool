unit VolumeStream;

{ -chunk<size> (0.9.9g): ytool's output in parts of a fixed size, as
  zpaq-std's -chunk, named "<output>.001", ".002"... Put together (copy /b,
  cat) they are the very .ytp written without -chunk. decode takes the first
  part (or the name without .001) and reads them in order as one stream; a
  part missing between two present ones stops it with that part's name.

  TVolumeWriter only goes forward (ytool writes its output in order: it can
  also be stdout). TVolumeReader also seeks, as a file does. }

{$IFDEF FPC}
{$MODE DELPHI}
{$ENDIF}

interface

uses
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  SysUtils, Classes, Cleanup;

type
  TVolumeWriter = class(TStream)
  private
    FBase: String;
    FPartSize, FPos, FInPart: Int64;
    FPart: Integer;
    FFile: TFileStream;
    procedure NextPart;
  public
    constructor Create(const Base: String; PartSize: Int64);
    destructor Destroy; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    property Parts: Integer read FPart;
  end;

  TVolumeReader = class(TStream)
  private
    FFiles: array of TFileStream;
    FStarts: array of Int64;
    FSize, FPos: Int64;
    FCur: Integer;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(const Base: String);
    destructor Destroy; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

// "<base>.001", ".002"...
function VolumeName(const Base: String; Part: Integer): String;
// the base of a set of parts: "x.ytp.001" -> "x.ytp"; "x.ytp" when there is
// no x.ytp but there is x.ytp.001; '' when Name is not one of a set
function VolumeBase(const Name: String): String;
// Base's first part from From on, '' without any (there may be a gap)
function NextVolume(const Base: String; From: Integer): String;
// 0.9.9au: an error if one of Inputs ('' or '-': stdin) is a part of Base,
// whatever its name there (a link, another path). Writing the parts destroyed
// it. To be called before anything is written.
procedure RefuseOwnParts(const Inputs: array of String; const Base: String);
// the same for an output in one file
procedure RefuseOwnOutput(const Inputs: array of String; const Output: String);
// How many parts of Base an earlier ytool left: those from .001 on without a
// gap, if .001 starts as a .ytp does. 0: what has such a name is not ytool's.
function OlderVolumes(const Base: String): Integer;
// the number of Name as a part of Base, 0 if it is not one's name
function VolumeNumber(const Name, Base: String): Integer;

implementation

function VolumeName(const Base: String; Part: Integer): String;
begin
  Result := Base + '.' + Format('%.3d', [Part]);
end;

function VolumeBase(const Name: String): String;
begin
  Result := '';
  if SameText(ExtractFileExt(Name), '.001') and FileExists(Name) then
    Result := ChangeFileExt(Name, '')
  else if not FileExists(Name) and FileExists(VolumeName(Name, 1)) then
    Result := Name;
end;

function NextVolume(const Base: String; From: Integer): String;
var
  I: Integer;
begin
  for I := From to 999 do
    if FileExists(VolumeName(Base, I)) then
      exit(VolumeName(Base, I));
  Result := '';
end;

function OlderVolumes(const Base: String): Integer;
var
  H: THandle;
  Magic: array [0 .. 3] of AnsiChar;
  Ours: Boolean;
begin
  Result := 0;
  if not FileExists(VolumeName(Base, 1)) then
    exit;
  H := FileOpen(VolumeName(Base, 1), fmOpenRead or fmShareDenyNone);
  if H = THandle(-1) then
    exit;
  // YTOOL_PRECOMP and YTOOL_PRECOMP2
  Ours := (FileRead(H, Magic, SizeOf(Magic)) = SizeOf(Magic)) and
    (Magic[0] = 'X') and (Magic[1] = 'T') and (Magic[2] = 'P') and
    (Magic[3] in ['1', '2']);
  FileClose(H);
  if Ours then
    repeat
      Inc(Result);
    until (Result = 999) or not FileExists(VolumeName(Base, Result + 1));
end;

function VolumeNumber(const Name, Base: String): Integer;
var
  L: Integer;
begin
  Result := 0;
  L := Length(Name);
  // digits only: StrToInt also takes "x86"
  if (L > 4) and (Name[L - 3] = '.') and (Name[L - 2] in ['0' .. '9']) and
    (Name[L - 1] in ['0' .. '9']) and (Name[L] in ['0' .. '9']) and
    SameFileName(Copy(Name, 1, L - 4), Base) then
    Result := StrToInt(Copy(Name, L - 2, 3));
end;

type
  // what the system knows a file by
  TFileId = record
    Known: Boolean;
    Volume, Index: UInt64;
  end;

function FileIdOf(const Name: String): TFileId;
{$IFDEF UNIX}
var
  St: BaseUnix.stat;
begin
  if (Name = '') or (Name = '-') then
    Result.Known := FpFStat(StdInputHandle, St) = 0
  else
    Result.Known := FpStat(Name, St) = 0;
  // (writing to /dev/null or a terminal, also the input, loses nothing)
  Result.Known := Result.Known and FpS_ISREG(St.st_mode);
  Result.Volume := UInt64(St.st_dev);
  Result.Index := UInt64(St.st_ino);
{$ELSE}
var
  H: THandle;
  Info: TByHandleFileInformation;
  Std: Boolean;
begin
  Std := (Name = '') or (Name = '-');
  if Std then
    H := GetStdHandle(STD_INPUT_HANDLE)
  else
    H := FileOpen(Name, fmOpenRead or fmShareDenyNone);
  Result.Known := False;
  if H = THandle(-1) then
    exit;
  if GetFileInformationByHandle(H, Info) then
  begin
    Result.Volume := Info.dwVolumeSerialNumber;
    Result.Index := (UInt64(Info.nFileIndexHigh) shl 32) or Info.nFileIndexLow;
    // (some network drives say 0 for every file)
    Result.Known := Result.Index <> 0;
  end;
  if not Std then
    FileClose(H);
{$ENDIF}
end;

// by what the system says and, if it does not, by name
function SameFile(const IdA, IdB: TFileId; const A, B: String): Boolean;
begin
  Result := (IdA.Known and IdB.Known and (IdA.Volume = IdB.Volume) and
    (IdA.Index = IdB.Index)) or ((A <> '') and (A <> '-') and
    SameFileName(ExpandFileName(A), ExpandFileName(B)));
end;

procedure RefuseOwnOutput(const Inputs: array of String; const Output: String);
var
  I: Integer;
  Id: TFileId;
begin
  if (Output = '') or (Output = '-') or not FileExists(Output) then
    exit;
  Id := FileIdOf(Output);
{$IFDEF UNIX}
  if not Id.Known then
    exit;
{$ENDIF}
  for I := Low(Inputs) to High(Inputs) do
    if SameFile(FileIdOf(Inputs[I]), Id, Inputs[I], Output) then
      raise Exception.CreateFmt('the output %s is also the input %s, which ' +
        'would be lost: give another output name', [Output, Inputs[I]]);
end;

procedure RefuseOwnParts(const Inputs: array of String; const Base: String);
var
  I, J: Integer;
  Parts: array of String;
  Ids: array of TFileId;
  B: TFileId;
begin
  Parts := nil;
  for I := 1 to 999 do
    if FileExists(VolumeName(Base, I)) then
      Insert(VolumeName(Base, I), Parts, Length(Parts));
  if Parts = nil then
    exit;
  SetLength(Ids, Length(Parts));
  for I := 0 to High(Parts) do
    Ids[I] := FileIdOf(Parts[I]);
  for J := Low(Inputs) to High(Inputs) do
  begin
    B := FileIdOf(Inputs[J]);
    for I := 0 to High(Parts) do
      if SameFile(B, Ids[I], Inputs[J], Parts[I]) then
        raise Exception.CreateFmt('the input %s is also %s, a name -chunk ' +
          'gives to a part of the output: give another output name',
          [Inputs[J], Parts[I]]);
  end;
end;

{ TVolumeWriter }

constructor TVolumeWriter.Create(const Base: String; PartSize: Int64);
begin
  inherited Create;
  if PartSize < 1 then
    raise Exception.Create('-chunk: the size of a part must be at least 1 byte');
  FBase := Base;
  FPartSize := PartSize;
  FPart := 0;
  FPos := 0;
  // the first part even for an empty output: decode always finds .001
  NextPart;
end;

destructor TVolumeWriter.Destroy;
begin
  if Assigned(FFile) then
    CleanupSetHandle(ExpandFileName(VolumeName(FBase, FPart)), 0);
  FFile.Free;
  inherited Destroy;
end;

procedure TVolumeWriter.NextPart;
begin
  if Assigned(FFile) then
    // closed now: a cancel must not close that handle number again
    CleanupSetHandle(ExpandFileName(VolumeName(FBase, FPart)), 0);
  FreeAndNil(FFile);
  Inc(FPart);
  if FPart > 999 then
    raise Exception.Create('-chunk: more than 999 parts; choose a larger size');
  FFile := TFileStream.Create(VolumeName(FBase, FPart), fmCreate);
  // 0.9.9k: a cancel deletes the parts written so far
  CleanupAddOutput(ExpandFileName(VolumeName(FBase, FPart)));
  CleanupSetHandle(ExpandFileName(VolumeName(FBase, FPart)), FFile.Handle);
  FInPart := 0;
end;

function TVolumeWriter.Write(const Buffer; Count: Longint): Longint;
var
  P: PByte;
  N: Int64;
begin
  Result := 0;
  P := @Buffer;
  while Count > 0 do
  begin
    if FInPart >= FPartSize then
      NextPart;
    N := FPartSize - FInPart;
    if N > Count then
      N := Count;
    FFile.WriteBuffer(P^, N);
    Inc(P, N);
    Inc(FInPart, N);
    Inc(FPos, N);
    Inc(Result, N);
    Dec(Count, N);
  end;
end;

function TVolumeWriter.Read(var Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('-chunk output cannot be read back');
end;

function TVolumeWriter.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  // where it is, and nothing else: parts are written in order
  if ((Origin = soCurrent) and (Offset = 0)) or
    ((Origin = soBeginning) and (Offset = FPos)) then
    Result := FPos
  else
    raise EStreamError.Create('-chunk output is written in order only');
end;

{ TVolumeReader }

constructor TVolumeReader.Create(const Base: String);
var
  I, Last: Integer;
begin
  inherited Create;
  // the highest part present, then every one below it must be there
  Last := 0;
  for I := 1 to 999 do
    if FileExists(VolumeName(Base, I)) then
      Last := I;
  if Last = 0 then
    raise EFOpenError.CreateFmt('input not found: %s', [VolumeName(Base, 1)]);
  for I := 1 to Last do
    if not FileExists(VolumeName(Base, I)) then
      raise EFOpenError.CreateFmt('%s is missing (the parts go from .001 to .%.3d)',
        [VolumeName(Base, I), Last]);
  SetLength(FFiles, Last);
  SetLength(FStarts, Last);
  FSize := 0;
  for I := 0 to Last - 1 do
  begin
    FFiles[I] := TInputFile.Create(VolumeName(Base, I + 1), fmOpenRead or fmShareDenyNone);
    FStarts[I] := FSize;
    Inc(FSize, FFiles[I].Size);
  end;
  FPos := 0;
  FCur := 0;
end;

destructor TVolumeReader.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FFiles) do
    FFiles[I].Free;
  inherited Destroy;
end;

function TVolumeReader.GetSize: Int64;
begin
  Result := FSize;
end;

function TVolumeReader.Read(var Buffer; Count: Longint): Longint;
var
  P: PByte;
  N: Longint;
begin
  Result := 0;
  P := @Buffer;
  while (Count > 0) and (FCur <= High(FFiles)) do
  begin
    FFiles[FCur].Position := FPos - FStarts[FCur];
    N := FFiles[FCur].Read(P^, Count);
    if N <= 0 then
    begin
      // the end of this part, as it was when it was opened
      if ((FCur < High(FFiles)) and (FPos < FStarts[FCur + 1])) or
        ((FCur = High(FFiles)) and (FPos < FSize)) then
        raise EReadError.CreateFmt('%s got shorter while ytool read it',
          [FFiles[FCur].FileName]);
      Inc(FCur);
      continue;
    end;
    Inc(P, N);
    Inc(FPos, N);
    Inc(Result, N);
    Dec(Count, N);
  end;
end;

function TVolumeReader.Write(const Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('parts are read only');
end;

function TVolumeReader.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  // Position, which the progress thread asks for while another one reads
  if (Origin = soCurrent) and (Offset = 0) then
    exit(FPos);
  case Origin of
    soBeginning: FPos := Offset;
    soCurrent: Inc(FPos, Offset);
    soEnd: FPos := FSize + Offset;
  end;
  if FPos < 0 then
    FPos := 0;
  // the part that holds FPos
  FCur := 0;
  while (FCur < High(FFiles)) and (FPos >= FStarts[FCur + 1]) do
    Inc(FCur);
  Result := FPos;
end;

end.
