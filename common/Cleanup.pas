unit Cleanup;

{ 0.9.9k: a cancel that leaves nothing behind, after zpaq-std's.

  ytool keeps a list of what a run makes: its temporary files and folders
  (ytool_<pid>_<hex>-<kind>.tmp, next to the output), the output it is
  writing, and (Windows) a job its child programs run in. Ctrl+C, SIGTERM or
  SIGHUP, the console closing, or the GUI's Cancel (Windows: the event
  Local\ytool-cancel-<pid>, or the one -cancel:<name> gives) stops the child programs, deletes all of it and
  ends the run with exit code 130. An error does the same before exit code 1.

  What a cancel cannot delete (Windows: a file another thread still has open
  or mapped; a hard kill, as TerminateProcess or SIGKILL, that runs nothing)
  is deleted by the next ytool run: a temporary name carries the process ID,
  and one whose process is gone is stale (CleanupPurgeStale). }

interface

uses
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFDEF UNIX}
  BaseUnix, Unix,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math;

const
  CANCEL_EXITCODE = 130;

var
  // set once a cancel has started: long loops may look at it
  CleanupCancelled: Boolean = False;

// The folder for this run's temporary files: the folder of NearPath (the
// output) when ytool can write there, else the current one, else the
// system's temporary folder. Without a call, the current folder or the
// system's.
procedure CleanupSetTempDir(const NearPath: String);
function CleanupTempDir: String;
// A new temporary name in that folder, "ytool_<pid>_<hex>-<Kind>.tmp" (a
// folder, with PathDelim at the end, when IsDir), already in the list
function CleanupTempName(const Kind: String; IsDir: Boolean = False): String;
// a path ending with PathDelim is a folder, deleted with what is in it
procedure CleanupAddTemp(const Path: String);
// output made by this run: deleted by a cancel or an error, kept otherwise
procedure CleanupAddOutput(const Path: String);
// ForceDirectories for an output folder: what it makes, the folders above
// Dir too, is output of this run
function CleanupForceDirs(const Dir: String): Boolean;
type
  // Windows: lets go of a file (unmaps it, closes its handles), for a cancel
  // to delete it. Runs with the other threads stopped: no memory to get, no
  // exception to raise.
  TCleanupCloser = procedure of object;

// Windows: the handle to close before deleting Path (0 = none, or closed)
procedure CleanupSetHandle(const Path: String; Handle: THandle);
// Windows: what lets go of Path (nil once its owner has closed it)
procedure CleanupSetCloser(const Path: String; Closer: TCleanupCloser);
procedure CleanupRemove(const Path: String);
// Creates an output file. A device or a pipe (/dev/null, a FIFO) is written as
// it is: FPC's own create locks it (two runs writing to /dev/null refused each
// other) and opens it for reading first (a FIFO waited for ever). A file that
// another program is writing gets an error that says so.
function CreateOutputFile(const Path: String): TFileStream;
type
  // Reading that tells the end of a file from a read error (a failing disk, a
  // network drive that goes away). FPC's streams return 0 for both, so an
  // error passed for the end: precomp wrote a good .ytp of a part of its
  // input and ended with 0 (up to 0.9.9af).
  TInputFile = class(TFileStream)
  public
    function Read(var Buffer; Count: LongInt): LongInt; override;
  end;

  TInputHandle = class(THandleStream) // stdin
  public
    function Read(var Buffer; Count: LongInt): LongInt; override;
  end;

// Deletes an output left half written. Only a file: never a device or a pipe;
// a link stays, and the file it points to is emptied.
procedure DropOutputFile(const Path: String);
// the run went well: its output stays
procedure CleanupKeepOutputs;
// Signal and console handlers, the GUI's cancel event, the job for child
// programs. Once, at start.
// EventName (0.9.9ag, Windows): a second event that cancels the run, whose
// name the caller chose: an installer starts ytool without learning its
// process ID. It may exist already, and be set already.
procedure CleanupInstall(const EventName: String = '');
// deletes the stale temporary files and folders of ytool runs that are gone
procedure CleanupPurgeStale(const Dirs: array of String);
// Deletes what is in the list (and the outputs when DropOutputs). The
// normal end runs it with False: a temporary file its owner did not delete.
procedure CleanupRun(DropOutputs: Boolean);
// the cancel itself: stops the children, CleanupRun(True), exit code 130
procedure CleanupCancel(const Why: String);
// a cancel is under way (in another thread): waits for it to end the run
// (exit code 130), instead of ending it with the error the cancel caused (a
// child program stopped by it fails)
procedure CleanupWaitIfCancelled;

implementation

