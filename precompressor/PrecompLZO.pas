unit PrecompLZO;

interface

uses
  LZODLL,
  Utils,
  PrecompUtils,
  SysUtils, Classes, Math;

var
  Codec: TPrecompressor;

implementation

const
  LZOCodecs: array of PChar = ['lzo1x', 'lzo2a', 'lzo1c'];
  CODEC_COUNT = 3;
  LZO1X_CODEC = 0;
  LZO2A_CODEC = 1;
  LZO1C_CODEC = 2;

const
  L_MAXSIZE = 16 * 1024 * 1024;
  L_WORKMEM = 524288;
  LZO1X_999 = 999;
  LZO2A_999 = 999;
  LZO1C_999 = 999;
  // 0.9.9ao: LZO1X's fast compressors, past the 999's levels 1..9 in the
  // option's level bits: 10.. = this list, whose numbers are the variant
  LZO1X_FAST: array [0 .. 3] of Integer = (1, 15, 11, 12);
  LZO1X_FASTLEVEL = 10;
  LZO1X_AHEAD = 1024; // how far a better start is looked for

var
  SOList: array of array [0 .. CODEC_COUNT - 1] of TSOList;
  WrkMem: array of Pointer;
  LZO1XVariant: Integer = LZO1X_999;
  LZO2AVariant: Integer = LZO2A_999;
  LZO1CVariant: Integer = LZO1C_999;
  CodecAvailable, CodecEnabled: TArray<Boolean>;
  LMaxSize: Integer = L_MAXSIZE;

type
  PLZOSI = ^TLZOSI;

  TLZOSI = record
    CSize, DSize: Integer;
  end;

  // the end mark the last search found, for the next positions: From..At has
  // no other (addresses; At = nil, none up to the end of the data). Without
  // it every position looked for the same mark again, megabytes away.
  TLZOMark = record
    From, At: PByte;
    Valid: Boolean;
  end;

var
  LZOSB: array of Byte = [$11, $00, $00];

// LZO1X as LZO's lzo1x_1, _1_15, _1_11, _1_12 (Level 10..13) or lzo1x_999
// with that level (1..9); 0 if it failed or there is no such compressor (a
// user's own library, -lzo, may lack some).
function LZO1XCompress(Input: Pointer; Size: NativeUInt; Buffer, Work: Pointer;
  Level: Integer): NativeUInt;
var
  Res: Integer;
begin
  Result := Size;
  Res := -1;
  case Level of
    1 .. 9:
      if Assigned(lzo1x_999_compress_level) then
        Res := lzo1x_999_compress_level(Input, Size, Buffer, @Result, Work, nil,
          0, nil, Level);
    10:
      if Assigned(lzo1x_1_compress) then
        Res := lzo1x_1_compress(Input, Size, Buffer, @Result, Work);
    11:
      if Assigned(lzo1x_1_15_compress) then
        Res := lzo1x_1_15_compress(Input, Size, Buffer, @Result, Work);
    12:
      if Assigned(lzo1x_1_11_compress) then
        Res := lzo1x_1_11_compress(Input, Size, Buffer, @Result, Work);
    13:
      if Assigned(lzo1x_1_12_compress) then
        Res := lzo1x_1_12_compress(Input, Size, Buffer, @Result, Work);
  end;
  if Res <> 0 then
    Result := 0;
end;

// the variant (999, or 1, 11, 12, 15) of a level of the search
function LZO1XVariantOf(Level: Integer): Integer;
begin
  if Level >= LZO1X_FASTLEVEL then
    Result := LZO1X_FAST[Level - LZO1X_FASTLEVEL]
  else
    Result := LZO1X_999;
end;

// v1, v11, v12, v15: its level in the search; 0 for any other
function LZO1XFastLevel(const V: String): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := Low(LZO1X_FAST) to High(LZO1X_FAST) do
    if V = LZO1X_FAST[I].ToString then
      Result := LZO1X_FASTLEVEL + I;
end;

function LZO1XParams(Level: Integer): String;
begin
  if Level >= LZO1X_FASTLEVEL then
    Result := 'v' + LZO1XVariantOf(Level).ToString
  else
    Result := 'l' + Level.ToString + ':v' + LZO1X_999.ToString;
end;

