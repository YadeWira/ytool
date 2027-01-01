unit IOFind;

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
procedure Encode(Input1, Input2, Output: String; Options: TEncodeOptions);

implementation

procedure PrintHelp;
begin
  WriteLine(UIBold('find') + ' - find where some files sit inside a bigger one');
  WriteLine('');
  WriteLine('Usage: ytool find [options] streams original [map]');
  WriteLine('');
  WriteLine('  Searches original for each file in the streams folder (for example the');
  WriteLine('  streams precomp -x wrote) and writes map: which file is at which offset.');
  WriteLine('  extract, and decode after erase, read that map. original is not changed.');
  WriteLine('  A map that is there is added to. Files under 256 bytes are not looked for,');
  WriteLine('  nor is anything in an original under 64 KB.');
  HelpSection('Examples');
  WriteLine('  ytool precomp -mzlib -xstreams game.pak game.ytp');
  WriteLine('  ytool find streams game.pak game.map');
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

procedure Encode(Input1, Input2, Output: String; Options: TEncodeOptions);
var
  I, J: Integer;
  BaseDir: String;
  LList: TArray<String>;
  Found: TArray<TArray<TFound>>;
  Map: TArray<TMapFile>;
  Scanner: TScanner;
begin
  CheckMapPath('find', Output, [Input2], YTOOL_IODEC);
  LList := BigFiles('find', Input2, Output);
  BaseDir := BaseDirOf(Input2);
  Scanner := TScanner.Create('find', Input1, Options.ChunkSize,
    Options.Threads);
  try
    SetLength(Found, Length(LList));
    SetLength(Map, Length(LList));
    for I := Low(LList) to High(LList) do
    begin
      Found[I] := Scanner.Scan(LList[I]);
      Map[I].Name := RelName(LList[I], BaseDir);
      SetLength(Map[I].Entries, Length(Found[I]));
      for J := 0 to High(Found[I]) do
        with Found[I][J] do
        begin
          Map[I].Entries[J] := NewEntry(Scanner.Names[Index], Position, Size);
          WriteLn(ErrOutput, Format('Found %s in %s at %s',
            [Scanner.Names[Index], Map[I].Name, Position.ToHexString]));
        end;
    end;
    SayFound('find', Input2, Scanner, Found, 'no map was written');
    if Output <> '' then
      for I := 0 to High(Found) do
        if Length(Found[I]) > 0 then
        begin
          CheckMapState('find', Output, Scanner, LList, nil, Map);
          WriteMap('find', Output, Map);
          break;
        end;
  finally
    Scanner.Free;
  end;
end;

end.
