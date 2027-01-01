{ MIT License

  Copyright (c) 2016-2023 Razor12911

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE. }

program ytool;

{$APPTYPE CONSOLE}
{$R *.res}
{$WEAKLINKRTTI ON}
{$RTTI EXPLICIT METHODS([]) PROPERTIES([]) FIELDS([])}
{$POINTERMATH ON}

uses
{$IFDEF USECMEM}
  cmem, // -dUSECMEM: C's malloc, so valgrind sees heap errors (debugging only)
{$ENDIF}
{$IFDEF UNIX}
  cthreads, // pthread thread driver; must come first (TThread/TTask)
  BaseUnix,
{$ENDIF}
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  StdErrGuard in 'common\StdErrGuard.pas', // a closed stderr becomes the null device (FreeArc)
  SysUtils,
  MemLast in 'common\MemLast.pas', // "no memory" can always be said (0.9.9ak)
  DirUtils in 'compat\DirUtils.pas',
  WinArgs in 'compat\WinArgs.pas', // ParamStr keeps accents and ñ on Windows (0.9.9n)
  StrUtils,
  RTLConsts,
  Classes,
  Types,
  Math,
  IOUtils,
  SyncObjs,
  LibImport in 'common\LibImport.pas',
  Threading in 'common\Threading.pas',
  Cleanup in 'common\Cleanup.pas',
  Utils in 'common\Utils.pas',
  VolumeStream in 'common\VolumeStream.pas',
  WinLibcShim in 'contrib\WinLibcShim\WinLibcShim.pas',
  lz4lib in 'contrib\LZ4Delphi\lz4lib.pas',
  SynCommons in 'contrib\mORMot\SynCommons.pas',
  SynCrypto in 'contrib\mORMot\SynCrypto.pas',
  SynLZ in 'contrib\mORMot\SynLZ.pas',
  SynTable in 'contrib\mORMot\SynTable.pas',
  oobjects in 'contrib\ParseExpression\oobjects.pas',
  ParseClass in 'contrib\ParseExpression\ParseClass.pas',
  ParseExpr in 'contrib\ParseExpression\ParseExpr.pas',
  xxhashlib in 'contrib\XXHASH4Delphi\xxhashlib.pas',
  ZSTDLib in 'contrib\ZSTD4Delphi\ZSTDLib.pas',
  InitCode in 'InitCode.pas',
  BrunsliDLL in 'imports\BrunsliDLL.pas',
  FLACDLL in 'imports\FLACDLL.pas',
  FLZMA2DLL in 'imports\FLZMA2DLL.pas',
  LZ4DLL in 'imports\LZ4DLL.pas',
  LZODLL in 'imports\LZODLL.pas',
  OodleDLL in 'imports\OodleDLL.pas',
  PJADLL in 'imports\PJADLL.pas',
  WavPackDLL in 'imports\WavPackDLL.pas',
  PreflateDLL in 'imports\PreflateDLL.pas',
  ZLibDLL in 'imports\ZLibDLL.pas',
  ZSTDDLL in 'imports\ZSTDDLL.pas',
  LibDeflateDLL in 'imports\LibDeflateDLL.pas',
  LZlibDLL in 'imports\LZlibDLL.pas',
  SrepLibDLL in 'imports\SrepLibDLL.pas',
  lz4 in 'sources\lz4.pas',
  PrecompMain in 'precompressor\PrecompMain.pas',
  PrecompHelp in 'precompressor\PrecompHelp.pas',
  CliUI in 'common\CliUI.pas',
  PrecompUtils in 'precompressor\PrecompUtils.pas',
  PrecompCrypto in 'precompressor\PrecompCrypto.pas',
  PrecompZLib in 'precompressor\PrecompZLib.pas',
  PrecompLZ4 in 'precompressor\PrecompLZ4.pas',
  PrecompLZO in 'precompressor\PrecompLZO.pas',
  PrecompZSTD in 'precompressor\PrecompZSTD.pas',
  PrecompMedia in 'precompressor\PrecompMedia.pas',
  PrecompPOA in 'precompressor\PrecompPOA.pas',
  PrecompLZMA in 'precompressor\PrecompLZMA.pas',
  PrecompLZIP in 'precompressor\PrecompLZIP.pas',
  PrecompSurvey in 'precompressor\PrecompSurvey.pas',
  PrecompAnalyze in 'precompressor\PrecompAnalyze.pas',
  PrecompPluginTest in 'precompressor\PrecompPluginTest.pas',
  PrecompOodle in 'precompressor\PrecompOodle.pas',
  PrecompINI in 'precompressor\PrecompINI.pas',
  PrecompINIEx in 'precompressor\PrecompINIEx.pas',
  PrecompSearch in 'precompressor\PrecompSearch.pas',
  PrecompDLL in 'precompressor\PrecompDLL.pas',
  PrecompEXE in 'precompressor\PrecompEXE.pas',
  DbgMain in 'dbgenerator\DbgMain.pas',
  DbgUtils in 'dbgenerator\DbgUtils.pas',
  IOFind in 'io\IOFind.pas',
  IOErase in 'io\IOErase.pas',
  IOReplace in 'io\IOReplace.pas',
  IOExecute in 'io\IOExecute.pas',
  IODecode in 'io\IODecode.pas',
  IOCommon in 'io\IOCommon.pas',
  IOScan in 'io\IOScan.pas';

{$IFDEF MSWINDOWS}
// FPC: the {$SETPEFLAGS} evaluator does not resolve unit constants; we use the
// numeric value = LARGE_ADDRESS_AWARE($20) or RELOCS_STRIPPED($01) or DEBUG_STRIPPED($200).
{$SETPEFLAGS $221}
{$ENDIF}

const
  CommandPrecomp = 'precomp';
  CommandGenerate = 'generate';
  CommandFind = 'find';
  CommandErase = 'erase';
  CommandReplace = 'replace';
  CommandExtract = 'extract';
  CommandExecute = 'execute';
  CommandDecode = 'decode';
  CommandAnalyze = 'analyze';
  CommandPluginTest = 'plugin-test';
  CommandInfo = 'info';
  YTOOL_VERSION = '0.9.9au';

// 0.9.9d: a mistyped command ("analyce") printed the banner and exited 0
// with nothing done. Known commands match by prefix, as before.
function KnownCommand(const S: String): Boolean;
begin
  Result := S.StartsWith(CommandPrecomp, True) or
    S.StartsWith(CommandGenerate, True) or S.StartsWith(CommandFind, True) or
    S.StartsWith(CommandErase, True) or S.StartsWith(CommandReplace, True) or
    S.StartsWith(CommandExtract, True) or S.StartsWith(CommandExecute, True) or
    S.StartsWith(CommandDecode, True) or S.StartsWith(CommandAnalyze, True) or
    S.StartsWith(CommandPluginTest, True) or S.StartsWith(CommandInfo, True);
end;

function EditDistance(const A, B: String): Integer;
var
  D: array of array of Integer;
  I, J: Integer;
begin
  SetLength(D, Length(A) + 1, Length(B) + 1);
  for I := 0 to Length(A) do
    D[I, 0] := I;
  for J := 0 to Length(B) do
    D[0, J] := J;
  for I := 1 to Length(A) do
    for J := 1 to Length(B) do
      D[I, J] := Min(Min(D[I - 1, J] + 1, D[I, J - 1] + 1),
        D[I - 1, J - 1] + Ord(LowerCase(A[I]) <> LowerCase(B[J])));
  Result := D[Length(A), Length(B)];
end;

// 0.9.9e: options are read by prefix and an unknown one was ignored without a
// word ("decode -zzz", "analyze -q"). A warning, not an error: by the first
// letter after the dash, as the parser itself matches them.
procedure WarnUnknownOptions(const Opts: TArray<String>);
var
  Cmd, Known, O: String;
