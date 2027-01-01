unit IODecode;

{$POINTERMATH ON}

interface

uses
  Threading, Utils, Cleanup, SynCommons, SynCrypto, ParseClass, ParseExpr,
  CliUI, PrecompHelp,
  IOCommon,
{$IFDEF MSWINDOWS}
  Windows, ShlObj,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math, Types,
  StrUtils, RTLConsts, TimeSpan, Diagnostics,
  IOUtils, Generics.Defaults, Generics.Collections;

type
  PDecodeOptions = ^TDecodeOptions;

  TDecodeOptions = record

  end;

  PExtractOptions = ^TExtractOptions;

  TExtractOptions = record

  end;

procedure PrintHelpExtract;
procedure ParseDecode(ParamArg: TArray<string>; out Options: TDecodeOptions);
procedure ParseExtract(ParamArg: TArray<string>; out Options: TExtractOptions);
procedure Decode(Input1: TStream; Input2, Output: String;
  Options: TDecodeOptions);
procedure Extract(Input1: TStream; Input2, Output: String;
  Options: TExtractOptions);

implementation

procedure PrintHelpExtract;
begin
  WriteLine(UIBold('extract') + ' - copy out the files a map points to');
  WriteLine('');
  WriteLine('Usage: ytool extract map original folder');
  WriteLine('');
  WriteLine('  Reads the map find or erase wrote and copies each byte range it lists');
  WriteLine('  from original into folder, one file per entry, with its name.');
  HelpSection('Examples');
  WriteLine('  ytool find streams game.pak game.map');
  WriteLine('  ytool extract game.map game.pak streams2');
  WriteLine('');
end;

