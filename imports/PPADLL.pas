unit PPADLL;

// 0.9.9s: PPA (github.com/YadeWira/PPA, MIT), the recompressor of the PNG
// family (PNG, APNG, MNG, JNG), for -mppa: ppa_compress_level /
// ppa_decompress / ppa_free (its ppa.h). Each call runs on one thread here:
// ytool already runs streams in parallel, and the same input gives the same
// bytes with any number of threads. Formats frozen since 0.9.0: every later
// release reads what 0.9.0 writes.
// The full build carries its library inside (EmbeddedLib, resource YPPA,
// contrib/build-embedded.sh), loaded the first time an image needs it;
// ytool-plugins loads it from next to ytool (libppa.so, ppa.dll).

interface

uses
  InitCode,
  Utils, LibImport,
  SysUtils{$IFNDEF YTOOL_PLUGINS}, EmbeddedLib{$ENDIF};

const
{$IFDEF MSWINDOWS}
  PPA_LIB = 'ppa.dll';
{$ELSE}
  PPA_LIB = 'libppa.so';
{$ENDIF}
  PPA_OK = 0;
  PPA_E_NOT_TAKEN = 1;
  PPA_LEVEL_DEFAULT = 3;

var
  ppa_compress_level: function(in_: Pointer; in_size: NativeUInt;
    out_: PPointer; out_size: PNativeUInt; threads, level: Integer)
    : Integer cdecl;
  ppa_decompress: function(in_: Pointer; in_size: NativeUInt; out_: PPointer;
    out_size: PNativeUInt; max_size: NativeUInt; threads: Integer)
    : Integer cdecl;
  ppa_free: procedure(p: Pointer)cdecl;

  // the library is there (in the full build: inside, not loaded yet)
  DLLLoaded: Boolean = False;

// loads the library inside the first time (safe from several threads); true
// when its calls can be made
function Bind: Boolean;

implementation

var
  Lib: TLibImport;
{$IFNDEF YTOOL_PLUGINS}
  E: TEmbeddedLib;
{$ENDIF}
  Bound: Boolean = False;
  BindLock: TRTLCriticalSection;

procedure Take(L: TLibImport);
begin
  @ppa_compress_level := L.GetProcAddr('ppa_compress_level');
  @ppa_decompress := L.GetProcAddr('ppa_decompress');
  @ppa_free := L.GetProcAddr('ppa_free');
  Bound := Assigned(ppa_compress_level) and Assigned(ppa_decompress) and
    Assigned(ppa_free);
end;

function Bind: Boolean;
begin
{$IFNDEF YTOOL_PLUGINS}
  // 0.9.9s: under a lock, so a thread that sees Bound sees the pointers
  // Take set (harmless on x86 before, not on a weaker memory order)
  if not Bound then
  begin
    EnterCriticalSection(BindLock);
    try
      if not Bound and E.Ensure then
        Take(E.Lib);
    finally
      LeaveCriticalSection(BindLock);
    end;
  end;
{$ENDIF}
  Result := Bound;
end;

procedure Init;
begin
  Lib := TLibImport.Create;
{$IFDEF YTOOL_PLUGINS}
  Lib.LoadLib(ExpandPath(PluginsPath + PPA_LIB, True));
  if Lib.Loaded then
    Take(Lib);
  DLLLoaded := Bound;
{$ELSE}
  E := TEmbeddedLib.Create('YPPA');
  DLLLoaded := E.Present;
{$ENDIF}
end;

initialization

InitCriticalSection(BindLock);
Init;

finalization

Lib.Free;
DoneCriticalSection(BindLock);
{$IFNDEF YTOOL_PLUGINS}
E.Free;
{$ENDIF}

end.