type
  TItem = record
    Path: String;
    Output: Boolean;
    Handle: THandle;
    Closer: TCleanupCloser;
  end;

var
  Lock: TCriticalSection;
  Items: array of TItem;
  TempDir: String = '';
  Started: Integer = 0;
{$IFDEF MSWINDOWS}
  Job: THandle = 0;
  // by the process ID, and by the name of -cancel:<name> (0 without it)
  CancelEvents: array [0 .. 1] of THandle = (0, 0);
{$ENDIF}
{$IFDEF UNIX}
  SigPipe: TFilDes;
{$ENDIF}

{$IFDEF MSWINDOWS}
const
  TH32CS_SNAPTHREAD = $00000004;
  THREAD_SUSPEND_RESUME = $0002;

type
  THREADENTRY32 = record
    dwSize, cntUsage, th32ThreadID, th32OwnerProcessID: DWORD;
    tpBasePri, tpDeltaPri: LONG;
    dwFlags: DWORD;
  end;

function CreateToolhelp32Snapshot(dwFlags, th32ProcessID: DWORD): THandle;
  stdcall; external 'kernel32.dll';
function Thread32First(hSnapshot: THandle; var lpte: THREADENTRY32): BOOL;
  stdcall; external 'kernel32.dll';
function Thread32Next(hSnapshot: THandle; var lpte: THREADENTRY32): BOOL;
  stdcall; external 'kernel32.dll';
function OpenThread(dwDesiredAccess: DWORD; bInheritHandle: BOOL;
  dwThreadId: DWORD): THandle; stdcall; external 'kernel32.dll';

const
  YJobBasicProcessIdList = 3;
  YJobExtendedLimitInformation = 9;
  YJOB_KILL_ON_JOB_CLOSE = $00002000;

{$PACKRECORDS C}
type
  YIoCounters = record
    R: array [0 .. 5] of UInt64;
  end;
  YJobExtLimit = record
    PerProcessUserTimeLimit, PerJobUserTimeLimit: Int64;
    LimitFlags: DWORD;
    MinimumWorkingSetSize, MaximumWorkingSetSize: SIZE_T;
    ActiveProcessLimit: DWORD;
    Affinity: ULONG_PTR;
    PriorityClass, SchedulingClass: DWORD;
    IoInfo: YIoCounters;
    ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed,
      PeakJobMemoryUsed: SIZE_T;
  end;
{$PACKRECORDS DEFAULT}

function YCreateJobObject(lpJobAttributes: Pointer; lpName: PChar): THandle;
  stdcall; external 'kernel32.dll' name 'CreateJobObjectA';
function YSetInformationJobObject(hJob: THandle; InfoClass: DWORD;
  lpInfo: Pointer; cbInfoLength: DWORD): BOOL; stdcall;
  external 'kernel32.dll' name 'SetInformationJobObject';
function YQueryInformationJobObject(hJob: THandle; InfoClass: DWORD;
  lpInfo: Pointer; cbInfoLength: DWORD; lpReturnLength: Pointer): BOOL;
  stdcall; external 'kernel32.dll' name 'QueryInformationJobObject';
function YAssignProcessToJobObject(hJob, hProcess: THandle): BOOL; stdcall;
  external 'kernel32.dll' name 'AssignProcessToJobObject';
{$ENDIF}

function IsWritableDir(const Dir: String): Boolean;
var
  F: String;
  H: THandle;
begin
  Result := False;
  if (Dir = '') or not DirectoryExists(Dir) then
    exit;
  F := IncludeTrailingPathDelimiter(Dir) + 'ytool_' + IntToStr(GetProcessID) +
    '_probe.tmp';
  H := FileCreate(F);
  if H = THandle(-1) then
    exit;
  FileClose(H);
  DeleteFile(F);
  Result := True;
end;

procedure CleanupSetTempDir(const NearPath: String);
var
  D: String;
begin
  D := '';
  if (NearPath <> '') and (NearPath <> '-') then
    D := ExtractFilePath(ExpandFileName(ExcludeTrailingPathDelimiter(NearPath)));
  if not IsWritableDir(D) then
  begin
    D := GetCurrentDir;
    if not IsWritableDir(D) then
      D := GetTempDir;
  end;
  TempDir := IncludeTrailingPathDelimiter(D);
end;

function CleanupTempDir: String;
begin
  if TempDir = '' then
    CleanupSetTempDir('');
  Result := TempDir;
end;

function CleanupTempName(const Kind: String; IsDir: Boolean): String;
begin
  repeat
    Result := CleanupTempDir + 'ytool_' + IntToStr(GetProcessID) + '_' +
      IntToHex(Random($7FFFFFFF), 8) + '-' + Kind;
    if IsDir then
      Result := Result + PathDelim
    else
      Result := Result + '.tmp';
  until not FileExists(ExcludeTrailingPathDelimiter(Result)) and
    not DirectoryExists(Result);
  CleanupAddTemp(Result);
