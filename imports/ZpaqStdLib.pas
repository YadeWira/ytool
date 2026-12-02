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

  The library is loaded from next to ytool (libzpaqstd.so / zpaqstd.dll);
  without it -zsp says so, and decode of a -zsp file names it. }

{$IFDEF FPC}
{$MODE DELPHI}
{$ENDIF}

interface

uses
  SysUtils, Utils, LibImport, InitCode;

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
  zpaqstd_run: TZpaqStdRun;
  zpaqstd_version: TZpaqStdVersion;

function ZpaqStdVersion: String;
begin
  if Assigned(zpaqstd_version) then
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
  // closes the three handles itself, as TProcessStream expects of a runner
  Result := zpaqstd_run(Length(Args), @Argv[0], PtrInt(InH), PtrInt(OutH),
    PtrInt(ErrH));
end;

procedure Init;
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(PluginsPath + ZPAQSTD_LIB, True));
  if Lib.Loaded then
  begin
    @zpaqstd_run := Lib.GetProcAddr('zpaqstd_run');
    @zpaqstd_version := Lib.GetProcAddr('zpaqstd_version');
    Available := Assigned(zpaqstd_run);
  end;
  if Available then
    RegisterInProcess([ZPAQSTD_EXE], @Run);
end;

initialization

Init;

finalization

Lib.Free;

end.
