unit PrecompPOA;

// -mpoa: .flac files (0.9.9y) and Ogg ones (0.9.9ao: Vorbis, Opus, FLAC,
// Speex, Theora), whole, through POA (github.com/YadeWira/POA, MIT;
// imports/POADLL.pas). -mflac is the other direction: it turns the WAV
// it finds into FLAC.
//
// The module is where PrecompPackPNG was (removed in 0.9.9a) and, until
// 0.9.9x, PrecompReserved, which held the place: a module's position in the
// Codecs array is stored in every stream header (TStreamHeader.Codec), so
// none may move. No ytool that reads today's .ytp wrote a packPNG stream,
// and one older than 0.9.9y stops with an error at a POA one.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

uses
  POADLL,
  Utils,
  PrecompUtils,
  SysUtils, Math;

var
  Codec: TPrecompressor;

implementation

const
  PoaName: PChar = 'poa';
  FLAC_SIGN = $43614C66; // 'fLaC'
  OGG_SIGN = $5367674F; // 'OggS'
  POA_MAXSIZE = 256 * 1024 * 1024; // what POA's own filter takes
  OGG_MINSIZE = 1024; // a shorter one: a few ms to save a few bytes

var
  CodecEnabled: Boolean = False;
  Crc8Tab: array [0 .. 255] of Byte;
  Crc16Tab: array [0 .. 255] of Word;
  OggCrcTab: array [0 .. 3, 0 .. 255] of Cardinal;

type
  // bits, the high one first, of the N bytes at B; reading past them sets Bad
  TBits = record
    B: PByte;
    N, Pos, Last: Int64; // Pos, Last: in bits
    Bad: Boolean;
    procedure Start(AB: PByte; AN, AByte: Int64);
    function Peek: UInt64; inline; // 57 good bits at least, zeros past the end
    procedure Skip(Count: Int64); inline;
    function Get(Count: Integer): Cardinal; inline; // 1 .. 32
    // Count Rice codes: zeros up to a 1, then Param bits
    procedure SkipRice(Count: Int64; Param: Integer);
  end;

procedure TBits.Start(AB: PByte; AN, AByte: Int64);
begin
  B := AB;
  N := AN;
  Pos := AByte * 8;
  Last := AN * 8;
  Bad := False;
end;

function TBits.Peek: UInt64;
var
  P: Int64;
  I: Integer;
begin
  P := Pos shr 3;
  if P + 8 <= N then
    Result := SwapEndian(PUInt64(B + P)^)
  else
  begin
    Result := 0;
    for I := 0 to 7 do
    begin
      Result := Result shl 8;
      if P + I < N then
        Result := Result or B[P + I];
    end;
  end;
  Result := Result shl (Pos and 7);
end;

procedure TBits.Skip(Count: Int64);
begin
  Inc(Pos, Count);
  if Pos > Last then
    Bad := True;
end;

function TBits.Get(Count: Integer): Cardinal;
begin
  Result := Peek shr (64 - Count);
  Skip(Count);
end;

procedure TBits.SkipRice(Count: Int64; Param: Integer);
var
  V: UInt64;
begin
  while Count > 0 do
  begin
    V := Peek;
    while V = 0 do
    begin
      Inc(Pos, 56);
      if Pos >= Last then
      begin
        Bad := True;
        exit;
      end;
      V := Peek;
    end;
    Inc(Pos, 63 - BsrQWord(V) + 1 + Param);
    Dec(Count);
    if Pos > Last then
    begin
      Bad := True;
      exit;
    end;
  end;
end;

// The size of the FLAC frame at B, 0 if there is none whole within N. There
// is no length in a frame: its subframes are walked without decoding a
// sample, and the frame's two CRCs say whether it was one.
function FlacFrameSize(B: PByte; N: NativeInt; InfoBps: Integer): NativeInt;
const
  BPS: array [0 .. 7] of Integer = (0, 8, 12, -1, 16, 20, 24, 32);