// 0.9.9ap: where the LZO1X stream that would start at P ends (the offset from
// Base after its end mark), 0 if it is none: it takes a match from before its
// start, unpacks to more than MaxOut, runs into the end of the data at Last or
// ends in other bytes than the compressors' 11 00 00. Only the tokens are
// followed, nothing is unpacked: unpacking each start again up to every end
// mark on its way took minutes in textures. Two starts whose tokens meet go
// the same way from there on, so what a walk finds is remembered at one token
// in each cell of the data (Walk): where it ends, how much it unpacks from
// there, and how much has to be unpacked before it (Need) for its matches.
const
  LWALK_CELLS = 1 shl 17; // at most this many, of 32 bytes or more each
  LWALK_WAYS = 2;         // walks remembered in each
  LWALK_SHORT = 32;       // tokens: a shorter walk is not worth remembering

type
  TLZOCell = record
    Key: Cardinal; // offset in the cell * 4 + kind of state + 1; 0: free
    EndAt: Integer; // 0: none; -1: not known, Need and Rest are at least that
    Need, Rest: Integer;
  end;

  TLZOStep = record
    Cell: Integer;
    Key: Cardinal;
    Done, Need: Integer; // unpacked before it; most a match after it lacks
  end;

  TLZOWalk = record
    Shift: Integer; // 0: not made yet
    Cells: array of array [0 .. LWALK_WAYS - 1] of TLZOCell;
    Path: array of TLZOStep;
  end;

function LZO1XEnd(Base, P, Last: PByte; MaxOut: Integer;
  var Walk: TLZOWalk): NativeInt;
const
  NONE = Low(Integer) div 2;
var
  T, State, Lits, N, I, W, C, Tokens: Integer;
  Len, Off, Done: NativeInt;
  K: Cardinal;
  EndAt, WalkNeed, Total: Integer;
  Known: TLZOCell;

  // a length in more bytes: each zero is 255, up to one that is not
  function More(var L: NativeInt): Boolean;
  begin
    while (P < Last) and (P^ = 0) and (L <= MaxOut) do
    begin
      Inc(L, 255);
      Inc(P);
    end;
    Result := (P < Last) and (L <= MaxOut);
    if Result then
    begin
      Inc(L, P^);
      Inc(P);
    end;
  end;

