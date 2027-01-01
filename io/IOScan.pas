unit IOScan;

{$POINTERMATH ON}

// 0.9.9au: where the files of a folder sit inside a bigger one, for find, erase,
// replace and generate (each had its own copy of this)

interface

uses
  Threading, Utils, Cleanup, DirUtils, IOCommon,
  SysUtils, Classes, Math, Generics.Defaults, Generics.Collections;

const
  MinSize1 = 256;     // of a file to look for
  MinSize2 = 65536;   // of the file they are looked for in

type
  TFound = record
    Index: Integer;   // in Files
    Position: Int64;
    Size: Integer;
  end;

  TScanInfo = record
    Index: Integer;
    CRCSize, ActualSize: Integer;
    CRC1, CRC2: Cardinal;
  end;

  TScanner = class
  private
    FFiles, FNames: TArray<String>;
    FBig: String;
    FInfo: TArray<TArray<TArray<TScanInfo>>>;
    FCount: TArray<TArray<Integer>>;
    FData: TDataStore1;
    FFound: TArray<TArray<TFound>>;
    FFoundCount: TArray<Integer>;
    FTasks: TArray<TTask>;
    procedure Load(ChunkSize: Integer);
    function SameBytes(const Info: TScanInfo; Ptr: PByte; Have: NativeInt;
      Position: Int64): Boolean;
    procedure Search(X: IntPtr);
  public
    // Input: the folder (or file, or pattern) with the files to look for
    constructor Create(const Cmd, Input: String; ChunkSize, Threads: Integer);
    destructor Destroy; override;
    // in order, none over another, and each compared to its last byte
    function Scan(const FileName: String): TArray<TFound>;
    property Files: TArray<String> read FFiles;
    property Names: TArray<String> read FNames;
  end;

// The files to search. Map, which may be in the same folder, is not one
function BigFiles(const Cmd, Input, Map: String): TArray<String>;
// Cmd changes Big: none of Files may be one of them
procedure CheckApart(const Cmd: String; const Files, Big: TArray<String>);
// Before Cmd changes Big: what the map at Path already has for them, and Map
// adds to, has to be of these files as they are now. NewFiles: for replace, what
// is written over each of Scanner.Files
procedure CheckMapState(const Cmd, Path: String; Scanner: TScanner;
  const Big, NewFiles: TArray<String>; const Map: TArray<TMapFile>);
// "3 of the 4 files found in game.pak, in 5 places"
procedure SayFound(const Cmd, Input: String; Scanner: TScanner;
  const Found: TArray<TArray<TFound>>; const IfNone: String);

implementation

constructor TScanner.Create(const Cmd, Input: String;
  ChunkSize, Threads: Integer);
var
  I, N: Integer;
  BaseDir, Name: String;
  LList: TArray<String>;
begin
  inherited Create;
  BaseDir := BaseDirOf(Input);
  LList := GetFileList([Input], True);
  SetLength(FFiles, Length(LList));
  SetLength(FNames, Length(LList));
  N := 0;
  for I := Low(LList) to High(LList) do
  begin
    Name := RelName(LList[I], BaseDir);
    if FileSize(LList[I]) < MinSize1 then
      WriteLn(ErrOutput, Format('Skipped %s (Smaller than %d)',
        [Name, MinSize1]))
    else if FileSize(LList[I]) > Integer.MaxValue then
      WriteLn(ErrOutput, Format('Skipped %s (Larger than %d)',
        [Name, Integer.MaxValue]))
    else if Length(Name) > 255 then
      // it was cut in the map, and nothing found the file again
      WriteLn(ErrOutput, Format('Skipped %s (its name is longer than 255)',
        [Name]))
    else
    begin
      FFiles[N] := LList[I];
      FNames[N] := Name;
      Inc(N);
    end;
  end;
  SetLength(FFiles, N);
  SetLength(FNames, N);
  if N = 0 then
    raise Exception.CreateFmt('%s: there is nothing to look for in %s (files ' +
      'of %d bytes or more)', [Cmd, Input, MinSize1]);
  Load(ChunkSize);
  FData := TDataStore1.Create(nil, True, Threads, ChunkSize);
  SetLength(FFound, Threads);
  SetLength(FFoundCount, Threads);
  SetLength(FTasks, Threads);
  for I := Low(FTasks) to High(FTasks) do
  begin
    FTasks[I] := TTask.Create(I);
    FTasks[I].Perform(Search);
  end;
end;

destructor TScanner.Destroy;
var
  I: Integer;
begin
  for I := Low(FTasks) to High(FTasks) do
    FTasks[I].Free;
  FData.Free;
  inherited Destroy;
