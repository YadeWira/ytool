{ DirectoryExists and ForceDirectories for Windows, in place of SysUtils's:
  list this unit after SysUtils.

  Since Free Pascal 3.2.4 those two follow links by themselves, reading the
  link's target and looking for it by name. Under Wine every folder that is a
  symbolic link on the Linux side is such a link, the root of Z: included, and
  its target has no Windows name: they said "does not exist", so 0.9.9ac to
  0.9.9ae could not make a folder on Z:. Here the system follows the link.

  Elsewhere they are SysUtils's own. }
unit DirUtils;

{$mode delphi}{$H+}

interface

function DirectoryExists(const Dir: String): Boolean;
{ True if the folder is there at the end, whoever made it }
function ForceDirectories(const Dir: String): Boolean;
function IsLink(const Dir: String): Boolean;
{ True if both are there and are one folder, by whatever links }
function SameFolder(const A, B: String): Boolean;
{ The same for two names of one file, by whatever links: SameFolder for lists }
function FileKey(const Path: String): String;

implementation

uses
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  SysUtils;

{$IFDEF MSWINDOWS}

function DirectoryExists(const Dir: String): Boolean;
var
  W: UnicodeString;
  Attr: DWORD;
  H: THandle;
  Info: TByHandleFileInformation;
begin
  W := UnicodeString(Dir);
  Attr := GetFileAttributesW(PWideChar(W));
  if Attr = INVALID_FILE_ATTRIBUTES then
    exit(SysUtils.DirectoryExists(Dir));   // a folder in use, a mask...
  Result := Attr and FILE_ATTRIBUTE_DIRECTORY <> 0;
  if not Result or (Attr and FILE_ATTRIBUTE_REPARSE_POINT = 0) then
    exit;
  // a link: opening it opens what it points to
  H := CreateFileW(PWideChar(W), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or
    FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if H = INVALID_HANDLE_VALUE then
    exit(GetLastError in [ERROR_ACCESS_DENIED, ERROR_SHARING_VIOLATION]);
  if GetFileInformationByHandle(H, Info) then
    Result := Info.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY <> 0;
  CloseHandle(H);
end;

function ForceDirectories(const Dir: String): Boolean;

  function Make(const Path: String): Boolean;
  var
    D, Drive, Parent: String;
  begin
    D := ExcludeTrailingPathDelimiter(Path);
    if D = '' then
      exit(True);
    Drive := ExtractFileDrive(D);
    if D = Drive then   // "Z:", or "\\server\share", that nobody can make
      exit((Copy(D, 1, 2) = '\\') or DirectoryExists(D + PathDelim));
    if DirectoryExists(D) then
      exit(True);
    Parent := ExtractFilePath(D);
    if (Parent = D) or not Make(Parent) then
      exit(False);
    Result := CreateDir(D) or DirectoryExists(D);
  end;

begin
  if Dir = '' then
    exit(SysUtils.ForceDirectories(Dir));
  Result := Make(SetDirSeparators(Dir)) and DirectoryExists(Dir);
end;

function IsLink(const Dir: String): Boolean;
var
  Attr: DWORD;
begin
  Attr := GetFileAttributesW(PWideChar(UnicodeString(
    ExcludeTrailingPathDelimiter(Dir))));
  Result := (Attr <> INVALID_FILE_ATTRIBUTES) and
    (Attr and FILE_ATTRIBUTE_REPARSE_POINT <> 0);
end;

function GetFinalPathNameByHandleW(H: THandle; Path: PWideChar;
  Size, Flags: DWORD): DWORD; stdcall;
  external 'kernel32.dll' name 'GetFinalPathNameByHandleW';

// The real path of what Dir leads to, '' if it cannot be opened
function Final(const Dir: String): UnicodeString;
var
  H: THandle;
  N: DWORD;
begin
  Result := '';
  H := CreateFileW(PWideChar(UnicodeString(Dir)), 0, FILE_SHARE_READ or
    FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING,
    FILE_FLAG_BACKUP_SEMANTICS, 0);
  if H = INVALID_HANDLE_VALUE then
    exit;
  SetLength(Result, 32768);
  N := GetFinalPathNameByHandleW(H, PWideChar(Result), Length(Result), 0);
  if N >= DWORD(Length(Result)) then
    N := 0;
  SetLength(Result, N);
  CloseHandle(H);
end;

// By the real path of each. The numbers that tell files apart are no use
// here: under Wine two disks may have the same ones, and one mounted inside
// the other was left out as a loop
function SameFolder(const A, B: String): Boolean;

var
  X: UnicodeString;
begin
  X := Final(A);
  Result := (X <> '') and (X = Final(B));
end;

function FileKey(const Path: String): String;
begin
  Result := String(Final(Path));
  if Result = '' then
    Result := AnsiLowerCase(Path);
end;

{$ELSE}

function DirectoryExists(const Dir: String): Boolean;
begin
  Result := SysUtils.DirectoryExists(Dir);
end;

function ForceDirectories(const Dir: String): Boolean;
begin
  Result := SysUtils.ForceDirectories(Dir);
end;

function IsLink(const Dir: String): Boolean;
var
  St: Stat;
begin
  Result := (FpLStat(ExcludeTrailingPathDelimiter(Dir), St) = 0) and
    FpS_ISLNK(St.st_mode);
end;

function SameFolder(const A, B: String): Boolean;
var
  X, Y: Stat;
begin
  Result := (FpStat(A, X) = 0) and (FpStat(B, Y) = 0) and
    (X.st_dev = Y.st_dev) and (X.st_ino = Y.st_ino);
end;

function FileKey(const Path: String): String;
var
  St: Stat;
begin
  if FpStat(Path, St) = 0 then
    Result := IntToStr(St.st_dev) + ':' + IntToStr(St.st_ino)
  else
    Result := Path;
end;

{$ENDIF}

end.
