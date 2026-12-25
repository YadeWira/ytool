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
// the number of Base's last part, 0 without any
function LastVolume(const Base: String): Integer;
// removes Base's parts from First on (a failed run's, or a longer old set's)
procedure DropVolumes(const Base: String; First: Integer = 1);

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

function LastVolume(const Base: String): Integer;
begin
  Result := 0;
  while FileExists(VolumeName(Base, Result + 1)) do
    Inc(Result);
end;

procedure DropVolumes(const Base: String; First: Integer);
var
  I: Integer;
begin
  I := First;
  while FileExists(VolumeName(Base, I)) do
  begin
    DeleteFile(VolumeName(Base, I));
    Inc(I);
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
  // parts of an older, longer set with the same name would be read after
  // these ones
  DropVolumes(FBase, FPart + 1);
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
