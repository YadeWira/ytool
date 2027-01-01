unit PrecompMedia;

{$POINTERMATH ON}

interface

uses
  BrunsliDLL, FLACDLL, PJADLL, PMPADLL, POADLL, PPADLL, VorbisSetups, WavPackDLL,
  Utils,
  PrecompUtils,
  SysUtils, Classes, Math;

var
  Codec: TPrecompressor;

const
  // 0.9.9r: the sounds of FMOD's FSB5 banks, through POA
  FSB_CODEC = 7;

implementation

const
  // Removed in 0.9.9a, their slots kept empty so no codec number stored in a
  // container ever means something else: 1 was 'packjpg' (replaced by 'pja',
  // which has a new number on purpose: an old packJPG stream must not reach
  // PJA's decoder), 3 was 'jojpeg' (no source or binary available anywhere),
  // 4 was 'packmp3' (PMPA, its successor, is not stable yet).
  // 0.9.9s: 3 is 'ppa'. jojpeg never wrote a stream in any ytool (it had no
  // library to run with), and the 3 bits of the option are all taken.
  // 0.9.9v: 4 is 'pmpa', packMP3's successor. No ytool that reads XTP2 ever
  // wrote a packMP3 stream (it went in 0.9.9a), and PMPA checks its own
  // magic, size and hash besides.
  MediaCodecs: array of PChar = ['flac', '', 'brunsli', 'ppa', 'pmpa',
    'wavpack', 'pja', 'fsb'];
  CODEC_COUNT = 8;
  FLAC_CODEC = 0;
  BRUNSLI_CODEC = 2;
  WAVPACK_CODEC = 5;
  PJA_CODEC = 6;
  // 0.9.9s: the PNG family (PNG, APNG, MNG, JNG), whole files, through PPA
  PPA_CODEC = 3;
  // 0.9.9v: MPEG audio (MP1, MP2, MP3, with their tags), through PMPA
  PMPA_CODEC = 4;

const
  FLAC_LEVEL = 5;

type
  PFlacEncCD = ^TFlacEncCD;

  TFlacEncCD = record
    Output: TMemoryStreamEx;
    Error: Boolean;
  end;

  PFlacDecCD = ^TFlacDecCD;

  TFlacDecCD = record
    Input, Output: TMemoryStreamEx;
  end;

  PWvEncCD = ^TWvEncCD;

  TWvEncCD = record
    Output: TMemoryStreamEx;
    Error: Boolean;
  end;

  PWvDecCD = ^TWvDecCD;

  TWvDecCD = record
    Input: TMemoryStreamEx;
  end;

var
  cctx, dctx: array of Pointer;
  ccd: array of TFlacEncCD;
  dcd: array of TFlacDecCD;
  wvenc: array of TWvEncCD;
  wvdec: array of TWvDecCD;
  FlacLevel: Integer = FLAC_LEVEL;
  PpaLevel: Integer = PPA_LEVEL_DEFAULT;
  CodecAvailable, CodecEnabled: TArray<Boolean>;
  RestoreOut: TArray<_PrecompOutput>;
  RestoreSize: TArray<Integer>;

const
  RIFF_SIGN = $46464952;
  WAVE_SIGN = $45564157;
  fmt_SIGN = $20746D66;
  data_SIGN = $61746164;

  WAVE_FORMAT_PCM = 1;
  WAVE_FORMAT_EXTENSIBLE = $FFFE;

type
  PRIFF_hdr = ^TRIFF_hdr;

  TRIFF_hdr = packed record
    chunk_id, chunk_size, form_type: Cardinal;
  end;

  PWAVE_hdr = ^TWAVE_hdr;

  TWAVE_hdr = packed record
    audio_format, num_channels: Word;
    sample_rate, byte_rate: Cardinal;
    block_align, bits_per_sample: Word;
  end;

  PWAVE_subchunk_hdr = ^TWAVE_subchunk_hdr;

  TWAVE_subchunk_hdr = packed record
    subchunk_id, subchunk_size: Cardinal;
  end;

  PWAVE_subformat = ^TWAVE_subformat;

  TWAVE_subformat = packed record
    f1: Cardinal;
    f2, f3: Word;
    f4: array [0 .. 7] of Byte;
  end;

  PWAVE_ext_hdr = ^TWAVE_ext_hdr;

  TWAVE_ext_hdr = packed record
    cb_size, valid_bits: Word;
    ch_mask: Cardinal;
    est: TWAVE_subformat;
  end;

function GetWAVEInfo(InBuff: PByte; InSize: NativeInt; wave_hdr: PWAVE_hdr;
  chunk_size, header_size: PCardinal): Boolean;
var
  Pos, LastPos: NativeInt;
  riffhdr: TRIFF_hdr;
  subchunk_hdr: TWAVE_subchunk_hdr;
  wave_hdr_ex: TWAVE_ext_hdr;
begin
  Result := False;
  Pos := 0;
  if InSize - Pos < SizeOf(TRIFF_hdr) then
    exit;
  Move((InBuff + Pos)^, riffhdr, SizeOf(TRIFF_hdr));
  Inc(Pos, SizeOf(TRIFF_hdr));
  if (riffhdr.chunk_id <> RIFF_SIGN) or (riffhdr.form_type <> WAVE_SIGN) then
    exit;
  while True do
  begin
    if InSize - Pos < SizeOf(TWAVE_subchunk_hdr) then
      exit;
    Move((InBuff + Pos)^, subchunk_hdr, SizeOf(TWAVE_subchunk_hdr));
    Inc(Pos, SizeOf(TWAVE_subchunk_hdr));
    if subchunk_hdr.subchunk_id = fmt_SIGN then
    begin
      LastPos := Pos;
      if InSize - Pos < SizeOf(TWAVE_hdr) then
        exit;
      Move((InBuff + Pos)^, wave_hdr^, SizeOf(TWAVE_hdr));
      Inc(Pos, SizeOf(TWAVE_hdr));
      if wave_hdr^.audio_format = WAVE_FORMAT_EXTENSIBLE then
      begin
        if InSize - Pos < SizeOf(TWAVE_ext_hdr) then
          exit;
        Move((InBuff + Pos)^, wave_hdr_ex, SizeOf(TWAVE_ext_hdr));
        Inc(Pos, SizeOf(TWAVE_ext_hdr));
        wave_hdr^.audio_format := wave_hdr_ex.est.f1;
      end
      else if wave_hdr^.audio_format <> WAVE_FORMAT_PCM then
        exit;
      Pos := LastPos + subchunk_hdr.subchunk_size;
    end
    else if subchunk_hdr.subchunk_id = data_SIGN then
    begin
      chunk_size^ := Min(subchunk_hdr.subchunk_size,
        (riffhdr.chunk_size + 8 - Pos));
      header_size^ := Pos;
      Result := chunk_size^ + header_size^ <= InSize;
      exit;
    end
    else
      Inc(Pos, subchunk_hdr.subchunk_size);
  end;
end;

function FlacEncoderWriteCB(encoder: Pointer; const Buffer; bytes: NativeUInt;
  samples, current_frame: Cardinal; client_data: PFlacEncCD): Integer cdecl;
begin
  try
    client_data^.Output.WriteBuffer(Buffer, bytes);
  except
    client_data^.Error := True;
  end;
  Result := 0;
end;

function FlacDecoderReadCB(decoder: Pointer; var Buffer; bytes: PNativeUInt;
  client_data: PFlacDecCD): Integer cdecl;
begin
  bytes^ := client_data^.Input.Read(Buffer, bytes^);
  if bytes^ > 0 then
    Result := 0
  else
    Result := 1;
end;

function FlacDecoderWriteCB(decoder: Pointer; frame: PFLAC__Frame;
  Buffer: Pointer; client_data: PFlacDecCD): Integer cdecl;
const
  CHUNK = 8192;
var
  I, J, N, Ch, Bps: Integer;
  X: Integer;
  // 3 bytes more: a sample is stored as 4 bytes, then the next one goes over
  // what is not its own
  Tmp: array [0 .. CHUNK + 3] of Byte;
begin
  // 0.9.9x: a block of samples at a time (it was one write a sample), and no
  // exception leaves through libFLAC: 1 = abort, FlacDecode returns 0
  Result := 1;
  try
    Ch := frame^.header.channels;
    Bps := frame^.header.bits_per_sample div 8;
    if Bps > 4 then
      exit;
    N := 0;
    for I := 0 to Integer(frame^.header.blocksize) - 1 do
      for J := 0 to Ch - 1 do
      begin
        X := PInteger(PNativeInt(Buffer)[J])[I];
        PInteger(@Tmp[N])^ := X;
        Inc(N, Bps);
        if N > CHUNK - 4 then
        begin
          client_data^.Output.WriteBuffer(Tmp[0], N);
          N := 0;
        end;
      end;
    if N > 0 then
      client_data^.Output.WriteBuffer(Tmp[0], N);
    Result := 0;
  except
    Result := 1;
  end;
end;

procedure FlacDecoderErrorCB(decoder: Pointer; Status: Integer;
  client_data: Pointer)cdecl;
begin

end;

function FlacEncode(ctx: Pointer; cd: PFlacEncCD; InBuff: PByte;
  InSize: Integer; OutBuff: PByte; OutSize: Integer;
  Level: Integer = 5): Integer;
const
  READSIZE = 1000;
var
  I, J, X: Integer;
  Ptr: PByte;
  wave_hdr: TWAVE_hdr;
  byte_per_sample: Word;
  data_size, hdr_size, smp_size: Cardinal;
  ok: Boolean;
  pcm: TArray<Integer>;
  SampleBuf: Cardinal;
