unit PMPADLL;

// 0.9.9v: PMPA (github.com/YadeWira/PMPA, MIT), the recompressor of MPEG
// audio (MP1, MP2, MP3, with their tags; JPEG covers through PJA and PNG ones
// through PPA, inside it), for -mpmpa: pmpa_compress / pmpa_decompress /
// pmpa_free (its pmpa.h). Each call runs on one thread here: ytool already
// runs streams in parallel, and the same input gives the same bytes with any
// number of threads. Formats frozen since 0.9.0: every later release reads
// what 0.9.0 writes.
// The full build carries its library inside (EmbeddedLib, resource YPMPA,
// contrib/build-embedded.sh), loaded the first time a stream needs it;
// ytool-plugins loads it from next to ytool (libpmpa.so, pmpa.dll).

interface

uses
  InitCode,
  Utils, LibImport,
  SysUtils{$IFNDEF YTOOL_PLUGINS}, EmbeddedLib{$ENDIF};

const
{$IFDEF MSWINDOWS}
  PMPA_LIB = 'pmpa.dll';
{$ELSE}
  PMPA_LIB = 'libpmpa.so';
{$ENDIF}
  PMPA_OK = 0;
  PMPA_E_NOT_TAKEN = 1;

var
  pmpa_compress: function(in_: Pointer; in_size: NativeUInt;
    out_: PPointer; out_size: PNativeUInt; threads: Integer): Integer cdecl;
  pmpa_decompress: function(in_: Pointer; in_size: NativeUInt; out_: PPointer;
    out_size: PNativeUInt; max_size: NativeUInt; threads: Integer)
    : Integer cdecl;
  pmpa_free: procedure(p: Pointer)cdecl;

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
  @pmpa_compress := L.GetProcAddr('pmpa_compress');
  @pmpa_decompress := L.GetProcAddr('pmpa_decompress');
  @pmpa_free := L.GetProcAddr('pmpa_free');
  Bound := Assigned(pmpa_compress) and Assigned(pmpa_decompress) and
    Assigned(pmpa_free);
end;

function Bind: Boolean;
begin
{$IFNDEF YTOOL_PLUGINS}
  // under a lock, so a thread that sees Bound sees the pointers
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
  Lib.LoadLib(ExpandPath(PluginsPath + PMPA_LIB, True));
  if Lib.Loaded then
    Take(Lib);
  DLLLoaded := Bound;
{$ELSE}
  E := TEmbeddedLib.Create('YPMPA');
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
