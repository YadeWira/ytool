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
{$IFDEF MSWINDOWS}
function IsLink(const Dir: String): Boolean;
{ True if both are there and are one folder, by whatever links }
function SameFolder(const A, B: String): Boolean;
{$ENDIF}

implementation

uses
{$IFDEF MSWINDOWS}
  Windows,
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

function SameFolder(const A, B: String): Boolean;

  function Info(const Dir: String; out I: TByHandleFileInformation): Boolean;
  var
    H: THandle;
  begin
    H := CreateFileW(PWideChar(UnicodeString(Dir)), 0, FILE_SHARE_READ or
      FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS, 0);
    if H = INVALID_HANDLE_VALUE then
      exit(False);
    Result := GetFileInformationByHandle(H, I);
    CloseHandle(H);
  end;

var
  X, Y: TByHandleFileInformation;
begin
  Result := Info(A, X) and Info(B, Y) and
    (X.dwVolumeSerialNumber = Y.dwVolumeSerialNumber) and
    (X.nFileIndexHigh = Y.nFileIndexHigh) and
    (X.nFileIndexLow = Y.nFileIndexLow) and
    (X.nFileIndexHigh or X.nFileIndexLow <> 0) and   // 0: a disk without them
    // Wine: several disks have the serial number 0, and their roots the same
    // index. When in doubt they are two folders: the data is kept
    (Int64(X.ftCreationTime) = Int64(Y.ftCreationTime)) and
    (Int64(X.ftLastWriteTime) = Int64(Y.ftLastWriteTime));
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

{$ENDIF}

end.
