unit PrecompPluginTest;

// 0.9.9t: ytool plugin-test <plugin> <sample>: does the plugin give the
// sample back byte for byte? It looks at the plugin (for a library: the
// functions it exports and the codec names it gives), then runs precomp and
// decode with it, with 1 thread and with several, as two separate ytool runs
// (the plugin is loaded the way a user's run loads it), and says what it
// found, what it gained and whether the result is the sample.

interface

uses
  Utils, LibImport, CliUI,
  SysUtils, DirUtils, Classes, StrUtils, Math, Process, IOUtils;

procedure RunPluginTest(const Plugin, Sample: String;
  const Flags: TArray<String>);
procedure PrintHelp;

implementation

type
  TRun = record
    Ok: Boolean;
    ExitCode: Integer;
    Log: String;
    Seconds: Double;
  end;

function FSize(const F: String): Int64;
var
  S: TFileStream;
begin
  S := TFileStream.Create(F, fmOpenRead or fmShareDenyNone);
  try
    Result := S.Size;
  finally
    S.Free;
  end;
end;

function ReadAll(const F: String): TBytes;
var
  S: TFileStream;
begin
  S := TFileStream.Create(F, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, S.Size);
    if S.Size > 0 then
      S.ReadBuffer(Result[0], S.Size);
  finally
    S.Free;
  end;
end;

function SameFile(const A, B: String): Boolean;
var
  X, Y: TBytes;
begin
  Result := False;
  if not(FileExists(A) and FileExists(B)) or
    (FSize(A) <> FSize(B)) then
    exit;
  X := ReadAll(A);
  Y := ReadAll(B);
  Result := (Length(X) = 0) or CompareMem(@X[0], @Y[0], Length(X));
end;

function RunSelf(const Args: array of String): TRun;
var
  Output: String;
  T0: TDateTime;
  P: TProcess;
  Buf: array [0 .. 65535] of AnsiChar;
  Chunk: AnsiString;
  I, N: Integer;
begin
  T0 := Now;
  Output := '';
  P := TProcess.Create(nil);
  try
    P.Executable := ExpandFileName(ParamStr(0));
    for I := Low(Args) to High(Args) do
      P.Parameters.Add(Args[I]);
    P.Options := [poUsePipes, poStderrToOutPut];
    P.Execute;
    repeat
      N := P.Output.NumBytesAvailable;
      if N > 0 then
      begin
        N := P.Output.Read(Buf, Min(SizeOf(Buf), N));
        SetString(Chunk, PAnsiChar(@Buf[0]), N);
        Output := Output + String(Chunk);
      end
      else if P.Running then
        Sleep(10);
    until (not P.Running) and (P.Output.NumBytesAvailable = 0);
    Result.ExitCode := P.ExitCode;
  finally
    P.Free;
  end;
  Result.Log := Output;
  Result.Seconds := (Now - T0) * 86400;
  Result.Ok := Result.ExitCode = 0;
end;

// "Streams: 5 / 5 (94.39%)" -> processed, found
procedure ParseStreams(const Log: String; out Done, Found: Integer);
var
  L: TStringList;
  S: String;
  P: TArray<String>;
begin
  Done := -1;
  Found := -1;
  L := TStringList.Create;
  try
    L.Text := Log;
    for S in L do
      if S.Trim.StartsWith('Streams:') then
      begin
        P := S.Trim.Substring(8).Trim.Split([' ']);
        if Length(P) >= 3 then
        begin
          Done := StrToIntDef(P[0], -1);
          Found := StrToIntDef(P[2], -1);
        end;
      end;
  finally
    L.Free;
  end;
end;

// The lines of a ytool run worth showing when it failed: its warnings and
// errors (not the banner or the progress).
function Problems(const Log: String): String;
var
  L: TStringList;
  S: String;
begin
  Result := '';
  L := TStringList.Create;
  try
    L.Text := Log;
    for S in L do
      if ContainsText(S, 'warning') or ContainsText(S, 'error') or
        ContainsText(S, 'exception') or ContainsText(S, 'failed') then
        Result := Result + '    ' + S.Trim + #10;
  finally
    L.Free;
  end;
end;

procedure ShowProblems(const Log: String);
var
  S, Seen: String;
