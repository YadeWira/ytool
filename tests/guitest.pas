program guitest;

{ Tests gui/GuiJobs.pas, what ytool-gui does with files around a job, without
  a window (tests/regression.sh). guitest <ytool> <empty folder>: says what
  is wrong and ends with 1. }

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}BaseUnix,{$ENDIF}
  Classes, SysUtils, DirUtils, Process, GuiJobs;

var
  Bad: Integer = 0;
  Ytool, D: string;

procedure Check(Ok: Boolean; const What: string);
begin
  if Ok then
    exit;
  Inc(Bad);
  WriteLn('   ytool-gui: ', What);
end;

procedure Put(const F, S: string);
begin
  with TFileStream.Create(D + F, fmCreate) do
    try
      if S <> '' then
        WriteBuffer(S[1], Length(S));
    finally
      Free;
    end;
end;

function Get(const F: string): string;
begin
  Result := '';
  if not FileExists(D + F) then
    exit('(none)');
  with TFileStream.Create(D + F, fmOpenRead or fmShareDenyNone) do
    try
      SetLength(Result, Size);
      if Size > 0 then
        ReadBuffer(Result[1], Size);
    finally
      Free;
    end;
end;

// nothing of a job's own is left in Dir
function Clean(const Dir: string): Boolean;
var
  SR: TSearchRec;
begin
  Result := FindFirst(D + Dir + 'ytg_*', faAnyFile, SR) <> 0;
  FindClose(SR);
end;

// ytool with Args and then J's path; its exit code
function Run(const Args: array of string; const J: TJobOut): Integer;
var
  P: TProcess;
  I: Integer;
  B: array[0..4095] of Byte;
begin
  P := TProcess.Create(nil);
  try
    P.Executable := Ytool;
    for I := 0 to High(Args) do
      P.Parameters.Add(Args[I]);
    P.Parameters.Add(J.Path);
    P.Options := [poUsePipes, poStderrToOutPut];
    P.Execute;
    P.CloseInput;
    while P.Output.Read(B, SizeOf(B)) > 0 do ;
    while P.Running do   // as the window does; WaitOnExit gives other codes
      Sleep(5);
    Result := JobCode(P.ExitCode, P.ExitStatus);
  finally
    P.Free;
  end;
end;

procedure TestText;
var
  A: TStringList;
  O: TJobOuts;
  W, H, MinW, MinH, X, Y: Integer;
