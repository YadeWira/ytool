unit PrecompLZ4;

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  LZ4DLL,
  lz4,
  lz4legacy,
  Utils,
  PrecompUtils,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  SysUtils, StrUtils, Classes, Math;

var
  Codec: TPrecompressor;

implementation

const
  // 'unity' is not a codec of its own: it finds the lz4/lz4hc blocks of a
  // Unity bundle and adds them as lz4/lz4hc streams (see UnityScan). It has
  // a flag in CodecEnabled but no SOList; CODEC_COUNT stays 3.
  LZ4Codecs: array of PChar = ['lz4', 'lz4hc', 'lz4f', 'unity'];
  CODEC_COUNT = 3;
  LZ4_CODEC = 0;
  LZ4HC_CODEC = 1;
  LZ4F_CODEC = 2;
  UNITY_CODEC = 3;

const
  L_MAXSIZE = 16 * 1024 * 1024;
  L_ACCELERATION = 1;
  L_BLOCKDEPENDENCY = 0;
  L_BLOCKSIZE1 = 0;
  L_BLOCKSIZE2 = 0;

var
  SOList: array of array [0 .. CODEC_COUNT - 1] of TSOList;
  cctx1, cctx2: array of Pointer;
  CodecAvailable, CodecEnabled: TArray<Boolean>;
  LMaxSize: Integer = L_MAXSIZE;
  LAcceleration: Integer = L_ACCELERATION;
  LBlockDependency: Integer = L_BLOCKDEPENDENCY;
  LBlockSize1: Integer = L_BLOCKSIZE1;
  LBlockSize2: Integer = L_BLOCKSIZE2;
  // -cfglz4 ds/af (xtool 0.9.9): favorDecSpeed and autoFlush of the frame
  // preferences, -1 = not given. Stored in each lz4f stream (bits 7 and 8,
  // unused by lz4f), so decode needs no option.
  LFavorDecSpeed: Integer = -1;
  LAutoFlush: Integer = -1;

// lz4's acceleration. Option bits 7-13 hold up to 127; lz4 takes up to
// 65537 and -b suggests values in the thousands, so a larger one is kept in
// the stream's Resource (0 = use the bits, as every container before did).
function LZ4Accel(Option, Resource: Integer): Integer;
begin
  if Resource > 0 then
    Result := Resource
  else
    Result := GetBits(Option, 7, 7);
end;

function LZ4Init(Command: PChar; Count: Integer; Funcs: PPrecompFuncs): Boolean;
var
  I: Integer;
  Options: TArray<Integer>;
  S: String;
  X, Y: Integer;
begin
  Result := True;
  SetLength(SOList, Count);
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y] := TSOList.Create([], TSOMethod.MTF);
  for X := Low(CodecAvailable) to High(CodecAvailable) do
  begin
    CodecAvailable[X] := False;
    CodecEnabled[X] := False;
  end;
  for X := Low(CodecAvailable) to High(CodecAvailable) do
    CodecAvailable[X] := LZ4DLL.DLLLoaded;
  X := 0;
  while Funcs^.GetCodec(Command, X, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, X, False);
    if (CompareText(S, LZ4Codecs[LZ4_CODEC]) = 0) and LZ4DLL.DLLLoaded then
    begin
      CodecEnabled[LZ4_CODEC] := True;
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
      if Funcs^.GetParam(Command, X, 'a') <> '' then
        LAcceleration := StrToInt(Funcs^.GetParam(Command, X, 'a'));
      if Funcs^.GetParam(Command, X, 'b') <> '' then
        LBlockSize1 := StrToInt(Funcs^.GetParam(Command, X, 'b'));
    end
    else if (CompareText(S, LZ4Codecs[LZ4HC_CODEC]) = 0) and LZ4DLL.DLLLoaded
    then
    begin
      CodecEnabled[LZ4HC_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        for I := Low(SOList) to High(SOList) do
          SOList[I][LZ4HC_CODEC].Update
            ([StrToInt(Funcs^.GetParam(Command, X, 'l'))], True);
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
      if Funcs^.GetParam(Command, X, 'b') <> '' then
        LBlockSize1 := StrToInt(Funcs^.GetParam(Command, X, 'b'));
    end
    else if (CompareText(S, LZ4Codecs[LZ4F_CODEC]) = 0) and LZ4DLL.DLLLoaded
    then
    begin
      CodecEnabled[LZ4F_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        for I := Low(SOList) to High(SOList) do
          SOList[I][LZ4F_CODEC].Update
            ([StrToInt(Funcs^.GetParam(Command, X, 'l'))], True);
      if Funcs^.GetParam(Command, X, 's') <> '' then
        LMaxSize := ConvertToBytes(Funcs^.GetParam(Command, X, 's'));
      if Funcs^.GetParam(Command, X, 'd') <> '' then
        LBlockDependency := StrToInt(Funcs^.GetParam(Command, X, 'd'));
      if Funcs^.GetParam(Command, X, 'b') <> '' then
        LBlockSize2 := StrToInt(Funcs^.GetParam(Command, X, 'b')) - 4;
    end
    else if (CompareText(S, LZ4Codecs[UNITY_CODEC]) = 0) and LZ4DLL.DLLLoaded
    then
      CodecEnabled[UNITY_CODEC] := True;
    Inc(X);
  end;
  // -cfglz4, read as xtool 0.9.9 does: the rest of the argument, fields split
  // on ':' or ','. x: the largest size a raw block may decode to (-mlz4:s);
  // b: the block size of lz4/lz4hc, a size (64kb); ac: lz4's acceleration;
  // ds/af: lz4f's favorDecSpeed/autoFlush; le: 0.9.9 calls the old
  // LZ4_compressHC2 instead of LZ4_compress_HC, which writes the same bytes,
  // so it is accepted and has no effect. Given values win over -m's.
  for I := 1 to ParamCount do
    if ParamStr(I).StartsWith('-cfglz4', True) then
      for S in ParamStr(I).Substring(7).Split([':', ',']) do
        if (Length(S) > 1) and (S[1] = 'x') then
          LMaxSize := ConvertToBytes(S.Substring(1))
        else if (Length(S) > 1) and (S[1] = 'b') then
          LBlockSize1 := ConvertToBytes(S.Substring(1)) div 1024
        else if Length(S) > 2 then
          case IndexText(S.Substring(0, 2), ['ac', 'ds', 'af', 'le']) of
            0:
              LAcceleration := StrToIntDef(S.Substring(2), LAcceleration);
            1:
              LFavorDecSpeed := StrToIntDef(S.Substring(2), -1);
            2:
              LAutoFlush := StrToIntDef(S.Substring(2), -1);
          end;
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZ4_CODEC].Count = 0 then
      SOList[X, LZ4_CODEC].Update([1]);
  if CodecAvailable[LZ4_CODEC] then
  begin
    SetLength(cctx1, Count);
    for X := Low(cctx1) to High(cctx1) do
      cctx1[X] := nil;
  end;
  if CodecAvailable[LZ4HC_CODEC] then
  begin
    SetLength(cctx2, Count);
    for X := Low(cctx2) to High(cctx2) do
      cctx2[X] := nil;
  end;
  SetLength(Options, 0);
  // Desde 1, no desde 2. Con lz4 1.9.4 los niveles 0/1/2 caian todos por
  // debajo de LZ4HC_CLEVEL_MIN=3 y emitian los mismos bytes, asi que probar el
  // 2 cubria el 1 de arriba. En 1.10.0 CLEVEL_MIN bajo a 2 y el nivel 2 pasa a
  // ser LZ4MID, un algoritmo distinto: el alias se rompe y el nivel 1 deja de
  // estar cubierto. Medido: un .lz4 hecho con las opciones por defecto del CLI
  // (que usa el modo rapido) daba 0/1 streams y se guardaba literal, sin error.
  //
  // 32-bit: lz4.c elige el hash del match finder del modo rapido por el
  // tamano de registro (LZ4_hash5 en 64-bit, LZ4_hash4 en 32-bit), asi que un
  // lz4 de 32-bit no reproducia el nivel 1 de uno de 64-bit. No era solo
  // comprimir menos: un .ytp hecho en x64 con un stream asi NO decodificaba en
  // x86. Desde 0.9.9b las liblz4 de 32-bit se compilan con reg_t de 64 bits
  // (lz4_lib32 en contrib/pin-repo.sh) y escriben los mismos bytes que las de
  // 64-bit; medido en las dos direcciones.
  for I := 1 to 12 do
    Insert(I, Options, Length(Options));
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZ4HC_CODEC].Count = 0 then
      SOList[X, LZ4HC_CODEC].Update(Options);
  SetLength(Options, 0);
  for I := 1 to 12 do
    Insert(I, Options, Length(Options));
  for X := Low(SOList) to High(SOList) do
    if SOList[X, LZ4F_CODEC].Count = 0 then
      SOList[X, LZ4F_CODEC].Update(Options);