begin
  Result := 0;
  if P >= Last then
    exit;
  if Walk.Shift = 0 then
  begin
    Walk.Shift := 5;
    while (Last - Base) shr Walk.Shift >= LWALK_CELLS do
      Inc(Walk.Shift);
    SetLength(Walk.Cells, (Last - Base) shr Walk.Shift + 1);
    SetLength(Walk.Path, Length(Walk.Cells));
  end;
  N := 0;
  Tokens := 0;
  Done := 0;
  State := 0;
  EndAt := 0;
  WalkNeed := NONE; // what a token met before lacks
  Total := 0;
  if P^ > 17 then
  begin
    T := P^ - 17;
    Inc(P);
    if Last - P < T + 3 then
      exit;
    Inc(P, T);
    Done := T;
    State := Min(T, 4);
  end;
  while True do
  begin
    if Done > MaxOut then
    begin
      // from this start, not from every one
      EndAt := -1;
      Total := Done;
      break;
    end;
    Inc(Tokens);
    C := (P - Base) shr Walk.Shift;
    K := Cardinal((P - Base) and (NativeInt(1) shl Walk.Shift - 1)) * 4 +
      Cardinal(Ord(State > 0) + Ord(State = 4)) + 1;
    W := -1;
    for I := 0 to LWALK_WAYS - 1 do
      if Walk.Cells[C][I].Key = K then
      begin
        W := I;
        break;
      end;
    if W >= 0 then
    begin
      Known := Walk.Cells[C][W];
      if (Known.EndAt >= 0) or (Done < Known.Need) or
        (Done + Known.Rest > MaxOut) then
      begin
        EndAt := Known.EndAt;
        Total := Done + Known.Rest;
        WalkNeed := Known.Need - Integer(Done);
        if EndAt = 0 then
          WalkNeed := NONE
        else if (EndAt < 0) or (WalkNeed > 0) or (Total > MaxOut) then
          Result := 0
        else
          Result := EndAt;
        break;
      end;
    end;
    // the last token of each cell: walks that met are together there
    if (N = 0) or (Walk.Path[N - 1].Cell <> C) then
    begin
      Inc(N);
      Walk.Path[N - 1].Need := NONE;
    end
    else if N > 1 then
    begin
      Walk.Path[N - 2].Need := Max(Walk.Path[N - 2].Need,
        Walk.Path[N - 1].Need);
      Walk.Path[N - 1].Need := NONE;
    end
    else
      Walk.Path[0].Need := NONE;
    with Walk.Path[N - 1] do
    begin
      Cell := C;
      Key := K;
    end;
    Walk.Path[N - 1].Done := Done;
    if Last - P < 3 then
      break;
    T := P^;
    Inc(P);
    if T < 16 then
    begin
      if State = 0 then
      begin
        Len := T;
        if T = 0 then
        begin
          Len := 15;
          if not More(Len) then
            break;
        end;
        Inc(Len, 3);
        if Last - P < Len + 3 then
          break;
        Inc(P, Len);
        Inc(Done, Len);
        State := 4;
        continue;
      end;
      Lits := T and 3;
      Off := 1 + T shr 2 + NativeInt(P^) shl 2;
      Len := 2;
      if State = 4 then
      begin
        Inc(Off, 2048);
        Len := 3;
      end;
      Inc(P);
    end
    else if T >= 64 then
    begin
      Lits := T and 3;
      Off := 1 + (T shr 2) and 7 + NativeInt(P^) shl 3;
      Len := T shr 5 + 1;
      Inc(P);
    end
    else
    begin
      if T >= 32 then
        W := 31
      else
        W := 7;
      Len := T and W;
      if Len = 0 then
      begin
        Len := W;
        if not More(Len) then
          break;
      end;
      Inc(Len, 2);
      if Last - P < 2 then
        break;
      Lits := P^ and 3;
      Off := P^ shr 2 + NativeInt(P[1]) shl 6;
      if T >= 32 then
        Inc(Off)
      else
      begin
        Inc(Off, (T and 8) shl 11);
        if Off = 0 then
        begin
          // an end: the compressors' own only
          if (T = $11) and (P^ = 0) then
          begin
            EndAt := P + 2 - Base;
            Result := EndAt;
            Total := Done;
          end;
          break;
        end;
        Inc(Off, 16384);
      end;
      Inc(P, 2);
    end;
    I := Off - Done;
    Walk.Path[N - 1].Need := Max(Walk.Path[N - 1].Need, I);
    if I > 0 then
    begin
      EndAt := -1;
      Total := Done;
      break;
    end;
    Inc(Done, Len);
    State := Lits;
    if Lits > 0 then
    begin
      if Last - P < Lits + 3 then
        break;
      Inc(P, Lits);
      Inc(Done, Lits);
    end;
  end;
  if Tokens < LWALK_SHORT then
    exit;
  // backwards: what each remembered token needs is what those after it lack
  for I := N - 1 downto 0 do
    with Walk.Path[I] do
    begin
      Need := Max(Need, WalkNeed);
      WalkNeed := Need;
      // its own place, or the first one, and the oldest goes
      W := 0;
      while (W < LWALK_WAYS) and (Walk.Cells[Cell][W].Key <> Key) do
        Inc(W);
      if W = LWALK_WAYS then
      begin
        for W := LWALK_WAYS - 1 downto 1 do
          Walk.Cells[Cell][W] := Walk.Cells[Cell][W - 1];
        W := 0;
      end;
      Walk.Cells[Cell][W].Key := Key;
      Walk.Cells[Cell][W].EndAt := EndAt;
      Walk.Cells[Cell][W].Need := Max(0, Need + Done);
      Walk.Cells[Cell][W].Rest := Total - Done;
    end;
end;

function GetLZO1XSI(InBuff: Pointer; InSize: Integer; OutBuff: Pointer;
  OutSize: Integer; StreamInfo: PLZOSI; var Mark: TLZOMark; Base: PByte;
  var Walk: TLZOWalk): Boolean;
const
  MinSize = 256;
var
  OSize: NativeUInt;
  Pos, EndAt: NativeInt;

  // the first end mark at offset Start or after it
  function NextMark(Start: NativeInt): Boolean;
  var
    P: PByte;
  begin
    P := PByte(InBuff) + Start;
    if not (Mark.Valid and (P >= Mark.From) and
      ((Mark.At = nil) or (P <= Mark.At))) then
    begin
      Mark.Valid := True;
      Mark.From := P;
      Mark.At := nil;
      if BinarySearch(InBuff, Start, InSize, @LZOSB[0], Length(LZOSB), Pos)
      then
        Mark.At := PByte(InBuff) + Pos;
    end;
    Result := Mark.At <> nil;
    if Result then
      Pos := Mark.At - PByte(InBuff);
  end;

