unit POADLL;

// 0.9.9r: POA (github.com/YadeWira/POA, MIT), the recompressor of Ogg
// Vorbis, for -mfsb: its two calls for Vorbis packets without Ogg
// (poa_vorbis_compress / poa_vorbis_decompress, pas/lib/poa.h), which take
// the sounds of FMOD's FSB5 banks. Loaded from next to ytool (libpoa.so,
// poa.dll); each call runs in one thread and keeps its own model (about
// 90 MB), so ytool's threads may call it at once.

interface

uses
  InitCode,
  Utils, LibImport,
  SysUtils;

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
  poa_free: procedure(p: Pointer)cdecl;

  DLLLoaded: Boolean = False;

implementation

var
  Lib: TLibImport;

procedure Init;
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(PluginsPath + POA_LIB, True));
  if Lib.Loaded then
  begin
    @poa_vorbis_compress := Lib.GetProcAddr('poa_vorbis_compress');
    @poa_vorbis_decompress := Lib.GetProcAddr('poa_vorbis_decompress');
    @poa_free := Lib.GetProcAddr('poa_free');
    DLLLoaded := Assigned(poa_vorbis_compress) and
      Assigned(poa_vorbis_decompress) and Assigned(poa_free);
  end;
end;

initialization

Init;

finalization

Lib.Free;

end.
