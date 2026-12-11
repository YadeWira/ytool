unit SrepLibDLL;

// libsrep: srep (Bulat Ziganshin, "All rights reserved"; not shipped with
// ytool) as a library, built by github.com/YadeWira/srep-builds 3.97 or later
// (libsrep.so / srep.dll). When it sits next to ytool it is used instead of the
// srep program, even if that is there too: TProcessStream runs srep_run in
// this process through the same three pipes, so every caller of srep (encode,
// decode, files and pipes) works unchanged, with srep's own messages and exit
// codes. Without the library, the program is used as before.

interface

uses
  InitCode,
  Utils, LibImport, StrUtils,
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  SysUtils;

var
  srep_run: function(argc: Integer; argv: PPAnsiChar; in_handle, out_handle,
    err_handle: PtrInt): Integer cdecl;
  srep_version: function: PAnsiChar cdecl;

  DLLLoaded: Boolean = False;

// "SREP 3.97 (3.93a + ytool fixes)", or '' without the library
function SrepLibVersion: String;

implementation

var
  Lib: TLibImport;
  RunCount: Integer = 0;

function SrepLibVersion: String;
begin
  if DLLLoaded then
    Result := String(srep_version())
  else
    Result := '';
end;

{$IFDEF MSWINDOWS}
// 0.9.9o: srep 4.02 takes file names in UTF-8 (its patch 50, the W API), in
// any script; an older one reads them in the ANSI code page (AnsiPath).
var
  Known: Integer = -1;   // -1: not read yet; 0: ANSI code page; 1: UTF-8

function LibTakesUtf8: Boolean;
var
  S: String;
  I, J, Major, Minor, K: Integer;
begin
  // 0.9.9p: worked out in K and stored once (a second thread saw the 0 put
  // there before parsing, and sent ANSI to a 4.02 library); the major
  // version up to the dot, not one digit ("SREP 10.00")
  if Known < 0 then
  begin
    K := 0;
    S := SrepLibVersion;
    I := Pos('SREP ', S);
    if I > 0 then
    begin
      J := I + 5;
      while (J <= Length(S)) and CharInSet(S[J], ['0' .. '9']) do
        Inc(J);
      if (J > I + 5) and (J < Length(S)) and (S[J] = '.') and
        TryStrToInt(Copy(S, I + 5, J - I - 5), Major) and
        TryStrToInt(Copy(S, J + 1, 2), Minor) then
        if (Major > 4) or ((Major = 4) and (Minor >= 2)) then
          K := 1;
    end;
    Known := K;
  end;
  Result := Known = 1;
end;
{$ENDIF}