begin
  Result := 0;
  ok := False;
  if GetWAVEInfo(InBuff, InSize, @wave_hdr, @data_size, @hdr_size) then
  begin
    ok := True;
    byte_per_sample := (wave_hdr.bits_per_sample + 7) div 8;
    smp_size := wave_hdr.num_channels * byte_per_sample;
    ok := ok and FLAC__stream_encoder_set_verify(ctx, True);
    ok := ok and FLAC__stream_encoder_set_compression_level(ctx, Level);
    ok := ok and FLAC__stream_encoder_set_channels(ctx, wave_hdr.num_channels);
    ok := ok and FLAC__stream_encoder_set_bits_per_sample(ctx,
      wave_hdr.bits_per_sample);
    ok := ok and FLAC__stream_encoder_set_sample_rate(ctx,
      wave_hdr.sample_rate);
  end;
  if ok then
    try
      cd^.Error := False;
      cd^.Output.Update(OutBuff, OutSize);
      cd^.Output.Size := 0;
      if FLAC__stream_encoder_init_stream(ctx, @FlacEncoderWriteCB, nil, nil,
        nil, cd) = 0 then
      begin
        Ptr := InBuff + hdr_size;
        SetLength(pcm, READSIZE * wave_hdr.num_channels);
        while True do
        begin
          X := 0;
          for I := 0 to READSIZE - 1 do
          begin
            if NativeInt(Ptr + smp_size - InBuff) > hdr_size + data_size then
              break;
            Inc(X);
            for J := 0 to wave_hdr.num_channels - 1 do
            begin
              if NativeInt(Ptr - InBuff) > hdr_size + data_size then
                break;
              { byte_per_sample can be < 4 (8/16/24-bit PCM) -- reading a
                full 4-byte Integer straight off Ptr would over-read past
                the actual sample (and, for the very last sample in the
                buffer, potentially past InBuff's allocation entirely).
                The extra bytes were always masked out by the GetBits calls
                below regardless of their value, but reading them at all is
                undefined behavior; copy exactly byte_per_sample bytes into
                a zeroed scratch value instead. }
              SampleBuf := 0;
              Move(Ptr^, SampleBuf, byte_per_sample);
              pcm[I * wave_hdr.num_channels + J] :=
                GetBits(SampleBuf, 0, Pred(wave_hdr.bits_per_sample)) -
                IfThen(GetBits(SampleBuf, Pred(wave_hdr.bits_per_sample),
                1) = 0, 0, 1 shl Pred(wave_hdr.bits_per_sample));
              Inc(Ptr, byte_per_sample);
            end;
          end;
          ok := ok and FLAC__stream_encoder_process_interleaved(ctx, pcm[0], X);
          if (NativeInt(Ptr + smp_size - InBuff) > hdr_size + data_size) or
            (ok = False) then
            break;
        end;
      end;
    finally
      FLAC__stream_encoder_finish(ctx);
      if ok and (cd^.Error = False) then
        Result := cd^.Output.Size;
    end;
end;

// 0.9.9ap: Frames samples of Ch channels of Bytes bytes each, no WAV header,
// into a .flac at OutBuff; its size, 0 if it does not fit or FLAC fails (it
// decodes what it writes and compares: set_verify)
function FlacEncodePCM(ctx: Pointer; cd: PFlacEncCD; InBuff: PByte;
  Frames, Ch, Bytes, Rate: Integer; OutBuff: PByte; OutSize: Integer;
  Level: Integer): Integer;
const
  BLOCK = 4096;
var
  I, N: Integer;
  ok: Boolean;
  pcm: TArray<Integer>;
begin
  Result := 0;
  ok := FLAC__stream_encoder_set_verify(ctx, True) and
    FLAC__stream_encoder_set_compression_level(ctx, Level) and
    FLAC__stream_encoder_set_channels(ctx, Ch) and
    FLAC__stream_encoder_set_bits_per_sample(ctx, Bytes * 8) and
    FLAC__stream_encoder_set_sample_rate(ctx, Rate);
  if not ok then
    exit;
  SetLength(pcm, BLOCK * Ch);
  cd^.Error := False;
  cd^.Output.Update(OutBuff, OutSize);
  cd^.Output.Size := 0;
  try
    ok := FLAC__stream_encoder_init_stream(ctx, @FlacEncoderWriteCB, nil, nil,
      nil, cd) = 0;
    while ok and not cd^.Error and (Frames > 0) do
    begin
      N := Min(Frames, BLOCK);
      case Bytes of
        1: for I := 0 to N * Ch - 1 do
            pcm[I] := PShortInt(InBuff)[I];
        2: for I := 0 to N * Ch - 1 do
            pcm[I] := PSmallInt(InBuff)[I];
      else
        for I := 0 to N * Ch - 1 do
          pcm[I] := InBuff[I * 3] or (InBuff[I * 3 + 1] shl 8) or
            (Integer(PShortInt(InBuff)[I * 3 + 2]) * 65536);
      end;
      ok := FLAC__stream_encoder_process_interleaved(ctx, pcm[0], N);
      Inc(InBuff, N * Ch * Bytes);
      Dec(Frames, N);
    end;
  finally
    ok := FLAC__stream_encoder_finish(ctx) and ok;
    if ok and not cd^.Error then
      Result := cd^.Output.Size;
  end;
end;

function FlacDecode(ctx: Pointer; cd: PFlacDecCD; InBuff: PByte;
  InSize: Integer; OutBuff: PByte; OutSize: Integer): Integer;
var
  ok: Boolean;
begin
  Result := 0;
  ok := False;
  cd^.Input.Update(InBuff, InSize);
  cd^.Input.Position := 0;
  cd^.Input.Size := InSize;
  cd^.Output.Update(OutBuff, OutSize);
  cd^.Output.Size := 0;
  try
    if FLAC__stream_decoder_init_stream(ctx, @FlacDecoderReadCB, nil, nil, nil,
      nil, @FlacDecoderWriteCB, nil, @FlacDecoderErrorCB, cd) = 0 then
    begin
      ok := True;
      ok := ok and FLAC__stream_decoder_process_until_end_of_stream(ctx);
    end;
  finally
    FLAC__stream_decoder_finish(ctx);
    if ok then
      Result := cd^.Output.Size;
  end;
end;

// ── WavPack (lossless audio codec, same model as FLAC: WAV->wv reversible) ──
function WvBlockOutCB(id, data: Pointer; bcount: Integer): Integer cdecl;
begin
  try
    PWvEncCD(id)^.Output.WriteBuffer(data^, bcount);
    Result := 1;
  except
    PWvEncCD(id)^.Error := True;
    Result := 0;
  end;
end;

function WvReadCB(id, data: Pointer; bcount: Integer): Integer cdecl;
begin
  Result := PWvDecCD(id)^.Input.Read(data^, bcount);
end;

function WvGetPosCB(id: Pointer): Int64 cdecl;
begin
  Result := PWvDecCD(id)^.Input.Position;
end;

function WvSetPosAbsCB(id: Pointer; pos: Int64): Integer cdecl;
begin
  PWvDecCD(id)^.Input.Position := pos;
  Result := 0;
end;

function WvSetPosRelCB(id: Pointer; delta: Int64; mode: Integer): Integer cdecl;
begin
  PWvDecCD(id)^.Input.Seek(delta, TSeekOrigin(mode));
  Result := 0;
end;

function WvPushBackCB(id: Pointer; c: Integer): Integer cdecl;
begin
  PWvDecCD(id)^.Input.Position := PWvDecCD(id)^.Input.Position - 1;
  Result := c;
end;

function WvGetLenCB(id: Pointer): Int64 cdecl;
begin
  Result := PWvDecCD(id)^.Input.Size;
end;

function WvCanSeekCB(id: Pointer): Integer cdecl;
begin
  Result := 1;
end;

function WavpackDecode(cd: PWvDecCD; InBuff: PByte; InSize: Integer;
  OutBuff: PByte; OutSize: Integer): Integer;
const
  READSIZE = 4096;
var
  reader: TWavpackStreamReader64;
  wpc: Pointer;
  err: array [0 .. 127] of AnsiChar;
  ch, bytes_ps: Integer;
  got, I: Cardinal;
  sbuf: TArray<Integer>;
  outp: PByte;
begin
  Result := 0;
  cd^.Input.Update(InBuff, InSize);
  cd^.Input.Position := 0;
  cd^.Input.Size := InSize;
  FillChar(reader, SizeOf(reader), 0);
  reader.read_bytes := @WvReadCB;
  reader.get_pos := @WvGetPosCB;
  reader.set_pos_abs := @WvSetPosAbsCB;
  reader.set_pos_rel := @WvSetPosRelCB;
  reader.push_back_byte := @WvPushBackCB;
  reader.get_length := @WvGetLenCB;
  reader.can_seek := @WvCanSeekCB;
  FillChar(err, SizeOf(err), 0);
  wpc := WavpackOpenFileInputEx64(@reader, cd, nil, @err[0], 0, 0);
  if wpc = nil then
    exit;
  try
    ch := WavpackGetNumChannels(wpc);
    bytes_ps := WavpackGetBytesPerSample(wpc);
    if (ch <= 0) or (bytes_ps <= 0) then
      exit;
    outp := OutBuff;
    SetLength(sbuf, READSIZE * ch);
    while True do
    begin
      got := WavpackUnpackSamples(wpc, @sbuf[0], READSIZE);
      if got = 0 then
        break;
      for I := 0 to (got * Cardinal(ch)) - 1 do
      begin
        if NativeInt(outp - OutBuff) + bytes_ps > OutSize then
          break;
        Move(sbuf[I], outp^, bytes_ps);
        Inc(outp, bytes_ps);
      end;
      if got < READSIZE then
        break;
    end;
    Result := outp - OutBuff;
  finally
    WavpackCloseFile(wpc);
  end;
end;

function WavpackEncode(ecd: PWvEncCD; dcd: PWvDecCD; InBuff: PByte;
  InSize: Integer; OutBuff: PByte; OutSize: Integer): Integer;
const
  READSIZE = 4096;
var
  I, J, X: Integer;
  Ptr: PByte;
  wave_hdr: TWAVE_hdr;
  byte_per_sample: Word;
  data_size, hdr_size, smp_size: Cardinal;
  total: Int64;
  wpc: Pointer;
  cfg: TWavpackConfig;
  pcm: TArray<Integer>;
  vbuf: TArray<Byte>;
  ok: Boolean;
begin
  Result := 0;
  if not GetWAVEInfo(InBuff, InSize, @wave_hdr, @data_size, @hdr_size) then
    exit;
  byte_per_sample := (wave_hdr.bits_per_sample + 7) div 8;
  smp_size := wave_hdr.num_channels * byte_per_sample;
  if smp_size = 0 then
    exit;
  total := data_size div smp_size;
  ecd^.Error := False;
  ecd^.Output.Update(OutBuff, OutSize);
  ecd^.Output.Size := 0;
  wpc := WavpackOpenFileOutput(@WvBlockOutCB, ecd, nil);
  if wpc = nil then
    exit;
  ok := True;
  try
    FillChar(cfg, SizeOf(cfg), 0);
    cfg.bytes_per_sample := byte_per_sample;
    cfg.bits_per_sample := wave_hdr.bits_per_sample;
    cfg.num_channels := wave_hdr.num_channels;
    cfg.sample_rate := wave_hdr.sample_rate;
    if WavpackSetConfiguration64(wpc, @cfg, total, nil) = 0 then
      exit;
    if WavpackPackInit(wpc) = 0 then
      exit;
    Ptr := InBuff + hdr_size;
    SetLength(pcm, READSIZE * wave_hdr.num_channels);
    while True do
    begin
      X := 0;
      for I := 0 to READSIZE - 1 do
      begin
        if NativeInt(Ptr + smp_size - InBuff) > hdr_size + data_size then
          break;
        Inc(X);
        for J := 0 to wave_hdr.num_channels - 1 do
        begin
          pcm[I * wave_hdr.num_channels + J] :=
            GetBits(PInteger(Ptr)^, 0, Pred(wave_hdr.bits_per_sample)) -
            IfThen(GetBits(PInteger(Ptr)^, Pred(wave_hdr.bits_per_sample),
            1) = 0, 0, 1 shl Pred(wave_hdr.bits_per_sample));
          Inc(Ptr, byte_per_sample);
        end;
      end;
      if X > 0 then
        if WavpackPackSamples(wpc, @pcm[0], X) = 0 then
        begin
          ok := False;
          break;
        end;
      if (NativeInt(Ptr + smp_size - InBuff) > hdr_size + data_size) or (X = 0)
      then
        break;
    end;
    if ok then
      if WavpackFlushSamples(wpc) = 0 then
        ok := False;
  finally
    WavpackCloseFile(wpc);
  end;
  if (not ok) or ecd^.Error or (ecd^.Output.Size <= 0) then
    exit;
  // VERIFY (libwavpack has no set_verify like FLAC): decode the just-created
  // .wv and require it to reproduce the EXACT original PCM; if not, fail -> literal.
  SetLength(vbuf, data_size);
  if data_size > 0 then
    if (WavpackDecode(dcd, OutBuff, ecd^.Output.Size, @vbuf[0], data_size)
      <> Integer(data_size)) or
      (not CompareMem(@vbuf[0], InBuff + hdr_size, data_size)) then
      exit;
  Result := ecd^.Output.Size;
end;

const
  JPG_HEADER = $D8FF;
  JPG_FOOTER = $D9FF;

function GetJPEGInfo(InBuff: PByte; InSize: NativeInt; ImageSize: PCardinal;
  IsProgressive: PBoolean): Boolean;
// https://github.com/schnaader/precomp-cpp/blob/master/precomp.cpp
var
  Pos: NativeInt;
  hasQuantTable: Boolean;
  done, found: Boolean;
  length: Integer;
  isMarker: Boolean;
  bytesRead: Cardinal;
begin
  Result := False;
  Pos := 0;
  done := False;
  found := False;
  if (PWord(InBuff)^ = JPG_HEADER) and ((InBuff + 2)^ = $FF) then
  begin
    Pos := 3;
    if (InBuff + Pos)^ in [$C0, $C2, $C4, $DB .. $FE] then
    begin
      hasQuantTable := (InBuff + Pos)^ = $DB;
      IsProgressive^ := (InBuff + Pos)^ = $C2;
      Pos := 2;
      repeat
        if (Pos + 5 > InSize) or ((InBuff + Pos)[0] <> $FF) then
          break;
        length := Integer((InBuff + Pos)[2]) * 256 + Integer((InBuff + Pos)[3]);
        case (InBuff + Pos)[1] of
          $DB:
            begin
              if (length <= 262) and (((length - 2) mod 65) = 0) and
                ((InBuff + Pos)[4] <= 3) then
              begin
                hasQuantTable := True;
                Inc(Pos, length + 2);
              end
              else
                done := True;
            end;
          $C4:
            begin
              done := (((InBuff + Pos)[4] and $F) > 3) or
                (((InBuff + Pos)[4] shr 4) > 1);
              Inc(Pos, length + 2);
            end;
          $DA:
            begin
              found := hasQuantTable;
              Inc(Pos, length + 2);
            end;
          $D9:
            done := True;
          $C2:
            begin
              IsProgressive^ := True;
              Inc(Pos, length + 2);
            end;
          $C0:
            begin
              done := (InBuff + Pos)[4] <> $08;
              Inc(Pos, length + 2);
            end;
        else
          Inc(Pos, length + 2);
        end;
      until done;
      if found then
        while Pos < InSize - 1 do
        begin
          if PWord(InBuff + Pos)^ = JPG_FOOTER then
          begin
            ImageSize^ := Pos + 2;
            Result := True;
            break;
          end;
          Inc(Pos);
        end;
    end;
  end;
end;

// What PJA takes: the JPEG family (JPEG, JPEG-LS, lossless JPEG) and JPEG 2000
// (raw codestreams and the JP2/JPX/MJ2 box formats). Each function returns the
// candidate's size in bytes, or 0. A candidate only has to be a plausible cut:
// pja_compress refuses what it does not take and verifies what it does, so a
// wrong cut costs a stream left raw, never wrong output.
const
  PJA_MAXSIZE = 256 * 1024 * 1024; // PJA's own limit for one file

function PjaBE16(P: PByte): Cardinal; inline;
begin
  Result := (Cardinal(P[0]) shl 8) or P[1];
end;

function PjaBE32(P: PByte): Cardinal; inline;
begin
  Result := (Cardinal(P[0]) shl 24) or (Cardinal(P[1]) shl 16) or
    (Cardinal(P[2]) shl 8) or P[3];
end;

// SOI, then the markers: segments by their length; after each SOS the
// entropy-coded bytes up to the next marker (JPEG: FF 00 and the RSTs are
// data; JPEG-LS, after an SOF55: FF then a byte under 80 is data); up to the
// EOI. The same walk PJA's own filter does (its doc/LIBRARY.md). Unlike
// GetJPEGInfo it needs no quantization table (JPEG-LS and lossless JPEG have
// none) and does not stop at the first FF D9 after the first scan.
function PjaJPEGSize(B: PByte; N: NativeInt): NativeInt;
var
  Pos: NativeInt;
  M: Byte;
  L: Cardinal;
  SawSOF, SawSOS, IsLS: Boolean;
begin
  Result := 0;
  if (N < 4) or (B[0] <> $FF) or (B[1] <> $D8) or (B[2] <> $FF) then
    exit;
  N := Min(N, PJA_MAXSIZE);
  Pos := 2;
  SawSOF := False;
  SawSOS := False;
  IsLS := False;
  while Pos + 2 <= N do
  begin
    if B[Pos] <> $FF then
      exit;
    M := B[Pos + 1];
    if M = $FF then // fill byte before a marker
    begin
      Inc(Pos);
      continue;
    end;
    if M = $D9 then
    begin
      if SawSOF and SawSOS then
        Result := Pos + 2;
      exit;
    end;
    if (M = $D8) or (M = $01) or (M in [$D0 .. $D7]) or (M = $00) then
      exit;
    if Pos + 4 > N then
      exit;
    L := PjaBE16(B + Pos + 2);
    if (L < 2) or (Pos + 2 + L > N) then
      exit;
    if (M in [$C0 .. $CF]) and not(M in [$C4, $C8, $CC]) then
      SawSOF := True
    else if M = $F7 then // SOF55: JPEG-LS
    begin
      SawSOF := True;
      IsLS := True;
    end;
    Inc(Pos, 2 + L);
    if M = $DA then
    begin
      SawSOS := True;
      while Pos + 1 < N do
      begin
        if B[Pos] <> $FF then
          Inc(Pos)
        else if B[Pos + 1] in [$D0 .. $D7] then
          Inc(Pos, 2)
        else if (not IsLS) and (B[Pos + 1] = $00) then
          Inc(Pos, 2)
        else if IsLS and (B[Pos + 1] < $80) then
          Inc(Pos, 2)
        else
          break; // a marker
      end;
    end;
  end;
end;

// A raw JPEG 2000 codestream: SOC SIZ, the main header's segments up to the
// first SOT, then one tile-part after another by its Psot, up to the EOC.
// Psot = 0 (the last tile-part runs to the EOC) gives no length to follow
// here, so such a codestream is left alone unless a jp2c box gives its size.
function PjaJ2KSize(B: PByte; N: NativeInt): NativeInt;
var
  Pos: NativeInt;
  M, L, Psot: Cardinal;
begin
  Result := 0;
  if (N < 6) or (PjaBE16(B) <> $FF4F) or (PjaBE16(B + 2) <> $FF51) then
    exit;
  N := Min(N, PJA_MAXSIZE);
  Pos := 2;
  while True do
  begin
    if Pos + 4 > N then
      exit;
    M := PjaBE16(B + Pos);
    if M = $FF90 then
      break;
    if (M and $FF00) <> $FF00 then
      exit;
    L := PjaBE16(B + Pos + 2);
    if L < 2 then
      exit;
    Inc(Pos, 2 + L);
  end;
  while True do
  begin
    if Pos + 2 > N then
      exit;
    M := PjaBE16(B + Pos);
    if M = $FFD9 then
      exit(Pos + 2);
    if (M <> $FF90) or (Pos + 12 > N) or (PjaBE16(B + Pos + 2) <> 10) then
      exit;
    Psot := PjaBE32(B + Pos + 6);
    if Psot < 14 then
      exit;
    Inc(Pos, Psot);
  end;
end;

// JP2, JPX, MJ2 (and JPM, same signature box): boxes by their length, as
// long as the next 8 bytes look like a box. A jp2c box whose length is 0
// (runs to the end of the file) is measured by its codestream.
function PjaJP2Size(B: PByte; N: NativeInt): NativeInt;
const
  SIG: array [0 .. 11] of Byte = ($00, $00, $00, $0C, $6A, $50, $20, $20,
    $0D, $0A, $87, $0A);
  JP2C = $6A703263; // 'jp2c'
  FTYP = $66747970; // 'ftyp'
var
  Pos, BoxLen, C: NativeInt;
  L, T: Cardinal;
  I: Integer;
  Printable, SawFtyp: Boolean;
begin
  Result := 0;
  if N < 20 then
    exit;
  for I := 0 to 11 do
    if B[I] <> SIG[I] then
      exit;
  N := Min(N, PJA_MAXSIZE);
  Pos := 0;
  SawFtyp := False;
  while Pos + 8 <= N do
  begin
    L := PjaBE32(B + Pos);
    T := PjaBE32(B + Pos + 4);
    Printable := True;
    for I := 4 to 7 do
      if not((B + Pos)[I] in [$20 .. $7E]) then
        Printable := False;
    if not Printable then
      break;
    if L = 1 then
    begin
      if (Pos + 16 > N) or (PjaBE32(B + Pos + 8) <> 0) then
        break;
      BoxLen := PjaBE32(B + Pos + 12);
      if BoxLen < 16 then
        break;
    end
    else if L = 0 then
    begin
      if T <> JP2C then
        break;
      C := PjaJ2KSize(B + Pos + 8, N - Pos - 8);
      if C = 0 then
        exit;
      Inc(Pos, 8 + C);
      break;
    end
    else
    begin
      BoxLen := L;
      if BoxLen < 8 then
        break;
    end;
    if Pos + BoxLen > N then
      break;
    if T = FTYP then
      SawFtyp := True;
    Inc(Pos, BoxLen);
  end;
  if SawFtyp then
    Result := Pos;
end;

function PjaCandidateSize(B: PByte; N: NativeInt): NativeInt;
begin
  Result := 0;
  if N < 4 then
    exit;
  if (B[0] = $FF) and (B[1] = $D8) then
    Result := PjaJPEGSize(B, N)
  else if (B[0] = $FF) and (B[1] = $4F) then
    Result := PjaJ2KSize(B, N)
  else if (B[0] = 0) and (B[1] = 0) and (B[2] = 0) and (B[3] = $0C) then
    Result := PjaJP2Size(B, N);
end;

// -mfsb (0.9.9r): FMOD's FSB5 banks (inside .bank files and alone), Vorbis
// (mode 15) and, since 0.9.9ao, IMA ADPCM (mode 7: at the end). For Vorbis, each sound is its Vorbis packets, each after its size
// (u16), then zeros up to the next sound; its setup header is not there,
// only its CRC32, which POA knows from libvorbis or, since 0.9.9au, ytool
// gives it (VorbisSetups). Each sound, or group of short ones, is a stream of
// its own (ytool runs streams in parallel; a 361 MB bank of music in one
// stream would take one thread for an hour): the channels and the rate go
// in the stream's option (bits 3-10 and 11-30), the CRC32 in its resource.
// Sounds past this chunk become future streams, which Scan2 takes as they
// are when their chunk comes, as -munity's blocks do. The stream becomes
// [u32 size of the .poa][the .poa][the bytes after the packets].
// Format: header, version (0: 4 more bytes), count, sample headers' size,
// names' size, data's size, mode; 60 or 64 bytes. A sample header: u64
// (bit 0 chunks follow, bits 1-4 rate index, 5-6 channels 1/2/6/8, 7-33 the
// data's offset / 32), then chunks: u32 (bit 0 another follows, 1-24 size,
// 25-31 type: 1 channels, 2 rate, 11 Vorbis: its CRC32 first).
const
  FSB5_SIGN = $35425346;
  FSB_RATES: array [0 .. 10] of Cardinal = (4000, 8000, 11000, 11025, 16000,
    22050, 24000, 32000, 44100, 48000, 96000);
  FSB_MODE_VORBIS = 15;
  // 0.9.9ao: IMA ADPCM, of one or two channels. The sound goes to POA as it
  // is in the bank, zeros after it too, and the stream is what POA gives. Its
  // rate in the option is 0, which no Vorbis sound has, and its resource 0; an
  // older ytool stops with an error at it.
  FSB_MODE_IMA = 7;
  // POA sets up 16 MB for each call: a shorter sound takes 17 ms to save a few
  // hundred bytes, and banks may have thousands
  FSB_IMA_MIN = 2048;
  // 0.9.9ap: PCM of 8, 16 or 24 bits, of one to eight channels, through FLAC.
  // The mode (1 to 3: bytes a sample) goes where the rate does, no sound has
  // one so low; an older ytool stops with an error at it. A sound is cut into
  // streams of 1 MB: they run in parallel, and one longer than the chunk
  // (-c) is taken too. The stream is [the .flac][the bytes after the last
  // whole sample]. The rate given to FLAC is fixed: it changes no sample.
  FSB_MODE_PCM8 = 1;
  FSB_MODE_PCM24 = 3;
  FSB_PCM_MIN = 2048;
  FSB_PCM_PIECE = 1 shl 20;
  FSB_FLAC_LEVEL = 8;
  FSB_FLAC_RATE = 44100;
  // 0.9.9au: short Vorbis sounds that follow each other, of the same setup,
  // channels and rate, go to POA as one: each .poa starts with an empty model
  // and carries the setup if POA does not know it (2.1 KB), which a short
  // sound never pays. The stream goes from the first sound to the end of the
  // last one, with what is between them (zeros, the header of the next bank:
  // Unity gives each sound a bank of its own). Bit 31 of its option is set,
  // and it becomes [u32 FSB_GROUP_MARK][u32 size of the .poa][u32 sounds]
  // [for each, u32 packets, u32 bytes after them][the .poa][those bytes]. An
  // older ytool takes the mark as a .poa larger than the stream: an error.
  FSB_GROUP_BIT = 31;
  FSB_GROUP_MARK = $FFFFFFFF;
  FSB_GROUP_SOUND = 64 * 1024; // a longer sound goes alone
  FSB_GROUP_MAX = 192 * 1024; // ytool's threads take a stream each
  FSB_GROUP_GAP = 4096; // between two sounds of a group

// 0.9.9s: the length of a PNG, APNG or JNG (to IEND) or MNG (to MEND: an MNG
// has an IEND in each of its images) at B, by walking its chunks: 4 bytes of
// length (big endian), 4 of type (letters), the data, 4 of CRC. 0 if it is
// not one, or it does not end within N. PPA checks the CRCs itself.
function PpaCandidateSize(B: PByte; N: NativeInt): NativeInt;
const
  SigTail: array [0 .. 6] of Byte = ($4E, $47, $0D, $0A, $1A, $0A, 0);
var
  P: NativeInt;
  Len: Cardinal;
  T: array [0 .. 3] of Byte;
  EndType: Cardinal;
  I: Integer;
begin
  Result := 0;
  if (N < 8 + 12) or not((B[0] = $89) and (B[1] = $50) or (B[0] = $8A) and
    (B[1] = $4D) or (B[0] = $8B) and (B[1] = $4A)) then
    exit;
  for I := 0 to 5 do
    if B[2 + I] <> SigTail[I] then
      exit;
  if B[0] = $8A then
    EndType := $4D454E44 // MEND
  else
    EndType := $49454E44; // IEND
  P := 8;
  while P + 12 <= N do
  begin
    Len := PjaBE32(B + P);
    if Len > $7FFFFFFF then
      exit;
    Move(B[P + 4], T, 4);
    for I := 0 to 3 do
      if not(Chr(T[I]) in ['A' .. 'Z', 'a' .. 'z']) then
        exit;
    if Int64(P) + 12 + Len > N then
      exit;
    Inc(P, 12 + NativeInt(Len));
    if PjaBE32(PByte(@T[0])) = EndType then
      exit(P);
  end;
end;

// 0.9.9v: the MPEG audio PMPA takes, found as its filter finds it (PMPA's
// doc/LIBRARY.md): a run of at least 3 frames, each header valid (no
// reserved field, not free format) and of the stream of the first (MPEG
// version, layer, sample rate), each frame starting where the one before
// ends and followed by another such header, a tag (TAG, ID3, APETAGEX) or
// the end of the data; with the ID3v2 tag that ends where the run starts (up
// to 64 KiB of zeros after it) and the 128-byte ID3v1 tag right after it. A
// run also ends before a frame with a Xing, Info or VBRI header (PMPA 0.9.1).
// B is an ID3v2 tag or a frame; the length of what goes to PMPA, or 0.
const
  MPA_MAX_RUN = 256 * 1024 * 1024; // PMPA's filter cuts runs there too
  MPA_KBPS: array [0 .. 4, 0 .. 15] of Word = (
    (0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0),
    (0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0),
    (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0),
    (0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0),
    (0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0));
  MPA_RATE: array [0 .. 3, 0 .. 2] of Cardinal = ((11025, 12000, 8000), (0, 0,
    0), (22050, 24000, 16000), (44100, 48000, 32000));

// the length of the frame whose header is at B (4 bytes there), 0 if it is
// not a valid one; Stream: its version, layer and sample rate bits
function MpaFrame(B: PByte; out Stream: Cardinal): Cardinal;
var
  Ver, Layer, BrI, SrI, Pad, T: Cardinal;
begin
  Result := 0;
  Stream := 0;
  if (B[0] <> $FF) or (B[1] and $E0 <> $E0) then
    exit;
  Ver := (B[1] shr 3) and 3;
  Layer := (B[1] shr 1) and 3;
  BrI := B[2] shr 4;
  SrI := (B[2] shr 2) and 3;
  Pad := (B[2] shr 1) and 1;
  if (Ver = 1) or (Layer = 0) or (BrI = 0) or (BrI = 15) or (SrI = 3) or
    (B[3] and 3 = 2) then
    exit;
  // the table: V1 L1, V1 L2, V1 L3, V2 L1, V2 L2/L3
  if Ver = 3 then
    T := 3 - Layer
  else if Layer = 3 then
    T := 3
  else
    T := 4;
  if Layer = 3 then
    Result := (12 * 1000 * Cardinal(MPA_KBPS[T, BrI]) div MPA_RATE[Ver, SrI] +
      Pad) * 4
  else if (Layer = 1) and (Ver <> 3) then
    Result := 72 * 1000 * Cardinal(MPA_KBPS[T, BrI]) div MPA_RATE[Ver, SrI] + Pad
  else
    Result := 144 * 1000 * Cardinal(MPA_KBPS[T, BrI]) div MPA_RATE[Ver, SrI] + Pad;
  Stream := (B[1] and $1E) or (SrI shl 8);
end;

// a Layer III frame with a Xing, Info or VBRI header, which only the first
// frame of a file has (LAME, ffmpeg...): 'Xing'/'Info' after the header (and
// its CRC) and the side information, 'VBRI' at 36
function MpaFileStart(B: PByte; L: NativeInt): Boolean;
var
  Ver, Mono, O: Integer;
begin
  Result := False;
  if (B[1] shr 1) and 3 <> 1 then
    exit;
  Ver := (B[1] shr 3) and 3;
  Mono := Ord(B[3] shr 6 = 3);
  if Ver = 3 then
    O := 4 + 32 - 15 * Mono
  else
    O := 4 + 17 - 8 * Mono;
  if B[1] and 1 = 0 then
    Inc(O, 2);
  if (O + 4 <= L) and (CompareMem(B + O, PAnsiChar('Xing'), 4) or
    CompareMem(B + O, PAnsiChar('Info'), 4)) then
    exit(True);
  Result := (40 <= L) and CompareMem(B + 36, PAnsiChar('VBRI'), 4);
end;

function MpaRun(B: PByte; N: NativeInt): NativeInt;
var
  P, L: NativeInt;
  S0, S, Frames: Cardinal;
begin
  Result := 0;
  if N < 4 then
    exit;
  L := MpaFrame(B, S0);
  if L = 0 then
    exit;
  P := 0;
  Frames := 0;
  while (P + 4 <= N) and (P < MPA_MAX_RUN) do
  begin
    L := MpaFrame(B + P, S);
    if (L = 0) or (S <> S0) or (P + L > N) then
      break;
    // 0.9.9v (PMPA 0.9.1's rule): the next file of a solid stream starts
    // here, so two copies of one MP3 give the same stream wherever they sit
    if (P > 0) and MpaFileStart(B + P, L) then
      break;
    // what follows the frame: another of the stream, a tag, or the end
    if P + L + 4 <= N then
    begin
      if not((MpaFrame(B + P + L, S) > 0) and (S = S0)) and
        not CompareMem(B + P + L, PAnsiChar('TAG'), 3) and
        not CompareMem(B + P + L, PAnsiChar('ID3'), 3) and
        not((P + L + 8 <= N) and CompareMem(B + P + L, PAnsiChar('APETAGEX'), 8))
      then
        break;
    end
    else if P + L <> N then
      break;
    Inc(P, L);
    Inc(Frames);
  end;
  if Frames < 3 then
    exit;
  // the ID3v1 tag right after it
  if (P + 128 <= N) and CompareMem(B + P, PAnsiChar('TAG'), 3) then
    Inc(P, 128);
  Result := P;
end;

function MpaCandidateSize(B: PByte; N: NativeInt): NativeInt;
var
  P, Pad, R: NativeInt;
  Sz: Cardinal;
begin
  Result := 0;
  if N < 16 then
    exit;
  if B[0] = $FF then
    exit(MpaRun(B, N));
  // ID3v2: "ID3", version, flags, a syncsafe size (+ 10 with a footer)
  if not CompareMem(B, PAnsiChar('ID3'), 3) or (B[3] = $FF) or (B[4] = $FF) or
    ((B[6] or B[7] or B[8] or B[9]) and $80 <> 0) then
    exit;
  Sz := (Cardinal(B[6]) shl 21) or (Cardinal(B[7]) shl 14) or
    (Cardinal(B[8]) shl 7) or B[9];
  P := 10 + NativeInt(Sz);
  if B[5] and $10 <> 0 then
    Inc(P, 10);
  Pad := 0;
  while (P + Pad < N) and (Pad < 65536) and (B[P + Pad] = 0) do
    Inc(Pad);
  if P + Pad >= N then
    exit;
  R := MpaRun(B + P + Pad, N - P - Pad);
  if R > 0 then
    Result := P + Pad + R;
end;

type
  // the sounds waiting to be one stream; Table: [u32 count], then the start
  // (from the first one's) and the length of each
  TFsbGroup = record
    Start, Stop: Int64;
    Ch, Rate, Crc: Cardinal;
    Table: TArray<Cardinal>;
  end;

procedure FsbAdd(Instance: Integer; Position: Int64; Size: Integer;
  Ch, Rate, Crc: Cardinal; Group: Boolean; NewSize: Integer;
  Add: _PrecompAdd; Funcs: PPrecompFuncs);
var
  SI: _StrInfo1;
begin
  FillChar(SI, SizeOf(SI), 0);
  SI.Position := Position;
  SI.OldSize := Size;
  SI.NewSize := NewSize;
  SI.Resource := Integer(Crc);
  SI.Option := 0;
  SetBits(SI.Option, FSB_CODEC, 0, 3);
  SetBits(SI.Option, Ch, 3, 8);
  SetBits(SI.Option, Rate, 11, 20);
  if Group then
    SI.Option := SI.Option or Integer(Cardinal(1) shl FSB_GROUP_BIT);
  SI.Status := TStreamStatus.None;
  Funcs^.LogScan1(MediaCodecs[FSB_CODEC], SI.Position, SI.OldSize, -1);
  Add(Instance, @SI, nil, nil);
end;

procedure FsbFlush(Instance: Integer; Input: PByte; Size: NativeInt;
  var G: TFsbGroup;
  Output: _PrecompOutput; Add: _PrecompAdd; Funcs: PPrecompFuncs);
var
  T: Integer;
begin
  if Length(G.Table) = 0 then
    exit;
  if G.Table[0] = 1 then
    FsbAdd(Instance, G.Start, G.Stop - G.Start, G.Ch, G.Rate, G.Crc,
      False, G.Stop - G.Start, Add, Funcs)
  else if G.Start >= Size then
    // it waits for the next chunk, and what is output now would not: Scan2
    // finds the sounds again (they are all of one bank)
    FsbAdd(Instance, G.Start, G.Stop - G.Start, G.Ch, G.Rate, G.Crc, True,
      G.Stop - G.Start, Add, Funcs)
  else
  begin
    // the table for Process, and the sounds: it writes over both
    T := Length(G.Table) * SizeOf(Cardinal);
    Output(Instance, @G.Table[0], T);
    Output(Instance, Input + G.Start, G.Stop - G.Start);
    FsbAdd(Instance, G.Start, G.Stop - G.Start, G.Ch, G.Rate, G.Crc,
      True, T + G.Stop - G.Start, Add, Funcs);
  end;
  SetLength(G.Table, 0);
end;

// whether the packets of a sound can be read (as FsbPackets does): one that
// cannot, a silent one for example, would leave its whole group as it is
function FsbWalk(Input: PByte; Size: NativeInt): Boolean;
var
  P: NativeInt;
  L: Cardinal;
begin
  P := 0;
  while P + 2 <= Size do
  begin
    L := PWord(Input + P)^;
    if L = 0 then
      break;
    if P + 2 + NativeInt(L) > Size then
      exit(False);
    Inc(P, 2 + L);
  end;
  Result := P > 0;
end;

// one bank; its length, or 0 if it is not one
function FsbBank(Instance: Integer; Input: PByte; Pos, Size, SizeEx: NativeInt;
  var G: TFsbGroup; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs): NativeInt;
type
  TSnd = record
    Off: Int64;
    Ch, Rate, Crc: Cardinal;
    HasCrc: Boolean;
  end;
var
  Ver, NS, SHS, NTS, DS, Mode, I, C, CSz, CTy: Cardinal;
  Hdr, Q, QEnd, Data0, Next: Int64;
  V: UInt64;
  More: Boolean;
  Snd: array of TSnd;
  SI: _StrInfo1;
  Len, Piece: Int64;
  Pcm: Boolean;
begin
  Result := 0;
  if SizeEx - Pos < 64 then
    exit;
  Ver := PCardinal(Input + Pos + 4)^;
  NS := PCardinal(Input + Pos + 8)^;
  SHS := PCardinal(Input + Pos + 12)^;
  NTS := PCardinal(Input + Pos + 16)^;
  DS := PCardinal(Input + Pos + 20)^;
  Mode := PCardinal(Input + Pos + 24)^;
  Pcm := InRange(Mode, FSB_MODE_PCM8, FSB_MODE_PCM24) and
    CodecAvailable[FLAC_CODEC];
  if (Ver > 1) or ((Mode <> FSB_MODE_VORBIS) and (Mode <>
    FSB_MODE_IMA) and not Pcm) or (NS = 0) or (NS > 1000000) or
    (Int64(SHS) < Int64(NS) * 8) or (SHS > 64 shl 20) or (NTS > 64 shl 20)
  then
    exit;
  if Ver = 1 then
    Hdr := Pos + 60
  else
    Hdr := Pos + 64;
  QEnd := Hdr + SHS;
  if QEnd > SizeEx then
    exit;
  Data0 := QEnd + NTS;
  // the first sound is at 0 and has a rate: a false header stops here, before
  // room for up to a million sounds
  V := PUInt64(Input + Hdr)^;
  if ((V shr 7) and $7FFFFFF <> 0) or ((V shr 1) and 15 > High(FSB_RATES)) then
    exit;
  SetLength(Snd, NS);
  Q := Hdr;
  for I := 0 to NS - 1 do
  begin
    if Q + 8 > QEnd then
      exit;
    V := PUInt64(Input + Q)^;
    Inc(Q, 8);
    More := V and 1 <> 0;
    if (V shr 1) and 15 > High(FSB_RATES) then
      exit;
    Snd[I].Rate := FSB_RATES[(V shr 1) and 15];
    case (V shr 5) and 3 of
      0: Snd[I].Ch := 1;
      1: Snd[I].Ch := 2;
      2: Snd[I].Ch := 6;
    else
      Snd[I].Ch := 8;
    end;
    Snd[I].Off := Int64((V shr 7) and $7FFFFFF) * 32;
    Snd[I].HasCrc := False;
    while More do
    begin
      if Q + 4 > QEnd then
        exit;
      C := PCardinal(Input + Q)^;
      Inc(Q, 4);
      More := C and 1 <> 0;
      CSz := (C shr 1) and $FFFFFF;
      CTy := (C shr 25) and $7F;
      if Q + CSz > QEnd then
        exit;
      case CTy of
        1: if CSz >= 1 then Snd[I].Ch := Input[Q];
        2: if CSz >= 4 then Snd[I].Rate := PCardinal(Input + Q)^;
        11: if CSz >= 4 then
          begin
            Snd[I].Crc := PCardinal(Input + Q)^;
            Snd[I].HasCrc := True;
          end;
      end;
      Inc(Q, CSz);
    end;
    // in order, inside the data
    if (Snd[I].Off >= DS) or ((I > 0) and (Snd[I].Off < Snd[I - 1].Off)) then
      exit;
  end;
  if Snd[0].Off <> 0 then
    exit;
  // the scan's step is an Integer: a bank (as its header says) of 2 GB or
  // more is not taken (0.9.9s: Y went negative and the scan stayed inside it)
  if Data0 + DS - Pos > High(Integer) then
    exit;
  Result := Data0 + DS - Pos;
  for I := 0 to NS - 1 do
  begin
    if I + 1 < NS then
      Next := Snd[I + 1].Off
    else
      Next := DS;
    Len := Next - Snd[I].Off;
    if (Len < 16) or (Len > Integer.MaxValue div 2) then
    begin
      FsbFlush(Instance, Input, Size, G, Output, Add, Funcs);
      continue;
    end;
    if (Mode <> FSB_MODE_VORBIS) or (Len >= FSB_GROUP_SOUND) or
      not Snd[I].HasCrc or (Data0 + Next > SizeEx) then
      FsbFlush(Instance, Input, Size, G, Output, Add, Funcs);
    Piece := Len;
    if Pcm then
    begin
      if (Len < FSB_PCM_MIN) or not InRange(Snd[I].Ch, 1, 8) then
        continue;
      Snd[I].Rate := Mode;
      Snd[I].Crc := 0;
      Piece := FSB_PCM_PIECE - FSB_PCM_PIECE mod (Snd[I].Ch * Mode);
    end
    else if Mode = FSB_MODE_IMA then
    begin
      if (Len < FSB_IMA_MIN) or not InRange(Snd[I].Ch, 1, 2) then
        continue;
      Snd[I].Rate := 0;
      Snd[I].Crc := 0;
    end
    else if not Snd[I].HasCrc or not InRange(Snd[I].Ch, 1, 255) or
      not InRange(Snd[I].Rate, FSB_MODE_PCM24 + 1, $FFFFF) then
      continue;
    Next := Data0 + Snd[I].Off;
    if (Mode = FSB_MODE_VORBIS) and (Len < FSB_GROUP_SOUND) and
      (Next + Len <= SizeEx) then
    begin
      // its packets cannot be read: nothing would be done with it
      if not FsbWalk(Input + Next, Len) then
      begin
        FsbFlush(Instance, Input, Size, G, Output, Add, Funcs);
        continue;
      end;
      if (Length(G.Table) > 0) and ((G.Ch <> Snd[I].Ch) or
        (G.Rate <> Snd[I].Rate) or (G.Crc <> Snd[I].Crc) or
        (Next - G.Stop > FSB_GROUP_GAP) or
        ((G.Start < Size) <> (Next < Size)) or
        (Next + Len - G.Start > FSB_GROUP_MAX)) then
        FsbFlush(Instance, Input, Size, G, Output, Add, Funcs);
      if Length(G.Table) = 0 then
      begin
        G.Start := Next;
        G.Ch := Snd[I].Ch;
        G.Rate := Snd[I].Rate;
        G.Crc := Snd[I].Crc;
        SetLength(G.Table, 1);
        G.Table[0] := 0;
      end;
      Inc(G.Table[0]);
      Insert(Cardinal(Next - G.Start), G.Table, Length(G.Table));
      Insert(Cardinal(Len), G.Table, Length(G.Table));
      G.Stop := Next + Len;
      continue;
    end;
    while Len > 0 do
    begin
      if Len < 2 * Piece then
        Piece := Len;
      FsbAdd(Instance, Next, Piece, Snd[I].Ch, Snd[I].Rate, Snd[I].Crc,
        False, Piece, Add, Funcs);
      Inc(Next, Piece);
      Dec(Len, Piece);
    end;
  end;
end;

// the bank at Pos and those right after it, as far as Size (the next chunk's
// scan takes those that start there); the length of all within Size, or 0
function FsbScan(Instance: Integer; Input: PByte; Pos, Size, SizeEx: NativeInt;
  Output: _PrecompOutput; Add: _PrecompAdd; Funcs: PPrecompFuncs): NativeInt;
var
  G: TFsbGroup;
  P, L, Z: Int64;
begin
  SetLength(G.Table, 0);
  P := Pos;
  repeat
    L := FsbBank(Instance, Input, P, Size, SizeEx, G, Output, Add, Funcs);
    Inc(P, L);
    // zeros that align the next bank
    Z := P;
    while (L > 0) and (Z < SizeEx) and (Z - P < 64) and (Input[Z] = 0) do
      Inc(Z);
    if (Z + 4 <= SizeEx) and (Z < Size) and
      (PCardinal(Input + Z)^ = FSB5_SIGN) then
      P := Z;
  until (L = 0) or (P >= Size) or (P - Pos > 1 shl 30) or (P + 4 > SizeEx) or
    (PCardinal(Input + P)^ <> FSB5_SIGN);
  FsbFlush(Instance, Input, Size, G, Output, Add, Funcs);
  Result := Min(P, Int64(Size)) - Pos;
end;

// the packets of one sound: their sizes, and where the zeros after them
// begin; false when a size runs past the sound
function FsbPackets(Input: PByte; Size: NativeInt; out Sizes: TArray<Cardinal>;
  out Packets: TBytes; out TailAt: NativeInt): Boolean;
var
  P, N: NativeInt;
  L: Cardinal;
begin
  Result := False;
  SetLength(Sizes, 0);
  SetLength(Packets, Size);
  P := 0;
  N := 0;
  while P + 2 <= Size do
  begin
    L := PWord(Input + P)^;
    if L = 0 then
      break;
    if P + 2 + L > Size then
      exit;
    Move((Input + P + 2)^, Packets[N], L);
    Inc(N, L);
    Insert(L, Sizes, Length(Sizes));
    Inc(P, 2 + L);
  end;
  SetLength(Packets, N);
  TailAt := P;
  Result := Length(Sizes) > 0;
end;

// the table of a group that FsbFlush left for the next chunk: sounds of one
// bank, each from a multiple of 32, packets and then zeros. What is between
// two sounds tells where they are, except one zero that may be the low byte
// of a packet's size: a size over 2048 is taken for that zero. Were it wrong,
// POA does not take the packets and the sounds stay as they are.
function FsbFindTable(Input: PByte; Size: Integer): TArray<Cardinal>;
var
  P, Start: Integer;
  L: Cardinal;
begin
  SetLength(Result, 1);
  Result[0] := 0;
  P := 0;
  while P < Size do
  begin
    Start := P;
    while P + 2 <= Size do
    begin
      L := PWord(Input + P)^;
      if (L = 0) or ((P and 31 = 31) and (L and $FF = 0) and (L > 2048)) then
        break;
      if P + 2 + Int64(L) > Size then
        exit(nil);
      Inc(P, 2 + L);
    end;
    while (P < Size) and (Input[P] = 0) do
      Inc(P);
    if P < Size then
      P := P and not 31;
    if P <= Start then
      exit(nil);
    Inc(Result[0]);
    Insert(Cardinal(Start), Result, Length(Result));
    Insert(Cardinal(P - Start), Result, Length(Result));
  end;
end;

function BrunsliWriter(cd: Pointer; data: Pointer; Size: NativeUInt)
  : Integer cdecl;
begin
  RestoreOut[PInteger(cd)^](PInteger(cd)^, data, Size);
  Inc(RestoreSize[PInteger(cd)^], Size);
  Result := Size;
end;

function MediaInit(Command: PChar; Count: Integer;
  Funcs: PPrecompFuncs): Boolean;
var
  I: Integer;
  Options: TArray<Integer>;
  S: String;
  X, Y: Integer;
begin
  Result := True;
  SetLength(RestoreOut, Count);
  SetLength(RestoreSize, Count);
  for X := Low(CodecAvailable) to High(CodecAvailable) do
  begin
    CodecAvailable[X] := False;
    CodecEnabled[X] := False;
  end;
  CodecAvailable[FLAC_CODEC] := FLACDLL.DLLLoaded;
  CodecAvailable[PJA_CODEC] := PJADLL.DLLLoaded;
  CodecAvailable[BRUNSLI_CODEC] := BrunsliDLL.DLLLoaded;
  CodecAvailable[WAVPACK_CODEC] := WavPackDLL.DLLLoaded;
  CodecAvailable[FSB_CODEC] := POADLL.DLLLoaded;
  CodecAvailable[PPA_CODEC] := PPADLL.DLLLoaded;
  CodecAvailable[PMPA_CODEC] := PMPADLL.DLLLoaded;
  X := 0;
  while Funcs^.GetCodec(Command, X, False) <> '' do
  begin
    S := Funcs^.GetCodec(Command, X, False);
    if (CompareText(S, MediaCodecs[FLAC_CODEC]) = 0) and FLACDLL.DLLLoaded then
    begin
      CodecEnabled[FLAC_CODEC] := True;
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        FlacLevel := StrToInt(Funcs^.GetParam(Command, X, 'l'));
    end
    else if (CompareText(S, MediaCodecs[PJA_CODEC]) = 0) and PJADLL.DLLLoaded
    then
      CodecEnabled[PJA_CODEC] := True
    else if (CompareText(S, MediaCodecs[BRUNSLI_CODEC]) = 0) and BrunsliDLL.DLLLoaded
    then
      CodecEnabled[BRUNSLI_CODEC] := True
    else if (CompareText(S, MediaCodecs[WAVPACK_CODEC]) = 0) and
      WavPackDLL.DLLLoaded then
      CodecEnabled[WAVPACK_CODEC] := True
    else if (CompareText(S, MediaCodecs[FSB_CODEC]) = 0) and POADLL.DLLLoaded
    then
      CodecEnabled[FSB_CODEC] := True
    else if (CompareText(S, MediaCodecs[PPA_CODEC]) = 0) and PPADLL.DLLLoaded
    then
    begin
      CodecEnabled[PPA_CODEC] := True;
      // -mppa:l1 to l5: PPA's levels (not stored: every level reads back)
      if Funcs^.GetParam(Command, X, 'l') <> '' then
        PpaLevel := EnsureRange(StrToIntDef(Funcs^.GetParam(Command, X, 'l'),
          PPA_LEVEL_DEFAULT), 1, 5);
    end
    else if (CompareText(S, MediaCodecs[PMPA_CODEC]) = 0) and PMPADLL.DLLLoaded
    then
      CodecEnabled[PMPA_CODEC] := True;
    Inc(X);
  end;
  if CodecAvailable[WAVPACK_CODEC] then
  begin
    SetLength(wvenc, Count);
    SetLength(wvdec, Count);
    for X := Low(wvenc) to High(wvenc) do
    begin
      wvenc[X].Output := TMemoryStreamEx.Create(False);
      wvenc[X].Error := False;
      wvdec[X].Input := TMemoryStreamEx.Create(False);
    end;
  end;
  if CodecAvailable[FLAC_CODEC] then
  begin
    SetLength(cctx, Count);
    SetLength(dctx, Count);
    SetLength(ccd, Count);
    SetLength(dcd, Count);
    for X := Low(cctx) to High(cctx) do
    begin
      cctx[X] := nil;
      dctx[X] := nil;
      ccd[X].Output := TMemoryStreamEx.Create(False);
      dcd[X].Input := TMemoryStreamEx.Create(False);
      dcd[X].Output := TMemoryStreamEx.Create(False);
    end;
  end;
end;

procedure MediaFree(Funcs: PPrecompFuncs);
var
  X: Integer;
begin
  if CodecAvailable[FLAC_CODEC] then
  begin
    for X := Low(cctx) to High(cctx) do
    begin
      if Assigned(cctx[X]) then
        FLAC__stream_encoder_delete(cctx[X]);
      if Assigned(dctx[X]) then
        FLAC__stream_decoder_delete(dctx[X]);
      ccd[X].Output.Free;
      dcd[X].Input.Free;
      dcd[X].Output.Free;
    end;
  end;
  if CodecAvailable[WAVPACK_CODEC] then
    for X := Low(wvenc) to High(wvenc) do
    begin
      wvenc[X].Output.Free;
      wvdec[X].Input.Free;
    end;
end;

function MediaParse(Command: PChar; Option: PInteger;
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
    if (CompareText(S, MediaCodecs[FLAC_CODEC]) = 0) and FLACDLL.DLLLoaded then
    begin
      SetBits(Option^, FLAC_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[PJA_CODEC]) = 0) and PJADLL.DLLLoaded
    then
    begin
      SetBits(Option^, PJA_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[BRUNSLI_CODEC]) = 0) and BrunsliDLL.DLLLoaded
    then
    begin
      SetBits(Option^, BRUNSLI_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[WAVPACK_CODEC]) = 0) and
      WavPackDLL.DLLLoaded then
    begin
      SetBits(Option^, WAVPACK_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[FSB_CODEC]) = 0) and POADLL.DLLLoaded
    then
    begin
      SetBits(Option^, FSB_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[PPA_CODEC]) = 0) and PPADLL.DLLLoaded
    then
    begin
      SetBits(Option^, PPA_CODEC, 0, 3);
      Result := True;
    end
    else if (CompareText(S, MediaCodecs[PMPA_CODEC]) = 0) and PMPADLL.DLLLoaded
    then
    begin
      SetBits(Option^, PMPA_CODEC, 0, 3);
      Result := True;
    end;
    Inc(I);
  end;
