unit PrecompZLib;

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  ZLibDLL, PreflateDLL, LibDeflateDLL,
  Utils,
  PrecompUtils,
  SysUtils, StrUtils, Classes, Math;

var
  Codec: TPrecompressor;

implementation

const
  // Slot 1 was 'reflate' (needs RAW2HIF_DLL/HIF2RAW_DLL, closed and not
  // available anywhere). Removed in 0.9.9a; the slot stays so the codec
  // numbers stored in the container do not move.
  ZlibCodecs: array of PChar = ['zlib', '', 'preflate', 'png', 'libdeflate'];
  CODEC_COUNT = 5;
  ZLIB_CODEC = 0;
  // 1: reserved, was REFLATE_CODEC (see ZlibCodecs)
  PREFLATE_CODEC = 2;
  PNG_CODEC = 3;
  // 0.9.9c: deflate streams written by libdeflate (levels 0-12), which zlib
  // does not reproduce. Tried after zlib and before preflate.
  LIBDEFLATE_CODEC = 4;
  LD_MAXLEVEL = 12;
  // The order a stream goes to the enabled codecs in Scan1: an exact rebuild
  // (zlib, then libdeflate) before preflate's diff.
  CODEC_ORDER: array [0 .. CODEC_COUNT - 1] of Integer = (ZLIB_CODEC,
    LIBDEFLATE_CODEC, 1, PREFLATE_CODEC, PNG_CODEC);

const
  Z_WINBITS = 7;
  Z_SCANBYTES = 16;
  Z_WORKMEM = 65536;
  Z_MINSIZE = 128;
  Z_BLKSIZE = 512;
  P_HIFSIZE = 1048576;
  // A stream up to this size (packed or unpacked) tries the levels in one fixed order (ZFixed)
  // instead of each thread's own most-recently-used order: a small stream
  // that several levels rebuild alike kept whichever its thread tried first,
  // so with -t>1 the .ytp changed a few bytes from run to run (measured:
  // level 21 or 23 on 37-43 byte streams). Small streams cost little to try.
  Z_FIXEDMAX = 4096;

var
  SOList: array of array [0 .. CODEC_COUNT - 1] of TSOList;
  // [instance][level][memLevel][window][strategy]
  ZStream1: array of array [1 .. 9, 1 .. 9, 1 .. 7, 0 .. 3] of z_stream;
  // -cfgzlib:st<n> (xtool 0.9.9): the deflate strategy every attempt uses
  // (0 default, 1 filtered, 2 Huffman only, 3 RLE). Stored per stream in
  // Option bits 13-14, so decode needs no option; old containers have 0.
  ZStrategy: Integer = 0;
  ZStream2: array of array [0 .. 7] of z_stream;
  ZWinBits: Integer = Z_WINBITS;
  CodecAvailable, CodecEnabled: TArray<Boolean>;
  Scan2Pos: TArray<Integer>;
  Scan2SI: TArray<PStrInfo2>;
  // [instance][level]: libdeflate compressors, allocated when first used
  LDComp: array of array [0 .. LD_MAXLEVEL] of Pointer;
  // [codec]: the starting order of SOList, the same for every thread
  ZFixed: array [0 .. CODEC_COUNT - 1] of TArray<Integer>;

// the next level to try: ZFixed for a small stream, else the thread's list
function NextLevel(Instance, Codec: Integer; Fixed: Boolean;
  var FI, Level: Integer): Boolean;
begin
  if Fixed then
  begin
    Result := FI < Length(ZFixed[Codec]);
    if Result then
    begin
      Level := ZFixed[Codec][FI];
      Inc(FI);
    end;
  end
  else
    Result := SOList[Instance][Codec].Get(Level) >= 0;
end;

function LDCompressor(Instance, Level: Integer): Pointer;
begin
  if LDComp[Instance, Level] = nil then
    LDComp[Instance, Level] := libdeflate_alloc_compressor(Level);
  Result := LDComp[Instance, Level];
end;

function EncodePNG(Instance: Integer; Input: PByte; Pos, Size: NativeInt;
  Output: _PrecompOutput; Add: _PrecompAdd; Funcs: PPrecompFuncs): Integer;
const
  PNG_SIG = $A1A0A0D474E5089;
  PNG_HDR = $52444849;
  PNG_DAT = $54414449;
  PNG_END = $444E4549;
type
  PPNGStruct = ^TPNGStruct;

  TPNGStruct = packed record
    Size, Header: Integer;
  end;
var
  I, J: Integer;
  I64: Int64;
  CurPos: NativeInt;
  LStr: TPNGStruct;
  CRC: Cardinal;
  SI: _StrInfo1;
