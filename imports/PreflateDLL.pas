unit PreflateDLL;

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

var
  preflate_decode: function(const src: Pointer; srcSize: integer; dst1: Pointer;
    dst1Capacity: PInteger; dst2: Pointer; dst2Capacity: PInteger)
    : boolean cdecl;
  preflate_reencode: function(const src1: Pointer; src1Size: integer;
    const src2: Pointer; src2Size: integer; dst: Pointer; dstCapacity: PInteger)
    : boolean cdecl;

  DLLLoaded: boolean = False;

implementation

var
  Lib: TLibImport;

procedure Init;
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(PluginsPath + 'preflate_dll.dll', True));
{$IFDEF UNIX}
  if not Lib.Loaded then
    Lib.LoadLib(ExpandPath(PluginsPath + 'libpreflate.so', True));
{$ENDIF}
  if Lib.Loaded then
  begin
    @preflate_decode := Lib.GetProcAddr('decode');
    @preflate_reencode := Lib.GetProcAddr('reencode');
    DLLLoaded := Assigned(preflate_decode) and Assigned(preflate_reencode);
  end;
end;

{$IFNDEF YTOOL_PLUGINS}
// 0.9.9g: preflate (C++) carried inside ytool (resource YPREFLATE, EmbeddedLib) and
// loaded the first time a stream needs it; the -plugins packages load it
// from next to ytool, as before. Until then each function is a stub that
// loads it, binds the real functions and calls on.
var
  E: TEmbeddedLib;
  Bound: Boolean = False;
  r_preflate_decode: function(const src: Pointer; srcSize: integer; dst1: Pointer; dst1Capacity: PInteger; dst2: Pointer; dst2Capacity: PInteger): boolean cdecl;
  r_preflate_reencode: function(const src1: Pointer; src1Size: integer; const src2: Pointer; src2Size: integer; dst: Pointer; dstCapacity: PInteger): boolean cdecl;

function Bind: Boolean;
begin
  if Bound then
    exit(True);
  Result := E.Ensure;
  if Result then
  begin
    @r_preflate_decode := E.Lib.GetProcAddr('decode');
    @r_preflate_reencode := E.Lib.GetProcAddr('reencode');
    Result := Assigned(r_preflate_decode) and Assigned(r_preflate_reencode);
    if Result then
    begin
      @preflate_decode := @r_preflate_decode;
      @preflate_reencode := @r_preflate_reencode;
      Bound := True;
    end;
  end;
end;

function s_preflate_decode(const src: Pointer; srcSize: integer; dst1: Pointer; dst1Capacity: PInteger; dst2: Pointer; dst2Capacity: PInteger): boolean; cdecl;
begin
  if Bind then
    Result := r_preflate_decode(src, srcSize, dst1, dst1Capacity, dst2, dst2Capacity)
  else
    Result := False;
end;
function s_preflate_reencode(const src1: Pointer; src1Size: integer; const src2: Pointer; src2Size: integer; dst: Pointer; dstCapacity: PInteger): boolean; cdecl;
begin
  if Bind then
    Result := r_preflate_reencode(src1, src1Size, src2, src2Size, dst, dstCapacity)
  else
    Result := False;
end;

procedure InitBuiltin;
begin
  E := TEmbeddedLib.Create('YPREFLATE');
  @preflate_decode := @s_preflate_decode;
  @preflate_reencode := @s_preflate_reencode;
  DLLLoaded := E.Present;
end;
{$ENDIF}

// 0.9.9j: preflate now runs its own worker threads (1 MB meta blocks). They
// are stopped here, before the library is unloaded: on Windows, unloading
// with them alive joined them under the loader lock, and ytool hung at exit
// after writing the .ytp. A library without shutdown_pool (older builds of
// preflate_dll) never starts them.
procedure ShutdownPool(L: TLibImport);
var
  F: procedure; cdecl;
begin
  if (L = nil) or not L.Loaded then
    exit;
  @F := L.GetProcAddr('shutdown_pool');
  if Assigned(F) then
    F;
end;

procedure Deinit;
begin
  ShutdownPool(Lib);
  Lib.Free;
{$IFNDEF YTOOL_PLUGINS}
  if Bound then
    ShutdownPool(E.Lib);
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