end;

procedure Add(const Path: String; Output: Boolean);
var
  N: Integer;
begin
  if Path = '' then
    exit;
  Lock.Acquire;
  try
    for N := 0 to High(Items) do
      if Items[N].Path = Path then
        exit;
    N := Length(Items);
    SetLength(Items, N + 1);
    Items[N].Path := Path;
    Items[N].Output := Output;
    Items[N].Handle := 0;
    Items[N].Closer := nil;
  finally
    Lock.Release;
  end;
end;

procedure CleanupAddTemp(const Path: String);
begin
  Add(Path, False);
end;

procedure CleanupAddOutput(const Path: String);
begin
  Add(Path, True);
end;

function CleanupForceDirs(const Dir: String): Boolean;
var
  Made: array of String;
  P, Q: String;
  I: Integer;
begin
  SetLength(Made, 0);
  P := ExcludeTrailingPathDelimiter(ExpandFileName(Dir));
  while (P <> '') and not DirectoryExists(P) do
  begin
    Insert(P, Made, 0);
    Q := ExcludeTrailingPathDelimiter(ExtractFilePath(P));
    if Q = P then
      break;
    P := Q;
  end;
  Result := ForceDirectories(Dir);
  // once made: what was there may be a link to a missing folder
  for I := 0 to High(Made) do
    if DirectoryExists(Made[I]) then
      CleanupAddOutput(Made[I] + PathDelim);
end;

procedure CleanupSetHandle(const Path: String; Handle: THandle);
var
  I: Integer;
begin
  Lock.Acquire;
  try
    for I := High(Items) downto 0 do
      if Items[I].Path = Path then
      begin
        Items[I].Handle := Handle;
        break;
      end;
  finally
    Lock.Release;
  end;
end;

procedure CleanupSetCloser(const Path: String; Closer: TCleanupCloser);
var
  I: Integer;
begin
  Lock.Acquire;
  try
    for I := High(Items) downto 0 do
      if Items[I].Path = Path then
      begin
        Items[I].Closer := Closer;
        break;
      end;
  finally
    Lock.Release;
  end;
end;

procedure CleanupRemove(const Path: String);
var
  I: Integer;
begin
  Lock.Acquire;
  try
    for I := High(Items) downto 0 do
      if Items[I].Path = Path then
      begin
        Delete(Items, I, 1);
        break;
      end;
  finally
    Lock.Release;
  end;
end;

procedure CleanupKeepOutputs;
var
  I: Integer;
begin
  Lock.Acquire;
  try
    for I := High(Items) downto 0 do
      if Items[I].Output then
        Delete(Items, I, 1);
  finally
    Lock.Release;
  end;
end;

// deletes a folder and what is in it; a link is removed, never followed
function DeleteTree(const Dir: String): Boolean;
var
  SR: TSearchRec;
  D, F: String;
