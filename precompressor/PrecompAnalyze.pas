unit PrecompAnalyze;

// ytool analyze: which -m to use on a file or folder, measured.
//
// Each codec is tried in a precomp subprocess of its own (the precomp
// pipeline assumes one run per process: a second Encode() in the same process
// ended in an access violation), several at once. What is compared is what a
// user keeps: the size after the final compressor (-l#, fast-lzma2), against
// the same file with no codec. Until 0.9.9b analyze compared the size of the
// .ytp itself, which GROWS when a codec works (it holds the unpacked
// streams): on a file of 200 deflate streams it said "No codec improved this
// file".

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  Utils, Cleanup, CliUI, PrecompHelp, PrecompSurvey,
  SysUtils, DirUtils, Classes, Process, Math, StrUtils;

procedure PrintHelp;
procedure RunAnalyze(const InputPath: String; const Flags: TArray<String>);

implementation

{$IFNDEF MSWINDOWS}
uses
  BaseUnix, Unix;
{$ENDIF}

{$IFDEF MSWINDOWS}
// declared here: the Windows unit would hide SysUtils' DeleteFile/FindClose
function GetDiskFreeSpaceExW(Dir: PWideChar; Avail, Total, Free: PQWord)
  : LongBool; stdcall; external 'kernel32.dll';
{$ENDIF}

// 0.9.9p: free bytes where Path is, -1 if not known
function FreeBytes(const Path: String): Int64;
{$IFDEF MSWINDOWS}
var
  Avail, Total, Free: QWord;
begin
  if GetDiskFreeSpaceExW(PWideChar(UnicodeString(Path)), @Avail, @Total, @Free)
  then
    Result := Int64(Avail)
  else
    Result := -1;
end;
{$ELSE}
var
  St: TStatfs;
begin
  if fpStatFS(PChar(Path), @St) = 0 then
    Result := Int64(St.bavail) * Int64(St.bsize)
  else
    Result := -1;
end;
{$ENDIF}

const
  // Above this, the trials run on samples instead of the whole input (-full:
  // the whole file or folder): one of each kind of data PrecompSurvey finds,
  // and one of the rest.
  SampleLimit: Int64 = 64 * 1024 * 1024;
  SampleOf: array [TDataKind] of Int64 = (32 * CellSize, 32 * CellSize,
    24 * CellSize, 12 * CellSize, 16 * CellSize, 48 * CellSize,
    12 * CellSize);
  // a codec's run on a sample is stopped after this, if it also takes this
  // many times what no codec takes
  // a deflate stream longer than this is not tried on samples
  LongestTried: Int64 = 1024 * CellSize;
  SlowSeconds = 30;
  SlowTimes = 4;
  DefaultLevel = 3;

type
  // a trial's run on one of the samples
  TPart = record
    OutPath: String;
    Proc: TProcess;
    Log: AnsiString;
    Started, Done, Ok, TooSlow, NotTried: Boolean;
    StartTime: TDateTime;
    Seconds: Double;
    OutSize: Int64;
    Processed, Found: Integer;
  end;

  TSample = record
    Path: String;
    Mixed: Boolean;            // of a whole input: any kind may be in it
    Seen: TDataKinds;          // what starts in it
    Unknown: Boolean;          // or it may have data with no signature
    Size, Stands: Int64;       // its bytes, and those of the input it is for
  end;

  TTrial = record
    Name: String;              // what the report calls it
    Method: String;            // -m value, '' for none
    Group: String;             // the codec's group (CodecTable)
    Extra: TArray<String>;     // more precomp options (-dd)
    OwnFinal: Boolean;         // Extra has its final stage (-zsp..), not -l#
    Restored: Boolean;         // its .ytp decoded back to the input
    DecodeSeconds: Double;
    Parts: TArray<TPart>;      // one for each of Samples
    Log: AnsiString;
    Done, Ok, TooSlow: Boolean;
    Seconds: Double;
    Gain: Int64;               // what it saves with -osrep, if only so
    OutSize: Int64;            // on the whole input: each part's, by what
    Processed, Found: Integer; // its sample stands for
  end;

  TTrials = TArray<TTrial>;

var
  SelfExe, WorkDir, LevelArg, ThreadsArg: String;
  // -c# for streams longer than precomp's 16 MB at a time, which it would not
  // find; '' if none is
  ChunkArg: String;
  Samples: TArray<TSample>;
  // of a sampled input, the bytes no sample stands for: counted as they are
  Untried: Int64;
  // -m given: what it names is tried on every sample
  Asked: Boolean;