function HasArg(const Args: TArray<String>; const Prefix: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(Args) to High(Args) do
    if Args[I].StartsWith(Prefix) then
      exit(True);
end;

{$IFDEF MSWINDOWS}
// S in the ANSI code page, the one srep (a C program) reads its arguments
// in, or False when a character of S is not in it.
function ToAnsi(const S: String; out A: RawByteString): Boolean;
var
  W: UnicodeString;
  N: Integer;
  Lossy: BOOL;
begin
  W := UnicodeString(S);
  A := '';
  Result := True;
  if W = '' then
    exit;
  Lossy := False;
  N := WideCharToMultiByte(CP_ACP, WC_NO_BEST_FIT_CHARS, PWideChar(W),
    Length(W), nil, 0, nil, @Lossy);
  SetLength(A, N);
  if N > 0 then
    WideCharToMultiByte(CP_ACP, WC_NO_BEST_FIT_CHARS, PWideChar(W), Length(W),
      PAnsiChar(A), N, nil, @Lossy);
  Result := (N > 0) and not Lossy;
end;

function Ascii(const S: String): Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    if Ord(S[I]) > 127 then
      exit(False);
  Result := True;
end;

// 0.9.9n: a file name srep can open. The library runs in ytool's process, so
// a name is whole (WorkDir + what the program got relative to it); srep
// reads it in the ANSI code page: an accent or ñ from ytool's UTF-8, or any
// character outside that code page, was a file it could not open. In order:
// the ANSI code page (accents, ñ), relative to the current folder when that
// is plain ASCII, the folder's short 8.3 name (when the volume keeps them).
function AnsiPath(const Path: String): RawByteString;
var
  Rel, Dir: String;
  Buf: array [0 .. 32767] of WideChar;
  N: DWORD;
  Short: UnicodeString;
begin
  if ToAnsi(Path, Result) then
    exit;
  Rel := ExtractRelativePath(IncludeTrailingPathDelimiter(GetCurrentDir),
    Path);
  if Ascii(Rel) and (Rel <> '') and (Rel[1] <> PathDelim) and
    (Pos(':', Rel) = 0) then
    exit(RawByteString(Rel));
  Dir := ExtractFileDir(Path);
  N := GetShortPathNameW(PWideChar(UnicodeString(Dir)), @Buf[0], Length(Buf));
  if (N > 0) and (N < DWORD(Length(Buf))) then
  begin
    SetString(Short, PWideChar(@Buf[0]), N);
    if ToAnsi(UTF8Encode(Short) + PathDelim + ExtractFileName(Path), Result)
    then
      exit;
  end;
  // srep says it cannot open it
  ToAnsi(Path, Result);
end;
{$ENDIF}

function IsAbsolutePath(const P: String): Boolean;
begin
{$IFDEF MSWINDOWS}
  Result := ((Length(P) >= 2) and (P[2] = ':')) or P.StartsWith('\') or
    P.StartsWith('/');
{$ELSE}
  Result := P.StartsWith('/');
{$ENDIF}
end;

function Run(const CommandLine, WorkDir: String;
  const Environment: TStringArray; InH, OutH, ErrH: THandle): Integer;
var
  Args: TArray<String>;
  // RawByteString: bytes in the ANSI code page stay as they are (an
  // AnsiString would turn them back into UTF-8)
  Ansi: TArray<RawByteString>;
  Argv: TArray<PAnsiChar>;
  Dir, S: String;
  I, N: Integer;
begin
  Args := ['srep'];
  // the seed came in the environment for the program; the library takes it
  // as --seed= (the process environment is ytool's, shared by every thread)
  for I := Low(Environment) to High(Environment) do
    if Environment[I].StartsWith('SREP_SEED_HEX=') then
      Insert('--seed=' + Environment[I].Substring(14), Args, Length(Args));
  for I := 0 to GetCmdCount(CommandLine) - 1 do
  begin
    S := GetCmdStr(CommandLine, I);
    if S <> '' then
      Insert(S, Args, Length(Args));
  end;
  // The program ran in WorkDir, where srep's default scratch files went; the
  // library runs in ytool's directory, so they are named in WorkDir here.
  if WorkDir <> '' then
  begin
    Dir := IncludeTrailingPathDelimiter(WorkDir);
    N := InterLockedIncrement(RunCount);
    if not HasArg(Args, '-vmfile=') then
      Insert('-vmfile=' + Dir + 'srep-lib-vm' + N.ToString + '.tmp', Args, 1);
    if (IndexStr('-d', Args) >= 0) and not HasArg(Args, '-temp=') then
      Insert('-temp=' + Dir + 'srep-lib-data' + N.ToString + '.tmp', Args, 1);
  end;
  // 0.9.9n: the program got its files relative to WorkDir, where it
  // started (PrecompMain, DDEncodeArgs): here they are made whole again
  if WorkDir <> '' then
    for I := 1 to High(Args) do
      if (Args[I] <> '-') and not Args[I].StartsWith('-') and
        not IsAbsolutePath(Args[I]) then
        Args[I] := ExpandFileName(Dir + Args[I])
      else if Args[I].StartsWith('-temp=') and
        not IsAbsolutePath(Args[I].Substring(6)) then
        Args[I] := '-temp=' + ExpandFileName(Dir + Args[I].Substring(6));
  SetLength(Ansi, Length(Args));
  SetLength(Argv, Length(Args) + 1);
  for I := Low(Args) to High(Args) do
  begin
{$IFDEF MSWINDOWS}
    if Ascii(Args[I]) or LibTakesUtf8 then
      Ansi[I] := RawByteString(Args[I])
    else if (Args[I] <> '-') and not Args[I].StartsWith('-') then
      Ansi[I] := AnsiPath(Args[I])
    else if Pos('=', Args[I]) > 0 then
      Ansi[I] := RawByteString(Copy(Args[I], 1, Pos('=', Args[I]))) +
        AnsiPath(Copy(Args[I], Pos('=', Args[I]) + 1, MaxInt))
    else
      ToAnsi(Args[I], Ansi[I]);
{$ELSE}
    Ansi[I] := RawByteString(Args[I]);
{$ENDIF}
    Argv[I] := PAnsiChar(Ansi[I]);
  end;
  Argv[Length(Args)] := nil;
  Result := srep_run(Length(Args), @Argv[0], PtrInt(InH), PtrInt(OutH),
    PtrInt(ErrH));
end;

procedure Init(const Filename: String; const Filename32: String = '');
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(Filename, True));
  // 0.9.9h: srep-builds' 32-bit library is libsrep32.so / srep-x86.dll; it
  // had to be renamed
  if not Lib.Loaded and (Filename32 <> '') and
    FileExists(ExpandPath(Filename32, True)) then
  begin
    Lib.Free;
    Lib := TLibImport.Create;
    Lib.LoadLib(ExpandPath(Filename32, True));
  end;
  if not Lib.Loaded then
    exit;
  @srep_run := Lib.GetProcAddr('srep_run');
  @srep_version := Lib.GetProcAddr('srep_version');
  DLLLoaded := Assigned(srep_run) and Assigned(srep_version);
  if DLLLoaded then
  begin
    RegisterInProcess(['srep', 'srep64', 'srep.exe', 'srep64.exe', 'srep32',
      'srep-x86.exe'], @Run);
{$IFDEF UNIX}
    // srep now writes into ytool's own pipes: a reader that goes away must
    // be a write error, not a signal that ends ytool
    FpSignal(SIGPIPE, SignalHandler(SIG_IGN));
{$ENDIF}
  end;
end;

initialization

{$IFDEF UNIX}
Init(PluginsPath + 'libsrep.so'{$IFDEF CPU32}, PluginsPath + 'libsrep32.so'{$ENDIF});
{$ELSE}
Init(PluginsPath + 'srep.dll'{$IFDEF CPU32}, PluginsPath + 'srep-x86.dll'{$ENDIF});
{$ENDIF}

finalization

Lib.Free;

end.
