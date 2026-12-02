unit StdErrGuard;

{ A missing stderr becomes the null device (issue #1, 0.9.9g).

  FreeArc runs an external compressor that reads stdin and writes stdout
  (" <stdin> <stdout>" in arc.ini) with its stderr closed, so that nothing
  but the progress line reaches the console. ytool's first WriteLn(ErrOutput)
  then failed (runtime error 6 on Windows, 217 on Linux) before it read a
  byte, and FreeArc reported "write error (disk full?)" writing its stdin.

  Here, before anything is written, an invalid or closed stderr is replaced
  by the null device: messages are lost, as the caller wanted, and the
  programs ytool runs inherit a valid handle too. It is the first unit of
  ytool.dpr after the thread driver, so no other unit writes before it. }

{$IFDEF FPC}
{$MODE DELPHI}
{$ENDIF}

interface

implementation

uses
{$IFDEF MSWINDOWS}
  Windows;
{$ELSE}
  BaseUnix;
{$ENDIF}

procedure Guard;
{$IFDEF MSWINDOWS}
var
  H: THandle;
  Bad: Boolean;
begin
  H := GetStdHandle(STD_ERROR_HANDLE);
  Bad := (H = 0) or (H = INVALID_HANDLE_VALUE);
  if not Bad then
  begin
    SetLastError(0);
    // a closed or bogus handle: FILE_TYPE_UNKNOWN with an error set
    Bad := (GetFileType(H) = FILE_TYPE_UNKNOWN) and (GetLastError <> 0);
  end;
  if not Bad then
    exit;
  H := CreateFile('NUL', GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, OPEN_EXISTING, 0, 0);
  if H = INVALID_HANDLE_VALUE then
    exit;
  SetStdHandle(STD_ERROR_HANDLE, H);
{$ELSE}
var
  St: Stat;
  H: cint;
begin
  if fpFStat(2, St) = 0 then
    exit;
  H := fpOpen('/dev/null', O_WRONLY);
  if H < 0 then
    exit;
  if H <> 2 then
  begin
    fpDup2(H, 2);
    fpClose(H);
  end;
  H := 2;
{$ENDIF}
  // the RTL took its handle at start-up: other threads take StdErrorHandle
  // when they start (on Linux it is the constant 2, already right), this one
  // has ErrOutput open already
{$IFDEF MSWINDOWS}
  StdErrorHandle := H;
{$ENDIF}
  TextRec(ErrOutput).Handle := H;
  TextRec(StdErr).Handle := H;
end;

initialization

Guard;

end.
