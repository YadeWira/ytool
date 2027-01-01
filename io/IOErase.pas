unit IOErase;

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
  WriteLine(UIBold('erase') + ' - blank out the places where some files sit inside a bigger one');
  WriteLine('');
  WriteLine('Usage: ytool erase [options] streams original [map]');
  WriteLine('');
  WriteLine('  Like find, and then fills each match in original with zeros, ' + UIYellow('in place') + ':');
  WriteLine('  work on a copy. The size does not change. With map, decode puts the');
  WriteLine('  streams back: ytool decode map streams original. Keep streams and map');
  WriteLine('  until then. A map that is there is added to, if it is of this same');
  WriteLine('  original: after an update, give another name. If replace wrote to that');
  WriteLine('  map before, streams has to have its old files too, or give another name.');
  WriteLine('  Files under 256 bytes are not looked for, nor is anything in an original');
  WriteLine('  under 64 KB.');
  HelpSection('Examples');
  WriteLine('  ytool erase streams game.pak game.map');
  WriteLine('  ytool decode game.map streams game.pak');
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
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  I, J, K: Integer;
  Left: Integer;
  Any: Boolean;
  BaseDir: String;
  LList: TArray<String>;
  Found: TArray<TArray<TFound>>;
  Map: TArray<TMapFile>;
  Scanner: TScanner;
  FStream: TFileStream;
begin
  CheckMapPath('erase', Output, [Input2], YTOOL_IODEC);
  LList := BigFiles('erase', Input2, Output);
  BaseDir := BaseDirOf(Input2);
  Scanner := TScanner.Create('erase', Input1, Options.ChunkSize,
    Options.Threads);
  try
    CheckApart('erase', Scanner.Files, LList);
    // 0.9.9au: all is found, then the map is written, and only then is
    // anything blanked: a map that could not be written came too late
    Any := False;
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
      if Length(Found[I]) > 0 then
      begin
        Any := True;
        // can it be written?
        TFileStream.Create(LList[I], fmOpenReadWrite or fmShareDenyNone).Free;
      end;
    end;
    SayFound('erase', Input2, Scanner, Found, 'nothing was changed');
    if not Any then
      exit;
    if Output <> '' then
    begin
      CheckMapState('erase', Output, Scanner, LList, nil, Map);
      WriteMap('erase', Output, Map);
    end
    else
      WriteLine('note: no map given: decode will not be able to put them back');
    FillChar(Buffer, SizeOf(Buffer), 0);
    for I := Low(LList) to High(LList) do
      if Length(Found[I]) > 0 then
      begin
        FStream := TFileStream.Create(LList[I], fmOpenReadWrite or
          fmShareDenyNone);
        try
          for J := 0 to High(Found[I]) do
          begin
            FStream.Position := Found[I][J].Position;
            Left := Found[I][J].Size;
            while Left > 0 do
            begin
              K := Min(Left, BufferSize);
              FStream.WriteBuffer(Buffer[0], K);
              Dec(Left, K);
            end;
          end;
        finally
          FStream.Free;
        end;
        WriteLine(Format('erase: %d places blanked in %s', [Length(Found[I]),
          LList[I]]));
      end;
  finally
    Scanner.Free;
  end;
end;

end.