begin
  Result := 0;
  if Pos + 16 < Size then
  begin
    I64 := PNG_SIG;
    if (PInt64(Input + Pos)^ = I64) and (PInteger(Input + Pos + 12)^ = PNG_HDR)
    then
    begin
      Output(Instance, nil, 0);
      Inc(I64);
      Output(Instance, @I64, I64.Size);
      for I := 1 to 2 do
      begin
        CurPos := 8;
        LStr := PPNGStruct(Input + Pos + CurPos)^;
        LStr.Size := EndianSwap(LStr.Size);
        while (Pos + CurPos < Size) and (LStr.Header <> PNG_END) do
        begin
          CRC := EndianSwap(CRC32(0, Input + Pos + CurPos + LStr.Size.Size,
            LStr.Size + LStr.Header.Size));
          if CRC = PCardinal(Input + Pos + CurPos + SizeOf(TPNGStruct) +
            LStr.Size)^ then
          begin
            J := SizeOf(TPNGStruct) + LStr.Size + CRC.Size;
            if (LStr.Header = PNG_DAT) then
            begin
              if I = 1 then
              begin
                Output(Instance, Input + Pos + CurPos, SizeOf(TPNGStruct));
                Output(Instance, Input + Pos + CurPos + SizeOf(TPNGStruct) +
                  LStr.Size, CRC.Size);
              end
              else
                Output(Instance, Input + Pos + CurPos + SizeOf(TPNGStruct),
                  LStr.Size);
            end
            else if I = 1 then
              Output(Instance, Input + Pos + CurPos, J);
            Inc(CurPos, J);
          end
          else
            break;
          LStr := PPNGStruct(Input + Pos + CurPos)^;
          LStr.Size := EndianSwap(LStr.Size);
        end;
        if LStr.Header = PNG_END then
        begin
          J := SizeOf(TPNGStruct) + LStr.Size + CRC.Size;
          if I = 1 then
            Output(Instance, Input + Pos + CurPos, J);
          Inc(CurPos, J);
          if I = 2 then
          begin
            SI.Position := Pos;
            SI.OldSize := CurPos;
            SI.NewSize := CurPos;
            SI.Resource := 0;
            SI.Status := TStreamStatus.None;
            SI.Option := 0;
            SetBits(SI.Option, PNG_CODEC, 0, 3);
            if Assigned(Add) then
            begin
              Funcs^.LogScan1(ZlibCodecs[GetBits(SI.Option, 0, 3)], SI.Position,
                SI.OldSize, SI.NewSize);
              Add(Instance, @SI, nil, nil);
            end
            else
            begin
              Scan2Pos[Instance] := SI.Position;
              Scan2SI[Instance]^.OldSize := SI.OldSize;
              Scan2SI[Instance]^.NewSize := SI.NewSize;
              Scan2SI[Instance]^.Resource := SI.Resource;
              Scan2SI[Instance]^.Status := SI.Status;
              Scan2SI[Instance]^.Option := SI.Option;
              exit;
            end;
            Result := CurPos;
          end;
        end
        else
          break;
      end;
    end;
  end;
end;

// 0.9.9d: every read and write is bounded. InBuff comes from the container,
// so a damaged one gave chunk sizes that copied from and to anywhere (found
// by fuzzing the decoder); a chunk that does not fit is now a failure.
function DecodePNG(InBuff: PByte; InSize: NativeInt; OutBuff: PByte;
  Size: NativeInt): Boolean;
const
  PNG_SIG = $A1A0A0D474E5089;
  PNG_HDR = $52444849;
  PNG_DAT = $54414449;
  PNG_END = $444E4549;
type
  PPNGStruct = ^TPNGStruct;

  TPNGStruct = packed record
    Size, Header: Integer;
  end;
var
  I, J, K: Integer;
  I64: Int64;
  CurPos1, CurPos2, ReadPos: NativeInt;
  LStr: TPNGStruct;
  CRC: Cardinal;
begin
  CurPos1 := 0;
  CurPos2 := 0;
  Result := False;
  I64 := Succ(PNG_SIG);
  if (PInt64(InBuff)^ = I64) and (PInteger(InBuff + 12)^ = PNG_HDR) then
  begin
    Dec(I64);
    Move(I64, (OutBuff + CurPos2)^, I64.Size);
    for I := 1 to 2 do
    begin
      CurPos1 := 8;
      CurPos2 := 8;
      if CurPos1 + SizeOf(TPNGStruct) > InSize then
        exit;
      LStr := PPNGStruct(InBuff + CurPos1)^;
      LStr.Size := EndianSwap(LStr.Size);
      while LStr.Header <> PNG_END do
      begin
        if (LStr.Size < 0) or (LStr.Size > Size) then
          exit;
        if (LStr.Header = PNG_DAT) then
          J := SizeOf(TPNGStruct) + CRC.Size
        else
          J := SizeOf(TPNGStruct) + LStr.Size + CRC.Size;
        K := SizeOf(TPNGStruct) + LStr.Size + CRC.Size;
        if (CurPos1 + J > InSize) or (CurPos2 + K > Size) then
          exit;
        if (I = 2) and (LStr.Header = PNG_DAT) and
          ((ReadPos < 0) or (ReadPos + LStr.Size > InSize)) then
          exit;
        if I = 2 then
        begin
          if (LStr.Header = PNG_DAT) then
          begin
            Move((InBuff + CurPos1)^, (OutBuff + CurPos2)^, SizeOf(TPNGStruct));
            Move((InBuff + ReadPos)^, (OutBuff + CurPos2 + SizeOf(TPNGStruct))^,
              LStr.Size);
            Inc(ReadPos, LStr.Size);
            Move((InBuff + CurPos1 + SizeOf(TPNGStruct))^,
              (OutBuff + CurPos2 + SizeOf(TPNGStruct) + LStr.Size)^, CRC.Size);
          end
          else
            Move((InBuff + CurPos1)^, (OutBuff + CurPos2)^, J);
        end;
        Inc(CurPos1, J);
        Inc(CurPos2, K);
        if CurPos1 + SizeOf(TPNGStruct) > InSize then
          exit;
        LStr := PPNGStruct(InBuff + CurPos1)^;
        LStr.Size := EndianSwap(LStr.Size);
      end;
      if LStr.Header = PNG_END then
      begin
        J := SizeOf(TPNGStruct) + LStr.Size + CRC.Size;
        if (LStr.Size < 0) or (CurPos1 + J > InSize) or (CurPos2 + J > Size) then
          exit;
        if I = 2 then
          Move((InBuff + CurPos1)^, (OutBuff + CurPos2)^, J);
        Inc(CurPos1, J);
        Inc(CurPos2, J);
        if I = 1 then
          ReadPos := CurPos1
        else
          Result := True;
      end
      else
        break;
    end;
  end;
