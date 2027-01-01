unit GuiJobs;

{ What ytool-gui does with files around a job, and other logic of its window
  that needs no window: tests/guitest.pas tests it (0.9.9au).

  ytool empties an output that exists when it starts and deletes it when it
  fails. So the window never gives it one: over something that is there, the
  job writes under a temporary name in the same folder (JobFile, JobFolder,
  JobCopy), which takes the place of the old one only once ytool has ended
  well (JobCommit) and is deleted otherwise (JobDiscard). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DirUtils;

type
  TOutKind = (okFile, okFolder, okCopy);

  // one output of a job. ytool writes Path; Path = Final when there was
  // nothing there to lose
  TJobOut = record
    Kind: TOutKind;
    Final, Path: string;
    // what to delete in the end: Path, or the folder made for it
    Temp: string;
    // okFile: -chunk writes it in parts
    Parts: Boolean;
    // the map of a file changed in place: not deleted when the job fails
    Map: Boolean;
    // not the job's to delete: a device, a folder that was there
    Keep: Boolean;
  end;
  TJobOuts = array of TJobOut;

  TClash = (clNone, clSame, clInside);

// -chunk's parts of P: P.001, P.002...
function PartName(const P: string; N: Integer): string;
// "game.pak" -> "game (modified).pak": the copy an in-place tool works on
function CopyName(const F: string): string;

// the words of an options field; several spaces are one
procedure AddOptions(A: TStrings; const S: string);
// precomp's arguments ask for something: a codec, repeated data or a final
// compression, wherever it was typed
function HasWork(A: TStrings): Boolean;
function HasCodec(A: TStrings): Boolean;
// they write the output in parts: -chunk, in capitals or not, as ytool takes it
function HasChunk(A: TStrings): Boolean;

// one file or folder, by whatever path or link
function SamePath(const A, B: string): Boolean;
// writing Output would harm Input: it is Input or one of its parts (clSame),
// or a file that is there, in the folder or pattern Input stands for
// (clInside). Parts: -chunk writes Output.001, .002... instead
function OutputClash(const Output, Input: string; Parts: Boolean = True): TClash;
// what is there: Output or, of its parts, the first one (any: a set may have
// gaps). '' when nothing is
function WhatIsThere(const Output: string; Parts: Boolean): string;
function OutputThere(const Output: string; Parts: Boolean): Boolean;
// all that JobCommit would replace or delete, to ask before: "x, x.001 ..
// x.003, x.150". Count: how many files
function AllThere(const Output: string; Parts: Boolean; out Count: Integer): string;

function JobFile(const Final: string; Parts: Boolean): TJobOut;
// raises an exception when the temporary folder cannot be made
function JobFolder(const Final: string): TJobOut;
// Source copied for the job to change it; raises an exception
function JobCopy(const Source, Final: string): TJobOut;
// what ytool says, with the final names
function JobText(const J: TJobOuts; const Line: string): string;
// False when ytool ended well but wrote nothing (find without matches): an old
// output that is still there is not its result
function JobWrote(const J: TJobOut): Boolean;
// '' or what could not be put in its place: the new files are then left where
// ytool wrote them (JobLeft), not lost. Inputs: files never to be replaced
function JobCommit(const J: TJobOut; const Inputs: array of string): string;
// all of them in order, up to the first that fails (Error): its index, or
// Length(J). Those after it are not touched: the map of a copy is no use in
// the place of the old one without that copy
function JobsCommit(const J: TJobOuts; const Inputs: array of string;
  out Error: string): Integer;
// where the result of a job that was not committed is
function JobLeft(const J: TJobOut): string;
procedure JobDiscard(const J: TJobOut);

// ytool's exit code from TProcess's two: on Linux a program killed by a
// signal (no memory, a crash) has exit code 0 and the signal in its status
function JobCode(ExitCode, ExitStatus: Integer): Integer;

// a window of W x H in the work area: its size and its minimum never bigger,
// its top left corner never out of it
procedure FitWindow(WorkLeft, WorkTop, WorkW, WorkH: Integer;
  var W, H, MinW, MinH: Integer; out X, Y: Integer);

implementation

{$IFDEF UNIX}
uses
  BaseUnix;
{$ENDIF}

{$IFDEF WINDOWS}
const
  MOVEFILE_REPLACE_EXISTING = 1;
function MoveFileExW(Old, New_: PWideChar; Flags: LongWord): LongBool;
  stdcall; external 'kernel32.dll';
{$ENDIF}

function PartName(const P: string; N: Integer): string;
begin
  Result := P + '.' + Format('%.3d', [N]);
end;

function CopyName(const F: string): string;
begin
  Result := ChangeFileExt(F, '') + ' (modified)' + ExtractFileExt(F);
end;

procedure AddOptions(A: TStrings; const S: string);
var
  W: TStringList;
  I: Integer;
begin
  W := TStringList.Create;
  try
    W.AddDelimitedText(StringReplace(S, #9, ' ', [rfReplaceAll]), ' ', True);
    // an empty argument is a file name for ytool: the standard input
    for I := 0 to W.Count - 1 do
      if Trim(W[I]) <> '' then
        A.Add(W[I]);
  finally
    W.Free;
  end;
end;

function HasWork(A: TStrings): Boolean;
var
  I: Integer;
  S: string;
begin
  Result := False;
  for I := 0 to A.Count - 1 do
  begin
    S := A[I];
    if ((Length(S) > 2) and ((Copy(S, 1, 2) = '-m') or (Copy(S, 1, 2) = '-e') or
      ((Copy(S, 1, 2) = '-l') and (S[3] in ['0' .. '9'])))) or (S = '-l') or
      (Copy(S, 1, 3) = '-dd') or (Copy(S, 1, 5) = '-srep') or
      (Copy(S, 1, 6) = '-osrep') or (Copy(S, 1, 4) = '-zsp') then
      exit(True);
  end;
end;

function HasCodec(A: TStrings): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to A.Count - 1 do
    if (Length(A[I]) > 2) and (Copy(A[I], 1, 2) = '-m') then
      exit(True);
end;

function HasChunk(A: TStrings): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to A.Count - 1 do
    if SameText(Copy(A[I], 1, 6), '-chunk') then
      exit(True);
end;

function There(const P: string): Boolean;
begin
  Result := FileExists(P) or DirectoryExists(P);
end;

function SamePath(const A, B: string): Boolean;
begin
  if (A = '') or (B = '') then
    exit(False);
  Result := SameFileName(ExcludeTrailingPathDelimiter(ExpandFileName(A)),
    ExcludeTrailingPathDelimiter(ExpandFileName(B))) or
    // (of files too: it goes by what each path leads to)
    SameFolder(A, B);
end;

// F is in Dir or in a folder below it
function IsInside(const F, Dir: string): Boolean;
var
  D, Up: string;
begin
  Result := False;
  D := ExcludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(F)));
  repeat
    if SamePath(D + PathDelim, Dir) then
      exit(True);
    Up := ExcludeTrailingPathDelimiter(ExtractFilePath(D));
    if (Up = D) or (Up = '') and (D = '') then
      exit;
    D := Up;
  until False;
end;

// Name matches a pattern of * and ?
function MatchName(const Name, Mask: string): Boolean;

  function M(I, J: Integer): Boolean;
  begin
    while J <= Length(Mask) do
    begin
      if Mask[J] = '*' then
      begin
        while I <= Length(Name) + 1 do
        begin
          if M(I, J + 1) then
            exit(True);
          Inc(I);
        end;
        exit(False);
      end;
      if (I > Length(Name)) or ((Mask[J] <> '?') and (Mask[J] <> Name[I])) then
        exit(False);
      Inc(I);
      Inc(J);
    end;
    Result := I > Length(Name);
  end;

begin
  Result := (Mask = '*.*') or M(1, 1);
end;

type
  TPartSet = array[1..999] of Boolean;   // ytool writes no more

// the parts of P that are there: a set may have gaps, or not start at .001
function PartsThere(const P: string): TPartSet;
var
  SR: TSearchRec;
  N: Integer;
begin
  Result := Default(TPartSet);
  if FindFirst(P + '.*', faAnyFile, SR) <> 0 then
    exit;
  repeat
    N := StrToIntDef(Copy(SR.Name, Length(SR.Name) - 2, 3), 0);
    if (N >= 1) and (N <= High(Result)) and
      SameFileName(SR.Name, PartName(ExtractFileName(P), N)) then
      Result[N] := FileExists(PartName(P, N));
  until FindNext(SR) <> 0;
  FindClose(SR);
end;

function OutputClash(const Output, Input: string; Parts: Boolean): TClash;
var
  Dir, Mask, Base: string;
  N: Integer;
  Old: TPartSet;

  // P is there, in the folder or pattern that is read
  function Reads(const P: string): Boolean;
  begin
    {$IFDEF WINDOWS}
    Result := MatchName(LowerCase(ExtractFileName(P)), LowerCase(Mask)) and
    {$ELSE}
    Result := MatchName(ExtractFileName(P), Mask) and
    {$ENDIF}
      IsInside(P, Dir);
  end;

begin
  Result := clNone;
  if (Output = '') or (Input = '') then
    exit;
  if SamePath(Output, Input) then
    exit(clSame);
  // the parts of the input, and those that -chunk would write
  Base := '';
  if SameText(ExtractFileExt(Input), '.001') then
    Base := ChangeFileExt(Input, '')
  else if not There(Input) and FileExists(PartName(Input, 1)) then
    Base := Input;
  if Base <> '' then
  begin
    if SamePath(Output, Base) then
      exit(clSame);
    N := 1;
    while FileExists(PartName(Base, N)) do
    begin
      if SamePath(Output, PartName(Base, N)) then
        exit(clSame);
      Inc(N);
    end;
  end;
  Old := Default(TPartSet);
  if Parts then
    Old := PartsThere(Output);
  for N := 1 to High(Old) do
    if Old[N] and (SamePath(PartName(Output, N), Input) or
      ((Base <> '') and SamePath(PartName(Output, N), PartName(Base, N)))) then
      exit(clSame);
  // a folder, or a pattern, that has it
  Dir := '';
  Mask := '*';
  if (Pos('*', Input) > 0) or (Pos('?', Input) > 0) then
  begin
    Dir := ExtractFilePath(ExpandFileName(Input));
    Mask := ExtractFileName(Input);
  end
  else if DirectoryExists(Input) then
    Dir := Input;
  if Dir = '' then
    exit;
  if FileExists(Output) and Reads(Output) then
    exit(clInside);
  for N := 1 to High(Old) do
    if Old[N] and Reads(PartName(Output, N)) then
      exit(clInside);
end;

function WhatIsThere(const Output: string; Parts: Boolean): string;
var
  N: Integer;
  Old: TPartSet;
begin
  if There(Output) then
    exit(Output);
  Result := '';
  if not Parts then
    exit;
  Old := PartsThere(Output);
  for N := 1 to High(Old) do
    if Old[N] then
      exit(PartName(Output, N));
end;

function OutputThere(const Output: string; Parts: Boolean): Boolean;
begin
  Result := WhatIsThere(Output, Parts) <> '';
end;

function AllThere(const Output: string; Parts: Boolean; out Count: Integer): string;
var
  N, First: Integer;
  Old: TPartSet;

  // the first with its folder, the others by name
  procedure Add(const P, Sep: string);
  begin
    if Result = '' then
      Result := P
    else
      Result := Result + Sep + ExtractFileName(P);
  end;

begin
  Result := '';
  Count := 0;
  if There(Output) then
  begin
    Add(Output, '');
    Inc(Count);
  end;
  if not Parts then
    exit;
  Old := PartsThere(Output);
  N := 1;
  while N <= High(Old) do
  begin
    if Old[N] then
    begin
      First := N;
      Add(PartName(Output, N), ', ');
      while (N < High(Old)) and Old[N + 1] do
        Inc(N);
      if N > First then
        Add(PartName(Output, N), ' .. ');
      Inc(Count, N - First + 1);
    end;
    Inc(N);
  end;
end;

// a device or a pipe is written as it is
function IsDevice(const P: string): Boolean;
{$IFDEF UNIX}
var
  St: BaseUnix.Stat;
begin
  Result := (FpStat(P, St) = 0) and not FpS_ISREG(St.st_mode) and
    not FpS_ISDIR(St.st_mode);
end;
{$ELSE}
begin
  Result := False;
end;
{$ENDIF}

// a name in Dir that nothing has. Short: on Windows a path has 259 characters
// at most, and this one goes before those of the files of a folder
function TempIn(const Dir: string): string;
begin
  repeat
    Result := Dir + 'ytg_' + LowerCase(IntToHex(Random($10000), 4)) + '.tmp';
  until not There(Result) and not FileExists(PartName(Result, 1));
end;

function MakeTempIn(const Dir: string): string;
begin
  Result := TempIn(Dir);
  if not CreateDir(Result) then
    raise Exception.Create(Result + ': ' + SysErrorMessage(GetLastOSError));
end;

function JobFile(const Final: string; Parts: Boolean): TJobOut;
begin
  Result := Default(TJobOut);
  Result.Kind := okFile;
  Result.Final := Final;
  Result.Path := Final;
  Result.Parts := Parts;
  // (ytool refuses a folder)
  Result.Keep := IsDevice(Final) or DirectoryExists(Final);
  if not Result.Keep and OutputThere(Final, Parts) then
  begin
    Result.Temp := TempIn(ExtractFilePath(Final));
    Result.Path := Result.Temp;
  end;
end;

function IsEmpty(const Dir: string): Boolean;
var
  SR: TSearchRec;
begin
  Result := True;
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') then
        Result := False;
    until not Result or (FindNext(SR) <> 0);
    FindClose(SR);
  end;
end;

function JobFolder(const Final: string): TJobOut;
begin
  Result := Default(TJobOut);
  Result.Kind := okFolder;
  Result.Final := Final;
  Result.Path := Final;
  Result.Keep := True;
  if DirectoryExists(Final) and not IsEmpty(Final) then
  begin
    Result.Temp := MakeTempIn(IncludeTrailingPathDelimiter(Final));
    Result.Path := Result.Temp;
  end;
end;

procedure CopyData(const Source, Dest: string);
var
  A, B: TFileStream;
begin
  A := TFileStream.Create(Source, fmOpenRead or fmShareDenyWrite);
  try
    B := TFileStream.Create(Dest, fmCreate);
    try
      if A.Size > 0 then
        B.CopyFrom(A, A.Size);
    finally
      B.Free;
    end;
  finally
    A.Free;
  end;
end;

// deletes a file or folder this unit made; a link in it is not followed
procedure DropTree(const P: string);
var
  SR: TSearchRec;
begin
  if not DirectoryExists(P) or IsLink(P) then
  begin
    if FileExists(P) then
      DeleteFile(P);
    exit;
  end;
  if FindFirst(P + PathDelim + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') then
        DropTree(P + PathDelim + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(P);
end;

procedure DropParts(const P: string);
var
  N: Integer;
begin
  N := 1;
  while FileExists(PartName(P, N)) do
  begin
    if not DeleteFile(PartName(P, N)) then
      exit;
    Inc(N);
  end;
end;

function JobCopy(const Source, Final: string): TJobOut;
begin
  Result := Default(TJobOut);
  Result.Kind := okCopy;
  Result.Final := Final;
  // in a folder of its own, under its final name: a map keeps that name
  Result.Temp := MakeTempIn(ExtractFilePath(Final));
  Result.Path := Result.Temp + PathDelim + ExtractFileName(Final);
  try
    CopyData(Source, Result.Path);
  except
    DropTree(Result.Temp);
    raise;
  end;
end;

function JobText(const J: TJobOuts; const Line: string): string;
var
  I: Integer;
  T: string;
begin
  Result := Line;
  for I := 0 to High(J) do
    if J[I].Temp <> '' then
    begin
      T := ExtractFileName(J[I].Temp);
      case J[I].Kind of
        okFile:
          Result := StringReplace(Result, T, ExtractFileName(J[I].Final), [rfReplaceAll]);
        okFolder:
          Result := StringReplace(StringReplace(Result, PathDelim + T, '',
            [rfReplaceAll]), T + PathDelim, '', [rfReplaceAll]);
        okCopy:
          Result := StringReplace(Result, T + PathDelim, '', [rfReplaceAll]);
      end;
    end;
end;

// A takes B's place: B is whole all the time. '' or the error
function MoveOver(const A, B: string): string;
var
  Near: string;
  E: Integer;

  function Ren(const X, Y: string): Boolean;
  begin
    {$IFDEF UNIX}
    Result := FpRename(X, Y) = 0;
    if not Result then
      E := FpGetErrno;
    {$ELSE}
    Result := MoveFileExW(PWideChar(UnicodeString(X)),
      PWideChar(UnicodeString(Y)), MOVEFILE_REPLACE_EXISTING);
    if not Result then
      E := GetLastOSError;
    {$ENDIF}
  end;

begin
  E := 0;
  if Ren(A, B) then
    exit('');
  // a folder below that is another disk: copied there first
  if (E = {$IFDEF UNIX}ESysEXDEV{$ELSE}17{$ENDIF}) and FileExists(A) then
  begin
    Near := TempIn(ExtractFilePath(B));
    try
      CopyData(A, Near);
      if Ren(Near, B) then
      begin
        DeleteFile(A);
        exit('');
      end;
      DeleteFile(Near);
    except
      on X: Exception do
      begin
        if FileExists(Near) then
          DeleteFile(Near);
        exit(B + ': ' + X.Message);
      end;
    end;
  end;
  Result := B + ': ' + SysErrorMessage(E);
end;

// the same to a name of ours; the error is about A, which the user knows
function MoveAside(const A, B: string): string;
begin
  Result := StringReplace(MoveOver(A, B), B, A, []);
end;

// what is in From to the folder Dest; what cannot go stays in From
function Merge(const From, Dest: string; const Inputs: array of string): string;
var
  Names: TStringList;
  SR: TSearchRec;
  A, B, E: string;
  I, K: Integer;
begin
  Result := '';
  Names := TStringList.Create;
  try
    if FindFirst(From + PathDelim + '*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') then
          Names.Add(SR.Name);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    for I := 0 to Names.Count - 1 do
    begin
      A := From + PathDelim + Names[I];
      B := Dest + PathDelim + Names[I];
      E := '';
      if There(B) then
        for K := 0 to High(Inputs) do
          if (E = '') and not DirectoryExists(B) and SamePath(B, Inputs[K]) then
            E := B + ': ' + SysErrorMessage({$IFDEF UNIX}ESysEBUSY{$ELSE}32{$ENDIF});
      if E = '' then
        if DirectoryExists(A) and DirectoryExists(B) then
          E := Merge(A, B, Inputs)
        else if There(B) and (DirectoryExists(A) or DirectoryExists(B)) then
          // a file where a folder goes, or the other way round
          E := B + ': ' + SysErrorMessage({$IFDEF UNIX}ESysEEXIST{$ELSE}183{$ENDIF})
        else
          E := MoveOver(A, B);
      if (Result = '') and (E <> '') then
        Result := E;
    end;
  finally
    Names.Free;
  end;
  if Result = '' then
    RemoveDir(From);
end;

// the parts New.001... take the place of Final, whole or in parts: all of them
// or none, for a set half old and half new is no use. '' or the error
function CommitParts(const New, Final: string): string;
var
  Aside, E: string;
  N, Count, Last, Moved: Integer;
  Old: TPartSet;

  // 0: the whole file
  function Name(const P: string; N: Integer): string;
  begin
    if N = 0 then Result := P else Result := PartName(P, N);
  end;

  // what cannot be undone is said too, with where it is. Never over another
  // one that could not be undone either
  procedure Undo(const A, B: string);
  begin
    if There(B) then
      E := B + ': ' + SysErrorMessage({$IFDEF UNIX}ESysEEXIST{$ELSE}183{$ENDIF})
    else
      E := MoveOver(A, B);
    if E <> '' then
      Result := Result + '; ' + E + ' (' + A + ')';
  end;

begin
  Result := '';
  Count := 0;
  while FileExists(PartName(New, Count + 1)) do
    Inc(Count);
  // the old ones aside, all of them: ytool decodes no set with a part too many,
  // next to the others or not, and would take the whole file instead
  Old := PartsThere(Final);
  Aside := TempIn(ExtractFilePath(Final));
  Last := -1;
  while (Result = '') and (Last < High(Old)) do
  begin
    N := Last + 1;
    if ((N = 0) and FileExists(Final)) or ((N > 0) and Old[N]) then
      {$IFDEF WINDOWS}
      // it could be moved but not deleted after
      if FileIsReadOnly(Name(Final, N)) then
        Result := Name(Final, N) + ': ' + SysErrorMessage(5)
      else
      {$ENDIF}
        Result := MoveAside(Name(Final, N), Name(Aside, N));
    if Result = '' then
      Last := N;
  end;
  Moved := 0;
  while (Result = '') and (Moved < Count) do
  begin
    Result := MoveOver(PartName(New, Moved + 1), PartName(Final, Moved + 1));
    if Result = '' then
      Inc(Moved);
  end;
  if Result <> '' then
    for N := Moved downto 1 do
      Undo(PartName(Final, N), PartName(New, N));
  for N := Last downto 0 do
    if FileExists(Name(Aside, N)) then
      if Moved = Count then
        DeleteFile(Name(Aside, N))
      else
        Undo(Name(Aside, N), Name(Final, N));
end;

function JobWrote(const J: TJobOut): Boolean;
begin
  Result := J.Keep or OutputThere(J.Path, J.Parts);
end;

function JobCommit(const J: TJobOut; const Inputs: array of string): string;
var
  Old: string;
begin
  Result := '';
  if J.Temp = '' then
    exit;
  case J.Kind of
    okFolder:
      Result := Merge(J.Temp, ExcludeTrailingPathDelimiter(J.Final), Inputs);
    okCopy:
      begin
        Result := MoveOver(J.Path, J.Final);
        if Result = '' then
          RemoveDir(J.Temp);
      end;
    okFile:
      if DirectoryExists(J.Temp) then
      begin
        // the .ytp held a folder, and the old output is a file: that goes
        // aside until the folder is in its place
        Old := TempIn(ExtractFilePath(J.Final));
        Result := MoveAside(J.Final, Old);
        if Result = '' then
        begin
          Result := MoveOver(J.Temp, J.Final);
          if Result = '' then
            DeleteFile(Old)
          else
            MoveOver(Old, J.Final);
        end;
      end
      else if FileExists(J.Temp) then
        // (x.001... next to it are not its own: they stay, as with ytool)
        Result := MoveOver(J.Temp, J.Final)
      else if J.Parts and FileExists(PartName(J.Temp, 1)) then
        Result := CommitParts(J.Temp, J.Final);
  end;
end;

function JobsCommit(const J: TJobOuts; const Inputs: array of string;
  out Error: string): Integer;
begin
  Error := '';
  Result := 0;
  while Result < Length(J) do
  begin
    Error := JobCommit(J[Result], Inputs);
    if Error <> '' then
      exit;
    Inc(Result);
  end;
end;

function JobLeft(const J: TJobOut): string;
begin
  Result := WhatIsThere(J.Path, J.Parts);
  if Result = '' then
    Result := J.Path;
end;

procedure JobDiscard(const J: TJobOut);
begin
  if J.Map then
    exit;
  if J.Temp <> '' then
  begin
    DropTree(J.Temp);
    if J.Parts then
      DropParts(J.Temp);
  end
  else if not J.Keep then
  begin
    // it was not there when the job started
    if FileExists(J.Final) then
      DeleteFile(J.Final);
    if J.Parts then
      DropParts(J.Final);
  end;
end;

function JobCode(ExitCode, ExitStatus: Integer): Integer;
begin
  Result := ExitCode;
  {$IFDEF UNIX}
  if (ExitCode = 0) and (ExitStatus <> 0) then
    Result := 128 + (ExitStatus and 127);
  {$ENDIF}
end;

procedure FitWindow(WorkLeft, WorkTop, WorkW, WorkH: Integer;
  var W, H, MinW, MinH: Integer; out X, Y: Integer);

  function Least(A, B: Integer): Integer;
  begin
    if A < B then Result := A else Result := B;
  end;

  function Half(A: Integer): Integer;
  begin
    if A > 0 then Result := A div 2 else Result := 0;
  end;

begin
  MinW := Least(MinW, WorkW - 20);
  // (the title bar and frame are not in the height)
  MinH := Least(MinH, WorkH - 70);
  W := Least(W, WorkW - 20);
  H := Least(H, WorkH - 70);
  X := WorkLeft + Half(WorkW - W);
  Y := WorkTop + Half(WorkH - H - 30);
end;

initialization
  Randomize;

end.
