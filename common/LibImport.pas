unit LibImport;

interface

uses
  dynlibs,
{$IFDEF LINUX}
  BaseUnix, syscall,
{$ENDIF}
{$IFDEF MSWINDOWS}
  Windows, Character,
{$ENDIF}
  Cleanup, SysUtils, Classes;

type
  TLibImport = class
  private
    FIsMemoryLib: Boolean;
    FDLLLoaded: Boolean;
    FImageFileName: String;
    FTempFile: String;
    FDLLStream: TMemoryStream;
    FDLLHandle: TLibHandle;
    FImagePtr: Pointer;
    FImageSize: NativeInt;
    procedure LoadFromTemp;
{$IFDEF MSWINDOWS}
    procedure LetGo;
{$ENDIF}
  public
    constructor Create;
    destructor Destroy; override;
    procedure LoadLib(ALibrary: String); overload;
    procedure LoadLib(AMemory: Pointer; ASize: NativeInt); overload;
    procedure LoadLib(AStream: TStream; ASize: NativeInt); overload;
    procedure UnloadLib;
    function GetProcAddr(AProcName: PAnsiChar): Pointer;
    property Loaded: Boolean read FDLLLoaded;
    property IsMemory: Boolean read FIsMemoryLib;
    property ImageFileName: String read FImageFileName;
    property ImagePtr: Pointer read FImagePtr;
    property ImageSize: NativeInt read FImageSize;
  end;

procedure InjectLib(Source, Dest: String);

implementation

constructor TLibImport.Create;
begin
  inherited Create;
  FIsMemoryLib := False;
  FDLLLoaded := False;
  FDLLHandle := NilHandle;
  FDLLStream := nil;
  FImageFileName := '';
  FTempFile := '';
  FImagePtr := nil;
  FImageSize := 0;
end;

destructor TLibImport.Destroy;
begin
  UnloadLib;
  inherited Destroy;
end;

{ Carga una libreria nativa desde disco. dynlibs resuelve .dll en Windows y
  .so en Linux/Unix de forma transparente. }
procedure TLibImport.LoadLib(ALibrary: String);
begin
  UnloadLib;
  FIsMemoryLib := False;
  FDLLHandle := dynlibs.LoadLibrary(ALibrary);
  FDLLLoaded := FDLLHandle <> NilHandle;
  FImageFileName := ALibrary;
  FImagePtr := nil;
  FImageSize := 0;
end;

{$IFDEF LINUX}
// 0.9.9g: on Linux a library loaded from memory (the ones built into ytool's
// full build, EmbeddedLib) goes through an anonymous memory file, no file on
// disk: memfd_create by its syscall number (glibc has the wrapper only since
// 2.27), dlopen of /proc/self/fd/<n>. False when the kernel lacks it (< 3.17).
function LoadFromMemfd(Data: Pointer; Size: NativeInt; out H: TLibHandle): Boolean;
const
{$IFDEF CPUX86_64}
  SYS_MEMFD_CREATE = 319;
{$ELSE}
  SYS_MEMFD_CREATE = 356;
{$ENDIF}
  ANAME: PAnsiChar = 'ytool-lib';
var
  fd: TSysResult;
  done, w: NativeInt;
begin
  Result := False;
  H := NilHandle;
  fd := Do_SysCall(SYS_MEMFD_CREATE, TSysParam(ANAME), 0);
  if fd < 0 then
    exit;
  done := 0;
  while done < Size do
  begin
    w := fpWrite(cint(fd), PByte(Data)[done], Size - done);
    if w <= 0 then
      break;
    Inc(done, w);
  end;
  if done = Size then
    H := dynlibs.LoadLibrary('/proc/self/fd/' + IntToStr(fd));
  // The descriptor of a loaded library stays open for the life of the
  // process. Closed, the next library got the same number, so the same path
  // /proc/self/fd/<n>, and dlopen, which matches a library already loaded by
  // its path, returned the first one: with -zsp (zpaq-std loaded first)
  // preflate got zpaq-std's handle, found no preflate_decode, and did
  // nothing (0 of 124 streams on a zip; 0.9.9g to 0.9.9i, full build).
  if H = NilHandle then
    fpClose(cint(fd));
  Result := H <> NilHandle;
end;
{$ENDIF}

{ Carga desde memoria: escribe la imagen a un archivo temporal y la carga desde
  ahi (multiplataforma, en lugar del antiguo MemoryModule de Windows); en Linux,
  antes, desde un memfd (sin archivo). }
