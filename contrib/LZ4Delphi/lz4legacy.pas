unit lz4legacy;

// Older lz4 compressors, tried by -mlz4/-mlz4hc/-munity after the
// current one (0.9.9m): lz4 1.10.0's fast mode, which writes what 1.7.5 to
// 1.10.0 all wrote and 1.11 no longer does, and lz4 1.7.5's lz4hc, whose
// levels 9-10 changed in 1.8.0 and 1.8.3; and (0.9.9ap) lz4 1.10.0's lz4hc,
// whose levels 1-2 and 10-12 changed in 1.11. Each object holds its own copy of
// lz4 with every symbol local but the wrapper (build_lz4_legacy in
// contrib/pin-repo.sh).

// 0.9.9ar: and a newer one, 1.12.0: its lz4hc, whose levels 9-10 changed, for
// lz4hc and lz4f streams, and its decoders, which LZ4DLL and Utils use for
// their fixes. 1.11.1 is still the one that compresses first.

interface

function ytool_lz4v110_compress_fast(src, dst: Pointer; srcSize, dstCapacity,
  acceleration: Integer): Integer; cdecl;
  external name 'ytool_lz4v110_compress_fast';
function ytool_lz4v110_compress_HC(src, dst: Pointer; srcSize, dstCapacity,
  level: Integer): Integer; cdecl; external name 'ytool_lz4v110_compress_HC';
function ytool_lz4v175_compress_HC(src, dst: Pointer; srcSize, dstCapacity,
  level: Integer): Integer; cdecl; external name 'ytool_lz4v175_compress_HC';

function ytool_lz4v112_compress_HC(src, dst: Pointer; srcSize, dstCapacity,
  level: Integer): Integer; cdecl; external name 'ytool_lz4v112_compress_HC';
// Prefs: the LZ4F_preferences_t of LZ4DLL (the same in the three versions)
function ytool_lz4v112_compressFrame(dst: Pointer; dstCapacity: NativeUInt;
  src: Pointer; srcSize: NativeUInt; Prefs: Pointer): NativeUInt; cdecl;
  external name 'ytool_lz4v112_compressFrame';
function ytool_lz4v110_compressFrame(dst: Pointer; dstCapacity: NativeUInt;
  src: Pointer; srcSize: NativeUInt; Prefs: Pointer): NativeUInt; cdecl;
  external name 'ytool_lz4v110_compressFrame';
function ytool_lz4v112_decompress_safe(src, dst: Pointer; srcSize,
  dstCapacity: Integer): Integer; cdecl;
  external name 'ytool_lz4v112_decompress_safe';
// only their addresses are taken (LZ4DLL has their types)
procedure ytool_lz4v112_createDecompressionContext; cdecl;
  external name 'ytool_lz4v112_createDecompressionContext';
procedure ytool_lz4v112_freeDecompressionContext; cdecl;
  external name 'ytool_lz4v112_freeDecompressionContext';
procedure ytool_lz4v112_decompress; cdecl;
  external name 'ytool_lz4v112_decompress';
procedure ytool_lz4v112_getFrameInfo; cdecl;
  external name 'ytool_lz4v112_getFrameInfo';

implementation

{$IFDEF LINUX}
{$IFDEF CPUX86_64}
{$L lz4v112.linux.x64.o}
{$L lz4v110.linux.x64.o}
{$L lz4v175.linux.x64.o}
{$ENDIF}
{$IFDEF CPUI386}
{$L lz4v112.linux.x86.o}
{$L lz4v110.linux.x86.o}
{$L lz4v175.linux.x86.o}
{$ENDIF}
{$ENDIF}
{$IFDEF MSWINDOWS}
{$IFDEF CPUX86_64}
{$L lz4v112.win64.x64.o}
{$L lz4v110.win64.x64.o}
{$L lz4v175.win64.x64.o}
{$ENDIF}
{$IFDEF CPUI386}
{$L lz4v112.win32.x86.o}
{$L lz4v110.win32.x86.o}
{$L lz4v175.win32.x86.o}
{$ENDIF}
{$ENDIF}

end.