end;

procedure LZ4Free(Funcs: PPrecompFuncs);
var
  X, Y: Integer;
begin
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y].Free;
  if CodecAvailable[LZ4_CODEC] then
    for X := Low(cctx1) to High(cctx1) do
      if Assigned(cctx1[X]) then
        LZ4_freeStream(cctx1[X]);
  if CodecAvailable[LZ4HC_CODEC] then
    for X := Low(cctx2) to High(cctx2) do
      if Assigned(cctx2[X]) then
        LZ4_freeStreamHC(cctx2[X]);
end;

function LZ4Parse(Command: PChar; Option: PInteger;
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
    if (CompareText(S, LZ4Codecs[LZ4_CODEC]) = 0) and LZ4DLL.DLLLoaded then
    begin
      SetBits(Option^, LZ4_CODEC, 0, 3);
      // 0.9.9af: its one level; with 0 (lz4:a5 in an .ini) it was never tried
      SetBits(Option^, 1, 3, 4);
      SetBits(Option^, LAcceleration, 7, 7);
      SetBits(Option^, LBlockSize1, 15, 13);
      if Funcs^.GetParam(Command, I, 'a') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'a')), 7, 7);
      Result := True;
    end
    else if (CompareText(S, LZ4Codecs[LZ4HC_CODEC]) = 0) and LZ4DLL.DLLLoaded
    then
    begin
      SetBits(Option^, LZ4HC_CODEC, 0, 3);
      SetBits(Option^, LBlockSize1, 15, 13);
      if Funcs^.GetParam(Command, I, 'l') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'l')), 3, 4);
      if Funcs^.GetParam(Command, I, 'b') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'b')), 15, 13);
      Result := True;
    end
    else if (CompareText(S, LZ4Codecs[LZ4F_CODEC]) = 0) and LZ4DLL.DLLLoaded
    then
    begin
      SetBits(Option^, LZ4F_CODEC, 0, 3);
      SetBits(Option^, LBlockDependency, 14, 1);
      SetBits(Option^, LBlockSize2, 15, 13);
      if Funcs^.GetParam(Command, I, 'l') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'l')), 3, 4);
      if Funcs^.GetParam(Command, I, 'b') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'b')) -
          4, 15, 13);
      if Funcs^.GetParam(Command, I, 'd') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'd')), 14, 1);
      Result := True;
    end;
    Inc(I);
  end;
end;

// -munity: Unity's asset bundles ("UnityFS", 5.3 and later). A bundle is
// a header, a table of blocks (itself compressed) and the blocks one after
// another; each block is compressed alone, with no header of its own, so the
// blind lz4 scan cannot find them: their sizes are only in the table. This
// reads the table and adds each lz4 (type 2) or lz4hc (type 3) block as an
// lz4/lz4hc stream. Blocks past this chunk become future streams, which
// Scan2 decodes when their chunk comes. lzma blocks (type 1) are left alone.
//
// Measured: TUNIC (Unity 2020.3, 15,905 lz4 blocks) rebuilds every block
// with LZ4_compress_fast at acceleration 1; a Unity 2019.1 lz4hc bundle
// from the corpus rebuilds about half of its blocks at levels 6-9.
const
  UNITY_SIG: array [0 .. 7] of AnsiChar = 'UnityFS'#0;
  UNITY_MAX_INFO = 64 * 1024 * 1024;

function BE32(P: PByte): Cardinal;
begin
  Result := (Cardinal(P[0]) shl 24) or (Cardinal(P[1]) shl 16) or
    (Cardinal(P[2]) shl 8) or P[3];
end;

function UnityScan(Instance: Integer; Input: PByte; Pos, SizeEx: NativeInt;
  Add: _PrecompAdd; Funcs: PPrecompFuncs): Boolean;
