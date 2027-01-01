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
  Check(not HasChunk(A), 'HasChunk without it');
  A.CommaText := 'precomp,-l5,-CHUNK20mb,in,out';
  Check(HasChunk(A), 'HasChunk in capitals');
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
var
  N: Integer;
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
  // parts that -chunk would write over, with no .001 before them
  Put('q.002', 'input');
  Put('f' + PathDelim + 'y.ytp.003', 'y');
  Check(OutputClash(D + 'q', D + 'q.002') = clSame, 'the second part of the output = input');
  Check(OutputClash(D + 'q', D + 'q.002', False) = clNone, 'q.002 to q, not in parts');
  Check(OutputClash(D + 'q', D + 'in.bin') = clNone, 'parts of the output there, another input');
  Check(WhatIsThere(D + 'q', True) = D + 'q.002', 'the second part of the output is there: not asked');
  Check(not OutputThere(D + 'q', False), 'q.002 passes for q');
  // what is asked before: all that would go, and nothing that would not
  Check((AllThere(D + 'none', True, N) = '') and (N = 0), 'nothing there: asked');
  Check((AllThere(D + 'q', True, N) = D + 'q.002') and (N = 1), 'one part there: ' + AllThere(D + 'q', True, N));
  Put('r', 'r');
  Put('r.001', '1');
  Put('r.002', '2');
  Put('r.003', '3');
  Put('r.150', '150');
  Put('r.998', '998');
  Put('r.999', '999');
  Put('r.1000', 'not a part');
  Check((AllThere(D + 'r', True, N) = D + 'r, r.001 .. r.003, r.150, r.998 .. r.999') and (N = 7),
    'all that would go: ' + AllThere(D + 'r', True, N));
  Check((AllThere(D + 'r', False, N) = D + 'r') and (N = 1), 'without -chunk: ' + AllThere(D + 'r', False, N));
  Check(OutputClash(D + 'f' + PathDelim + 'y.ytp', D + 'f') = clInside, 'a third part there, in the input folder');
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
  O: TJobOuts;
  E: string;
  N: Integer;
  {$IFDEF WINDOWS}
  F: TFileStream;
  {$ENDIF}
