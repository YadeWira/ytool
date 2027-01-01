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
function GetProcessTimes(Proc: THandle; Creation, Ended, Kernel, User: PQWord)
  : LongBool; stdcall; external 'kernel32.dll';
{$ENDIF}

// 0.9.9at: the CPU seconds of a process that ended (Windows), or of all those
// waited for so far (Unix: the difference is the last one's)
function ChildCPU(P: TProcess): Double;
{$IFDEF MSWINDOWS}
var
  A, B, K, U: QWord;
begin
  Result := 0;
  if (P <> nil) and GetProcessTimes(P.ProcessHandle, @A, @B, @K, @U) then
    Result := (K + U) / 1E7;
end;
{$ELSE}
var
  T: tms;
begin
  FpTimes(T);
  Result := (T.tms_cutime + T.tms_cstime) / 100;
end;
{$ENDIF}

{$IFDEF UNIX}
const
  TmpFSMagic = $01021994;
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

// 0.9.9au: the same, but where Path is in memory, half of what is free there:
// the runs need the rest.
function RoomFor(const Path: String): Int64;
{$IFDEF UNIX}
var
  St: TStatfs;
{$ENDIF}
begin
  Result := FreeBytes(Path);
{$IFDEF UNIX}
  if (fpStatFS(PChar(Path), @St) = 0) and (UInt32(St.fstype) = TmpFSMagic) then
    Result := Min(Result, GetFreeSystemMemory div 2);
{$ENDIF}
end;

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
  DefaultLevel = 9;
  // 0.9.9au: the runs on the whole input take no longer than this in all
  WholeSeconds = 15 * 60;
  // and a combination with one of the slow codecs, on a sample
  MostSeconds = 5 * 60;

type
  // a trial's run on one of the samples
  TPart = record
    OutPath: String;
    Proc: TProcess;
    Log: AnsiString;
    Started, Done, Ok, TooSlow, NotTried: Boolean;
    StartTime: TDateTime;
    Seconds: Double;
    DecodeSeconds, DecodeCPU: Double;
    OutSize: Int64;
    Unpacked: Int64;           // what its codecs made of it; 0: not known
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
    Inputs: TArray<String>;    // what it runs on, if not the samples
    Whole: Double;             // decoding all of the input, estimated
    Restored: Boolean;         // its .ytp decoded back to the input
    DecodeSeconds: Double;
    Parts: TArray<TPart>;      // one for each of Samples
    Log: AnsiString;
    Done, Ok, TooSlow: Boolean;
    Seconds: Double;
    Gain: Int64;               // what it saves with -osrep, if only so
    OutSize: Int64;            // on the whole input: each part's, by what
    Processed, Found: Integer; // its sample stands for
    Growth: Int64;             // what unpacking adds to the whole input
    Smaller: Boolean;          // too slow: measured on a few MB (TrySmaller)
    Partly: Boolean;           // and some samples counted as with no codec
    Factor: Double;            // FactorOf its codecs
    Most: Double;              // seconds it may take on a sample; 0: any
  end;

  TTrials = TArray<TTrial>;

  // 0.9.9au: codecs run on the whole input, with -osrep and -l9 (the first of
  // them: no codec at all), and how that compares to what the samples said
  TWhole = record
    Method: String;
    Extra: TArray<String>;
    OutSize: Int64;
    Seconds, Factor, TimeFactor: Double;
    Unpacked, Left: Int64;     // before and after -osrep
  end;

var
  SelfExe, WorkDir, LevelArg, ThreadsArg: String;
  // -c# for streams longer than precomp's 16 MB at a time, which it would not
  // find; '' if none is
  ChunkArg: String;
  Samples: TArray<TSample>;
  // of a sampled input, the bytes no sample stands for: counted as they are
  Untried: Int64;
  RunNo: Integer; // each RunTrials has names of its own for its files
  // decode's -t: the one given, else none (decode's own default)
  DecodeThreads: String;
  Startup: Double; // what decode takes on next to nothing
  CopyRate: Double; // bytes a second it writes with nothing to unpack
  // -m given: what it names is tried on every sample
  Asked: Boolean;
  // SlowSeconds and WholeSeconds; the suite sets less, by the environment:
  // YTOOL_ANALYZE_SLOW and YTOOL_ANALYZE_WHOLE
  // and MostSeconds, YTOOL_ANALYZE_MOST
  SlowAfter, WholeMost, MostTime: Double;
  // 0.9.9au: what was run on the whole input: no codec, the codecs that unpack
  // most, and any others; empty if nothing was
  Wholes: TArray<TWhole>;
  Unpackers: TArray<String>; // of Wholes[1], those that unpack much
  // the same as Wholes[1] without those: what -osrep does on its own. OutSize
  // is 0 if it was not run
  Packed0: TWhole;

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

// What the samples' sizes with these codecs are multiplied by: what the whole
// input gave against its samples. Codecs that were not run whole count as the
// ones that unpack most if they have all of those, else as no codec: only
// unpacked data has more in common than its samples show.
function WholeOf(const Method: String): Integer;
var
  I: Integer;
  S: String;
begin
  if Wholes = nil then
    exit(-1);
  for I := 0 to High(Wholes) do
    if Wholes[I].Method = Method then
      exit(I);
  Result := 0;
  if Length(Wholes) > 1 then
  begin
    for S in Unpackers do
      if IndexStr(S, Method.Split(['+'])) < 0 then
        exit;
    Result := 1;
  end;
end;

// Packed0 is what these codecs and options compare with, not Wholes[0].
function ByPacked(const Method: String; const Extra: TArray<String>): Boolean;
begin
  Result := (WholeOf(Method) = 0) and (Packed0.OutSize > 0) and
    (IndexStr('-osrep', Extra) >= 0);
end;

function FactorOf(const Method: String; const Extra: TArray<String>): Double;
begin
  if WholeOf(Method) < 0 then
    Result := 1
  else if ByPacked(Method, Extra) then
    Result := Packed0.Factor
  else
    Result := Wholes[WholeOf(Method)].Factor;
end;

// The error in what a run printed: its last line that is one, else its last.
function ErrorIn(const Log: AnsiString): String;
var
  L: String;
  Found: Boolean;