var
  P, InfoPos, DataPos, BundleEnd, Off: Int64;
  Ver, CSz, USz, Flags, N, I, U, C, T: Cardinal;
  BSize: Int64;
  K: Integer;
  Info: PByte;
  Owned: Boolean;
  SI: _StrInfo1;

  // a C string of at most 64 bytes, inside the data that is here
  function SkipStr(var Q: Int64): Boolean;
  var
    L: Integer;
  begin
    Result := False;
    L := 0;
    while (Q + L < SizeEx) and (L <= 64) do
    begin
      if Input[Q + L] = 0 then
      begin
        Q := Q + L + 1;
        Result := True;
        exit;
      end;
      Inc(L);
    end;
  end;

  procedure AddBlock(At: Int64; OldSize, NewSize: Cardinal; Kind: Cardinal);
  begin
    if (OldSize = 0) or (NewSize <= OldSize) or
      (NewSize > Cardinal(Integer.MaxValue)) then
      exit;
    FillChar(SI, SizeOf(SI), 0);
    SI.Position := At;
    SI.OldSize := OldSize;
    SI.NewSize := NewSize;
    SI.Resource := 0;
    SI.Option := 0;
    if Kind = 2 then
    begin
      SetBits(SI.Option, LZ4_CODEC, 0, 3);
      SetBits(SI.Option, 1, 7, 7);
    end
    else
      SetBits(SI.Option, LZ4HC_CODEC, 0, 3);
    SI.Status := TStreamStatus.None;
    Funcs^.LogScan1(LZ4Codecs[GetBits(SI.Option, 0, 3)], SI.Position,
      SI.OldSize, SI.NewSize);
    Add(Instance, @SI, nil, nil);
  end;

begin
  Result := False;
  P := Pos + 8;
  if P + 4 > SizeEx then
    exit;
  Ver := BE32(Input + P);
  Inc(P, 4);
  if not InRange(Ver, 6, 8) then
    exit;
  if not SkipStr(P) or not SkipStr(P) then
    exit;
  if P + 20 > SizeEx then
    exit;
  BSize := (Int64(BE32(Input + P)) shl 32) or BE32(Input + P + 4);
  CSz := BE32(Input + P + 8);
  USz := BE32(Input + P + 12);
  Flags := BE32(Input + P + 16);
  Inc(P, 20);
  if (CSz = 0) or (USz < 20) or (USz > UNITY_MAX_INFO) or
    (CSz > UNITY_MAX_INFO) or (BSize < P - Pos + CSz) then
    exit;
  T := Flags and $3F;
  if not(T in [0, 2, 3]) then
    exit;
  if Ver >= 7 then
    P := Pos + ((P - Pos + 15) and not Int64(15));
  BundleEnd := Pos + BSize;
  if Flags and $80 <> 0 then
  begin
    // the table is at the end of the bundle
    InfoPos := BundleEnd - CSz;
    DataPos := P;
  end
  else
  begin
    InfoPos := P;
    DataPos := P + CSz;
  end;
  if Flags and $200 <> 0 then
    DataPos := Pos + ((DataPos - Pos + 15) and not Int64(15));
  if InfoPos + CSz > SizeEx then
    exit;
  Owned := T <> 0;
  if Owned then
  begin
    GetMem(Info, USz);
    if LZ4_decompress_safe(Input + InfoPos, Info, CSz, USz) <> Integer(USz)
    then
    begin
      FreeMem(Info);
      exit;
    end;
  end
  else
  begin
    if CSz <> USz then
      exit;
    Info := Input + InfoPos;
  end;
  try
    N := BE32(Info + 16);
    if (N = 0) or (Int64(N) * 10 + 20 > USz) then
      exit;
    // the blocks must fit in the bundle before any is added
    Off := DataPos;
    for I := 0 to N - 1 do
      Inc(Off, BE32(Info + 20 + I * 10 + 4));
    if (Off > BundleEnd) or ((Flags and $80 <> 0) and (Off > InfoPos)) then
      exit;
    Result := True;
    if Owned then
      AddBlock(InfoPos, CSz, USz, T);
    Off := DataPos;
    for I := 0 to N - 1 do
    begin
      K := 20 + I * 10;
      U := BE32(Info + K);
      C := BE32(Info + K + 4);
      T := ((Cardinal(Info[K + 8]) shl 8) or Info[K + 9]) and $3F;
      if T in [2, 3] then
        AddBlock(Off, C, U, T);
      Inc(Off, C);
    end;
  finally
    if Owned then
      FreeMem(Info);
  end;
end;

procedure LZ4Scan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  Buffer: PByte;
  Pos: NativeInt;
  X, Y, Z: Integer;
  FF: Integer;
  SI: _StrInfo1;
  OnlyUnity: Boolean;