var
  R: TBits;
  BSCode, SRCode, ChCode, Bits, Channels, C, Kind, Order, SBits: Integer;
  Method, PBits, Param, POrder, I, Len, ExtBytes: Integer;
  BlockSize, PSize: Int64;
  Crc8: Byte;
  Crc16: Word;
  Sz, J: NativeInt;
begin
  Result := 0;
  if (N < 10) or (B[0] <> $FF) or (B[1] and $FE <> $F8) then
    exit;
  BSCode := B[2] shr 4;
  SRCode := B[2] and 15;
  ChCode := B[3] shr 4;
  Bits := BPS[(B[3] shr 1) and 7];
  if (BSCode = 0) or (SRCode = 15) or (ChCode > 10) or (Bits < 0) or
    (B[3] and 1 <> 0) then
    exit;
  if Bits = 0 then
    Bits := InfoBps;
  // the frame's or sample's number, as UTF-8 writes one, up to 7 bytes
  case B[4] of
    $00 .. $7F: Len := 1;
    $C0 .. $DF: Len := 2;
    $E0 .. $EF: Len := 3;
    $F0 .. $F7: Len := 4;
    $F8 .. $FB: Len := 5;
    $FC .. $FD: Len := 6;
    $FE: Len := 7;
  else
    exit;
  end;
  ExtBytes := 0;
  if BSCode in [6, 7] then
    ExtBytes := BSCode - 5;
  if SRCode = 12 then
    Inc(ExtBytes)
  else if SRCode in [13, 14] then
    Inc(ExtBytes, 2);
  Sz := 4 + Len + ExtBytes;
  if Sz + 1 > N then
    exit;
  Crc8 := 0;
  for J := 0 to Sz - 1 do
    Crc8 := Crc8Tab[Crc8 xor B[J]];
  if Crc8 <> B[Sz] then
    exit;
  case BSCode of
    1: BlockSize := 192;
    2 .. 5: BlockSize := 576 shl (BSCode - 2);
    6: BlockSize := Int64(B[4 + Len]) + 1;
    7: BlockSize := ((Int64(B[4 + Len]) shl 8) or B[5 + Len]) + 1;
  else
    BlockSize := 256 shl (BSCode - 8);
  end;
  if ChCode < 8 then
    Channels := ChCode + 1
  else
    Channels := 2;

  R.Start(B, N, Sz + 1);
  for C := 0 to Channels - 1 do
  begin
    // the side channel has one bit more
    SBits := Bits;
    if ((ChCode in [8, 10]) and (C = 1)) or ((ChCode = 9) and (C = 0)) then
      Inc(SBits);
    I := R.Get(8);
    if I and $80 <> 0 then
      exit;
    Kind := (I shr 1) and $3F;
    if I and 1 <> 0 then
    begin
      // wasted bits: zeros up to a 1
      repeat
        Dec(SBits);
        if (SBits <= 0) or R.Bad then
          exit;
      until R.Get(1) = 1;
    end;
    case Kind of
      0:
        begin
          R.Skip(SBits);
          continue;
        end;
      1:
        begin
          R.Skip(BlockSize * SBits);
          if R.Bad then
            exit;
          continue;
        end;
      8 .. 12:
        begin
          Order := Kind - 8;
          R.Skip(Int64(Order) * SBits);
        end;
      32 .. 63:
        begin
          Order := Kind - 31;
          R.Skip(Int64(Order) * SBits);
          I := R.Get(4);
          if I = 15 then
            exit;
          R.Skip(5 + Order * (I + 1));
        end;
    else
      exit;
    end;
    if R.Bad or (Order > BlockSize) then
      exit;
    // the residual
    Method := R.Get(2);
    if Method > 1 then
      exit;
    PBits := 4 + Method;
    POrder := R.Get(4);
    PSize := BlockSize shr POrder;
    if (PSize shl POrder <> BlockSize) or (PSize < Order) then
      exit;
    for I := 0 to (1 shl POrder) - 1 do
    begin
      Param := R.Get(PBits);
      if Param = (1 shl PBits) - 1 then // not coded: so many bits each
        R.Skip((PSize - Order) * R.Get(5))
      else
        R.SkipRice(PSize - Order, Param);
      if R.Bad then
        exit;
      Order := 0; // only the first partition is shorter
    end;
  end;
  if R.Bad then
    exit;
  Sz := (R.Pos + 7) shr 3;
  if Sz + 2 > N then
    exit;
  Crc16 := 0;
  for J := 0 to Sz + 1 do
    Crc16 := Word(Crc16 shl 8) xor Crc16Tab[Byte(Crc16 shr 8) xor B[J]];
  if Crc16 = 0 then // over the CRC too
    Result := Sz + 2;
