unit IOExecute;

interface

uses
  InitCode,
  Threading, Utils, Cleanup, SynCommons, SynCrypto, ParseClass, ParseExpr,
  CliUI, PrecompHelp,
  IOCommon,
{$IFDEF MSWINDOWS}
  Windows, ShlObj,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math, Types,
  StrUtils, RTLConsts, TimeSpan, Diagnostics,
  IOUtils, Generics.Defaults, Generics.Collections;

type
  PEncodeOptions = ^TEncodeOptions;

  TEncodeOptions = record
    ChunkSize, Threads: Integer;
  end;

  PDecodeOptions = ^TDecodeOptions;

  TDecodeOptions = record
    Threads: Integer;
  end;

procedure PrintHelp;
procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
  overload;
procedure Parse(ParamArg: TArray<string>; out Options: TDecodeOptions);
  overload;
// 0.9.9ab: stops when the program is not next to ytool, as given or in PATH;
// called before the output is opened
procedure CheckProgram(ParamArg: TArray<string>);
procedure Encode(Input, Output: TStream; ParamArg: TArray<string>;
  Options: TEncodeOptions);
procedure Decode(Input, Output: TStream; ParamArg: TArray<string>;
  Options: TDecodeOptions);

implementation

const
  FILE_IN = 'data.in';
  FILE_OUT = 'data.out';
  FILE_MODE = 0;
  STDIN_MODE = 1;
  STDOUT_MODE = 2;
  STDIO_MODE = 3;
  STATE_READY = 0;
  STATE_EXECUTED = 1;
  STATE_ERROR = 2;
  STATE_DONE = 3;

procedure PrintHelp;
begin
  WriteLine(UIBold('execute') + ' - run a program on chunks of a file, in parallel');
  WriteLine('');
  WriteLine('Usage: ytool execute [options] input output program [arguments]');
  WriteLine('');
  WriteLine('  Cuts input in chunks, runs program on each (several at once) and joins');
  WriteLine('  the results in output. decode gives back input with the reverse program:');
  WriteLine('  ytool decode output input program [arguments]. What the program gives is');
  WriteLine('  not checked against input: decode once and compare before relying on it.');
  WriteLine('');
  WriteLine('  In the arguments, how the program gets and returns each chunk:');
  HelpOption('{stdin} {stdout}', 'through its standard input / output');
  HelpOption('{filein} {fileout}', 'through files, named data.in and data.out');
  HelpOption('[filein] [fileout]', 'through files, with their names passed as arguments');
  HelpSection('Examples');
  WriteLine('  ytool execute -c32mb game.pak game.gz gzip -c {stdin} {stdout}');
  WriteLine('  ytool decode game.gz game.pak gzip -dc {stdin} {stdout}');
  HelpSection('Options');
  HelpOption('-c#', 'chunk size', '64mb');
  HelpOption('-t#', 'threads (a number, or a share of the CPUs)', '50p');
  WriteLine('');
end;

procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  I: Integer;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    S := ArgParse.AsString('-c', 0, '64mb');
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    Options.ChunkSize := Max(4194304, Round(ExpParse.Evaluate(S)));
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

