unit BrunsliDLL;

interface

uses
  InitCode,
  Utils, LibImport,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFNDEF YTOOL_PLUGINS}
  EmbeddedLib,
{$ENDIF}
  SysUtils, Classes;

const
  BRUNSLI_OK = 0;
  BRUNSLI_NON_REPRESENTABLE = 1;
  BRUNSLI_MEMORY_ERROR = 2;
  BRUNSLI_INVALID_PARAM = 3;
  BRUNSLI_COMPRESSION_ERROR = 4;
  BRUNSLI_INVALID_BRN = 5;
  BRUNSLI_DECOMPRESSION_ERROR = 6;
  BRUNSLI_NOT_ENOUGH_DATA = 7;

type
  TBrunsliWriter = function(ctx: Pointer; data: Pointer; Size: NativeUInt)
    : Integer cdecl;

var
  brunsli_alloc_JPEGData: function: Pointer cdecl;
  brunsli_free_JPEGData: procedure(P: Pointer)cdecl;
  brunsli_GetMaximumEncodedSize: function(P: Pointer): Integer cdecl;
  brunsli_ReadJpeg: function(P: Pointer; data: Pointer; len: Integer)
    : Integer cdecl;
  brunsli_EncodeJpeg: function(P: Pointer; data: Pointer; len: Integer)
    : Integer cdecl;
  brunsli_DecodeJpeg: function(P: Pointer; data: Pointer; len: Integer)
    : Integer cdecl;
  brunsli_alloc_JPEGOutput: function(P: TBrunsliWriter; data: Pointer)
    : Pointer cdecl;
  brunsli_free_JPEGOutput: procedure(P: Pointer)cdecl;
  brunsli_WriteJpeg: function(P: Pointer; oup: Pointer): Integer cdecl;

  DLLLoaded: Boolean = False;

implementation

var
  Lib: TLibImport;

procedure Init;
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(PluginsPath + 'brunsli.dll', True));
{$IFDEF UNIX}
  if not Lib.Loaded then
    Lib.LoadLib(ExpandPath(PluginsPath + 'libbrunsli.so', True));
{$ENDIF}
  if Lib.Loaded then
  begin
    @brunsli_alloc_JPEGData := Lib.GetProcAddr('brunsli_alloc_JPEGData');
    @brunsli_free_JPEGData := Lib.GetProcAddr('brunsli_free_JPEGData');
    @brunsli_GetMaximumEncodedSize :=
      Lib.GetProcAddr('brunsli_GetMaximumEncodedSize');
    @brunsli_ReadJpeg := Lib.GetProcAddr('brunsli_ReadJpeg');
    @brunsli_EncodeJpeg := Lib.GetProcAddr('brunsli_EncodeJpeg');
    @brunsli_DecodeJpeg := Lib.GetProcAddr('brunsli_DecodeJpeg');
    @brunsli_alloc_JPEGOutput := Lib.GetProcAddr('brunsli_alloc_JPEGOutput');
    @brunsli_free_JPEGOutput := Lib.GetProcAddr('brunsli_free_JPEGOutput');
    @brunsli_WriteJpeg := Lib.GetProcAddr('brunsli_WriteJpeg');
    DLLLoaded := Assigned(brunsli_alloc_JPEGData) and
      Assigned(brunsli_alloc_JPEGOutput);
  end;
end;

{$IFNDEF YTOOL_PLUGINS}
// 0.9.9g: brunsli (C++) carried inside ytool (resource YBRUNSLI, EmbeddedLib) and
// loaded the first time a stream needs it; the -plugins packages load it
// from next to ytool, as before. Until then each function is a stub that
// loads it, binds the real functions and calls on.
var
  E: TEmbeddedLib;
  Bound: Boolean = False;
  r_brunsli_alloc_JPEGData: function: Pointer cdecl;
  r_brunsli_free_JPEGData: procedure(P: Pointer) cdecl;
  r_brunsli_GetMaximumEncodedSize: function(P: Pointer): Integer cdecl;
  r_brunsli_ReadJpeg: function(P: Pointer; data: Pointer; len: Integer): Integer cdecl;
  r_brunsli_EncodeJpeg: function(P: Pointer; data: Pointer; len: Integer): Integer cdecl;
  r_brunsli_DecodeJpeg: function(P: Pointer; data: Pointer; len: Integer): Integer cdecl;
  r_brunsli_alloc_JPEGOutput: function(P: TBrunsliWriter; data: Pointer): Pointer cdecl;
  r_brunsli_free_JPEGOutput: procedure(P: Pointer) cdecl;
  r_brunsli_WriteJpeg: function(P: Pointer; oup: Pointer): Integer cdecl;

