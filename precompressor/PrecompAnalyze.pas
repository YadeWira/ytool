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
  Utils, Cleanup, CliUI, PrecompHelp,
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
  // Above this, the trials run on samples spread over the file instead of
  // the whole of it (-full: the whole file or folder).
  SampleLimit: Int64 = 64 * 1024 * 1024;
  SampleSlices = 8;
  DefaultLevel = 3;

type
  TTrial = record
    Name: String;              // what the report calls it
    Method: String;            // -m value, '' for none
    Group: String;             // the codec's group (CodecTable)
    Extra: TArray<String>;     // more precomp options (-dd)
    OwnFinal: Boolean;         // Extra has its final stage (-zsp..), not -l#
    Restored: Boolean;         // its .ytp decoded back to the input
    DecodeSeconds: Double;
    OutPath: String;
    Proc: TProcess;
    Log: AnsiString;
    Started, Done, Ok: Boolean;
    StartTime: TDateTime;
    Seconds: Double;
    OutSize: Int64;
    Processed, Found: Integer;
  end;

  TTrials = TArray<TTrial>;

var
  SelfExe, WorkDir, InputFile, LevelArg, ThreadsArg: String;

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

// Where a container starts whose streams are found from a table in it
// (0.9.9n): a piece of the sample starts there, or its codec gets no table
// and finds nothing. TUNIC.tar (1.65 GB): none of the 8 pieces held the
// start of its Unity bundle, and analyze said "no streams for: unity",
// where -munity takes 85 MB off the whole game.
const
  AnchorSigs: array [0 .. 0] of AnsiString = ('UnityFS'#0);
  AnchorNames: array [0 .. 0] of String = ('Unity bundle');
  AnchorPieces = 4;
  AnchorPiece = 8 * 1024 * 1024;
  SigMax = 8;

var
  AnchorsFound: Integer;
  AnchorKinds: String;

// The input as one file: SampleSlices pieces spread over it, start and end
// included, written one after another (streams anywhere in it get a chance,
// where the first 64 MB alone, in 0.9.9b, only showed the start of an
// archive), and up to AnchorPieces more where a container of AnchorSigs
// starts; or, with Total = Size, all of it. A folder (0.9.9n) is read as
// precomp reads it, each file's name and size before its data, and the
// pieces are taken over all of that: the trials see what precomp would.
// One pass, from start to end: a folder's stream cannot seek.
function MakeSample(Src: TStream; Size, Total: Int64): String;
const
  N = 1 shl 20;
var
  OutF: TFileStream;
  Buf: TBytes;
  Slice, Abs, CopyTo, Stop: Int64;
  Starts: array [0 .. SampleSlices - 1] of Int64;
  NextStart, I, J, K, R, O: Integer;
  Hit: Boolean;
begin
  Result := WorkDir + 'sample.bin';
  AnchorsFound := 0;
  AnchorKinds := '';
  OutF := TFileStream.Create(Result, fmCreate);
  try
    if Total >= Size then
    begin
      CopyBytes(Src, OutF, Size);
      exit;
    end;
    Slice := Total div SampleSlices;
    for I := 0 to SampleSlices - 1 do
      Starts[I] := (Size - Slice) * I div (SampleSlices - 1);
    NextStart := 0;
    // bytes before Abs are read; a piece is copied up to CopyTo. The last
    // SigMax - 1 bytes of a buffer are kept at the start of the next one,
    // so a signature across two reads is found.
    SetLength(Buf, N + SigMax);
    Abs := 0;
    CopyTo := 0;
    K := 0;
    while Abs < Size do
    begin
      R := Src.Read(Buf[K], Min(Int64(N), Size - Abs));
      if R <= 0 then
        raise EReadError.Create('analyze: the input ended before its size');
      // Buf[0 .. K + R - 1] holds bytes Abs - K .. Abs + R - 1
      O := 0;
      while O < R do
      begin
        // where this buffer's next decision is: a planned piece, or a
        // signature (searched from here on)
        Stop := Abs + R;
        if (NextStart < SampleSlices) and (Starts[NextStart] < Stop) then
          Stop := Max(Starts[NextStart], Abs + O);
        if CopyTo > Abs + O then
        begin
          J := Min(Int64(R - O), CopyTo - (Abs + O));
          OutF.WriteBuffer(Buf[K + O], J);
          Inc(O, J);
          continue;
        end;
        if (NextStart < SampleSlices) and (Starts[NextStart] <= Abs + O) then
        begin
          CopyTo := Max(CopyTo, Starts[NextStart] + Slice);
          Inc(NextStart);
          continue;
        end;
        // a signature in Buf from the kept bytes on, before Stop
        Hit := False;
        if AnchorsFound < AnchorPieces then
          for I := K + O - IfThen(O = 0, K, 0) to K + (Stop - Abs) - 1 do
          begin
            for J := Low(AnchorSigs) to High(AnchorSigs) do
              if (I + Length(AnchorSigs[J]) <= K + R) and
                CompareMem(@Buf[I], @AnchorSigs[J][1], Length(AnchorSigs[J]))
              then
              begin
                Hit := True;
                Inc(AnchorsFound);
                if Pos(AnchorNames[J], AnchorKinds) = 0 then
                  AnchorKinds := AnchorKinds + IfThen(AnchorKinds <> '',
                    ', ', '') + AnchorNames[J];
                // the piece starts at the signature: one in the bytes kept
                // from the last read is written now, one further on is
                // reached by skipping to it
                if I < K + O then
                  OutF.WriteBuffer(Buf[I], K + O - I)
                else
                  O := I - K;
                CopyTo := Max(CopyTo, (Abs - K + I) + AnchorPiece);
                break;
              end;
            if Hit then
              break;
          end;
        if not Hit then
          O := Stop - Abs;
      end;
      Inc(Abs, R);
      // keep the end of what was read for the next search
      J := Min(SigMax - 1, K + R);
      Move(Buf[K + R - J], Buf[0], J);
      K := J;
    end;
  finally
    OutF.Free;
  end;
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
  FA := TFileStream.Create(A, fmOpenRead or fmShareDenyNone);
  FB := TFileStream.Create(B, fmOpenRead or fmShareDenyNone);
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

procedure Drain(var T: TTrial);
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

procedure StartTrial(var T: TTrial; Index: Integer);
var
  I: Integer;
begin
  T.OutPath := WorkDir + 'trial' + Index.ToString + '.ytp';
  T.Proc := TProcess.Create(nil);
  T.Proc.Executable := SelfExe;
  T.Proc.Parameters.Add('precomp');
  if T.Method <> '' then
    T.Proc.Parameters.Add('-m' + T.Method);
  for I := Low(T.Extra) to High(T.Extra) do
    T.Proc.Parameters.Add(T.Extra[I]);
  if not T.OwnFinal then
    T.Proc.Parameters.Add(LevelArg);
  T.Proc.Parameters.Add(ThreadsArg);
  T.Proc.Parameters.Add(InputFile);
  T.Proc.Parameters.Add(T.OutPath);
  // One pipe for both: precomp's summary goes to whichever it likes.
  T.Proc.Options := [poUsePipes, poStderrToOutPut];
  T.StartTime := Now;
  {$IFDEF UNIX}StartProcess(T.Proc){$ELSE}T.Proc.Execute{$ENDIF};
  T.Started := True;
end;

procedure FinishTrial(var T: TTrial);
var
  P: Integer;
  S: String;
begin
  Drain(T);
  T.Seconds := (Now - T.StartTime) * 86400;
  T.Ok := (T.Proc.ExitStatus = 0) and FileExists(T.OutPath);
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

// Runs every trial, Jobs at a time.
procedure RunTrials(var T: TTrials; Jobs: Integer; const What: String);
var
  I, Running, DoneCount: Integer;
  Busy: Boolean;
begin
  DoneCount := 0;
  for I := Low(T) to High(T) do
    if T[I].Done then
      Inc(DoneCount);
  while DoneCount < Length(T) do
  begin
    Busy := False;
    Running := 0;
    for I := Low(T) to High(T) do
      if T[I].Started and not T[I].Done then
        Inc(Running);
    for I := Low(T) to High(T) do
      if (Running < Jobs) and not T[I].Started then
      begin
        StartTrial(T[I], I);
        Inc(Running);
        Busy := True;
      end;
    for I := Low(T) to High(T) do
      if T[I].Started and not T[I].Done then
      begin
        Drain(T[I]);
        if not T[I].Proc.Running then
        begin
          FinishTrial(T[I]);
          Inc(DoneCount);
          Busy := True;
        end;
      end;
    if UIIsTTY then
      UIStatus(Format('%s: %d of %d', [What, DoneCount, Length(T)]));
    if not Busy then
      Sleep(10);
  end;
  if UIIsTTY then
    UIStatusClear;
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
  Parts: TStringList;
  P: TArray<String>;
begin
  M := '';
  X := nil;
  Parts := TStringList.Create;
  try
    for I := Low(Idx) to High(Idx) do
    begin
      K := Idx[I];
      // balanced: a slow best codec that gains under 5% gives way to the
      // group's quick one (Alt), if that one is not slow too
      if (Mode = 1) and IsSlow(Trials[K], Base) and
        (Base.OutSize - Trials[K].OutSize < Base.OutSize div 20) then
        K := Alt[I];
      with Trials[K] do
      begin
        if IsSlow(Trials[K], Base) and (Mode < 2) then
          continue;
        P := Method.Split(['+']);
        for J := Low(P) to High(P) do
          if Parts.IndexOf(P[J]) < 0 then
            Parts.Add(P[J]);
        for J := Low(Extra) to High(Extra) do
          if IndexStr(Extra[J], X) < 0 then
            Insert(Extra[J], X, Length(X));
      end;
    end;
    for I := 0 to Parts.Count - 1 do
      M := M + IfThen(M <> '', '+', '') + Parts[I];
  finally
    Parts.Free;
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
  for I := Low(T.Extra) to High(T.Extra) do
    Result := Result + ' ' + T.Extra[I];
  if not T.OwnFinal then
    Result := Result + ' ' + LevelArg;
  Result := Result + ' input output';
end;

// The size and time on the whole input, from the samples', rounded.
function Estimate(const T: TTrial; RealSize, InSize: Int64): String;
var
  F: Double;
  Secs: Int64;
begin
  F := RealSize / Max(InSize, 1);
  Secs := Round(T.Seconds * F);
  if Secs < 120 then
    Result := Format('%d s', [Max(Secs, 1)])
  else if Secs < 7200 then
    Result := Format('%d min', [Round(Secs / 60)])
  else
    Result := Format('%.1f h', [Secs / 3600]);
  Result := Format('on all of it, about %s and %s with %s', [UISize(Round(
    T.OutSize * F)), Result, ThreadsArg]);
end;

// T's .ytp decodes to the trial input, byte for byte.
function Decodes(const Ytp: String; Index: Integer; out Seconds: Double)
  : Boolean;
var
  Restored: String;
  T0: TDateTime;
begin
  T0 := Now;
  Restored := WorkDir + 'restored' + Index.ToString + '.bin';
  with TProcess.Create(nil) do
    try
      Executable := SelfExe;
      Parameters.Add('decode');
      Parameters.Add(ThreadsArg);
      Parameters.Add(Ytp);
      Parameters.Add(Restored);
      Options := [poWaitOnExit, poNoConsole];
      Execute;
    finally
      Free;
    end;
  Seconds := (Now - T0) * 86400;
  Result := SameContent(InputFile, Restored);
  DeleteFile(Restored);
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
  Codecs: TArray<TCodecInfo>;
  Only: TStringList;
  Trials, Final: TTrials;
  Base: TTrial;
  Groups, Hints, Skipped, Silent, Unrebuilt: TStringList;
  RealSize, InSize, FreeRoom, Need: Int64;
  I, J, Jobs, Threads, Level: Integer;
  Sampled, Verbose, IsFolder: Boolean;
  Folder: TDirInputStream;
  Src: TFileStream;
  FolderFiles: Integer;
  S, M, FastFinal: String;
  BalFinals, MaxFinals: TArray<String>;
  X: TArray<String>;
  BestIdx, FastIdx: array of Integer;
  Gain: Int64;
  Bal, Main, Fst, Mx: Integer;
  AllRestored: Boolean;
begin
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
  Hints := TStringList.Create;
  Skipped := TStringList.Create;
  Silent := TStringList.Create;
  Unrebuilt := TStringList.Create;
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
    if Sampled then
      WriteLine(UIDim(Format('  %d pieces of %s from all over the ' +
        IfThen(IsFolder, 'folder', 'file') + ' (-full: the whole ' +
        IfThen(IsFolder, 'folder', 'file') + ', slower)', [SampleSlices,
        UISize(SampleLimit div SampleSlices)])));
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
      InputFile := MakeSample(Folder, RealSize, IfThen(Sampled, SampleLimit,
        RealSize));
      InSize := FileSize(InputFile);
      FreeAndNil(Folder);
    end
    else if Sampled then
    begin
      Src := TFileStream.Create(InputPath, fmOpenRead or fmShareDenyNone);
      try
        InputFile := MakeSample(Src, RealSize, SampleLimit);
      finally
        Src.Free;
      end;
      InSize := FileSize(InputFile);
    end
    else
    begin
      InputFile := ExpandFileName(InputPath);
      InSize := RealSize;
    end;

    if AnchorsFound > 0 then
      WriteLine(UIDim(Format('  and %d more where a %s starts (its table ' +
        'is in it)', [AnchorsFound, AnchorKinds])));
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
    RunTrials(Trials, Jobs, 'Trying codecs');

    Base := Trials[0];
    if not Base.Ok then
      raise Exception.Create('precomp failed on this ' + IfThen(IsFolder, 'folder',
        'file') + ':' + sLineBreak +
        Trim(String(Base.Log)));
    Row(UIBold('codec'), UIBold('streams'), UIBold('size'), UIBold('vs none'),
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
          Row(Name, UIRed('failed'), '', '', '');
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
      WriteLine(UIDim('  no streams for: ' + StringReplace(Trim(Silent.Text),
        sLineBreak, ' ', [rfReplaceAll])));
    if Skipped.Count > 0 then
      WriteLine(UIDim('  not tried, library not found next to ytool: ' +
        StringReplace(Trim(Skipped.Text), sLineBreak, ' ', [rfReplaceAll])));
    WriteLine('');

    if Groups.Count = 0 then
    begin
      WriteLine('No codec makes this ' + IfThen(IsFolder, 'folder', 'file') +
        ' smaller after ' + LevelArg +
        ': precomp would only add work.');
      for I := 0 to Hints.Count - 1 do
        WriteLine(UIYellow('  hint: ') + Hints[I]);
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
    if M <> '' then
      for S in BalFinals do
      begin
        Insert(NewTrial('balanced', M, X + [S]), Final, Length(Final));
        Final[High(Final)].OwnFinal := True;
        Insert(NewTrial('balanced -dd', M, X + ['-dd', S]), Final,
          Length(Final));
        Final[High(Final)].OwnFinal := True;
      end;
    // max: every codec, OSREP, each final stage
    Combine(Trials, BestIdx, FastIdx, Base, 2, M, X);
    for S in MaxFinals do
    begin
      Insert(NewTrial('max', M, X + ['-osrep', S]), Final, Length(Final));
      Final[High(Final)].OwnFinal := True;
    end;
    // the most of them at once: each its share of the CPUs
    RunTrials(Final, Min(Length(Final), Max(Jobs, 2)),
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
          Restored := Decodes(OutPath, I, DecodeSeconds);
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
    WriteLine(Format('  %s instead of %s with no codec and %s (%s), %.1f s, ' +
      'decodes in %.1f s%s', [UISize(Final[Main].OutSize), UISize(Base.OutSize),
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
        WriteLine(Format('  %s%s (%s), %.1f s, decodes in %.1f s%s',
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
      if Assigned(Trials[I].Proc) then
        Trials[I].Proc.Free;
    for I := Low(Final) to High(Final) do
      if Assigned(Final[I].Proc) then
        Final[I].Proc.Free;
    Folder.Free;
    RemoveWorkDir;
    Only.Free;
    Groups.Free;
    Hints.Free;
    Skipped.Free;
    Silent.Free;
    Unrebuilt.Free;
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
  WriteLine('  Writes nothing. Over 64 MB: 8 pieces from all over the input.');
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