begin
  Result := '';
  Found := False;
  for L in String(Log).Split([#13, #10]) do
    if (Trim(L) = '') or L.StartsWith('ytool ') or
      L.StartsWith('Processing input: ') then
      continue
    else if (Pos(': ', L) > 1) and (L.StartsWith('Exception') or
      (L[1] = 'E') and (Length(L) > 1) and CharInSet(L[2], ['A' .. 'Z'])) then
    begin
      Result := Trim(L);
      Found := True;
    end
    else if not Found then
      Result := Trim(L);
  if Result = '' then
    Result := 'it ended without a message';
end;

function NewTrial(const Name, Method: String; const Extra: TArray<String>)
  : TTrial;
begin
  Result := Default(TTrial);
  Result.Name := Name;
  Result.Method := Method;
  Result.Extra := Extra;
  Result.Factor := FactorOf(Method, Extra);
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

procedure StartRun(const T: TTrial; var Q: TPart; const Input, OutPath,
  Threads: String);
var
  I: Integer;
begin
  Q.OutPath := OutPath;
  Q.Proc := TProcess.Create(nil);
  Q.Proc.Executable := SelfExe;
  Q.Proc.Parameters.Add('precomp');
  if T.Method <> '' then
    Q.Proc.Parameters.Add('-m' + T.Method);
  for I := Low(T.Extra) to High(T.Extra) do
    Q.Proc.Parameters.Add(T.Extra[I]);
  if not T.OwnFinal then
    Q.Proc.Parameters.Add(LevelArg);
  if (ChunkArg <> '') and (T.Inputs = nil) then
    Q.Proc.Parameters.Add(ChunkArg);
  if Threads <> '' then
    Q.Proc.Parameters.Add(Threads);
  Q.Proc.Parameters.Add(Input);
  Q.Proc.Parameters.Add(Q.OutPath);
  // One pipe for both: precomp's summary goes to whichever it likes.
  Q.Proc.Options := [poUsePipes, poStderrToOutPut];
  Q.StartTime := Now;
  {$IFDEF UNIX}StartProcess(Q.Proc){$ELSE}Q.Proc.Execute{$ENDIF};
  Q.Started := True;
end;

procedure StartPart(const T: TTrial; var Q: TPart; Index, Sample: Integer);
var
  Input: String;
begin
  if T.Inputs <> nil then
    Input := T.Inputs[Sample]
  else
    Input := Samples[Sample].Path;
  StartRun(T, Q, Input, WorkDir + 'trial' + RunNo.ToString + '_' +
    Index.ToString + '_' + Sample.ToString + '.ytp', ThreadsArg);
end;

// The sizes in precomp's line of them, "Size: 1.64 GB >> 2.65 GB >> 2.10 GB
// >> 1.01 GB": the input, unpacked, after each stage; nil if not there.
function SizesOf(const Log: String): TArray<Int64>;
const
  Units: array [0 .. 4] of String = ('B', 'KB', 'MB', 'GB', 'TB');
var
  I, P: Integer;
  F, G: TArray<String>;
  Dots: TFormatSettings;
  V: Double;
begin
  Result := nil;
  P := Pos('Size: ', Log);
  if P <= 0 then
    exit;
  F := Trim(Copy(Log, P + 6, 200)).Split([#13, #10])[0].Split([' >> ']);
  Dots := DefaultFormatSettings;
  Dots.DecimalSeparator := '.';
  SetLength(Result, Length(F));
  for I := 0 to High(F) do
  begin
    G := Trim(F[I]).Split([' ']);
    if Length(G) <> 2 then
      exit(nil);
    P := IndexStr(G[1], Units);
    if (P < 0) or not TryStrToFloat(StringReplace(G[0], ',', '.', []), V, Dots)
    then
      exit(nil);
    Result[I] := Round(V * (Int64(1) shl (10 * P)));
  end;
end;

procedure FinishPart(var T: TPart);
var
  P: Integer;
  S: String;
  F: TArray<Int64>;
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
  F := SizesOf(String(T.Log));
  if Length(F) > 2 then
    T.Unpacked := F[1];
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
  T.TooSlow := False;
  T.Seconds := 0;
  T.Processed := 0;
  T.Found := 0;
  T.Growth := 0;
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
      if Unpacked > 0 then
        Inc(T.Growth, Round((Unpacked - Samples[I].Size) *
          (Samples[I].Stands / Samples[I].Size)));
      T.Seconds := T.Seconds + Seconds;
      Inc(T.Processed, Processed);
      Inc(T.Found, Found);
    end;
  T.OutSize := Round((Size + Untried) * T.Factor);
end;

// Runs every trial on every sample, Jobs processes at a time.
// Codecs: they are the codecs one by one, T[0] with none.
procedure RunTrials(var T: TTrials; Jobs: Integer; Codecs: Boolean;
  const What: String);
var
  I, J, Running, DoneCount, Left: Integer;
  Busy: Boolean;
begin
  Inc(RunNo);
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
              SlowAfter, SlowTimes * T[0].Parts[J].Seconds)) then
            begin
              TooSlow := True;
              Proc.Terminate(1);
            end
            else if (T[I].Most > 0) and not TooSlow and
              ((Now - StartTime) * 86400 > T[I].Most) then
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

// 0.9.9au: a trial on the whole input, alone and with the threads a user's
// run has; stopped after MaxSeconds.
function RunWhole(const T: TTrial; const Input, What: String;
  MaxSeconds: Double): TPart;
var
  Took: Double;
begin
  Result := Default(TPart);
  StartRun(T, Result, Input, WorkDir + 'whole.ytp', DecodeThreads);
  while Result.Proc.Running do
  begin
    Drain(Result);
    Took := (Now - Result.StartTime) * 86400;
    if (Took > MaxSeconds) and not Result.TooSlow then
    begin
      Result.TooSlow := True;
      Result.Proc.Terminate(1);
    end;
    if UIIsTTY then
      UIStatus(Format('%s: %.0f s', [What, Took]));
    Sleep(50);
  end;
  // (ended by a cancel: ends here)
  CleanupWaitIfCancelled;
  FinishPart(Result);
  if UIIsTTY then
    UIStatusClear;
  DeleteFile(Result.OutPath);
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
  // 0.9.9at: 12 times, 4 until then: no codec at all took 3 to 4 times longer
  // with -zsp than it does with -l9 (on few cores zlib counted as slow)
  Result := T.Seconds > 12 * Base.Seconds + 2;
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
      // (0.9.9au: and so does one too slow for the whole sample)
      if (Mode = 1) and (Trials[K].Smaller or IsSlow(Trials[K], Base) and
        (Max(Base.OutSize - Trials[K].OutSize, Trials[K].Gain) <
        Base.OutSize div 20)) then
        K := Alt[I];
      with Trials[K] do
      begin
        // (one that gains 5% or more was left out of balanced too, until
        // 0.9.9an: zlib at -29% beside zeros, which pack in no time)
        if Smaller and (Mode < 2) then
          continue;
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

function TimeStr(Seconds: Double): String;
var
  Secs: Int64;
begin
  Secs := Round(Seconds);
  if Seconds < 9.95 then
    Result := Format('%.1f s', [Max(Seconds, 0.1)])
  else if Secs < 120 then
    Result := Format('%d s', [Secs])
  else if (Secs < 1200) and (Secs mod 60 <> 0) then
    Result := Format('%d min %d s', [Secs div 60, Secs mod 60])
  else if Secs < 7200 then
    Result := Format('%d min', [Round(Secs / 60)])
  else
    Result := Format('%.1f h', [Secs / 3600]);
end;

// This very combination was run on the whole input.
function RanWhole(const T: TTrial): Boolean;
var
  I: Integer;
begin
  if ByPacked(T.Method, T.Extra) then
    exit((Packed0.Method = T.Method) and (String.Join(' ', T.Extra) =
      Trim(String.Join(' ', Packed0.Extra) + ' -osrep ' + LevelArg)));
  I := WholeOf(T.Method);
  Result := (I > 0) and (Wholes[I].Method = T.Method) and
    (String.Join(' ', T.Extra) = Trim(String.Join(' ', Wholes[I].Extra) +
    ' -osrep ' + LevelArg));
end;

function FinalStage(const T: TTrial): String;
begin
  // (not IfThen: it reads both)
  if not T.OwnFinal then
    Result := LevelArg
  else if T.Extra <> nil then
    Result := T.Extra[High(T.Extra)]
  else
    Result := '';
end;

// The time on the whole input, from the samples', rounded.
function Estimate(const T: TTrial; RealSize, InSize: Int64): String;
var
  I: Integer;
  Took: Double;
  W: TWhole;
begin
  I := WholeOf(T.Method);
  // 0.9.9au: by what runs on all of it took
  if I >= 0 then
  begin
    W := Wholes[I];
    if ByPacked(T.Method, T.Extra) then
      W := Packed0;
    Took := T.Seconds * (RealSize / Max(InSize, 1)) * W.TimeFactor;
    // the same codecs: no less than with -l9, or no more with the quicker
    // levels (how busy the CPUs were changes what a trial took)
    if RanWhole(T) then
      Took := W.Seconds
    else if W.Method = T.Method then
      if MatchStr(FinalStage(T), ['-l1', '-l2', '-l3', '-l4', '-l5', '-l6',
        '-l7', '-l8']) then
        Took := EnsureRange(Took, W.Seconds / 2, W.Seconds)
      else
        Took := Max(Took, W.Seconds);
    exit(Format('on all of it, about %s; decodes in about %s on this PC',
      [TimeStr(Took), TimeStr(T.Whole)]));
  end;
  Result := Format('on all of it, about %s with %s; decodes in about %s on ' +
    'this PC', [TimeStr(T.Seconds * (RealSize / Max(InSize, 1))), ThreadsArg,
    TimeStr(T.Whole)]);
end;

function StartDecode(const Source, Output: String): TProcess;
begin
  Result := TProcess.Create(nil);
  try
    Result.Executable := SelfExe;
    Result.Parameters.Add('decode');
    if DecodeThreads <> '' then
      Result.Parameters.Add(DecodeThreads);
    Result.Parameters.Add(Source);
    Result.Parameters.Add(Output);
    Result.Options := [poNoConsole];
    Result.Execute;
  except
    Result.Free;
    raise;
  end;
end;

// One decode, alone, as the user runs it: with all of its threads.
function RunDecode(const Source, Output: String; out Seconds, CPU: Double)
  : Boolean;
var
  T0: TDateTime;
  P: TProcess;
  Before: Double;
begin
  Before := ChildCPU(nil);
  T0 := Now;
  P := StartDecode(Source, Output);
  try
    P.WaitOnExit;
    Seconds := (Now - T0) * 86400;
    CPU := ChildCPU(P) - Before;
    Result := P.ExitStatus = 0;
  finally
    P.Free;
  end;
  // a cancel cuts it short: no reason to call the .ytp damaged
  CleanupWaitIfCancelled;
end;

// What the final stage got: the last but one of precomp's sizes; Default if
// they are not there.
function StageInput(const Log: String; Default: Int64): Int64;
var
  F: TArray<Int64>;
begin
  F := SizesOf(Log);
  if Length(F) < 3 then
    Result := Default
  else
    Result := F[High(F) - 1];
end;

// -zsp3x to -zsp5x: minutes for a block of 64 MB, and as long to decode.
function SlowStage(const Stage: String): Boolean;
begin
  Result := Stage.StartsWith('-zsp') and (Length(Stage) > 4) and
    CharInSet(Stage[5], ['3' .. '5']) and (Pos(':', Stage) = 0);
end;

// The threads of a run with the -t given, or none.
function UserThreads: Integer;
begin
  Result := Max(1, Min(CPUCores, ConvertToThreads(IfThen(DecodeThreads = '',
    '50p', Copy(DecodeThreads, 3, MaxInt)))));
end;

// Decoding all of the input, from its samples. A sample is a few blocks of
// the final stage, or one: it decodes on fewer threads than the whole does,
// so its time by its share of the input is far too long. The CPU time does
// not depend on that: it is shared out among the threads, and what does not
// run in parallel comes on top (Spread: what two games took, whole, against
// their CPU time by threads), with reading and writing (CopyRate).
function WholeDecode(const T: TTrial): Double;
const
  Spread = 1.6;
var
  I, Threads, FewThreads: Integer;
  Alone, Shared, Scale, Blocks, Few, Others: Double;
  S: String;
  All: Int64;
begin
  // tried whole: that is its time
  All := 0;
  for I := 0 to High(Samples) do
    Inc(All, Samples[I].Stands);
  if (Length(Samples) = 1) and (Samples[0].Size = All) then
    exit(T.DecodeSeconds);
  Result := Startup;
  Threads := UserThreads;
  // zpaq-std decodes a block on one thread: no more threads than blocks (64
  // MB each in all of those tried here), where that is most of the work
  if SlowStage(FinalStage(T)) then
  begin
    Blocks := 0;
    for I := 0 to High(T.Parts) do
      Blocks := Blocks + StageInput(String(T.Parts[I].Log), Samples[I].Size) *
        (Samples[I].Stands / Samples[I].Size) / (64 * CellSize);
    Threads := Max(1, Min(Threads, Ceil(Blocks)));
  end;
  // fast-lzma2: its threads are those its dictionary leaves room for (2 GB:
  // 5 of 64 MB with -l9), and it may take longer than the codecs do. Its CPU
  // time is by what it reads and writes (measured: 26 s for 1 GB into 2.2;
  // 1 s for 11 MB into 100).
  Few := 0;
  S := FinalStage(T);
  if S.StartsWith('-l') then
  begin
    FewThreads := 21;
    I := StrToIntDef(Copy(S, 3, 2), 6);
    if I >= 10 then
      FewThreads := 2
    else if I >= 7 then
      FewThreads := 5;
{$IFDEF CPU32}
    FewThreads := Max(1, FewThreads div 4);
{$ENDIF}
    FewThreads := Min(FewThreads, Threads);
  end;
  Others := 0;
  for I := 0 to High(T.Parts) do
  begin
    Scale := Samples[I].Stands / Samples[I].Size;
    if S.StartsWith('-l') then
      Few := Few + Scale * ((T.Parts[I].OutSize / 4E7 + StageInput(
        String(T.Parts[I].Log), Samples[I].Size) / 1.5E8) / FewThreads +
        Samples[I].Size / CopyRate);
    Alone := Max(T.Parts[I].DecodeSeconds - Startup, 0.001);
    Shared := T.Parts[I].DecodeCPU * Spread / Threads + Samples[I].Size /
      CopyRate;
    Others := Others + Min(Alone, Shared) * Scale;
  end;
  // the slowest of them is in some block of the whole
  if SlowStage(S) then
    for I := 0 to High(T.Parts) do
      Others := Max(Others, T.Parts[I].DecodeSeconds - Startup);
  Result := Result + Max(Few, Others);
end;

// T's .ytp decode to what they were made from, byte for byte. One after
// another, to time them; those of zpaq-std's slow levels, a block or so each
// and a minute or more on its one thread, together.
function Decodes(var T: TTrial): Boolean;
var
  Restored: TArray<String>;
  P: array of TProcess;
  I, Left: Integer;
  Together: Boolean;
  T0: TDateTime;

  function Same(N: Integer): Boolean;
  begin
    if T.Inputs <> nil then
      Result := SameContent(T.Inputs[N], Restored[N])
    else
      Result := SameContent(Samples[N].Path, Restored[N]);
    DeleteFile(Restored[N]);
  end;

begin
  Result := True;
  T.DecodeSeconds := 0;
  SetLength(Restored, Length(Samples));
  for I := 0 to High(Samples) do
    Restored[I] := WorkDir + 'restored' + I.ToString + '.bin';
  Together := (Length(Samples) > 1) and (Length(Samples) <= CPUCores) and
    SlowStage(FinalStage(T));
  if not Together then
    for I := 0 to High(Samples) do
    begin
      Result := RunDecode(T.Parts[I].OutPath, Restored[I],
        T.Parts[I].DecodeSeconds, T.Parts[I].DecodeCPU) and Result;
      Result := Same(I) and Result;
    end
  else
  begin
    SetLength(P, Length(Samples));
    T0 := Now;
    try
      for I := 0 to High(Samples) do
        P[I] := StartDecode(T.Parts[I].OutPath, Restored[I]);
      Left := Length(P);
      while Left > 0 do
      begin
        for I := 0 to High(P) do
          if (P[I] <> nil) and not P[I].Running then
          begin
            // a block, on one thread: its CPU time is its time
            T.Parts[I].DecodeSeconds := (Now - T0) * 86400;
            T.Parts[I].DecodeCPU := T.Parts[I].DecodeSeconds;
            T.DecodeSeconds := T.Parts[I].DecodeSeconds;
            Result := (P[I].ExitStatus = 0) and Result;
            FreeAndNil(P[I]);
            Dec(Left);
          end;
        Sleep(10);
      end;
    finally
      for I := 0 to High(P) do
        P[I].Free;
    end;
    CleanupWaitIfCancelled;
    for I := 0 to High(Samples) do
      Result := Same(I) and Result;
  end;
  if not Together then
    for I := 0 to High(Samples) do
      T.DecodeSeconds := T.DecodeSeconds + T.Parts[I].DecodeSeconds;
  T.Whole := WholeDecode(T);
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
  if T.Name = 'limit' then
    Result := True
  else if T.Name.StartsWith('balanced') then
    Result := I = Bal
  else if T.Name.StartsWith('fast') then
    Result := I = Fst
  else
    Result := I = Mx;
end;

// 0.9.9at: -install:<time>, 90 or 90s, 2m, 1h: the seconds it may take to
// decode; 0 if not given.
function InstallLimit(const Flags: TArray<String>): Double;
var
  S, N: String;
  Times: Integer;
  Dots: TFormatSettings;
begin
  Result := 0;
  S := FlagValue(Flags, '-install');
  if S = '' then
    exit;
  N := LowerCase(Copy(S, 9, MaxInt));
  if N.StartsWith(':') then
    Delete(N, 1, 1);
  Times := 1;
  if (N <> '') and CharInSet(N[Length(N)], ['s', 'm', 'h']) then
  begin
    case N[Length(N)] of
      'm': Times := 60;
      'h': Times := 3600;
    end;
    SetLength(N, Length(N) - 1);
  end;
  Dots := DefaultFormatSettings;
  Dots.DecimalSeparator := '.';
  if (N = '') or not CharInSet(N[1], ['0' .. '9']) or
    not TryStrToFloat(N, Result, Dots) or (Result <= 0) or
    (Result > 1E6) then
    raise Exception.CreateFmt('analyze %s: the most it may take to decode, ' +
      'as -install:90s, -install:2m or -install:1h', [S]);
  Result := Result * Times;
end;

// The files a run left, when nothing reads them any more: the temporary
// folder is often in memory.
procedure DropFiles(const T: TTrial);
var
  I: Integer;
begin
  for I := 0 to High(T.Parts) do
    if T.Parts[I].OutPath <> '' then
      DeleteFile(T.Parts[I].OutPath);
end;

// A combination's options without its final stage, the last of them.
function NoFinal(const T: TTrial): TArray<String>;
begin
  Result := Copy(T.Extra, 0, Length(T.Extra) - 1);
end;

// The samples with these codecs and options, and no final stage: what the
// final stages are tried on, without the codecs' work each time.
function Unpack(const Method: String; const Extra: TArray<String>;
  Jobs: Integer): TTrial;
var
  T: TTrials;
begin
  T := nil;
  Insert(NewTrial('unpacked', Method, Extra), T, 0);
  T[0].OwnFinal := True;
  RunTrials(T, Max(Jobs, 2), False, 'Unpacking');
  Result := T[0];
end;

function TryStages(const U: TTrial; const Stages: array of String;
  Jobs: Integer): TTrials;
var
  S: String;
  I: Integer;
begin
  Result := nil;
  for S in Stages do
  begin
    Insert(NewTrial(S, '', [S]), Result, Length(Result));
    with Result[High(Result)] do
    begin
      OwnFinal := True;
      SetLength(Inputs, Length(U.Parts));
      for I := 0 to High(U.Parts) do
        Inputs[I] := U.Parts[I].OutPath;
      Factor := U.Factor;
    end;
  end;
  RunTrials(Result, Max(Jobs, 2), False, 'Trying final stages');
end;

// Which of Stages, slow to compress with, are worth trying after U: on 4 MB
// from the middle of each of its files they have to leave less than -l10, by
// 0.5%, or by 3% if they are also a hundred times slower to decode.
function WhichPay(const U: TTrial; const Stages: TArray<String>;
  Jobs: Integer): TArray<String>;
const
  ProbeSize = 4 * CellSize;
var
  I, J: Integer;
  T: TTrials;
  Src, Dst: TFileStream;
  Names: TArray<String>;
  Scale: TArray<Double>;
  Sum, First: Double;
  Size: Int64;
begin
  Result := nil;
  if Stages = nil then
    exit;
  SetLength(Names, Length(U.Parts));
  SetLength(Scale, Length(U.Parts));
  try
    for I := 0 to High(U.Parts) do
    begin
      Names[I] := WorkDir + 'probe' + I.ToString + '.bin';
      Src := TInputFile.Create(U.Parts[I].OutPath, fmOpenRead or
        fmShareDenyNone);
      try
        Size := Min(Src.Size, ProbeSize);
        Scale[I] := Src.Size / Max(Size, 1) * (Samples[I].Stands /
          Samples[I].Size);
        Src.Position := (Src.Size - Size) div 2;
        Dst := TFileStream.Create(Names[I], fmCreate);
        try
          CopyBytes(Src, Dst, Size);
        finally
          Dst.Free;
        end;
      finally
        Src.Free;
      end;
    end;
  except
    // no room for the probes: these stages are not tried
    on EStreamError do
    begin
      for I := 0 to High(Names) do
        if Names[I] <> '' then
          DeleteFile(Names[I]);
      exit;
    end;
  end;
  T := nil;
  Insert(NewTrial('-l10', '', ['-l10']), T, 0);
  for J := 0 to High(Stages) do
    Insert(NewTrial(Stages[J], '', [Stages[J]]), T, Length(T));
  for J := 0 to High(T) do
  begin
    T[J].OwnFinal := True;
    T[J].Inputs := Names;
  end;
  RunTrials(T, Max(Jobs, 2), False, 'Trying slower final stages');
  First := 0;
  if T[0].Ok then
    for J := 0 to High(T) do
      if T[J].Ok then
      begin
        Sum := 0;
        for I := 0 to High(U.Parts) do
          Sum := Sum + T[J].Parts[I].OutSize * Scale[I];
        if J = 0 then
          First := Sum
        else if Sum < First * IfThen(SlowStage(T[J].Name), 0.97, 0.995) then
          Result := Result + [T[J].Name];
      end;
  for J := 0 to High(T) do
    DropFiles(T[J]);
  for I := 0 to High(Names) do
    DeleteFile(Names[I]);
end;

// What decode takes to start, and to write what needs no unpacking.
procedure MeasureDecode;
var
  Plain, Packed_: String;
  F: TFileStream;
  Buf: TBytes;
  I: Integer;
  Seconds, CPU: Double;

  procedure Pack;
  begin
    with TProcess.Create(nil) do
      try
        Executable := SelfExe;
        Parameters.Add('precomp');
        Parameters.Add('-t1');
        Parameters.Add(Plain);
        Parameters.Add(Packed_);
        Options := [poWaitOnExit, poNoConsole];
        Execute;
      finally
        Free;
      end;
    CleanupWaitIfCancelled;
  end;

  // (no room for it: the values above)
  procedure Measure;
  var
    N: Integer;
  begin
    F := TFileStream.Create(Plain, fmCreate);
    try
      F.WriteBuffer(Buf[0], 4096);
    finally
      F.Free;
    end;
    Pack;
    if FileExists(Packed_) and RunDecode(Packed_, Plain, Seconds, CPU) then
      Startup := Seconds;
    F := TFileStream.Create(Plain, fmCreate);
    try
      for N := 1 to 64 do
        F.WriteBuffer(Buf[0], Length(Buf));
    finally
      F.Free;
    end;
    Pack;
    if FileExists(Packed_) and RunDecode(Packed_, Plain, Seconds, CPU) then
      CopyRate := 64 * CellSize / Max(Seconds - Startup, 0.01);
  end;

begin
  Plain := WorkDir + 'speed.bin';
  Packed_ := WorkDir + 'speed.ytp';
  Startup := 0;
  CopyRate := 5E8;
  SetLength(Buf, 1 shl 20);
  for I := 0 to High(Buf) do
    Buf[I] := Random(256);
  try
    Measure;
  except
    on EStreamError do;
  end;
  DeleteFile(Plain);
  DeleteFile(Packed_);
end;

procedure RunAnalyze(const InputPath: String; const Flags: TArray<String>);
var
  Limit: Double; // -install
  LimitText: String; // as given
  DepthFor, DepthBest, ChunkBest: String; // Tune's -d, -c for these codecs
  NoCodec, LevelGiven: Boolean;
  Lim: Integer;
  Whole: TPieces;
  Far: Double;
  FarNote, About: String; // sizes on the whole input, worked out from the samples
  Codecs: TArray<TCodecInfo>;
  Only: TStringList;
  Trials, Final: TTrials;
  Base: TTrial;
  Groups, HidGroups, Hints, Skipped, Silent, Unrebuilt, Unknown: TStringList;
  RealSize, InSize, FreeRoom, Need: Int64;
  I, J, K, Jobs, Threads, Level: Integer;
  Sampled, Verbose, IsFolder: Boolean;
  Folder: TDirInputStream;
  FolderFiles: Integer;
  S, M, FastFinal: String;
  BalFinals, MaxFinals, BalMore, BalSlower, MaxSlower, LimitStages: TArray<String>;
  X: TArray<String>;
  BestIdx, FastIdx, HidIdx, AllIdx, AllAlt: TArray<Integer>;
  Gain: Int64;
  Bal, Main, Fst, Mx: Integer;
  AllRestored: Boolean;
  WholeIdx: TArray<Integer>; // the codecs of Wholes[1]
  WholePays, OsrepPays: Boolean;
  SaidSlow: Boolean;         // LimitSlow
  OnlyOsrep: Boolean;        // what unpacks does not pay, -osrep alone does
  WholeNote: String;         // why nothing was run on the whole input
  BalSet, MaxSet: Integer;   // of Wholes: the codecs of balanced and of max
  BaseSize: Int64;           // no codec: on the whole input if it was run

  // precomp holds that (MB) for each thread, and one more: half the memory at
  // most with its -t50p; a 32-bit one has 1 GB for them, here with -t#
  function ChunkFits(Chunk: Integer): Boolean;
  begin
    Result := Int64(CPUCores div 2 + 1) * Chunk * CellSize <=
      GetTotalSystemMemory div 2;
{$IFDEF CPU32}
    Result := Result and ((StrToIntDef(Copy(ThreadsArg, 3, 9), CPUCores) +
      1) * Chunk <= 1024);
{$ENDIF}
  end;

  // precomp finds a stream only if it fits in what it reads at a time
  procedure SetChunk(Longest: Int64);
  var
    Chunk: Integer;
  begin
    Chunk := 16;
    while (Int64(Chunk) * CellSize < Longest) and (Chunk < 512) do
      Chunk := Chunk * 2;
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

  // 0.9.9au: a codec given up as too slow on a sample is tried again on a few
  // MB of each kind of data in it, against no codec on the same: until now it
  // was only "too slow", without a word of what it saves (ppa, on a game that
  // is 485 MB of PNG).
  procedure TrySmaller;
  const
    Few = 4 * CellSize;
  var
    Big: TArray<TSample>;
    Which: TArray<Integer>;
    T: TTrials;
    I, J, N: Integer;
    BigUntried, Size: Int64;
    Extra: Double;

    procedure Cut(const Path: String; Size: Int64; const Prefix: String);
    var
      Survey: TSurvey;
      Input: TStream;
      K: TDataKind;
      Q: TKindSample;
      Taken: array of TKindSample;
      Pieces: array of TPieces;
      Names: array of String;
      N: Integer;
    begin
      Survey := nil;
      Input := TInputFile.Create(Path, fmOpenRead or fmShareDenyNone);
      try
        Survey := TSurvey.Create(Input, Size);
        N := 0;
        for K := Low(TDataKind) to High(TDataKind) do
        begin
          Q := Survey.Sample(K, Few, 4 * Few);
          if Q.Stands = 0 then
            continue;
          SetLength(Taken, N + 1);
          SetLength(Pieces, N + 1);
          SetLength(Names, N + 1);
          Taken[N] := Q;
          Pieces[N] := Q.Pieces;
          Names[N] := Prefix + N.ToString + '.bin';
          Inc(N);
        end;
        Input.Position := 0;
        WriteSamples(Input, Size, True, Pieces, Names);
        for N := 0 to High(Names) do
          AddSample(Names[N], Taken[N].Stands, False, Taken[N].Seen,
            Taken[N].Unknown);
      finally
        Survey.Free;
        Input.Free;
      end;
    end;

  begin
    Big := Samples;
    BigUntried := Untried;
    try
      for J := 0 to High(Big) do
      begin
        T := nil;
        Which := nil;
        Insert(NewTrial('', '', nil), T, 0);
        for I := 1 to High(Trials) do
          if Trials[I].Parts[J].TooSlow then
          begin
            Insert(NewTrial(Trials[I].Name, Trials[I].Method, Trials[I].Extra),
              T, Length(T));
            T[High(T)].Group := Trials[I].Group;
            Insert(I, Which, Length(Which));
          end;
        if Which = nil then
          continue;
        Samples := nil;
        Untried := 0;
        try
          Cut(Big[J].Path, Big[J].Size, WorkDir + 'small' + J.ToString + '_');
        except
          // no room for them: they stay too slow
          on EStreamError do
            continue;
        end;
        Size := 0;
        for N := 0 to High(Samples) do
          Inc(Size, Samples[N].Size);
        // hardly smaller (a few large PNGs): all of it, for twice as long and
        // without the other codecs at work beside it
        SlowAfter := SlowSeconds;
        if Size > Big[J].Size div 2 then
        begin
          for N := 0 to High(Samples) do
            DeleteFile(Samples[N].Path);
          Samples := [Big[J]];
          Samples[0].Stands := Samples[0].Size;
          Untried := 0;
          SlowAfter := 2 * SlowSeconds;
        end;
        if Size > 0 then
        begin
          RunTrials(T, Jobs, True, 'Trying the slow ones on less');
          for I := 1 to High(T) do
            if T[0].Ok and T[I].Ok then
            begin
              Extra := 0;
              for N := 0 to High(Samples) do
                Extra := Extra + (T[I].Parts[N].Seconds - T[0].Parts[N].Seconds)
                  * (Samples[N].Stands / Samples[N].Size);
              Trials[Which[I - 1]].Smaller := True;
              with Trials[Which[I - 1]].Parts[J] do
              begin
                OutSize := Max(1, Trials[0].Parts[J].OutSize - (T[0].OutSize -
                  T[I].OutSize));
                Seconds := Trials[0].Parts[J].Seconds + Max(Extra, 0);
                Unpacked := Big[J].Size + T[I].Growth;
                Processed := T[I].Processed;
                Found := T[I].Found;
                Ok := True;
                TooSlow := False;
              end;
            end;
          for I := 0 to High(T) do
            DropFiles(T[I]);
        end;
        for N := 0 to High(Samples) do
          if Samples[N].Path <> Big[J].Path then
            DeleteFile(Samples[N].Path);
      end;
    finally
      Samples := Big;
      Untried := BigUntried;
    end;
    // still too slow on one sample, but not on another where it finds something:
    // it counts for that one, and as no codec for the rest. (ppa: four PNGs of
    // 3.5 MB in 9 s, and 1 MB of flat ones, as many pixels, in 45.)
    for I := 1 to High(Trials) do
      with Trials[I] do
      begin
        N := 0;
        for J := 0 to High(Parts) do
          if Parts[J].Ok then
            Inc(N, Parts[J].Processed);
        for J := 0 to High(Parts) do
          if (N > 0) and Parts[J].TooSlow and Trials[0].Parts[J].Ok then
          begin
            Smaller := True;
            Partly := True;
            Parts[J].OutSize := Trials[0].Parts[J].OutSize;
            Parts[J].Processed := 0;
            Parts[J].Found := 0;
            Parts[J].Unpacked := 0;
            Parts[J].Ok := True;
            Parts[J].TooSlow := False;
          end;
      end;
    for I := 1 to High(Trials) do
      if Trials[I].Smaller then
        FinishTrial(Trials[I], Trials[0]);
  end;

  // the slow codecs in Method that no run on all of the samples has timed
  function SlowIn(const Method: String): String;
  var
    I: Integer;
  begin
    Result := '';
    for I := 1 to High(Trials) do
      if Trials[I].Smaller and (IndexStr(Trials[I].Name, Method.Split(['+']))
        >= 0) then
        Result := Result + IfThen(Result <> '', ' ', '') + Trials[I].Name;
  end;

  // Those of T that have one of them: a limit for each, and said so, once.
  // One that was run on all of the input has more: it is known to end.
  procedure LimitSlow(var T: TTrials);
  var
    I: Integer;
    Names: String;
  begin
    Names := '';
    for I := 0 to High(T) do
      if SlowIn(T[I].Method) <> '' then
      begin
        T[I].Most := MostTime;
        if WholeOf(T[I].Method) > 0 then
          T[I].Most := Max(MostTime, 2 * Wholes[WholeOf(T[I].Method)].Seconds);
        if Length(SlowIn(T[I].Method)) > Length(Names) then
          Names := SlowIn(T[I].Method);
      end;
    if (Names <> '') and not SaidSlow then
      WriteLine(UIDim(Format('Combinations with slow codecs (%s): at most %s ' +
        'each, more for one that ended on all of it', [Names,
        TimeStr(MostTime)])));
    SaidSlow := SaidSlow or (Names <> '');
  end;

  procedure SayStopped(const T: TTrials);
  var
    I: Integer;
  begin
    for I := 0 to High(T) do
      if T[I].TooSlow then
        WriteLine(UIYellow('  stopped after ' + TimeStr(T[I].Most) +
          ', left out: ') + Command(T[I]));
  end;

  // why there is none of these
  function WhyNone(const Prefix: String): String;
  var
    I: Integer;
  begin
    Result := UIYellow('stopped, it took too long');
    for I := 0 to High(Final) do
      if Final[I].Name.StartsWith(Prefix) and not Final[I].TooSlow then
        Result := UIRed('failed');
  end;

  // 0.9.9au: the sizes on the whole input of no codec and of the codecs that
  // unpack most, and of the best ones on the samples if they are others. What
  // is unpacked may have much in common that no sample shows: a game with
  // 485 MB of nearly equal PNGs takes 370 MB, where its samples said 607. Not
  // tried where little is unpacked, the disk has no room for it, or it would
  // take too long: the user is told.
  procedure TryWhole;
  var
    T, Refs, Alone: TTrials;
    Q: TPart;
    AloneIdx: TArray<Integer>;
    F: TArray<Int64>;
    Seen: TStringList;
    I, J, K, N: Integer;
    Most, Grown, Room, NeedRoom, Least: Int64;
    Scale, Expect, Left: Double;
    M, S, Where: String;
    X: TArray<String>;

    function Usable(I: Integer): Boolean;
    begin
      with Trials[I] do
        Result := Ok and (Processed > 0) and
          (Int64(Processed) * 2 >= Found);
    end;

    procedure AddSet(const Idx: array of Integer);
    var
      I: Integer;
    begin
      Combine(Trials, Idx, Idx, Base, 2, M, X);
      for I := 0 to High(T) do
        if T[I].Method = M then
          exit;
      Insert(NewTrial('whole', M, X), T, Length(T));
    end;

    function Keep(const T: TTrial; const Ref: TTrial; const Q: TPart): TWhole;
    var
      W: TWhole;
    begin
      W := Default(TWhole);
      W.Method := T.Method;
      W.Extra := T.Extra;
      W.OutSize := Q.OutSize;
      W.Seconds := Q.Seconds;
      W.Factor := Q.OutSize / Max(Ref.OutSize, 1);
      W.TimeFactor := Q.Seconds / Max(Ref.Seconds * Scale, 0.001);
      F := SizesOf(String(Q.Log));
      if Length(F) > 3 then
      begin
        W.Unpacked := F[1];
        W.Left := F[High(F) - 1];
      end;
      Result := W;
      if Wholes = nil then
        S := '(no codec) ' + LevelArg
      else if T.Method = '' then
        S := '(no codec) -osrep ' + LevelArg
      else
        S := '-m' + T.Method + ' ' + String.Join(' ', T.Extra);
      WriteLine('  ' + UIPad(S, 36) + UIPad(UISize(Q.OutSize), 12) +
        UIPad(IfThen(Wholes = nil, '', Pct(Q.OutSize, BaseSize)), 10) +
        TimeStr(Q.Seconds));
    end;

    // Only -osrep, after the codecs that unpack: what it takes out may repeat
    // as it is, packed, and then unpacking it is work for nothing (64 zlib
    // streams, each twice: 37.4 MB alone, 37.7 unpacked, which takes 6 times
    // as long to decode). Before the other set, which may take all the time.
    procedure RunAlone;
    var
      P: TPart;
    begin
      with Wholes[1] do
      begin
        OsrepPays := (Unpacked > 0) and (Left < Unpacked - Unpacked div 33);
        WriteLine(UIDim(Format('  unpacked, all of it is %s; -osrep leaves %s',
          [UISize(Unpacked), UISize(Left)])));
      end;
      if not OsrepPays or (Left <= Q.Seconds) then
        exit;
      Combine(Trials, AloneIdx, AloneIdx, Base, 2, M, X);
      Alone := [NewTrial('whole', M, X + ['-osrep', LevelArg])];
      Alone[0].OwnFinal := True;
      Alone[0].Factor := 1;
      LimitSlow(Alone);
      RunTrials(Alone, Max(Jobs, 2), False, 'Trying with -osrep');
      DropFiles(Alone[0]);
      P := RunWhole(Alone[0], ExpandFileName(InputPath), 'Only -osrep, on ' +
        'all of it', Left - Q.Seconds);
      if P.Ok and Alone[0].Ok then
      begin
        Alone[0].Extra := X;
        Packed0 := Keep(Alone[0], Alone[0], P);
      end
      else
        WriteLine(UIDim('  -osrep with nothing unpacked: ' + IfThen(P.TooSlow,
          'stopped, it took too long', 'failed (' + ErrorIn(P.Log) + ')')));
      Left := Left - P.Seconds;
    end;

  begin
    WholeIdx := nil;
    AloneIdx := nil;
    WholeNote := '';
    Grown := 0;
    Seen := TStringList.Create;
    try
      for J := 1 to High(Trials) do
      begin
        S := Trials[J].Group;
        if Seen.IndexOf(S) >= 0 then
          continue;
        Seen.Add(S);
        Most := 0;
        for I := J to High(Trials) do
          if (Trials[I].Group = S) and Usable(I) then
            Most := Max(Most, Trials[I].Growth);
        // of those that unpack most of it, the smallest
        K := -1;
        if Most >= RealSize div 20 then
        begin
          for I := J to High(Trials) do
            if (Trials[I].Group = S) and Usable(I) and
              (Trials[I].Growth >= Most div 2) and ((K < 0) or
              (Trials[I].OutSize < Trials[K].OutSize)) then
              K := I;
          Inc(Grown, Trials[K].Growth);
          Unpackers := Unpackers + Trials[K].Method.Split(['+']);
        end
        // those that do not unpack: the best, if it is not slow for little
        else if Groups.IndexOf(S) >= 0 then
        begin
          K := BestIdx[Groups.IndexOf(S)];
          if Trials[K].Smaller or IsSlow(Trials[K], Base) and
            (Base.OutSize - Trials[K].OutSize < Base.OutSize div 20) then
            K := -1;
        end;
        if K >= 0 then
          Insert(K, WholeIdx, Length(WholeIdx));
        if (K >= 0) and (Most < RealSize div 20) then
          Insert(K, AloneIdx, Length(AloneIdx));
      end;
    finally
      Seen.Free;
    end;
    if Grown < RealSize div 10 then
      exit;
    T := nil;
    AddSet(WholeIdx);
    if BestIdx + HidIdx <> nil then
      AddSet(BestIdx + HidIdx);
    // the same on the samples, to compare with
    Refs := Copy(T);
    for I := 0 to High(Refs) do
    begin
      Refs[I].Extra := T[I].Extra + ['-osrep', LevelArg];
      Refs[I].OwnFinal := True;
    end;
    LimitSlow(Refs);
    RunTrials(Refs, Max(Jobs, 2), False, 'Trying with -osrep');
    for I := 0 to High(Refs) do
      DropFiles(Refs[I]);
    S := 'ytool precomp -m' + T[0].Method + ' ' + String.Join(' ',
      T[0].Extra + ['-osrep', LevelArg]) + ' input output';
    if not Refs[0].Ok then
    begin
      WholeNote := Format('unpacked, it is %s more, which may repeat far ' +
        'apart: not tried on all of it, the samples %s. To see: %s',
        [UISize(Grown), IfThen(Refs[0].TooSlow, 'took too long', 'failed (' +
        ErrorIn(Refs[0].Log) + ')'), S]);
      exit;
    end;
    // fewer codecs unpacked, and no smaller even where nothing repeats
    if (Length(Refs) > 1) and (not Refs[1].Ok or
      (Refs[1].OutSize >= Refs[0].OutSize)) then
      SetLength(T, 1);

    // OSREP keeps what it gets from precomp in a file of its own
    Where := GetTempDir;
    NeedRoom := 2 * RealSize + Grown;
    Room := RoomFor(WorkDir);
    if (Room >= 0) and (Room < NeedRoom) then
    begin
      WholeNote := Format('unpacked, it is %s more, which may repeat far ' +
        'apart: not tried on all of it, that needs %s in %s, which has %s to ' +
        'spare (TMP or TMPDIR: another folder). To see: %s', [UISize(Grown),
        UISize(NeedRoom), Where, UISize(Room), S]);
      exit;
    end;
    // the samples' runs shared the CPUs; a run of its own has more threads
    Scale := RealSize / InSize;
    Expect := (Base.Seconds + Refs[0].Seconds) * Scale / Max(1, UserThreads /
      Max(1, ConvertToThreads(Copy(ThreadsArg, 3, MaxInt))));
    // (several times what it takes, if the PC was busy with the samples: the
    // run with no codec, a short one, tells. A game of 805 MB: 18 min
    // expected, 4 taken)
    if Expect > 4 * WholeMost then
    begin
      WholeNote := Format('unpacked, it is %s more, which may repeat far ' +
        'apart: not tried on all of it, that takes about %s. To see: %s',
        [UISize(Grown), TimeStr(Expect), S]);
      exit;
    end;
    WriteLine('Unpacked, it is about ' + UISize(Grown) + ' more, which may ' +
      'repeat far apart. Samples do not show that:');
    WriteLine(UIDim(Format('  trying it on all of the %s, with -osrep %s; ' +
      'at most %s, and up to %s in %s', [IfThen(IsFolder, 'folder', 'file'),
      LevelArg, TimeStr(WholeMost), UISize(NeedRoom), Where])));
    Left := WholeMost;
    Q := RunWhole(Base, ExpandFileName(InputPath), 'No codec, on all of it',
      Left);
    if Q.Ok then
    begin
      BaseSize := Q.OutSize;
      Wholes := [Keep(Base, Base, Q)];
      Expect := Refs[0].Seconds * Q.Seconds / Max(Base.Seconds, 0.1);
      if Expect > Left - Q.Seconds then
      begin
        WholeNote := Format('unpacked, it is %s more, which may repeat far ' +
          'apart: not tried on all of it, that takes about %s. To see: %s',
          [UISize(Grown), TimeStr(Expect), S]);
        WriteLine(UIDim('  the rest would take too long: about ' +
          TimeStr(Expect)));
        T := nil;
      end;
      for I := 0 to High(T) do
      begin
        // the same that RunAlone ran
        if (I > 0) and (Packed0.OutSize > 0) and (T[I].Method =
          Packed0.Method) and (String.Join(' ', T[I].Extra) =
          String.Join(' ', Packed0.Extra)) then
        begin
          Wholes := Wholes + [Packed0];
          break;
        end;
        Left := Left - Q.Seconds;
        if (I > 0) and (Refs[I].Seconds / Max(Refs[0].Seconds, 0.1) *
          Wholes[1].Seconds > Left) then
        begin
          WriteLine(UIDim(Format('  -m%s: not tried, it would take too long; ' +
            'by its samples, about %s', [T[I].Method, UISize(Round(
            Refs[I].OutSize * Wholes[0].Factor))])));
          break;
        end;
        T[I].Extra := Refs[I].Extra;
        T[I].OwnFinal := True;
        Q := RunWhole(T[I], ExpandFileName(InputPath), '-m' + T[I].Method +
          ', on all of it', Left);
        if not Q.Ok then
        begin
          if I > 0 then
            WriteLine(UIDim(Format('  -m%s: %s', [T[I].Method, IfThen(
              Q.TooSlow, 'stopped, it took too long; by its samples, about ' +
              UISize(Round(Refs[I].OutSize * Wholes[0].Factor)), 'failed (' +
              ErrorIn(Q.Log) + ')')])));
          break;
        end;
        T[I].Extra := Copy(T[I].Extra, 0, Length(T[I].Extra) - 2);
        Wholes := Wholes + [Keep(T[I], Refs[I], Q)];
        if I = 0 then
          RunAlone;
      end;
    end;
    if Length(Wholes) < 2 then
    begin
      Wholes := nil;
      BaseSize := Base.OutSize;
      if WholeNote <> '' then
      begin
        WriteLine('');
        exit;
      end;
      S := 'ytool precomp -m' + T[0].Method + ' ' + Trim(String.Join(' ',
        T[0].Extra) + IfThen(IndexStr('-osrep', T[0].Extra) < 0,
        ' -osrep ' + LevelArg, '')) + ' input output';
      WholeNote := IfThen(Q.TooSlow, 'the run on all of it was stopped after ' +
        TimeStr(WholeMost), 'the run on all of it failed (' +
        ErrorIn(Q.Log) + ')') + ': the sizes are the ' +
        'samples''. To see: ' + S;
      WriteLine('');
      exit;
    end;
    WriteLine('');
    // balanced: those that unpack, unless the others save 5% more; max: the
    // smallest. The others, if they did not end, are in neither: their size
    // would be the samples' against a measured one.
    BalSet := 1;
    MaxSet := 1;
    if Length(Wholes) > 2 then
    begin
      if Wholes[2].OutSize < Wholes[1].OutSize then
        MaxSet := 2;
      if Wholes[2].OutSize < Wholes[1].OutSize - Wholes[1].OutSize div 20 then
        BalSet := 2;
    end;
    Least := Wholes[0].OutSize;
    if Packed0.OutSize > 0 then
      Least := Min(Least, Packed0.OutSize);
    WholePays := Wholes[BalSet].OutSize < Least - Least div 100;
    if not WholePays and (Wholes[MaxSet].OutSize < Least - Least div 100) then
    begin
      BalSet := MaxSet;
      WholePays := True;
    end;
    OnlyOsrep := not WholePays and (Packed0.OutSize > 0) and (Packed0.OutSize <
      Wholes[0].OutSize - Wholes[0].OutSize div 50);
  end;

  // those that unpack much are of no use: out of the codecs picked
  procedure DropUnpackers;
  var
    I: Integer;
  begin
    for I := High(BestIdx) downto 0 do
      if Trials[BestIdx[I]].Growth >= RealSize div 20 then
      begin
        Delete(BestIdx, I, 1);
        Groups.Delete(I);
      end
      // (what ppa does not take was for one of those)
      else if Trials[BestIdx[I]].Name = 'ppa' then
        Trials[BestIdx[I]].Method := 'ppa';
    for I := High(HidIdx) downto 0 do
      if Trials[HidIdx[I]].Growth >= RealSize div 20 then
        Delete(HidIdx, I, 1);
    AllIdx := BestIdx + HidIdx;
  end;

  // a combination's size: exact if it was run on the whole input
  function SizeText(const T: TTrial): String;
  begin
    if RanWhole(T) then
      Result := UISize(T.OutSize) + ' (all of it, not samples)'
    else
      Result := About + UISize(T.OutSize);
  end;

  procedure AddFinal(const Name, M: String; const X: TArray<String>;
    const Stage: String);
  begin
    Insert(NewTrial(Name, M, X + [Stage]), Final, Length(Final));
    Final[High(Final)].OwnFinal := True;
  end;

  // Those added to Final from this one on.
  procedure RunAdded(From: Integer);
  var
    T: TTrials;
    N: Integer;
  begin
    T := Copy(Final, From, MaxInt);
    if T = nil then
      exit;
    RunTrials(T, Min(Length(T), Max(Jobs, 2)), False,
      'Trying the combinations');
    for N := 0 to High(T) do
      Final[From + N] := T[N];
  end;

  // 0.9.9at: a combination's depth (-d), how much it reads at a time (-c)
  // and its final stage, each tried on top of what was picked. The result,
  // if better, is one more combination, measured as the others.
  procedure Tune(Best: Integer; const Name: String;
    const Stages, Slower: TArray<String>);
  var
    T, U: TTrial;
    F: TTrials;
    X: TArray<String>;
    Depth, Chunk, Stage, S: String;
    N: Integer;
    Size: Int64;
    More: TArray<String>;
  begin
    if Best < 0 then
      exit;
    T := Final[Best];
    X := NoFinal(T);
    Stage := T.Extra[High(T.Extra)];
    Depth := '';
    Chunk := '';
    if (T.Method <> '') and (T.Method = DepthFor) then
    begin
      // the same codecs as in the last one: the same depth and chunk
      Depth := DepthBest;
      Chunk := ChunkBest;
    end
    else if T.Method <> '' then
    begin
      F := nil;
      // png's -d1 is part of it: one more
      if IndexStr('-d1', X) < 0 then
        Insert(NewTrial('-d1', T.Method, X + ['-d1', Stage]), F, 0)
      else
        Insert(NewTrial('-d2', T.Method, X + ['-d2', Stage]), F, 0);
      for N := 0 to High(F) do
        if IndexStr('-d1', X) >= 0 then
          Delete(F[N].Extra, IndexStr('-d1', X), 1);
      // (on samples it was looked for already: SetChunk. A game of 700 MB took
      // 0.2% less with it, for a third more time)
      if (ChunkArg = '') and not Sampled and (RealSize > 16 * CellSize) and
        ChunkFits(64) then
        Insert(NewTrial('-c64mb', T.Method, X + ['-c64mb', Stage]), F,
          Length(F));
      for N := 0 to High(F) do
        F[N].OwnFinal := True;
      RunTrials(F, Max(Jobs, 2), False, 'Trying -d and -c');
      Size := T.OutSize;
      for N := 0 to High(F) do
      begin
        // under 0.3%: more to scan for next to nothing
        if F[N].Ok and (F[N].Name <> '-c64mb') and
          (F[N].OutSize < Size - Size div 300) then
        begin
          Depth := F[N].Name;
          Size := F[N].OutSize;
        end;
        if F[N].Ok and (F[N].Name = '-c64mb') and
          (F[N].OutSize < T.OutSize - T.OutSize div 300) then
          Chunk := F[N].Name;
        DropFiles(F[N]);
      end;
      if Depth = '-d1' then
      begin
        F := nil;
        Insert(NewTrial('-d2', T.Method, X + ['-d2', Stage]), F, 0);
        F[0].OwnFinal := True;
        RunTrials(F, Max(Jobs, 2), False, 'Trying -d2');
        if F[0].Ok and (F[0].OutSize < Size - Size div 300) then
          Depth := '-d2';
        DropFiles(F[0]);
      end;
      DepthFor := T.Method;
      DepthBest := Depth;
      ChunkBest := Chunk;
    end;
    if Depth <> '' then
    begin
      if IndexStr('-d1', X) >= 0 then
        Delete(X, IndexStr('-d1', X), 1);
      X := X + [Depth];
    end;
    if Chunk <> '' then
      X := X + [Chunk];
    U := Unpack(T.Method, X, Jobs);
    if U.Ok then
    begin
      More := Copy(Stages);
      for S in WhichPay(U, Slower, Jobs) do
        // (tried once, as a combination of its own: it takes minutes)
        if SlowStage(S) then
        begin
          AddFinal(Name, T.Method, X, S);
          Insert(S, LimitStages, 0);
        end
        else
          More := More + [S];
      F := TryStages(U, [Stage] + More, Jobs);
      // the one it has first; another if it saves 0.1% or more
      Size := High(Int64);
      if F[0].Ok then
        Size := F[0].OutSize;
      for N := 1 to High(F) do
        if F[N].Ok and (F[N].OutSize < Size - Size div 1000) then
        begin
          Size := F[N].OutSize;
          Stage := F[N].Name;
        end;
      for N := 0 to High(F) do
        DropFiles(F[N]);
    end;
    DropFiles(U);
    if (Depth <> '') or (Chunk <> '') or
      (Stage <> T.Extra[High(T.Extra)]) then
      AddFinal(Name, T.Method, X, Stage);
  end;

  // 0.9.9at: the smallest that decodes within Limit: each combination so far
  // (and no codec at all) with each final stage, from the smallest of them,
  // until one does (or one of those already measured). Its index in Final,
  // or -1.
  function FindWithin(const Stages: TArray<String>): Integer;
  var
    From: TTrials;
    U: TTrial;
    F: TTrials;
    N, Best, Tries, Sure, Known: Integer;
    Use: TArray<String>;
    Seen: TStringList;
    Names, Methods: TArray<String>;
    Extras: TArray<TArray<String>>;
    Sizes: TArray<Int64>;
    Slow: TArray<Double>; // each stage's last time, for a byte to unpack
    Least: Int64;         // the smallest that is fast enough so far

    procedure Take(const T: TTrial; const X: TArray<String>);
    var
      J, K: Integer;
      Fine: Boolean;
      Id: String;
    begin
      Id := T.Method + ' ' + String.Join(' ', X);
      if Seen.IndexOf(Id) >= 0 then
        exit;
      Seen.Add(Id);
      U := Unpack(T.Method, X, Jobs);
      // the codecs alone take longer than that: no final stage helps
      if U.Ok and Decodes(U) and (U.Whole <= Limit) then
      begin
        F := TryStages(U, Use, Jobs);
        while True do
        begin
          K := -1;
          for J := 0 to High(F) do
            if F[J].Ok and ((K < 0) or (F[J].OutSize < F[K].OutSize)) then
              K := J;
          // not smaller than one there is already
          if (K < 0) or (F[K].OutSize >= Least) then
            break;
          // a stage far too slow after other codecs is so after these
          if Slow[K] * (U.OutSize / U.Factor) > Limit * 1.5 then
          begin
            F[K].Ok := False;
            continue;
          end;
          // (both stages run at once: their sum is the most it takes)
          Fine := Decodes(F[K]);
          Slow[K] := F[K].Whole / Max(U.OutSize / U.Factor, 1);
          if Fine and (Max(U.Whole, F[K].Whole) <= Limit) then
          begin
            Insert(F[K].Name, Names, Length(Names));
            Insert(T.Method, Methods, Length(Methods));
            Insert(X, Extras, Length(Extras));
            Insert(F[K].OutSize, Sizes, Length(Sizes));
            if U.Whole + F[K].Whole <= Limit then
            begin
              Least := F[K].OutSize;
              Sure := High(Sizes);
              break;
            end;
          end;
          F[K].Ok := False;
        end;
        for J := 0 to High(F) do
          DropFiles(F[J]);
      end;
      DropFiles(U);
    end;

  begin
    Names := nil;
    Methods := nil;
    Extras := nil;
    Sizes := nil;
    SetLength(Slow, Length(Stages));
    Least := High(Int64);
    Sure := -1;
    From := nil;
    Known := -1;
    for N := 0 to High(Final) do
      if Final[N].Ok and Kept(Final[N], N, Bal, Fst, Mx) then
      begin
        Insert(Final[N], From, Length(From));
        if Final[N].Restored and (Final[N].Whole <= Limit) and
          ((Known < 0) or (Final[N].OutSize < Final[Known].OutSize)) then
          Known := N;
      end;
    Result := Known;
    if Known >= 0 then
    begin
      Least := Final[Known].OutSize;
      // max has the smallest there is, unless balanced came out smaller
      if (Known = Mx) and ((Bal < 0) or not Final[Bal].Ok or
        (Final[Mx].OutSize <= Final[Bal].OutSize)) then
        exit;
    end;
    // -zsp46 after max is measured already: far too slow, not tried again
    Use := Copy(Stages);
    if (Mx >= 0) and SlowStage(FinalStage(Final[Mx])) and (Final[Mx].Whole >
      Limit * 1.5) and (Use[0] = FinalStage(Final[Mx])) then
      Delete(Use, 0, 1);
    Seen := TStringList.Create;
    try
      // from the most work to none
      for N := High(From) downto 0 do
        Take(From[N], NoFinal(From[N]));
      Take(NewTrial('', '', nil), nil);
    finally
      Seen.Free;
    end;
    // from the smallest: the whole combination, measured; the last try is
    // for the one that is fast enough even if its two stages took turns
    for Tries := 1 to 7 do
    begin
      Best := -1;
      for N := 0 to High(Sizes) do
        if (Sizes[N] >= 0) and ((Best < 0) or (Sizes[N] < Sizes[Best])) then
          Best := N;
      if (Tries = 7) and (Sure >= 0) and (Sizes[Sure] >= 0) then
        Best := Sure;
      if Best < 0 then
        exit;
      AddFinal('limit', Methods[Best], Extras[Best], Names[Best]);
      RunAdded(High(Final));
      with Final[High(Final)] do
        if Ok then
        begin
          Restored := Decodes(Final[High(Final)]);
          if Restored and (Whole <= Limit) then
            exit(High(Final));
        end;
      DropFiles(Final[High(Final)]);
      SetLength(Final, Length(Final) - 1);
      Sizes[Best] := -1;
    end;
  end;

begin
  Samples := nil;
  Limit := InstallLimit(Flags);
  LimitText := Copy(FlagValue(Flags, '-install'), 9, MaxInt);
  if LimitText.StartsWith(':') then
    Delete(LimitText, 1, 1);
  if (LimitText <> '') and CharInSet(LimitText[Length(LimitText)],
    ['0' .. '9']) then
    LimitText := LimitText + 's';
  Lim := -1;
  RunNo := 0;
  DepthFor := '';
  ChunkArg := '';
  Untried := 0;
  Asked := FlagValue(Flags, '-m') <> '';
  Far := 0;
  SlowAfter := StrToIntDef(GetEnvironmentVariable('YTOOL_ANALYZE_SLOW'),
    SlowSeconds);
  WholeMost := StrToIntDef(GetEnvironmentVariable('YTOOL_ANALYZE_WHOLE'),
    WholeSeconds);
  Wholes := nil;
  Unpackers := nil;
  WholePays := False;
  OnlyOsrep := False;
  SaidSlow := False;
  Packed0 := Default(TWhole);
  MostTime := StrToIntDef(GetEnvironmentVariable('YTOOL_ANALYZE_MOST'),
    MostSeconds);
  OsrepPays := False;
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
  // 0.9.9at: the codecs are compared after -l9 unless -l# is given. After -l3
  // unpacked pixels or audio looked like a loss (30 PNGs: preflate +0.2%), so
  // 0.9.9s compared after -zsp; -l9 leaves less than -zsp on all that was
  // measured (text, programs, pixels, audio, two games) and is faster.
  // fast: -l6 unless -l# is given (30 PNGs: 21.8 MB with -l6, 29.8 with -l3,
  // in about the same time)
  LevelGiven := S <> '';
  FastFinal := IfThen(S = '', '-l6', LevelArg);
  // Trials run side by side, each with its share of the CPUs.
  Jobs := EnsureRange(CPUCores div 4, 1, 8);
  ThreadsArg := FlagValue(Flags, '-t');
  Threads := Max(1, CPUCores div Jobs);
  DecodeThreads := ThreadsArg;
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
    for I := 0 to High(Trials) do
      DropFiles(Trials[I]);
    if Trials[0].Ok then
      TrySmaller;

    Base := Trials[0];
    BaseSize := Base.OutSize;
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
        Row(Name, Format('%d / %d', [Processed, Found]), IfThen(Smaller and
          (About = ''), '~', '') + UISize(OutSize),
          Pct(OutSize, Base.OutSize), IfThen(Partly, 'over ', '') +
          Format('%.1f s', [Seconds]));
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
    S := '';
    M := '';
    for I := 1 to High(Trials) do
      if Trials[I].Partly then
        M := M + ' ' + Trials[I].Name;
    if M <> '' then
      WriteLine(UIDim('  too slow on some of the ' + IfThen(Sampled,
        'samples', 'data') + ', where it counts as no codec:' + M));
    M := '';
    for I := 1 to High(Trials) do
      if Trials[I].Partly then
        continue
      else if Trials[I].Smaller then
        S := S + ' ' + Trials[I].Name
      else if Trials[I].TooSlow then
        M := M + '+' + Trials[I].Name;
    if S <> '' then
      WriteLine(UIDim('  slow, measured on a few MB of the ' + IfThen(
        Sampled, 'samples', IfThen(IsFolder, 'folder', 'file')) + ':' + S));
    if M <> '' then
      WriteLine(UIDim('  too slow to measure here: ytool analyze -m' +
        Copy(M, 2, MaxInt) + ' waits for ' + IfThen(Pos('+', Copy(M, 2,
        MaxInt)) > 0, 'them', 'it')));
    if Skipped.Count > 0 then
      WriteLine(UIDim('  not tried, library not found next to ytool: ' +
        StringReplace(Trim(Skipped.Text), sLineBreak, ' ', [rfReplaceAll])));
    WriteLine('');

    // 0.9.9au: ppa takes the PNGs only: the best of the others for the rest
    J := Groups.IndexOf('deflate');
    if (J >= 0) and (Trials[BestIdx[J]].Name = 'ppa') then
    begin
      K := -1;
      for I := 1 to High(Trials) do
        if Trials[I].Ok and (Trials[I].Group = 'deflate') and
          not MatchStr(Trials[I].Name, ['ppa', 'png']) and
          (Trials[I].Processed > 0) and (Trials[I].OutSize < Base.OutSize -
          Base.OutSize div 1000) and ((K < 0) or
          (Trials[I].OutSize < Trials[K].OutSize)) then
          K := I;
      if K >= 0 then
        Trials[BestIdx[J]].Method := 'ppa+' + Trials[K].Method;
    end;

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
      LimitSlow(Final);
      RunTrials(Final, Max(Jobs, 2), False, 'Trying with -osrep');
      SayStopped(Final);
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

    if Sampled then
      TryWhole;
    if WholePays then
    begin
      // measured with -osrep: that hint is of no use now
      FarNote := '';
      if Groups.Count = 0 then
        HidIdx := WholeIdx;
    end
    else if OnlyOsrep then
    begin
      DropUnpackers;
      FarNote := Format('it repeats data far apart, packed as it is: with ' +
        '%s-osrep, %s instead of %s (%s)', [IfThen(Packed0.Method <> '', '-m' +
        Packed0.Method + ' ', ''), UISize(Packed0.OutSize),
        UISize(BaseSize), Pct(Packed0.OutSize, BaseSize)]);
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

    // 0.9.9at: with no codec that pays, the final stage is still to choose
    // (not with -l#, which chose it, nor on data that does not compress)
    NoCodec := (Groups.Count = 0) and (Length(HidIdx) = 0) and
      (not LevelGiven or (Limit > 0)) and
      ((Base.OutSize < RealSize - RealSize div 50) or OnlyOsrep or
      ((Limit > 0) and (FarNote <> '')));
    if (Groups.Count = 0) and (Length(HidIdx) = 0) then
    begin
      // one that failed or was too slow is not known to be of no use
      if OnlyOsrep then
        WriteLine('Unpacking this ' + IfThen(IsFolder, 'folder', 'file') +
          ' does not pay: -osrep alone leaves as little.')
      else
        WriteLine(IfThen(Unknown.Count = 0, 'No codec', 'None of the codecs ' +
        'that ended') + ' makes this ' + IfThen(IsFolder, 'folder', 'file') +
        ' smaller' + IfThen(WholeNote <> '', ' on the samples', '') +
        ' after ' + LevelArg + IfThen((FarNote = '') and (WholeNote = '') and
        (Unknown.Count = 0), IfThen(NoCodec, ': only the final stage counts.',
        IfThen(LevelGiven, '.', ': precomp would only add work.')), '.'));
      if Sampled and (Unknown.Count = 0) and (Wholes = nil) and
        (WholeNote = '') then
        WriteLine(UIDim('  (in the samples; -full tries them on all of it)'));
      if Unknown.Count > 0 then
        WriteLine(UIYellow('  not known: ') + StringReplace(Trim(Unknown.Text),
          sLineBreak, ' ', [rfReplaceAll]) + IfThen(Asked, ' (failed)',
          ' (failed or too slow; analyze -m' + Unknown[0] + ' waits for it)'));
      for I := 0 to Hints.Count - 1 do
        WriteLine(UIYellow('  hint: ') + Hints[I]);
      if (FarNote <> '') and not NoCodec then
      begin
        // of a sampled input, not measured: said so
        WriteLine('');
        WriteLine(UIBold('Recommended: ') + UICyan('ytool precomp -osrep ' +
          LevelArg + ' input output'));
        WriteLine('  ' + FarNote);
      end;
      if not NoCodec then
      begin
        if WholeNote <> '' then
          WriteLine(UIYellow('  hint: ') + WholeNote);
        if Limit > 0 then
          WriteLine(UIDim('  -install: with nothing to unpack, it takes what ' +
            'copying it takes'));
        exit;
      end;
      Hints.Clear;
      WriteLine('');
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
      // 0.9.9au: the best one may be far too slow: the best of the others
      K := -1;
      for J := 1 to High(Trials) do
        if Trials[J].Ok and (Trials[J].Group = Groups[I]) and
          (Trials[J].Processed > 0) and not Trials[J].Smaller and
          not IsSlow(Trials[J], Base) and (Trials[J].OutSize < Base.OutSize -
          Base.OutSize div 1000) and ((K < 0) or (Trials[J].OutSize <
          Trials[K].OutSize)) then
          K := J;
      if K >= 0 then
        FastIdx[I] := K;
      Gain := Base.OutSize - Trials[FastIdx[I]].OutSize;
      for J := 1 to High(Trials) do
        if Trials[J].Ok and (Trials[J].Group = Groups[I]) and
          (Trials[J].Processed > 0) and
          not Trials[J].Smaller and
          (Base.OutSize - Trials[J].OutSize >= Gain * 7 div 10) and
          (Trials[J].Seconds < Trials[FastIdx[I]].Seconds) then
          FastIdx[I] := J;
    end;
    // 0.9.9s: the final stage is measured too: on TUNIC's samples -l6 left
    // less than -zsp. Each candidate first in the order of preference
    // (fast-lzma2 decodes faster); a later one is kept if it saves 0.1%.
    // BalMore, and BalSlower and MaxSlower where they pay (WhichPay): tried
    // once the codecs are picked (Tune). Balanced's decode fast. LimitStages:
    // for -install, from slow to fast to decode, -zsp46 added if it paid.
    BalFinals := ['-l9'];
    MaxFinals := ['-l10'];
    BalMore := ['-l10'];
    BalSlower := nil;
    MaxSlower := nil;
    LimitStages := ['-l10', '-l9', '-l6'];
    if ZspAvailable then
    begin
      BalSlower := ['-zsp:ma:lzma:9'];
      MaxSlower := ['-zsp:ma:lzma:9', '-zsp46'];
      LimitStages := ['-zsp:ma:lzma:9', '-l10', '-l9', '-l6',
        '-zsp:ma:zstd:22'];
    end;
    Final := nil;
    // fast: with no codec first (unpacked streams can leave fast-lzma2 more
    // to do than they save), then the quick codecs
    Insert(NewTrial('fast ', '', [FastFinal]), Final, Length(Final));
    Final[High(Final)].OwnFinal := True;
    if WholePays then
      FastIdx := WholeIdx;
    Combine(Trials, FastIdx, FastIdx, Base, 0, M, X);
    // all of it says better than a sample on busy CPUs if they are slow
    if WholePays and (Wholes[1].Seconds <= 12 * Wholes[0].Seconds + 2) then
    begin
      M := Wholes[1].Method;
      X := Wholes[1].Extra;
    end;
    if M <> '' then
    begin
      if OsrepPays and (WholePays or OnlyOsrep) then
        X := X + ['-osrep'];
      Insert(NewTrial('fast', M, X + [FastFinal]), Final, Length(Final));
      Final[High(Final)].OwnFinal := True;
    end;
    if OnlyOsrep then
      AddFinal('fast', '', ['-osrep'], FastFinal);
    // balanced: each final stage, without and with -dd
    Combine(Trials, BestIdx, FastIdx, Base, 1, M, X);
    // slow ones that gain under 5% are all there is: better than none
    if M = '' then
      Combine(Trials, BestIdx, FastIdx, Base, 2, M, X);
    // (one of them may have to be stopped: no codec first)
    if (SlowIn(M) <> '') and (Wholes = nil) then
      AddFinal('balanced', '', IfThen(FarNote <> '', '-osrep', '').Split([' '],
        TStringSplitOptions.ExcludeEmpty), BalFinals[0]);
    if WholePays then
    begin
      M := Wholes[BalSet].Method;
      X := Wholes[BalSet].Extra;
    end;
    // the codecs pay on the samples, not on all of it: no codec first
    if (Wholes <> nil) and not WholePays then
      if FarNote <> '' then
        AddFinal('balanced', '', ['-osrep'], BalFinals[0])
      else
        AddFinal('balanced', '', nil, BalFinals[0]);
    if (M <> '') or NoCodec then
      for S in BalFinals do
      begin
        // with much repeated far back, -osrep, tried to decode as the rest
        if (FarNote <> '') or WholePays and OsrepPays then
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
    if WholePays then
    else if Length(HidIdx) > 0 then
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
    if WholePays then
    begin
      M := Wholes[MaxSet].Method;
      X := Wholes[MaxSet].Extra;
    end
    else
      Combine(Trials, AllIdx, AllAlt, Base, 2, M, X);
    for S in MaxFinals do
    begin
      Insert(NewTrial('max', M, X + ['-osrep', S]), Final, Length(Final));
      Final[High(Final)].OwnFinal := True;
    end;
    // and without the slow ones, if those are stopped
    if (SlowIn(M) <> '') and not WholePays then
    begin
      AllIdx := Copy(AllIdx);
      for I := High(AllIdx) downto 0 do
        if Trials[AllIdx[I]].Smaller then
          Delete(AllIdx, I, 1);
      Combine(Trials, AllIdx, AllIdx, Base, 2, M, X);
      AddFinal('max', M, X + ['-osrep'], MaxFinals[0]);
    end;
    LimitSlow(Final);
    // the most of them at once: each its share of the CPUs
    RunTrials(Final, Min(Length(Final), Max(Jobs, 2)), False,
      'Trying the combinations');
    SayStopped(Final);
    // the one that was run on all of it too, next to the others: what they
    // take is by this one (with Refs, other runs shared the CPUs)
    for I := Low(Final) to High(Final) do
      if Final[I].Ok and RanWhole(Final[I]) then
        if ByPacked(Final[I].Method, Final[I].Extra) then
          Packed0.TimeFactor := Packed0.Seconds / Max(Final[I].Seconds *
            (RealSize / Max(InSize, 1)), 0.001)
        else
          with Wholes[WholeOf(Final[I].Method)] do
            TimeFactor := Seconds / Max(Final[I].Seconds * (RealSize /
              Max(InSize, 1)), 0.001);
    // balanced: -dd only if it saves 0.1% or more; fast: the codecs only
    // if they save 0.1% or more
    Bal := Pick(Final, 'balanced');
    Fst := Pick(Final, 'fast');
    Mx := Pick(Final, 'max');
    for I := Low(Final) to High(Final) do
      if not Kept(Final[I], I, Bal, Fst, Mx) then
        DropFiles(Final[I]);
    // 0.9.9at: then what those have not tried
    J := Length(Final);
    // (not what took minutes: each try would take as long)
    if (Bal >= 0) and ((Final[Bal].Most = 0) or (Final[Bal].Seconds < 60)) then
      Tune(Bal, 'balanced tuned', BalMore, BalSlower);
    if (Mx >= 0) and ((Final[Mx].Most = 0) or (Final[Mx].Seconds < 60)) then
      Tune(Mx, 'max tuned', [], MaxSlower);
    RunAdded(J);
    Bal := Pick(Final, 'balanced');
    Mx := Pick(Final, 'max');
    if Sampled then
      MeasureDecode;
    // each one that is kept is checked: its .ytp decodes to the input
    AllRestored := True;
    for I := Low(Final) to High(Final) do
      with Final[I] do
        if Ok and Kept(Final[I], I, Bal, Fst, Mx) then
        begin
          Restored := Decodes(Final[I]);
          AllRestored := AllRestored and Restored;
        end;
    if Limit > 0 then
    begin
      // one of those may be all it takes
      Lim := FindWithin(LimitStages);
      if Lim >= 0 then
        AllRestored := AllRestored and Final[Lim].Restored;
    end;
    WriteLine('');
    // the recommendation: balanced, else fast, else max (each checked above)
    if Lim >= 0 then
      Main := Lim
    else if Bal >= 0 then
      Main := Bal
    else if Fst >= 0 then
      Main := Fst
    else
      Main := Mx;
    if Main < 0 then
      raise Exception.Create('precomp failed on every combination: ' +
        Trim(String(Final[0].Log)));
    // one that did not decode back is not recommended if another did
    if not Final[Main].Restored then
    begin
      if (Mx >= 0) and Final[Mx].Restored then
        Main := Mx
      else if (Fst >= 0) and Final[Fst].Restored then
        Main := Fst;
    end;
    // -install and none is that fast: the fastest there is, and said so
    if (Limit > 0) and (Lim < 0) then
    begin
      for I := Low(Final) to High(Final) do
        if Final[I].Ok and Kept(Final[I], I, Bal, Fst, Mx) and
          Final[I].Restored and ((Final[I].Whole < Final[Main].Whole) or
          not Final[Main].Restored) then
          Main := I;
      WriteLine(UIYellow(Format('None decodes within %s on this PC: ' +
        'of the combinations below, the fastest takes about %s', [LimitText,
        TimeStr(Final[Main].Whole)])));
    end;
    WriteLine(UIBold('Recommended: ') + UICyan(Command(Final[Main])));
    WriteLine(Format('  ' + SizeText(Final[Main]) + ' instead of %s with no ' +
      'codec and %s (%s), %.1f s, decodes in %.1f s%s', [UISize(BaseSize),
      LevelArg, Pct(Final[Main].OutSize, BaseSize), Final[Main].Seconds,
      Final[Main].DecodeSeconds, IfThen(Sampled, ' on the samples', '')]));
    if Sampled then
      WriteLine(UIDim('  ' + Estimate(Final[Main], RealSize, InSize)));
    if Lim >= 0 then
      WriteLine(Format('  the smallest found that decodes within %s: about ' +
        '%s on this PC (a slower one takes longer)', [LimitText,
        TimeStr(Final[Lim].Whole)]));
    WriteLine('');
    WriteLine(UIBold('Other combinations:'));
    for I := Low(Final) to High(Final) do
      with Final[I] do
      begin
        if (I = Main) or not Kept(Final[I], I, Bal, Fst, Mx) then
          continue;
        if not Ok then
        begin
          WriteLine('  ' + UIPad(Trim(Name), 10) + WhyNone(Trim(Name)));
          continue;
        end;
        if Command(Final[I]) = Command(Final[Main]) then
          continue;
        // tuned, balanced and max may end up being the same one
        if ((I = Bal) or (I = Mx)) and (Bal >= 0) and (Mx >= 0) and
          (I = Max(Bal, Mx)) and (Min(Bal, Mx) <> Main) and
          (Command(Final[Bal]) = Command(Final[Mx])) then
        begin
          WriteLine('  ' + UIPad(Name.Split([' '])[0], 10) + 'the same as ' +
            Final[Min(Bal, Mx)].Name.Split([' '])[0]);
          continue;
        end;
        WriteLine('  ' + UIPad(Name.Split([' '])[0], 10) + UICyan(Command(Final[I])));
        WriteLine(Format('  %s' + SizeText(Final[I]) + ' (%s), %.1f s, ' +
          'decodes in %.1f s%s', [UIPad('', 10), Pct(OutSize, BaseSize), Seconds,
          DecodeSeconds, IfThen(Sampled, ' on the samples', '')]));
        if Sampled then
          WriteLine(UIDim('  ' + UIPad('', 10) + Estimate(Final[I], RealSize,
            InSize)));
      end;
    // 0.9.9s: a combination none of whose trials ran is said, not left out
    if Fst < 0 then
      WriteLine('  ' + UIPad('fast', 10) + WhyNone('fast'));
    if (Bal < 0) and (Main <> Bal) and HasTrial(Final, 'balanced') then
      WriteLine('  ' + UIPad('balanced', 10) + WhyNone('balanced'));
    if Mx < 0 then
      WriteLine('  ' + UIPad('max', 10) + WhyNone('max'));
    WriteLine(UIDim('  fast: the quick codecs and ' + FastFinal +
      '; balanced: the best codecs, -dd if it helps, and ' +
      String.Join(' or ', BalFinals) + '; max: all of them, slow ones too, ' +
      '-osrep and ' + String.Join(' or ', MaxFinals)));
    WriteLine(UIDim('  the last two, with -d, -c or another final stage where ' +
      'that leaves less'));
    if Wholes <> nil then
      WriteLine(UIDim('  each size: the samples'', by what all of it gave with ' +
        'those codecs'))
    else if Sampled then
      WriteLine(UIDim('  repeated data far apart (what -dd and -osrep find) ' +
        'shows little in samples: on the whole input they can do better'));
    if FarNote <> '' then
      WriteLine(UIYellow('  hint: ') + FarNote);
    if WholeNote <> '' then
      WriteLine(UIYellow('  hint: ') + WholeNote);
    if AllRestored then
      WriteLine(UIGreen('  checked: each one decodes back byte for byte'))
    else
      for I := Low(Final) to High(Final) do
        if Final[I].Ok and not Final[I].Restored and
          Kept(Final[I], I, Bal, Fst, Mx) then
          WriteLine(UIRed('  ' + Trim(Final[I].Name) + ': its .ytp did not decode ' +
            'back to the input. If the temporary folder is not full, please ' +
            'report this ' + IfThen(IsFolder, 'folder', 'file')));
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
  WriteLine('  keep: the size after the final compressor (-l9, or -l# if given)');
  WriteLine('  against no codec. Then three combinations, each measured and');
  WriteLine('  checked to decode back:');
  WriteLine('    fast      the quick codecs and -l6 (fast-lzma2 also decodes fast)');
  WriteLine('    balanced  the best codec of each kind, -dd if it helps, and -l9');
  WriteLine('              (the one recommended)');
  WriteLine('    max       all of them, slow ones too (fsb), -osrep, and -l10');
  WriteLine('  Then -d, -c and other final stages (-zsp:ma, -zsp46) are tried on the');
  WriteLine('  last two, and used if they leave less.');
  WriteLine('  -mpng is tried as precomp needs it: -mpng+preflate -d1.');
  WriteLine('  Writes nothing. Over 64 MB: it reads all of the input to see where each');
  WriteLine('  kind of data is, and tries the codecs on samples of each kind.');
  WriteLine('  Where much is unpacked, no codec and the best codecs are also run on');
  WriteLine('  all of the input: at most 15 minutes, and it says so.');
  WriteLine('  A folder is tried as precomp reads it: all its files, one after');
  WriteLine('  another.');
  HelpSection('Examples');
  WriteLine('  ytool analyze game.pak');
  WriteLine('  ytool analyze GameFolder');
  WriteLine('  ytool analyze -install:2m GameFolder');
  WriteLine('  ytool analyze -mzlib+preflate+zstd -l9 -full game.pak');
  HelpSection('Options');
  HelpOption('-m<codecs>', 'only these codecs, joined with +');
  HelpOption('-l#', 'compare the codecs after -l# (1-10) instead of -l9; ' +
    'fast uses it too');
  HelpOption('-full', 'the whole file or folder, not samples');
  HelpOption('-install:<time>', 'recommend the smallest that decodes within ' +
    'that time');
  HelpOption('', 'on this PC, estimated: -install:90s, -install:2m, -install:1h');
  HelpOption('-t#', 'threads for each trial', 'a share of the CPUs');
  HelpOption('-v', 'also list the codecs that found no streams');
  WriteLine('');
end;

end.