procedure TLibImport.LoadFromTemp;
begin
{$IFDEF LINUX}
  if LoadFromMemfd(FDLLStream.Memory, FDLLStream.Size, FDLLHandle) then
  begin
    FDLLLoaded := True;
    FImagePtr := FDLLStream.Memory;
    FImageSize := FDLLStream.Size;
    exit;
  end;
{$ENDIF}
  // 0.9.9k: named as ytool's other temporary files, with the process ID: a
  // library still loaded cannot be deleted on Windows when a run is killed,
  // and the next run deletes it (Cleanup). A cancel unmaps it (LetGo).
  FTempFile := IncludeTrailingPathDelimiter(GetTempDir) + 'ytool_' +
    IntToStr(GetProcessID) + '_' + IntToHex(Random($7FFFFFFF), 8) + '-lib.tmp';
{$IFDEF MSWINDOWS}
  CleanupAddTemp(FTempFile);
{$ENDIF}
  FDLLStream.SaveToFile(FTempFile);
  FDLLHandle := dynlibs.LoadLibrary(FTempFile);
  FDLLLoaded := FDLLHandle <> NilHandle;
{$IFDEF MSWINDOWS}
  if FDLLLoaded then
    CleanupSetCloser(FTempFile, LetGo);
{$ENDIF}
  FImagePtr := FDLLStream.Memory;
  FImageSize := FDLLStream.Size;
end;

{$IFDEF MSWINDOWS}
function NtUnmapViewOfSection(Process: THandle; Base: Pointer): LONG; stdcall;
  external 'ntdll.dll';

// for a cancel (0.9.9ag): with the library's image unmapped its file can be
// deleted. Not FreeLibrary: the other threads are stopped, and one of them may
// hold the loader's lock. Nothing runs in the library after this.
procedure TLibImport.LetGo;
begin
  NtUnmapViewOfSection(GetCurrentProcess, Pointer(FDLLHandle));
end;
{$ENDIF}

procedure TLibImport.LoadLib(AMemory: Pointer; ASize: NativeInt);
begin
  UnloadLib;
  FIsMemoryLib := True;
  FDLLStream := TMemoryStream.Create;
  FDLLStream.WriteBuffer(AMemory^, ASize);
  FImageFileName := '';
  LoadFromTemp;
end;

procedure TLibImport.LoadLib(AStream: TStream; ASize: NativeInt);
begin
  UnloadLib;
  FIsMemoryLib := True;
  FDLLStream := TMemoryStream.Create;
  FDLLStream.CopyFrom(AStream, ASize);
  FImageFileName := '';
  LoadFromTemp;
end;

procedure TLibImport.UnloadLib;
begin
  if FDLLLoaded then
    UnloadLibrary(FDLLHandle);
  FDLLLoaded := False;
  FDLLHandle := NilHandle;
  if Assigned(FDLLStream) then
    FreeAndNil(FDLLStream);
  if FTempFile <> '' then
  begin
{$IFDEF MSWINDOWS}
    CleanupSetCloser(FTempFile, nil);
{$ENDIF}
    DeleteFile(FTempFile);
{$IFDEF MSWINDOWS}
    CleanupRemove(FTempFile);
{$ENDIF}
    FTempFile := '';
  end;
  FImagePtr := nil;
  FImageSize := 0;
end;

function TLibImport.GetProcAddr(AProcName: PAnsiChar): Pointer;
begin
  if not FDLLLoaded then
    Result := nil
  else
    Result := GetProcedureAddress(FDLLHandle, String(AProcName));
end;

{$IFDEF MSWINDOWS}
function FileToResourceName(FileName: String): String;
var
  I: Integer;
begin
  Result := UpperCase(ExtractFileName(FileName));
  for I := 1 to Length(Result) do
    if not (Result[I] in ['A' .. 'Z', '0' .. '9']) then
      Result[I] := '_';
end;

procedure UpdateFileResource(Source, Dest, ResName: string);
var
  Stream: TFileStream;
  hDestRes: THandle;
  lpData: Pointer;
  cbData: DWORD;
begin
  Stream := TFileStream.Create(Source, fmOpenRead or fmShareDenyNone);
  try
    Stream.Seek(0, soFromBeginning);
    cbData := Stream.Size;
    if cbData > 0 then
    begin
      GetMem(lpData, cbData);
      try
        Stream.ReadBuffer(lpData^, cbData);
        hDestRes := BeginUpdateResource(PChar(Dest), False);
        if hDestRes <> 0 then
          if UpdateResource(hDestRes, RT_RCDATA, PChar(ResName), 0, lpData,
            cbData) then
          begin
            if not EndUpdateResource(hDestRes, False) then
              RaiseLastOSError;
          end
          else
            RaiseLastOSError
        else
          RaiseLastOSError;
      finally
        FreeMem(lpData);
      end;
    end;
  finally
    Stream.Free;
  end;
end;

procedure InjectLib(Source, Dest: String);
var
  LResName: String;
begin
  if not FileExists(Source) then
    raise Exception.Create('Specified file not found');
  LResName := FileToResourceName(Source);
  UpdateFileResource(Source, Dest, LResName);
end;
{$ELSE}
procedure InjectLib(Source, Dest: String);
begin
  raise Exception.Create('InjectLib: resource embedding not supported on this platform');
end;
{$ENDIF}

end.
