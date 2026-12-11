unit LZODLL;

{ LZO for -mlzo1x, -mlzo1c and -mlzo2a.

  0.9.9g: plzo (contrib/plzo, github.com/YadeWira/plzo, MIT), LZO 2.10's
  compressors and decoders rewritten from black-box observation, built into
  ytool. Byte-exact with LZO 2.10 for everything ytool calls (plzo's
  doc/STABILITY.md: lzo1x_999 at its 9 levels, lzo1c_999, lzo2a_999, and the
  *_decompress_safe decoders, damaged input included), so .ytp files made
  with LZO 2.10 restore the same. Before, LZO itself (GPL-2.0) was a library
  next to ytool. -lzo<library> still loads a library of the user's instead.

  The function variables below keep LZO's C signatures: PrecompLZO calls
  them as it called the library. }

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  InitCode,
  Utils, LibImport,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
  SysUtils;

const
  Success = 0;
  GenericError = -1;
  OutOfMemory = -2;
  NotCompressible = -3;
  InputOverrun = -4;
  OutputOverrun = -5;
  LookbehindOverrun = -6;
  EndOfFileNotFound = -7;
  InputNotConsumed = -8;
  NotImplemented = -9;
  InvalidArgument = -10;

type
  lzo_free_func_t = procedure(self: Pointer; ptr: Pointer); cdecl;
  lzo_alloc_func_t = function(self: Pointer; items, size: LongWord)
    : Pointer; cdecl;
  lzo_progress_func_t = procedure(self: Pointer; a, b: LongWord;
    c: integer); cdecl;

  lzo_callback_t = Record
    nalloc: lzo_alloc_func_t;
    nfree: lzo_free_func_t;
    nprogress: lzo_progress_func_t;
    user1: Pointer;
    user2: LongWord;
    user3: LongWord;
  end;

var
  lzo1x_1_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1x_1_11_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1x_1_12_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1x_1_15_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1x_999_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1x_999_compress_level: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer; const dict: Pointer;
    dict_len: Cardinal; cb: Pointer; compression_level: integer)
    : integer; cdecl;
  lzo1x_decompress_safe: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt): integer cdecl;
  lzo1c_999_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo1c_decompress_safe: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt): integer cdecl;
  lzo2a_999_compress: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
  lzo2a_decompress_safe: function(const src: Pointer; src_len: NativeUInt;
    dst: Pointer; dst_len: PNativeUInt): integer cdecl;

  DLLLoaded: Boolean = False;

implementation

uses
  plzo1x, plzo999, plzo1bc, plzo2a, plzodec;

var
  Lib: TLibImport;

// plzo behind LZO's signatures. dst_len: output only for the compressors
// (as LZO), capacity in and length out for the decoders.

function p_lzo1x_999_compress_level(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer; const dict: Pointer;
  dict_len: Cardinal; cb: Pointer; compression_level: integer): integer; cdecl;
var
  N: SizeUInt;
begin
  N := 0;
  if (dict <> nil) and (dict_len > 0) then
    Result := Lzo999CompressDict(0, src, src_len, dict, dict_len, dst, N,
      compression_level)
  else
    Result := Lzo1x999Compress(src, src_len, dst, N, compression_level);
  dst_len^ := N;
end;

function p_lzo1x_999_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
begin
  // lzo1x_999_compress is level 8
  Result := p_lzo1x_999_compress_level(src, src_len, dst, dst_len, wrkmem,
    nil, 0, nil, 8);
end;

function p_lzo1x_1(const src: Pointer; src_len: NativeUInt; dst: Pointer;
  dst_len: PNativeUInt; wrkmem: Pointer; hbits: Integer): integer;
var
  N: SizeUInt;
begin
  N := 0;
  Result := Lzo1x1Compress(src, src_len, dst, N, wrkmem, hbits);
  dst_len^ := N;
end;

function p_lzo1x_1_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
begin
  Result := p_lzo1x_1(src, src_len, dst, dst_len, wrkmem, 14);
end;

function p_lzo1x_1_11_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
begin
  Result := p_lzo1x_1(src, src_len, dst, dst_len, wrkmem, 11);
end;

function p_lzo1x_1_12_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
begin
  Result := p_lzo1x_1(src, src_len, dst, dst_len, wrkmem, 12);
end;