end;

function ZlibInit(Command: PChar; Count: Integer; Funcs: PPrecompFuncs)
  : Boolean;
var
  I: Integer;
  Options: TArray<Integer>;
  S: String;
  W, X, Y, Z: Integer;
begin
  Result := True;
  // -cfgzlib[:]st<n>[:rl<n>], as xtool 0.9.9 reads it: the rest of the
  // argument after "-cfgzlib", fields split on ':' or ','. rl (reflate's
  // level) has no use since reflate was removed.
  for I := 1 to ParamCount do
    if ParamStr(I).StartsWith('-cfgzlib', True) then
      for S in ParamStr(I).Substring(8).Split([':', ',']) do
        if S.StartsWith('st', True) and (Length(S) > 2) then
          ZStrategy := EnsureRange(StrToIntDef(S.Substring(2), 0), 0, 3);
  SetLength(SOList, Count);
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y] := TSOList.Create([], TSOMethod.MTF);
  SetLength(Scan2Pos, Count);
  SetLength(Scan2SI, Count);
  for X := Low(CodecAvailable) to High(CodecAvailable) do
  begin
    CodecAvailable[X] := False;
    CodecEnabled[X] := False;
  end;
  CodecAvailable[ZLIB_CODEC] := ZLibDLL.DLLLoaded;
  CodecAvailable[PREFLATE_CODEC] := PreflateDLL.DLLLoaded;
  CodecAvailable[PNG_CODEC] := ZLibDLL.DLLLoaded or PreflateDLL.DLLLoaded;
  CodecAvailable[LIBDEFLATE_CODEC] := LibDeflateDLL.DLLLoaded;
  SetLength(LDComp, Count);
  for X := Low(LDComp) to High(LDComp) do
    FillChar(LDComp[X], SizeOf(LDComp[X]), 0);
  X := 0;
  while Funcs^.GetCodec(Command, X, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, X, False);
    if (CompareText(S, ZlibCodecs[ZLIB_CODEC]) = 0) and ZLibDLL.DLLLoaded then
    begin
      CodecEnabled[ZLIB_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        for I := Low(SOList) to High(SOList) do
          SOList[I][ZLIB_CODEC].Update
            ([StrToInt(Funcs^.GetParam(Command, X, 'l'))], True);
      if Funcs^.GetParam(Command, X, 'w') <> '' then
        ZWinBits := EnsureRange(StrToInt(Funcs^.GetParam(Command, X, 'w'))
          - 8, 1, 7);
    end
    else if (CompareText(S, ZlibCodecs[PREFLATE_CODEC]) = 0) and PreflateDLL.DLLLoaded
    then
      CodecEnabled[PREFLATE_CODEC] := True
    else if (CompareText(S, ZlibCodecs[PNG_CODEC]) = 0) then
      CodecEnabled[PNG_CODEC] := True
    else if (CompareText(S, ZlibCodecs[LIBDEFLATE_CODEC]) = 0) and
      LibDeflateDLL.DLLLoaded then
    begin
      CodecEnabled[LIBDEFLATE_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        for I := Low(SOList) to High(SOList) do
          SOList[I][LIBDEFLATE_CODEC].Update
            ([EnsureRange(StrToInt(Funcs^.GetParam(Command, X, 'l')), 0,
            LD_MAXLEVEL)], True);
    end;
    Inc(X);
  end;
  if CodecAvailable[ZLIB_CODEC] then
  begin
    SetLength(ZStream1, Count);
    for W := Low(ZStream1) to High(ZStream1) do
      for X := Low(ZStream1[W]) to High(ZStream1[W]) do
        for Y := Low(ZStream1[W, X]) to High(ZStream1[W, X]) do
          for Z := Low(ZStream1[W, X, Y]) to High(ZStream1[W, X, Y]) do
            FillChar(ZStream1[W, X, Y, Z], SizeOf(ZStream1[W, X, Y, Z]), 0);
  end;
  if not BoolArray(CodecAvailable, False) then
  begin
    SetLength(ZStream2, Count);
    for X := Low(ZStream2) to High(ZStream2) do
      for Y := Low(ZStream2[X]) to High(ZStream2[X]) do
        FillChar(ZStream2[X, Y], SizeOf(z_stream), 0);
    for X := Low(SOList) to High(SOList) do
      for Y := Low(SOList[X]) to High(SOList[X]) do
      begin
        SetLength(Options, 0);
        case Y of
          ZLIB_CODEC:
            for I := 11 to 99 do
              if I mod 10 <> 0 then
                Insert(I, Options, Length(Options));
          LIBDEFLATE_CODEC:
            for I := 0 to LD_MAXLEVEL do
              Insert(I, Options, Length(Options));
        end;
        if SOList[X, Y].Count = 0 then
        begin
          SOList[X, Y].Update(Options);
          case Y of
            ZLIB_CODEC:
              begin
                SOList[X, Y].Add(99);
                SOList[X, Y].Add(18);
                SOList[X, Y].Add(58);
                SOList[X, Y].Add(68);
                SOList[X, Y].Add(98);
              end;
            // the levels most programs use, tried first
            LIBDEFLATE_CODEC:
              begin
                SOList[X, Y].Add(12);
                SOList[X, Y].Add(9);
                SOList[X, Y].Add(1);
                SOList[X, Y].Add(6);
              end;
          end;
        end;
      end;
    for Y := Low(ZFixed) to High(ZFixed) do
    begin
      SetLength(ZFixed[Y], 0);
      if Length(SOList) > 0 then
      begin
        SOList[0, Y].Index := 0;
        while SOList[0, Y].Get(I) >= 0 do
          Insert(I, ZFixed[Y], Length(ZFixed[Y]));
        SOList[0, Y].Index := 0;
      end;
    end;
  end
  else
    Result := False;
end;

procedure ZlibFree(Funcs: PPrecompFuncs);
var
  I, W, X, Y, Z: Integer;
begin
  for X := Low(SOList) to High(SOList) do
    for Y := Low(SOList[X]) to High(SOList[X]) do
      SOList[X, Y].Free;
  for X := Low(LDComp) to High(LDComp) do
    for Y := Low(LDComp[X]) to High(LDComp[X]) do
      if LDComp[X, Y] <> nil then
        libdeflate_free_compressor(LDComp[X, Y]);
  LDComp := nil;
  if CodecAvailable[ZLIB_CODEC] then
  begin
    for W := Low(ZStream1) to High(ZStream1) do
      for X := Low(ZStream1[W]) to High(ZStream1[W]) do
        for Y := Low(ZStream1[W, X]) to High(ZStream1[W, X]) do
          for Z := Low(ZStream1[W, X, Y]) to High(ZStream1[W, X, Y]) do
            for I := 0 to 3 do
              if Assigned(ZStream1[W, X, Y, Z, I].zalloc) then
                deflateEnd(ZStream1[W, X, Y, Z, I]);
  end;
  if not BoolArray(CodecAvailable, False) then
  begin
    for X := Low(ZStream2) to High(ZStream2) do
      for Y := Low(ZStream2[X]) to High(ZStream2[X]) do
        if Assigned(ZStream2[X, Y].zalloc) then
          inflateEnd(ZStream2[X, Y]);
  end;
end;

function ZlibParse(Command: PChar; Option: PInteger;
  Funcs: PPrecompFuncs): Boolean;
var
  S: String;
  I: Integer;
begin
  Result := False;
  Option^ := 0;
  SetBits(Option^, ZWinBits, 10, 3);
  I := 0;
  while Funcs^.GetCodec(Command, I, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, I, False);
    if (CompareText(S, ZlibCodecs[ZLIB_CODEC]) = 0) and ZLibDLL.DLLLoaded then
    begin
      SetBits(Option^, ZLIB_CODEC, 0, 3);
      if Funcs^.GetParam(Command, I, 'l') <> '' then
        SetBits(Option^, StrToInt(Funcs^.GetParam(Command, I, 'l')), 3, 7);
      if Funcs^.GetParam(Command, I, 'w') <> '' then
        SetBits(Option^, EnsureRange(StrToInt(Funcs^.GetParam(Command, I, 'w'))
          - 8, 1, 7), 10, 3);
      Result := True;
    end
    else if (CompareText(S, ZlibCodecs[PREFLATE_CODEC]) = 0) and PreflateDLL.DLLLoaded
    then
    begin
      SetBits(Option^, PREFLATE_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, ZlibCodecs[PNG_CODEC]) = 0) then
    begin
      SetBits(Option^, PNG_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, ZlibCodecs[LIBDEFLATE_CODEC]) = 0) and
      LibDeflateDLL.DLLLoaded then
    begin
      SetBits(Option^, LIBDEFLATE_CODEC, 0, 3);
      if Funcs^.GetParam(Command, I, 'l') <> '' then
        SetBits(Option^, EnsureRange(StrToInt(Funcs^.GetParam(Command, I, 'l')),
          0, LD_MAXLEVEL), 3, 7);
      Result := True;
    end;
    Inc(I);
  end;
