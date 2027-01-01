unit DbgMain;

interface

uses
  Threading, Utils, Cleanup, SynCommons, SynCrypto, ParseClass, ParseExpr,
  CliUI, PrecompHelp,
  DbgUtils, IOCommon, IOScan,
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
    Method: String;
    BlockSize: Integer;
  end;

procedure PrintHelp;
procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
procedure Encode(Input1, Input2, Output: String; Options: TEncodeOptions);

implementation

const
  HashSize = 4 * 1024 * 1024;

type
  PHashStruct = ^THashStruct;

  THashStruct = record
    Size: Integer;
    Hash: Cardinal;
  end;

procedure PrintHelp;
begin
  WriteLine(UIBold('generate') + ' - build a database of known streams for precomp');
  WriteLine('');
  WriteLine('Usage: ytool generate [options] streams original database');
  WriteLine('');
  WriteLine('  Finds each file of the streams folder in original and writes their');
  WriteLine('  signatures and the codec given with -m. Saved next to ytool as');
  WriteLine('  <name>.xtl it becomes a codec: precomp -m<name> finds those streams');
  WriteLine('  by their signatures and processes them with that codec. A database that');
  WriteLine('  is there is added to. Streams under 256 bytes are not looked for, nor is');
  WriteLine('  anything in an original under 64 KB.');
  HelpSection('Examples');
  WriteLine('  ytool generate -mzlib streams game.pak game.xtl');
  WriteLine('  ytool precomp -mgame game.pak game.ytp');
  HelpSection('Options');
  HelpOption('-m<codec>', 'the codec the streams are processed with');
  HelpOption('-c#', 'how much of original is searched at a time', '16mb');
  HelpOption('-t#', 'threads (a number, or a share of the CPUs)', '50p');
  WriteLine('');
end;

procedure Parse(ParamArg: TArray<string>; out Options: TEncodeOptions);
var
  ArgParse: TArgParser;
  ExpParse: TExpressionParser;
  I: Integer;
  S: String;
begin
  ArgParse := TArgParser.Create(ParamArg);
  ExpParse := TExpressionParser.Create;
  try
    Options.Method := '';
    I := 0;
    while True do
    begin
      S := ArgParse.AsString('-m', I);
      if S = '' then
        break;
      S := ReplaceStr(S, SPrecompSep3, SPrecompSep2);
      if Options.Method <> '' then
        Options.Method := Options.Method + '+' + S
      else
        Options.Method := S;
      Inc(I);
    end;
    S := ArgParse.AsString('-c', 0, '16mb');
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    Options.ChunkSize := Max(4194304, Round(ExpParse.Evaluate(S)));
    Options.Threads := ConvertToThreads(ArgParse.AsString('-t', 0, '50p'));
    S := ArgParse.AsString('-c', 0, '1792mb');
    S := ReplaceText(S, 'KB', '* 1024^1');
    S := ReplaceText(S, 'MB', '* 1024^2');
    S := ReplaceText(S, 'GB', '* 1024^3');
    S := ReplaceText(S, 'K', '* 1024^1');
    S := ReplaceText(S, 'M', '* 1024^2');
    S := ReplaceText(S, 'G', '* 1024^3');
    Options.BlockSize := Round(ExpParse.Evaluate(S));
  finally
    ArgParse.Free;
    ExpParse.Free;
  end;
end;

function GenerateHashList(Stream: TStream;
  var HashList: TArray<THashStruct>): Integer;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  I: Integer;
  X, Y: Integer;
  OldPos: Int64;
begin
  Result := 0;
  SetLength(HashList, Max(Length(HashList), IfThen(Stream.Size mod HashSize = 0,
    Stream.Size div HashSize, Succ(Stream.Size div HashSize))));
  OldPos := Stream.Position;
  Stream.Position := 0;
  try
    for I := Low(HashList) to High(HashList) do
    begin
      HashList[I].Size := 0;
      HashList[I].Hash := 0;
      X := HashSize;
      Y := Stream.Read(Buffer[0], Min(X, BufferSize));
      while Y > 0 do
      begin
        Inc(HashList[I].Size, Y);
        HashList[I].Hash := Utils.CRC32(HashList[I].Hash, @Buffer[0], Y);
        Dec(X, Y);
        Y := Stream.Read(Buffer[0], Min(X, BufferSize));
      end;
      Inc(Result);
      if HashList[I].Size = 0 then
        break;
    end;
  finally
    Stream.Position := OldPos;
  end;
end;

type
  // what a database says of one original: Head is all but its streams
  TDbRecord = record
    Head: TBytes;
    Entries: TArray<TEntryStruct>;
  end;

function ReadDatabase(const FileName: String): TArray<TDbRecord>;
var
  M: TMemoryStream;
  Start, I: Integer;

  procedure Need(Count: Int64);
  begin
    if (Count < 0) or (Count > M.Size - M.Position) then
      raise Exception.CreateFmt('generate: the database %s is damaged or cut ' +
        'short', [FileName]);
  end;

  function Skip(ItemSize: Integer): Integer;
  begin
    Need(Result.Size);
    M.ReadBuffer(Result, Result.Size);
    Need(Int64(Result) * ItemSize);
    M.Seek(Int64(Result) * ItemSize, soCurrent);
  end;