begin
  if BoolArray(CodecEnabled, False) then
    exit;
  Buffer := Funcs^.Allocator(Instance, LMaxSize);
  // 0.9.9p: with only -munity, nothing but "UnityFS" is looked for: jump to
  // the next 'U' (IndexByte) instead of testing every byte (6% of a TUNIC
  // run went to this loop)
  OnlyUnity := CodecEnabled[UNITY_CODEC] and not CodecEnabled[LZ4_CODEC] and
    not CodecEnabled[LZ4HC_CODEC] and not CodecEnabled[LZ4F_CODEC];
  Pos := 0;
  while Pos < Size do
  begin
    if OnlyUnity then
    begin
      X := IndexByte((Input + Pos)^, Size - Pos, Ord('U'));
      if X < 0 then
        break;
      Inc(Pos, X);
    end;
    if CodecEnabled[UNITY_CODEC] and ((Input + Pos)^ = Ord('U')) and
      (SizeEx - Pos >= 8) and CompareMem(Input + Pos, @UNITY_SIG[0], 8) then
      if UnityScan(Instance, Input, Pos, SizeEx, Add, Funcs) then
      begin
        Inc(Pos, 8);
        continue;
      end;
    if CodecEnabled[LZ4_CODEC] or (CodecEnabled[LZ4HC_CODEC]) then
    begin
      if (Input + Pos)^ in [$F0 .. $F4] then
      begin
        // Reset on every attempt: when the decoder raises, the except below
        // swallowed it and X/Y kept the previous position's values (or the
        // stack's, on the first), so a stream that is not there was added.
        // Seen as 1 run in ~12 finding 150 streams where there is 1, and that
        // container did not decode back to the input.
        X := 0;
        Y := 0;
        try
          X := LZ4_decompress_generic(Input + Pos, Buffer, SizeEx - Pos,
            LMaxSize, Integer(endOnOutputSize));
          if X > 256 then
            Y := LZ4_decompress_safe(Input + Pos, Buffer, X, LMaxSize)
          else
            Y := 0;
        except
        end;
        if Y > 256 then
        begin
          if (X < Y) and (X > 256) then
          begin
            Output(Instance, Buffer, Y);
            SI.Position := Pos;
            SI.OldSize := X;
            SI.NewSize := Y;
            SI.Resource := 0;
            SI.Option := 0;
            if CodecEnabled[LZ4_CODEC] then
              SetBits(SI.Option, LZ4_CODEC, 0, 3)
            else
              SetBits(SI.Option, LZ4HC_CODEC, 0, 3);
            SetBits(SI.Option, Min(LAcceleration, 127), 7, 7);
            if LAcceleration > 127 then
              SI.Resource := LAcceleration;
            SetBits(SI.Option, LBlockSize1, 15, 13);
            SI.Status := TStreamStatus.None;
            Funcs^.LogScan1(LZ4Codecs[GetBits(SI.Option, 0, 3)], SI.Position,
              SI.OldSize, SI.NewSize);
            Add(Instance, @SI, nil, nil);
            Inc(Pos, 256);
            continue;
          end;
        end;
      end;
    end;
    if CodecEnabled[LZ4F_CODEC] then
      if PCardinal(Input + Pos)^ = $184D2204 then
      begin
        Y := LZ4F_decompress_safe(Input + Pos, Buffer, SizeEx - Pos,
          LMaxSize, @X, @Z, @FF);
        if (X < Y) then
        begin
          Output(Instance, Buffer, Y);
          SI.Position := Pos;
          SI.OldSize := X;
          SI.NewSize := Y;
          SI.Resource := 0;
          SI.Option := 0;
          SetBits(SI.Option, LZ4F_CODEC, 0, 3);
          // blockMode and the checksum/contentSize flags come from the frame
          // that was actually found, not from the -d parse default: a frame
          // using any of them cannot be rebuilt byte-identically unless the
          // re-encoder is told to use them too. bits 28..30 were unused.
          SetBits(SI.Option, Ord(FF and 8 <> 0), 14, 1);
          SetBits(SI.Option, Z - 4, 15, 13);
          SetBits(SI.Option, Ord(FF and 1 <> 0), 28, 1);
          SetBits(SI.Option, Ord(FF and 2 <> 0), 29, 1);
          SetBits(SI.Option, Ord(FF and 4 <> 0), 30, 1);
          SetBits(SI.Option, Ord(LFavorDecSpeed > 0), 7, 1);
          SetBits(SI.Option, Ord(LAutoFlush > 0), 8, 1);
          SI.Status := TStreamStatus.None;
          Funcs^.LogScan1(LZ4Codecs[GetBits(SI.Option, 0, 3)], SI.Position,
            SI.OldSize, SI.NewSize);
          Add(Instance, @SI, nil, nil);
          Inc(Pos, SI.OldSize);
          continue;
        end;
      end;
    Inc(Pos);
  end;
end;

function LZ4Scan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  X: Integer;
  Res: Integer;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if StreamInfo^.OldSize <= 0 then
    exit;
  StreamInfo^.NewSize := Max(StreamInfo^.NewSize, LMaxSize);
  Buffer := Funcs^.Allocator(Instance, StreamInfo^.NewSize);
  case X of
    LZ4_CODEC, LZ4HC_CODEC:
      Res := LZ4_decompress_safe(Input, Buffer, StreamInfo^.OldSize,
        StreamInfo^.NewSize);
    LZ4F_CODEC:
      Res := LZ4F_decompress_safe(Input, Buffer, StreamInfo^.OldSize,
        StreamInfo^.NewSize);
  end;
  if Res > StreamInfo^.OldSize then
  begin
    Output(Instance, Buffer, Res);
    StreamInfo^.NewSize := Res;
    Funcs^.LogScan2(LZ4Codecs[GetBits(StreamInfo^.Option, 0, 3)],
      StreamInfo^.OldSize, StreamInfo^.NewSize);
    Result := True;
  end;
end;

// Rellena el descriptor de frame desde los bits de Option.
//
// El descriptor es propiedad del stream, no del candidato de nivel, asi que se
// puede armar antes de la busqueda -- y hace falta antes, porque
// LZ4F_compressFrameBound depende de el.
//
// Existe como funcion unica a proposito. Antes el descriptor se armaba inline
// para comprimir, pero el bound se calculaba aparte pasando nil: con checksum
// de contenido el bound queda 4 bytes corto, LZ4F_compressFrame rechaza de
// entrada con ERROR_dstMaxSize_tooSmall, y la busqueda fallaba en los 11
// niveles. El stream terminaba guardado literal, sin error visible. Se veia en
// cualquier .lz4 del CLI con bloques de 64KB (blockSizeID 4), que es lo que
// produce para entradas chicas. Con un solo lugar que arme el descriptor, el
// bound y la compresion no pueden volver a discrepar.
procedure LZ4FillFrameInfo(var Prefs: LZ4F_preferences_t; Option: Integer;
  NewSize: Integer);
begin
  FillChar(Prefs, SizeOf(LZ4F_preferences_t), 0);
  Prefs.frameInfo.blockSizeID :=
    LZ4F_blockSizeID_t(GetBits(Option, 15, 13) + 4);
  Prefs.frameInfo.blockMode := LZ4F_blockMode_t(GetBits(Option, 14, 1));
  Prefs.frameInfo.contentChecksumFlag :=
    LZ4F_contentChecksum_t(GetBits(Option, 28, 1));
  Prefs.frameInfo.blockChecksumFlag :=
    LZ4F_blockChecksum_t(GetBits(Option, 29, 1));
  if GetBits(Option, 30, 1) = 1 then
    Prefs.frameInfo.contentSize := NewSize;
  Prefs.favorDecSpeed := GetBits(Option, 7, 1);
  Prefs.autoFlush := GetBits(Option, 8, 1);
end;