end;

procedure ZlibScan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  Buffer: PByte;
  Pos: NativeInt;
  Res: Integer;
  I, J: Integer;

  ZStream: z_streamp;
  IsZlib: Boolean;
  Level: Integer;
  WinBits: Byte;
  ScanBytes: Integer;
  SI: _StrInfo1;
  LastIn, LastOut: Cardinal;
begin
  if BoolArray(CodecEnabled, False) then
    if Assigned(Add) then
      exit;
  for I := Low(ZStream2[Instance]) to High(ZStream2[Instance]) do
    if not Assigned(ZStream2[Instance, I].zalloc) then
      inflateInit2(ZStream2[Instance, I], -(I + 8));
  Pos := 0;
  Buffer := Funcs^.Allocator(Instance, Z_WORKMEM);
  IsZlib := False;
  while Pos < Size do
  begin
    if CodecEnabled[PNG_CODEC] then
    begin
      if PInt64(Input + Pos)^ = $A1A0A0D474E5089 then
      begin
        Res := EncodePNG(Instance, Input, Pos, SizeEx, Output, Add, Funcs);
        if Res > 0 then
        begin
          if not Assigned(Add) then
            exit;
          Inc(Pos, Res);
          continue;
        end;
      end;
      if (CodecEnabled[ZLIB_CODEC] = False) and
        (CodecEnabled[PREFLATE_CODEC] = False) then
      begin
        Inc(Pos);
        continue;
      end;
    end;
    Res := PInteger(Input + Pos)^;
    for I := 1 to 3 do
    begin
      if LongRec(Res).Bytes[0] <> LongRec(Res).Bytes[I] then
        break;
    end;
    if (I = 3) or (LongRec(Res).Lo = LongRec(Res).Hi) then
    begin
      Inc(Pos);
      continue;
    end;
    // The 2-byte zlib header sits at Pos-2..Pos-1, so Pos = 2 is the first
    // valid position. 0.7.9 required Pos >= 3 and missed a zlib stream that
    // starts at byte 0 of a block (xtool 0.9.9 finds it: 200/200 vs 199/200
    // on 21_zlib_many.bin).
    if (Pos >= 2) and ((Input + Pos - 2)^ and $F = 8) and
      ((Input + Pos - 1)^ and $20 = 0) and
      (EndianSwap(PWord(Input + Pos - 2)^) mod $1F = 0) and
      ((Input + Pos)^ and 7 <> $7) then
    begin
      WinBits := (Input + Pos - 2)^ shr 4;
      if WinBits = ZWinBits then
      begin
        ZStream := @ZStream2[Instance, WinBits];
        Level := (Input + Pos - 1)^ shr $6;
        IsZlib := True;
      end;
    end
    else
      IsZlib := False;
    if IsZlib or ((Input + Pos)^ and 7 in [$4, $5]) then
    begin
      if not IsZlib then
      begin
        WinBits := ZWinBits;
        ZStream := @ZStream2[Instance, WinBits];
        Level := -1;
      end;
      if WinBits = 7 then
        ScanBytes := Z_SCANBYTES
      else
        ScanBytes := Z_MINSIZE;
      IsZlib := False;
      LastIn := 0;
      LastOut := 0;
      ZStream^.next_in := Pointer(Input + Pos);
      ZStream^.avail_in := ScanBytes;
      ZStream^.next_out := Pointer(Buffer);
      ZStream^.avail_out := Z_WORKMEM;
      inflateReset(ZStream^);
      Res := inflate(ZStream^, Z_SYNC_FLUSH);
      if (Res in [Z_OK, Z_STREAM_END]) and (ZStream^.total_in = ScanBytes) then
      begin
        Output(Instance, nil, 0);
        I := Z_WORKMEM - ZStream^.avail_out;
        Output(Instance, Buffer, I);
        ZStream^.avail_in := (SizeEx - Pos) - ScanBytes;
        while Res <> Z_STREAM_END do
        begin
          ZStream^.next_out := Pointer(Buffer);
          ZStream^.avail_out := Z_WORKMEM;
          Res := inflate(ZStream^, Z_BLOCK);
          if not(Res in [Z_OK, Z_STREAM_END]) then
          begin
            if { (Res <> Z_DATA_ERROR) and } (LastIn >= Z_MINSIZE) then
              Res := Z_STREAM_END;
            break;
          end;
          LastIn := ZStream^.total_in;
          LastOut := ZStream^.total_out;
          I := Z_WORKMEM - ZStream^.avail_out;
          Output(Instance, Buffer, I);
        end;
        if (Res = Z_STREAM_END) and (LastIn > ScanBytes)
        { and (ZStream^.total_out > ZStream^.total_in) }
        then
        begin
          SI.Position := Pos;
          SI.OldSize := LastIn;
          SI.NewSize := LastOut;
          SI.Resource := 0;
          SI.Option := 0;
          if Level >= 0 then
          begin
            case Level of
              0:
                SetBits(SI.Option, 1, 3, 7);
              1:
                SetBits(SI.Option, 5, 3, 7);
              2:
                SetBits(SI.Option, 6, 3, 7);
              3:
                SetBits(SI.Option, 9, 3, 7);
            end;
            SI.Status := TStreamStatus.Predicted;
          end
          else
            SI.Status := TStreamStatus.None;
          SetBits(SI.Option, WinBits, 10, 3);
          if not((Input + Pos)^ and 7 in [$4, $5]) then
            SetBits(SI.Option, 1, 13, 1);
          for J := Low(CODEC_ORDER) to High(CODEC_ORDER) do
          begin
            I := CODEC_ORDER[J];
            if (I = ZLIB_CODEC) and (WinBits = 0) then
              SetBits(SI.Option, 1, 10, 3);
            SetBits(SI.Option, I, 0, 3);
            if CodecEnabled[I] or
              (CodecAvailable[I] and not Assigned(Add)) then
            begin
              if Assigned(Add) then
              begin
                Funcs^.LogScan1(ZlibCodecs[GetBits(SI.Option, 0, 3)],
                  SI.Position, SI.OldSize, SI.NewSize);
                Add(Instance, @SI, nil, nil);
              end
              else
              begin
                Scan2Pos[Instance] := SI.Position;
                Scan2SI[Instance]^.OldSize := SI.OldSize;
                Scan2SI[Instance]^.NewSize := SI.NewSize;
                Scan2SI[Instance]^.Resource := SI.Resource;
                Scan2SI[Instance]^.Status := SI.Status;
                Scan2SI[Instance]^.Option := SI.Option;
                exit;
              end;
              break;
            end;
          end;
          Inc(Pos, SI.OldSize);
          continue;
        end
        else
          Output(Instance, nil, 0);
      end;
    end;
    Inc(Pos);
  end;