function HasFlag(const Flags: TArray<String>; const Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(Flags) to High(Flags) do
    if SameText(Flags[I], Name) then
      exit(True);
end;

// The first flag starting with Prefix, or ''.
function FlagValue(const Flags: TArray<String>; const Prefix: String): String;
var
  I: Integer;
begin
  Result := '';
  for I := Low(Flags) to High(Flags) do
    if Flags[I].StartsWith(Prefix, False) then
      exit(Flags[I]);
end;

// Bytes from Src to Dst, Count of them, read as they come: a folder's stream
// gives a few bytes at a time (a name, a size) and cannot seek.
procedure CopyBytes(Src, Dst: TStream; Count: Int64);
const
  N = 1 shl 20;
var
  Buf: TBytes;
  R: Integer;
begin
  SetLength(Buf, N);
  while Count > 0 do
  begin
    R := Src.Read(Buf[0], Min(Count, N));
    if R <= 0 then
      raise EReadError.Create('analyze: the input ended before its size');
    if Assigned(Dst) then
      Dst.WriteBuffer(Buf[0], R);
    Dec(Count, R);
  end;
end;

// The pieces of each kind of data into a file of their own, in one pass from
// start to end (a folder's stream cannot seek; a file's can).
procedure WriteSamples(Src: TStream; Size: Int64; Seeks: Boolean;
  const Pieces: array of TPieces; const Names: array of String);
var
  Next: array of Integer;
  Outs: array of TFileStream;
  Buf: TBytes;
  At, Stop, From: Int64;
  Q: TPiece;
  I, R: Integer;
begin
  SetLength(Next, Length(Pieces));
  SetLength(Outs, Length(Pieces));
  SetLength(Buf, 1 shl 20);
  try
    for I := 0 to High(Pieces) do
      Outs[I] := TFileStream.Create(Names[I], fmCreate);
    At := 0;
    while True do
    begin
      // up to where the pieces that hold At change
      Stop := Size;
      From := Size;
      for I := 0 to High(Pieces) do
      begin
        while (Next[I] < Length(Pieces[I])) and
          (Pieces[I][Next[I]].Stop <= At) do
          Inc(Next[I]);
        if Next[I] < Length(Pieces[I]) then
        begin
          Q := Pieces[I][Next[I]];
          From := Min(From, Max(Q.Start, At));
          Stop := Min(Stop, IfThen(Q.Start > At, Q.Start, Q.Stop));
        end;
      end;
      if From >= Size then
        break;
      if (From > At) and Seeks then
      begin
        Src.Seek(From - At, soCurrent);
        At := From;
        continue;
      end;
      while At < Stop do
      begin
        R := Src.Read(Buf[0], Min(Int64(Length(Buf)), Stop - At));
        if R <= 0 then
          raise EReadError.Create('analyze: the input ended before its size');
        for I := 0 to High(Pieces) do
          if (Next[I] < Length(Pieces[I])) and
            (Pieces[I][Next[I]].Start <= At) then
            Outs[I].WriteBuffer(Buf[0], R);
        Inc(At, R);
      end;
    end;
  finally
    for I := 0 to High(Outs) do
      Outs[I].Free;
  end;
end;

procedure AddSample(const Path: String; Stands: Int64; Mixed: Boolean = True;
  Seen: TDataKinds = []; Unknown: Boolean = True);
var
  S: TSample;
begin
  S.Path := Path;
  S.Size := FileSize(Path);
  S.Stands := Stands;
  S.Mixed := Mixed;
  S.Seen := Seen;
  S.Unknown := Unknown;
  if S.Size > 0 then
    Insert(S, Samples, Length(Samples))
  else
    Inc(Untried, Stands);
end;

function SameContent(const A, B: String): Boolean;
const
  N = 1 shl 20;
var
  FA, FB: TFileStream;
  BA, BB: TBytes;
  RA, RB: Integer;
begin
  Result := False;
  if not(FileExists(A) and FileExists(B)) then
    exit;
  FA := TInputFile.Create(A, fmOpenRead or fmShareDenyNone);
  FB := TInputFile.Create(B, fmOpenRead or fmShareDenyNone);
  try
    if FA.Size <> FB.Size then
      exit;
    SetLength(BA, N);
    SetLength(BB, N);
    repeat
      RA := FA.Read(BA[0], N);
      RB := FB.Read(BB[0], N);
      if (RA <> RB) or not CompareMem(@BA[0], @BB[0], RA) then
        exit;
    until RA = 0;
    Result := True;
  finally
    FA.Free;
    FB.Free;
  end;
end;

// The trials' files, then the folder (it holds no subfolders).
procedure RemoveWorkDir;
var
  SR: TSearchRec;
begin
  if FindFirst(WorkDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then
        DeleteFile(WorkDir + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(WorkDir));
end;

function NewTrial(const Name, Method: String; const Extra: TArray<String>)
  : TTrial;
begin
  Result := Default(TTrial);
  Result.Name := Name;
  Result.Method := Method;
  Result.Extra := Extra;
end;

// Whether a codec of this group can find something in the sample. Trying each
// codec on each sample took minutes, mostly to find nothing. A group with a
// signature needs it there, the others need data nothing else explains; one
// not named here (a plugin) is tried on all.
function Suits(const Group: String; const S: TSample): Boolean;
begin
  if S.Mixed or Asked or (Group = '') then
    exit(True);
  if Group = 'unity' then
    Result := dkUnity in S.Seen
  else if (Group = 'fsb') or (Group = 'flacfile') then
    Result := dkAudio in S.Seen
  else if (Group = 'zstd') or (Group = 'lz4f') or (Group = 'lzip') then
    Result := dkOther in S.Seen
  else if Group = 'jpeg' then
    Result := dkImage in S.Seen
  else if Group = 'deflate' then
    Result := S.Unknown or (S.Seen * [dkDeflate, dkImage] <> [])
  else if (Group = 'wav') or (Group = 'mpa') then
    Result := S.Unknown or (dkAudio in S.Seen)
  else if (Group = 'lz4') or (Group = 'lzo') or (Group = 'lzma') or
    (Group = 'oodle') then
    Result := S.Unknown
  else
    Result := True;
end;

procedure Drain(var T: TPart);
var
  Buf: array [0 .. 65535] of AnsiChar;
  Chunk: AnsiString;
  N: Integer;
begin
  while T.Proc.Output.NumBytesAvailable > 0 do
  begin
    N := T.Proc.Output.Read(Buf, Min(SizeOf(Buf),
      T.Proc.Output.NumBytesAvailable));
    if N <= 0 then
      break;
    SetString(Chunk, PAnsiChar(@Buf[0]), N);
    T.Log := T.Log + Chunk;
  end;
end;

procedure StartPart(const T: TTrial; var Q: TPart; Index, Sample: Integer);
var
  I: Integer;
begin
  Q.OutPath := WorkDir + 'trial' + Index.ToString + '_' + Sample.ToString +
    '.ytp';
  Q.Proc := TProcess.Create(nil);
  Q.Proc.Executable := SelfExe;
  Q.Proc.Parameters.Add('precomp');
  if T.Method <> '' then
    Q.Proc.Parameters.Add('-m' + T.Method);
  for I := Low(T.Extra) to High(T.Extra) do
    Q.Proc.Parameters.Add(T.Extra[I]);
  if not T.OwnFinal then
    Q.Proc.Parameters.Add(LevelArg);
  if ChunkArg <> '' then
    Q.Proc.Parameters.Add(ChunkArg);
  Q.Proc.Parameters.Add(ThreadsArg);
  Q.Proc.Parameters.Add(Samples[Sample].Path);
  Q.Proc.Parameters.Add(Q.OutPath);
  // One pipe for both: precomp's summary goes to whichever it likes.
  Q.Proc.Options := [poUsePipes, poStderrToOutPut];
  Q.StartTime := Now;
  {$IFDEF UNIX}StartProcess(Q.Proc){$ELSE}Q.Proc.Execute{$ENDIF};
  Q.Started := True;
end;

procedure FinishPart(var T: TPart);
var
  P: Integer;
  S: String;
begin
  Drain(T);
  T.Seconds := (Now - T.StartTime) * 86400;
  T.Ok := (T.Proc.ExitStatus = 0) and not T.TooSlow and FileExists(T.OutPath);
  // "Streams: 200 / 200 (32.95%)": processed / found
  P := Pos('Streams: ', T.Log);
  if P > 0 then
  begin
    S := Copy(T.Log, P + 9, 40);
    T.Processed := StrToIntDef(Trim(Copy(S, 1, Pos('/', S) - 1)), 0);
    S := Copy(S, Pos('/', S) + 1, 40);
    T.Found := StrToIntDef(Trim(Copy(S, 1, Pos('(', S) - 1)), 0);
  end;
  if T.Ok then
    T.OutSize := FileSize(T.OutPath);
  T.Proc.Free;
  T.Proc := nil;
  T.Done := True;
end;

// All its parts are done: the trial is their sum, each size by the part of
// the input its sample stands for. A part not tried is as with no codec
// (Base).
procedure FinishTrial(var T: TTrial; const Base: TTrial);
var
  I: Integer;
  Size: Double;
begin
  Size := 0;
  T.Ok := True;
  for I := 0 to High(T.Parts) do
    with T.Parts[I] do
    begin
      if NotTried then
      begin
        OutSize := Base.Parts[I].OutSize;
        Seconds := Base.Parts[I].Seconds;
      end
      else if not Ok then
      begin
        T.Ok := False;
        T.TooSlow := T.TooSlow or TooSlow;
        T.Log := Log;
      end;
      Size := Size + OutSize * (Samples[I].Stands / Samples[I].Size);
      T.Seconds := T.Seconds + Seconds;
      Inc(T.Processed, Processed);
      Inc(T.Found, Found);
    end;
  T.OutSize := Round(Size) + Untried;
end;

// Runs every trial on every sample, Jobs processes at a time.
// Codecs: they are the codecs one by one, T[0] with none.
procedure RunTrials(var T: TTrials; Jobs: Integer; Codecs: Boolean;
  const What: String);
var
  I, J, Running, DoneCount, Left: Integer;
  Busy: Boolean;
begin
  for I := Low(T) to High(T) do
  begin
    SetLength(T[I].Parts, Length(Samples));
    for J := 0 to High(Samples) do
      if Codecs and not Suits(T[I].Group, Samples[J]) then
      begin
        T[I].Parts[J].Started := True;
        T[I].Parts[J].Done := True;
        T[I].Parts[J].NotTried := True;
      end;
  end;
  DoneCount := 0;
  Running := 0;
  while DoneCount < Length(T) do
  begin
    Busy := False;
    for I := Low(T) to High(T) do
      for J := 0 to High(Samples) do
        if (Running < Jobs) and not T[I].Parts[J].Started then
        begin
          StartPart(T[I], T[I].Parts[J], I, J);
          Inc(Running);
          Busy := True;
        end;
    for I := Low(T) to High(T) do
    begin
      if T[I].Done then
        continue;
      Left := Length(Samples);
      for J := 0 to High(Samples) do
        with T[I].Parts[J] do
        begin
          if Started and not Done then
          begin
            Drain(T[I].Parts[J]);
            if not Proc.Running then
            begin
              // ended by a cancel: it did not fail (ends here if there is one)
              if Proc.ExitStatus <> 0 then
                CleanupWaitIfCancelled;
              FinishPart(T[I].Parts[J]);
              Dec(Running);
              Busy := True;
            end
            else if Codecs and not Asked and (I > 0) and not TooSlow and
              T[0].Parts[J].Done and ((Now - StartTime) * 86400 > Max(
              SlowSeconds, SlowTimes * T[0].Parts[J].Seconds)) then
            begin
              TooSlow := True;
              Proc.Terminate(1);
            end;
          end;
          if Done then
            Dec(Left);
        end;
      if Left = 0 then
      begin
        T[I].Done := True;
        Inc(DoneCount);
      end;
    end;
    if UIIsTTY then
      UIStatus(Format('%s: %d of %d', [What, DoneCount, Length(T)]));
    if not Busy then
      Sleep(10);
  end;
  CleanupWaitIfCancelled;
  if UIIsTTY then
    UIStatusClear;
  for I := Low(T) to High(T) do
    FinishTrial(T[I], T[0]);
end;

function Pct(Size, Base: Int64): String;
begin
  if Base <= 0 then
    exit('');
  // FPC's Format has no '+' flag; a change under 0.05% is 0.0%, unsigned
  Result := Format('%.1f%%', [Abs(Size - Base) / Base * 100]);
  if Result = '0.0%' then
    exit;
  if Size > Base then
    Result := '+' + Result
  else
    Result := '-' + Result;
  if Size < Base then
    Result := UIGreen(Result)
  else if Size > Base then
    Result := UIRed(Result);
end;

procedure Row(const Name, Streams, Size, Change, Time: String);
begin
  WriteLine('  ' + UIPad(Name, 22) + UIPad(Streams, 14) + UIPad(Size, 12) +
    UIPad(Change, 10) + Time);
end;

function CodecAvailable(const Codecs: TArray<TCodecInfo>;
  const Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(Codecs) to High(Codecs) do
    if Codecs[I].Name = Name then
      exit(Codecs[I].Available);
end;

// A trial that took far longer than no codec at all: POA, PJA, preflate on
// some inputs. Balanced keeps it only when it gains 5% or more.
function IsSlow(const T, Base: TTrial): Boolean;
begin
  Result := T.Seconds > 4 * Base.Seconds + 2;
end;

// The -m and options of the trials Idx points to, joined: 'png+preflate'
// and 'zlib' give 'png+preflate+zlib', -d1 once. NoSlow: leave out a slow
// Mode 0 (fast): no slow codec; 1 (balanced): a slow one only if it gains
// 5% or more; 2 (max): all of them.
procedure Combine(const Trials: TTrials; const Idx, Alt: array of Integer;
  const Base: TTrial; Mode: Integer; out M: String;
  out X: TArray<String>);
var
  I, J, K: Integer;
  Joined: TStringList;
  P: TArray<String>;
begin
  M := '';
  X := nil;
  Joined := TStringList.Create;
  try
    for I := Low(Idx) to High(Idx) do
    begin
      K := Idx[I];
      // balanced: a slow best codec that gains under 5% gives way to the
      // group's quick one (Alt), if that one is not slow too
      if (Mode = 1) and IsSlow(Trials[K], Base) and
        (Max(Base.OutSize - Trials[K].OutSize, Trials[K].Gain) <
        Base.OutSize div 20) then
        K := Alt[I];
      with Trials[K] do
      begin
        // (one that gains 5% or more was left out of balanced too, until
        // 0.9.9an: zlib at -29% beside zeros, which pack in no time)
        if IsSlow(Trials[K], Base) and ((Mode = 0) or (Mode = 1) and
          (Max(Base.OutSize - OutSize, Gain) < Base.OutSize div 20)) then
          continue;
        P := Method.Split(['+']);
        for J := Low(P) to High(P) do
          if Joined.IndexOf(P[J]) < 0 then
            Joined.Add(P[J]);
        for J := Low(Extra) to High(Extra) do
          if IndexStr(Extra[J], X) < 0 then
            Insert(Extra[J], X, Length(X));
      end;
    end;
    for I := 0 to Joined.Count - 1 do
      M := M + IfThen(M <> '', '+', '') + Joined[I];
  finally
    Joined.Free;
  end;
end;

// What the user types for a trial.
function Command(const T: TTrial): String;
var
  I: Integer;
begin
  Result := 'ytool precomp';
  if T.Method <> '' then
    Result := Result + ' -m' + T.Method;
  if ChunkArg <> '' then
    Result := Result + ' ' + ChunkArg;
  for I := Low(T.Extra) to High(T.Extra) do
    Result := Result + ' ' + T.Extra[I];
  if not T.OwnFinal then
    Result := Result + ' ' + LevelArg;
  Result := Result + ' input output';
end;

// The time on the whole input, from the samples', rounded.
function Estimate(const T: TTrial; RealSize, InSize: Int64): String;
var
  Secs: Int64;
begin
  Secs := Round(T.Seconds * (RealSize / Max(InSize, 1)));
  if Secs < 120 then
    Result := Format('%d s', [Max(Secs, 1)])
  else if Secs < 7200 then
    Result := Format('%d min', [Round(Secs / 60)])
  else
    Result := Format('%.1f h', [Secs / 3600]);
  Result := Format('on all of it, about %s with %s', [Result, ThreadsArg]);
end;

// T's .ytp decode to their samples, byte for byte.
function Decodes(const T: TTrial; Index: Integer; out Seconds: Double)
  : Boolean;
var
  Restored: String;
  T0: TDateTime;
  I: Integer;
begin
  Result := True;
  Seconds := 0;
  for I := 0 to High(Samples) do
  begin
    T0 := Now;
    Restored := WorkDir + 'restored' + Index.ToString + '.bin';
    with TProcess.Create(nil) do
      try
        Executable := SelfExe;
        Parameters.Add('decode');
        Parameters.Add(ThreadsArg);
        Parameters.Add(T.Parts[I].OutPath);
        Parameters.Add(Restored);
        Options := [poWaitOnExit, poNoConsole];
        Execute;
      finally
        Free;
      end;
    // a cancel cuts it short: no reason to call the .ytp damaged
    CleanupWaitIfCancelled;
    Seconds := Seconds + (Now - T0) * 86400;
    Result := SameContent(Samples[I].Path, Restored) and Result;
    DeleteFile(Restored);
  end;
end;

// Of the trials whose name starts with Prefix, the smallest; a later one
// (with more work: -dd, codecs) only if it saves 0.1% or more. The first is
// the plain one: the order they were added in.
function Pick(const F: TTrials; const Prefix: String): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := Low(F) to High(F) do
    if F[I].Ok and F[I].Name.StartsWith(Prefix) then
      if (Result < 0) or (F[I].OutSize < F[Result].OutSize -
        F[Result].OutSize div 1000) then
        Result := I;
end;

function HasTrial(const F: TTrials; const Prefix: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(F) to High(F) do
    if F[I].Name.StartsWith(Prefix) then
      exit(True);
end;

// One of the combinations shown: the picked fast and balanced, and max.
function Kept(const T: TTrial; I, Bal, Fst, Mx: Integer): Boolean;
begin
  if T.Name.StartsWith('balanced') then
    Result := I = Bal
  else if T.Name.StartsWith('fast') then
    Result := I = Fst
  else
    Result := I = Mx;
end;

procedure RunAnalyze(const InputPath: String; const Flags: TArray<String>);
var
  Whole: TPieces;
  Far: Double;
  FarNote, About: String; // sizes on the whole input, worked out from the samples
  Codecs: TArray<TCodecInfo>;
  Only: TStringList;
  Trials, Final: TTrials;
  Base: TTrial;
  Groups, HidGroups, Hints, Skipped, Silent, Unrebuilt, Unknown: TStringList;
  RealSize, InSize, FreeRoom, Need: Int64;
  I, J, Jobs, Threads, Level: Integer;
  Sampled, Verbose, IsFolder: Boolean;
  Folder: TDirInputStream;
  FolderFiles: Integer;
  S, M, FastFinal: String;
  BalFinals, MaxFinals: TArray<String>;
  X: TArray<String>;
  BestIdx, FastIdx, HidIdx, AllIdx, AllAlt: TArray<Integer>;
  Gain: Int64;
  Bal, Main, Fst, Mx: Integer;
  AllRestored: Boolean;

  // precomp finds a stream only if it fits in what it reads at a time
  procedure SetChunk(Longest: Int64);
  var
    Chunk: Integer;
  begin
    Chunk := 16;
    while (Int64(Chunk) * CellSize < Longest) and (Chunk < 512) do
      Chunk := Chunk * 2;
    // precomp holds that for each thread, and one more: half the memory at
    // most with its -t50p; a 32-bit one has 1 GB for them, here with -t#
    while (Chunk > 32) and (Int64(CPUCores div 2 + 1) * Chunk * CellSize >
      GetTotalSystemMemory div 2) do
      Chunk := Chunk div 2;
{$IFDEF CPU32}
    while (Chunk > 16) and ((StrToIntDef(Copy(ThreadsArg, 3, 9), CPUCores) +
      1) * Chunk > 1024) do
      Chunk := Chunk div 2;
{$ENDIF}
    if Chunk > 16 then
    begin
      ChunkArg := '-c' + Chunk.ToString + 'mb';
      WriteLine(UIDim(Format('  a stream or file is %s long: %s, or precomp ' +
        '(16 MB at a time) does not find it', [UISize(Longest), ChunkArg])));
    end;
  end;

  // An input tried whole: only its longest stream is looked for.
  procedure LookForLong;
  var
    Survey: TSurvey;
    Input: TStream;
  begin
    if (Length(Samples) <> 1) or (Samples[0].Size <= LongStream) then
      exit;
    Survey := nil;
    Input := TInputFile.Create(Samples[0].Path, fmOpenRead or fmShareDenyNone);
    try
      Survey := TSurvey.Create(Input, Samples[0].Size);
      SetChunk(Survey.Longest);
    finally
      Survey.Free;
      Input.Free;
    end;
  end;

  // 0.9.9an: what is where, then a sample of each kind and one of the rest.
  // The input is read twice; the second time only the pieces, if it seeks.
  procedure TakeSamples;
  var
    Survey: TSurvey;
    Input: TStream;
    K: TDataKind;
    Taken: array of TKindSample;
    Pieces: array of TPieces;
    Names: array of String;
    Kinds, Rest: String;
    N: Integer;
    Size, MostLong: Int64;

    procedure Open;
    begin
      if IsFolder then
      begin
        if not Assigned(Folder) then
          Folder := TDirInputStream.Create(InputPath);
        if Folder.TotalSize <> RealSize then
          raise EReadError.Create('analyze: the folder changed meanwhile');
        Input := Folder;
      end
      else
        Input := TInputFile.Create(InputPath, fmOpenRead or fmShareDenyNone);
    end;

    procedure Close;
    begin
      FreeAndNil(Input);
      Folder := nil;
    end;

  begin
    Survey := nil;
    Input := nil;
    if UIIsTTY then
      UIStatus('Looking for the kinds of data in it');
    try
      Open;
      Survey := TSurvey.Create(Input, RealSize);
      Close;
      Far := Survey.FarRepeats;
      // a stream has to be whole: over 192 MB, only with plenty of room for
      // its trials, each of which may be a few times as large
      MostLong := 4 * SampleOf[dkLong];
      Size := FreeBytes(WorkDir) div 16;
      MostLong := EnsureRange(Size, MostLong, LongestTried);
      Kinds := '';
      Rest := '';
      N := 0;
      for K := Low(TDataKind) to High(TDataKind) do
      begin
        SetLength(Taken, N + 1);
        Taken[N] := Survey.Sample(K, SampleOf[K], MostLong);
        if Taken[N].Stands = 0 then
          continue;
        SetLength(Pieces, N + 1);
        SetLength(Names, N + 1);
        Pieces[N] := Taken[N].Pieces;
        Names[N] := WorkDir + 'sample' + N.ToString + '.bin';
        if K = dkRest then
          Rest := KindNames[K] + ' ' + UISize(Taken[N].Stands)
        else
          Kinds := Kinds + KindNames[K] + ' ' + UISize(Taken[N].Stands) +
            ', ';
        Inc(N);
      end;
      if Rest = '' then
        SetLength(Kinds, Length(Kinds) - 2);
      Open;
      WriteSamples(Input, RealSize, not IsFolder, Pieces, Names);
      Close;
      for N := 0 to High(Names) do
        AddSample(Names[N], Taken[N].Stands, False, Taken[N].Seen,
          Taken[N].Unknown);
      if UIIsTTY then
        UIStatusClear;
      WriteLine(UIDim('  where each kind of data is: ' + Kinds + Rest));
      SetChunk(Survey.Longest);
    finally
      if UIIsTTY then
        UIStatusClear;
      if Assigned(Input) then
        Close;
      Survey.Free;
    end;
    Size := 0;
    for N := 0 to High(Samples) do
      Inc(Size, Samples[N].Size);
    if Samples = nil then
      raise Exception.CreateFmt('its streams are over %s, too long to try ' +
        'on samples: analyze -full (precomp needs %s for them)',
        [UISize(MostLong), ChunkArg]);
    WriteLine(UIDim(Format('  tried on samples of each (%s in all), counted ' +
      'by what they stand for; -full: the whole %s, slower', [UISize(Size),
      IfThen(IsFolder, 'folder', 'file')])));
    if Untried > 0 then
      WriteLine(UIYellow('  not tried: ') + Format('%s in streams ' +
        'over %s, counted as they are; -full tries them', [UISize(Untried),
        UISize(MostLong)]));
  end;

begin
  Samples := nil;
  ChunkArg := '';
  Untried := 0;
  Asked := FlagValue(Flags, '-m') <> '';
  Far := 0;
  // 0.9.9n: a folder too ("analyze takes one file" in 0.9.9k to 0.9.9m)
  IsFolder := DirectoryExists(InputPath);
  if not(IsFolder or FileExists(InputPath)) then
    raise Exception.CreateFmt('file not found: %s', [InputPath]);
  Folder := nil;
  if IsFolder then
  begin
    // "no files in ..." for an empty folder, as precomp says it
    Folder := TDirInputStream.Create(InputPath);
    RealSize := Folder.TotalSize;
    FolderFiles := Folder.FileCount;
  end
  else
    RealSize := FileSize(InputPath);
  if RealSize = 0 then
  begin
    WriteLine('Empty file, nothing to analyze.');
    Folder.Free;
    exit;
  end;
  SelfExe := ExpandFileName(ParamStr(0));
  Verbose := HasFlag(Flags, '-v');
  S := FlagValue(Flags, '-l');
  Level := DefaultLevel;
  if S <> '' then
    Level := EnsureRange(StrToIntDef(Copy(S, 3, 2), DefaultLevel), 1, 10);
  LevelArg := '-l' + Level.ToString;
  // 0.9.9s: with zpaq-std, the codecs are compared after -zsp unless -l# is
  // given: after -l3 unpacked pixels or audio looked like a loss (30 PNGs:
  // preflate +0.2% after -l3, -43% after -zsp), and a fast-lzma2 ranking
  // chose codecs for a zpaq-std recommendation
  // fast: fast-lzma2, which also decodes fast (zpaq-std decodes as slowly as
  // it compresses); -l6 unless -l# is given (30 PNGs: 21.8 MB with -l6, 29.8
  // with -l3, in about the same time)
  FastFinal := IfThen(S = '', '-l6', LevelArg);
  if (S = '') and ZspAvailable then
    LevelArg := '-zsp';
  // Trials run side by side, each with its share of the CPUs.
  Jobs := EnsureRange(CPUCores div 4, 1, 8);
  ThreadsArg := FlagValue(Flags, '-t');
  Threads := Max(1, CPUCores div Jobs);
  if ThreadsArg = '' then
    ThreadsArg := '-t' + Threads.ToString;

  Only := TStringList.Create;
  Groups := TStringList.Create;
  HidGroups := TStringList.Create;
  Hints := TStringList.Create;
  Skipped := TStringList.Create;
  Silent := TStringList.Create;
  Unrebuilt := TStringList.Create;
  Unknown := TStringList.Create;
  // 0.9.9k: in Cleanup's list (a cancel deletes it), in the system's
  // temporary folder as before
  WorkDir := IncludeTrailingPathDelimiter(GetTempDir) + 'ytool_' +
    GetProcessID.ToString + '_' + IntToHex(Random($7FFFFFFF), 8) +
    '-analyze' + PathDelim;
  CleanupAddTemp(WorkDir);
  ForceDirectories(WorkDir);
  try
    S := FlagValue(Flags, '-m');
    if S <> '' then
      Only.Text := StringReplace(Copy(S, 3, MaxInt), '+', sLineBreak,
        [rfReplaceAll]);
    // 0.9.9e: -mzzz tried nothing and still recommended "(no codec)"
    Codecs := CodecTable;
    for I := 0 to Only.Count - 1 do
    begin
      J := High(Codecs);
      while (J >= 0) and not SameText(Codecs[J].Name, Only[I]) do
        Dec(J);
      if J < 0 then
        raise Exception.CreateFmt('analyze: unknown codec ''%s'' (ytool help ' +
          'precomp lists them)', [Only[I]]);
    end;

    Sampled := (RealSize > SampleLimit) and not HasFlag(Flags, '-full');
    if IsFolder then
      WriteLine(UIBold('analyze') + ' ' + ExtractFileName(
        ExcludeTrailingPathDelimiter(ExpandFileName(InputPath))) +
        Format(' (folder, %d files, %s)', [FolderFiles, UISize(RealSize)]))
    else
      WriteLine(UIBold('analyze') + ' ' + ExtractFileName(InputPath) + ' (' +
        UISize(RealSize) + ')');
    // 0.9.9p: -full on a large input fills the temporary folder (the
    // folder's copy, and each trial's output, which a codec can make a few
    // times larger): where that is RAM (/tmp on Linux), the machine's
    if (not Sampled) and (RealSize > SampleLimit) then
    begin
      FreeRoom := FreeBytes(WorkDir);
      Need := RealSize * IfThen(IsFolder, 3, 2);
      if (FreeRoom >= 0) and (FreeRoom < Need) then
        if FreeRoom < RealSize * IfThen(IsFolder, 2, 1) then
          raise Exception.CreateFmt('-full needs room for %s and its trials ' +
            'in %s, which has %s free: analyze without -full (samples), or ' +
            'point TMP/TMPDIR to a larger disk', [UISize(RealSize), GetTempDir,
            UISize(FreeRoom)])
        else
          WriteLine(UIDim(Format('  warning: %s has %s free; -full on %s ' +
            'may need about %s', [GetTempDir, UISize(FreeRoom), UISize(RealSize),
            UISize(Need)])));
    end;
    if IsFolder then
    begin
      // -full on a folder over 64 MB: all of it is copied
      if (not Sampled) and (RealSize > SampleLimit) then
        WriteLine(UIDim(Format('  copying the folder into one file to try ' +
          'the codecs on (%s in %s)', [UISize(RealSize), GetTempDir])));
      if not Sampled then
      begin
        Whole := nil;
        SetLength(Whole, 1);
        Whole[0].Stop := RealSize;
        WriteSamples(Folder, RealSize, False, [Whole], [WorkDir +
          'sample.bin']);
        AddSample(WorkDir + 'sample.bin', RealSize);
      end;
    end
    else if not Sampled then
      AddSample(ExpandFileName(InputPath), RealSize);
    if Sampled then
      TakeSamples
    else
      LookForLong;
    About := IfThen(Sampled, 'about ', '');
    InSize := 0;
    for I := 0 to High(Samples) do
      Inc(InSize, Samples[I].Size);
    WriteLine(UIDim(Format('  each codec alone, then compressed with %s; ' +
      'compared with no codec at all', [LevelArg])));
    WriteLine('');

    Codecs := CodecTable;
    Trials := nil;
    Insert(NewTrial('(no codec)', '', nil), Trials, 0);
    for I := Low(Codecs) to High(Codecs) do
    begin
      if (Only.Count > 0) and (Only.IndexOf(Codecs[I].Name) < 0) then
        continue;
      if not Codecs[I].Available then
      begin
        Skipped.Add(Codecs[I].Name);
        continue;
      end;
      // 0.9.9s: -mpng alone only joins a PNG's IDAT chunks; its zlib stream
      // is unpacked one level down (-d1) by zlib or preflate. Alone, png
      // left every PNG as it was (30 PNGs: the same size as no codec).
      if Codecs[I].Name = 'png' then
        Insert(NewTrial('png', 'png+' + IfThen(CodecAvailable(Codecs,
          'preflate'), 'preflate', 'zlib'), ['-d1']), Trials, Length(Trials))
      else
        Insert(NewTrial(Codecs[I].Name, Codecs[I].Name, nil), Trials,
          Length(Trials));
      Trials[High(Trials)].Group := Codecs[I].Group;
    end;
    RunTrials(Trials, Jobs, True, 'Trying codecs');

    Base := Trials[0];
    if not Base.Ok then
      raise Exception.Create('precomp failed on this ' + IfThen(IsFolder, 'folder',
        'file') + ':' + sLineBreak +
        Trim(String(Base.Log)));
    Row(UIBold('codec'), UIBold('streams'), UIBold(About + 'size'), UIBold('vs none'),
      UIBold('time'));
    Row('(no codec)', '', UISize(Base.OutSize), '', Format('%.1f s',
      [Base.Seconds]));

    // Best codec of each group: the one that leaves the smallest file.
    SetLength(BestIdx, 0);
    for I := 1 to High(Trials) do
      with Trials[I] do
      begin
        if not Ok then
        begin
          Unknown.Add(Name);
          Row(Name, IfThen(TooSlow, UIYellow('too slow'), UIRed('failed')), '',
            '', '');
          continue;
        end;
        if Found = 0 then
        begin
          Silent.Add(Name);
          if not Verbose then
            continue;
        end
        else if (Processed = 0) and not Verbose then
        begin
          // 0.9.9n: a row of 0.0% each (TUNIC.tar: 9 of its 11 rows); in
          // one line now, -v shows them as rows
          Unrebuilt.Add(Format('%s (0 of %d)', [Name, Found]));
          if (Found > Processed) and MatchStr(Method, ['zstd', 'lz4', 'lz4hc',
            'lz4f']) then
            Hints.Add(Format('%d of %d %s streams could not be rebuilt with ' +
              'the usual settings: -b searches for theirs (ytool precomp ' +
              '-m%s -b ...)', [Found - Processed, Found, Method, Method]));
          continue;
        end;
        Row(Name, Format('%d / %d', [Processed, Found]), UISize(OutSize),
          Pct(OutSize, Base.OutSize), Format('%.1f s', [Seconds]));
        S := Group;
        // Found but not reproduced: brute force may find the settings.
        if (Found > Processed) and MatchStr(Method, ['zstd', 'lz4', 'lz4hc',
          'lz4f']) then
          Hints.Add(Format('%d of %d %s streams could not be rebuilt with ' +
            'the usual settings: -b searches for theirs (ytool precomp -m%s -b ...)',
            [Found - Processed, Found, Method, Method]));
        // 0.9.9n: at least 0.1% smaller, or it only adds work (TUNIC.tar:
        // preflate at "0.0%" went into the recommendation)
        if (Processed > 0) and (OutSize < Base.OutSize - Base.OutSize div 1000)
        then
        begin
          J := Groups.IndexOf(S);
          if J < 0 then
          begin
            Groups.Add(S);
            SetLength(BestIdx, Groups.Count);
            BestIdx[Groups.Count - 1] := I;
          end
          else if OutSize < Trials[BestIdx[J]].OutSize then
            BestIdx[J] := I;
        end;
      end;
    if Unrebuilt.Count > 0 then
      WriteLine(UIDim('  found, none rebuilt: ' + StringReplace(
        Trim(Unrebuilt.Text), sLineBreak, ', ', [rfReplaceAll])));
    if (Silent.Count > 0) and not Verbose then
      WriteLine(UIDim('  no streams' + IfThen(Sampled, ' in the samples', '') +
        ' for: ' + StringReplace(Trim(Silent.Text),
        sLineBreak, ' ', [rfReplaceAll])));
    if Skipped.Count > 0 then
      WriteLine(UIDim('  not tried, library not found next to ytool: ' +
        StringReplace(Trim(Skipped.Text), sLineBreak, ' ', [rfReplaceAll])));
    WriteLine('');

    // 0.9.9an: the samples cannot show it, the pass over all of it does
    FarNote := '';
    if Far >= 0.02 then
      FarNote := Format('%.0f%% of the %s repeats data more than %s back: ' +
        '-osrep takes it out before the final compressor (not counted here)',
        [Far * 100, IfThen(IsFolder, 'folder', 'file'), UISize(FarFrom)]);

    // 0.9.9ap: a codec that unpacks can leave more after the final compressor
    // alone, and yet pay with -osrep: what it unpacks may repeat far apart and
    // did not when packed (the same bundles for two systems: 33 MB as they
    // are, 51 unpacked, 24 unpacked with -osrep). The best of each such group
    // that rebuilds most of what it finds is tried with -osrep, against the
    // same without it: only what the codec itself saves counts.
    SetLength(HidIdx, 0);
    HidGroups.Clear;
    for I := 1 to High(Trials) do
      with Trials[I] do
        // (one that changes nothing, under 0.1%, has too little to repeat)
        if Ok and (Processed > 0) and (Int64(Processed) * 2 >= Found) and
          (OutSize > Base.OutSize + Base.OutSize div 1000) and
          (Groups.IndexOf(Group) < 0) and MatchStr(Group, ['unity', 'deflate',
          'zstd', 'lz4', 'lz4f', 'lzo', 'lzma', 'lzip', 'oodle']) then
        begin
          J := HidGroups.IndexOf(Group);
          if J < 0 then
          begin
            HidGroups.Add(Group);
            Insert(I, HidIdx, Length(HidIdx));
          end
          else if OutSize < Trials[HidIdx[J]].OutSize then
            HidIdx[J] := I;
        end;

    AllIdx := nil;
    AllAlt := nil;
    if Length(HidIdx) > 0 then
    begin
      // each on its own: one that only loses would go along with one that pays
      Final := nil;
      Combine(Trials, BestIdx, BestIdx, Base, 2, M, X);
      Insert(NewTrial('without', M, X + ['-osrep', '-l9']), Final, 0);
      for I := 0 to High(HidIdx) do
      begin
        AllIdx := BestIdx + [HidIdx[I]];
        Combine(Trials, AllIdx, AllIdx, Base, 2, M, X);
        Insert(NewTrial('with', M, X + ['-osrep', '-l9']), Final,
          Length(Final));
      end;
      for I := 0 to High(Final) do
        Final[I].OwnFinal := True;
      RunTrials(Final, Max(Jobs, 2), False, 'Trying with -osrep');
      AllIdx := HidIdx;
      HidIdx := nil;
      // under 1%: not worth unpacking it all
      if Final[0].Ok then
        for I := 0 to High(AllIdx) do
          if Final[I + 1].Ok and (Final[I + 1].OutSize < Final[0].OutSize -
            Final[0].OutSize div 100) and (Final[I + 1].OutSize <
            Base.OutSize - Base.OutSize div 100) then
          begin
            Trials[AllIdx[I]].Gain := Final[0].OutSize - Final[I + 1].OutSize;
            // 0.9.9as: in the table above it only loses: said why it is used
            // (the sizes are with the codecs that pay alone, if any)
            WriteLine(UIYellow('  with -osrep it pays: ') + Format('%s, %s%s ' +
              'instead of %s (%s, both with %s-osrep -l9)%s', [Trials[AllIdx[I]
              ].Name, About, UISize(Final[I + 1].OutSize),
              UISize(Final[0].OutSize), Pct(Final[I + 1].OutSize,
              Final[0].OutSize), IfThen(Final[0].Method <> '', '-m' +
              Final[0].Method + ' ', ''), IfThen(IsSlow(Trials[AllIdx[I]],
              Base) and (Trials[AllIdx[I]].Gain < Base.OutSize div 20),
              '; slow: only in max', '')]));
            Insert(AllIdx[I], HidIdx, Length(HidIdx));
          end;
      AllIdx := BestIdx + HidIdx;
      if Length(HidIdx) > 0 then
        WriteLine('');
    end;

    // 0.9.9ap: no codec pays: -osrep alone may, on an input tried whole
    // (the pass over a sampled one looked for it)
    if (Groups.Count = 0) and (Length(HidIdx) = 0) and (FarNote = '') and
      not Sampled then
    begin
      Final := nil;
      Insert(NewTrial('osrep', '', ['-osrep']), Final, 0);
      RunTrials(Final, Max(Jobs, 1), False, 'Trying -osrep');
      if Final[0].Ok and (Final[0].OutSize < Base.OutSize - Base.OutSize div 50)
      then
        FarNote := Format('it repeats data far apart: %s instead of %s (%s)',
          [UISize(Final[0].OutSize), UISize(Base.OutSize),
          Pct(Final[0].OutSize, Base.OutSize)]);
    end;

    if (Groups.Count = 0) and (Length(HidIdx) = 0) then
    begin
      // one that failed or was too slow is not known to be of no use
      WriteLine(IfThen(Unknown.Count = 0, 'No codec', 'None of the codecs ' +
        'that ended') + ' makes this ' + IfThen(IsFolder, 'folder', 'file') +
        ' smaller after ' + LevelArg + IfThen((FarNote = '') and
        (Unknown.Count = 0), ': precomp would only add work.', '.'));
      if Sampled and (Unknown.Count = 0) then
        WriteLine(UIDim('  (in the samples; -full tries them on all of it)'));
      if Unknown.Count > 0 then
        WriteLine(UIYellow('  not known: ') + StringReplace(Trim(Unknown.Text),
          sLineBreak, ' ', [rfReplaceAll]) + IfThen(Asked, ' (failed)',
          ' (failed or too slow; analyze -m' + Unknown[0] + ' waits for it)'));
      for I := 0 to Hints.Count - 1 do
        WriteLine(UIYellow('  hint: ') + Hints[I]);
      if FarNote <> '' then
      begin
        // of a sampled input, not measured: said so
        WriteLine('');
        WriteLine(UIBold('Recommended: ') + UICyan('ytool precomp -osrep ' +
          LevelArg + ' input output'));
        WriteLine('  ' + FarNote);
      end;
      exit;
    end;

    // 0.9.9s: three combinations instead of one, each measured and checked.
    // fast: in each group the quickest codec that gains most of what the
    // best one gains, no slow codec, the final stage asked for (-l#);
    // balanced: the best of each group (a slow one only if it gains much),
    // with -dd if it helps, and zpaq-std; max: every best codec, OSREP and
    // zpaq-std with 64 MiB blocks.
    SetLength(FastIdx, Groups.Count);
    for I := 0 to Groups.Count - 1 do
    begin
      FastIdx[I] := BestIdx[I];
      Gain := Base.OutSize - Trials[BestIdx[I]].OutSize;
      for J := 1 to High(Trials) do
        if Trials[J].Ok and (Trials[J].Group = Groups[I]) and
          (Trials[J].Processed > 0) and
          (Base.OutSize - Trials[J].OutSize >= Gain * 7 div 10) and
          (Trials[J].Seconds < Trials[FastIdx[I]].Seconds) then
          FastIdx[I] := J;
    end;
    // 0.9.9s: the final stage is measured too: on TUNIC's samples -l6 left
    // less than -zsp. Each candidate first in the order of preference
    // (fast-lzma2 decodes faster); a later one is kept if it saves 0.1%.
    if ZspAvailable then
    begin
      BalFinals := ['-l9', '-zsp'];
      MaxFinals := ['-l10', '-zsp36'];
    end
    else
    begin
      BalFinals := ['-l9'];
      MaxFinals := ['-l10'];
    end;
    Final := nil;
    // fast: with no codec first (unpacked streams can leave fast-lzma2 more
    // to do than they save), then the quick codecs
    Insert(NewTrial('fast ', '', [FastFinal]), Final, Length(Final));
    Final[High(Final)].OwnFinal := True;
    Combine(Trials, FastIdx, FastIdx, Base, 0, M, X);
    if M <> '' then
    begin
      Insert(NewTrial('fast', M, X + [FastFinal]), Final, Length(Final));
      Final[High(Final)].OwnFinal := True;
    end;
    // balanced: each final stage, without and with -dd
    Combine(Trials, BestIdx, FastIdx, Base, 1, M, X);
    // slow ones that gain under 5% are all there is: better than none
    if M = '' then
      Combine(Trials, BestIdx, FastIdx, Base, 2, M, X);
    if M <> '' then
      for S in BalFinals do
      begin
        // with much repeated far back, -osrep, tried to decode as the rest
        if FarNote <> '' then
        begin
          Insert(NewTrial('balanced', M, X + ['-osrep', S]), Final,
            Length(Final));
          Final[High(Final)].OwnFinal := True;
          continue;
        end;
        Insert(NewTrial('balanced', M, X + [S]), Final, Length(Final));
        Final[High(Final)].OwnFinal := True;
        Insert(NewTrial('balanced -dd', M, X + ['-dd', S]), Final,
          Length(Final));
        Final[High(Final)].OwnFinal := True;
      end;
    // those that pay only with -osrep (HidIdx)
    if Length(HidIdx) > 0 then
    begin
      AllAlt := FastIdx + HidIdx;
      Combine(Trials, AllIdx, AllAlt, Base, 1, M, X);
      // the slow ones stay out of it, unless they are all there is
      if M = '' then
        Combine(Trials, AllIdx, AllAlt, Base, 2, M, X);
      for S in BalFinals do
      begin
        Insert(NewTrial('balanced', M, X + ['-osrep', S]), Final,
          Length(Final));
        Final[High(Final)].OwnFinal := True;
      end;
    end
    else
    begin
      AllIdx := BestIdx;
      AllAlt := FastIdx;
    end;
    // max: every codec, OSREP, each final stage
    Combine(Trials, AllIdx, AllAlt, Base, 2, M, X);
    for S in MaxFinals do
    begin
      Insert(NewTrial('max', M, X + ['-osrep', S]), Final, Length(Final));
      Final[High(Final)].OwnFinal := True;
    end;
    // the most of them at once: each its share of the CPUs
    RunTrials(Final, Min(Length(Final), Max(Jobs, 2)), False,
      'Trying the combinations');
    // balanced: -dd only if it saves 0.1% or more; fast: the codecs only
    // if they save 0.1% or more
    Bal := Pick(Final, 'balanced');
    Fst := Pick(Final, 'fast');
    Mx := Pick(Final, 'max');
    // each one that is kept is checked: its .ytp decodes to the input
    AllRestored := True;
    for I := Low(Final) to High(Final) do
      with Final[I] do
        if Ok and Kept(Final[I], I, Bal, Fst, Mx) then
        begin
          Restored := Decodes(Final[I], I, DecodeSeconds);
          AllRestored := AllRestored and Restored;
        end;
    WriteLine('');
    // the recommendation: balanced, else fast, else max (each checked above)
    if Bal >= 0 then
      Main := Bal
    else if Fst >= 0 then
      Main := Fst
    else
      Main := Mx;
    if Main < 0 then
      raise Exception.Create('precomp failed on every combination: ' +
        Trim(String(Final[0].Log)));
    WriteLine(UIBold('Recommended: ') + UICyan(Command(Final[Main])));
    WriteLine(Format('  ' + About + '%s instead of %s with no codec and %s ' +
      '(%s), %.1f s, decodes in %.1f s%s', [UISize(Final[Main].OutSize), UISize(Base.OutSize),
      LevelArg, Pct(Final[Main].OutSize, Base.OutSize), Final[Main].Seconds,
      Final[Main].DecodeSeconds, IfThen(Sampled, ' on the samples', '')]));
    if Sampled then
      WriteLine(UIDim('  ' + Estimate(Final[Main], RealSize, InSize)));
    WriteLine('');
    WriteLine(UIBold('Other combinations:'));
    for I := Low(Final) to High(Final) do
      with Final[I] do
      begin
        if (I = Main) or not Kept(Final[I], I, Bal, Fst, Mx) then
          continue;
        if not Ok then
        begin
          WriteLine('  ' + UIPad(Trim(Name), 10) + UIRed('failed'));
          continue;
        end;
        if Command(Final[I]) = Command(Final[Main]) then
          continue;
        WriteLine('  ' + UIPad(Trim(Name), 10) + UICyan(Command(Final[I])));
        WriteLine(Format('  %s' + About + '%s (%s), %.1f s, decodes in %.1f s%s',
          [UIPad('', 10), UISize(OutSize), Pct(OutSize, Base.OutSize), Seconds,
          DecodeSeconds, IfThen(Sampled, ' on the samples', '')]));
        if Sampled then
          WriteLine(UIDim('  ' + UIPad('', 10) + Estimate(Final[I], RealSize,
            InSize)));
      end;
    // 0.9.9s: a combination none of whose trials ran is said, not left out
    if Fst < 0 then
      WriteLine('  ' + UIPad('fast', 10) + UIRed('failed'));
    if (Bal < 0) and (Main <> Bal) and HasTrial(Final, 'balanced') then
      WriteLine('  ' + UIPad('balanced', 10) + UIRed('failed'));
    if Mx < 0 then
      WriteLine('  ' + UIPad('max', 10) + UIRed('failed'));
    WriteLine(UIDim('  fast: the quick codecs and ' + FastFinal +
      '; balanced: the best codecs, -dd if it helps, and ' +
      String.Join(' or ', BalFinals) + '; max: all of them, slow ones too, ' +
      '-osrep and ' + String.Join(' or ', MaxFinals) + ' (each the smaller)'));
    if Sampled then
      WriteLine(UIDim('  repeated data far apart (what -dd and -osrep find) ' +
        'shows little in samples: on the whole input they can do better'));
    if FarNote <> '' then
      WriteLine(UIYellow('  hint: ') + FarNote);
    if AllRestored then
      WriteLine(UIGreen('  checked: each one decodes back byte for byte'))
    else
      for I := Low(Final) to High(Final) do
        if Final[I].Ok and not Final[I].Restored and
          Kept(Final[I], I, Bal, Fst, Mx) then
          WriteLine(UIRed('  ' + Trim(Final[I].Name) + ': its .ytp did not decode ' +
            'back to the input: please report this ' + IfThen(IsFolder,
            'folder', 'file')));
    for I := 0 to Hints.Count - 1 do
      WriteLine(UIYellow('  hint: ') + Hints[I]);
  finally
    for I := Low(Trials) to High(Trials) do
      for J := 0 to High(Trials[I].Parts) do
        Trials[I].Parts[J].Proc.Free;
    for I := Low(Final) to High(Final) do
      for J := 0 to High(Final[I].Parts) do
        Final[I].Parts[J].Proc.Free;
    Folder.Free;
    RemoveWorkDir;
    Only.Free;
    Groups.Free;
    HidGroups.Free;
    Hints.Free;
    Skipped.Free;
    Silent.Free;
    Unrebuilt.Free;
    Unknown.Free;
  end;
end;

procedure PrintHelp;
begin
  WriteLine(UIBold('analyze') + ' - which -m to use on a file or folder, ' +
    'measured');
  WriteLine('');
  WriteLine('Usage: ytool analyze [options] input');
  WriteLine('');
  WriteLine('  Tries each codec on input, several at once, and compares what you');
  WriteLine('  keep: the size after the final compressor (-zsp, or -l# if given)');
  WriteLine('  against no codec. Then three combinations, each measured and');
  WriteLine('  checked to decode back:');
  WriteLine('    fast      the quick codecs and -l6 (fast-lzma2 also decodes fast)');
  WriteLine('    balanced  the best codec of each kind, -dd if it helps, and -l9');
  WriteLine('              or -zsp, the smaller (the one recommended)');
  WriteLine('    max       all of them, slow ones too (fsb), -osrep, and -l10 or');
  WriteLine('              -zsp36, the smaller');
  WriteLine('  -mpng is tried as precomp needs it: -mpng+preflate -d1.');
  WriteLine('  Writes nothing. Over 64 MB: it reads all of the input to see where each');
  WriteLine('  kind of data is, and tries the codecs on samples of each kind.');
  WriteLine('  A folder is tried as precomp reads it: all its files, one after');
  WriteLine('  another.');
  HelpSection('Examples');
  WriteLine('  ytool analyze game.pak');
  WriteLine('  ytool analyze GameFolder');
  WriteLine('  ytool analyze -mzlib+preflate+zstd -l9 -full game.pak');
  HelpSection('Options');
  HelpOption('-m<codecs>', 'only these codecs, joined with +');
  HelpOption('-l#', 'compare the codecs after -l# (1-10) instead of -zsp; ' +
    'fast uses it too');
  HelpOption('-full', 'the whole file or folder, not samples');
  HelpOption('-t#', 'threads for each trial', 'a share of the CPUs');
  HelpOption('-v', 'also list the codecs that found no streams');
  WriteLine('');
end;

end.