begin
  Cmd := ParamStr(1);
  if Cmd.StartsWith(CommandPrecomp, True) then
    Known := 'bcdeflmoprstTvxXz'
  else if Cmd.StartsWith(CommandDecode, True) then
    Known := 'bdemopstTvz'
  else if Cmd.StartsWith(CommandAnalyze, True) then
    Known := 'filmtv'
  else if Cmd.StartsWith(CommandPluginTest, True) then
    Known := 'mt'
  else if Cmd.StartsWith(CommandGenerate, True) then
    Known := 'cmt'
  else if Cmd.StartsWith(CommandExtract, True) or
    Cmd.StartsWith(CommandInfo, True) then
    Known := ''
  else
    Known := 'ct';
  for O in Opts do
    // -cancel:<name>: any command (CancelName)
    if not O.StartsWith('-cancel', False) and
      ((Length(O) < 2) or ((Pos(O[2], Known) = 0) and
      not (O.StartsWith('-chunk', True) and (Pos('c', Known) > 0))) or
      // analyze's only -i is -install: a slip there would drop the limit
      (O.StartsWith('-i', True) and Cmd.StartsWith(CommandAnalyze, True) and
      not O.StartsWith('-install', False))) then
      WriteLine('warning: ' + O + ' is not an option of ' + LowerCase(Cmd) +
        ': ignored');
end;

// the closest command within 2 edits, or ''
function ClosestCommand(const S: String): String;
const
  Names: array [0 .. 10] of String = (CommandPrecomp, CommandDecode,
    CommandAnalyze, CommandPluginTest, CommandGenerate, CommandFind, CommandErase, CommandReplace,
    CommandExtract, CommandExecute, CommandInfo);
var
  I, D, Best: Integer;
begin
  Result := '';
  Best := 3;
  for I := Low(Names) to High(Names) do
  begin
    D := EditDistance(S, Names[I]);
    if D < Best then
    begin
      Best := D;
      Result := Names[I];
    end;
  end;
end;

procedure ProgramInfo;
begin
  // which of the two: both programs are called ytool (0.9.9am)
  WriteLine(UIBold('ytool ' + YTOOL_VERSION) +
    {$IFDEF CPU64}' (64-bit)'{$ELSE}' (32-bit)'{$ENDIF} +
    ' - open-source recreation of xtool, by YadeWira');
  WriteLine('');
end;

procedure ListCommands;

  procedure Cmd(const Name, Text: string);
  begin
    WriteLine('  ' + UIPad(UICyan(Name), 10) + ' ' + Text);
  end;