begin
  Result := False;
  // zeros: data, not a stream (two: one that starts with 273 literals or more)
  if (InSize <= MinSize) or ((PWord(InBuff)^ = 0) and
    (PByte(InBuff)[2] = 0)) then
    exit;
  // a stream ends at a mark past MinSize: with none left there is nothing to
  // decode
  if (InSize <= MinSize) or not NextMark(MinSize) then
    exit;
  EndAt := LZO1XEnd(Base, InBuff, PByte(InBuff) + InSize, OutSize, Walk);
  if EndAt = 0 then
    exit;
  Dec(EndAt, PByte(InBuff) - Base);
  if EndAt < MinSize + Length(LZOSB) then
    exit;
  OSize := OutSize;
  if lzo1x_decompress_safe(InBuff, EndAt, OutBuff, @OSize) <> 0 then
    exit;
  StreamInfo^.CSize := EndAt;
  StreamInfo^.DSize := OSize;
  Result := True;
end;

// Does a stream of the compressors of levels First..Last start at P? They go
// forward and never look back at what they wrote, so the first bytes unpacked,
// packed again, give the first bytes of the stream; all but the end, where the
// cut changes the last matches. Three quarters of them have to be the same: a
// long run of literals inside a stream can pass for a start, and its own bytes
// alone are more than a few. Work: LPROBE_WORK bytes.
const
  LPROBE_OUT = 4096;
  LPROBE_BACK = LPROBE_OUT * 2; // where the packed bytes go
  LPROBE_WORK = LPROBE_BACK * 2 + 524288; // lzo1x_999 takes the most
  LPROBE_SAME = 24;

function LZO1XStart(P: PByte; Size: NativeInt; Work: PByte;
  First, Last: Integer): Boolean;
var
  I, Res: Integer;
  N, C, S, Need: NativeUInt;
begin
  Result := False;
  N := LPROBE_OUT;
  Res := lzo1x_decompress_safe(P, Min(Size, LPROBE_BACK), Work, @N);
  // whole (-8: with more bytes after it), or cut by the room given to it (-5)
  // or the bytes (-4)
  if (Res <> 0) and (Res <> -8) and (Res <> -5) and (Res <> -4) then
    exit;
  if (N < 256) or (N > LPROBE_OUT) then
    exit;
  for I := First to Last do
  begin
    C := LZO1XCompress(Work, N, Work + LPROBE_BACK, Work + LPROBE_BACK * 2, I);
    // a whole one no smaller than what it holds: only literals, which any
    // place inside a stream may look like
    if (C < LPROBE_SAME + 8) or (((Res = 0) or (Res = -8)) and (C >= N)) then
      continue;
    Need := Max(LPROBE_SAME, C - C div 4);
    if NativeUInt(Size) < Need then
      continue;
    S := 0;
    while (S < Need) and (P[S] = Work[LPROBE_BACK + S]) do
      Inc(S);
    if S = Need then
      exit(True);
  end;
end;

function LZO1XFastStart(P: PByte; Size: NativeInt; Work: PByte): Boolean;
begin
  Result := LZO1XStart(P, Size, Work, LZO1X_FASTLEVEL,
    LZO1X_FASTLEVEL + High(LZO1X_FAST));
end;

// Can the 273 literals or more of a start with two zeros be at P? Not if they
// repeat a few bytes: the compressor would have written a match (a plain
// colour, 00 00 41 00 00 41...)
function LZO1XLiterals(P: PByte): Boolean;
var
  D, I: Integer;
begin
  for D := 1 to 16 do
  begin
    I := 0;
    while (I < 32) and (P[3 + I] = P[3 + I + D]) do
      Inc(I);
    if I = 32 then
      exit(False);
  end;
  Result := True;
end;

function LZOInit(Command: PChar; Count: Integer; Funcs: PPrecompFuncs): Boolean;
var
  I: Integer;
  Options: TArray<Integer>;
  S: String;
  X, Y: Integer;