begin
  O := nil;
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
  // parts over a longer set, and over a whole file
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
  // without -chunk, x.001... are other files: they stay, ends as it ends
  Put('x', 'old');
  Put('x.001', 'mine');
  Put('x.002', 'mine');
  J := JobFile(D + 'x', False);
  Check(Run(['precomp', '-mzlib', '-l3', '-zsp2', D + 'in.bin'], J) = 1, 'two final compressions: not refused (2)');
  JobDiscard(J);
  Check((Get('x') = 'old') and (Get('x.001') = 'mine') and (Get('x.002') = 'mine') and Clean(''), 'a job that fails: x.001 is lost');
  J := JobFile(D + 'x', False);
  Check(Run(['precomp', '-mzlib', D + 'in.bin'], J) = 0, 'precomp next to x.001 fails');
  E := JobCommit(J, []);
  Check((E = '') and (Copy(Get('x'), 1, 3) = 'XTP') and (Get('x.001') = 'mine') and (Get('x.002') = 'mine') and Clean(''),
    'without -chunk, x.001 is lost ' + E);
  DeleteFile(D + 'x');
  J := JobFile(D + 'x', False);
  Check(J.Path = J.Final, 'without -chunk, x.001 passes for x');
  Check(Run(['precomp', '-mzlib', D + 'in.bin'], J) = 0, 'precomp next to x.001 alone fails');
  JobDiscard(J);
  Check(not FileExists(D + 'x') and (Get('x.001') = 'mine') and (Get('x.002') = 'mine'), 'a cancelled job: x.001 is lost');
  // over a lone part, that was not the job's: a job that fails leaves it, and
  // one that ends well leaves no part that is not its own
  Put('n.ytp.002', 'mine');
  Put('n.ytp.150', 'mine');
  J := JobFile(D + 'n.ytp', True);
  Check((J.Path <> J.Final) and (Run(['precomp', '-mzlib', '-chunk20', '-l3', '-zsp2', D + 'in.bin'], J) = 1),
    '-chunk over a lone part: under its own name');
  JobDiscard(J);
  Check((Get('n.ytp.002') = 'mine') and not FileExists(D + 'n.ytp.001') and Clean(''), 'a job that fails: a lone part is lost');
  J := JobFile(D + 'n.ytp', True);
  Check(Run(['precomp', '-mzlib', '-chunk20', D + 'in.bin'], J) = 0, 'precomp -chunk over a lone part fails');
  E := JobCommit(J, []);
  J := JobFile(D + 'back2', False);
  Check((E = '') and (Run(['decode', D + 'n.ytp.001'], J) = 0) and (Get('back2') = 'input') and Clean(''),
    '-chunk over a lone part: does not decode ' + E);
  // part 3 cannot go in its place: the old set stays whole, and so does the new
  Put('k.ytp', 'whole');
  Put('k.ytp.001', 'old');
  Put('k.ytp.002', 'old');
  CreateDir(D + 'k.ytp.003');
  Put('k.ytp.005', 'old');
  J := JobFile(D + 'k.ytp', True);
  for N := 1 to 4 do
    Put(ExtractFileName(PartName(J.Path, N)), 'new');
  E := JobCommit(J, []);
  Check((Pos('k.ytp.003', E) > 0) and (Get('k.ytp') = 'whole') and (Get('k.ytp.001') = 'old') and
    (Get('k.ytp.002') = 'old') and (Get('k.ytp.005') = 'old') and not FileExists(D + 'k.ytp.004'),
    'parts that cannot be replaced: the old ones are not whole ' + E);
  Check(JobLeft(J) = PartName(J.Path, 1), 'parts that cannot be replaced: where they are');
  for N := 1 to 4 do
    Check(Get(ExtractFileName(PartName(J.Path, N))) = 'new', 'parts that cannot be replaced: one is lost');
  JobDiscard(J);
  Check(Clean(''), 'parts that cannot be replaced: something is left');
  RemoveDir(D + 'k.ytp.003');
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
  // the copy cannot take its place: the old map, of the old copy, stays
  Put('m.map', 'old map');
  CreateDir(D + 'm (modified).pak');
  SetLength(O, 2);
  O[0] := JobCopy(D + 'g.pak', D + 'm (modified).pak');
  O[1] := JobFile(D + 'm.map', False);
  Put(ExtractFileName(O[1].Path), 'new map');
  Check((JobsCommit(O, [], E) = 0) and (E <> '') and (Get('m.map') = 'old map') and
    (Get(ExtractFileName(O[1].Path)) = 'new map') and FileExists(JobLeft(O[0])), 'the map goes without its copy ' + E);
  RemoveDir(D + 'm (modified).pak');
  Check((JobsCommit(O, [], E) = 2) and (Get('m.map') = 'new map') and (Get('m (modified).pak') = 'pak') and Clean(''),
    'a copy and its map: not in their place ' + E);
  // nothing written: what was there stays
  J := JobFile(D + 'old.bin', False);
  Check(not JobWrote(J), 'a job that writes nothing: the old output passes for its result');
  E := JobCommit(J, []);
  Check((E = '') and (Get('old.bin') = 'old'), 'a job that writes nothing: the old output is lost');
  {$IFDEF UNIX}
  J := JobFile('/dev/null', True);
  JobDiscard(J);
  Check((J.Path = '/dev/null') and FileExists('/dev/null'), '/dev/null');
  {$ELSE}
  // an old part open in another program, and one that is read only
  Put('w.ytp.001', 'old');
  Put('w.ytp.002', 'old');
  J := JobFile(D + 'w.ytp', True);
  Put(ExtractFileName(PartName(J.Path, 1)), 'new');
  Put(ExtractFileName(PartName(J.Path, 2)), 'new');
  F := TFileStream.Create(D + 'w.ytp.002', fmOpenRead or fmShareDenyWrite);
  E := JobCommit(J, []);
  F.Free;
  Check((Pos('w.ytp.002', E) > 0) and (Get('w.ytp.001') = 'old') and (Get('w.ytp.002') = 'old') and
    FileExists(PartName(J.Path, 1)) and FileExists(PartName(J.Path, 2)), 'an old part in use: not whole ' + E);
  FileSetAttr(D + 'w.ytp.002', faReadOnly);
  E := JobCommit(J, []);
  Check((Pos('w.ytp.002', E) > 0) and (Get('w.ytp.001') = 'old') and FileExists(PartName(J.Path, 1)),
    'an old part that is read only: not whole ' + E);
  FileSetAttr(D + 'w.ytp.002', faArchive);
  E := JobCommit(J, []);
  Check((E = '') and (Get('w.ytp.001') = 'new') and (Get('w.ytp.002') = 'new') and Clean(''), 'parts after that ' + E);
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