end;

// The size of the FLAC file at B: 'fLaC', STREAMINFO, the other metadata
// blocks, then its frames, up to where there is no other whole one: the
// file's end, or that of the data there is (N; the rest of the file stays as
// it is). POA takes a file cut at any place, so a wrong end costs size, never
// the bytes.
function FlacFileSize(B: PByte; N: NativeInt): NativeInt;
var
  P, F: NativeInt;
  L, Bps, Frames: Integer;
  Final: Boolean;
begin
  Result := 0;
  N := Min(N, POA_MAXSIZE);
  if (N < 42) or (PCardinal(B)^ <> FLAC_SIGN) or (B[4] and $7F <> 0) or
    (B[5] <> 0) or (B[6] <> 0) or (B[7] <> 34) then
    exit;
  Bps := (((B[20] and 1) shl 4) or (B[21] shr 4)) + 1;
  P := 4;
  repeat
    if P + 4 > N then
      exit;
    Final := B[P] and $80 <> 0;
    if B[P] and $7F = $7F then
      exit;
    L := (Integer(B[P + 1]) shl 16) or (Integer(B[P + 2]) shl 8) or B[P + 3];
    Inc(P, 4 + L);
  until Final;
  Frames := 0;
  while P < N do
  begin
    F := FlacFrameSize(B + P, N - P, Bps);
    if F = 0 then
      break;
    Inc(P, F);
    Inc(Frames);
  end;
  if Frames > 0 then
    Result := P;
end;

// The size of the Ogg page at B, 0 if there is none whole within N with the
// right CRC: 'OggS', version 0, flags (2: a stream begins, 4: it ends), its
// position, the stream's number, the page's, the CRC (at 22), and how many
// sizes follow, whose sum is the data.
function OggPageSize(B: PByte; N: NativeInt): NativeInt;
var
  I, L: NativeInt;
  C: Cardinal;
begin
  Result := 0;
  if (N < 27) or (PCardinal(B)^ <> OGG_SIGN) or (B[4] <> 0) or (B[5] > 7) then
    exit;
  L := 27 + B[26];
  if L > N then
    exit;
  for I := 27 to 26 + B[26] do
    Inc(L, B[I]);
  if L > N then
    exit;
  C := 0;
  // the CRC's own bytes count as zeros
  for I := 0 to 21 do
    C := (C shl 8) xor OggCrcTab[0, (C shr 24) xor B[I]];
  for I := 22 to 25 do
    C := (C shl 8) xor OggCrcTab[0, C shr 24];
  I := 26;
  while I + 4 <= L do
  begin
    C := C xor SwapEndian(PCardinal(B + I)^);
    C := OggCrcTab[3, C shr 24] xor OggCrcTab[2, (C shr 16) and $FF] xor
      OggCrcTab[1, (C shr 8) and $FF] xor OggCrcTab[0, C and $FF];
    Inc(I, 4);
  end;
  while I < L do
  begin
    C := (C shl 8) xor OggCrcTab[0, (C shr 24) xor B[I]];
    Inc(I);
  end;
  if C = PCardinal(B + 22)^ then
    Result := L;
