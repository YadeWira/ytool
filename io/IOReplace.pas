unit IOReplace;

{$POINTERMATH ON}

interface

uses
  Threading, Utils, Cleanup, SynCommons, SynCrypto, ParseClass, ParseExpr,
  CliUI, PrecompHelp,
  IOCommon, IOScan,
{$IFDEF MSWINDOWS}
  Windows, ShlObj,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math, Types,
  StrUtils, RTLConsts, TimeSpan, Diagnostics,
  IOUtils, Generics.Defaults, Generics.Collections;

type
  PEncodeOptions = ^TEncodeOptions;

  TEncodeOptions = record
    ChunkSize, Threads: Integer;
  end;

procedure PrintHelp;
procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
procedure Encode(Input1, Input2, Input3, Output: String;
  Options: TEncodeOptions);

implementation

procedure PrintHelp;
begin
  WriteLine(UIBold('replace') + ' - swap files inside a bigger one for new versions');
  WriteLine('');
  WriteLine('Usage: ytool replace [options] old new original [map]');
  WriteLine('');
  WriteLine('  Finds each file of the old folder in original and writes over it, ' + UIYellow('in place') + ',');
  WriteLine('  the file with the same name in the new folder (up to the shorter of the');
  WriteLine('  two). Work on a copy. With map, decode puts the old ones back:');
  WriteLine('  ytool decode map old original. A map that is there is added to, if it');
  WriteLine('  is of this same original: several patches can go to one map, but after an');
  WriteLine('  update give another name (replace can only warn). Files under 256 bytes');
  WriteLine('  are not looked for, nor is anything in an original under 64 KB.');
  HelpSection('Examples');
  WriteLine('  ytool replace old new game.pak game.map');
  HelpSection('Options');
  HelpOption('-c#', 'how much of original is searched at a time', '16mb');
  HelpOption('-t#', 'threads (a number, or a share of the CPUs)', '50p');
  WriteLine('');
end;

procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    S := ArgParse.AsString('-c', 0, '16mb');
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    Options.ChunkSize := Max(4194304, Round(ExpParse.Evaluate(S)));
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

procedure Encode(Input1, Input2, Input3, Output: String;
  Options: TEncodeOptions);
type
  TNewFile = record
    Path: String;   // '' when there is none
    Size: Int64;
    Checked: Boolean;
  end;
var
  I, J, N: Integer;
  Any: Boolean;
  BaseDir1, BaseDir2: String;
  LList, NewFiles: TArray<String>;
  Found: TArray<TArray<TFound>>;
  Map: TArray<TMapFile>;
  New: TArray<TNewFile>;
  Scanner: TScanner;
  FStream1, FStream2: TFileStream;

  // the new version of file X of the old folder; the first time, says what
  // there is to say about it
  function NewOf(X: Integer; OldSize: Int64): Boolean;
  begin
    with New[X] do
      if not Checked then
      begin
        Checked := True;
        if FileExists(Input2) then
          Path := Input2
        else if FileExists(BaseDir1 + Scanner.Names[X]) then
          Path := BaseDir1 + Scanner.Names[X];
        if Path = '' then
          WriteLine(Format('warning: %s: no new version of it in %s: left as ' +
            'it is', [Scanner.Names[X], Input2]))
        else
        begin
          // can it be read?
          FStream2 := TInputFile.Create(Path, fmShareDenyNone);
          try
            Size := FStream2.Size;
          finally
            FStream2.Free;
          end;
          if Size > OldSize then
            WriteLine(Format('warning: %s: the new one is longer (%d bytes, ' +
              'the old one %d): only its first %2:d are written',
              [Scanner.Names[X], Size, OldSize]))
          else if Size < OldSize then
            WriteLine(Format('warning: %s: the new one is shorter (%d bytes, ' +
              'the old one %d): the last %d of the old one stay',
              [Scanner.Names[X], Size, OldSize, OldSize - Size]));
        end;
      end;
    Result := New[X].Path <> '';
  end;

begin
  CheckMapPath('replace', Output, [Input2, Input3], YTOOL_IODEC);
  LList := BigFiles('replace', Input3, Output);
  BaseDir1 := BaseDirOf(Input2);
  BaseDir2 := BaseDirOf(Input3);
  Scanner := TScanner.Create('replace', Input1, Options.ChunkSize,
    Options.Threads);
  try
    CheckApart('replace', Scanner.Files, LList);
    CheckApart('replace', GetFileList([Input2], True), LList);
    SetLength(New, Length(Scanner.Files));
    for I := 0 to High(New) do
    begin
      New[I].Path := '';
      New[I].Checked := False;
    end;
    // 0.9.9au: as erase, all is found and the map written before any change
    SetLength(Found, Length(LList));
    for I := Low(LList) to High(LList) do
      Found[I] := Scanner.Scan(LList[I]);
    SayFound('replace', Input3, Scanner, Found, 'nothing was changed');
    Any := False;
    SetLength(Map, Length(LList));
    for I := Low(LList) to High(LList) do
    begin
      N := 0;
      Map[I].Name := RelName(LList[I], BaseDir2);
      SetLength(Map[I].Entries, Length(Found[I]));
      for J := 0 to High(Found[I]) do
      begin
        Any := True;
        if not NewOf(Found[I][J].Index, Found[I][J].Size) then
          continue;
        Found[I][N] := Found[I][J];
        with Found[I][N] do
          Map[I].Entries[N] := NewEntry(Scanner.Names[Index], Position, Size);
        Inc(N);
      end;
      SetLength(Found[I], N);
      SetLength(Map[I].Entries, N);
      if N > 0 then
        // can it be written?
        TFileStream.Create(LList[I], fmOpenReadWrite or fmShareDenyNone).Free;
    end;
    if not Any then
      exit;
    N := 0;
    for I := Low(LList) to High(LList) do
      Inc(N, Length(Found[I]));
    if N = 0 then
      raise Exception.CreateFmt('replace: %s has none of the files found: ' +
        'nothing was changed', [Input2]);
    if Output <> '' then
    begin
      SetLength(NewFiles, Length(New));
      for I := 0 to High(New) do
        if FileExists(Input2) then
          NewFiles[I] := Input2
        else
          NewFiles[I] := BaseDir1 + Scanner.Names[I];
      CheckMapState('replace', Output, Scanner, LList, NewFiles, Map);
      WriteMap('replace', Output, Map);
    end;
    for I := Low(LList) to High(LList) do
      if Length(Found[I]) > 0 then
      begin
        FStream1 := TFileStream.Create(LList[I], fmOpenReadWrite or
          fmShareDenyNone);
        try
          for J := 0 to High(Found[I]) do
            with Found[I][J] do
            begin
              FStream2 := TInputFile.Create(New[Index].Path, fmShareDenyNone);
              try
                FStream1.Position := Position;
                // never past the end of the old one: what follows it is not
                // its own (the size of the whole big file was used here)
                CopyStreamEx(FStream2, FStream1, Min(New[Index].Size, Size));
              finally
                FStream2.Free;
              end;
              WriteLn(ErrOutput, Format('Replaced %s in %s at %s',
                [Scanner.Names[Index], Map[I].Name, Position.ToHexString]));
            end;
        finally
          FStream1.Free;
        end;
        WriteLine(Format('replace: %d places written in %s', [Length(Found[I]),
          LList[I]]));
      end;
  finally
    Scanner.Free;
  end;
end;

end.