begin
  SetLength(Result, 0);
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(FileName);
    M.Position := SizeOf(Integer);
    while M.Position < M.Size do
    begin
      Start := M.Position;
      Need(3 * SizeOf(Integer));
      M.Seek(3 * SizeOf(Integer), soCurrent);
      Skip(SizeOf(THashStruct));
      Skip(1);
      SetLength(Result, Length(Result) + 1);
      with Result[High(Result)] do
      begin
        SetLength(Head, M.Position - Start);
        Move((PByte(M.Memory) + Start)^, Head[0], Length(Head));
        I := Skip(SizeOf(TEntryStruct));
        SetLength(Entries, I);
        if I > 0 then
          Move((PByte(M.Memory) + M.Position - Int64(I) * SizeOf(TEntryStruct))^,
            Entries[0], I * SizeOf(TEntryStruct));
      end;
    end;
  finally
    M.Free;
  end;
end;

procedure Encode(Input1, Input2, Output: String; Options: TEncodeOptions);
var
  Buffer: array [0 .. MinSize2 - 1] of Byte;
  I, J, K, N, Added, Total: Integer;
  LList: TArray<String>;
  LEntry: TEntryStruct;
  LBytes: TBytes;
  Hash: Cardinal;
  HashList: TArray<THashStruct>;
  HashCount: Integer;
  FStream: TFileStream;
  OStream, MStream: TMemoryStream;
  Scanner: TScanner;
  Found: TArray<TArray<TFound>>;
  Old: TArray<TDbRecord>;
  Entries: TArray<TEntryStruct>;

  // running it again wrote every stream twice
  function IsThere(const E: TEntryStruct): Boolean;
  var
    X, Lo, Hi, Mid: Integer;
  begin
    Result := False;
    for X := 0 to High(Old) do
      if (Length(Old[X].Head) = MStream.Size) and
        CompareMem(@Old[X].Head[0], MStream.Memory, MStream.Size) then
      begin
        // (generate writes them in order)
        Lo := 0;
        Hi := High(Old[X].Entries);
        while Lo <= Hi do
        begin
          Mid := (Lo + Hi) div 2;
          if Old[X].Entries[Mid].Position < E.Position then
            Lo := Mid + 1
          else if Old[X].Entries[Mid].Position > E.Position then
            Hi := Mid - 1
          else
            exit(Old[X].Entries[Mid].OldSize = E.OldSize);
        end;
      end;
  end;

begin
  CheckMapPath('generate', Output, [Input2], YTOOL_DB);
  SetLength(Old, 0);
  if FileExists(Output) and (FileSize(Output) > 0) then
    Old := ReadDatabase(Output);
  LList := BigFiles('generate', Input2, Output);
  OStream := nil;
  MStream := nil;
  Scanner := TScanner.Create('generate', Input1, Options.ChunkSize,
    Options.Threads);
  try
    OStream := TMemoryStream.Create;
    MStream := TMemoryStream.Create;
    Added := 0;
    Total := 0;
    SetLength(Found, Length(LList));
    for I := Low(LList) to High(LList) do
    begin
      Found[I] := Scanner.Scan(LList[I]);
      if Length(Found[I]) = 0 then
        continue;
      FStream := TInputFile.Create(LList[I], fmShareDenyNone);
      try
        HashCount := GenerateHashList(FStream, HashList);
        FStream.Position := 0;
        FStream.ReadBuffer(Buffer[0], MinSize2);
      finally
        FStream.Free;
      end;
      MStream.Clear;
      Hash := Utils.CRC32(0, @Buffer[0], MinSize2);
      MStream.WriteBuffer(Buffer[0], Integer.Size);
      MStream.WriteBuffer(Buffer[MinSize2 - Integer.Size], Integer.Size);
      MStream.WriteBuffer(Hash, Hash.Size);
      MStream.WriteBuffer(HashCount, HashCount.Size);
      MStream.WriteBuffer(HashList[0], HashCount * SizeOf(THashStruct));
      LBytes := BytesOf(Options.Method);
      K := Length(LBytes);
      MStream.WriteBuffer(K, K.Size);
      MStream.WriteBuffer(LBytes[0], K);
      SetLength(Entries, Length(Found[I]));
      N := 0;
      for J := 0 to High(Found[I]) do
      begin
        LEntry.Position := Found[I][J].Position;
        LEntry.OldSize := Found[I][J].Size;
        LEntry.NewSize := 0;
        LEntry.DepthSize := 0;
        if IsThere(LEntry) then
          continue;
        Entries[N] := LEntry;
        Inc(N);
      end;
      Inc(Total, Length(Found[I]));
      Inc(Added, N);
      if N = 0 then
        continue;
      OStream.WriteBuffer(MStream.Memory^, MStream.Size);
      OStream.WriteBuffer(N, N.Size);
      OStream.WriteBuffer(Entries[0], N * SizeOf(TEntryStruct));
    end;
    SayFound('generate', Input2, Scanner, Found, 'no database was written');
    if Total = 0 then
      exit;
    if Added > 0 then
      AppendToMap(Output, YTOOL_DB, OStream);
    if Length(Old) = 0 then
      WriteLine(Format('generate: database written: %s (%d streams)',
        [Output, Added]))
    else
      WriteLine(Format('generate: added to the database %s: %d streams (%d ' +
        'were in it already)', [Output, Added, Total - Added]));
  finally
    Scanner.Free;
    OStream.Free;
    MStream.Free;
  end;
end;

end.