begin
  D := IncludeTrailingPathDelimiter(Dir);
  if FindFirst(D + '*', faAnyFile or faDirectory or faHidden or faSysFile,
    SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then
        continue;
      F := D + SR.Name;
      if ((SR.Attr and faDirectory) <> 0) and ((SR.Attr and faSymLink) = 0)
      then
        DeleteTree(F)
      else if not DeleteFile(F) then
        RemoveDir(F);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  Result := RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

function CreateOutputFile(const Path: String): TFileStream;
{$IFDEF UNIX}
var
  St: BaseUnix.stat;
  H: cint;
{$ENDIF}
begin
{$IFDEF UNIX}
  if (FpStat(Path, St) = 0) and not FpS_ISREG(St.st_mode) and
    not FpS_ISDIR(St.st_mode) then
    exit(TFileStream.Create(Path, fmOpenWrite or fmShareDenyNone));
  try
    Result := TFileStream.Create(Path, fmCreate);
  except
    on E: EFCreateError do
    begin
      // it opens without asking for the lock: the lock was the problem
      H := FpOpen(Path, O_RDWR);
      if H < 0 then
        raise;
      FpClose(H);
      raise EFCreateError.CreateFmt('cannot write %s: another program is ' +
        'using it', [Path]);
    end;
  end;
{$ELSE}
  Result := TFileStream.Create(Path, fmCreate);
{$ENDIF}
end;

function ReadOrRaise(H: THandle; var Buffer; Count: LongInt;
  const Name: String): LongInt;
var
  E: Integer;
begin
  Result := FileRead(H, Buffer, Count);
  if Result >= 0 then
    exit;
  E := GetLastOSError;
{$IFDEF MSWINDOWS}
  // a pipe whose other end closed is at its end
  if (E = ERROR_BROKEN_PIPE) or (E = ERROR_HANDLE_EOF) or
    (E = ERROR_PIPE_NOT_CONNECTED) then
    exit(0);
{$ENDIF}
  raise EReadError.CreateFmt('cannot read %s: %s', [Name, SysErrorMessage(E)]);
end;

function TInputFile.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := ReadOrRaise(Handle, Buffer, Count, FileName);
end;

function TInputHandle.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := ReadOrRaise(Handle, Buffer, Count, 'the standard input');
end;

procedure DropOutputFile(const Path: String);
{$IFDEF UNIX}
var
  St: BaseUnix.stat;
  H: cint;
{$ENDIF}
begin
{$IFDEF UNIX}
  if FpLstat(Path, St) <> 0 then
    exit;
  if FpS_ISLNK(St.st_mode) then
  begin
    if (FpStat(Path, St) = 0) and FpS_ISREG(St.st_mode) then
    begin
      H := FpOpen(Path, O_WRONLY or O_TRUNC);
      if H >= 0 then
        FpClose(H);
    end;
    exit;
  end;
  if not FpS_ISREG(St.st_mode) then
    exit;
{$ENDIF}
  if FileExists(Path) then
    DeleteFile(Path);
end;

procedure CleanupRun(DropOutputs: Boolean);
var
  L: array of TItem;
  I: Integer;
  P: String;
begin
  Lock.Acquire;
  try
    L := Copy(Items);
  finally
    Lock.Release;
  end;
{$IFDEF MSWINDOWS}
  for I := 0 to High(L) do
    if (L[I].Handle <> 0) and (L[I].Handle <> THandle(-1)) and
      (DropOutputs or not L[I].Output) then
      CloseHandle(L[I].Handle);
{$ENDIF}
  // files before folders, the newest first: an output folder made by this
  // run goes once the files in it are gone, and only when it is empty
  for I := High(L) downto 0 do
  begin
    if L[I].Output and not DropOutputs then
      continue;
    P := L[I].Path;
    if P[Length(P)] = PathDelim then
    begin
      if L[I].Output then
        RemoveDir(ExcludeTrailingPathDelimiter(P))
      else
        DeleteTree(P);
    end
    else if L[I].Output then
      DropOutputFile(P)
    else if FileExists(P) then
      DeleteFile(P);
  end;
  Lock.Acquire;
  try
    for I := High(Items) downto 0 do
      if DropOutputs or not Items[I].Output then
        Delete(Items, I, 1);
  finally
    Lock.Release;
  end;
end;

{$IFDEF MSWINDOWS}
const
  TH32CS_SNAPPROCESS = $00000002;

type
  PROCESSENTRY32 = record
    dwSize, cntUsage, th32ProcessID: DWORD;
    th32DefaultHeapID: ULONG_PTR;
    th32ModuleID, cntThreads, th32ParentProcessID: DWORD;
    pcPriClassBase: LONG;
    dwFlags: DWORD;
    szExeFile: array [0 .. MAX_PATH - 1] of AnsiChar;
  end;

function Process32First(hSnapshot: THandle; var lppe: PROCESSENTRY32): BOOL;
  stdcall; external 'kernel32.dll';
function Process32Next(hSnapshot: THandle; var lppe: PROCESSENTRY32): BOOL;
  stdcall; external 'kernel32.dll';

// when a process started (0 if unknown)
function StartTime(Pid: DWORD): Int64;
var
  H: THandle;
  C, E, K, U: TFileTime;
begin
  Result := 0;
  H := OpenProcess($1000 { PROCESS_QUERY_LIMITED_INFORMATION }, False, Pid);
  if H = 0 then
    H := OpenProcess(PROCESS_QUERY_INFORMATION, False, Pid);
  if H = 0 then
    exit;
  if GetProcessTimes(H, C, E, K, U) then
    Result := Int64(C);
  CloseHandle(H);
end;

// every process under ytool's
function Descendants: TArray<DWORD>;
var
  Snap: THandle;
  PE: PROCESSENTRY32;
  Pids, Parents: array of DWORD;
  N, I, J, K: Integer;
  Added: Boolean;
  Mine: Int64;
begin
  Result := nil;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if Snap = INVALID_HANDLE_VALUE then
    exit;
  N := 0;
  FillChar(PE, SizeOf(PE), 0);
  PE.dwSize := SizeOf(PE);
  if Process32First(Snap, PE) then
    repeat
      SetLength(Pids, N + 1);
      SetLength(Parents, N + 1);
      Pids[N] := PE.th32ProcessID;
      Parents[N] := PE.th32ParentProcessID;
      Inc(N);
      PE.dwSize := SizeOf(PE);
    until not Process32Next(Snap, PE);
  CloseHandle(Snap);
  Mine := StartTime(GetCurrentProcessId);
  SetLength(Result, 1);
  Result[0] := GetCurrentProcessId;
  repeat
    Added := False;
    for I := 0 to N - 1 do
      if Pids[I] <> 0 then
        for J := 0 to High(Result) do
          if (Parents[I] = Result[J]) and (Pids[I] <> Result[J]) then
          begin
            if StartTime(Pids[I]) >= Mine then
            begin
              K := Length(Result);
              SetLength(Result, K + 1);
              Result[K] := Pids[I];
            end;
            Pids[I] := 0;
            Added := True;
            break;
          end;
  until not Added;
  Delete(Result, 0, 1);
end;

procedure StopChildren;
type
  TPidList = record
    Assigned, InList: DWORD;
    Ids: array [0 .. 1023] of ULONG_PTR;
  end;
var
  PL: TPidList;
  I: Integer;
  Hs: array of THandle;
  Ds: TArray<DWORD>;
  procedure Stop(Pid: DWORD);
  var
    H: THandle;
  begin
    H := OpenProcess(PROCESS_TERMINATE or SYNCHRONIZE, False, Pid);
    if H <> 0 then
    begin
      TerminateProcess(H, CANCEL_EXITCODE);
      SetLength(Hs, Length(Hs) + 1);
      Hs[High(Hs)] := H;
    end;
  end;

begin
  Hs := nil;
  FillChar(PL, SizeOf(PL), 0);
  if (Job <> 0) and YQueryInformationJobObject(Job, YJobBasicProcessIdList,
    @PL, SizeOf(PL), nil) then
  begin
    for I := 0 to Integer(PL.InList) - 1 do
      if PL.Ids[I] <> GetCurrentProcessId then
        Stop(PL.Ids[I]);
  end
  else
  begin
    // no job of its own (Windows 7 cannot nest jobs, and ytool may run in
    // one already, as under ssh or some launchers): its descendants, from a
    // list of the processes. A parent ID can be stale (its process gone and
    // the ID reused); only processes started after ytool are taken.
    Ds := Descendants;
    for I := 0 to High(Ds) do
      Stop(Ds[I]);
  end;
  // their files are free once they are gone
  for I := 0 to High(Hs) do
  begin
    WaitForSingleObject(Hs[I], 5000);
    CloseHandle(Hs[I]);
  end;
end;
{$ENDIF}

{$IFDEF UNIX}
// the parent of process Pid, from /proc (Linux); -1 if unknown
function ParentOf(const Pid: String): Integer;
var
  F: THandle;
  Buf: array [0 .. 511] of AnsiChar;
  N, I: Integer;
  S: String;
begin
  Result := -1;
  F := FpOpen('/proc/' + Pid + '/stat', O_RDONLY);
  if F < 0 then
    exit;
  N := FpRead(F, Buf, SizeOf(Buf) - 1);
  FpClose(F);
  if N <= 0 then
    exit;
  Buf[N] := #0;
  S := String(PAnsiChar(@Buf[0]));
  // "pid (name) state ppid ...": the name may hold spaces and ")"
  I := LastDelimiter(')', S);
  if I = 0 then
    exit;
  S := Trim(Copy(S, I + 1, MaxInt));
  I := Pos(' ', S);
  if I = 0 then
    exit;
  S := Trim(Copy(S, I + 1, MaxInt));
  I := Pos(' ', S);
  if I > 0 then
    S := Copy(S, 1, I - 1);
  Result := StrToIntDef(S, -1);
end;

// every process under ytool's: its children (often a /bin/sh -c) and theirs
// (the srep or plugin the shell started), from /proc
function Descendants: TArray<Integer>;
var
  SR: TSearchRec;
  Pids, Parents: array of Integer;
  N, I, J, K: Integer;
  Added: Boolean;
begin
  Result := nil;
  N := 0;
  if FindFirst('/proc/*', faDirectory, SR) = 0 then
  begin
    repeat
      I := StrToIntDef(SR.Name, 0);
      if I > 0 then
      begin
        J := ParentOf(SR.Name);
        if J > 0 then
        begin
          SetLength(Pids, N + 1);
          SetLength(Parents, N + 1);
          Pids[N] := I;
          Parents[N] := J;
          Inc(N);
        end;
      end;
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  SetLength(Result, 1);
  Result[0] := FpGetPid;
  repeat
    Added := False;
    for I := 0 to N - 1 do
      if Pids[I] <> 0 then
        for J := 0 to High(Result) do
          if Parents[I] = Result[J] then
          begin
            K := Length(Result);
            SetLength(Result, K + 1);
            Result[K] := Pids[I];
            Pids[I] := 0;
            Added := True;
            break;
          end;
  until not Added;
  Delete(Result, 0, 1);
end;

procedure StopChildren;
var
  Na: SigActionRec;
  L: TArray<Integer>;
  I: Integer;
begin
  // Linux: every process under ytool, wherever its process group is (from a
  // script, ytool and srep share the script's group; srep runs under a
  // /bin/sh -c, and stopping the shell does not stop it)
  L := Descendants;
  for I := 0 to High(L) do
    FpKill(L[I], SIGTERM);
  // elsewhere (no /proc): the group, when ytool leads it (a shell job of its
  // own, or the GUI, which starts it so). From a terminal, Ctrl+C has gone to
  // all of them already.
  if (Length(L) = 0) and (FpGetPgrp = FpGetPid) then
  begin
    FillChar(Na, SizeOf(Na), 0);
    Na.sa_Handler := SigActionHandler(SIG_IGN);
    FpSigAction(SIGTERM, @Na, nil);
    FpKill(-FpGetPid, SIGTERM);
    SetLength(L, 1);
  end;
  // a moment for them to go, and to let go of their files
  if Length(L) > 0 then
    Sleep(300);
end;
{$ENDIF}

{$IFDEF MSWINDOWS}

var
  // DeleteTreeW's path, one buffer for every level (no memory to get)
  TreeBuf: array [0 .. 32767] of WideChar;

// Path in TreeBuf, Len characters, no delimiter at the end
procedure DeleteTreeW(Len: Integer);
var
  FD: WIN32_FIND_DATAW;
  H: THandle;
  I, N: Integer;
begin
  if Len + 3 > High(TreeBuf) then
    exit;
  TreeBuf[Len] := '\';
  TreeBuf[Len + 1] := '*';
  TreeBuf[Len + 2] := #0;
  H := FindFirstFileW(@TreeBuf[0], FD);
  if H <> INVALID_HANDLE_VALUE then
  begin
    repeat
      N := 0;
      while FD.cFileName[N] <> #0 do
        Inc(N);
      if ((N = 1) and (FD.cFileName[0] = '.')) or ((N = 2) and
        (FD.cFileName[0] = '.') and (FD.cFileName[1] = '.')) then
        continue;
      if Len + 1 + N + 3 > High(TreeBuf) then
        continue;
      for I := 0 to N - 1 do
        TreeBuf[Len + 1 + I] := FD.cFileName[I];
      TreeBuf[Len + 1 + N] := #0;
      if ((FD.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY) <> 0) and
        ((FD.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT) = 0) then
        DeleteTreeW(Len + 1 + N)
      else if (FD.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
        RemoveDirectoryW(@TreeBuf[0])
      else
        DeleteFileW(@TreeBuf[0]);
    until not FindNextFileW(H, FD);
    Windows.FindClose(H);
  end;
  TreeBuf[Len] := #0;
  RemoveDirectoryW(@TreeBuf[0]);
end;

// every thread of ytool but this one, stopped: none writes into a file this
// cancel is closing and deleting
procedure SuspendOthers;
var
  Snap, H: THandle;
  TE: THREADENTRY32;
begin
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  if Snap = INVALID_HANDLE_VALUE then
    exit;
  FillChar(TE, SizeOf(TE), 0);
  TE.dwSize := SizeOf(TE);
  if Thread32First(Snap, TE) then
    repeat
      if (TE.th32OwnerProcessID = GetCurrentProcessId) and
        (TE.th32ThreadID <> GetCurrentThreadId) then
      begin
        H := OpenThread(THREAD_SUSPEND_RESUME, False, TE.th32ThreadID);
        if H <> 0 then
        begin
          SuspendThread(H);
          CloseHandle(H);
        end;
      end;
      TE.dwSize := SizeOf(TE);
    until not Thread32Next(Snap, TE);
  CloseHandle(Snap);
end;

// The Windows cancel: what it needs is made first (strings take memory, and
// a stopped thread may hold the heap's lock); then the other threads stop,
// the files are let go of and deleted, with the API only.
procedure CancelFiles;
var
  L: array of TItem;
  W: array of UnicodeString;
  I, J, N: Integer;
begin
  Lock.Acquire;
  try
    L := Copy(Items);
  finally
    Lock.Release;
  end;
  SetLength(W, Length(L));
  for I := 0 to High(L) do
    W[I] := UnicodeString(ExcludeTrailingPathDelimiter(L[I].Path));
  SuspendOthers;
  for I := 0 to High(L) do
  begin
    if Assigned(L[I].Closer) then
      L[I].Closer();
    if (L[I].Handle <> 0) and (L[I].Handle <> THandle(-1)) then
      CloseHandle(L[I].Handle);
  end;
  for I := High(L) downto 0 do
    if L[I].Path[Length(L[I].Path)] = PathDelim then
    begin
      if L[I].Output then
        RemoveDirectoryW(PWideChar(W[I]))
      else
      begin
        N := Length(W[I]);
        if N < High(TreeBuf) - 4 then
        begin
          for J := 1 to N do
            TreeBuf[J - 1] := W[I][J];
          DeleteTreeW(N);
        end;
      end;
    end
    else
      DeleteFileW(PWideChar(W[I]));
end;
{$ENDIF}

procedure CleanupWaitIfCancelled;
begin
  if Started > 0 then
    while True do
      Sleep(1000);
end;

procedure CleanupCancel(const Why: String);
begin
  // a second Ctrl+C while this one cleans up: nothing more
  if InterlockedIncrement(Started) > 1 then
  begin
    // the run will end when this cleanup does
    while True do
      Sleep(1000);
  end;
  CleanupCancelled := True;
  try
    WriteLn(ErrOutput);
    WriteLn(ErrOutput, Why + ': stopping, and deleting the temporary files ' +
      'and the unfinished output...');
    Flush(ErrOutput);
  except
  end;
  try
    StopChildren;
  except
  end;
  try
{$IFDEF MSWINDOWS}
    CancelFiles;
{$ELSE}
    CleanupRun(True);
{$ENDIF}
  except
  end;
  try
    WriteLn(ErrOutput, 'Cancelled.');
    Flush(ErrOutput);
    Flush(Output);
  except
  end;
{$IFDEF MSWINDOWS}
  // at once: ExitProcess would unload the libraries while other threads run
  TerminateProcess(GetCurrentProcess, CANCEL_EXITCODE);
{$ELSE}
  FpExit(CANCEL_EXITCODE);
{$ENDIF}
end;

{$IFDEF UNIX}
type
  TSignalWatcher = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TSignalWatcher.Execute;
var
  B: Byte;
begin
  while FpRead(SigPipe[0], B, 1) <> 1 do
    if FpGetErrno <> ESysEINTR then
      exit;
  case B of
    SIGINT:
      CleanupCancel('Ctrl+C');
    SIGHUP:
      CleanupCancel('the terminal closed');
  else
    CleanupCancel('cancelled');
  end;
end;

// only what is safe in a signal handler: one byte down the pipe
procedure SignalHandler(Sig: cint); cdecl;
var
  B: Byte;
begin
  B := Sig;
  FpWrite(SigPipe[1], B, 1);
end;
{$ENDIF}

{$IFDEF MSWINDOWS}
function ConsoleHandler(CtrlType: DWORD): BOOL; stdcall;
begin
  case CtrlType of
    CTRL_C_EVENT, CTRL_BREAK_EVENT:
      CleanupCancel('Ctrl+C');
  else
    CleanupCancel('the console closed');
  end;
  Result := True;
end;

type
  TEventWatcher = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TEventWatcher.Execute;
begin
  if WaitForMultipleObjects(IfThen(CancelEvents[1] <> 0, 2, 1),
    @CancelEvents[0], False, INFINITE) <= WAIT_OBJECT_0 + 1 then
    CleanupCancel('cancelled');
end;
{$ENDIF}

procedure CleanupInstall(const EventName: String);
{$IFDEF UNIX}
var
  Na: SigActionRec;
{$ENDIF}
{$IFDEF MSWINDOWS}
var
  Info: YJobExtLimit;
{$ENDIF}
begin
{$IFDEF UNIX}
  if AssignPipe(SigPipe[0], SigPipe[1]) <> 0 then
    exit;
  TSignalWatcher.Create(False).FreeOnTerminate := True;
  FillChar(Na, SizeOf(Na), 0);
  Na.sa_Handler := SigActionHandler(@SignalHandler);
  FpSigAction(SIGINT, @Na, nil);
  FpSigAction(SIGTERM, @Na, nil);
  FpSigAction(SIGHUP, @Na, nil);
{$ENDIF}
{$IFDEF MSWINDOWS}
  SetConsoleCtrlHandler(@ConsoleHandler, True);
  CancelEvents[0] := CreateEvent(nil, True, False,
    PChar('Local\ytool-cancel-' + IntToStr(GetCurrentProcessId)));
  if EventName <> '' then
  begin
    CancelEvents[1] := CreateEventW(nil, True, False,
      PWideChar(UnicodeString('Local\ytool-cancel-' + EventName)));
    if CancelEvents[1] = 0 then
      raise Exception.CreateFmt('-cancel:%s: cannot make that event (%s)',
        [EventName, SysErrorMessage(GetLastError)]);
  end;
  if CancelEvents[0] <> 0 then
    TEventWatcher.Create(False).FreeOnTerminate := True;
  // ytool joins a job of its own, and the programs it starts with it, so
  // that a cancel finds them all (and a hard kill of ytool ends them too:
  // the job goes with its last handle). Where ytool cannot join (Windows 7
  // inside another job), the children end when their pipes close.
  Job := YCreateJobObject(nil, nil);
  if Job <> 0 then
  begin
    FillChar(Info, SizeOf(Info), 0);
    Info.LimitFlags := YJOB_KILL_ON_JOB_CLOSE;
    if not YSetInformationJobObject(Job, YJobExtendedLimitInformation,
      @Info, SizeOf(Info)) or not YAssignProcessToJobObject(Job,
      GetCurrentProcess) then
    begin
      CloseHandle(Job);
      Job := 0;
    end;
  end;
{$ENDIF}
end;

function ProcessAlive(Pid: Integer): Boolean;
{$IFDEF MSWINDOWS}
var
  H: THandle;
{$ENDIF}
begin
  if Pid = Integer(GetProcessID) then
    exit(True);
{$IFDEF MSWINDOWS}
  H := OpenProcess(SYNCHRONIZE, False, Pid);
  if H = 0 then
    // gone, or not ours to open (then it is alive)
    exit(GetLastError = ERROR_ACCESS_DENIED);
  Result := WaitForSingleObject(H, 0) = WAIT_TIMEOUT;
  CloseHandle(H);
{$ELSE}
  Result := (FpKill(Pid, 0) = 0) or (FpGetErrno = ESysEPERM);
{$ENDIF}
end;

// "ytool_<pid>_..." (also "ytool-x86_<pid>_..." of older runs, named after
// the program) -> pid, or -1
function StalePid(const Name: String): Integer;
var
  I, J: Integer;
begin
  Result := -1;
  if not SameText(Copy(Name, 1, 5), 'ytool') then
    exit;
  I := Pos('_', Name);
  if I = 0 then
    exit;
  J := I + 1;
  while (J <= Length(Name)) and (Name[J] in ['0' .. '9']) do
    Inc(J);
  if (J = I + 1) or (J > Length(Name)) or (Name[J] <> '_') then
    exit;
  Result := StrToIntDef(Copy(Name, I + 1, J - I - 1), -1);
end;

// the temporary names ytool makes and made: ytool_<pid>_<hex>-<kind>.tmp,
// ytool_<pid>_<hex>-<kind>/ and the older ytool-srep-<pid>-<hex>/
function IsTempName(const Name: String; IsDir: Boolean): Boolean;
begin
  Result := (StalePid(Name) > 0) and (Pos('-', Copy(Name, 7, MaxInt)) > 0) and
    (IsDir or SameText(ExtractFileExt(Name), '.tmp'));
end;

procedure CleanupPurgeStale(const Dirs: array of String);
var
  D, F: String;
  SR: TSearchRec;
  Pid, N: Integer;
  IsDir: Boolean;
begin
  N := 0;
  for D in Dirs do
  begin
    if (D = '') or not DirectoryExists(D) then
      continue;
    if FindFirst(IncludeTrailingPathDelimiter(D) + 'ytool*', faAnyFile or
      faDirectory, SR) = 0 then
    begin
      repeat
        IsDir := (SR.Attr and faDirectory) <> 0;
        if (SR.Attr and faSymLink) <> 0 then
          continue;
        F := IncludeTrailingPathDelimiter(D) + SR.Name;
        if SameText(Copy(SR.Name, 1, 11), 'ytool-srep-') then
          Pid := StrToIntDef(Copy(SR.Name, 12, Pos('-', Copy(SR.Name, 12,
            MaxInt)) - 1), -1)
        else if IsTempName(SR.Name, IsDir) then
          Pid := StalePid(SR.Name)
        else
          continue;
        if (Pid <= 0) or ProcessAlive(Pid) then
          continue;
        if IsDir then
        begin
          if DeleteTree(F) then
            Inc(N);
        end
        else if DeleteFile(F) then
          Inc(N);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
  end;
  if N > 0 then
  begin
    WriteLn(ErrOutput, Format('note: deleted %d temporary file(s) left by ' +
      'an earlier ytool run that was stopped', [N]));
    Flush(ErrOutput);
  end;
end;

initialization

Lock := TCriticalSection.Create;

end.