begin
  WriteLine('Usage: ytool <command> [options] <files>');
  HelpSection('Commands');
  Cmd(CommandPrecomp, 'find compressed streams and unpack them into a .ytp file');
  Cmd(CommandDecode, 'rebuild the original from a .ytp file, byte for byte');
  Cmd(CommandInfo, 'say what a .ytp holds: its size once unpacked, its name');
  Cmd(CommandAnalyze, 'try each codec on a file and recommend a -m combination');
  Cmd(CommandPluginTest, 'check that a plugin gives a sample back byte for byte');
  Cmd(CommandGenerate, 'build a database of known streams, a codec for precomp');
  Cmd(CommandFind, 'find where some files sit inside a bigger one');
  Cmd(CommandExtract, 'copy out the files a map from find points to');
  Cmd(CommandErase, 'blank out those files inside the bigger one');
  Cmd(CommandReplace, 'swap those files for new versions');
  Cmd(CommandExecute, 'run a program on chunks of a file, in parallel');
  HelpSection('Examples');
  WriteLine('  ytool precomp -mzlib+zstd+pja game.pak game.ytp');
  WriteLine('  ytool decode game.ytp game.pak');
  WriteLine('');
  WriteLine('''ytool help <command>'' or ''ytool <command> -h'' shows its options;');
  WriteLine('''ytool --version'' prints the version.');
  WriteLine('');
  WriteLine('Ctrl+C stops a run cleanly: the programs it started stop, and its');
  WriteLine('temporary files and the unfinished output are deleted (exit code 130).');
  WriteLine('Temporary files (ytool_<pid>_*) go next to the output; the ones a');
  WriteLine('killed run left are deleted by the next run.');
  WriteLine('');
  WriteLine('-nocolor, with any command, prints no colours (so does NO_COLOR=1);');
  WriteLine('before Windows 10 there are none.');
  WriteLine('');
end;

function IsHelpFlag(const S: string): Boolean;
begin
  Result := (S = '-h') or (S = '--help') or (S = '-help') or (S = '/?');
end;

// Help of one command, matched by prefix like the commands themselves.
// False when Name is no command.
function CommandHelp(const Name: string): Boolean;
begin
  Result := True;
  if Name.StartsWith(CommandPrecomp, True) then
    PrecompMain.PrintHelp
  else if Name.StartsWith(CommandDecode, True) then
    PrecompHelp.DecodePrintHelp
  else if Name.StartsWith(CommandInfo, True) then
    PrecompHelp.InfoPrintHelp
  else if Name.StartsWith(CommandAnalyze, True) then
    PrecompAnalyze.PrintHelp
  else if Name.StartsWith(CommandPluginTest, True) then
    PrecompPluginTest.PrintHelp
  else if Name.StartsWith(CommandGenerate, True) then
    DbgMain.PrintHelp
  else if Name.StartsWith(CommandFind, True) then
    IOFind.PrintHelp
  else if Name.StartsWith(CommandErase, True) then
    IOErase.PrintHelp
  else if Name.StartsWith(CommandReplace, True) then
    IOReplace.PrintHelp
  else if Name.StartsWith(CommandExtract, True) then
    IODecode.PrintHelpExtract
  else if Name.StartsWith(CommandExecute, True) then
    IOExecute.PrintHelp
  else
    Result := False;
end;

// A precomp or decode that failed leaves no output behind: a half-written
// .ytp (or restored file) looks like a result to whoever does not check the
// exit code. Only a file it created: never stdout ("-") or a directory.
procedure DropOutput(const Path: string);
begin
  if (Path <> '') and (Path <> '-') and not DirectoryExists(Path) then
    DropOutputFile(Path);
end;

// 0.9.9k: precomp's output file goes in Cleanup's list (a cancel or an error
// deletes it); its handle too, for Windows to let a cancel delete it
procedure RegisterOutput(Output: TStream; const Path: string);
var
  F: TStream;
begin
  if not (Output is TBufferedStream) then
    exit;
  F := TBufferedStream(Output).Instance;
  if F is TFileStream then
  begin
    CleanupAddOutput(ExpandFileName(Path));
    CleanupSetHandle(ExpandFileName(Path), TFileStream(F).Handle);
  end;
end;

// about to be closed: a cancel must not close that handle number again
procedure OutputClosing(Output: TStream; const Path: string);
begin
  if (Output is TBufferedStream) and
    (TBufferedStream(Output).Instance is TFileStream) then
    CleanupSetHandle(ExpandFileName(Path), 0);
end;

// 0.9.9au: "YTP2" to "YTP9", the marks of ytool 2 and later
procedure CheckNewer(Magic: Integer);
begin
  if ((Magic and $FFFFFF) = $505459) and
    (((Magic shr 24) and $FF) in [Ord('2')..Ord('9')]) then
    raise Exception.Create('made by a newer ytool: this file needs ytool 2.x');
end;

// decode's output, opened at its first byte: by then the .ytp's header has
// said whether it holds a folder (PrecompMain.DecFolder) or a file and its
// name (DecName), which decides what Path means:
// - a folder .ytp: Path is the folder to rebuild it in, made if missing;
// - a file .ytp and Path an existing folder: the file goes in it, under the
//   name it had (0.9.9i). One that carries no name is from stdin, or a folder
//   of an earlier ytool: it is taken as a folder .ytp, as before, and what is
//   in it has to be one (0.9.9au: it wrote no file and ended with 0);
// - otherwise Path is the file to write.
// An error before the first byte leaves Path as it was.
type
  TDeferredOutput = class(TStream)
  private
    FPath, FFile: string;
    FReal: TStream;
    FGuess: Boolean;
    function Real: TStream;
    procedure NoName(const Msg: string);
  public
    // all was written (an empty input too: its output is made here)
    procedure Finish;
    constructor Create(const APath: string);
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

var
  // what decode wrote: the file or folder TDeferredOutput opened
  DecodeMade: string = '';
  // what it reads, which is not written over
  DecodeFrom: string = '';

constructor TDeferredOutput.Create(const APath: string);
begin
  inherited Create;
  FPath := APath;
end;

function TDeferredOutput.Real: TStream;
begin
  if FReal = nil then
  begin
    if PrecompMain.DecFolder then
    begin
      if FileExists(FPath) and not DirectoryExists(FPath) then
        raise Exception.CreateFmt('this .ytp holds a folder: give a folder as ' +
          'the output (%s is a file)', [FPath]);
      // 0.9.9k: a folder this decode makes goes with a cancel (when empty);
      // 0.9.9ah: and so do the folders above it that were not there
      if not DirectoryExists(FPath) and not CleanupForceDirs(FPath) then
        raise EFCreateError.CreateFmt('cannot make the folder %s', [FPath]);
      FReal := TDirOutputStream.Create(FPath);
      DecodeMade := FPath;
    end
    else if DirectoryExists(FPath) and (PrecompMain.DecName <> '') then
    begin
      DecodeMade := IncludeTrailingPathDelimiter(FPath) + PrecompMain.DecName;
      RefuseOwnOutput([DecodeFrom], DecodeMade);
      FReal := CreateOutputFile(DecodeMade);
    end
    else if DirectoryExists(FPath) then
    begin
      // it says its size, and not that it is a folder: a file (0.9.9ag on)
      if PrecompMain.DecSize >= 0 then
        NoName('');
      FGuess := True;
      FReal := TDirOutputStream.Create(FPath);
      DecodeMade := FPath;
    end
    else
    begin
      RefuseOwnOutput([DecodeFrom], FPath);
      FReal := CreateOutputFile(FPath);
      DecodeMade := FPath;
    end;
    if FReal is TFileStream then
    begin
      FFile := ExpandFileName(DecodeMade);
      CleanupAddOutput(FFile);
      CleanupSetHandle(FFile, TFileStream(FReal).Handle);
    end;
  end;
  Result := FReal;
end;

// Msg: an error of TDirOutputStream. One of the data ("folder data: ...") says
// that it is not a folder's, and goes along: it may be one of an earlier ytool,
// damaged or with a name refused. Any other (a full disk) is told as it is
procedure TDeferredOutput.NoName(const Msg: string);
begin
  if (Msg = '') or Msg.StartsWith('folder data:') then
    raise Exception.Create(Format('this .ytp does not carry a file name (was it ' +
      'made from the standard input?): give a file name as the output, not the ' +
      'folder %s', [FPath]) + IfThen(Msg <> '', ' (' + Msg + ')', ''));
end;

procedure TDeferredOutput.Finish;
begin
  if not (Real is TDirOutputStream) then
    exit;
  try
    TDirOutputStream(FReal).Finish;
  except
    on E: EWriteError do
    begin
      if FGuess then
        NoName(E.Message);
      raise;
    end;
  end;
  if FGuess and (TDirOutputStream(FReal).Entries = 0) then
    NoName('');
end;

destructor TDeferredOutput.Destroy;
begin
  if FFile <> '' then
    CleanupSetHandle(FFile, 0);
  FReal.Free;
  inherited Destroy;
end;

function TDeferredOutput.Read(var Buffer; Count: LongInt): LongInt;
begin
  raise EReadError.Create('decode output is write only');
end;

function TDeferredOutput.Write(const Buffer; Count: LongInt): LongInt;
begin
  // (Discard leaves an empty buffer to write)
  if Count <= 0 then
    exit(0);
  try
    Result := Real.Write(Buffer, Count);
  except
    on E: EWriteError do
    begin
      if FGuess then
        NoName(E.Message);
      raise;
    end;
  end;
end;

// what the dedup program said of its failure in a decode, '' if it did not fail
function DedupError: string;
begin
  Result := PrecompMain.SrepMessage(PrecompMain.SrepDecodeErr);
  if not (Result.StartsWith('ERROR!') or Result.StartsWith('OSREP:')) then
    Result := '';
end;

// 0.9.9au: an incomplete .ytp said only "Stream read error". Raised again with
// the file's name when that is all the error says and nothing is left to read.
// A dedup program (srep, OSREP) reads the .ytp itself: what it says is the cause.
// To be called in an except block.
procedure CheckCutShort(Input: TStream; const Name: string; E: Exception);
var
  B: Byte;
  Left: Boolean;
begin
  if not ((E is EReadError) and (E.Message = SReadError)) and
    (E.Message <> SMapCut) then
    exit;
  if DedupError <> '' then
    raise EReadError.CreateFmt('%s cannot be restored: is it incomplete or ' +
      'damaged? (%s)', [Name, DedupError]);
  Left := False;
  try
    Left := Input.Read(B, 1) > 0;
  except
  end;
  if Left then
    raise EReadError.CreateFmt('%s is damaged (%s)', [Name, E.Message]);
  if Input.Size = 0 then
    raise EReadError.CreateFmt('%s is empty', [Name]);
  raise EReadError.CreateFmt('%s ends too early: it is incomplete or damaged ' +
    '(an unfinished download, or its last part missing?)', [Name]);
end;

function ShownInput(const Name: string): string;
begin
  if (Name = '') or (Name = '-') then
    Result := 'the standard input'
  else
    Result := Name;
end;

// The size precomp wrote in the .ytp, when the input turned out to have another
// (0.9.9au: decode compares it). False: the output cannot go back (a pipe,
// -chunk).
function CorrectSize(Output: TStream; Size: Int64): Boolean;
var
  F: TStream;
begin
  Result := False;
  if (PrecompMain.SizePos < 0) or not (Output is TBufferedStream) then
    exit;
  F := TBufferedStream(Output).Instance;
  // (no output at all: nothing to correct)
  if F is TNullStream then
    exit(True);
  if not (F is TFileStream) then
    exit;
  TBufferedStream(Output).Flush;
  if F.Seek(PrecompMain.SizePos, soBeginning) <> PrecompMain.SizePos then
    exit;
  F.WriteBuffer(Size, Size.Size);
  F.Seek(0, soEnd);
  Result := True;
end;

function TDeferredOutput.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  if FReal = nil then
    Result := 0
  else
    Result := FReal.Seek(Offset, Origin);
end;

function IsPlainFile(H: THandle): Boolean;
{$IFDEF UNIX}
var
  St: BaseUnix.stat;
  B: Byte;
begin
  // a file of /proc or /sys says it is one, with a size (0, 4096) that is not
  // its own: the last byte has to be there, and none after it
  Result := (FpFStat(H, St) = 0) and FpS_ISREG(St.st_mode) and
    ((St.st_size = 0) or (FpPRead(H, @B, 1, St.st_size - 1) = 1)) and
    (FpPRead(H, @B, 1, St.st_size) = 0);
{$ELSE}
begin
  Result := GetFileType(H) = FILE_TYPE_DISK;
{$ENDIF}
end;

// Size of the input file and the stream to read its position from, for the
// progress line. Nothing for stdin or a URL; for a folder, its total.
procedure SetProgressInput(Stream: TStream);
begin
  PrecompMain.UIInputTotal := 0;
  PrecompMain.UIInputKnown := False;
  PrecompMain.UIInputStream := nil;
  if (Stream is TBufferedStream) and
    (TBufferedStream(Stream).Instance is TDirInputStream) then
  begin
    PrecompMain.UIInputTotal := TDirInputStream(TBufferedStream(Stream).Instance)
      .TotalSize;
    PrecompMain.UIInputKnown := True;
  end
  else if (Stream is TBufferedStream) and
    (TBufferedStream(Stream).Instance is TVolumeReader) then
  begin
    PrecompMain.UIInputStream := TBufferedStream(Stream).Instance;
    PrecompMain.UIInputTotal := PrecompMain.UIInputStream.Size;
    PrecompMain.UIInputKnown := True;
  end
  else if (Stream is TBufferedStream) and
    (TBufferedStream(Stream).Instance is TFileStream) then
  begin
    PrecompMain.UIInputStream := TBufferedStream(Stream).Instance;
    try
      PrecompMain.UIInputTotal := PrecompMain.UIInputStream.Size;
      // not a FIFO, a device or a /proc file, whose size says nothing
      PrecompMain.UIInputKnown := IsPlainFile(TFileStream(
        PrecompMain.UIInputStream).Handle);
    except
      PrecompMain.UIInputTotal := 0;
    end;
  end;
end;

// -cancel:<name> among the options (0.9.9ag, Windows): setting the event
// Local\ytool-cancel-<name> stops the run as Ctrl+C does. '' without it.
// (the options, not every argument: decode's can be a program's own)
function CancelName(const Opts: TArray<String>): String;
const
  Opt = '-cancel';
var
  O: String;
begin
  Result := '';
  for O in Opts do
    if O.StartsWith(Opt, False) then
    begin
      Result := Copy(O, Length(Opt) + 2, MaxInt);
      if (Copy(O, Length(Opt) + 1, 1) <> ':') or (Result = '') or
        (Length(Result) > 200) or (Pos('\', Result) > 0) then
        raise Exception.CreateFmt('%s: a name of your own, as in ' +
          '-cancel:mysetup (no "\", 200 characters at most)', [O]);
{$IFNDEF MSWINDOWS}
      WriteLine('note: -cancel is for Windows; here, SIGTERM stops ytool');
{$ENDIF}
    end;
end;

// -chunk<size> among the options: the size of each part of the output (0.9.9g,
// common/VolumeStream.pas); 0 without it
function ChunkSize(const Opts: TArray<String>): Int64;
var
  O, S: String;
begin
  Result := 0;
  for O in Opts do
    if O.StartsWith('-chunk', True) then
    begin
      S := O.Substring(6);
      try
        Result := ConvertToBytes(S);
      except
        Result := 0;
      end;
      if (S = '') or (Result < 1) then
        raise Exception.CreateFmt('%s: the size of each part, as in -chunk700mb, ' +
          '-chunk4gb or -chunk1g', [O]);
    end;
end;

function GetInStream(Input: string): TStream;
var
  Base: String;
begin
  // the parts -chunk wrote: "x.ytp.001", or "x.ytp" when only its parts exist
  Base := VolumeBase(Input);
  if (Input <> '-') and (Input <> '') and (Base <> '') then
    Result := TVolumeReader.Create(Base)
  else if (Input = '-') or (Input = '') then
    Result := TInputHandle.Create({$IFDEF MSWINDOWS}GetStdHandle(STD_INPUT_HANDLE){$ELSE}StdInputHandle{$ENDIF})
  else if Pos('://', Input) > 0 then
    Result := TDownloadStream.Create(Input)
  else if FileExists(Input) then
    Result := TInputFile.Create(Input, fmShareDenyNone)
  else if DirectoryExists(Input) or (Pos('*', Input) > 0) or
    (Pos('?', Input) > 0) then
    Result := TDirInputStream.Create(Input)
  else
    // 0.9.9e: a missing file was opened as an empty folder listing
    raise EFOpenError.CreateFmt('input not found: %s', [Input]);
end;

type
  THelpProc = procedure;

// 0.9.9g: a command without its files showed its help and exited 0, so a
// script could not tell a wrong call from a good one. The help is still
// shown; the exit code is 1. (ytool, -h and help still exit 0.)
// 0.9.9p: find, erase and replace did nothing and ended with exit 0 when a
// file or folder they read was not there (testillo)
procedure NeedPaths(const What: String; const Paths: array of String);
var
  I: Integer;
begin
  for I := Low(Paths) to High(Paths) do
    if (Pos('*', Paths[I]) = 0) and (Pos('?', Paths[I]) = 0) and
      not FileExists(Paths[I]) and not DirectoryExists(Paths[I]) then
      raise Exception.CreateFmt('%s: %s not found', [What, Paths[I]]);
end;

// 0.9.9au: the first 4 bytes of a file, 0 when it has not that many
function ReadMagic(Input: TStream): Integer;
var
  N, R: Integer;
begin
  Result := 0;
  N := 0;
  while N < Result.Size do
  begin
    R := Input.Read((PByte(@Result) + N)^, Result.Size - N);
    if R <= 0 then
      exit(0);
    Inc(N, R);
  end;
end;

procedure MissingFiles(Help: THelpProc);
begin
  Help;
  ExitCode := 1;
end;

function GetOutStream(Output: string): TStream;
const
  RoomSize = 4194034; // BufferSize, below
var
  Room: Pointer;
begin
  // 0.9.9ak: the memory of its buffer first (the heap keeps it for the caller).
  // Without it, the file was already emptied when that failed
  GetMem(Room, RoomSize);
  FreeMem(Room);
  if (Output = '') then
  begin
    // 0.9.9e: said nothing; "precomp in" looked like it had written something
    WriteLine('note: no output file given: the result is discarded (a test ' +
      'run; "-" writes to stdout)');
    Result := TNullStream.Create;
  end
  else if DirectoryExists(Output) then
    Result := TDirOutputStream.Create(Output)
  else if (Output = '-') then
    Result := THandleStream.Create({$IFDEF MSWINDOWS}GetStdHandle(STD_OUTPUT_HANDLE){$ELSE}StdOutputHandle{$ENDIF})
  else
    Result := CreateOutputFile(Output);
end;

// 0.9.9af: precomp and execute ended with 0 and wrote nothing
procedure RefuseFolder(const Output: string);
begin
  if (Output <> '') and DirectoryExists(Output) then
    raise Exception.CreateFmt('%s is a folder: give a file name as the output',
      [Output]);
end;

{$IFDEF MSWINDOWS}
function CheckInstance(const InstanceName: string): boolean;
var
  Sem: THandle;
begin
  Result := False;
  Sem := CreateSemaphore(nil, 0, 1, PChar(InstanceName));
  if ((Sem <> 0) and (GetLastError = ERROR_ALREADY_EXISTS)) then
  begin
    CloseHandle(Sem);
    exit(True);
  end;
end;
{$ENDIF}

const
  BufferSize = 4194034;

// decode's output. Deferred: a file or folder name, opened at the first byte,
// as the .ytp's header says; nil for stdout or none
function DecodeOutput(const Path: string; out Deferred: TDeferredOutput): TStream;
begin
  Deferred := nil;
  if (Path = '') or (Path = '-') then
    exit(TBufferedStream.Create(GetOutStream(Path), False, BufferSize));
  Deferred := TDeferredOutput.Create(Path);
  Result := TBufferedStream.Create(Deferred, False, BufferSize);
end;

// -chunk over its own input, before anything is opened (a folder's files:
// RefuseOwnParts once they are listed)
procedure CheckChunkInput(const Input, Output: string);
var
  Base, Part: string;
begin
  Base := VolumeBase(Input);
  if (Input = '') or (Input = '-') or (Base = '') then
    RefuseOwnParts([Input], Output)
  else
  begin
    Part := NextVolume(Base, 1);
    while Part <> '' do
    begin
      RefuseOwnParts([Part], Output);
      Part := NextVolume(Base, StrToInt(Copy(ExtractFileExt(Part), 2, 3)) + 1);
    end;
  end;
end;

var
  I, J: Integer;
  ParamArg: array [0 .. 1] of TArray<String>;
  StrArray: TArray<String>;
  IsParam: boolean;
  T: String;
  Input, Output: TStream;
  Deferred: TDeferredOutput;
  Chunk: Int64 = 0;
  Parts: Integer = 0;
  OldParts: Integer = 0;
  Got: Int64 = 0;
  PrecompEnc: PrecompMain.TEncodeOptions;
  PrecompDec: PrecompMain.TDecodeOptions;
  GenerateEnc: DbgMain.TEncodeOptions;
  FindEnc: IOFind.TEncodeOptions;
  EraseEnc: IOErase.TEncodeOptions;
  ReplaceEnc: IOReplace.TEncodeOptions;
  ExecuteEnc: IOExecute.TEncodeOptions;
  ExecuteDec: IOExecute.TDecodeOptions;
  IODec: IODecode.TDecodeOptions;
  IOExt: IODecode.TExtractOptions;

function ParamArgSafe(I, J: Integer): String;
begin
  Result := '';
  if InRange(I, 0, Pred(Length(ParamArg))) then
    if InRange(J, 0, Pred(Length(ParamArg[I]))) then
      Result := ParamArg[I, J];
end;

function PrecompEncodePatch2(Instance: Integer; OldBuff: Pointer;
  OldSize: Integer; NewBuff: Pointer; NewSize: Integer;
  Output: _PrecompOutput): Integer;

  function highbit64(V: UInt64): Cardinal;
  var
    Count: Cardinal;
  begin
    Count := 0;
    Assert(V <> 0);
    V := V shr 1;
    while V <> 0 do
    begin
      V := V shr 1;
      Inc(Count);
    end;
    Result := Count;
  end;

var
  Buffer: Pointer;
  BufferSize: Integer;
  Ctx: ZSTD_CCtx;
  Inp: ZSTDLib.ZSTD_inBuffer;
  Oup: ZSTDLib.ZSTD_outBuffer;
  Res: NativeInt;

  procedure DoWrite;
  begin
    Output(Instance, Buffer, Oup.Pos);
    Inc(Result, Oup.Pos);
    Oup.dst := Buffer;
    Oup.Size := BufferSize;
    Oup.Pos := 0;
  end;

begin
  Result := 0;
  BufferSize := ZSTDLib.ZSTD_CStreamOutSize;
  GetMem(Buffer, BufferSize);
  Ctx := ZSTDLib.ZSTD_createCCtx;
  try
    Oup.dst := Buffer;
    Oup.Size := BufferSize;
    Oup.Pos := 0;
    Inp.src := OldBuff;
    Inp.Size := OldSize;
    Inp.Pos := 0;
    ZSTDLib.ZSTD_initCStream(Ctx, 1);
    ZSTDLib.ZSTD_CCtx_setParameter(Ctx,
      ZSTDLib.ZSTD_cParameter.ZSTD_c_windowLog, highbit64(NewSize) + 1);
    ZSTDLib.ZSTD_CCtx_setParameter(Ctx,
      ZSTDLib.ZSTD_cParameter.ZSTD_c_enableLongDistanceMatching, 1);
    ZSTDLib.ZSTD_CCtx_refPrefix(Ctx, NewBuff, NewSize);
    while Inp.Pos < Inp.Size do
    begin
      Res := ZSTDLib.ZSTD_compressStream(Ctx, Oup, Inp);
      if Res < 0 then
        exit(0)
      else if Res > 0 then
        DoWrite
      else
        break;
    end;
    ZSTDLib.ZSTD_flushStream(Ctx, Oup);
    DoWrite;
    ZSTDLib.ZSTD_endStream(Ctx, Oup);
    DoWrite;
  finally
    ZSTDLib.ZSTD_freeCCtx(Ctx);
  end;
end;

function PrecompDecodePatch2(Instance: Integer; PatchBuff: Pointer;
  PatchSize: Integer; OldBuff: Pointer; OldSize: Integer;
  Output: _PrecompOutput): Integer;

  function highbit64(V: UInt64): Cardinal;
  var
    Count: Cardinal;
  begin
    Count := 0;
    Assert(V <> 0);
    V := V shr 1;
    while V <> 0 do
    begin
      V := V shr 1;
      Inc(Count);
    end;
    Result := Count;
  end;

var
  Buffer: Pointer;
  BufferSize: Integer;
  Ctx: ZSTD_DCtx;
  Inp: ZSTDLib.ZSTD_inBuffer;
  Oup: ZSTDLib.ZSTD_outBuffer;
  Res: NativeInt;

  procedure DoWrite;
  begin
    Output(Instance, Buffer, Oup.Pos);
    Inc(Result, Oup.Pos);
    Oup.dst := Buffer;
    Oup.Size := BufferSize;
    Oup.Pos := 0;
  end;

begin
  Result := 0;
  BufferSize := ZSTDLib.ZSTD_DStreamOutSize;
  GetMem(Buffer, BufferSize);
  Ctx := ZSTDLib.ZSTD_createDCtx;
  try
    Oup.dst := Buffer;
    Oup.Size := BufferSize;
    Oup.Pos := 0;
    Inp.src := PatchBuff;
    Inp.Size := PatchSize;
    Inp.Pos := 0;
    ZSTDLib.ZSTD_initDStream(Ctx);
    ZSTDLib.ZSTD_DCtx_setParameter(Ctx,
      ZSTDLib.ZSTD_dParameter.ZSTD_d_windowLogMax, highbit64(OldSize) + 1);
    ZSTDLib.ZSTD_DCtx_refPrefix(Ctx, OldBuff, OldSize);
    while Inp.Pos < Inp.Size do
    begin
      Res := ZSTDLib.ZSTD_decompressStream(Ctx, Oup, Inp);
      if Res < 0 then
        exit(0)
      else if Res > 0 then
        DoWrite
      else
        break;
    end;
  finally
    ZSTDLib.ZSTD_freeDCtx(Ctx);
  end;
end;

var
  MS1, MS2, MS3, MS4: TMemoryStream;

procedure ExecOutput1(Instance: Integer; const Buffer: Pointer;
  Size: Integer)cdecl;
begin
  MS3.WriteBuffer(Buffer^, Size);
end;

procedure ExecOutput2(Instance: Integer; const Buffer: Pointer;
  Size: Integer)cdecl;
begin
  MS4.WriteBuffer(Buffer^, Size);
end;

begin
  { try
    MS1 := TMemoryStream.Create;
    MS2 := TMemoryStream.Create;
    MS3 := TMemoryStream.Create;
    MS4 := TMemoryStream.Create;
    MS1.LoadFromFile('UI.sb');
    MS2.LoadFromFile('UI.sb.out');
    MS4.Size := MS1.Size;
    MS3.Size := PrecompEncodePatch2(0, MS1.Memory, MS1.Size, MS2.Memory,
    MS2.Size, ExecOutput1);
    MS3.SaveToFile('UI.sb.diff');
    MS4.Size := PrecompDecodePatch2(0, MS3.Memory, MS3.Size, MS2.Memory,
    MS2.Size, ExecOutput2);
    MS4.SaveToFile('UI.sb.res');
    except
    on E: Exception do
    ShowMessage(E.Message);
    end;
    ShowMessage('');
    exit; }
  FormatSettings := DefaultFormatSettings;
  FormatSettings.DecimalSeparator := '.';
  FormatSettings.ThousandSeparator := ',';
  if (ParamCount = 1) and MatchStr(ParamStr(1), ['--version', '-version',
    '-V', '-v', 'version'])
  then
  begin
    // Deliberately System.Output (stdout), not WriteLine (stderr, by design --
    // see WriteLine's own comment): unlike every other status message, a
    // version flag's whole point is to be captured by scripts/tooling, e.g.
    // `x=$(ytool --version)`, which expects stdout by convention.
    WriteLn(System.Output, YTOOL_VERSION);
    exit;
  end;
  ProgramInfo;
  try
    if (ParamCount = 0) or (IsHelpFlag(ParamStr(1)) and (ParamCount = 1)) then
    begin
      ListCommands;
      exit;
    end;
    // ytool help <command>, ytool -h <command>, ytool <command> -h
    if SameText(ParamStr(1), 'help') or IsHelpFlag(ParamStr(1)) then
    begin
      if (ParamCount < 2) or not CommandHelp(ParamStr(2)) then
      begin
        if ParamCount >= 2 then
          WriteLine(UIRed('Unknown command: ') + ParamStr(2) + sLineBreak);
        ListCommands;
      end;
      exit;
    end;
    for I := 2 to ParamCount do
      if IsHelpFlag(ParamStr(I)) and CommandHelp(ParamStr(1)) then
        exit;
    if not KnownCommand(ParamStr(1)) then
    begin
      T := ClosestCommand(ParamStr(1));
      if T <> '' then
        T := ' (did you mean ' + T + '?)';
      WriteLine(UIRed('Unknown command: ') + ParamStr(1) + T + sLineBreak);
      ListCommands;
      ExitCode := 1;
      exit;
    end;
    // -zsp:ma:list, with files or without: the list and nothing else (without
    // files precomp waited for stdin; 0.9.9ab)
    if ParamStr(1).StartsWith(CommandPrecomp, True) then
      for I := 2 to ParamCount do
        if ParamStr(I).StartsWith('-zsp', True) and
          ParamStr(I).EndsWith(':ma:list', True) then
        begin
          PrecompMain.PrintZspAlgorithms;
          exit;
        end;
    IsParam := True;
    for I := 2 to ParamCount do
    begin
      // 0.9.9e: an option starts with '-'. A file name that did not exist
      // ("nofile.bin") was taken for an option: precomp read stdin and wrote
      // nothing with exit 0, decode said "Stream read error".
      // options after the file names were taken for file names and ignored
      // ("precomp in out -mzlib" found nothing). Anywhere now, except for
      // decode and execute, whose trailing arguments can be a program's own
      // command line.
      // "-r zstd": the value goes attached ("-rzstd"); detached it was
      // dropped without a word (0.9.9e: say so instead of guessing)
      // (not in execute's program command line: "gzip -c {stdin} {stdout}",
      // the help's own example, stopped here; 0.9.9ab)
      if (I > 2) and (IsParam or not (ParamStr(1).StartsWith(CommandDecode, True)
        or ParamStr(1).StartsWith(CommandExecute, True))) and
        not ParamStr(I).StartsWith('-') and
        MatchStr(ParamStr(I - 1), ['-m', '-c', '-t', '-T', '-d', '-l', '-p',
        '-x', '-X', '-e', '-r']) and (FileExists(ParamStr(I)) = False) and
        (DirectoryExists(ParamStr(I)) = False) and
        (Pos('*', ParamStr(I)) = 0) and (Pos('://', ParamStr(I)) = 0) then
        raise Exception.CreateFmt('%s takes its value attached: %s%s',
          [ParamStr(I - 1), ParamStr(I - 1), ParamStr(I)]);
      if ((IsParam = True) or not (ParamStr(1).StartsWith(CommandDecode, True)
        or ParamStr(1).StartsWith(CommandExecute, True))) and
        ParamStr(I).StartsWith('-') and
        (FileExists(ParamStr(I)) = False) and
        (DirectoryExists(ParamStr(I)) = False) and (Pos('://', ParamStr(I)) = 0)
        and (Pos('*', ParamStr(I)) = 0) and (ParamStr(I) <> '-') then
        J := 0
      else
      begin
        J := 1;
        IsParam := False;
      end;
      Insert(ParamStr(I), ParamArg[J], Length(ParamArg[J]));
    end;
    // 0.9.9k: Ctrl+C, SIGTERM, the GUI's Cancel: a clean stop (Cleanup)
    CleanupInstall(CancelName(ParamArg[0]));
    WarnUnknownOptions(ParamArg[0]);
    if ParamStr(1).StartsWith(CommandPrecomp, True) then
      if (Length(ParamArg[0]) = 0) and (Length(ParamArg[1]) = 0) then
        MissingFiles(PrecompMain.PrintHelp)
      else
      begin
        // 0.9.9i: a third name was ignored. An unquoted pattern the shell
        // expands (precomp Folder/*.txt out.ytp) gave precomp the first file
        // as input and the second as output, which it overwrote.
        if Length(ParamArg[1]) > 2 then
          raise Exception.CreateFmt('precomp takes one input and one output, ' +
            'not %d names (%s ...). For several files give their folder, or a ' +
            'pattern in quotes so the shell does not expand it: "Folder/*.txt"',
            [Length(ParamArg[1]), ParamArg[1, 2]]);
        if (ParamArgSafe(1, 1) <> '') and (ParamArgSafe(1, 1) <> '-') then
          DirInputExclude := ParamArgSafe(1, 1);
        Chunk := ChunkSize(ParamArg[0]);
        if (Chunk > 0) and not MatchStr('-scan', ParamArg[0]) then
          CheckChunkInput(ParamArgSafe(1, 0), ParamArgSafe(1, 1));
        // 0.9.9k: this run's temporary files go next to the output, and the
        // ones a stopped run left there (or here) go
        CleanupSetTempDir(ParamArgSafe(1, 1));
        CleanupPurgeStale([CleanupTempDir, GetCurrentDir, GetTempDir]);
        Input := TBufferedStream.Create(GetInStream(ParamArgSafe(1, 0)), True,
          BufferSize);
        SetProgressInput(Input);
        PrecompMain.InputIsFolder := TBufferedStream(Input).Instance is
          TDirInputStream;
        if PrecompMain.InputIsFolder then
          PrecompMain.InputFiles :=
            TDirInputStream(TBufferedStream(Input).Instance).FileCount;
        if TBufferedStream(Input).Instance is TFileStream then
          PrecompMain.InputName := ParamArgSafe(1, 0);
        // 0.9.9g: options are read before the output is opened. A bad one
        // (-tabc) used to fail after it, and the error path deleted the
        // output: an existing file given as output was lost.
        PrecompMain.Parse(ParamArg[0], PrecompEnc);
        // -scan (detect-only, no output) is checked here, raw, before
        // GetOutStream: that call's fmCreate truncates whatever real path
        // the caller passed immediately on open, before Encode ever runs --
        // opening a real file at all (even one that ends up unwritten)
        // would already have destroyed its previous contents.
        if MatchStr('-scan', ParamArg[0]) then
          Output := TBufferedStream.Create(TNullStream.Create, False,
            BufferSize)
        else if Chunk > 0 then
        begin
          // -chunk: the output in parts, "<output>.001"...
          if (ParamArgSafe(1, 1) = '') or (ParamArgSafe(1, 1) = '-') or
            DirectoryExists(ParamArgSafe(1, 1)) then
            raise Exception.Create('-chunk writes parts of a file: give a file ' +
              'name as the output (not -, nor a folder)');
          if PrecompMain.InputIsFolder then
            RefuseOwnParts(TDirInputStream(TBufferedStream(Input).Instance)
              .Files, ParamArgSafe(1, 1));
          // 0.9.9au: the parts of an earlier run are replaced, as any output;
          // another file with such a name is not ytool's to write over
          OldParts := OlderVolumes(ParamArgSafe(1, 1));
          T := NextVolume(ParamArgSafe(1, 1), OldParts + 1);
          if T <> '' then
            raise Exception.CreateFmt('%s is in the way of the parts of -chunk ' +
              'and is not of a whole set made by ytool (a run that failed may ' +
              'have left it): delete or move it, or give another output name',
              [T]);
          // decode takes the name without the number, and reads this one first:
          // it gave back the old data with exit code 0
          if FileExists(ParamArgSafe(1, 1)) then
            raise Exception.CreateFmt('%0:s is there, and decode would read it ' +
              'instead of the parts %0:s.001...: delete or move it, or give ' +
              'another output name', [ParamArgSafe(1, 1)]);
          Output := TBufferedStream.Create(TVolumeWriter.Create(ParamArgSafe(1, 1),
            Chunk), False, BufferSize);
        end
        else
        begin
          RefuseFolder(ParamArgSafe(1, 1));
          // 0.9.9au: a link to an input file, or standard input: it was emptied
          if PrecompMain.InputIsFolder then
            RefuseOwnOutput(TDirInputStream(TBufferedStream(Input).Instance)
              .Files, ParamArgSafe(1, 1))
          else
            RefuseOwnOutput([ParamArgSafe(1, 0)], ParamArgSafe(1, 1));
          Output := TBufferedStream.Create(GetOutStream(ParamArgSafe(1, 1)),
            False, BufferSize);
        end;
        RegisterOutput(Output, ParamArgSafe(1, 1));
        // as xtool 0.9.9 does, before the stats
        WriteLine('Processing input: ' + ParamArgSafe(1, 0));
        WriteLine('');
        try
          try
            try
              PrecompMain.Encode(Input, Output, PrecompEnc);
            except
              // what is left is not written: with the disk full, that failed
              // too and its error hid the first one
              if Output is TBufferedStream then
                TBufferedStream(Output).Discard;
              raise;
            end;
            // the .ytp has the size the file had at the start (RES_SIZE)
            Got := PrecompMain.UIInputTotal;
            if PrecompMain.InputIsFolder then
              Got := TDirInputStream(TBufferedStream(Input).Instance).BytesRead
            else if PrecompMain.UIInputStream <> nil then
              Got := PrecompMain.UIInputStream.Position;
            // 0.9.9au: Got is what was read, by another thread with -p: all of it
            // has to be in the .ytp
            if PrecompMain.UIInputKnown and (Got <> PrecompMain.EncodedSize) then
              raise Exception.CreateFmt('%s: %d bytes were read and only %d ' +
                'packed: an error of ytool, please report it',
                [ShownInput(ParamArgSafe(1, 0)), Got, PrecompMain.EncodedSize]);
            if PrecompMain.UIInputKnown and (Got <> PrecompMain.UIInputTotal) then
              if CorrectSize(Output, Got) then
                WriteLine(Format('warning: the input changed while ytool read ' +
                  'it: %d bytes, not %d. The output has what was read',
                  [Got, PrecompMain.UIInputTotal]))
              else
                raise Exception.CreateFmt('%s changed while ytool read it: %d ' +
                  'bytes, not %d, the size in the output, which cannot be ' +
                  'corrected in a pipe nor with -chunk. Do not use that ' +
                  'output: run it again', [ShownInput(ParamArgSafe(1, 0)), Got,
                  PrecompMain.UIInputTotal]);
            if Chunk > 0 then
            begin
              TBufferedStream(Output).Flush;
              if TBufferedStream(Output).Instance is TVolumeWriter then
                Parts := TVolumeWriter(TBufferedStream(Output).Instance).Parts;
            end;
          finally
            Input.Free;
            OutputClosing(Output, ParamArgSafe(1, 1));
            Output.Free;
          end;
        except
          // (the parts of -chunk: Cleanup has those this run made)
          if not MatchStr('-scan', ParamArg[0]) and (Chunk = 0) then
            DropOutput(ParamArgSafe(1, 1));
          raise;
        end;
        if Parts > 0 then
        begin
          WriteLine(Format('Written in parts: %s to %s', [ExtractFileName(VolumeName(ParamArgSafe(1, 1), 1)),
            ExtractFileName(VolumeName(ParamArgSafe(1, 1), Parts))]));
          // the rest of an older, longer set: decode would read it too
          for I := Parts + 1 to OldParts do
            if SysUtils.DeleteFile(VolumeName(ParamArgSafe(1, 1), I)) then
              WriteLine(Format('%s, of an earlier run, deleted',
                [ExtractFileName(VolumeName(ParamArgSafe(1, 1), I))]));
          // 0.9.9au: it could not be deleted, or it came meanwhile
          T := NextVolume(ParamArgSafe(1, 1), Parts + 1);
          if T <> '' then
          begin
            CleanupKeepOutputs;
            raise Exception.CreateFmt('%s is still there, and decode would ' +
              'read it as one more part: delete or move it, and any after it. ' +
              'The parts written now are complete', [T]);
          end;
        end;
      end;
    if ParamStr(1).StartsWith(CommandAnalyze, True) then
      if Length(ParamArg[1]) < 1 then
        MissingFiles(PrecompAnalyze.PrintHelp)
      else
        PrecompAnalyze.RunAnalyze(ParamArg[1, 0], ParamArg[0]);
    if ParamStr(1).StartsWith(CommandInfo, True) then
      if Length(ParamArg[1]) < 1 then
        MissingFiles(PrecompHelp.InfoPrintHelp)
      else
      begin
        if Length(ParamArg[1]) > 1 then
          raise Exception.CreateFmt('info takes one .ytp, not %d names',
            [Length(ParamArg[1])]);
        if (Pos('*', ParamArg[1, 0]) > 0) or (Pos('?', ParamArg[1, 0]) > 0) or
          DirectoryExists(ParamArg[1, 0]) then
          raise Exception.CreateFmt('info: %s is not a .ytp file',
            [ParamArg[1, 0]]);
        Input := TBufferedStream.Create(GetInStream(ParamArg[1, 0]), True,
          65536);
        try
          SetProgressInput(Input);
          try
          Input.ReadBuffer(I, I.Size);
          CheckNewer(I);
          if (I <> YTOOL_PRECOMP) and (I <> YTOOL_PRECOMP2) then
            raise Exception.CreateFmt('info: %s was not made by ytool precomp ' +
              '(magic: $%.8x)', [ParamArg[1, 0], I]);
          PrecompMain.PrintInfo(Input);
          except
            on E: Exception do
            begin
              CheckCutShort(Input, ShownInput(ParamArg[1, 0]), E);
              raise;
            end;
          end;
        finally
          PrecompMain.UIInputStream := nil;
          Input.Free;
        end;
      end;
    if ParamStr(1).StartsWith(CommandPluginTest, True) then
      if Length(ParamArg[1]) < 2 then
        MissingFiles(PrecompPluginTest.PrintHelp)
      else
        PrecompPluginTest.RunPluginTest(ParamArg[1, 0], ParamArg[1, 1],
          ParamArg[0]);
    if ParamStr(1).StartsWith(CommandGenerate, True) then
      if Length(ParamArg[1]) < 3 then
        MissingFiles(DbgMain.PrintHelp)
      else
      begin
        NeedPaths('generate', [ParamArg[1, 0], ParamArg[1, 1]]);
        DbgMain.Parse(ParamArg[0], GenerateEnc);
        // 0.9.9au: a database with no codec, or an unknown one, was written
        if GenerateEnc.Method = '' then
          raise Exception.Create('generate: give the codec of the streams with ' +
            '-m<codec>, as -mzlib');
        GenerateEnc.Method := PrecompMain.CheckMethods(GenerateEnc.Method);
        DbgMain.Encode(ParamArg[1, 0], ParamArg[1, 1], ParamArg[1, 2],
          GenerateEnc);
      end;
    if ParamStr(1).StartsWith(CommandFind, True) then
      if Length(ParamArg[1]) < 2 then
        MissingFiles(IOFind.PrintHelp)
      else
      begin
        NeedPaths('find', [ParamArg[1, 0], ParamArg[1, 1]]);
        IOFind.Parse(ParamArg[0], FindEnc);
        IOFind.Encode(ParamArg[1, 0], ParamArg[1, 1],
          ParamArgSafe(1, 2), FindEnc);
      end;
    if ParamStr(1).StartsWith(CommandErase, True) then
      if Length(ParamArg[1]) < 2 then
        MissingFiles(IOErase.PrintHelp)
      else
      begin
        NeedPaths('erase', [ParamArg[1, 0], ParamArg[1, 1]]);
        IOErase.Parse(ParamArg[0], EraseEnc);
        IOErase.Encode(ParamArg[1, 0], ParamArg[1, 1], ParamArgSafe(1, 2),
          EraseEnc);
      end;
    if ParamStr(1).StartsWith(CommandReplace, True) then
      if Length(ParamArg[1]) < 3 then
        MissingFiles(IOReplace.PrintHelp)
      else
      begin
        NeedPaths('replace', [ParamArg[1, 0], ParamArg[1, 1], ParamArg[1, 2]]);
        IOReplace.Parse(ParamArg[0], ReplaceEnc);
        IOReplace.Encode(ParamArg[1, 0], ParamArg[1, 1], ParamArg[1, 2],
          ParamArgSafe(1, 3), ReplaceEnc);
      end;
    if ParamStr(1).StartsWith(CommandExtract, True) then
      if Length(ParamArg[1]) < 3 then
        MissingFiles(IODecode.PrintHelpExtract)
      else
      begin
        Input := TBufferedStream.Create(GetInStream(ParamArgSafe(1, 0)), True,
          BufferSize);
        try
          I := ReadMagic(Input);
          case I of
            YTOOL_IODEC:
              begin
                IODecode.ParseExtract(ParamArg[0], IOExt);
                IODecode.Extract(Input, ParamArgSafe(1, 1),
                  ParamArgSafe(1, 2), IOExt);
              end;
            // 0.9.9au: anything else ended with exit code 0 and nothing done
            YTOOL_PRECOMP, YTOOL_PRECOMP2:
              raise Exception.CreateFmt('extract: %s is a .ytp, not a map of ' +
                'find or erase: ytool decode unpacks it', [ParamArg[1, 0]]);
          else
            raise Exception.CreateFmt('extract: %s is not a map made by find, ' +
              'erase or replace', [ParamArg[1, 0]]);
          end;
        finally
          Input.Free;
        end;
      end;
    if ParamStr(1).StartsWith(CommandExecute, True) then
      if (Length(ParamArg[0]) = 0) and (Length(ParamArg[1]) = 0) then
        MissingFiles(IOExecute.PrintHelp)
      else
      begin
        SetLength(StrArray, 0);
        for I := 2 to High(ParamArg[1]) do
          Insert(ParamArg[1, I], StrArray, Length(StrArray));
        Input := TBufferedStream.Create(GetInStream(ParamArg[1, 0]), True,
          BufferSize);
        IOExecute.Parse(ParamArg[0], ExecuteEnc);
        IOExecute.CheckProgram(StrArray);
        RefuseFolder(ParamArg[1, 1]);
        // as precomp: standard input, or a link to an input file, was emptied
        if TBufferedStream(Input).Instance is TDirInputStream then
          RefuseOwnOutput(TDirInputStream(TBufferedStream(Input).Instance)
            .Files, ParamArg[1, 1])
        else
          RefuseOwnOutput([ParamArg[1, 0]], ParamArg[1, 1]);
        Output := TBufferedStream.Create(GetOutStream(ParamArg[1, 1]), False,
          BufferSize);
        // 0.9.9au: as precomp, an error leaves no half an output
        RegisterOutput(Output, ParamArg[1, 1]);
        try
          IOExecute.Encode(Input, Output, StrArray, ExecuteEnc);
        finally
          Input.Free;
          OutputClosing(Output, ParamArg[1, 1]);
          Output.Free;
        end;
      end;
    if ParamStr(1).StartsWith(CommandDecode, True) then
      if (Length(ParamArg[0]) = 0) and (Length(ParamArg[1]) = 0) then
        MissingFiles(PrecompHelp.DecodePrintHelp)
      else
      begin
        Input := TBufferedStream.Create(GetInStream(ParamArgSafe(1, 0)), True,
          BufferSize);
        SetProgressInput(Input);
        PrecompMain.InputName := ShownInput(ParamArgSafe(1, 0));
        DecodeFrom := ParamArgSafe(1, 0);
        try
          try
          Input.ReadBuffer(I, I.Size);
          case I of
            YTOOL_PRECOMP, YTOOL_PRECOMP2:
              begin
                // XTP2 blocks carry a hash of their literal data; XTP1 do not
                PrecompMain.LITHASH := I = YTOOL_PRECOMP2;
                // 0.9.9i: more names were ignored with a warning, after the
                // second had been opened as the output: "decode *.ytp" in a
                // shell overwrote the second .ytp
                if Length(ParamArg[1]) > 2 then
                  raise Exception.CreateFmt('decode takes one input and one ' +
                    'output, not %d names (%s ...); options go before them',
                    [Length(ParamArg[1]), ParamArg[1, 2]]);
                PrecompMain.Parse(ParamArg[0], PrecompDec);
                // 0.9.9k: as precomp (Cleanup)
                CleanupSetTempDir(ParamArgSafe(1, 1));
                CleanupPurgeStale([CleanupTempDir, GetCurrentDir, GetTempDir]);
                Output := DecodeOutput(ParamArgSafe(1, 1), Deferred);
                PrecompMain.UIOutputStream := Output;
                WriteLine('Processing input: ' + ParamArgSafe(1, 0));
                WriteLine('');
                DecodeMade := '';
                try
                  try
                    try
                      PrecompMain.Decode(Input, Output, PrecompDec);
                      TBufferedStream(Output).Flush;
                      if Assigned(Deferred) then
                        Deferred.Finish;
                      Got := Output.Size;
                    except
                      // what is left is not written: a file there was would
                      // be emptied for it, and an error of it hide this one
                      if Assigned(Deferred) then
                        TBufferedStream(Output).Discard;
                      raise;
                    end;
                  finally
                    Output.Free;
                  end;
                  if (DecodeMade <> '') and (DecodeMade <> ParamArgSafe(1, 1)) then
                    WriteLine('Written to ' + DecodeMade);
                  // 0.9.9k: said, not guessed by the user from the bytes
                  if (Deferred = nil) and PrecompMain.DecFolder then
                    WriteLine('note: this .ytp holds a folder: what went to ' +
                      'the standard output is ytool''s folder stream, not ' +
                      'the files; give a folder name as the output to get them');
                except
                  // only what this decode made: an error before the first
                  // byte leaves an existing file alone
                  if DecodeMade <> '' then
                    DropOutput(DecodeMade);
                  raise;
                end;
                // 0.9.9au: each block is checked, not that they are all there:
                // without one it ended with 0. What was written stays: up to
                // 0.9.9at an input that changed while precomp read it gave a
                // good .ytp with another size in it. With more bytes than that
                // size, a warning: the input grew, and all of it is there
                if (PrecompMain.DecSize >= 0) and (Got > PrecompMain.DecSize)
                then
                  WriteLine(Format('warning: %s: %d bytes restored, and it says ' +
                    '%d: what it was made from grew while ytool read it, or the ' +
                    '.ytp is damaged (part of it repeated). Check what it gave',
                    [ShownInput(ParamArgSafe(1, 0)), Got, PrecompMain.DecSize]))
                else if (PrecompMain.DecSize >= 0) and
                  (Got < PrecompMain.DecSize) then
                begin
                  CleanupKeepOutputs;
                  raise Exception.CreateFmt('%s: %d bytes restored, and it says ' +
                    '%d: part of it is missing (or what it was made from got ' +
                    'shorter while ytool read it)%s',
                    [ShownInput(ParamArgSafe(1, 0)), Got, PrecompMain.DecSize,
                    IfThen(DecodeMade <> '', '; what there was is kept, in ' +
                    DecodeMade, '')]);
                end;
              end;
            YTOOL_IODEC:
              begin
                // 0.9.9au: with a name missing it was an access violation
                if Length(ParamArg[1]) <> 3 then
                  raise Exception.CreateFmt('%s is a map of find, erase or ' +
                    'replace: decode needs the map, the folder of the streams ' +
                    'and the original: ytool decode map streams original',
                    [ParamArg[1, 0]]);
                IODecode.ParseDecode(ParamArg[0], IODec);
                IODecode.Decode(Input, ParamArg[1, 1], ParamArg[1, 2], IODec);
              end;
            YTOOL_EXEC:
              begin
                SetLength(StrArray, 0);
                for I := 2 to High(ParamArg[1]) do
                  Insert(ParamArg[1, I], StrArray, Length(StrArray));
                IOExecute.Parse(ParamArg[0], ExecuteDec);
                IOExecute.CheckProgram(StrArray);
                // 0.9.9au: as precomp's (an error left an empty file, and into
                // a folder, what is not a folder's data is an error)
                Output := DecodeOutput(ParamArgSafe(1, 1), Deferred);
                try
                  try
                    IOExecute.Decode(Input, Output, StrArray, ExecuteDec);
                    TBufferedStream(Output).Flush;
                    if Assigned(Deferred) then
                      Deferred.Finish;
                  except
                    TBufferedStream(Output).Discard;
                    raise;
                  end;
                finally
                  Output.Free;
                end;
              end;
          else
            CheckNewer(I);
            raise Exception.CreateFmt(
              'Unrecognized .ytp format (bad magic: $%.8x)', [I]);
          end;
          except
            on E: Exception do
            begin
              CheckCutShort(Input, ShownInput(ParamArgSafe(1, 0)), E);
              raise;
            end;
          end;
        finally
          Input.Free;
        end;
      end;
    // 0.9.9k: what the run made stays; a temporary file its owner left goes
    CleanupWaitIfCancelled;
    CleanupKeepOutputs;
    CleanupRun(False);
  except
    on E: Exception do
    begin
      CleanupWaitIfCancelled;
      // 0.9.9k: an error leaves neither temporary files nor half an output
      // (only what this run made: Cleanup's list)
      try
        CleanupRun(True);
      except
      end;
      WriteLine(E.ClassName + ': ' + E.Message);
      // A decode through srep or OSREP that stops early can show up here as
      // another error; its own line says why. Not when the line above has it,
      // nor when the final stage failed before it.
      if (DedupError <> '') and (Pos(DedupError, E.Message) = 0) and
        (Pos('the program that unpacks it', E.Message) = 0) then
        WriteLine('dedup: ' + DedupError);
      if DEBUG then
        ShowMessage(E.ClassName + ': ' + E.Message);
      ExitCode := 1;
    end;
  end;

end.
