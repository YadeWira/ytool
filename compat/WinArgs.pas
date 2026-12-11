unit WinArgs;

// ParamStr and ParamCount that keep every character of a name on Windows.
//
// mORMot (SynCommons) sets the program's code page to UTF-8 when it starts,
// and FPC's file functions then take names as UTF-8: that is what lets
// ytool open and store any name (a .ytp of a folder keeps them in UTF-8, as
// on Linux). But FPC's own ParamStr comes from GetCommandLineA, read before
// that, in the ANSI code page (1252 on a Spanish or English Windows), and is
// then taken as UTF-8: "añ.bmp" (a, 241, ...) became "a?.bmp", and up to
// 0.9.9m no command could open a file or folder whose name has an accent or
// an ñ in it ("input not found: juego ?"). Names outside the ANSI code page
// (Japanese, Cyrillic on a Western Windows) were lost even before.
//
// These read GetCommandLineW instead and give UTF-8. The arguments are split
// exactly as FPC's setup_arguments (rtl/win/syswin.inc, 3.2.2) splits them:
// spaces outside quotes separate, a " toggles quoting, "" inside or outside
// quotes gives nothing, a backslash is an ordinary character. On other
// systems they are FPC's own (the arguments are already UTF-8 bytes there).
//
// A unit that calls ParamStr or ParamCount needs WinArgs in its uses (after
// System, which every unit has first): then these are the ones it calls.
//
// GetTempDir has the same fault: FPC reads TEMP with GetEnvironmentStringsA
// and takes it in the OEM code page, so "C:\Users\Sebastián\AppData\Local\
// Temp" came out as another folder. On Windows it is GetTempPathW here
// (SysUtils.OnGetTempDir), in UTF-8.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

function ParamCount: LongInt;
function ParamStr(Index: LongInt): String;

implementation

{$IFDEF MSWINDOWS}
uses
  Windows, SysUtils;

var
  Args: array of UTF8String;
  Ready: Boolean = False;

procedure Setup;
var
  Cmd, P, Start: PWideChar;
  Buf: array [0 .. 32767] of WideChar;
  N: DWORD;
  Quote: Boolean;
  W: UnicodeString;
  Count: Integer;
begin
  Count := 0;
  SetLength(Args, 1);
  N := GetModuleFileNameW(0, @Buf[0], Length(Buf));
  SetString(W, PWideChar(@Buf[0]), N);
  Args[0] := UTF8Encode(W);
  Cmd := GetCommandLineW;
  P := Cmd;
  if P <> nil then
    while P^ <> #0 do
    begin
      while (P^ <> #0) and (Ord(P^) <= 32) do
        Inc(P);
      if P^ = #0 then
        break;
      Quote := False;
      W := '';
      Start := P;
      while P^ <> #0 do
      begin
        if Ord(P^) <= 32 then
        begin
          if not Quote then
            break;
          W := W + P^;
        end
        else if P^ = '"' then
        begin
          if P[1] <> '"' then
            Quote := not Quote
          else
            Inc(P);
        end
        else
          W := W + P^;
        Inc(P);
      end;
      // the first one is the program: argv[0] is its module file name
      if Count > 0 then
      begin
        SetLength(Args, Count + 1);
        Args[Count] := UTF8Encode(W);
      end;
      Inc(Count);
      if Start = P then
        break;
    end;
  Ready := True;
end;

function ParamCount: LongInt;
begin
  if not Ready then
    Setup;
  Result := Length(Args) - 1;
end;

function ParamStr(Index: LongInt): String;
begin
  if not Ready then
    Setup;
  if (Index >= 0) and (Index < Length(Args)) then
    Result := Args[Index]
  else
    Result := '';
end;

function WinTempDir(Global: Boolean): String;
var
  Buf: array [0 .. 32767] of WideChar;
  N: DWORD;
  W: UnicodeString;
begin
  N := GetTempPathW(Length(Buf), @Buf[0]);
  if (N = 0) or (N >= DWORD(Length(Buf))) then
    exit('');
  SetString(W, PWideChar(@Buf[0]), N);
  Result := UTF8Encode(W);
end;

initialization

OnGetTempDir := @WinTempDir;

{$ELSE}

function ParamCount: LongInt;
begin
  Result := System.ParamCount;
end;

function ParamStr(Index: LongInt): String;
begin
  Result := System.ParamStr(Index);
end;

{$ENDIF}

end.
