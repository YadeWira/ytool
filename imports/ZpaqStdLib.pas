unit ZpaqStdLib;

{ zpaq-std as ytool's final compressor (0.9.9g, -zsp#).

  libzpaqstd (github.com/YadeWira/zpaq-std, MIT; its codecs' licences in
  its THIRD-PARTY-LICENSES) compresses one stream into another:
    int zpaqstd_run(int argc, char **argv, intptr_t in, intptr_t out, intptr_t err)
  with "c [-m<level>[<block>]] [-t<n>]" and "d [-t<n>]", the handles being
  file descriptors (Linux) or HANDLEs (Windows), all three closed by it. That
  is the contract of TProcessStream's in-process runners (common/Utils.pas,
  as OSREP's), so it is registered as the program "zpaqstd": the final stage
  pipes ytool's output through it in this process, no program next to ytool.

  ytool's full build carries it inside (common/EmbeddedLib.pas, resource
  YZPAQSTD): zpaq-std's build without bzip3 (LGPL), loaded the first time
  -zsp compresses or decodes. ytool-plugins (-dYTOOL_PLUGINS) loads the
  normal one from next to ytool (libzpaqstd.so / zpaqstd.dll); without it
  -zsp says so, and decode of a -zsp file names it. Both write archives the
  other decodes (zpaq-std reads a bzip3 block through its ZPAQL). }

{$IFDEF FPC}
{$MODE DELPHI}
{$ENDIF}

interface

uses
  SysUtils, Utils, LibImport, InitCode{$IFNDEF YTOOL_PLUGINS}, EmbeddedLib{$ENDIF};

const
  // the program name TProcessStream runs in process
  ZPAQSTD_EXE = 'zpaqstd';
{$IFDEF MSWINDOWS}
  ZPAQSTD_LIB = 'zpaqstd.dll';
{$ELSE}
  ZPAQSTD_LIB = 'libzpaqstd.so';
{$ENDIF}

var
  Available: Boolean = False;

function ZpaqStdVersion: String;

implementation

type
  TZpaqStdRun = function(argc: Integer; argv: PPAnsiChar;
    hin, hout, herr: PtrInt): Integer; cdecl;
  TZpaqStdVersion = function: PAnsiChar; cdecl;

var
  Lib: TLibImport;
{$IFNDEF YTOOL_PLUGINS}
  E: TEmbeddedLib;
{$ENDIF}
  zpaqstd_run: TZpaqStdRun;
  zpaqstd_version: TZpaqStdVersion;

// the library's two functions; the embedded one is loaded here, once
function Bind: Boolean;
begin
{$IFNDEF YTOOL_PLUGINS}
  if not Assigned(zpaqstd_run) and E.Ensure then
  begin
    @zpaqstd_version := E.Lib.GetProcAddr('zpaqstd_version');
    @zpaqstd_run := E.Lib.GetProcAddr('zpaqstd_run');
  end;
{$ENDIF}
  Result := Assigned(zpaqstd_run);
end;

function ZpaqStdVersion: String;
begin
  if Bind and Assigned(zpaqstd_version) then
    Result := String(zpaqstd_version())
  else
    Result := '';
end;

function Run(const CommandLine, WorkDir: String;
  const Environment: TStringArray; InH, OutH, ErrH: THandle): Integer;
var
  Args: array of AnsiString;
  Argv: array of PAnsiChar;
  S: String;
  I: Integer;
begin
  Args := nil;
  for I := 0 to GetCmdCount(CommandLine) - 1 do
  begin
    S := GetCmdStr(CommandLine, I);
    if S <> '' then
      Insert(AnsiString(S), Args, Length(Args));
  end;
  SetLength(Argv, Length(Args) + 1);
  for I := 0 to High(Args) do
    Argv[I] := PAnsiChar(Args[I]);
  Argv[Length(Args)] := nil;
  if not Bind then
  begin
    // the runner's contract: the handles are closed, whatever happens
    FileClose(InH);
    FileClose(OutH);
    FileClose(ErrH);
    exit(255);
  end;
  // closes the three handles itself, as TProcessStream expects of a runner
  Result := zpaqstd_run(Length(Args), @Argv[0], PtrInt(InH), PtrInt(OutH),
    PtrInt(ErrH));
end;

procedure Init;
begin
  Lib := TLibImport.Create;
{$IFDEF YTOOL_PLUGINS}
  Lib.LoadLib(ExpandPath(PluginsPath + ZPAQSTD_LIB, True));
  if Lib.Loaded then
  begin
    @zpaqstd_run := Lib.GetProcAddr('zpaqstd_run');
    @zpaqstd_version := Lib.GetProcAddr('zpaqstd_version');
    Available := Assigned(zpaqstd_run);
  end;
{$ELSE}
  // inside: present when this build carries it, loaded at the first use
  E := TEmbeddedLib.Create('YZPAQSTD');
  Available := E.Present;
{$ENDIF}
  if Available then
    RegisterInProcess([ZPAQSTD_EXE], @Run);
end;

initialization

Init;

finalization

Lib.Free;
{$IFNDEF YTOOL_PLUGINS}
E.Free;
{$ENDIF}

end.