begin
  Result := True;
  SetLength(SOList, Count);
  SetLength(WrkMem, Count);
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y] := TSOList.Create([], TSOMethod.MTF);
  for X := Low(CodecAvailable) to High(CodecAvailable) do
  begin
    CodecAvailable[X] := False;
    CodecEnabled[X] := False;
  end;
  for X := Low(CodecAvailable) to High(CodecAvailable) do
    CodecAvailable[X] := LZODLL.DLLLoaded;
  X := 0;
  while Funcs^.GetCodec(Command, X, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, X, False);
    if (CompareText(S, LZOCodecs[LZO1X_CODEC]) = 0) and LZODLL.DLLLoaded then
    begin
      CodecEnabled[LZO1X_CODEC] := True;
      // v999: that family only (levels 1..9); v1, v11, v12, v15: only that one
      S := Funcs^.GetParam(Command, X, 'v');
      if (S = '999') or (LZO1XFastLevel(S) > 0) then
        for I := Low(SOList) to High(SOList) do
          if S = '999' then
            SOList[I][LZO1X_CODEC].Update([1, 2, 3, 4, 5, 6, 7, 8, 9], True)
          else
            SOList[I][LZO1X_CODEC].Update([LZO1XFastLevel(S)], True);
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        for I := Low(SOList) to High(SOList) do
          SOList[I][LZO1X_CODEC].Update
            ([StrToInt(Funcs^.GetParam(Command, X, 'l'))], True);
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
    end
    else if (CompareText(S, LZOCodecs[LZO2A_CODEC]) = 0) and LZODLL.DLLLoaded
    then
    begin
      CodecEnabled[LZO2A_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'v') = '999' then
        LZO2AVariant := 999;
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
    end
    else if (CompareText(S, LZOCodecs[LZO1C_CODEC]) = 0) and LZODLL.DLLLoaded
    then
    begin
      CodecEnabled[LZO1C_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'v') = '999' then
        LZO1CVariant := 999;
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
    end;
    Inc(X);
  end;
  if CodecAvailable[LZO1X_CODEC] then
  begin
    for X := Low(WrkMem) to High(WrkMem) do
      WrkMem[X] := nil;
  end;
  SetLength(Options, 0);
  // the fast ones first: they are the common ones, and cost a tenth
  for I := LZO1X_FASTLEVEL to LZO1X_FASTLEVEL + High(LZO1X_FAST) do
    Insert(I, Options, Length(Options));
  for I := 1 to 9 do
    Insert(I, Options, Length(Options));
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZO1X_CODEC].Count = 0 then
      SOList[X, LZO1X_CODEC].Update(Options);
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZO2A_CODEC].Count = 0 then
      SOList[X, LZO2A_CODEC].Update([1]);
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZO1C_CODEC].Count = 0 then
      SOList[X, LZO1C_CODEC].Update([1]);
end;

procedure LZOFree(Funcs: PPrecompFuncs);
var
  X, Y: Integer;
begin
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y].Free;
  if CodecAvailable[LZO1X_CODEC] then
  begin
    for X := Low(WrkMem) to High(WrkMem) do
      if Assigned(WrkMem[X]) then
        FreeMemory(WrkMem[X]);
  end;
end;

function LZOParse(Command: PChar; Option: PInteger;
  Funcs: PPrecompFuncs): Boolean;
var
  S: String;
  I: Integer;
begin
  Result := False;
  Option^ := 0;
  I := 0;
  while Funcs^.GetCodec(Command, I, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, I, False);
    if (CompareText(S, LZOCodecs[LZO1X_CODEC]) = 0) and LZODLL.DLLLoaded then
    begin
      SetBits(Option^, LZO1X_CODEC, 0, 3);
      SetBits(Option^, LZO1XVariant, 7, 12);
      if Funcs^.GetParam(Command, I, 'l') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'l')), 3, 4)
      else if LZO1XFastLevel(Funcs^.GetParam(Command, I, 'v')) > 0 then
      begin
        SetBits(Option^, LZO1XFastLevel(Funcs^.GetParam(Command, I, 'v')), 3, 4);
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'v')), 7, 12);
      end;
      Result := True;
    end
    else if (CompareText(S, LZOCodecs[LZO2A_CODEC]) = 0) and LZODLL.DLLLoaded
    then
    begin
      SetBits(Option^, LZO2A_CODEC, 0, 3);
      SetBits(Option^, LZO2AVariant, 7, 12);
      if Funcs^.GetParam(Command, I, 'v') = '999' then
        SetBits(Option^, 999, 7, 12);
      Result := True;
    end
    else if (CompareText(S, LZOCodecs[LZO1C_CODEC]) = 0) and LZODLL.DLLLoaded
    then
    begin
      SetBits(Option^, LZO1C_CODEC, 0, 3);
      SetBits(Option^, LZO1CVariant, 7, 12);
      if Funcs^.GetParam(Command, I, 'v') = '999' then
        SetBits(Option^, 999, 7, 12);
      Result := True;
    end;
    Inc(I);
  end;