function Bind: Boolean;
begin
  if Bound then
    exit(True);
  Result := E.Ensure;
  if Result then
  begin
    @r_brunsli_alloc_JPEGData := E.Lib.GetProcAddr('brunsli_alloc_JPEGData');
    @r_brunsli_free_JPEGData := E.Lib.GetProcAddr('brunsli_free_JPEGData');
    @r_brunsli_GetMaximumEncodedSize := E.Lib.GetProcAddr('brunsli_GetMaximumEncodedSize');
    @r_brunsli_ReadJpeg := E.Lib.GetProcAddr('brunsli_ReadJpeg');
    @r_brunsli_EncodeJpeg := E.Lib.GetProcAddr('brunsli_EncodeJpeg');
    @r_brunsli_DecodeJpeg := E.Lib.GetProcAddr('brunsli_DecodeJpeg');
    @r_brunsli_alloc_JPEGOutput := E.Lib.GetProcAddr('brunsli_alloc_JPEGOutput');
    @r_brunsli_free_JPEGOutput := E.Lib.GetProcAddr('brunsli_free_JPEGOutput');
    @r_brunsli_WriteJpeg := E.Lib.GetProcAddr('brunsli_WriteJpeg');
    Result := Assigned(r_brunsli_alloc_JPEGData) and Assigned(r_brunsli_alloc_JPEGOutput);
    if Result then
    begin
      @brunsli_alloc_JPEGData := @r_brunsli_alloc_JPEGData;
      @brunsli_free_JPEGData := @r_brunsli_free_JPEGData;
      @brunsli_GetMaximumEncodedSize := @r_brunsli_GetMaximumEncodedSize;
      @brunsli_ReadJpeg := @r_brunsli_ReadJpeg;
      @brunsli_EncodeJpeg := @r_brunsli_EncodeJpeg;
      @brunsli_DecodeJpeg := @r_brunsli_DecodeJpeg;
      @brunsli_alloc_JPEGOutput := @r_brunsli_alloc_JPEGOutput;
      @brunsli_free_JPEGOutput := @r_brunsli_free_JPEGOutput;
      @brunsli_WriteJpeg := @r_brunsli_WriteJpeg;
      Bound := True;
    end;
  end;
end;

function s_brunsli_alloc_JPEGData(): Pointer; cdecl;
begin
  if Bind then
    Result := r_brunsli_alloc_JPEGData()
  else
    Result := nil;
end;
procedure s_brunsli_free_JPEGData(P: Pointer); cdecl;
begin
  if Bind then
    r_brunsli_free_JPEGData(P);
end;
function s_brunsli_GetMaximumEncodedSize(P: Pointer): Integer; cdecl;
begin
  if Bind then
    Result := r_brunsli_GetMaximumEncodedSize(P)
  else
    Result := 0;
end;
function s_brunsli_ReadJpeg(P: Pointer; data: Pointer; len: Integer): Integer; cdecl;
begin
  if Bind then
    Result := r_brunsli_ReadJpeg(P, data, len)
  else
    Result := BRUNSLI_MEMORY_ERROR;
end;
function s_brunsli_EncodeJpeg(P: Pointer; data: Pointer; len: Integer): Integer; cdecl;
begin
  if Bind then
    Result := r_brunsli_EncodeJpeg(P, data, len)
  else
    Result := BRUNSLI_MEMORY_ERROR;
end;
function s_brunsli_DecodeJpeg(P: Pointer; data: Pointer; len: Integer): Integer; cdecl;
begin
  if Bind then
    Result := r_brunsli_DecodeJpeg(P, data, len)
  else
    Result := BRUNSLI_MEMORY_ERROR;
end;
function s_brunsli_alloc_JPEGOutput(P: TBrunsliWriter; data: Pointer): Pointer; cdecl;
begin
  if Bind then
    Result := r_brunsli_alloc_JPEGOutput(P, data)
  else
    Result := nil;
end;
procedure s_brunsli_free_JPEGOutput(P: Pointer); cdecl;
begin
  if Bind then
    r_brunsli_free_JPEGOutput(P);
end;
function s_brunsli_WriteJpeg(P: Pointer; oup: Pointer): Integer; cdecl;
begin
  if Bind then
    Result := r_brunsli_WriteJpeg(P, oup)
  else
    Result := BRUNSLI_MEMORY_ERROR;
end;

procedure InitBuiltin;
begin
  E := TEmbeddedLib.Create('YBRUNSLI');
  @brunsli_alloc_JPEGData := @s_brunsli_alloc_JPEGData;
  @brunsli_free_JPEGData := @s_brunsli_free_JPEGData;
  @brunsli_GetMaximumEncodedSize := @s_brunsli_GetMaximumEncodedSize;
  @brunsli_ReadJpeg := @s_brunsli_ReadJpeg;
  @brunsli_EncodeJpeg := @s_brunsli_EncodeJpeg;
  @brunsli_DecodeJpeg := @s_brunsli_DecodeJpeg;
  @brunsli_alloc_JPEGOutput := @s_brunsli_alloc_JPEGOutput;
  @brunsli_free_JPEGOutput := @s_brunsli_free_JPEGOutput;
  @brunsli_WriteJpeg := @s_brunsli_WriteJpeg;
  DLLLoaded := E.Present;
end;
{$ENDIF}

procedure Deinit;
begin
  Lib.Free;
{$IFNDEF YTOOL_PLUGINS}
  E.Free;
{$ENDIF}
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