begin
  Seen := '';
  for S in Problems(Log).Split([#10]) do
    if (S <> '') and not ContainsStr(Seen, S + #10) then
    begin
      WriteLine(S);
      Seen := Seen + S + #10;
    end;
end;

procedure Say(Good: Boolean; const Msg: String);
begin
  if Good then
    WriteLine('  ' + UIGreen('ok') + '    ' + Msg)
  else
    WriteLine('  ' + UIRed('FAIL') + '  ' + Msg);
end;

procedure RunPluginTest(const Plugin, Sample: String;
  const Flags: TArray<String>);
const
  Entries: array [0 .. 6] of String = ('PrecompInit', 'PrecompCodec',
    'PrecompScan1', 'PrecompScan2', 'PrecompProcess', 'PrecompRestore',
    'PrecompFree');
type
  TCodecFn = function(Index: Integer): PAnsiChar; cdecl;
var
  Dir, Ext, Method, Threads, Work, Ytp, Back, S, BdArg: String;
  Names: TStringList;
  Lib: TLibImport;
  CodecFn: TCodecFn;
  I, J, Done, Found, Failures: Integer;
  IsFile, IsLib: Boolean;
  R: TRun;
  InSize: Int64;
  Ts: array [0 .. 1] of String;
begin
  Method := '';
  Threads := '4';
  for S in Flags do
    if S.StartsWith('-m') then
      Method := S.Substring(2)
    else if S.StartsWith('-t') then
      Threads := S.Substring(2);
  if not FileExists(Sample) then
    raise Exception.CreateFmt('%s: no such file', [Sample]);
  InSize := FSize(Sample);
  Failures := 0;
  Names := TStringList.Create;
  try
    IsFile := FileExists(Plugin);
    Ext := LowerCase(ExtractFileExt(Plugin));
    IsLib := IsFile and ((Ext = '.dll') or (Ext = '.so'));
    WriteLine(UIBold('plugin-test') + ' ' + Plugin + ' on ' +
      ExtractFileName(Sample) + ' (' + UISize(InSize) + ')');
    WriteLine('');
    BdArg := '';
    if IsFile then
    begin
      Dir := ExtractFileDir(ExpandFileName(Plugin));
      BdArg := '-bd' + Dir;
    end;
    if IsLib then
    begin
{$IFDEF MSWINDOWS}
      if Ext <> '.dll' then
{$ELSE}
      if Ext <> '.so' then
{$ENDIF}
      begin
        Say(False, 'a ' + Ext + ' is not loaded by this ytool (' +
          {$IFDEF MSWINDOWS}'.dll'{$ELSE}'.so'{$ENDIF} + ' here)');
        Halt(1);
      end;
      Lib := TLibImport.Create;
      try
        Lib.LoadLib(PChar(ExpandFileName(Plugin)));
        if not Lib.Loaded then
        begin
          Say(False, 'it does not load: another architecture (this ytool is '
            + {$IFDEF CPU64}'64'{$ELSE}'32'{$ENDIF} +
            '-bit), or a library it needs is missing');
          Halt(1);
        end;
        S := '';
        for I := Low(Entries) to High(Entries) do
          if Lib.GetProcAddr(PChar(Entries[I])) <> nil then
            S := S + ' ' + Entries[I].Substring(7);
        if (Lib.GetProcAddr('PrecompInit') = nil) or
          (Lib.GetProcAddr('PrecompCodec') = nil) then
        begin
          Say(False, 'it does not export PrecompInit and PrecompCodec ' +
            '(exports:' + IfThen(S = '', ' none', S) + ')');
          Halt(1);
        end;
        Say(True, 'loads; exports' + S);
        if Lib.GetProcAddr('PrecompRestore') = nil then
          Say(False, 'no PrecompRestore: it can find streams but never ' +
            'give them back');
        CodecFn := TCodecFn(Lib.GetProcAddr('PrecompCodec'));
        J := 0;
        while (J < 256) and (CodecFn(J) <> nil) do
        begin
          Names.Add(String(CodecFn(J)));
          Inc(J);
        end;
        if Names.Count = 0 then
          Names.Add(ChangeFileExt(ExtractFileName(Plugin), ''));
        Say(True, 'codecs: ' + Names.CommaText.Replace(',', ', '));
      finally
        Lib.Free;
      end;
    end
    else if IsFile then
      Names.Add(ChangeFileExt(ExtractFileName(Plugin), ''))
    else
      Names.Add(Plugin);
    if Method = '' then
      Method := Names[0];
    WriteLine('');
    Work := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'ytool_' +
      GetProcessID.ToString + '_0-plugintest';
    ForceDirectories(Work);
    try
      Ts[0] := '1';
      Ts[1] := Threads;
      for I := 0 to IfThen(Threads = '1', 0, 1) do
      begin
        Ytp := IncludeTrailingPathDelimiter(Work) + 'test' + I.ToString +
          '.ytp';
        Back := IncludeTrailingPathDelimiter(Work) + 'back' + I.ToString;
        if BdArg <> '' then
          R := RunSelf(['precomp', BdArg, '-m' + Method, '-t' + Ts[I],
            Sample, Ytp])
        else
          R := RunSelf(['precomp', '-m' + Method, '-t' + Ts[I], Sample, Ytp]);
        if not R.Ok then
        begin
          Say(False, Format('precomp -m%s -t%s: exit %d',
            [Method, Ts[I], R.ExitCode]));
          ShowProblems(R.Log);
          Inc(Failures);
          continue;
        end;
        ParseStreams(R.Log, Done, Found);
        if Found <= 0 then
        begin
          Say(False, Format('precomp -m%s -t%s: no streams found (Scan1 ' +
            'found none in this sample)', [Method, Ts[I]]));
          ShowProblems(R.Log);
          Inc(Failures);
          continue;
        end;
        Say(Done > 0, Format('precomp -m%s -t%s: %d of %d streams taken, ' +
          '%s -> %s, %.1f s', [Method, Ts[I], Done, Found, UISize(InSize),
          UISize(FSize(Ytp)), R.Seconds]));
        if Done <= 0 then
        begin
          WriteLine('        (PrecompProcess said no to every one, or failed: ' +
            'it must say true when encoding the decoded bytes gives the ' +
            'stream back)');
          ShowProblems(R.Log);
          Inc(Failures);
        end
        else
          ShowProblems(R.Log);
        if BdArg <> '' then
          R := RunSelf(['decode', BdArg, '-t' + Ts[I], Ytp, Back])
        else
          R := RunSelf(['decode', '-t' + Ts[I], Ytp, Back]);
        if R.Ok and FileExists(Back) and SameFile(Sample, Back) then
          Say(True, Format('decode -t%s: the sample, byte for byte, %.1f s',
            [Ts[I], R.Seconds]))
        else
        begin
          Say(False, Format('decode -t%s: exit %d, %s', [Ts[I], R.ExitCode,
            IfThen(R.Ok, 'not the sample', 'failed')]));
          if ContainsText(R.Log, 'Checksum mismatch') then
            WriteLine('        (PrecompRestore did not write the original ' +
              'stream: ytool checks each one against its hash)');
          ShowProblems(R.Log);
          Inc(Failures);
        end;
        DeleteFile(Back);
        DeleteFile(Ytp);
      end;
    finally
      TDirectory.Delete(Work, True);
    end;
    WriteLine('');
    if Failures = 0 then
      WriteLine(UIBold('The plugin gives the sample back byte for byte.'))
    else
    begin
      WriteLine(UIRed(Format('%d check(s) failed.', [Failures])));
      Halt(1);
    end;
  finally
    Names.Free;
  end;
end;

procedure PrintHelp;
begin
  WriteLine(UIBold('plugin-test') +
    ' - does a plugin give a sample back byte for byte?');
  WriteLine('');
  WriteLine('Usage: ytool plugin-test [options] plugin sample');
  WriteLine('');
  WriteLine('  plugin is a library (.dll on Windows, .so on Linux), an .ini, or');
  WriteLine('  the name of a codec in the plugin folder. For a library it says');
  WriteLine('  what it exports and its codec names; then it runs precomp and');
  WriteLine('  decode with it on the sample, with 1 thread and with several,');
  WriteLine('  and says what was found and taken and whether decode gives the');
  WriteLine('  sample back. Exit 0 when it does, 1 when not. Writes nothing.');
  WriteLine('  How to write one: contrib/plugin-sdk (ytool_plugin.h, an example).');
  WriteLine('');
  WriteLine('Examples');
  WriteLine('  ytool plugin-test ./xorblk.so sample.bin');
  WriteLine('  ytool plugin-test -mxorblk:k90 xorblk.dll sample.bin');
  WriteLine('');
  WriteLine('Options');
  WriteLine('  -m<method>           the -m to use [the plugin''s first codec]');
  WriteLine('  -t#                  the threads of the second run [4]');
end;

end.