end;

procedure LZOScan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  Buffer: PByte;
  X: Integer;
  Res: NativeUInt;
  Pos: NativeInt;
  LZOSI: TLZOSI;
  SI: _StrInfo1;
  Mark: TLZOMark;
  Work: Pointer;
  Walk: TLZOWalk;
  Ahead, Found, Misses: NativeInt;
begin
  if BoolArray(CodecEnabled, False) then
    exit;
  Work := nil;
  Walk.Shift := 0;
  try
    Buffer := Funcs^.Allocator(Instance, LMaxSize);
    Pos := 0;
    Mark.Valid := False;
    Misses := 0;
    while Pos < Size do
    begin
      // two zeros start a stream only if one of the compressors gives it: they
      // are more often the end of a size before one
      if (SizeEx - Pos > LPROBE_SAME) and (PWord(Input + Pos)^ = 0) then
      begin
        if Work = nil then
          GetMem(Work, LPROBE_WORK);
        // cheap checks first: no end mark ahead, literals no compressor
        // leaves; and in data full of such starts, one try each 512 bytes
        if (Input[Pos + 2] = 0) or (SizeEx - Pos < 256) or
          (Mark.Valid and (Mark.At = nil) and (Input + Pos >= Mark.From)) or
          (Misses > 256 + Pos div 512) or not LZO1XLiterals(Input + Pos) then
        begin
          Inc(Pos);
          continue;
        end;
        if not LZO1XFastStart(Input + Pos, SizeEx - Pos, Work) then
        begin
          Inc(Misses);
          Inc(Pos);
          continue;
        end;
      end;
      if GetLZO1XSI(Input + Pos, SizeEx - Pos, Buffer, LMaxSize, @LZOSI, Mark,
        Input, Walk) then
      begin
        // bytes before a stream (a header, a size) may unpack too and run into
        // it: a start a little further on that a compressor gives is the right
        // one, unless one of them gives this one
        if Work = nil then
          GetMem(Work, LPROBE_WORK);
        if not LZO1XFastStart(Input + Pos, SizeEx - Pos, Work) and
          not LZO1XStart(Input + Pos, SizeEx - Pos, Work, 1, 9) then
        begin
          Found := 0;
          for Ahead := 1 to Min(LZO1X_AHEAD, Min(Size - Pos, LZOSI.CSize) - 1) do
            if LZO1XFastStart(Input + Pos + Ahead, SizeEx - Pos - Ahead, Work)
            then
            begin
              Found := Ahead;
              break;
            end;
          if Found > 0 then
          begin
            if GetLZO1XSI(Input + Pos + Found, SizeEx - Pos - Found, Buffer,
              LMaxSize, @LZOSI, Mark, Input, Walk) then
              Inc(Pos, Found)
            else
              GetLZO1XSI(Input + Pos, SizeEx - Pos, Buffer, LMaxSize, @LZOSI,
                Mark, Input, Walk);
          end;
        end;
        Output(Instance, Buffer, LZOSI.DSize);
        SI.Position := Pos;
        SI.OldSize := LZOSI.CSize;
        SI.NewSize := LZOSI.DSize;
        SI.Resource := 0;
        SI.Option := 0;
        SetBits(SI.Option, LZO1X_CODEC, 0, 3);
        SetBits(SI.Option, LZO1XVariant, 7, 12);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(LZOCodecs[GetBits(SI.Option, 0, 3)], SI.Position,
          SI.OldSize, SI.NewSize);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, LZOSI.CSize);
        continue;
      end;
      Inc(Pos);
    end;
  finally
    if Work <> nil then
      FreeMem(Work);
  end;
end;