end;

procedure TScanner.Load(ChunkSize: Integer);
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  A: Word;
  B: Byte;
  I, J: Integer;
  LInfo: TScanInfo;
  FStream: TFileStream;
begin
  SetLength(FInfo, $10000);
  SetLength(FCount, $10000);
  for I := Low(FInfo) to High(FInfo) do
  begin
    SetLength(FInfo[I], $100);
    SetLength(FCount[I], $100);
    for J := Low(FCount[I]) to High(FCount[I]) do
      FCount[I, J] := 0;
  end;
  for I := Low(FFiles) to High(FFiles) do
  begin
    FStream := TInputFile.Create(FFiles[I], fmShareDenyNone);
    with FStream do
      try
        ReadBuffer(Buffer[0], MinSize1);
        PByte(@A)[0] := Buffer[0];
        PByte(@A)[1] := Buffer[1];
        B := Buffer[MinSize1 - 1];
        J := MinSize1;
        LInfo.Index := I;
        LInfo.CRCSize := J;
        LInfo.ActualSize := FileSize(FFiles[I]);
        LInfo.CRC1 := Utils.Hash32(0, @Buffer[0], J);
        LInfo.CRC2 := LInfo.CRC1;
        while (J > 0) and (LInfo.CRCSize < ChunkSize) do
        begin
          J := Read(Buffer[0], Min(ChunkSize - LInfo.CRCSize, BufferSize));
          Inc(LInfo.CRCSize, J);
          LInfo.CRC2 := Utils.Hash32(LInfo.CRC2, @Buffer[0], J);
        end;
      finally
        Free;
      end;
    Insert(LInfo, FInfo[A, B], Length(FInfo[A, B]));
    Inc(FCount[A, B]);
  end;
end;

// The hashes say that the first bytes are the same (up to -c of them); this
// compares all: a longer file was taken with its first 16 MB, and erase blanked
// the rest, whatever it was. Ptr: Have bytes of the big file from Position, in
// memory; what follows is read.
function TScanner.SameBytes(const Info: TScanInfo; Ptr: PByte; Have: NativeInt;
  Position: Int64): Boolean;
const
  BufferSize = 65536;
var
  B1, B2: array [0 .. BufferSize - 1] of Byte;
  S1, S2: TFileStream;
  Left, N: Integer;
begin
  Result := False;
  // a file is not inside itself (its folder may hold the big one)
  if SameFolder(FFiles[Info.Index], FBig) then
    exit;
  S2 := nil;
  S1 := TInputFile.Create(FFiles[Info.Index], fmShareDenyNone);
  try
    Left := Info.ActualSize;
    while Left > 0 do
    begin
      N := Min(Left, BufferSize);
      if Have > 0 then
        N := Min(N, Have);
      if S1.Read(B1[0], N) <> N then
        exit;
      if Have > 0 then
      begin
        if not CompareMem(@B1[0], Ptr, N) then
          exit;
        Inc(Ptr, N);
        Dec(Have, N);
      end
      else
      begin
        if S2 = nil then
        begin
          S2 := TInputFile.Create(FBig, fmShareDenyNone);
          S2.Position := Position;
        end;
        if (S2.Read(B2[0], N) <> N) or not CompareMem(@B1[0], @B2[0], N) then
          exit;
      end;
      Inc(Position, N);
      Dec(Left, N);
    end;
    Result := True;
  finally
    S2.Free;
    S1.Free;
  end;
end;

procedure TScanner.Search(X: IntPtr);
var
  Ptr: PByte;
  Y: Integer;
  C: Word;
  D: Byte;
  Pos, Size, SizeEx: NativeInt;
  CRC: Cardinal;
  F: Boolean;