// 0.9.9as: the lz4 that writes a frame, in bits 9..11 of Option (unused by
// lz4f): 0 = 1.11.1 (or the user's -lz4), LZ4F_V112 (0.9.9ar), LZ4F_V110, and
// with LZ4F_JOBS cut into jobs, as the lz4 program does since 1.11. Only the
// fast levels of linked blocks come out otherwise with jobs, and then the same
// for any number of workers (1 here; without threads lz4 runs them itself).
const
  LZ4F_V112 = 1;
  LZ4F_JOBS = 2;
  LZ4F_V110 = 4;
  // more than any LZ4F_compressFrameBound of the three asks over 1.11.1's
  LZ4F_ROOM = 65536;

function LZ4FrameEncode(Input: Pointer; Size: NativeInt; Buffer: Pointer;
  Cap: NativeInt; Prefs: LZ4F_preferences_t; Kind: Integer): NativeInt;
begin
  Prefs.nbWorkers := Ord(Kind and LZ4F_JOBS <> 0);
  if Kind and LZ4F_V112 <> 0 then
    Result := NativeInt(ytool_lz4v112_compressFrame(Buffer, Cap, Input, Size,
      @Prefs))
  else if Kind and LZ4F_V110 <> 0 then
    Result := NativeInt(ytool_lz4v110_compressFrame(Buffer, Cap, Input, Size,
      @Prefs))
  else
    Result := NativeInt(LZ4F_compressFrame(Buffer, Cap, Input, Size, @Prefs));
end;

// The other lz4 that may have written a frame 1.11.1 does not rebuild at a
// level, those whose output changed there (measured: 1.10.0 against
// 1.11.1 against 1.12.0, linked and independent blocks).
function LZ4FrameKinds(Level: Integer; Linked: Boolean): TArray<Integer>;
begin
  Result := nil;
  if Level in [0 .. 2, 10 .. 12] then
    Result := [LZ4F_V110];
  if (Level in [0 .. 2]) and Linked then
    Result := Result + [LZ4F_JOBS, LZ4F_JOBS or LZ4F_V112];
  if Level in [9, 10] then
    Result := [LZ4F_V112] + Result;
end;

function LZ4FrameKindName(Kind: Integer): String;
begin
  Result := '';
  if Kind and LZ4F_V112 <> 0 then
    Result := ':v112'
  else if Kind and LZ4F_V110 <> 0 then
    Result := ':v110';
  if Kind and LZ4F_JOBS <> 0 then
    Result := Result + ':j1';
end;

// Whether a frame can be of this kind: its first block, made from that block
// and 64 KB more (with one block alone lz4 changes the mode), is the frame's.
// Most that are not end here, without the rest.
function LZ4FrameStarts(Frame: PByte; FrameSize: Integer; Input: Pointer;
  Size: NativeInt; Buffer: PByte; Cap: NativeInt;
  const Prefs: LZ4F_preferences_t; Kind: Integer): Boolean;
var
  Block, Part, Head, R: NativeInt;
  C: Cardinal;
  P: LZ4F_preferences_t;
begin
  Result := True;
  Block := NativeInt(65536) shl (2 * (Ord(Prefs.frameInfo.blockSizeID) - 4));
  if Size < Block * 2 then
    exit;
  Part := Block + 65536;
  P := Prefs;
  if P.frameInfo.contentSize <> 0 then
    P.frameInfo.contentSize := Part;
  Head := 7 + 8 * Ord(P.frameInfo.contentSize <> 0);
  R := LZ4FrameEncode(Input, Part, Buffer, Cap, P, Kind);
  if (R <= Head + 4) or (FrameSize <= Head + 4) then
    exit;
  Move((Buffer + Head)^, C, 4);
  C := C and $7FFFFFFF;
  Result := (Head + 4 + Int64(C) <= FrameSize) and
    (Head + 4 + Int64(C) <= R) and CompareMem(Buffer + Head, Frame + Head,
    4 + C);
end;

// Raw lz4 at a given acceleration, in one call or in linked blocks of
// BlockKB KB, as Process and Restore write it.
function LZ4RawEncode(Instance: Integer; Input: Pointer; Size: Integer;
  Buffer: PByte; Cap, Accel, BlockKB: Integer): NativeInt;
var
  A, B: Integer;
begin
  if BlockKB = 0 then
    Result := LZ4_compress_fast(Input, Buffer, Size, Cap, Accel)
  else
  begin
    if cctx1[Instance] = nil then
      cctx1[Instance] := LZ4_createStream;
    LZ4_resetStream(cctx1[Instance]);
    B := 0;
    Result := 0;
    while B < Size do
    begin
      A := LZ4_compress_fast_continue(cctx1[Instance], PByte(Input) + B,
        Buffer + Result, Min(BlockKB * 1024, Size - B), Size - Result, Accel);
      if A <= 0 then
        break;
      Inc(Result, A);
      Inc(B, BlockKB * 1024);
    end;
  end;
end;

// -b (xtool 0.9.9's brute mode) for one stream: the parameters the normal
// search does not try. lz4: accelerations from 2 up (65536 of them, of which
// BruteCount says how many), printed as -cfglz4ac<n>. lz4f: levels 12 to 1
// with autoFlush/favorDecSpeed on, printed as -mlz4f:l<n> -cfglz4af<n>:ds<n>.
// 0.9.9 meant the same 36 lz4f combinations, but its fill loop stops after
// level 12 and leaves 33 entries at level 0 with both off, which is why it
// prints "-mlz4f:l0 -cfglz4af0:ds0"; here all 36 are tried. lz4hc has no brute
// mode in 0.9.9 either.
procedure LZ4Brute(Instance: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Buffer: PByte; Cap: Integer);
var
  I, L, AF, DS, Matches: Integer;
  Res: NativeInt;
  Prefs: LZ4F_preferences_t;

  function Hit(const Line: String): Boolean;
  begin
    Result := False;
    if (Res = StreamInfo^.OldSize) and CompareMem(OldInput, Buffer,
      StreamInfo^.OldSize) then
    begin
      BruteAdd(Line);
      Inc(Matches);
      Result := Matches >= BRUTE_MATCHES;
    end;
  end;