end;

// The size of the Ogg file at B, as POA's own filter finds one: from a page
// that begins a stream, whole pages, until each stream begun has ended, or
// up to where there is no other page (the file's end, or that of the data
// there is). One file after another are two.
function OggFileSize(B: PByte; N: NativeInt): NativeInt;
var
  P, L: NativeInt;
  Serials: array of Cardinal;
  Serial: Cardinal;
  I, Open: Integer;
begin
  Result := 0;
  N := Min(N, POA_MAXSIZE);
  if (N < 27) or (B[5] and 2 = 0) then
    exit;
  Serials := nil;
  Open := 0;
  P := 0;
  while P < N do
  begin
    L := OggPageSize(B + P, N - P);
    if L = 0 then
      break;
    Serial := PCardinal(B + P + 14)^;
    I := High(Serials);
    while (I >= 0) and (Serials[I] <> Serial) do
      Dec(I);
    if B[P + 5] and 2 <> 0 then
    begin
      if (I >= 0) or (Length(Serials) >= 64) then
        break; // the same number again: another file
      SetLength(Serials, Length(Serials) + 1);
      I := High(Serials);
      Serials[I] := Serial;
      Inc(Open);
    end
    else if I < 0 then
      break; // of no stream of this file
    if B[P + 5] and 4 <> 0 then
      Dec(Open);
    Inc(P, L);
    if Open <= 0 then
      break;
  end;
  if P >= OGG_MINSIZE then
    Result := P;
end;

// the size of the file POA takes at B, 0 if there is none
function PoaFileSize(B: PByte; N: NativeInt): NativeInt;
begin
  case PCardinal(B)^ of
    FLAC_SIGN:
      Result := FlacFileSize(B, N);
    OGG_SIGN:
      Result := OggFileSize(B, N);
  else
    Result := 0;
  end;
end;

function POAParse(Command: PChar; Option: PInteger;
  Funcs: PPrecompFuncs): Boolean;
var
  I: Integer;
begin
  Result := False;
  Option^ := 0;
  I := 0;
  while Funcs^.GetCodec(Command, I, False) <> '' do
  begin
    if (CompareText(Funcs^.GetCodec(Command, I, False), PoaName) = 0) and
      POADLL.DLLLoaded then
      Result := True;
    Inc(I);
  end;
end;

function POAInit(Command: PChar; Count: Integer; Funcs: PPrecompFuncs): Boolean;
var
  Option: Integer;
begin
  Result := True;
  CodecEnabled := POAParse(Command, @Option, Funcs);
end;

procedure POAFree(Funcs: PPrecompFuncs);
begin
end;

procedure POAScan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  Pos, Y: NativeInt;
  SI: _StrInfo1;
begin
  if not CodecEnabled then
    exit;
  Pos := 0;
  while (Pos < Size) and (Pos + 42 <= SizeEx) do
  begin
    if (PCardinal(Input + Pos)^ = FLAC_SIGN) or
      (PCardinal(Input + Pos)^ = OGG_SIGN) then
    begin
      Y := PoaFileSize(Input + Pos, SizeEx - Pos);
      if Y > 0 then
      begin
        Output(Instance, Input + Pos, Y);
        FillChar(SI, SizeOf(SI), 0);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Y;
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(PoaName, SI.Position, SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, Y);
        continue;
      end;
    end;
    Inc(Pos);
  end;
end;

function POAScan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
begin
  Result := False;
  if (StreamInfo^.OldSize < 42) or
    (PoaFileSize(Input, StreamInfo^.OldSize) <> StreamInfo^.OldSize) then
    exit;
  Output(Instance, Input, StreamInfo^.OldSize);
  StreamInfo^.NewSize := StreamInfo^.OldSize;
  Funcs^.LogScan2(PoaName, StreamInfo^.OldSize, -1);
  Result := True;
end;