begin
  Ptr := FData.Slot(X).Memory;
  Pos := 0;
  // The block is followed by the next one in memory, so a file can start at any
  // of its bytes; in the last block, where MinSize1 are left. (The last
  // MinSize1 bytes of every block were not looked at.)
  SizeEx := FData.ActualSize(X);
  Size := Min(FData.Size(X), SizeEx - MinSize1 + 1);
  while Pos < Size do
  begin
    C := PWord(Ptr + Pos)^;
    D := (Ptr + Pos + MinSize1 - 1)^;
    if (FCount[C, D] > 0) then
    begin
      F := False;
      CRC := Utils.Hash32(0, Ptr + Pos, MinSize1);
      for Y := 0 to FCount[C, D] - 1 do
      begin
        if (FInfo[C, D, Y].CRCSize <= (SizeEx - Pos)) then
          if (CRC = FInfo[C, D, Y].CRC1) and
            (Utils.Hash32(CRC, Ptr + Pos + MinSize1, FInfo[C, D,
            Y].CRCSize - MinSize1) = FInfo[C, D, Y].CRC2) and
            SameBytes(FInfo[C, D, Y], Ptr + Pos, SizeEx - Pos,
            FData.Position(X) + Pos) then
          begin
            if FFoundCount[X] = Length(FFound[X]) then
              SetLength(FFound[X], Max(64, FFoundCount[X] * 2));
            FFound[X][FFoundCount[X]].Index := FInfo[C, D, Y].Index;
            FFound[X][FFoundCount[X]].Position := FData.Position(X) + Pos;
            FFound[X][FFoundCount[X]].Size := FInfo[C, D, Y].ActualSize;
            Inc(FFoundCount[X]);
            // (near 2 GB the sum does not fit in 32 bits)
            if FInfo[C, D, Y].ActualSize >= Size - Pos then
              exit;
            Inc(Pos, FInfo[C, D, Y].ActualSize);
            F := True;
            break;
          end;
      end;
      if F then
        continue;
    end;
    Inc(Pos);
  end;
end;

function TScanner.Scan(const FileName: String): TArray<TFound>;
var
  FStream: TFileStream;
  J, K, N: Integer;
  LastStream: Int64;
begin
  SetLength(Result, 0);
  N := 0;
  LastStream := 0;
  FBig := FileName;
  FStream := TInputFile.Create(FileName, fmShareDenyNone);
  try
    FData.ChangeInput(FStream);
    FData.Load;
    while not FData.Done do
    begin
      for J := Low(FTasks) to High(FTasks) do
      begin
        FFoundCount[J] := 0;
        FTasks[J].Start;
      end;
      WaitForAll(FTasks);
      for J := Low(FTasks) to High(FTasks) do
        FTasks[J].RaiseError;
      for J := Low(FTasks) to High(FTasks) do
        for K := 0 to FFoundCount[J] - 1 do
          // (not over the one before, which may come from another block)
          if FFound[J][K].Position >= LastStream then
          begin
            if N = Length(Result) then
              SetLength(Result, Max(64, N * 2));
            Result[N] := FFound[J][K];
            LastStream := Result[N].Position + Result[N].Size;
            Inc(N);
          end;
      FData.Load;
    end;
  finally
    FStream.Free;
  end;
  SetLength(Result, N);
end;

function BigFiles(const Cmd, Input, Map: String): TArray<String>;
var
  I: Integer;
  LList: TArray<String>;
begin
  SetLength(Result, 0);
  LList := GetFileList([Input], True);
  for I := Low(LList) to High(LList) do
    if (Map <> '') and SameFolder(LList[I], Map) then
      continue
    else if FileSize(LList[I]) < MinSize2 then
      WriteLn(ErrOutput, Format('Skipped %s (Smaller than %d)',
        [RelName(LList[I], BaseDirOf(Input)), MinSize2]))
    else
      Insert(LList[I], Result, Length(Result));
  if Length(Result) = 0 then
    raise Exception.CreateFmt('%s: there is nothing to search in %s (files of ' +
      '%d bytes or more)', [Cmd, Input, MinSize2]);
end;

procedure CheckApart(const Cmd: String; const Files, Big: TArray<String>);
var
  Keys: TStringList;
  I: Integer;
begin
  Keys := TStringList.Create;
  try
    for I := Low(Big) to High(Big) do
      Keys.Add(FileKey(Big[I]));
    Keys.CaseSensitive := True;
    Keys.Sorted := True;
    for I := Low(Files) to High(Files) do
      if Keys.IndexOf(FileKey(Files[I])) >= 0 then
        raise Exception.CreateFmt('%s: %s is one of the files to change too: ' +
          'keep the two folders apart. Nothing was changed', [Cmd, Files[I]]);
  finally
    Keys.Free;
  end;
end;

type
  TPlaceState = (psOther, psKnown, psFile);

// What a place of a map holds now. psFile: Listed, whole. psKnown: zeros, or
// either file as far as it goes (erase or replace did it, even if it was cut
// short half way).
function PlaceState(Big: TStream; const Entry: TEntryStruct1;
  const Listed, NewFile: String): TPlaceState;
const
  BufferSize = 65536;
