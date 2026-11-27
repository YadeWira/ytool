unit WinThreadImports;

{$mode objfpc}{$H+}
// objfpc: FPC's Delphi mode does not take `public name` on a variable.

interface

implementation

// The Windows threads of the built-in zstd (lib/common/threading.c) and
// fast-lzma2 (fl2_threading.c) call kernel32 and msvcrt through dllimport
// pointers, __imp_<name>. FPC's linker makes none for a foreign object, so
// they are defined here and filled at startup. _beginthreadex goes to FPC's BeginThread: the workers then are FPC
// threads, and their malloc/free (the CRT shims, FPC's heap) run in a thread
// the RTL knows. errno: a threadvar.
procedure k32_CloseHandle; external 'kernel32.dll' name 'CloseHandle';
procedure k32_DeleteCriticalSection; external 'kernel32.dll' name 'DeleteCriticalSection';
procedure k32_EnterCriticalSection; external 'kernel32.dll' name 'EnterCriticalSection';
procedure k32_GetLastError; external 'kernel32.dll' name 'GetLastError';
procedure k32_InitializeConditionVariable; external 'kernel32.dll' name 'InitializeConditionVariable';
procedure k32_InitializeCriticalSection; external 'kernel32.dll' name 'InitializeCriticalSection';
procedure k32_LeaveCriticalSection; external 'kernel32.dll' name 'LeaveCriticalSection';
procedure k32_SleepConditionVariableCS; external 'kernel32.dll' name 'SleepConditionVariableCS';
procedure k32_WaitForSingleObject; external 'kernel32.dll' name 'WaitForSingleObject';
procedure k32_WakeAllConditionVariable; external 'kernel32.dll' name 'WakeAllConditionVariable';
procedure k32_WakeConditionVariable; external 'kernel32.dll' name 'WakeConditionVariable';

type
  TZstdThreadStart = function(Arg: Pointer): Cardinal; stdcall;
  PZstdThreadArgs = ^TZstdThreadArgs;
  TZstdThreadArgs = record
    Start: TZstdThreadStart;
    Arg: Pointer;
  end;

function ZstdThreadMain(P: Pointer): PtrInt;
var
  A: TZstdThreadArgs;
begin
  A := PZstdThreadArgs(P)^;
  Dispose(PZstdThreadArgs(P));
  Result := A.Start(A.Arg);
end;

function zstd_beginthreadex(Security: Pointer; StackSize: Cardinal;
  Start: TZstdThreadStart; Arg: Pointer; InitFlag: Cardinal;
  ThrdAddr: PCardinal): PtrUInt; cdecl;
var
  P: PZstdThreadArgs;
  Id: TThreadID;
begin
  New(P);
  P^.Start := Start;
  P^.Arg := Arg;
  // BeginThread returns the thread's HANDLE on Windows; zstd waits on it
  // (WaitForSingleObject) and closes it (CloseHandle)
  Result := PtrUInt(BeginThread(nil, StackSize, @ZstdThreadMain, P,
    InitFlag, Id));
  if Result = 0 then
    Dispose(P)
  else if ThrdAddr <> nil then
    ThrdAddr^ := Cardinal(Id);
end;

threadvar
  ZstdErrno: Integer;

function zstd_errno: PInteger; cdecl;
begin
  Result := @ZstdErrno;
end;

var
{$IFDEF WIN64}
  imp_CloseHandle: Pointer; public name '__imp_CloseHandle';
  imp_DeleteCriticalSection: Pointer; public name '__imp_DeleteCriticalSection';
  imp_EnterCriticalSection: Pointer; public name '__imp_EnterCriticalSection';
  imp_GetLastError: Pointer; public name '__imp_GetLastError';
  imp_InitializeConditionVariable: Pointer; public name '__imp_InitializeConditionVariable';
  imp_InitializeCriticalSection: Pointer; public name '__imp_InitializeCriticalSection';
  imp_LeaveCriticalSection: Pointer; public name '__imp_LeaveCriticalSection';
  imp_SleepConditionVariableCS: Pointer; public name '__imp_SleepConditionVariableCS';
  imp_WaitForSingleObject: Pointer; public name '__imp_WaitForSingleObject';
  imp_WakeAllConditionVariable: Pointer; public name '__imp_WakeAllConditionVariable';
  imp_WakeConditionVariable: Pointer; public name '__imp_WakeConditionVariable';
  imp_beginthreadex: Pointer; public name '__imp__beginthreadex';
  imp_errno: Pointer; public name '__imp__errno';
{$ELSE}
  imp_CloseHandle: Pointer; public name '__imp__CloseHandle@4';
  imp_DeleteCriticalSection: Pointer; public name '__imp__DeleteCriticalSection@4';
  imp_EnterCriticalSection: Pointer; public name '__imp__EnterCriticalSection@4';
  imp_GetLastError: Pointer; public name '__imp__GetLastError@0';
  imp_InitializeConditionVariable: Pointer; public name '__imp__InitializeConditionVariable@4';
  imp_InitializeCriticalSection: Pointer; public name '__imp__InitializeCriticalSection@4';
  imp_LeaveCriticalSection: Pointer; public name '__imp__LeaveCriticalSection@4';
  imp_SleepConditionVariableCS: Pointer; public name '__imp__SleepConditionVariableCS@12';
  imp_WaitForSingleObject: Pointer; public name '__imp__WaitForSingleObject@8';
  imp_WakeAllConditionVariable: Pointer; public name '__imp__WakeAllConditionVariable@4';
  imp_WakeConditionVariable: Pointer; public name '__imp__WakeConditionVariable@4';
  imp_beginthreadex: Pointer; public name '__imp___beginthreadex';
  imp_errno: Pointer; public name '__imp___errno';
{$ENDIF}

initialization
  imp_CloseHandle := @k32_CloseHandle;
  imp_DeleteCriticalSection := @k32_DeleteCriticalSection;
  imp_EnterCriticalSection := @k32_EnterCriticalSection;
  imp_GetLastError := @k32_GetLastError;
  imp_InitializeConditionVariable := @k32_InitializeConditionVariable;
  imp_InitializeCriticalSection := @k32_InitializeCriticalSection;
  imp_LeaveCriticalSection := @k32_LeaveCriticalSection;
  imp_SleepConditionVariableCS := @k32_SleepConditionVariableCS;
  imp_WaitForSingleObject := @k32_WaitForSingleObject;
  imp_WakeAllConditionVariable := @k32_WakeAllConditionVariable;
  imp_WakeConditionVariable := @k32_WakeConditionVariable;
  imp_beginthreadex := @zstd_beginthreadex;
  imp_errno := @zstd_errno;

end.