end;

procedure MediaScan1(Instance, Depth: Integer; Input: PByte;
  Size, SizeEx: NativeInt; Output: _PrecompOutput; Add: _PrecompAdd;
  Funcs: PPrecompFuncs);
var
  Buffer: PByte;
  Pos: NativeInt;
  X, Y, Z: Integer;
  SI: _StrInfo1;
  wave_hdr: TWAVE_hdr;
  data_size, hdr_size: Cardinal;
  progressive: Boolean;
begin
  if BoolArray(CodecEnabled, False) then
    exit;
  Pos := 0;
  while Pos < Size do
  begin
    // MPEG audio first: an ID3v2 tag's cover is part of the file PMPA takes
    if CodecEnabled[PMPA_CODEC] and ((Input[Pos] = $FF) or (Input[Pos] = $49))
    then
    begin
      Y := MpaCandidateSize(Input + Pos, SizeEx - Pos);
      if Y > 0 then
      begin
        Output(Instance, Input + Pos, Y);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Y;
        SI.Resource := 0;
        SI.Option := 0;
        SetBits(SI.Option, PMPA_CODEC, 0, 3);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(MediaCodecs[PMPA_CODEC], SI.Position, SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, SI.OldSize);
        continue;
      end;
    end;
    if CodecEnabled[FSB_CODEC] and (PCardinal(Input + Pos)^ = FSB5_SIGN) then
    begin
      Y := FsbScan(Instance, Input, Pos, Size, SizeEx, Output, Add, Funcs);
      if Y > 0 then
      begin
        Inc(Pos, Y);
        continue;
      end;
    end;
    if (CodecEnabled[FLAC_CODEC] or CodecEnabled[WAVPACK_CODEC]) and
      (PCardinal(Input + Pos)^ = RIFF_SIGN) then
    begin
      Y := SizeEx - Pos;
      if GetWAVEInfo(Input + Pos, Y, @wave_hdr, @data_size, @hdr_size) then
        Y := data_size + hdr_size
      else
        Y := 0;
      if Y > 0 then
      begin
        Z := data_size;
        Buffer := Funcs^.Allocator(Instance, hdr_size);
        Move((Input + Pos)^, Buffer^, hdr_size);
        Inc(PInteger(Buffer)^);
        Output(Instance, @hdr_size, hdr_size.Size);
        Output(Instance, Buffer, hdr_size);
        Output(Instance, Input + Pos + hdr_size, Z);
        Inc(Z, hdr_size.Size);
        Inc(Z, hdr_size);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Z;
        // Real non-determinism (found investigating a zpaq-std report,
        // reproduced down to a single stream, confirmed deterministic
        // outside ytool via an isolated brunsli test harness under valgrind
        // memcheck): SI is a stack-local _StrInfo1 and its Resource field
        // was never assigned here, unlike PrecompLZMA/PrecompSearch which
        // give it real meaning -- this codec has none, but the field still
        // flows into TStreamHeader.Resource and gets written to the output
        // verbatim, so leftover stack garbage ended up embedded in the .ytp
        // file, varying run-to-run with process/stack layout.
        SI.Resource := 0;
        SI.Option := 0;
        if CodecEnabled[FLAC_CODEC] then
          SetBits(SI.Option, FLAC_CODEC, 0, 3)
        else
          SetBits(SI.Option, WAVPACK_CODEC, 0, 3);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(MediaCodecs[GetBits(SI.Option, 0, 3)], SI.Position,
          SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, SI.OldSize);
        continue;
      end;
    end;
    if CodecEnabled[PPA_CODEC] and (PWord(Input + Pos + 2)^ = $474E) then
    begin
      Y := PpaCandidateSize(Input + Pos, SizeEx - Pos);
      if Y > 0 then
      begin
        Output(Instance, Input + Pos, Y);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Y;
        SI.Resource := 0;
        SI.Option := 0;
        SetBits(SI.Option, PPA_CODEC, 0, 3);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(MediaCodecs[PPA_CODEC], SI.Position, SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, SI.OldSize);
        continue;
      end;
    end;
    // PJA first when enabled: it takes more than brunsli does (JPEG-LS,
    // lossless and 12-bit JPEG, JPEG 2000) and writes less.
    if CodecEnabled[PJA_CODEC] then
    begin
      Y := PjaCandidateSize(Input + Pos, SizeEx - Pos);
      if Y > 0 then
      begin
        Output(Instance, Input + Pos, Y);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Y;
        SI.Resource := 0;
        SI.Option := 0;
        SetBits(SI.Option, PJA_CODEC, 0, 3);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(MediaCodecs[PJA_CODEC], SI.Position, SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, SI.OldSize);
        continue;
      end;
    end;
    if CodecEnabled[BRUNSLI_CODEC] and (PWord(Input + Pos)^ = JPG_HEADER) then
    begin
      Y := SizeEx - Pos;
      if GetJPEGInfo(Input + Pos, Y, @data_size, @progressive) then
        Y := data_size
      else
        Y := 0;
      if Y > 0 then
      begin
        Z := data_size;
        Output(Instance, Input + Pos, Z);
        SI.Position := Pos;
        SI.OldSize := Y;
        SI.NewSize := Z;
        // Real non-determinism (found investigating a zpaq-std report,
        // reproduced down to a single stream, confirmed deterministic
        // outside ytool via an isolated brunsli test harness under valgrind
        // memcheck): SI is a stack-local _StrInfo1 and its Resource field
        // was never assigned here, unlike PrecompLZMA/PrecompSearch which
        // give it real meaning -- this codec has none, but the field still
        // flows into TStreamHeader.Resource and gets written to the output
        // verbatim, so leftover stack garbage ended up embedded in the .ytp
        // file, varying run-to-run with process/stack layout.
        SI.Resource := 0;
        SI.Option := 0;
        SetBits(SI.Option, BRUNSLI_CODEC, 0, 3);
        SI.Status := TStreamStatus.None;
        Funcs^.LogScan1(MediaCodecs[GetBits(SI.Option, 0, 3)], SI.Position,
          SI.OldSize, -1);
        Add(Instance, @SI, nil, nil);
        Inc(Pos, SI.OldSize);
        continue;
      end;
    end;
    Inc(Pos);
  end;