var
  B, Z: array [0 .. BufferSize - 1] of Byte;
  S1, S2: TFileStream;
  Done, N: Integer;
  Whole, Same1: Boolean;

  function Open(const Path: String): TFileStream;
  begin
    Result := nil;
    if (Path <> '') and FileExists(Path) and (FileSize(Path) > 0) then
      Result := TInputFile.Create(Path, fmShareDenyNone);
  end;

  function Same(S: TStream): Boolean;
  var
    C: array [0 .. BufferSize - 1] of Byte;
    K: Integer;
  begin
    if S = nil then
      exit(False);
    K := Min(N, Max(0, S.Size - Done));
    S.Position := Done;
    Result := (S.Read(C[0], K) = K) and CompareMem(@B[0], @C[0], K);
  end;

begin
  Result := psOther;
  if Entry.Position > Big.Size - Entry.Size then
    exit;
  FillChar(Z, SizeOf(Z), 0);
  S1 := nil;
  S2 := nil;
  try
    S1 := Open(Listed);
    S2 := Open(NewFile);
    Whole := (S1 <> nil) and (S1.Size = Entry.Size);
    Done := 0;
    Big.Position := Entry.Position;
    while Done < Entry.Size do
    begin
      N := Min(Entry.Size - Done, BufferSize);
      Big.ReadBuffer(B[0], N);
      Same1 := Same(S1);
      Whole := Whole and Same1;
      if not Same1 and not CompareMem(@B[0], @Z[0], N) and not Same(S2) then
        exit;
      Inc(Done, N);
    end;
    if Whole then
      Result := psFile
    else
      Result := psKnown;
  finally
    S1.Free;
    S2.Free;
  end;
end;

procedure CheckMapState(const Cmd, Path: String; Scanner: TScanner;
  const Big, NewFiles: TArray<String>; const Map: TArray<TMapFile>);
var
  Old: TArray<TMapFile>;
  Index: TDictionary<String, Integer>;      // of each name in Scanner
  Places, Moved: TDictionary<String, Boolean>;
  I, J, K, Unknown: Integer;
  NoFile: Boolean;      // why the last one does not fit: there is no telling
  FStream: TFileStream;

  function Place(const E: TEntryStruct1): String;
  begin
    Result := IntToStr(E.Position) + '|' + E.Filename;
  end;

  // the first of Map[I] that ends after Position (they are in order)
  function FirstAfter(Position: Int64): Integer;
  var
    L, H, M: Integer;
  begin
    L := 0;
    H := Length(Map[I].Entries);
    while L < H do
    begin
      M := (L + H) div 2;
      if Map[I].Entries[M].Position + Map[I].Entries[M].Size > Position then
        H := M
      else
        L := M + 1;
    end;
    Result := L;
  end;

  function Fits(const E: TEntryStruct1): Boolean;
  var
    N, X: Integer;
    Same, Over: Boolean;
    Listed, NewFile: String;
    Size: Int64;
    State: TPlaceState;
  begin
    NoFile := False;
    Same := False;
    Over := False;
    N := FirstAfter(E.Position);
    while (N < Length(Map[I].Entries)) and
      (Map[I].Entries[N].Position < E.Position + E.Size) do
    begin
      if Place(Map[I].Entries[N]) = Place(E) then
        // Shorter: replace, of what an earlier replace wrote there. Longer: the
        // older versions listed only the part they compared.
        Same := (Map[I].Entries[N].Size = E.Size) or
          ((Map[I].Entries[N].Size < E.Size) and (Cmd = 'replace')) or
          ((Map[I].Entries[N].Size > E.Size) and IsDoubtful(E))
      else
        Over := True;
      Inc(N);
    end;
    // All the places of a file are found at once: one more is another file, or
    // another version. (Older versions missed some.)
    if IsCompared(E) and Moved.ContainsKey(E.Filename) then
      Over := True;
    if Same and not Over then
      exit(True);
    Listed := '';
    NewFile := '';
    if Index.TryGetValue(E.Filename, X) then
    begin
      Listed := Scanner.Files[X];
      if Length(NewFiles) > 0 then
        NewFile := NewFiles[X];
    end;
    State := PlaceState(FStream, E, Listed, NewFile);
    if Over then
      // both are true of the file as it is. (Not after a replace: what is there
      // may be what it wrote, and the map means the one before.)
      Result := (State = psFile) and (Cmd <> 'replace')
    else
    begin
      // Something else there, and the file nowhere else: an earlier replace
      // wrote it, or it is another version; the files do not tell which.
      Result := (State <> psOther) or (E.Position <= FStream.Size - E.Size);
      if (State = psOther) and Result then
      begin
        // erase does not go on without the file that decode would need: an
        // update that dropped it would be spoiled, and a new map costs nothing
        if Cmd = 'erase' then
        begin
          Size := -1;
          if Listed <> '' then
            Size := FileSize(Listed);
          NoFile := (Size <> E.Size) and not ((Size > E.Size) and
            IsDoubtful(E));
          Result := not NoFile;
        end;
        // (find of one folder and then another on one map is no news)
        if (Cmd <> 'find') or (Listed <> '') then
          Inc(Unknown);
      end;
    end;
  end;

  procedure Check(const F: TMapFile);
  var
    N: Integer;
  begin
    for N := 0 to High(F.Entries) do
      if not Fits(F.Entries[N]) then
        // find changes nothing, and extract takes the last one of a name
        if Cmd = 'find' then
        begin
          WriteLine(Format('warning: the map %s does not fit %s as it is now ' +
            '(%s at %d): it is of another version too, or was changed since: ' +
            'do not use it to decode', [Path, Map[I].Name,
            F.Entries[N].Filename, F.Entries[N].Position]));
          exit;
        end
        else if NoFile then
          raise Exception.CreateFmt('%s: the map %s lists %s (%d bytes) at %d ' +
            'of %s, and it is not in the folder given, so there is no telling ' +
            'if the map fits: give another name for the map, or the folder ' +
            'with all its files. Nothing was changed', [Cmd, Path,
            F.Entries[N].Filename, F.Entries[N].Size, F.Entries[N].Position,
            Map[I].Name])
        else
          raise Exception.CreateFmt('%s: the map %s does not fit %s as it is ' +
            'now (%s at %d): it is of another version, or was changed since; ' +
            'give another name. Nothing was changed', [Cmd, Path, Map[I].Name,
            F.Entries[N].Filename, F.Entries[N].Position]);
  end;

  function IsOf(const F: TMapFile): Boolean;
  begin
    Result := (Length(F.Name) = Length(Map[I].Name)) and
      SameFileName(F.Name, Map[I].Name);
  end;