function LZOScan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  X: Integer;
  Res: NativeUInt;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if StreamInfo^.OldSize <= 0 then
    exit;
  Res := Max(StreamInfo^.NewSize, LMaxSize);
  Buffer := Funcs^.Allocator(Instance, Res);
  // lzo fix: the idiom "not lzoCall(...) = 0" parses (due to 'not' precedence)
  // as (not result)=0, which only catches error code -1 and lets other errors
  // through (-4/-5/-7...). The correct form is "lzoCall(...) <> 0".
  case X of
    LZO1X_CODEC:
      if lzo1x_decompress_safe(Input, StreamInfo^.OldSize, Buffer, @Res) <> 0
      then
        Res := 0;
    LZO2A_CODEC:
      if lzo2a_decompress_safe(Input, StreamInfo^.OldSize, Buffer, @Res) <> 0
      then
        Res := 0;
    LZO1C_CODEC:
      if lzo1c_decompress_safe(Input, StreamInfo^.OldSize, Buffer, @Res) <> 0
      then
        Res := 0;
  end;
  if Res > StreamInfo^.OldSize then
  begin
    Output(Instance, Buffer, Res);
    StreamInfo^.NewSize := Res;
    Funcs^.LogScan2(LZOCodecs[GetBits(StreamInfo^.Option, 0, 3)],
      StreamInfo^.OldSize, StreamInfo^.NewSize);
    Result := True;
  end;
end;