end;

function MediaScan2(Instance, Depth: Integer; Input: Pointer; Size: NativeInt;
  StreamInfo: PStrInfo2; Offset: PInteger; Output: _PrecompOutput;
  Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  X, Y, Z: Integer;
  wave_hdr: TWAVE_hdr;
  data_size, hdr_size: Cardinal;
  progressive: Boolean;
  Table: TArray<Cardinal>;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if StreamInfo^.OldSize <= 0 then
    exit;
  Y := StreamInfo^.OldSize;
  case X of
    FLAC_CODEC, WAVPACK_CODEC:
      begin
        if GetWAVEInfo(Input, Y, @wave_hdr, @data_size, @hdr_size) then
          Y := data_size + hdr_size
        else
          Y := 0;
      end;
    PJA_CODEC:
      begin
        Y := PjaCandidateSize(Input, Y);
        data_size := Y; // what the code below copies out
      end;
    PPA_CODEC:
      begin
        Y := PpaCandidateSize(Input, Y);
        data_size := Y;
      end;
    PMPA_CODEC:
      begin
        Y := MpaCandidateSize(Input, Y);
        data_size := Y;
      end;
    BRUNSLI_CODEC:
      begin
        if GetJPEGInfo(Input, Y, @data_size, @progressive) then
          Y := data_size
        else
          Y := 0;
      end;
    FSB_CODEC:
      begin
        // a sound past FsbScan's chunk: as it is (Process reads it)
        data_size := Y;
        if StreamInfo^.Option < 0 then // FSB_GROUP_BIT: its table before it
        begin
          Table := FsbFindTable(Input, Y);
          if Length(Table) > 0 then
            Output(Instance, @Table[0], Length(Table) * SizeOf(Cardinal));
        end;
      end;
  else
    Y := 0;
  end;
  if Y > 0 then
  begin
    Z := data_size;
    if (X = FLAC_CODEC) or (X = WAVPACK_CODEC) then
    begin
      Buffer := Funcs^.Allocator(Instance, hdr_size);
      Move(Input^, Buffer^, hdr_size);
      Inc(PInteger(Buffer)^);
      Output(Instance, @hdr_size, hdr_size.Size);
      Output(Instance, Buffer, hdr_size);
      Output(Instance, PByte(Input) + hdr_size, Z);
      Inc(Z, hdr_size.Size);
      Inc(Z, hdr_size);
    end
    else
      Output(Instance, Input, Z);
    Inc(Z, Length(Table) * SizeOf(Cardinal));
    StreamInfo^.NewSize := Z;
    Funcs^.LogScan2(MediaCodecs[GetBits(StreamInfo^.Option, 0, 3)],
      StreamInfo^.OldSize, -1);
    Result := True;
  end;
end;

// 0.9.9au: a group of short sounds (FSB_GROUP_BIT) to NewInput, where its
// table is; the size of what it becomes, or 0
function FsbGroupProcess(OldInput, NewInput: PByte; OldSize, NewSize: Integer;
  Ch, Rate, Crc: Cardinal; Setup: PByte; SetupSize: Cardinal): Integer;
var
  T, Sizes, Part: TArray<Cardinal>;
  Packets, One, Gaps: TBytes;
  N, I, Start, Stop, NSizes: Integer;
  NPk, NGap, TailAt, Head: NativeInt;
  P: PByte;
  POut: Pointer;
  PSize: NativeUInt;
begin
  Result := 0;
  N := PInteger(NewInput)^;
  // the table, and nothing else, is before the sounds (a walk may find one
  // sound where the bank says two: nothing between them)
  if (N < 1) or (N > FSB_GROUP_MAX div 16) or
    (NewSize <> 4 + 8 * Int64(N) + OldSize) then
    exit;
  SetLength(T, 2 * N);
  Move((NewInput + 4)^, T[0], 8 * N);
  SetLength(Packets, OldSize);
  SetLength(Gaps, OldSize);
  SetLength(Sizes, OldSize div 2);
  NPk := 0;
  NGap := 0;
  NSizes := 0;
  for I := 0 to N - 1 do
  begin
    Start := T[2 * I];
    Stop := OldSize;
    if I + 1 < N then
      Stop := T[2 * I + 2];
    if (Start < 0) or (Stop > OldSize) or (Integer(T[2 * I + 1]) < 16) or
      (Int64(Start) + T[2 * I + 1] > Stop) or
      not FsbPackets(OldInput + Start, T[2 * I + 1], Part, One, TailAt) then
      exit;
    Move(Part[0], Sizes[NSizes], Length(Part) * 4);
    Inc(NSizes, Length(Part));
    Move(One[0], Packets[NPk], Length(One));
    Inc(NPk, Length(One));
    Inc(Start, TailAt);
    Move((OldInput + Start)^, Gaps[NGap], Stop - Start);
    Inc(NGap, Stop - Start);
    T[2 * I] := Length(Part);
    T[2 * I + 1] := Stop - Start;
  end;
  POut := nil;
  PSize := 0;
  if poa_vorbis_compress(Ch, Rate, Crc, Setup, SetupSize, 0, 0, @Packets[0],
    @Sizes[0], NSizes, @POut, @PSize, 1) <> POA_OK then
    exit;
  try
    Head := 12 + 8 * N;
    if Head + Int64(PSize) + NGap >= OldSize then
      exit;
    P := NewInput;
    PCardinal(P)^ := FSB_GROUP_MARK;
    PCardinal(P + 4)^ := PSize;
    PCardinal(P + 8)^ := N;
    Move(T[0], (P + 12)^, 8 * N);
    Move(POut^, (P + Head)^, PSize);
    Move(Gaps[0], (P + Head + NativeInt(PSize))^, NGap);
    Result := Head + NativeInt(PSize) + NGap;
  finally
    poa_free(POut);
  end;
end;

// the group back into Output (Size bytes); nothing in Input is trusted
function FsbGroupRestore(Input: PByte; InSize: Integer; Output: PByte;
  Size: Integer): Boolean;
var
  N, I, K, C: Cardinal;
  Head, Gap, O: Int64;
  PoaLen: Cardinal;
  Pk, Src: PByte;
  PkSize, PkCount: NativeUInt;
  PkSizes, L: PCardinal;
begin
  Result := False;
  if InSize < 12 then
    exit;
  PoaLen := PCardinal(Input + 4)^;
  N := PCardinal(Input + 8)^;
  Head := 12 + 8 * Int64(N);
  Gap := Head + PoaLen;
  if (PCardinal(Input)^ <> FSB_GROUP_MARK) or (N = 0) or (Gap > InSize) then
    exit;
  Pk := nil;
  PkSizes := nil;
  if not LibRestored('POA', poa_vorbis_decompress(Input + Head, PoaLen, @Pk,
    @PkSize, @PkSizes, @PkCount, Size, 1)) then
    exit;
  try
    // all that is written is known to fit before anything is
    O := Int64(PkSize) + 2 * Int64(PkCount) + InSize - Gap;
    if O <> Size then
      exit;
    O := 0;
    Src := Pk;
    L := PkSizes;
    for I := 0 to N - 1 do
    begin
      C := PCardinal(Input + 12 + 8 * NativeInt(I))^;
      if C > PkCount then
        exit;
      Dec(PkCount, C);
      for K := 1 to C do
      begin
        if (L^ = 0) or (L^ > $FFFF) or (L^ > PkSize) then
          exit;
        PWord(Output + O)^ := L^;
        Move(Src^, (Output + O + 2)^, L^);
        Inc(Src, L^);
        Dec(PkSize, L^);
        Inc(O, 2 + L^);
        Inc(L);
      end;
      C := PCardinal(Input + 16 + 8 * NativeInt(I))^;
      if C > InSize - Gap then
        exit;
      Move((Input + Gap)^, (Output + O)^, C);
      Inc(Gap, C);
      Inc(O, C);
    end;
    Result := O = Size;
  finally
    poa_free(Pk);
    poa_free(PkSizes);
  end;
end;

function MediaProcess(Instance, Depth: Integer; OldInput, NewInput: Pointer;
  StreamInfo: PStrInfo2; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer, Ptr: PByte;
  Params: String;
  ctx: Pointer;
  I, J: Integer;
  X, Y: Integer;
  Res: Cardinal;
  Res1, Res2: Integer;
  PjaOut: Pointer;
  PjaSize: NativeUInt;
  PoaT, PoaRes: Integer;
  Setup: PByte;
  SetupSize: Cardinal;
  FSizes: TArray<Cardinal>;
  FPackets: TBytes;
  TailAt: NativeInt;
begin
  Result := False;
  X := GetBits(StreamInfo^.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  Params := '';
  case X of
    FLAC_CODEC:
      begin
        Params := 'l' + FlacLevel.ToString;
        Y := Integer.Size + PInteger(NewInput)^;
        if not Assigned(cctx[Instance]) then
          cctx[Instance] := FLAC__stream_encoder_new;
        Res := StreamInfo.NewSize - Y;
        Res := FlacEncode(cctx[Instance], @ccd[Instance], OldInput,
          StreamInfo^.OldSize, PByte(NewInput) + Y, Res, FlacLevel);
        if (Res > 0) and (Res + Y < StreamInfo^.NewSize) then
        begin
          StreamInfo^.NewSize := Res + Y;
          Result := True;
        end;
      end;
    WAVPACK_CODEC:
      begin
        Y := Integer.Size + PInteger(NewInput)^;
        Res := StreamInfo.NewSize - Y;
        Res := WavpackEncode(@wvenc[Instance], @wvdec[Instance], OldInput,
          StreamInfo^.OldSize, PByte(NewInput) + Y, Res);
        if (Res > 0) and (Res + Y < StreamInfo^.NewSize) then
        begin
          StreamInfo^.NewSize := Res + Y;
          Result := True;
        end;
      end;
    PJA_CODEC:
      begin
        // One thread per stream: ytool already runs streams in parallel.
        // pja_compress decompresses its result and compares it with the input
        // before returning PJA_OK; PJA_E_NOT_TAKEN leaves the stream raw.
        PjaOut := nil;
        PjaSize := 0;
        if pja_compress(OldInput, StreamInfo^.OldSize, @PjaOut, @PjaSize, 1)
          = PJA_OK then
        try
          if PjaSize < NativeUInt(StreamInfo^.NewSize) then
          begin
            Move(PjaOut^, NewInput^, PjaSize);
            StreamInfo^.NewSize := PjaSize;
            Result := True;
          end;
        finally
          pja_free(PjaOut);
        end;
      end;
    PPA_CODEC:
      begin
        // one thread per image (ytool runs streams in parallel); PPA decodes
        // its result and compares it before PPA_OK; PPA_E_NOT_TAKEN (not one
        // it takes, or no smaller) leaves the stream raw
        PjaOut := nil;
        PjaSize := 0;
        if PPADLL.Bind and (ppa_compress_level(OldInput, StreamInfo^.OldSize,
          @PjaOut, @PjaSize, 1, PpaLevel) = PPA_OK) then
          try
            if PjaSize < NativeUInt(StreamInfo^.NewSize) then
            begin
              Move(PjaOut^, NewInput^, PjaSize);
              StreamInfo^.NewSize := PjaSize;
              Result := True;
            end;
          finally
            ppa_free(PjaOut);
          end;
      end;
    PMPA_CODEC:
      begin
        // one thread per stream (ytool runs streams in parallel); PMPA
        // decodes its result and compares it before PMPA_OK; PMPA_E_NOT_TAKEN
        // (not one it takes, or no smaller) leaves the stream raw
        PjaOut := nil;
        PjaSize := 0;
        if PMPADLL.Bind and (pmpa_compress(OldInput, StreamInfo^.OldSize,
          @PjaOut, @PjaSize, 1) = PMPA_OK) then
          try
            if PjaSize < NativeUInt(StreamInfo^.NewSize) then
            begin
              Move(PjaOut^, NewInput^, PjaSize);
              StreamInfo^.NewSize := PjaSize;
              Result := True;
            end;
          finally
            pmpa_free(PjaOut);
          end;
      end;
    FSB_CODEC:
      if InRange(GetBits(StreamInfo^.Option, 11, 20), FSB_MODE_PCM8,
        FSB_MODE_PCM24) then
      begin
        I := GetBits(StreamInfo^.Option, 11, 20);
        J := GetBits(StreamInfo^.Option, 3, 8);
        if not CodecAvailable[FLAC_CODEC] or not InRange(J, 1, 8) then
          exit;
        if not Assigned(cctx[Instance]) then
          cctx[Instance] := FLAC__stream_encoder_new;
        // what is left after the last whole sample
        Y := StreamInfo^.OldSize mod (I * J);
        Res1 := FlacEncodePCM(cctx[Instance], @ccd[Instance], OldInput,
          StreamInfo^.OldSize div (I * J), J, I, FSB_FLAC_RATE, NewInput,
          StreamInfo^.NewSize, FSB_FLAC_LEVEL);
        if (Res1 > 0) and (Res1 + Y < StreamInfo^.OldSize) then
        begin
          Move((PByte(OldInput) + StreamInfo^.OldSize - Y)^,
            (PByte(NewInput) + Res1)^, Y);
          StreamInfo^.NewSize := Res1 + Y;
          Result := True;
        end;
      end
      else if GetBits(StreamInfo^.Option, 11, 20) = 0 then
      begin
        // IMA ADPCM: POA decodes its result and compares it before POA_OK
        PjaOut := nil;
        PjaSize := 0;
        if POADLL.Bind and Assigned(poa_ima_compress) and
          (poa_ima_compress(GetBits(StreamInfo^.Option, 3, 8), OldInput,
          StreamInfo^.OldSize, @PjaOut, @PjaSize, 1) = POA_OK) then
          try
            if PjaSize < NativeUInt(StreamInfo^.NewSize) then
            begin
              Move(PjaOut^, NewInput^, PjaSize);
              StreamInfo^.NewSize := PjaSize;
              Result := True;
            end;
          finally
            poa_free(PjaOut);
          end;
      end
      else if StreamInfo^.Option < 0 then // FSB_GROUP_BIT
      begin
        if POADLL.Bind then
        begin
          FindVorbisSetup(Cardinal(StreamInfo^.Resource), Setup, SetupSize);
          Y := FsbGroupProcess(OldInput, NewInput, StreamInfo^.OldSize,
            StreamInfo^.NewSize,
            GetBits(StreamInfo^.Option, 3, 8),
            GetBits(StreamInfo^.Option, 11, 20),
            Cardinal(StreamInfo^.Resource), Setup, SetupSize);
          if Y > 0 then
          begin
            StreamInfo^.NewSize := Y;
            Result := True;
          end;
        end;
      end
      else if POADLL.Bind and
        FsbPackets(OldInput, StreamInfo^.OldSize, FSizes, FPackets, TailAt) then
      begin
        // POA checks its .poa before it gives it: decoded back, the same
        // packets. POA_E_NOT_TAKEN (a setup it does not know, or not
        // smaller) leaves the sound as it is.
        PjaOut := nil;
        PjaSize := 0;
        // POA's check goes on another thread if one has nothing to do
        // (0.9.9aa; the same bytes)
        PoaT := 1;
        if Assigned(SpareThread) and SpareThread() then
          PoaT := 2;
        // one it knows gives the same .poa this way
        FindVorbisSetup(Cardinal(StreamInfo^.Resource), Setup, SetupSize);
        try
          PoaRes := poa_vorbis_compress(GetBits(StreamInfo^.Option, 3, 8),
          GetBits(StreamInfo^.Option, 11, 20), Cardinal(StreamInfo^.Resource),
          Setup, SetupSize, 0, 0, @FPackets[0], @FSizes[0], Length(FSizes), @PjaOut,
          @PjaSize, PoaT);
        finally
          if PoaT > 1 then
            SpareThreadBack();
        end;
        if PoaRes = POA_OK then
        try
          Y := StreamInfo^.OldSize - TailAt;
          if Int64(PjaSize) + 4 + Y < StreamInfo^.NewSize then
          begin
            PCardinal(NewInput)^ := PjaSize;
            Move(PjaOut^, (PByte(NewInput) + 4)^, PjaSize);
            Move((PByte(OldInput) + TailAt)^,
              (PByte(NewInput) + 4 + PjaSize)^, Y);
            StreamInfo^.NewSize := 4 + PjaSize + Y;
            Result := True;
          end;
        finally
          poa_free(PjaOut);
        end;
      end;
    BRUNSLI_CODEC:
      begin
        ctx := brunsli_alloc_JPEGData;
        try
          if brunsli_ReadJpeg(ctx, OldInput, StreamInfo^.OldSize) = Integer(True)
          then
          begin
            Res := brunsli_GetMaximumEncodedSize(ctx);
            Buffer := Funcs^.Allocator(Instance, Res);
            Res := brunsli_EncodeJpeg(ctx, Buffer, Res);
            if Res < StreamInfo^.NewSize then
            begin
              Move(Buffer^, NewInput^, Res);
              StreamInfo^.NewSize := Res;
              Result := True;
            end;
          end;
        finally
          brunsli_free_JPEGData(ctx);
        end;
      end;
  end;
  Funcs^.LogProcess(MediaCodecs[GetBits(StreamInfo^.Option, 0, 3)],
    PChar(Params), StreamInfo^.OldSize, StreamInfo^.NewSize, -1, Result);
end;

// [Int32 size of the WAV header][the header][the .flac or .wv]: the header has
// to fit in the stream and in the original
function MediaHeaderOK(Input: Pointer; const StreamInfo: _StrInfo3): Boolean;
begin
  Result := (StreamInfo.NewSize >= Integer.Size) and (PInteger(Input)^ >= 4) and
    (Int64(PInteger(Input)^) + Integer.Size <= StreamInfo.NewSize) and
    (PInteger(Input)^ <= StreamInfo.OldSize);
end;

function MediaRestore(Instance, Depth: Integer; Input, InputExt: Pointer;
  StreamInfo: _StrInfo3; Output: _PrecompOutput; Funcs: PPrecompFuncs): Boolean;
var
  Buffer: PByte;
  Params: String;
  ctx, writer: Pointer;
  I, J: Integer;
  X, Y: Integer;
  Res: Cardinal;
  Res1, Res2: Integer;
  PjaOut: Pointer;
  PjaSize: NativeUInt;
  PkSizes: PCardinal;
  PkCount, K: NativeUInt;
  Src: PByte;
  PoaLen: Cardinal;
begin
  Result := False;
  X := GetBits(StreamInfo.Option, 0, 3);
  if not CodecReady(CodecAvailable, X) then
    exit;
  Params := '';
  case X of
    FLAC_CODEC:
      begin
        // the WAV header's size comes from the file: a damaged one wrote
        // outside Buffer (0.9.9x)
        Res := 0;
        if not MediaHeaderOK(Input, StreamInfo) then
          exit;
        Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
        Y := Integer.Size + PInteger(Input)^;
        if not Assigned(dctx[Instance]) then
          dctx[Instance] := FLAC__stream_decoder_new;
        Res := StreamInfo.OldSize - PInteger(Input)^;
        Res := FlacDecode(dctx[Instance], @dcd[Instance], PByte(Input) + Y,
          StreamInfo.NewSize - Y, Buffer + PInteger(Input)^, Res);
        if Res > 0 then
        begin
          Move((PByte(Input) + Integer.Size)^, Buffer^, PInteger(Input)^);
          Inc(Res, PInteger(Input)^);
          Dec(PInteger(Buffer)^);
          Result := True;
        end;
        if Result then
          Output(Instance, Buffer, Res);
      end;
    WAVPACK_CODEC:
      begin
        Res := 0;
        if not MediaHeaderOK(Input, StreamInfo) then
          exit;
        Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
        Y := Integer.Size + PInteger(Input)^;
        Res := WavpackDecode(@wvdec[Instance], PByte(Input) + Y,
          StreamInfo.NewSize - Y, Buffer + PInteger(Input)^,
          StreamInfo.OldSize - PInteger(Input)^);
        if Res > 0 then
        begin
          Move((PByte(Input) + Integer.Size)^, Buffer^, PInteger(Input)^);
          Inc(Res, PInteger(Input)^);
          Dec(PInteger(Buffer)^);
          Result := True;
        end;
        if Result then
          Output(Instance, Buffer, Res);
      end;
    PJA_CODEC:
      begin
        // max_size: the original's size, so a damaged .pja cannot make the
        // library allocate more; it also checks the stored size and hash.
        PjaOut := nil;
        PjaSize := 0;
        if LibRestored('PJA', pja_decompress(Input, StreamInfo.NewSize, @PjaOut,
          @PjaSize, StreamInfo.OldSize, 1)) then
        try
          Result := PjaSize = NativeUInt(StreamInfo.OldSize);
          if Result then
            Output(Instance, PjaOut, PjaSize);
        finally
          pja_free(PjaOut);
        end;
        Res := PjaSize;
      end;
    PPA_CODEC:
      begin
        // max_size: the original's size; PPA also checks its size and hash
        PjaOut := nil;
        PjaSize := 0;
        if PPADLL.Bind and LibRestored('PPA', ppa_decompress(Input,
          StreamInfo.NewSize, @PjaOut, @PjaSize, StreamInfo.OldSize, 1)) then
          try
            Result := PjaSize = NativeUInt(StreamInfo.OldSize);
            if Result then
              Output(Instance, PjaOut, PjaSize);
          finally
            ppa_free(PjaOut);
          end;
        Res := PjaSize;
      end;
    PMPA_CODEC:
      begin
        // max_size: the original's size; PMPA also checks its size and hash
        PjaOut := nil;
        PjaSize := 0;
        if PMPADLL.Bind and LibRestored('PMPA', pmpa_decompress(Input,
          StreamInfo.NewSize, @PjaOut, @PjaSize, StreamInfo.OldSize, 1)) then
          try
            Result := PjaSize = NativeUInt(StreamInfo.OldSize);
            if Result then
              Output(Instance, PjaOut, PjaSize);
          finally
            pmpa_free(PjaOut);
          end;
        Res := PjaSize;
      end;
    FSB_CODEC:
      begin
        Res := 0;
        I := GetBits(StreamInfo.Option, 11, 20);
        if InRange(I, FSB_MODE_PCM8, FSB_MODE_PCM24) then
        begin
          if not CodecAvailable[FLAC_CODEC] then
            raise Exception.Create('the .ytp has PCM sounds of FSB5 banks: ' +
              'the FLAC library is needed to decode it');
          J := GetBits(StreamInfo.Option, 3, 8);
          if not InRange(J, 1, 8) or (StreamInfo.OldSize <= 0) then
            exit;
          Y := StreamInfo.OldSize mod (I * J);
          if StreamInfo.NewSize <= Y then
            exit;
          Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
          if not Assigned(dctx[Instance]) then
            dctx[Instance] := FLAC__stream_decoder_new;
          Res := FlacDecode(dctx[Instance], @dcd[Instance], Input,
            StreamInfo.NewSize - Y, Buffer, StreamInfo.OldSize - Y);
          Result := Int64(Res) = StreamInfo.OldSize - Y;
          if Result then
          begin
            Move((PByte(Input) + StreamInfo.NewSize - Y)^,
              (Buffer + StreamInfo.OldSize - Y)^, Y);
            Res := StreamInfo.OldSize;
            Output(Instance, Buffer, Res);
          end;
          Funcs^.LogRestore(MediaCodecs[X], PChar(Params), StreamInfo.NewSize,
            Res, -1, Result);
          exit;
        end;
        if I = 0 then
        begin
          // IMA ADPCM. max_size: the sound's size; POA also checks its hash
          if not POADLL.Bind or (StreamInfo.NewSize <= 0) or
            (StreamInfo.OldSize <= 0) then
            exit;
          if not Assigned(poa_ima_decompress) then
            raise Exception.Create('the .ytp has IMA ADPCM sounds: decode it ' +
              'with POA 0.8.0 or later (' + POA_LIB + ')');
          PjaOut := nil;
          PjaSize := 0;
          if LibRestored('POA', poa_ima_decompress(Input, StreamInfo.NewSize,
            @PjaOut, @PjaSize, StreamInfo.OldSize, 1)) then
            try
              Result := PjaSize = NativeUInt(StreamInfo.OldSize);
              if Result then
                Output(Instance, PjaOut, PjaSize);
            finally
              poa_free(PjaOut);
            end;
          Res := PjaSize;
          Funcs^.LogRestore(MediaCodecs[X], PChar(Params), StreamInfo.NewSize,
            Res, -1, Result);
          exit;
        end;
        if StreamInfo.Option < 0 then // FSB_GROUP_BIT
        begin
          if not POADLL.Bind or (StreamInfo.OldSize <= 0) then
            exit;
          Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
          Result := FsbGroupRestore(Input, StreamInfo.NewSize, Buffer,
            StreamInfo.OldSize);
          if Result then
          begin
            Res := StreamInfo.OldSize;
            Output(Instance, Buffer, Res);
          end;
          Funcs^.LogRestore(MediaCodecs[X], PChar(Params), StreamInfo.NewSize,
            Res, -1, Result);
          exit;
        end;
        // [u32 size of the .poa][the .poa][the bytes after the packets]
        if StreamInfo.NewSize < 4 then
          exit;
        PoaLen := PCardinal(Input)^;
        if POADLL.Bind and (StreamInfo.NewSize >= 4) and
          (Int64(PoaLen) <= Int64(StreamInfo.NewSize) - 4) then
        begin
          PjaOut := nil;
          PkSizes := nil;
          if LibRestored('POA', poa_vorbis_decompress(PByte(Input) + 4,
            PoaLen, @PjaOut, @PjaSize, @PkSizes, @PkCount, StreamInfo.OldSize,
            1)) then
          try
            Y := StreamInfo.NewSize - 4 - PoaLen;
            if (PkCount > 0) and (Int64(PjaSize) + 2 * Int64(PkCount) + Y =
              StreamInfo.OldSize) then
            begin
              Buffer := Funcs^.Allocator(Instance, StreamInfo.OldSize);
              Src := PjaOut;
              J := 0;
              Result := True;
              for K := 0 to PkCount - 1 do
              begin
                // each size as POA says, and all of them within its output
                if (PkSizes[K] = 0) or (PkSizes[K] > $FFFF) or
                  (Src + PkSizes[K] > PByte(PjaOut) + PjaSize) then
                begin
                  Result := False;
                  break;
                end;
                PWord(Buffer + J)^ := PkSizes[K];
                Move(Src^, (Buffer + J + 2)^, PkSizes[K]);
                Inc(Src, PkSizes[K]);
                Inc(J, 2 + PkSizes[K]);
              end;
              if Result then
              begin
                Move((PByte(Input) + 4 + PoaLen)^, (Buffer + J)^, Y);
                Res := J + Y;
                Output(Instance, Buffer, Res);
              end;
            end;
          finally
            poa_free(PjaOut);
            poa_free(PkSizes);
          end;
        end;
      end;
    BRUNSLI_CODEC:
      begin
        RestoreOut[Instance] := Output;
        RestoreSize[Instance] := 0;
        Res := RestoreSize[Instance];
        ctx := brunsli_alloc_JPEGData;
        try
          if brunsli_DecodeJpeg(ctx, Input, StreamInfo.NewSize) = BRUNSLI_OK
          then
          begin
            writer := brunsli_alloc_JPEGOutput(BrunsliWriter, @Instance);
            try
              Result := Boolean(brunsli_WriteJpeg(ctx, writer));
            finally
              brunsli_free_JPEGOutput(writer);
            end;
          end;
        finally
          brunsli_free_JPEGData(ctx);
        end;
        Res := RestoreSize[Instance];
      end;
  end;
  Funcs^.LogRestore(MediaCodecs[GetBits(StreamInfo.Option, 0, 3)],
    PChar(Params), StreamInfo.NewSize, Res, -1, Result);
end;

var
  I: Integer;

initialization

Codec.Names := [];
for I := Low(MediaCodecs) to High(MediaCodecs) do
begin
  Codec.Names := Codec.Names + [MediaCodecs[I]];
  StockMethods.Add(MediaCodecs[I]);
end;
Codec.Initialised := False;
Codec.Init := @MediaInit;
Codec.Free := @MediaFree;
Codec.Parse := @MediaParse;
Codec.Scan1 := @MediaScan1;
Codec.Scan2 := @MediaScan2;
Codec.Process := @MediaProcess;
Codec.Restore := @MediaRestore;
SetLength(CodecAvailable, length(Codec.Names));
SetLength(CodecEnabled, length(Codec.Names));

end.