begin
  A := TStringList.Create;
  AddOptions(A, '-v  -t1 '#9'  -c1mb ""  "a b"');
  Check((A.Count = 4) and (A[0] = '-v') and (A[1] = '-t1') and (A[2] = '-c1mb') and (A[3] = 'a b'),
    'options with several spaces: ' + A.CommaText);
  A.CommaText := 'precomp,-lm1,-t2,-d1,-dm1g,-v,in,out';
  Check(not HasWork(A), 'HasWork without anything to do');
  A.CommaText := 'precomp,-mkraken,in,out';
  Check(HasWork(A) and HasCodec(A), 'HasWork with a codec by name');
  A.CommaText := 'precomp,-dd,in,out';
  Check(HasWork(A) and not HasCodec(A), 'HasWork with repeated data only');
  A.CommaText := 'precomp,-l5,in,out';
  Check(HasWork(A), 'HasWork with a final compression only');
  A.Free;
  {$IFDEF UNIX}
  Check((JobCode(0, 9) = 137) and (JobCode(1, 256) = 1) and (JobCode(0, 0) = 0), 'exit code of a killed ytool');
  {$ENDIF}
  O := nil;
  SetLength(O, 1);
  O[0] := Default(TJobOut);
  O[0].Kind := okFolder;
  O[0].Final := 'x';
  O[0].Temp := 'x' + PathDelim + 'ytg_1234.tmp';
  Check(JobText(O, 'Written to x' + PathDelim + 'ytg_1234.tmp' + PathDelim + 'a') =
    'Written to x' + PathDelim + 'a', 'JobText of a folder');
  // 200% on 1920x1080, 150% on 1366x768, 100%; a work area not at 0,0
  W := 2520; H := 1720; MinW := 2000; MinH := 1280;
  FitWindow(0, 0, 1920, 1080, W, H, MinW, MinH, X, Y);
  Check((W = 1900) and (H = 1010) and (MinW <= W) and (MinH <= H) and (X >= 0) and (Y >= 0), 'window at 200%');
  W := 1890; H := 1290; MinW := 1500; MinH := 960;
  FitWindow(0, 40, 1366, 728, W, H, MinW, MinH, X, Y);
  Check((W = 1346) and (H = 658) and (MinW <= W) and (MinH <= H) and (X >= 0) and (Y >= 40) and
    (Y + H <= 768), 'window at 150%');
  W := 1260; H := 860; MinW := 1000; MinH := 640;
  FitWindow(0, 0, 1920, 1080, W, H, MinW, MinH, X, Y);
  Check((W = 1260) and (H = 860) and (MinW = 1000) and (MinH = 640), 'window at 100%');
end;

procedure TestClash;
begin
  Put('in.bin', 'input');
  Put('p.ytp.001', '1');
  Put('p.ytp.002', '2');
  ForceDirectories(D + 'f' + PathDelim + 'g');
  Put('f' + PathDelim + 'g' + PathDelim + 'x.ytp', 'x');
  Check(OutputClash(D + 'in.bin', D + 'in.bin') = clSame, 'output = input');
  Check(OutputClash(D + 'f' + PathDelim + '..' + PathDelim + 'in.bin', D + 'in.bin') = clSame, 'output = input, by ..');
  Check(OutputClash('in.bin', D + 'in.bin') = clSame, 'output = input, relative');
  Check(OutputClash(D + 'new.bin', D + 'in.bin') = clNone, 'another output');
  Check(OutputClash(D + 'p.ytp', D + 'p.ytp.001') = clSame, 'output = the set of parts read');
  Check(OutputClash(D + 'p.ytp.002', D + 'p.ytp.001') = clSame, 'output = the second part');
  Check(OutputClash(D + 'p.ytp.002', D + 'p.ytp') = clSame, 'output = a part, by the name of the set');
  Check(OutputClash(D + 'p', D + 'p.ytp.001') = clNone, 'parts to another name');
  Check(OutputClash(D + 'f', D + 'f' + PathDelim) = clSame, 'output = the input folder');
  Check(OutputClash(D + 'f' + PathDelim + 'g' + PathDelim + 'x.ytp', D + 'f') = clInside, 'output there, in the input folder');
  Check(OutputClash(D + 'f' + PathDelim + 'g' + PathDelim + 'x.ytp', D + 'f' + PathDelim + '*.ytp') = clInside, 'output there, of the input pattern');
  Check(OutputClash(D + 'f' + PathDelim + 'g' + PathDelim + 'x.ytp', D + 'f' + PathDelim + '*.bin') = clNone, 'output there, not of the input pattern');
  Check(OutputClash(D + 'f' + PathDelim + 'n.ytp', D + 'f') = clNone, 'new output in the input folder');
  {$IFDEF WINDOWS}
  Check(OutputClash(UpperCase(D + 'in.bin'), D + 'in.bin') = clSame, 'output = input, in capitals');
  {$ELSE}
  FpSymlink(PChar(D + 'in.bin'), PChar(D + 'l.bin'));
  FpLink(PChar(D + 'in.bin'), PChar(D + 'h.bin'));
  FpSymlink(PChar(D + 'f'), PChar(D + 'lf'));
  Check(OutputClash(D + 'l.bin', D + 'in.bin') = clSame, 'output = a link to the input');
  Check(OutputClash(D + 'in.bin', D + 'l.bin') = clSame, 'output = what the input links to');
  Check(OutputClash(D + 'h.bin', D + 'in.bin') = clSame, 'output = a hard link to the input');
  Check(OutputClash(D + 'lf/g/x.ytp', D + 'f') = clInside, 'output in the input folder, by a link');
  {$ENDIF}
end;

procedure TestJobs;
var
  J: TJobOut;
  E: string;
  N: Integer;
begin
  // one that fails: what was there stays
  Put('good.ytp', 'good');
  J := JobFile(D + 'good.ytp', True);
  Check(Run(['precomp', '-mzlib', '-l3', '-zsp2', D + 'in.bin'], J) = 1, 'two final compressions: not refused');
  JobDiscard(J);
  Check(Get('good.ytp') = 'good', 'a job that fails at once: the old output is lost');
  // and one that ends well replaces it
  J := JobFile(D + 'good.ytp', True);
  Check(Run(['precomp', '-mzlib', D + 'in.bin'], J) = 0, 'precomp fails');
  Check(Get('good.ytp') = 'good', 'the old output changes before the end');
  E := JobCommit(J, [D + 'in.bin']);
  Check((E = '') and (Copy(Get('good.ytp'), 1, 3) = 'XTP') and Clean(''), 'the new output does not take its place ' + E);
  // a damaged .ytp over a file, and in a folder that has things
  E := Get('good.ytp');
  Put('bad.ytp', Copy(E, 1, Length(E) - 3));
  Put('old.bin', 'old');
  J := JobFile(D + 'old.bin', False);
  Check(Run(['decode', D + 'bad.ytp'], J) = 1, 'a cut .ytp decodes');
  JobDiscard(J);
  Check((Get('old.bin') = 'old') and Clean(''), 'a cut .ytp over a file: it is lost');
  ForceDirectories(D + 'o');
  Put('o' + PathDelim + 'in.bin', 'old');
  J := JobFolder(D + 'o');
  Check(Run(['decode', D + 'bad.ytp'], J) = 1, 'a cut .ytp decodes in a folder');
  JobDiscard(J);
  Check((Get('o' + PathDelim + 'in.bin') = 'old') and Clean('o' + PathDelim), 'a cut .ytp in a folder: the old file is lost');
  J := JobFolder(D + 'o');
  Check(Run(['decode', D + 'good.ytp'], J) = 0, 'decode in a folder fails');
  E := JobCommit(J, []);
  Check((E = '') and (Get('o' + PathDelim + 'in.bin') = 'input') and Clean('o' + PathDelim), 'decode in a folder: not replaced ' + E);
  // a folder over one with some of its files, and one that is the input
  ForceDirectories(D + 'src' + PathDelim + 'sub');
  Put('src' + PathDelim + 'a', 'new a');
  Put('src' + PathDelim + 'sub' + PathDelim + 'b', 'new b');
  ForceDirectories(D + 'dst' + PathDelim + 'sub');
  Put('dst' + PathDelim + 'a', 'old a');
  Put('dst' + PathDelim + 'sub' + PathDelim + 'c', 'mine');
  J := JobFile(D + 'src.ytp', True);
  Check(Run(['precomp', '-mzlib', D + 'src'], J) = 0, 'precomp of a folder fails');
  J := JobFolder(D + 'dst');
  Check(Run(['decode', D + 'src.ytp'], J) = 0, 'decode of a folder fails');
  E := JobCommit(J, [D + 'dst' + PathDelim + 'a']);
  Check((E <> '') and (Get('dst' + PathDelim + 'a') = 'old a') and
    (Get(Copy(J.Path, Length(D) + 1, MaxInt) + PathDelim + 'a') = 'new a'), 'decode of a folder replaces its input');
  E := JobCommit(J, []);
  Check((E = '') and (Get('dst' + PathDelim + 'a') = 'new a') and (Get('dst' + PathDelim + 'sub' + PathDelim + 'b') = 'new b') and
    (Get('dst' + PathDelim + 'sub' + PathDelim + 'c') = 'mine') and Clean('dst' + PathDelim), 'decode of a folder: files not merged ' + E);
  // the same over a file: the folder takes its place
  Put('was', 'a file');
  J := JobFile(D + 'was', False);
  Check(Run(['decode', D + 'src.ytp'], J) = 0, 'decode of a folder over a file fails');
  E := JobCommit(J, []);
  Check((E = '') and (Get('was' + PathDelim + 'a') = 'new a') and Clean(''), 'decode of a folder over a file ' + E);
  // parts over a longer set, and over a whole file; and one file over parts
  Put('c.ytp', 'whole');
  Put('c.ytp.001', '1');
  for N := 2 to 6 do
    Put(PartName('c.ytp', N), '1');
  Put('c.ytp.007', 'left of a longer set');
  J := JobFile(D + 'c.ytp', True);
  Check(Run(['precomp', '-mzlib', '-chunk20', D + 'in.bin'], J) = 0, 'precomp -chunk fails');
  Check((Get('c.ytp') = 'whole') and (Get('c.ytp.001') = '1'), '-chunk: the old parts change before the end');
  E := JobCommit(J, []);
  Check((E = '') and not FileExists(D + 'c.ytp') and (Length(Get('c.ytp.001')) = 20) and
    FileExists(D + 'c.ytp.002') and not FileExists(D + 'c.ytp.007') and Clean(''), '-chunk over old parts ' + E);
  J := JobFile(D + 'back', False);
  Check((Run(['decode', D + 'c.ytp.001'], J) = 0) and (Get('back') = 'input'), 'the parts do not decode');
  J := JobFile(D + 'c.ytp', True);
  Check(Run(['precomp', '-mzlib', D + 'in.bin'], J) = 0, 'precomp over parts fails');
  E := JobCommit(J, []);
  Check((E = '') and FileExists(D + 'c.ytp') and not FileExists(D + 'c.ytp.001') and Clean(''), 'one file over parts ' + E);
  // a copy for a tool: the old copy stays until the end
  Put('g (modified).pak', 'old copy');
  Put('g.pak', 'pak');
  J := JobCopy(D + 'g.pak', D + 'g (modified).pak');
  Check((ExtractFileName(J.Path) = 'g (modified).pak') and (Get('g (modified).pak') = 'old copy'), 'the copy of a tool');
  JobDiscard(J);
  Check((Get('g (modified).pak') = 'old copy') and Clean(''), 'a tool that fails: the old copy is lost');
  J := JobCopy(D + 'g.pak', D + 'g (modified).pak');
  E := JobCommit(J, []);
  Check((E = '') and (Get('g (modified).pak') = 'pak') and Clean(''), 'the copy of a tool: not in its place ' + E);
  // nothing written: what was there stays
  J := JobFile(D + 'old.bin', False);
  Check(not JobWrote(J), 'a job that writes nothing: the old output passes for its result');
  E := JobCommit(J, []);
  Check((E = '') and (Get('old.bin') = 'old'), 'a job that writes nothing: the old output is lost');
  {$IFDEF UNIX}
  J := JobFile('/dev/null', True);
  JobDiscard(J);
  Check((J.Path = '/dev/null') and FileExists('/dev/null'), '/dev/null');
  {$ENDIF}
end;

begin
  Ytool := ExpandFileName(ParamStr(1));
  D := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(2)));
  SetCurrentDir(D);
  TestText;
  TestClash;
  TestJobs;
  if Bad > 0 then
    Halt(1);
end.
