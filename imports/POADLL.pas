unit POADLL;

// 0.9.9r: POA (github.com/YadeWira/POA, MIT), the recompressor of Ogg
// Vorbis, for -mfsb: its two calls for Vorbis packets without Ogg
// (poa_vorbis_compress / poa_vorbis_decompress, pas/lib/poa.h), which take
// the sounds of FMOD's FSB5 banks. Each call runs in one thread (its check
// in a second one if asked, since POA 0.6.1) and keeps its own model (up to
// about 90 MB), so ytool's threads may call it at once.
// The full build carries POA 0.8.3's library inside (EmbeddedLib, resource
// YPOA, contrib/build-embedded.sh), loaded the first time a sound needs it;
// ytool-plugins loads it from next to ytool (libpoa.so, poa.dll).

interface

uses
  InitCode,
  Utils, LibImport,
  SysUtils{$IFNDEF YTOOL_PLUGINS}, EmbeddedLib{$ENDIF};

const
{$IFDEF MSWINDOWS}
  POA_LIB = 'poa.dll';
{$ELSE}
  POA_LIB = 'libpoa.so';
{$ENDIF}
  POA_OK = 0;
  POA_E_NOT_TAKEN = 1;

var
  poa_vorbis_compress: function(channels: Integer; rate, setup_crc32: Cardinal;
    setup: Pointer; setup_size: NativeUInt; block0, block1: Integer;
    packets: Pointer; sizes: PCardinal; count: NativeUInt; out_: PPointer;
    out_size: PNativeUInt; threads: Integer): Integer cdecl;
  poa_vorbis_decompress: function(in_: Pointer; in_size: NativeUInt;
    packets: PPointer; packets_size: PNativeUInt; sizes: PPointer;
    count: PNativeUInt; max_size: NativeUInt; threads: Integer): Integer cdecl;
  // a whole .flac file, for -mpoa (0.9.9y; POA 0.6.0)
  poa_compress: function(in_: Pointer; in_size: NativeUInt; out_: PPointer;
    out_size: PNativeUInt; threads: Integer): Integer cdecl;
  poa_decompress: function(in_: Pointer; in_size: NativeUInt; out_: PPointer;
    out_size: PNativeUInt; max_size: NativeUInt; threads: Integer)
    : Integer cdecl;
  // one IMA ADPCM sound of an FSB5 bank (mode 7), for -mfsb (0.9.9ao; POA
  // 0.8.0: nil in an older library, which only ytool-plugins can load)
  poa_ima_compress: function(channels: Integer; data: Pointer;
    size: NativeUInt; out_: PPointer; out_size: PNativeUInt; threads: Integer)
    : Integer cdecl;
  poa_ima_decompress: function(in_: Pointer; in_size: NativeUInt;
    data: PPointer; size: PNativeUInt; max_size: NativeUInt; threads: Integer)
    : Integer cdecl;
  poa_free: procedure(p: Pointer)cdecl;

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
  @poa_vorbis_compress := L.GetProcAddr('poa_vorbis_compress');
  @poa_vorbis_decompress := L.GetProcAddr('poa_vorbis_decompress');
  @poa_compress := L.GetProcAddr('poa_compress');
  @poa_decompress := L.GetProcAddr('poa_decompress');
  @poa_ima_compress := L.GetProcAddr('poa_ima_compress');
  @poa_ima_decompress := L.GetProcAddr('poa_ima_decompress');
  @poa_free := L.GetProcAddr('poa_free');
  Bound := Assigned(poa_vorbis_compress) and
    Assigned(poa_vorbis_decompress) and Assigned(poa_compress) and
    Assigned(poa_decompress) and Assigned(poa_free);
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
  Lib.LoadLib(ExpandPath(PluginsPath + POA_LIB, True));
  if Lib.Loaded then
    Take(Lib);
  DLLLoaded := Bound;
{$ELSE}
  E := TEmbeddedLib.Create('YPOA');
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
