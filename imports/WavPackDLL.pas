unit WavPackDLL;

// Binding for libwavpack 5.x for ytool's WavPack codec (mirrors FLACDLL).
// API validated via a C probe: encode (OpenFileOutput+SetConfiguration64+PackInit+
// PackSamples+FlushSamples) and decode (OpenFileInputEx64+UnpackSamples) in memory
// with callbacks; bit-exact PCM round-trip. libwavpack.so.1 (system) on Unix.

interface

uses
  InitCode,
  Utils, LibImport,
{$IFDEF MSWINDOWS}
  Windows, WinCrtImports,
{$ENDIF}
  SysUtils;

{$PACKRECORDS C}

type
  PWavpackConfig = ^TWavpackConfig;

  TWavpackConfig = record
    bitrate, shaping_weight: Single;
    bits_per_sample, bytes_per_sample: Integer;
    qmode, flags, xmode, num_channels, float_norm_exp: Integer;
    block_samples, extra_flags, sample_rate, channel_mask: Integer;
    md5_checksum: array [0 .. 15] of Byte;
    md5_read: Byte;
    num_tag_strings: Integer;
    tag_strings: Pointer;
  end;

  PWavpackStreamReader64 = ^TWavpackStreamReader64;

  TWavpackStreamReader64 = record
    read_bytes: function(id, data: Pointer; bcount: Integer): Integer cdecl;
    write_bytes: function(id, data: Pointer; bcount: Integer): Integer cdecl;
    get_pos: function(id: Pointer): Int64 cdecl;
    set_pos_abs: function(id: Pointer; pos: Int64): Integer cdecl;
    set_pos_rel: function(id: Pointer; delta: Int64; mode: Integer): Integer cdecl;
    push_back_byte: function(id: Pointer; c: Integer): Integer cdecl;
    get_length: function(id: Pointer): Int64 cdecl;
    can_seek: function(id: Pointer): Integer cdecl;
    truncate_here: function(id: Pointer): Integer cdecl;
    close: function(id: Pointer): Integer cdecl;
  end;

  TWavpackBlockOutput = function(id, data: Pointer; bcount: Integer)
    : Integer cdecl;

{$PACKRECORDS DEFAULT}

var
  WavpackOpenFileOutput: function(blockout: TWavpackBlockOutput;
    wv_id, wvc_id: Pointer): Pointer cdecl;
  WavpackSetConfiguration64: function(wpc: Pointer; config: PWavpackConfig;
    total_samples: Int64; chan_ids: PByte): Integer cdecl;
  WavpackPackInit: function(wpc: Pointer): Integer cdecl;
  WavpackPackSamples: function(wpc: Pointer; sample_buffer: PInteger;
    sample_count: Cardinal): Integer cdecl;
  WavpackFlushSamples: function(wpc: Pointer): Integer cdecl;
  WavpackOpenFileInputEx64: function(reader: PWavpackStreamReader64;
    wv_id, wvc_id: Pointer; error: PAnsiChar; flags, norm_offset: Integer)
    : Pointer cdecl;
  WavpackUnpackSamples: function(wpc: Pointer; buffer: PInteger;
    samples: Cardinal): Cardinal cdecl;
  WavpackGetNumChannels: function(wpc: Pointer): Integer cdecl;
  WavpackGetBitsPerSample: function(wpc: Pointer): Integer cdecl;
  WavpackGetBytesPerSample: function(wpc: Pointer): Integer cdecl;
  WavpackCloseFile: function(wpc: Pointer): Pointer cdecl;

  DLLLoaded: Boolean = False;

implementation

var
  Lib: TLibImport;

