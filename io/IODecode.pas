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
// is read or written. Map: [len][name][count][count x TEntryStruct1]...
function MapGiven(Map: TStream; const Path: String): String;
var
  I, N: Integer;
  LBytes: TBytes;
  First: String;
  P: Int64;
begin
  Result := '';
  if not FileExists(Path) then
    exit;
  P := Map.Position;
  N := 0;
  First := '';
  try
    while Map.Read(I, I.Size) = I.Size do
    begin
      SetLength(LBytes, I);
      if I > 0 then
        Map.ReadBuffer(LBytes[0], I);
      // (Erase adds to a map that exists: one file can come more than once)
      Inc(N);
      if N = 1 then
        First := StringOf(LBytes)
      else if not SameFileName(First, StringOf(LBytes)) then
        raise Exception.CreateFmt('the map lists more than one file (%s, %s): ' +
          'give the folder that holds them, not %s', [First, StringOf(LBytes), Path]);
      Map.ReadBuffer(I, I.Size);
      Map.Seek(Int64(I) * SizeOf(TEntryStruct1), soCurrent);
    end;
  finally
    Map.Position := P;
  end;
  Result := TPath.GetFullPath(Path);
end;

// the whole map in memory (it is small; the input may be a pipe)
function LoadMap(Input: TStream): TMemoryStream;
var
  Buf: array[0..65535] of Byte;
  N: Integer;
begin
  Result := TMemoryStream.Create;
  repeat
    N := Input.Read(Buf, SizeOf(Buf));
    if N > 0 then
      Result.WriteBuffer(Buf, N);
  until N <= 0;
  Result.Position := 0;
end;

function MapTarget(const Given, Dir: String; const Named: TBytes): String;
begin
  if Given <> '' then
    Result := Given
  else
    Result := Dir + StringOf(Named);
end;

procedure Decode(Input1: TStream; Input2, Output: String;
  Options: TDecodeOptions);
var
  I, J: Integer;
  LEntry: TEntryStruct1;
  LBytes: TBytes;
  LFilename: String;
  BaseDir1, BaseDir2, Given: String;
  SS1, SS2: TFileStreamEx;
  Map: TStream;
begin
  Map := LoadMap(Input1);
  try
    Given := MapGiven(Map, Output);
    if FileExists(Input2) then
      BaseDir1 := ExtractFilePath(TPath.GetFullPath(Input2))
    else if DirectoryExists(Input2) then
      BaseDir1 := IncludeTrailingPathDelimiter(TPath.GetFullPath(Input2))
    else
      BaseDir1 := ExtractFilePath(TPath.GetFullPath(Input2));
    if FileExists(Output) then
      BaseDir2 := ExtractFilePath(TPath.GetFullPath(Output))
    else if DirectoryExists(Output) then
      BaseDir2 := IncludeTrailingPathDelimiter(TPath.GetFullPath(Output))
    else
      BaseDir2 := ExtractFilePath(TPath.GetFullPath(Output));
    while true do
    begin
      try
        Map.ReadBuffer(I, I.Size);
      except
        break;
      end;
      SetLength(LBytes, I);
      Map.ReadBuffer(LBytes[0], I);
      SS1 := TFileStreamEx.Create(MapTarget(Given, BaseDir2, LBytes));
      try
        Map.ReadBuffer(I, I.Size);
        for J := 0 to I - 1 do
        begin
          Map.ReadBuffer(LEntry, SizeOf(TEntryStruct1));
          LFilename := BaseDir1 + LEntry.Filename;
          if FileExists(LFilename) then
          begin
            SS2 := TFileStreamEx.Create(LFilename);
            try
              SS1.Position := LEntry.Position;
              SS2.CopyTo(SS1, Min(SS2.Size, LEntry.Size));
            finally
              SS2.Free;
            end;
            WriteLn(ErrOutput, Format('Restored %s', [LEntry.Filename]));
          end;
        end;
      finally
        SS1.Free;
      end;
    end;
  finally
    Map.Free;
  end;
end;

procedure Extract(Input1: TStream; Input2, Output: String;
  Options: TExtractOptions);
var
  I, J: Integer;
  LEntry: TEntryStruct1;
  LBytes: TBytes;
  LFilename: String;
  BaseDir1, BaseDir2, Given: String;
  FS1, FS2: TFileStream;
  Map: TStream;
begin
  Map := LoadMap(Input1);
  try
    Given := MapGiven(Map, Input2);
    if FileExists(Input2) then
      BaseDir1 := ExtractFilePath(TPath.GetFullPath(Input2))
    else if DirectoryExists(Input2) then
      BaseDir1 := IncludeTrailingPathDelimiter(TPath.GetFullPath(Input2))
    else
      BaseDir1 := ExtractFilePath(TPath.GetFullPath(Input2));
    // A folder that did not exist used to send every file to its parent.
    if FileExists(Output) then
      BaseDir2 := ExtractFilePath(TPath.GetFullPath(Output))
    else
    begin
      if not DirectoryExists(Output) and not ForceDirectories(Output) then
        raise Exception.CreateFmt('cannot create the folder %s', [Output]);
      BaseDir2 := IncludeTrailingPathDelimiter(TPath.GetFullPath(Output));
    end;
    while true do
    begin
      try
        Map.ReadBuffer(I, I.Size);
      except
        break;
      end;
      SetLength(LBytes, I);
      Map.ReadBuffer(LBytes[0], I);
      FS1 := TInputFile.Create(MapTarget(Given, BaseDir1, LBytes),
        fmOpenRead or fmShareDenyNone);
      try
        Map.ReadBuffer(I, I.Size);
        for J := 0 to I - 1 do
        begin
          Map.ReadBuffer(LEntry, SizeOf(TEntryStruct1));
          LFilename := BaseDir2 + LEntry.Filename;
          ForceDirectories(ExtractFilePath(LFilename));
          FS2 := TFileStream.Create(LFilename, fmCreate);
          try
            FS1.Position := LEntry.Position;
            CopyStreamEx(FS1, FS2, LEntry.Size);
          finally
            FS2.Free;
          end;
          WriteLn(ErrOutput, Format('Extracted %s', [LEntry.Filename]));
        end;
      finally
        FS1.Free;
      end;
    end;
  finally
    Map.Free;
  end;
end;

end.