begin
  Matches := 0;
  case GetBits(StreamInfo^.Option, 0, 3) of
    LZ4_CODEC:
      begin
        for I := 2 to BruteCount(65536) + 1 do
        begin
          Res := LZ4RawEncode(Instance, NewInput, StreamInfo^.NewSize, Buffer,
            Cap, I, GetBits(StreamInfo^.Option, 15, 13));
          if Hit('-cfglz4ac' + I.ToString) then
            exit;
        end;
      end;
    LZ4F_CODEC:
      begin
        for L := 12 downto 1 do
          for AF := 0 to 1 do
            for DS := 0 to 1 do
              if (AF <> 0) or (DS <> 0) then
              begin
                LZ4FillFrameInfo(Prefs, StreamInfo^.Option,
                  StreamInfo^.NewSize);
                Prefs.compressionLevel := L;
                Prefs.autoFlush := AF;
                Prefs.favorDecSpeed := DS;
                Res := NativeInt(LZ4F_compressFrame(Buffer, Cap, NewInput,
                  StreamInfo^.NewSize, @Prefs));
                if Hit('-mlz4f:l' + L.ToString + ' -cfglz4af' + AF.ToString +
                  ':ds' + DS.ToString) then
                  exit;
              end;
      end;
  end;
end;

function LZ4Process(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer, Ptr: PByte;
  Params, OldVer: String;
  I: Integer;
  X, Y: Integer;
  Res1: NativeInt;
  Res2: NativeUInt;
  Progress: NativeInt;
  A, B: Integer;
  LZ4FT: LZ4F_preferences_t;
  Kind: Integer;
  Remake: Boolean;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  if X = LZ4F_CODEC then
  begin
    LZ4FillFrameInfo(LZ4FT, StreamInfo^.Option, StreamInfo^.NewSize);
    Y := LZ4F_compressFrameBound(StreamInfo^.NewSize, @LZ4FT) + LZ4F_ROOM;
  end
  else
    Y := LZ4F_compressFrameBound(StreamInfo^.NewSize, nil);
  Buffer := Funcs^.Allocator(Instance, Y);
  // -b: search only, nothing is processed (as in 0.9.9).
  if BRUTE then
  begin
    BruteRan;
    if StreamInfo^.NewSize <= BRUTE_MAXSIZE then
      LZ4Brute(Instance, OldInput, NewInput, StreamInfo, Buffer, Y);
    exit;
  end;
  // 0.9.9af: 0 = nothing compressed (its level is not in the list), so no
  // patch: it was made against the stream before
  Res1 := 0;
  SOList[Instance][X].Index := 0;
  while SOList[Instance][X].Get(I) >= 0 do
  begin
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
    OldVer := '';
    case X of
      LZ4_CODEC:
        begin
          Params := 'a' + LZ4Accel(StreamInfo^.Option, StreamInfo^.Resource).ToString + ':' + 'b'
            + GetBits(StreamInfo^.Option, 15, 13).ToString;
          if not Result then
          begin
            if GetBits(StreamInfo^.Option, 15, 13) = 0 then
              Res1 := LZ4_compress_fast(NewInput, Buffer, StreamInfo^.NewSize,
                Y, LZ4Accel(StreamInfo^.Option, StreamInfo^.Resource))
            else
            begin
              if cctx1[Instance] = nil then
                cctx1[Instance] := LZ4_createStream;
              LZ4_resetStream(cctx1[Instance]);
              B := 0;
              Res1 := 0;
              while B < StreamInfo^.NewSize do
              begin
                A := LZ4_compress_fast_continue(cctx1[Instance],
                  PByte(NewInput) + B, Buffer + Res1,
                  Min(GetBits(StreamInfo^.Option, 15, 13) * 1024,
                  StreamInfo^.NewSize - B), StreamInfo^.NewSize - Res1,
                  LZ4Accel(StreamInfo^.Option, StreamInfo^.Resource));
                if A > 0 then
                begin
                  Inc(Res1, A);
                  Inc(B, GetBits(StreamInfo^.Option, 15, 13) * 1024);
                end
                else
                  break;
              end;
            end;
          end;
        end;
      LZ4HC_CODEC:
        begin
          Params := 'l' + I.ToString + ':' + 'b' + GetBits(StreamInfo^.Option,
            15, 13).ToString;
          if not Result then
          begin
            if GetBits(StreamInfo^.Option, 15, 13) = 0 then
              Res1 := LZ4_compress_HC(NewInput, Buffer,
                StreamInfo^.NewSize, Y, I)
            else
            begin
              if cctx2[Instance] = nil then
                cctx2[Instance] := LZ4_createStreamHC;
              LZ4_resetStreamHC(cctx2[Instance], I);
              B := 0;
              Res1 := 0;
              while B < StreamInfo^.NewSize do
              begin
                A := LZ4_compress_HC_continue(cctx2[Instance],
                  PByte(NewInput) + B, Buffer + Res1,
                  Min(GetBits(StreamInfo^.Option, 15, 13) * 1024,
                  StreamInfo^.NewSize - B), StreamInfo^.NewSize - Res1);
                if A > 0 then
                begin
                  Inc(Res1, A);
                  Inc(B, GetBits(StreamInfo^.Option, 15, 13) * 1024);
                end
                else
                  break;
              end;
            end;
          end;
        end;
      LZ4F_CODEC:
        begin
          // Mismo descriptor con el que se calculo Y mas arriba; solo cambia
          // el nivel, que no entra en el bound.
          LZ4FillFrameInfo(LZ4FT, StreamInfo^.Option, StreamInfo^.NewSize);
          LZ4FT.compressionLevel := I;
          Params := 'l' + I.ToString + ':' + 'b' +
            (GetBits(StreamInfo^.Option, 15, 13) + 4).ToString + ':' + 'd' +
            GetBits(StreamInfo^.Option, 14, 1).ToString;
          if not Result then
            Res1 := LZ4F_compressFrame(Buffer, Y, NewInput,
              StreamInfo^.NewSize, @LZ4FT);
        end;
    end;
    if not Result then
    begin
      if X = LZ4F_CODEC then
        SetBits(StreamInfo^.Option, 0, 9, 3);
      // lz4f keeps its content-checksum flag in bit 28
      if X in [LZ4_CODEC, LZ4HC_CODEC] then
        SetBits(StreamInfo^.Option, 0, 28, 2);
      Result := (Res1 = StreamInfo^.OldSize) and CompareMem(OldInput, Buffer,
        StreamInfo^.OldSize);
      // Then the older lz4 (lz4legacy): bit 28, unused by lz4/lz4hc (lz4f's
      // content checksum), says which one rebuilt the stream. Single-call
      // streams only; the linked-block mode has no older copy.
      if not Result and (X in [LZ4_CODEC, LZ4HC_CODEC]) and
        (GetBits(StreamInfo^.Option, 15, 13) = 0) then
      begin
        OldVer := '110';
        // 0.9.9ar: lz4hc's levels 9-10 are others since lz4 1.12: 1.12.0's
        // too, marked with bit 29 and not 28
        if (X = LZ4HC_CODEC) and (I in [9, 10]) then
        begin
          Res1 := ytool_lz4v112_compress_HC(NewInput, Buffer,
            StreamInfo^.NewSize, Y, I);
          Result := (Res1 = StreamInfo^.OldSize) and CompareMem(OldInput,
            Buffer, StreamInfo^.OldSize);
          if Result then
          begin
            SetBits(StreamInfo^.Option, 2, 28, 2);
            OldVer := '112';
          end;
        end;
      end;
      if not Result and (X in [LZ4_CODEC, LZ4HC_CODEC]) and
        (GetBits(StreamInfo^.Option, 15, 13) = 0) then
      begin
        // 0.9.9ap: lz4hc's levels 10-12 (Unity 2022's bundles: 12) and 2 are
        // others since lz4 1.11: 1.10.0's too, marked with bit 29 besides 28
        if (X = LZ4HC_CODEC) and (I in [2, 10 .. 12]) then
        begin
          Res1 := ytool_lz4v110_compress_HC(NewInput, Buffer,
            StreamInfo^.NewSize, Y, I);
          Result := (Res1 = StreamInfo^.OldSize) and CompareMem(OldInput,
            Buffer, StreamInfo^.OldSize);
        end;
        SetBits(StreamInfo^.Option, Ord(Result), 29, 1);
        if not Result then
        begin
          if X = LZ4_CODEC then
            Res1 := ytool_lz4v110_compress_fast(NewInput, Buffer,
              StreamInfo^.NewSize, Y, LZ4Accel(StreamInfo^.Option,
              StreamInfo^.Resource))
          else
          begin
            OldVer := '175';
            Res1 := ytool_lz4v175_compress_HC(NewInput, Buffer,
              StreamInfo^.NewSize, Y, I);
          end;
          Result := (Res1 = StreamInfo^.OldSize) and CompareMem(OldInput,
            Buffer, StreamInfo^.OldSize);
        end;
        // 0.9.9p: bit 28 set even when it did not rebuild it. Buffer now
        // holds the older lz4's output, and a patch (below) is made against
        // Buffer: decode has to make the same output to apply it. It was
        // left at 0, decode rebuilt with the current lz4 and the patch went
        // onto other bytes: a .ytp that did not decode (exit 0 on precomp).
        SetBits(StreamInfo^.Option, 1, 28, 1);
      end;
      // 0.9.9ar, 0.9.9as: and frames, by the other lz4 of that level (bits
      // 9..11). A frame that is not rebuilt may get a patch below, against
      // 1.11.1's bytes: only then are they made again
      if not Result and (X = LZ4F_CODEC) then
      begin
        Remake := False;
        for Kind in LZ4FrameKinds(I, GetBits(StreamInfo^.Option, 14, 1) = 0) do
        begin
          Remake := True;
          if not LZ4FrameStarts(OldInput, StreamInfo^.OldSize, NewInput,
            StreamInfo^.NewSize, Buffer, Y, LZ4FT, Kind) then
            continue;
          Res2 := NativeUInt(LZ4FrameEncode(NewInput, StreamInfo^.NewSize,
            Buffer, Y, LZ4FT, Kind));
          Result := (Res2 = NativeUInt(StreamInfo^.OldSize)) and
            CompareMem(OldInput, Buffer, StreamInfo^.OldSize);
          if Result then
          begin
            Res1 := StreamInfo^.OldSize;
            SetBits(StreamInfo^.Option, Kind, 9, 3);
            Params := Params + LZ4FrameKindName(Kind);
            break;
          end;
        end;
        if Remake and not Result and (PATCH_ALL or
          (StreamInfo^.Status >= TStreamStatus.Predicted) or
          (SOList[Instance][X].Count = 1)) and (DIFF_TOLERANCE > 0) then
          Res1 := LZ4F_compressFrame(Buffer, Y, NewInput,
            StreamInfo^.NewSize, @LZ4FT);
      end;
      if Result and (OldVer <> '') then
        Params := Params + ':v' + OldVer;
    end;
    Funcs^.LogProcess(LZ4Codecs[GetBits(StreamInfo^.Option, 0, 3)],
      PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize, Res1, Result);
    if Result or (StreamInfo^.Status >= TStreamStatus.Predicted) then
      break;
  end;
  if (Result = False) and (PATCH_ALL or
    (StreamInfo^.Status >= TStreamStatus.Predicted) or
    (SOList[Instance][X].Count = 1)) and (DIFF_TOLERANCE > 0) then
  begin
    Res2 := PrecompEncodePatchEx(Instance, OldInput, StreamInfo^.OldSize,
      Buffer, Res1, Output);
    Funcs^.LogPatch1(StreamInfo^.OldSize, Res1, Res2,
      Funcs^.AcceptPatch(StreamInfo^.OldSize, Res1, Res2));
    if Funcs^.AcceptPatch(StreamInfo^.OldSize, Res1, Res2) then
    begin
      SetBits(StreamInfo^.Option, 1, 31, 1);
      SOList[Instance][X].Add(I);
      Result := True;
    end;
  end;
  if Result then
  begin
    SetBits(StreamInfo^.Option, I, 3, 4);
    SOList[Instance][X].Add(I);
  end;
end;

function LZ4Restore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Params: String;
  X: Integer;
  Res1: NativeInt;
  Res2: NativeUInt;
  A, B, Cap: Integer;
  LZ4FT: LZ4F_preferences_t;
begin
  Result := False;
  X := GetBits(StreamInfo.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  // from the .ytp: no stream is of these, a damaged one says so (0.9.9au). Of
  // a block size lz4f does not have it gave back an error as the buffer's size
  if not (X in [LZ4_CODEC, LZ4HC_CODEC, LZ4F_CODEC]) or ((X = LZ4F_CODEC) and
    (GetBits(StreamInfo.Option, 15, 13) > 3)) then
    exit;
  Params := '';
  // Una sola capacidad para el buffer y para el dstCapacity que se le pasa a
  // lz4. Antes eran dos llamadas independientes que tenian que coincidir; si
  // se agranda una sin la otra, o se sobreasigna o se desborda.
  if X = LZ4F_CODEC then
  begin
    LZ4FillFrameInfo(LZ4FT, StreamInfo.Option, StreamInfo.NewSize);
    Cap := LZ4F_compressFrameBound(StreamInfo.NewSize, @LZ4FT) + LZ4F_ROOM;
  end
  else
    Cap := LZ4F_compressFrameBound(StreamInfo.NewSize, nil);
  Buffer := Funcs^.Allocator(Instance, Cap);
  case X of
    LZ4_CODEC:
      begin
        Params := 'a' + LZ4Accel(StreamInfo.Option, StreamInfo.Resource).ToString + ':' + 'b' +
          GetBits(StreamInfo.Option, 15, 13).ToString;
        if GetBits(StreamInfo.Option, 15, 13) = 0 then
        begin
          if GetBits(StreamInfo.Option, 28, 1) = 1 then
            Res1 := ytool_lz4v110_compress_fast(Input, Buffer,
              StreamInfo.NewSize, Cap, LZ4Accel(StreamInfo.Option,
              StreamInfo.Resource))
          else
            Res1 := LZ4_compress_fast(Input, Buffer, StreamInfo.NewSize, Cap,
              LZ4Accel(StreamInfo.Option, StreamInfo.Resource));
        end
        else
        begin
          if cctx1[Instance] = nil then
            cctx1[Instance] := LZ4_createStream;
          LZ4_resetStream(cctx1[Instance]);
          B := 0;
          Res1 := 0;
          while B < StreamInfo.NewSize do
          begin
            A := LZ4_compress_fast_continue(cctx1[Instance], PByte(Input) + B,
              Buffer + Res1, Min(GetBits(StreamInfo.Option, 15, 13) * 1024,
              StreamInfo.NewSize - B), StreamInfo.NewSize - Res1,
              LZ4Accel(StreamInfo.Option, StreamInfo.Resource));
            if A > 0 then
            begin
              Inc(B, GetBits(StreamInfo.Option, 15, 13) * 1024);
              Inc(Res1, A);
            end
            else
              break;
          end;
        end;
      end;
    LZ4HC_CODEC:
      begin
        Params := 'l' + GetBits(StreamInfo.Option, 3, 4).ToString + ':' + 'b' +
          GetBits(StreamInfo.Option, 15, 13).ToString;
        if GetBits(StreamInfo.Option, 15, 13) = 0 then
        begin
          if GetBits(StreamInfo.Option, 28, 2) = 3 then
            Res1 := ytool_lz4v110_compress_HC(Input, Buffer,
              StreamInfo.NewSize, Cap, GetBits(StreamInfo.Option, 3, 4))
          else if GetBits(StreamInfo.Option, 28, 2) = 2 then
            Res1 := ytool_lz4v112_compress_HC(Input, Buffer,
              StreamInfo.NewSize, Cap, GetBits(StreamInfo.Option, 3, 4))
          else if GetBits(StreamInfo.Option, 28, 1) = 1 then
            Res1 := ytool_lz4v175_compress_HC(Input, Buffer,
              StreamInfo.NewSize, Cap, GetBits(StreamInfo.Option, 3, 4))
          else
            Res1 := LZ4_compress_HC(Input, Buffer, StreamInfo.NewSize, Cap,
              GetBits(StreamInfo.Option, 3, 4));
        end
        else
        begin
          if cctx2[Instance] = nil then
            cctx2[Instance] := LZ4_createStreamHC;
          LZ4_resetStreamHC(cctx2[Instance], GetBits(StreamInfo.Option, 3, 4));
          B := 0;
          Res1 := 0;
          while B < StreamInfo.NewSize do
          begin
            A := LZ4_compress_HC_continue(cctx2[Instance], PByte(Input) + B,
              Buffer + Res1, Min(GetBits(StreamInfo.Option, 15, 13) * 1024,
              StreamInfo.NewSize - B), StreamInfo.NewSize - Res1);
            if A > 0 then
            begin
              Inc(B, GetBits(StreamInfo.Option, 15, 13) * 1024);
              Inc(Res1, A);
            end
            else
              break;
          end;
        end;
      end;
    LZ4F_CODEC:
      begin
        // The same descriptor Process built (LZ4FillFrameInfo), or decode
        // rebuilds a different frame.
        LZ4FillFrameInfo(LZ4FT, StreamInfo.Option, StreamInfo.NewSize);
        LZ4FT.compressionLevel := GetBits(StreamInfo.Option, 3, 4);
        Params := 'l' + GetBits(StreamInfo.Option, 3, 4).ToString + ':' + 'b' +
          (GetBits(StreamInfo.Option, 15, 13) + 4).ToString + ':' + 'd' +
          GetBits(StreamInfo.Option, 14, 1).ToString;
        A := GetBits(StreamInfo.Option, 9, 3);
        Params := Params + LZ4FrameKindName(A);
        Res1 := LZ4FrameEncode(Input, StreamInfo.NewSize, Buffer, Cap, LZ4FT,
          A);
      end;
  end;
  Funcs^.LogRestore(LZ4Codecs[GetBits(StreamInfo.Option, 0, 3)], PChar(Params),
    StreamInfo.OldSize, StreamInfo.NewSize, Res1, True);
  if GetBits(StreamInfo.Option, 31, 1) = 1 then
  begin
    Res2 := PrecompDecodePatchEx(Instance, InputExt, StreamInfo.ExtSize, Buffer,
      Res1, Output);
    Funcs^.LogPatch2(StreamInfo.OldSize, Res1, StreamInfo.ExtSize, Res2 > 0);
    if Res2 = StreamInfo.OldSize then
      Result := True;
    exit;
  end;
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
for I := Low(LZ4Codecs) to High(LZ4Codecs) do
begin
  Codec.Names := Codec.Names + [LZ4Codecs[I]];
  StockMethods.Add(LZ4Codecs[I]);
end;
Codec.Initialised := False;
Codec.Init := @LZ4Init;
Codec.Free := @LZ4Free;
Codec.Parse := @LZ4Parse;
Codec.Scan1 := @LZ4Scan1;
Codec.Scan2 := @LZ4Scan2;
Codec.Process := @LZ4Process;
Codec.Restore := @LZ4Restore;
SetLength(CodecAvailable, Length(Codec.Names));
SetLength(CodecEnabled, Length(Codec.Names));

end.