function p_lzo1x_1_15_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
begin
  Result := p_lzo1x_1(src, src_len, dst, dst_len, wrkmem, 13);
end;

function p_lzo1c_999_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
var
  N: SizeUInt;
begin
  N := 0;
  Result := Lzo1c999Compress(src, src_len, dst, N);
  dst_len^ := N;
end;

function p_lzo2a_999_compress(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt; wrkmem: Pointer): integer; cdecl;
var
  N: SizeUInt;
begin
  N := 0;
  Result := Lzo2a999Compress(src, src_len, dst, N);
  dst_len^ := N;
end;

function p_lzo1x_decompress_safe(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt): integer; cdecl;
var
  N: SizeUInt;
begin
  N := dst_len^;
  Result := Lzo1xDecode(lvX, src, src_len, dst, N);
  dst_len^ := N;
end;

function p_lzo1c_decompress_safe(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt): integer; cdecl;
var
  N: SizeUInt;
begin
  N := dst_len^;
  Result := Lzo1cDecode(src, src_len, dst, N);
  dst_len^ := N;
end;

function p_lzo2a_decompress_safe(const src: Pointer; src_len: NativeUInt;
  dst: Pointer; dst_len: PNativeUInt): integer; cdecl;
var
  N: SizeUInt;
begin
  N := dst_len^;
  Result := Lzo2aDecode(src, src_len, dst, N);
  dst_len^ := N;
end;

procedure InitBuiltin;
begin
  @lzo1x_1_compress := @p_lzo1x_1_compress;
  @lzo1x_1_11_compress := @p_lzo1x_1_11_compress;
  @lzo1x_1_12_compress := @p_lzo1x_1_12_compress;
  @lzo1x_1_15_compress := @p_lzo1x_1_15_compress;
  @lzo1x_999_compress := @p_lzo1x_999_compress;
  @lzo1x_999_compress_level := @p_lzo1x_999_compress_level;
  @lzo1x_decompress_safe := @p_lzo1x_decompress_safe;
  @lzo1c_999_compress := @p_lzo1c_999_compress;
  @lzo1c_decompress_safe := @p_lzo1c_decompress_safe;
  @lzo2a_999_compress := @p_lzo2a_999_compress;
  @lzo2a_decompress_safe := @p_lzo2a_decompress_safe;
  DLLLoaded := True;
end;

// -lzo<library>: the user's own LZO library instead of plzo
procedure Init(Filename: String);
begin
  Lib := TLibImport.Create;
  Lib.LoadLib(ExpandPath(Filename, True));
  if Lib.Loaded then
  begin
    @lzo1x_1_compress := Lib.GetProcAddr('lzo1x_1_compress');
    @lzo1x_1_11_compress := Lib.GetProcAddr('lzo1x_1_11_compress');
    @lzo1x_1_12_compress := Lib.GetProcAddr('lzo1x_1_12_compress');
    @lzo1x_1_15_compress := Lib.GetProcAddr('lzo1x_1_15_compress');
    @lzo1x_999_compress := Lib.GetProcAddr('lzo1x_999_compress');
    @lzo1x_999_compress_level := Lib.GetProcAddr('lzo1x_999_compress_level');
    @lzo1x_decompress_safe := Lib.GetProcAddr('lzo1x_decompress_safe');
    @lzo1c_999_compress := Lib.GetProcAddr('lzo1c_999_compress');
    @lzo1c_decompress_safe := Lib.GetProcAddr('lzo1c_decompress_safe');
    @lzo2a_999_compress := Lib.GetProcAddr('lzo2a_999_compress');
    @lzo2a_decompress_safe := Lib.GetProcAddr('lzo2a_decompress_safe');
    DLLLoaded := Assigned(lzo1x_decompress_safe);
  end;
end;

procedure Deinit;
begin
  Lib.Free;
end;

const
  DLLParam = '-lzo';

var
  I: integer;
  DLLFile: String;

initialization

DLLFile := '';
for I := 1 to ParamCount do
begin
  if ParamStr(I).StartsWith(DLLParam) and (ParamStr(I).Length > DLLParam.Length) then
  begin
    DLLFile := ParamStr(I).Substring(DLLParam.Length);
    break;
  end;
end;
Lib := nil;
if DLLFile <> '' then
  Init(DLLFile)
else
  InitBuiltin;

finalization

Deinit;

end.