procedure Parse(ParamArg: TArray<string>; out Options: TDecodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

function ExtractStr(SubStr, Str: String): String;
var
  I: Integer;
begin
  Result := Str.Substring(Str.IndexOf(SubStr));
  I := Result.IndexOf(' ');
  if I >= 0 then
    Result := Result.Substring(0, Result.IndexOf(' '));
end;

// next to ytool (as before 0.9.9ab, when it was the only place: a program
// elsewhere was not found and every chunk was stored as it is, without a
// word), as given, or in PATH; '' when it is nowhere
function FindProgram(const Exe: String): String;
begin
  Result := '';
  if Exe = '' then
    exit;
  if FileExists(ExpandPath(PluginsPath + Exe, True)) then
    exit(ExpandPath(PluginsPath + Exe, True));
  if ExtractFilePath(Exe) <> '' then
  begin
    if FileExists(Exe) then
      Result := ExpandFileName(Exe);
    exit;
  end;
  Result := FileSearch(Exe, GetEnvironmentVariable('PATH'));
{$IFDEF MSWINDOWS}
  if Result = '' then
    Result := FileSearch(Exe + '.exe', GetEnvironmentVariable('PATH'));
{$ENDIF}
  if Result <> '' then
    Result := ExpandFileName(Result);
end;

procedure CheckProgram(ParamArg: TArray<string>);
begin
  if Length(ParamArg) = 0 then
    raise Exception.Create('no program given: ytool execute input output ' +
      'program [arguments], and the same for decode with the reverse program');
  if FindProgram(ParamArg[0]) = '' then
    raise Exception.CreateFmt('program %s not found: it is not next to ytool ' +
      'nor in PATH', [ParamArg[0]]);
end;

type
  PCtx = ^TCtx;

  TCtx = record
    Exec, Param: String;
    InFile, OutFile: String;
    Mode: Byte;
  end;

procedure Init(ParamArg: TArray<string>; Ctx: PCtx; IsDecode: Boolean);
var
  I: Integer;
  S1, S2: String;
begin
  with Ctx^ do
  begin
    Exec := '';
    Param := '';
    InFile := FILE_IN;
    OutFile := FILE_OUT;
    Mode := 0;
    for I := Low(ParamArg) to High(ParamArg) do
    begin
      S1 := ParamArg[I];
      if ContainsText(S1, '{stdin}') or ContainsText(S1, '<stdin>') or
        ContainsText(S1, '[stdin]') then
      begin
        SetBits(Mode, 1, 0, 1);
        continue;
      end
      else if ContainsText(S1, '{stdout}') or ContainsText(S1, '<stdout>') or
        ContainsText(S1, '[stdout]') then
      begin
        SetBits(Mode, 1, 1, 1);
        continue;
      end
      else if ContainsText(S1, '{filein}') or ContainsText(S1, '<filein>') or
        ContainsText(S1, '[filein]') then
      begin
        S2 := IfThen(IsDecode = False, FILE_IN, FILE_OUT);
        SetBits(Mode, 0, 0, 1);
        if ContainsText(S1, '{filein}') then
          InFile := ExtractStr('{filein}', S1)
        else if ContainsText(S1, '<filein>') then
          InFile := ExtractStr('<filein>', S1)
        else
          InFile := ExtractStr('[filein]', S1);
        InFile := ReplaceText(InFile, '{filein}', S2);
        InFile := ReplaceText(InFile, '<filein>', S2);
        InFile := ReplaceText(InFile, '[filein]', S2);
        if ContainsText(S1, '{filein}') or ContainsText(S1, '<filein>') then
          continue;
        S1 := InFile;
      end
      else if ContainsText(S1, '{fileout}') or ContainsText(S1, '<fileout>') or
        ContainsText(S1, '[fileout]') then
      begin
        S2 := IfThen(IsDecode = True, FILE_IN, FILE_OUT);
        SetBits(Mode, 0, 1, 1);
        if ContainsText(S1, '{fileout}') then
          OutFile := ExtractStr('{fileout}', S1)
        else if ContainsText(S1, '<fileout>') then
          OutFile := ExtractStr('<fileout>', S1)
        else
          OutFile := ExtractStr('[fileout]', S1);
        OutFile := ReplaceText(OutFile, '{fileout}', S2);
        OutFile := ReplaceText(OutFile, '<fileout>', S2);
        OutFile := ReplaceText(OutFile, '[fileout]', S2);
        if ContainsText(S1, '{fileout}') or ContainsText(S1, '<fileout>') then
          continue;
        S1 := OutFile;
      end;
      if I = 0 then
        Exec := FindProgram(S1)
      else
        Param := Param + ' ' + IfThen(ContainsText(S1, ' ') or (S1 = ''),
          '"' + S1 + '"', S1);
    end;
  end;
end;

{ TFS used to be a threadvar, but ExecStdio's internal background reader
  thread calls Callback from a DIFFERENT OS thread than the one that set it,
  so the threadvar slot it saw was always nil there (STDIO_MODE only -- the
  other modes don't spawn a background reader). Indexing by worker id (the
  same Instance value ExecStdout/ExecStdio now thread through to Output)
  works from any thread, same pattern PrecompEXE.pas already uses. }
var
  TFSArr: array of TFileStreamEx;

procedure Callback(Instance: IntPtr; const Buffer: Pointer; Size: Integer);
begin
  TFSArr[Instance].WriteBuffer(Buffer^, Size);
end;

procedure ExecThread(X, Ctx, WorkDir, State: IntPtr);
var
  SS: TFileStreamEx;
  Res: Boolean;
begin
  Res := False;
  with PCtx(Ctx)^ do
    if FileExists(Exec) then
      try
        case Mode of
          FILE_MODE:
            Res := Utils.Exec(Exec, Param, PString(WorkDir)^);
          STDIN_MODE:
            begin
              SS := TFileStreamEx.Create
                (IncludeTrailingPathDelimiter(PString(WorkDir)^) + InFile);
              try
                Res := ExecStdin(Exec, Param, PString(WorkDir)^, SS);
              finally
                SS.Free;
              end;
            end;
          STDOUT_MODE:
            begin
              TFSArr[X] := TFileStreamEx.Create
                (IncludeTrailingPathDelimiter(PString(WorkDir)^) + OutFile);
              try
                Res := ExecStdout(X, Exec, Param, PString(WorkDir)^, Callback);
              finally
                TFSArr[X].Free;
              end;
            end;
          STDIO_MODE:
            begin
              SS := TFileStreamEx.Create
                (IncludeTrailingPathDelimiter(PString(WorkDir)^) + InFile);
              TFSArr[X] := TFileStreamEx.Create
                (IncludeTrailingPathDelimiter(PString(WorkDir)^) + OutFile);
              try
                Res := ExecStdio(X, Exec, Param, PString(WorkDir)^, SS,
                  Callback);
              finally
                SS.Free;
                TFSArr[X].Free;
              end;
            end;
        end;
      except
        on E: Exception do
        begin
          WriteLine(Format('execute failed: %s', [E.Message]));
          Res := False;
        end;
      end;
  if Res then
    PByte(State)^ := STATE_EXECUTED
  else
    PByte(State)^ := STATE_ERROR;
end;

function FileSizeOf(const Name: String): Int64;
begin
  Result := -1;
  if FileExists(Name) then
    with TFileStream.Create(Name, fmOpenRead or fmShareDenyNone) do
      try
        Result := Size;
      finally
        Free;
      end;
end;

// The folders of the chunks and their threads. The threads first: one may be
// at work in its folder still when another one failed.
procedure FreeTasks(const Tasks: TArray<TTask>; const WorkDir: TArray<String>);
var
  I: Integer;
begin
  for I := Low(Tasks) to High(Tasks) do
    Tasks[I].Free;
  for I := Low(WorkDir) to High(WorkDir) do
    if DirectoryExists(WorkDir[I]) then
      TDirectory.Delete(WorkDir[I], True);
end;

procedure Encode(Input, Output: TStream; ParamArg: TArray<string>;
  Options: TEncodeOptions);
var
  I: Integer;
  I64: Int64;
  B: Byte;
  S: String;
  First, Done: Boolean;
  FStream: TFileStreamEx;
  SStream: TFileStreamEx;
  LCtx: TCtx;
  WorkDir: TArray<String>;
  Tasks: TArray<TTask>;
  State: TArray<Byte>;
  ChunkNo, Failed: Integer;

  procedure Load(X: Integer);
  begin
    DeleteFile(IncludeTrailingPathDelimiter(WorkDir[X]) + LCtx.InFile);
    DeleteFile(IncludeTrailingPathDelimiter(WorkDir[X]) + LCtx.OutFile);
    if not Done then
    begin
      FStream := TFileStreamEx.Create(IncludeTrailingPathDelimiter(WorkDir[X]) +
        LCtx.InFile);
      try
        Done := CopyStream(Input, FStream, Options.ChunkSize) = 0;
      finally
        FStream.Free;
      end;
    end;
    if Done then
      State[X] := STATE_DONE
    else
      State[X] := STATE_READY;
    if not Done then
      Tasks[X].Start;
  end;

begin
  I := YTOOL_EXEC;
  Output.WriteBuffer(I, I.Size);
  Init(ParamArg, @LCtx, False);
  SetLength(WorkDir, Options.Threads);
  SetLength(Tasks, Options.Threads);
  SetLength(State, Options.Threads);
  SetLength(TFSArr, Options.Threads);
  for I := Low(Tasks) to High(Tasks) do
  begin
    // 0.9.9k: a temporary folder of Cleanup's (it was in the current
    // folder, and a cancel left it there)
    WorkDir[I] := ExcludeTrailingPathDelimiter(CleanupTempName('execute',
      True));
    CreateDir(WorkDir[I]);
    Tasks[I] := TTask.Create(I, IntPtr(@LCtx), IntPtr(@WorkDir[I]),
      IntPtr(@State[I]));
    Tasks[I].Perform(ExecThread);
  end;
  First := True;
  Done := False;
  ChunkNo := 0;
  Failed := 0;
  try
    while State[0] <> STATE_DONE do
    begin
      if First then
      begin
        for I := Low(Tasks) to High(Tasks) do
          Load(I);
        First := False;
      end;
      for I := Low(Tasks) to High(Tasks) do
      begin
        Tasks[I].Wait;
        if State[I] = STATE_DONE then
          continue;
        B := 0;
        S := IncludeTrailingPathDelimiter(WorkDir[I]) + LCtx.OutFile;
        // A program that exits 0 without writing its output (wrong syntax,
        // e.g. {filein} where the program needs the name, [filein]) used to
        // be stored as an empty chunk: exit 0, and decode gave nothing back
        // for it. No output, or an empty one for a non-empty chunk, is a
        // failure: the chunk is stored as it is, as for a program that
        // failed.
        if (State[I] <> STATE_EXECUTED) or (not FileExists(S)) or
          ((FileSizeOf(S) = 0) and (FileSizeOf(IncludeTrailingPathDelimiter
          (WorkDir[I]) + LCtx.InFile) > 0)) then
        begin
          if State[I] = STATE_EXECUTED then
            WriteLine(Format('execute: no output for chunk %d, stored as it is',
              [ChunkNo]))
          else
            Inc(Failed);
          S := IncludeTrailingPathDelimiter(WorkDir[I]) + LCtx.InFile;
          B := 1;
        end;
        Inc(ChunkNo);
        SStream := TFileStreamEx.Create(S);
        try
          Output.WriteBuffer(B, B.Size);
          I64 := SStream.Size;
          Output.WriteBuffer(I64, I64.Size);
          CopyStreamEx(SStream, Output, SStream.Size);
        finally
          SStream.Free;
        end;
        Load(I);
      end;
    end;
    WaitForAll(Tasks);
    B := 0;
    Output.WriteBuffer(B, B.Size);
    I64 := I64.MinValue;
    Output.WriteBuffer(I64, I64.Size);
    // 0.9.9ab: it was not said
    if Failed > 0 then
      WriteLine(Format('warning: execute: the program failed on %d of %d ' +
        'chunks, stored as they are', [Failed, ChunkNo]));
  finally
    // 0.9.9au: after an error the others still run, in the folders deleted here
    WaitForAll(Tasks);
    FreeTasks(Tasks, WorkDir);
  end;
end;

procedure Decode(Input, Output: TStream; ParamArg: TArray<string>;
  Options: TDecodeOptions);
var
  I: Integer;
  S: String;
  First, Done: Boolean;
  FStream: TFileStreamEx;
  SStream: TFileStreamEx;
  LCtx: TCtx;
  WorkDir: TArray<String>;
  Tasks: TArray<TTask>;
  State: TArray<Byte>;
  ChunkNo: Integer;

  procedure Load(X: Integer);
  var
    B: Byte;
    I64: Int64;
  begin
    DeleteFile(IncludeTrailingPathDelimiter(WorkDir[X]) + LCtx.InFile);
    DeleteFile(IncludeTrailingPathDelimiter(WorkDir[X]) + LCtx.OutFile);
    if not Done then
    begin
      // A chunk stored as it is waits for its turn as the others do: it was
      // written to Output here, ahead of the chunks before it still in the
      // other threads, and decode gave another file with exit 0 (0.9.9ab)
      Input.ReadBuffer(B, B.Size);
      Input.ReadBuffer(I64, I64.Size);
      // 0.9.9au: any size below 0 was the end, and any flag but 0 a chunk stored
      // as it is: with one wrong bit, a short or wrong file with exit code 0
      if (B > 1) or ((I64 < 0) and ((B <> 0) or (I64 <> Low(Int64)))) then
        raise Exception.Create('the input is damaged: the size or the kind of a ' +
          'chunk cannot be right');
      if I64 >= 0 then
      begin
        FStream := TFileStreamEx.Create
          (IncludeTrailingPathDelimiter(WorkDir[X]) +
          IfThen(B = 0, LCtx.InFile, LCtx.OutFile));
        try
          CopyStreamEx(Input, FStream, I64);
        finally
          FStream.Free;
        end;
        if B <> 0 then
        begin
          State[X] := STATE_EXECUTED;
          exit;
        end;
      end
      else
        Done := True;
    end;
    if Done then
      State[X] := STATE_DONE
    else
      State[X] := STATE_READY;
    if not Done then
      Tasks[X].Start;
  end;

begin
  Init(ParamArg, @LCtx, True);
  SetLength(WorkDir, Options.Threads);
  SetLength(Tasks, Options.Threads);
  SetLength(State, Options.Threads);
  SetLength(TFSArr, Options.Threads);
  for I := Low(Tasks) to High(Tasks) do
  begin
    // 0.9.9k: a temporary folder of Cleanup's (it was in the current
    // folder, and a cancel left it there)
    WorkDir[I] := ExcludeTrailingPathDelimiter(CleanupTempName('execute',
      True));
    CreateDir(WorkDir[I]);
    Tasks[I] := TTask.Create(I, IntPtr(@LCtx), IntPtr(@WorkDir[I]),
      IntPtr(@State[I]));
    Tasks[I].Perform(ExecThread);
  end;
  ChunkNo := 0;
  First := True;
  Done := False;
  try
    while State[0] <> STATE_DONE do
    begin
      if First then
      begin
        for I := Low(Tasks) to High(Tasks) do
          Load(I);
        First := False;
      end;
      for I := Low(Tasks) to High(Tasks) do
      begin
        Tasks[I].Wait;
        if State[I] = STATE_DONE then
          continue;
        S := IncludeTrailingPathDelimiter(WorkDir[I]) + LCtx.OutFile;
        // 0.9.9au: it said "Stream write error"
        if State[I] <> STATE_EXECUTED then
          raise Exception.CreateFmt('execute: the program %s failed on chunk ' +
            '%d', [ParamArg[0], ChunkNo]);
        // as in Encode: no chunk is empty, and without {stdout} the output
        // was an empty file with exit code 0 (0.9.9au)
        if FileSizeOf(S) <= 0 then
          raise Exception.CreateFmt('execute: the program %s gave no output ' +
            'for chunk %d: check how it returns it, {stdout} or [fileout]',
            [ParamArg[0], ChunkNo]);
        Inc(ChunkNo);
        SStream := TFileStreamEx.Create(S);
        try
          CopyStreamEx(SStream, Output, SStream.Size);
        finally
          SStream.Free;
        end;
        Load(I);
      end;
    end;
    WaitForAll(Tasks);
  finally
    // 0.9.9au: after an error the others still run, in the folders deleted here
    WaitForAll(Tasks);
    FreeTasks(Tasks, WorkDir);
  end;
end;

end.