function LZOProcess(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Params: String;
  I: Integer;
  X: Integer;
  Res1: NativeUInt;
  Res2: NativeUInt;
  Skip999: Boolean;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  // lzo fix: lzo*_compress does NOT bound the output -> reserve the LZO
  // worst case (n + n/16 + 64 + 3) to avoid an overrun on poorly compressible
  // payloads.
  Buffer := Funcs^.Allocator(Instance, StreamInfo^.NewSize +
    (StreamInfo^.NewSize shr 3) + 67 { lzo2a: n + n/8 + 64 at worst });
  // 0.9.9ap: other data that happens to unpack unpacks to less than twice its
  // size, and LZO1X's fastest compressor makes it 2.5 times smaller: no level
  // of lzo1x_999, the slow ones, gives back what was there. In 18,000 samples
  // that packed to half or more none left over 1.7 times what the fastest did;
  // in plainer data (flat images) level 1 leaves 7 times that, so not there.
  // The other fast ones can leave 4 times that and are always tried. Always
  // against the same one, never the first of SOList: its order is each
  // thread's, and the .ytp would change with -t
  Skip999 := False;
  if (X = LZO1X_CODEC) and (StreamInfo^.Status < TStreamStatus.Predicted) then
  begin
    if not Assigned(WrkMem[Instance]) then
      WrkMem[Instance] := GetMemory(L_WORKMEM);
    Res1 := LZO1XCompress(NewInput, StreamInfo^.NewSize, Buffer,
      WrkMem[Instance], LZO1X_FASTLEVEL);
    Skip999 := (Res1 > 0) and (Int64(StreamInfo^.OldSize) * 2 >=
      StreamInfo^.NewSize) and (Int64(Res1) * 5 div 2 + 64 <
      StreamInfo^.OldSize);
  end;
  SOList[Instance][X].Index := 0;
  while SOList[Instance][X].Get(I) >= 0 do
  begin
    if Skip999 and (I < LZO1X_FASTLEVEL) then
      continue;
    if StreamInfo^.Status >= TStreamStatus.Predicted then
    begin
      if GetBits(StreamInfo^.Option, 3, 4) <> I then
        continue;
      if (StreamInfo^.Status = TStreamStatus.Database) and
        (GetBits(StreamInfo^.Option, 31, 1) = 0) then
      begin
        Res1 := StreamInfo^.OldSize;
        Result := True;
      end;
    end;
    Params := '';
    if not Assigned(WrkMem[Instance]) then
      WrkMem[Instance] := GetMemory(L_WORKMEM);
    Res1 := StreamInfo^.NewSize;
    case X of
      LZO1X_CODEC:
        begin
          Params := LZO1XParams(I);
          if not Result then
            Res1 := LZO1XCompress(NewInput, StreamInfo^.NewSize, Buffer,
              WrkMem[Instance], I);
        end;
      LZO2A_CODEC:
        case GetBits(StreamInfo^.Option, 7, 12) of
          LZO2A_999:
            begin
              Params := 'v' + GetBits(StreamInfo^.Option, 7, 12).ToString;
              if not Result then
                if lzo2a_999_compress(NewInput, StreamInfo^.NewSize, Buffer,
                  @Res1, WrkMem[Instance]) <> 0 then
                  Res1 := 0;
            end;
        end;
      LZO1C_CODEC:
        case GetBits(StreamInfo^.Option, 7, 12) of
          LZO1C_999:
            begin
              Params := 'v' + GetBits(StreamInfo^.Option, 7, 12).ToString;
              if not Result then
                if lzo1c_999_compress(NewInput, StreamInfo^.NewSize, Buffer,
                  @Res1, WrkMem[Instance]) <> 0 then
                  Res1 := 0;
            end;
        end;
    end;
    if not Result then
      Result := (Res1 = StreamInfo^.OldSize) and CompareMem(OldInput, Buffer,
        StreamInfo^.OldSize);
    Funcs^.LogProcess(LZOCodecs[GetBits(StreamInfo^.Option, 0, 3)],
      PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize, Res1, Result);
    if Result or (StreamInfo^.Status >= TStreamStatus.Predicted) then
      break;
  end;
  if Result then
  begin
    SetBits(StreamInfo^.Option, I, 3, 4);
    if X = LZO1X_CODEC then
      SetBits(StreamInfo^.Option, LZO1XVariantOf(I), 7, 12);
    SOList[Instance][X].Add(I);
  end;
end;

function LZORestore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Params: String;
  X: Integer;
  Res1: NativeUInt;
  Res2: NativeUInt;
begin
  Result := False;
  X := GetBits(StreamInfo.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  Params := '';
  Buffer := Funcs^.Allocator(Instance, StreamInfo.NewSize +
    (StreamInfo.NewSize shr 3) + 67 { lzo2a: n + n/8 + 64 at worst });
  if not Assigned(WrkMem[Instance]) then
    WrkMem[Instance] := GetMemory(L_WORKMEM);
  Res1 := StreamInfo.NewSize;
  case X of
    LZO1X_CODEC:
      begin
        Params := LZO1XParams(GetBits(StreamInfo.Option, 3, 4));
        Res1 := LZO1XCompress(Input, StreamInfo.NewSize, Buffer,
          WrkMem[Instance], GetBits(StreamInfo.Option, 3, 4));
      end;
    LZO2A_CODEC:
      case GetBits(StreamInfo.Option, 7, 12) of
        LZO2A_999:
          begin
            Params := 'v' + GetBits(StreamInfo.Option, 7, 12).ToString;
            if lzo2a_999_compress(Input, StreamInfo.NewSize, Buffer, @Res1,
              WrkMem[Instance]) <> 0 then
              Res1 := 0;
          end;
      end;
    LZO1C_CODEC:
      case GetBits(StreamInfo.Option, 7, 12) of
        LZO1C_999:
          begin
            Params := 'v' + GetBits(StreamInfo.Option, 7, 12).ToString;
            // lzo fix (0.9.0): lzo1c's restore was calling lzo2a_999_compress
            // (copy/paste bug); the encode side (LZOProcess) uses lzo1c_999_compress
            // -> the bytes never matched and the lzo1c stream never reconstructed.
            // Now symmetric.
            if lzo1c_999_compress(Input, StreamInfo.NewSize, Buffer, @Res1,
              WrkMem[Instance]) <> 0 then
              Res1 := 0;
          end;
      end;
  end;
  Funcs^.LogRestore(LZOCodecs[GetBits(StreamInfo.Option, 0, 3)], PChar(Params),
    StreamInfo.OldSize, StreamInfo.NewSize, Res1, True);
  if Res1 = StreamInfo.OldSize then
  begin
    Output(Instance, Buffer, StreamInfo.OldSize);
    Result := True;
  end;
end;

var
  I: Integer;

initialization

Codec.Names := [];
for I := Low(LZOCodecs) to High(LZOCodecs) do
begin
  Codec.Names := Codec.Names + [LZOCodecs[I]];
  StockMethods.Add(LZOCodecs[I]);
end;
Codec.Initialised := False;
Codec.Init := @LZOInit;
Codec.Free := @LZOFree;
Codec.Parse := @LZOParse;
Codec.Scan1 := @LZOScan1;
Codec.Scan2 := @LZOScan2;
Codec.Process := @LZOProcess;
Codec.Restore := @LZORestore;
SetLength(CodecAvailable, Length(Codec.Names));
SetLength(CodecEnabled, Length(Codec.Names));

end.