end;

function ZLibScan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Res: Integer;
  I: Integer;
  ZStream: z_streamp;
  LastIn, LastOut: Cardinal;
begin
  Result := False;
  Scan2Pos[Instance] := 0;
  Scan2SI[Instance] := StreamInfo;
  Scan2SI[Instance]^.OldSize := 0;
  ZlibScan1(Instance, Depth, Input, Size, Size, Output, nil, Funcs);
  Result := Scan2SI[Instance]^.OldSize > 0;
  if Result then
  begin
    Offset^ := Scan2Pos[Instance];
    Funcs^.LogScan2(ZlibCodecs[GetBits(StreamInfo^.Option, 0, 3)],
      StreamInfo^.OldSize, StreamInfo^.NewSize);
  end;
end;

function ZlibProcess(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;

  function IsValidLevel(CLevel, ZLevel: Integer): Boolean;
  begin
    Result := False;
    case CLevel of
      1, 6:
        Result := CLevel = ZLevel;
      2 .. 5:
        Result := ZLevel = 5;
      7 .. 9:
        Result := ZLevel = 9;
    end;
  end;

var
  Buffer, Ptr: PByte;
  Params: String;
  Res1, Res2: Integer;
  L, M: Integer;
  I, J: Integer;
  FI: Integer;
  Fixed: Boolean;
  X: Integer;
  ZStream: z_streamp;
  Verified: Boolean;
  CRC: Cardinal;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if (X <> PNG_CODEC) and not CodecReady(CodecAvailable, X) then
    exit;
  Params := '';
  case X of
    ZLIB_CODEC:
      begin
        Buffer := Funcs^.Allocator(Instance, Z_WORKMEM);
        SOList[Instance][ZLIB_CODEC].Index := 0;
        Fixed := (StreamInfo^.OldSize <= Z_FIXEDMAX) or
          (StreamInfo^.NewSize <= Z_FIXEDMAX);
        FI := 0;
        while NextLevel(Instance, ZLIB_CODEC, Fixed, FI, I) do
        begin
          L := I div 10;
          M := I mod 10;
          if StreamInfo^.Status >= TStreamStatus.Predicted then
          begin
            if InRange(GetBits(StreamInfo^.Option, 3, 7), 1, 9) then
            begin
              if not IsValidLevel(L, GetBits(StreamInfo^.Option, 3, 7)) then
                continue;
            end
            else
            begin
              if GetBits(StreamInfo^.Option, 3, 7) <> I then
                continue;
              if StreamInfo^.Status = TStreamStatus.Database then
                Result := True;
            end;
          end;
          // Every encode attempt uses -cfgzlib's strategy; a stream from the
          // database already carries its own in these bits.
          if StreamInfo^.Status <> TStreamStatus.Database then
            SetBits(StreamInfo^.Option, ZStrategy, 13, 2);
          Params := 'l' + I.ToString + ':' + 'w' +
            (GetBits(StreamInfo^.Option, 10, 3) + 8).ToString +
            IfThen(GetBits(StreamInfo^.Option, 13, 2) > 0,
            ':st' + GetBits(StreamInfo^.Option, 13, 2).ToString, '');
          ZStream := @ZStream1[Instance, L, M,
            GetBits(StreamInfo^.Option, 10, 3), GetBits(StreamInfo^.Option, 13, 2)];
          if not Assigned(ZStream^.zalloc) then
            deflateInit2(ZStream^, L, Z_DEFLATED,
              -(GetBits(StreamInfo^.Option, 10, 3) + 8), M,
              GetBits(StreamInfo^.Option, 13, 2));
          if not Result then
          begin
            ZStream^.next_in := Pointer(NewInput);
            ZStream^.avail_in := StreamInfo^.NewSize;
            deflateReset(ZStream^);
            repeat
              ZStream^.next_out := Pointer(Buffer);
              ZStream^.avail_out := Z_BLKSIZE;
              Res1 := deflate(ZStream^, Z_FINISH);
              if Res1 < 0 then
                raise EZCompressionError.Create(string(_z_errmsg[2 - Res1]));
              Res2 := Z_BLKSIZE - ZStream^.avail_out;
              Verified := CompareMem(PByte(OldInput) + ZStream^.total_out -
                Res2, Buffer, Res2);
              if not Verified then
                break;
            until (ZStream^.avail_in = 0) and (ZStream^.avail_out > 0);
          end
          else
            ZStream.total_out := StreamInfo^.OldSize;
          Funcs^.LogProcess(ZlibCodecs[GetBits(StreamInfo^.Option, 0, 3)],
            PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize,
            ZStream^.total_out, (Result = True) or
            (Verified and (Res1 = Z_STREAM_END)));
          if (Result = True) or (Verified and (Res1 = Z_STREAM_END)) then
          begin
            SetBits(StreamInfo^.Option, I, 3, 7);
            SOList[Instance][ZLIB_CODEC].Add(I);
            Result := True;
            break;
          end;
        end;
        if Result = False then
        begin
          if CodecEnabled[LIBDEFLATE_CODEC] then
          begin
            SetBits(StreamInfo^.Option, LIBDEFLATE_CODEC, 0, 3);
            Result := ZlibProcess(Instance, Depth, OldInput, NewInput,
              StreamInfo, Output, Funcs);
          end
          else if CodecEnabled[PREFLATE_CODEC] then
          begin
            SetBits(StreamInfo^.Option, PREFLATE_CODEC, 0, 3);
            Result := ZlibProcess(Instance, Depth, OldInput, NewInput,
              StreamInfo, Output, Funcs);
          end;
        end;
      end;
    LIBDEFLATE_CODEC:
      begin
        // One call per level over the whole stream (libdeflate has no
        // streaming API to stop at the first different byte, as zlib's
        // check does): the level found last is tried first.
        Res2 := libdeflate_deflate_compress_bound(nil, StreamInfo^.NewSize);
        Buffer := Funcs^.Allocator(Instance, Res2);
        SOList[Instance][LIBDEFLATE_CODEC].Index := 0;
        Fixed := (StreamInfo^.OldSize <= Z_FIXEDMAX) or
          (StreamInfo^.NewSize <= Z_FIXEDMAX);
        FI := 0;
        while NextLevel(Instance, LIBDEFLATE_CODEC, Fixed, FI, I) do
        begin
          if (StreamInfo^.Status = TStreamStatus.Database) and
            (GetBits(StreamInfo^.Option, 3, 7) <> I) then
            continue;
          Res1 := libdeflate_deflate_compress(LDCompressor(Instance, I),
            NewInput, StreamInfo^.NewSize, Buffer, Res2);
          Verified := (Res1 = StreamInfo^.OldSize) and
            CompareMem(OldInput, Buffer, Res1);
          Params := 'l' + I.ToString;
          Funcs^.LogProcess(ZlibCodecs[LIBDEFLATE_CODEC], PChar(Params),
            StreamInfo^.OldSize, StreamInfo^.NewSize, Res1, Verified);
          if Verified then
          begin
            SetBits(StreamInfo^.Option, I, 3, 7);
            SOList[Instance][LIBDEFLATE_CODEC].Add(I);
            Result := True;
            break;
          end;
        end;
        if (Result = False) and CodecEnabled[PREFLATE_CODEC] then
        begin
          SetBits(StreamInfo^.Option, PREFLATE_CODEC, 0, 3);
          Result := ZlibProcess(Instance, Depth, OldInput, NewInput,
            StreamInfo, Output, Funcs);
        end;
      end;
    PREFLATE_CODEC:
      begin
        Res1 := StreamInfo^.NewSize;
        Res2 := P_HIFSIZE;
        Buffer := Funcs^.Allocator(Instance, Res2);
        Params := '';
        if preflate_decode(OldInput, StreamInfo^.OldSize, NewInput, @Res1,
          Buffer, @Res2) then
        begin
          Output(Instance, Buffer, Res2);
          Result := True;
        end;
        Funcs^.LogProcess(ZlibCodecs[GetBits(StreamInfo^.Option, 0, 3)],
          PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize + Res2,
          StreamInfo^.OldSize, Result);
      end;
    PNG_CODEC:
      begin
        Buffer := Funcs^.Allocator(Instance, StreamInfo^.OldSize);
        if DecodePNG(NewInput, StreamInfo^.NewSize, Buffer, StreamInfo^.OldSize) then
          Result := CompareMem(OldInput, Buffer, StreamInfo^.OldSize);
        Funcs^.LogProcess(ZlibCodecs[GetBits(StreamInfo^.Option, 0, 3)],
          PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize,
          StreamInfo^.OldSize, Result);
      end;
  end;
end;

function ZlibRestore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Params: String;
  Res1, Res2: Integer;
  L, M: Integer;
  I, J: Integer;
  X: Integer;
  ZStream: z_streamp;
begin
  Result := False;
  X := GetBits(StreamInfo.Option, 0, 3);
  if (X <> PNG_CODEC) and not CodecReady(CodecAvailable, X) then
    exit;
  Params := '';
  case X of
    ZLIB_CODEC:
      begin
        Buffer := Funcs^.Allocator(Instance, Z_WORKMEM);
        L := GetBits(StreamInfo.Option, 3, 7) div 10;
        M := GetBits(StreamInfo.Option, 3, 7) mod 10;
        Params := 'l' + GetBits(StreamInfo.Option, 3, 7).ToString + ':' + 'w' +
          (GetBits(StreamInfo.Option, 10, 3) + 8).ToString +
          IfThen(GetBits(StreamInfo.Option, 13, 2) > 0,
          ':st' + GetBits(StreamInfo.Option, 13, 2).ToString, '');
        // from the .ytp: a damaged one gave indexes outside ZStream1 (0.9.9x)
        if not (InRange(L, 1, 9) and InRange(M, 1, 9) and
          (GetBits(StreamInfo.Option, 10, 3) >= 1)) then
          exit;
        ZStream := @ZStream1[Instance, L, M, GetBits(StreamInfo.Option, 10, 3),
          GetBits(StreamInfo.Option, 13, 2)];
        if not Assigned(ZStream^.zalloc) then
          deflateInit2(ZStream^, L, Z_DEFLATED,
            -(GetBits(StreamInfo.Option, 10, 3) + 8), M,
            GetBits(StreamInfo.Option, 13, 2));
        ZStream^.next_in := Pointer(Input);
        ZStream^.avail_in := StreamInfo.NewSize;
        deflateReset(ZStream^);
        repeat
          ZStream^.next_out := Pointer(Buffer);
          ZStream^.avail_out := Z_WORKMEM;
          Res1 := deflate(ZStream^, Z_FINISH);
          if Res1 < 0 then
            raise EZCompressionError.Create(string(_z_errmsg[2 - Res1]));
          Res2 := Z_WORKMEM - ZStream^.avail_out;
          Output(Instance, Buffer, Res2);
        until (ZStream^.avail_in = 0) and (ZStream^.avail_out > 0);
        Funcs^.LogRestore(ZlibCodecs[GetBits(StreamInfo.Option, 0, 3)],
          PChar(Params), StreamInfo.OldSize, StreamInfo.NewSize,
          ZStream^.total_out, True);
        Result := True;
      end;
    LIBDEFLATE_CODEC:
      begin
        I := GetBits(StreamInfo.Option, 3, 7);
        Params := 'l' + I.ToString;
        Res2 := libdeflate_deflate_compress_bound(nil, StreamInfo.NewSize);
        Buffer := Funcs^.Allocator(Instance, Res2);
        Res1 := 0;
        if InRange(I, 0, LD_MAXLEVEL) then
          Res1 := libdeflate_deflate_compress(LDCompressor(Instance, I), Input,
            StreamInfo.NewSize, Buffer, Res2);
        Result := Res1 > 0;
        if Result then
          Output(Instance, Buffer, Res1);
        Funcs^.LogRestore(ZlibCodecs[LIBDEFLATE_CODEC], PChar(Params),
          StreamInfo.OldSize, StreamInfo.NewSize, Res1, Result);
      end;
    PREFLATE_CODEC:
      begin
        Res1 := StreamInfo.OldSize;
        Buffer := Funcs^.Allocator(Instance, Res1);
        Params := '';
        if preflate_reencode(Input, StreamInfo.NewSize, InputExt,
          StreamInfo.ExtSize, Buffer, @Res1) then
        begin
          Output(Instance, Buffer, Res1);
          Result := True;
        end;
        Funcs^.LogRestore(ZlibCodecs[GetBits(StreamInfo.Option, 0, 3)],
          PChar(Params), StreamInfo.OldSize, StreamInfo.NewSize +
          StreamInfo.ExtSize, Res1, Result);
      end;
    PNG_CODEC:
      begin
        Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
        if DecodePNG(Input, StreamInfo.NewSize, Buffer, StreamInfo.OldSize) then
        begin
          Output(Instance, Buffer, StreamInfo.OldSize);
          Result := True;
        end;
        Funcs^.LogRestore(ZlibCodecs[GetBits(StreamInfo.Option, 0, 3)],
          PChar(Params), StreamInfo.OldSize, StreamInfo.NewSize,
          StreamInfo.OldSize, Result);
      end;
  end;
end;

var
  I: Integer;

initialization

Codec.Names := [];
for I := Low(ZlibCodecs) to High(ZlibCodecs) do
begin
  Codec.Names := Codec.Names + [ZlibCodecs[I]];
  StockMethods.Add(ZlibCodecs[I]);
end;
Codec.Initialised := False;
Codec.Init := @ZlibInit;
Codec.Free := @ZlibFree;
Codec.Parse := @ZlibParse;
Codec.Scan1 := @ZlibScan1;
Codec.Scan2 := @ZLibScan2;
Codec.Process := @ZlibProcess;
Codec.Restore := @ZlibRestore;
SetLength(CodecAvailable, Length(Codec.Names));
SetLength(CodecEnabled, Length(Codec.Names));

end.