begin
  Old := LoadMap(Cmd, Path);
  if Length(Old) = 0 then
    exit;
  Unknown := 0;
  Places := nil;
  Moved := nil;
  Index := TDictionary<String, Integer>.Create;
  try
    Places := TDictionary<String, Boolean>.Create;
    Moved := TDictionary<String, Boolean>.Create;
    for I := 0 to High(Scanner.Names) do
      Index.AddOrSetValue(Scanner.Names[I], I);
    for I := 0 to High(Map) do
    begin
      if Length(Map[I].Entries) = 0 then
        continue;
      Places.Clear;
      Moved.Clear;
      for J := 0 to High(Old) do
        if IsOf(Old[J]) then
          for K := 0 to High(Old[J].Entries) do
            Places.AddOrSetValue(Place(Old[J].Entries[K]), True);
      if Places.Count = 0 then
        continue;
      for J := 0 to High(Map[I].Entries) do
        if not Places.ContainsKey(Place(Map[I].Entries[J])) then
          Moved.AddOrSetValue(Map[I].Entries[J].Filename, True);
      FStream := TInputFile.Create(Big[I], fmShareDenyNone);
      try
        for J := 0 to High(Old) do
          if IsOf(Old[J]) then
            Check(Old[J]);
      finally
        FStream.Free;
      end;
    end;
    if Unknown > 0 then
      WriteLine(Format('warning: the map %s already had %d places with ' +
        'something else in them now: right if an earlier replace wrote it. If ' +
        'not, the map is of another version and decode will spoil the file: ' +
        'start again from a copy, with another map name', [Path, Unknown]));
  finally
    Index.Free;
    Places.Free;
    Moved.Free;
  end;
end;

procedure SayFound(const Cmd, Input: String; Scanner: TScanner;
  const Found: TArray<TArray<TFound>>; const IfNone: String);
var
  I, J, N, Places: Integer;
  Seen: TArray<Boolean>;
begin
  SetLength(Seen, Length(Scanner.Files));
  for I := 0 to High(Seen) do
    Seen[I] := False;
  N := 0;
  Places := 0;
  for I := 0 to High(Found) do
    for J := 0 to High(Found[I]) do
    begin
      if not Seen[Found[I][J].Index] then
        Inc(N);
      Seen[Found[I][J].Index] := True;
      Inc(Places);
    end;
  if Places = 0 then
    WriteLine(Format('%s: nothing found: none of the %d files is in %s; %s',
      [Cmd, Length(Seen), Input, IfNone]))
  else
    WriteLine(Format('%s: %d of %d files found in %s, in %d places',
      [Cmd, N, Length(Seen), Input, Places]));
end;

end.
