unit EmbeddedLib;

// 0.9.9g: the C++ codec libraries (preflate, brunsli) carried inside ytool's
// full build, as resources (contrib/build-embedded.sh: the very library the
// -plugins packages ship, compressed with zstd), and loaded from memory the
// first time a stream needs them: Linux through a memfd (no file), Windows
// through a temporary file deleted at exit (LibImport). They are C++ with
// their own runtime, which does not link into an FPC program; this keeps
// one binary with the same library, so the same bytes.

interface

uses
  LibImport, SysUtils, Classes;

type
  TEmbeddedLib = class
  private
    FRes: String;
    FLock: TRTLCriticalSection;
    FTried, FOK: Boolean;
  public
    Lib: TLibImport;
    constructor Create(const ResName: String);
    destructor Destroy; override;
    // loads it once; true when it is loaded. Safe from several threads.
    function Ensure: Boolean;
    // whether this build carries it (without loading it)
    function Present: Boolean;
  end;

implementation

uses
  ZSTDDLL;

const
  // RT_RCDATA: in System on Linux, in Windows (the unit) on Windows
  YRT_RCDATA = PChar(10);

// contrib/build-embedded.sh <target> makes it (before the full build)
{$IFDEF LINUX}{$IFDEF CPUX86_64}{$R ../contrib/embedded/x86_64-linux/embedded.res}{$ENDIF}
{$IFDEF CPUI386}{$R ../contrib/embedded/i386-linux/embedded.res}{$ENDIF}{$ENDIF}
{$IFDEF WIN64}{$R ../contrib/embedded/x86_64-win64/embedded.res}{$ENDIF}
{$IFDEF WIN32}{$R ../contrib/embedded/i386-win32/embedded.res}{$ENDIF}

constructor TEmbeddedLib.Create(const ResName: String);
begin
  inherited Create;
  FRes := ResName;
  InitCriticalSection(FLock);
  Lib := TLibImport.Create;
end;

destructor TEmbeddedLib.Destroy;
begin
  Lib.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TEmbeddedLib.Present: Boolean;
begin
  Result := FindResource(HINSTANCE, PChar(FRes), YRT_RCDATA) <> 0;
end;

function TEmbeddedLib.Ensure: Boolean;
var
  H: TFPResourceHandle;
  G: TFPResourceHGLOBAL;
  P: Pointer;
  N: LongWord;
  Size: Int64;
  Buf: TBytes;
begin
  if FTried then
    exit(FOK);
  EnterCriticalSection(FLock);
  try
    if not FTried then
    begin
      FOK := False;
      try
        H := FindResource(HINSTANCE, PChar(FRes), YRT_RCDATA);
        if H <> 0 then
        begin
          N := SizeofResource(HINSTANCE, H);
          G := LoadResource(HINSTANCE, H);
          P := LockResource(G);
          Size := ZSTD_findDecompressedSize(P, N);
          if (P <> nil) and (Size > 0) and (Size < 1 shl 30) then
          begin
            SetLength(Buf, Size);
            if ZSTD_decompress(@Buf[0], Size, P, N) = Size then
            begin
              Lib.LoadLib(@Buf[0], Size);
              FOK := Lib.Loaded;
            end;
          end;
        end;
      except
        FOK := False;
      end;
      FTried := True;
    end;
    Result := FOK;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