function POAProcess(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buf: Pointer;
  Size, Least: NativeUInt;
  T: Integer;
begin
  Result := False;
  if not CodecEnabled then
    exit;
  // one thread per file (ytool runs streams in parallel), and its check on
  // another if one has nothing to do (0.9.9aa; the same bytes). POA decodes
  // its result and compares it before POA_OK; POA_E_NOT_TAKEN (not one it takes,
  // or no smaller) leaves the stream raw
  Buf := nil;
  Size := 0;
  if not POADLL.Bind then
    exit;
  T := 1;
  if Assigned(SpareThread) and SpareThread() then
    T := 2;
  try
    Result := poa_compress(OldInput, StreamInfo^.OldSize, @Buf, @Size, T)
      = POA_OK;
  finally
    if T > 1 then
      SpareThreadBack();
  end;
  if Result then
    try
      Result := False;
      // an Ogg file that gets hardly smaller (what POA has no model for) stays
      // as it is, for the codecs that take what is inside, such as a PNG
      Least := NativeUInt(StreamInfo^.NewSize);
      if PCardinal(OldInput)^ = OGG_SIGN then
        Dec(Least, Least div 50);
      if Size < Least then
      begin
        Move(Buf^, NewInput^, Size);
        StreamInfo^.NewSize := Size;
        Result := True;
      end;
    finally
      poa_free(Buf);
    end;
  Funcs^.LogProcess(PoaName, nil, StreamInfo^.OldSize, StreamInfo^.NewSize,
    -1, Result);
end;

function POARestore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buf: Pointer;
  Size: NativeUInt;
begin
  Result := False;
  // a damaged .ytp: sizes no stream has
  if (StreamInfo.NewSize <= 0) or (StreamInfo.OldSize <= 0) then
    exit;
  // max_size: the original's size; POA also checks its size and hash
  Buf := nil;
  Size := 0;
  if POADLL.Bind and LibRestored('POA', poa_decompress(Input,
    StreamInfo.NewSize, @Buf, @Size, StreamInfo.OldSize, 1)) then
    try
      Result := Size = NativeUInt(StreamInfo.OldSize);
      if Result then
        Output(Instance, Buf, Size);
    finally
      poa_free(Buf);
    end;
  Funcs^.LogRestore(PoaName, nil, StreamInfo.NewSize, Size, -1, Result);
end;

procedure MakeTables;
var
  I, J: Integer;
  C8: Byte;
  C16: Word;
  C32: Cardinal;
begin
  for I := 0 to 255 do
  begin
    C32 := Cardinal(I) shl 24;
    for J := 1 to 8 do
      if C32 and $80000000 <> 0 then
        C32 := (C32 shl 1) xor $04C11DB7
      else
        C32 := C32 shl 1;
    OggCrcTab[0, I] := C32;
    C8 := I;
    C16 := I shl 8;
    for J := 1 to 8 do
    begin
      if C8 and $80 <> 0 then
        C8 := Byte(C8 shl 1) xor $07
      else
        C8 := Byte(C8 shl 1);
      if C16 and $8000 <> 0 then
        C16 := Word(C16 shl 1) xor $8005
      else
        C16 := Word(C16 shl 1);
    end;
    Crc8Tab[I] := C8;
    Crc16Tab[I] := C16;
  end;
  // OggCrcTab[J]: the same with J bytes of zeros after
  for J := 1 to 3 do
    for I := 0 to 255 do
      OggCrcTab[J, I] := (OggCrcTab[J - 1, I] shl 8) xor
        OggCrcTab[0, OggCrcTab[J - 1, I] shr 24];
end;

initialization

MakeTables;
Codec.Names := [PoaName];
StockMethods.Add(PoaName);
Codec.Initialised := False;
Codec.Init := @POAInit;
Codec.Free := @POAFree;
Codec.Parse := @POAParse;
Codec.Scan1 := @POAScan1;
Codec.Scan2 := @POAScan2;
Codec.Process := @POAProcess;
Codec.Restore := @POARestore;

end.