procedure Init;
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(PluginsPath + 'wavpackdll.dll', True));
{$IFDEF UNIX}
  if not Lib.Loaded then
    Lib.LoadLib(ExpandPath(PluginsPath + 'libwavpack.so', True));   // 0.9.9f: shipped, pinned
  if not Lib.Loaded then
    Lib.LoadLib('libwavpack.so.1');
{$ENDIF}
  if Lib.Loaded then
  begin
    @WavpackOpenFileOutput := Lib.GetProcAddr('WavpackOpenFileOutput');
    @WavpackSetConfiguration64 := Lib.GetProcAddr('WavpackSetConfiguration64');
    @WavpackPackInit := Lib.GetProcAddr('WavpackPackInit');
    @WavpackPackSamples := Lib.GetProcAddr('WavpackPackSamples');
    @WavpackFlushSamples := Lib.GetProcAddr('WavpackFlushSamples');
    @WavpackOpenFileInputEx64 := Lib.GetProcAddr('WavpackOpenFileInputEx64');
    @WavpackUnpackSamples := Lib.GetProcAddr('WavpackUnpackSamples');
    @WavpackGetNumChannels := Lib.GetProcAddr('WavpackGetNumChannels');
    @WavpackGetBitsPerSample := Lib.GetProcAddr('WavpackGetBitsPerSample');
    @WavpackGetBytesPerSample := Lib.GetProcAddr('WavpackGetBytesPerSample');
    @WavpackCloseFile := Lib.GetProcAddr('WavpackCloseFile');
    DLLLoaded := Assigned(WavpackOpenFileOutput) and
      Assigned(WavpackOpenFileInputEx64) and Assigned(WavpackPackSamples) and
      Assigned(WavpackUnpackSamples);
  end;
end;

{$IFNDEF YTOOL_PLUGINS}
// 0.9.9g: WavPack built in (contrib/pin-repo.sh build_wavpack -> StaticLibs/wavpack*),
// from the pin and the cmake options of the library shipped until then, every
// symbol prefixed ywv_. The plugin build (-dYTOOL_PLUGINS, the *-plugins
// packages) still loads the library. Its encoder rounds with libm: on Linux
// the system's, as the shipped .so did; on Windows msvcrt's, as the DLL did
// (WinThreadImports, WinLibcShim). Untyped externals: only addresses taken.
{$IFDEF LINUX}
{$LINKLIB m}
{$IFDEF CPUX86_64}
{$L wavpack.linux.x64.o}
{$ENDIF}
{$IFDEF CPUI386}
{$L wavpack.linux.x86.o}
{$ENDIF}
{$ENDIF}
{$IFDEF WIN64}
{$I ../contrib/StaticLibs/wavpack.win64.x64.inc}
{$ENDIF}
{$IFDEF WIN32}
{$I ../contrib/StaticLibs/wavpack.win32.x86.inc}
{$ENDIF}
procedure b_WavpackOpenFileOutput; cdecl; external name 'ywv_WavpackOpenFileOutput';
procedure b_WavpackSetConfiguration64; cdecl; external name 'ywv_WavpackSetConfiguration64';
procedure b_WavpackPackInit; cdecl; external name 'ywv_WavpackPackInit';
procedure b_WavpackPackSamples; cdecl; external name 'ywv_WavpackPackSamples';
procedure b_WavpackFlushSamples; cdecl; external name 'ywv_WavpackFlushSamples';
procedure b_WavpackOpenFileInputEx64; cdecl; external name 'ywv_WavpackOpenFileInputEx64';
procedure b_WavpackUnpackSamples; cdecl; external name 'ywv_WavpackUnpackSamples';
procedure b_WavpackGetNumChannels; cdecl; external name 'ywv_WavpackGetNumChannels';
procedure b_WavpackGetBitsPerSample; cdecl; external name 'ywv_WavpackGetBitsPerSample';
procedure b_WavpackGetBytesPerSample; cdecl; external name 'ywv_WavpackGetBytesPerSample';
procedure b_WavpackCloseFile; cdecl; external name 'ywv_WavpackCloseFile';

procedure InitBuiltin;
begin
  @WavpackOpenFileOutput := @b_WavpackOpenFileOutput;
  @WavpackSetConfiguration64 := @b_WavpackSetConfiguration64;
  @WavpackPackInit := @b_WavpackPackInit;
  @WavpackPackSamples := @b_WavpackPackSamples;
  @WavpackFlushSamples := @b_WavpackFlushSamples;
  @WavpackOpenFileInputEx64 := @b_WavpackOpenFileInputEx64;
  @WavpackUnpackSamples := @b_WavpackUnpackSamples;
  @WavpackGetNumChannels := @b_WavpackGetNumChannels;
  @WavpackGetBitsPerSample := @b_WavpackGetBitsPerSample;
  @WavpackGetBytesPerSample := @b_WavpackGetBytesPerSample;
  @WavpackCloseFile := @b_WavpackCloseFile;
  DLLLoaded := True;
end;
{$ENDIF}

procedure Deinit;
begin
  Lib.Free;
end;

initialization

{$IFDEF YTOOL_PLUGINS}
Init;
{$ELSE}
InitBuiltin;
{$ENDIF}

finalization

Deinit;

end.