procedure ParseDecode(ParamArg: TArray<string>; out Options: TDecodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    S := '';
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

procedure ParseExtract(ParamArg: TArray<string>; out Options: TExtractOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    S := '';
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

// The big file a map entry is for. A map names its big files; given a file
// (not a folder), that file is the one, whatever its name: "keep the
// original" works on "x (modified).bin" with the map Erase wrote for x.bin
// (0.9.9g; before, the named file was changed and the given one was not).
// A map of several big files needs their folder: checked before anything
// is read or written. The result is '' for a folder.
function MapGiven(const Map: TArray<TMapFile>; const Path: String): String;
var
  I: Integer;
begin
  Result := '';
  if DirectoryExists(Path) then
    exit;
  // 0.9.9au: a mistyped name was ignored, and the file the map names in that
  // folder was changed
  if not FileExists(Path) then
    raise Exception.CreateFmt('%s not found', [Path]);
  // (Erase adds to a map that exists: one file can come more than once)
  for I := 1 to High(Map) do
    if not SameFileName(Map[0].Name, Map[I].Name) then
      raise Exception.CreateFmt('the map lists more than one file (%s, %s): ' +
        'give the folder that holds them, not %s', [Map[0].Name, Map[I].Name,
        Path]);
  Result := TPath.GetFullPath(Path);
end;

// The big file of each part of the map, there and as long as the map needs
function MapTargets(const Map: TArray<TMapFile>;
  const Path: String): TArray<String>;
var
  I, J: Integer;
  Given: String;
  LSize: Int64;
begin
  Given := MapGiven(Map, Path);
  SetLength(Result, Length(Map));
  for I := 0 to High(Map) do
  begin
    if Given <> '' then
      Result[I] := Given
    else
      Result[I] := MapPath(BaseDirOf(Path), Map[I].Name);
    if not FileExists(Result[I]) then
      raise Exception.CreateFmt('%s, which the map lists, not found',
        [Result[I]]);
    LSize := FileSize(Result[I]);
    for J := 0 to High(Map[I].Entries) do
      with Map[I].Entries[J] do
        if Position > LSize - Size then
          raise Exception.CreateFmt('%s is not the file of this map: it has ' +
            '%d bytes, and the map puts %s at %d', [Result[I], LSize, Filename,
            Position]);
  end;
end;

// Until 0.9.9at only the first -c bytes of a file (16 MB, or 4 at least) were
// compared before it was put in the map
function IsDoubtful(const Entry: TEntryStruct1): Boolean;
begin
  Result := (Entry.Size >= 4 * 1024 * 1024) and not IsCompared(Entry);
end;

procedure Decode(Input1: TStream; Input2, Output: String;
  Options: TDecodeOptions);
const
  MaxShown = 20;
var
  I, J, N, Bad: Integer;
  LFilename, BaseDir, Why, First: String;
  LSize: Int64;
  FS1, FS2: TFileStream;
  Map: TArray<TMapFile>;
  Target: TArray<String>;
begin
  Map := ReadMap(Input1);
  if not FileExists(Input2) and not DirectoryExists(Input2) then
    raise Exception.CreateFmt('%s not found', [Input2]);
  BaseDir := BaseDirOf(Input2);
  Target := MapTargets(Map, Output);
  // 0.9.9au: all is there before anything is written. A missing file was
  // passed over without a word, and its place stayed blank with exit code 0
  Bad := 0;
  First := '';
  for I := 0 to High(Map) do
    for J := 0 to High(Map[I].Entries) do
      with Map[I].Entries[J] do
      begin
        LFilename := MapPath(BaseDir, Filename);
        LSize := FileSize(LFilename);
        Why := '';
        if not FileExists(LFilename) then
          Why := 'not found'
        else if SameFolder(LFilename, Target[I]) then
          Why := 'it is the file to write to'
        // (replace put in the map only what it had compared of a long file)
        else if (LSize <> Size) and not ((LSize > Size) and
          IsDoubtful(Map[I].Entries[J])) then
          Why := Format('it has %d bytes, the map says %d', [LSize, Size]);
        if Why = '' then
          continue;
        Inc(Bad);
        if Bad = 1 then
          First := LFilename + ': ' + Why;
        if Bad <= MaxShown then
          WriteLine(Format('%s: %s', [LFilename, Why]))
        else if Bad = MaxShown + 1 then
          WriteLine('...');
      end;
  if Bad > 0 then
    raise Exception.CreateFmt('%d of the files the map lists cannot be put ' +
      'back (%s): nothing was written', [Bad, First]);
  for I := 0 to High(Map) do
  begin
    N := 0;
    FS1 := TFileStream.Create(Target[I], fmOpenReadWrite or fmShareDenyNone);
    try
      for J := 0 to High(Map[I].Entries) do
        with Map[I].Entries[J] do
        begin
          FS2 := TInputFile.Create(MapPath(BaseDir, Filename), fmShareDenyNone);
          try
            FS1.Position := Position;
            CopyStreamEx(FS2, FS1, Size);
          finally
            FS2.Free;
          end;
          Inc(N);
          WriteLn(ErrOutput, Format('Restored %s', [Filename]));
          if IsDoubtful(Map[I].Entries[J]) then
            WriteLine(Format('warning: %s: this map is of ytool 0.9.9at or ' +
              'older, which compared only the first part of a file this long ' +
              '(16 MB, or what -c said): %s may not be as it was after that',
              [Filename, Target[I]]));
        end;
    finally
      FS1.Free;
    end;
    WriteLine(Format('decode: %d places restored in %s', [N, Target[I]]));
  end;
end;

procedure Extract(Input1: TStream; Input2, Output: String;
  Options: TExtractOptions);
var
  I, J, N: Integer;
  LFilename, BaseDir: String;
  FS1, FS2: TFileStream;
  Map: TArray<TMapFile>;
  Source: TArray<String>;
  Done: Boolean;
begin
  Map := ReadMap(Input1);
  Source := MapTargets(Map, Input2);
  // A folder that did not exist used to send every file to its parent.
  if not FileExists(Output) and not DirectoryExists(Output) and
    not ForceDirectories(Output) then
    raise Exception.CreateFmt('cannot create the folder %s', [Output]);
  BaseDir := BaseDirOf(Output);
  for I := 0 to High(Map) do
    for J := 0 to High(Map[I].Entries) do
    begin
      LFilename := MapPath(BaseDir, Map[I].Entries[J].Filename);
      for N := 0 to High(Source) do
        if FileExists(LFilename) and SameFolder(LFilename, Source[N]) then
          raise Exception.CreateFmt('%s would be written over the file to ' +
            'read: give another folder', [LFilename]);
    end;
  N := 0;
  for I := 0 to High(Map) do
  begin
    FS1 := TInputFile.Create(Source[I], fmOpenRead or fmShareDenyNone);
    try
      for J := 0 to High(Map[I].Entries) do
        with Map[I].Entries[J] do
        begin
          LFilename := MapPath(BaseDir, Filename);
          ForceDirectories(ExtractFilePath(LFilename));
          FS2 := CreateOutputFile(LFilename);
          Done := False;
          try
            FS1.Position := Position;
            CopyStreamEx(FS1, FS2, Size);
            Done := True;
          finally
            FS2.Free;
            if not Done then
              DeleteFile(LFilename);
          end;
          Inc(N);
          WriteLn(ErrOutput, Format('Extracted %s', [Filename]));
          if IsDoubtful(Map[I].Entries[J]) then
            WriteLine(Format('warning: %s: this map is of ytool 0.9.9at or ' +
              'older, which compared only the first part of a file this long ' +
              '(16 MB, or what -c said): it may not be the file that was ' +
              'looked for. Make a new map with find', [Filename]));
        end;
    finally
      FS1.Free;
    end;
  end;
  WriteLine(Format('extract: %d files written to %s', [N, BaseDir]));
end;

end.
