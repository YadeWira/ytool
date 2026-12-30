unit lz4legacy;

// Older lz4 compressors, tried by -mlz4/-mlz4hc/-munity after the
// current one (0.9.9m): lz4 1.10.0's fast mode, which writes what 1.7.5 to
// 1.10.0 all wrote and 1.11 no longer does, and lz4 1.7.5's lz4hc, whose
// levels 9-10 changed in 1.8.0 and 1.8.3; and (0.9.9ap) lz4 1.10.0's lz4hc,
// whose levels 1-2 and 10-12 changed in 1.11. Each object holds its own copy of
// lz4 with every symbol local but the wrapper (build_lz4_legacy in
// contrib/pin-repo.sh).

interface

function ytool_lz4v110_compress_fast(src, dst: Pointer; srcSize, dstCapacity,
  acceleration: Integer): Integer; cdecl;
  external name 'ytool_lz4v110_compress_fast';
function ytool_lz4v110_compress_HC(src, dst: Pointer; srcSize, dstCapacity,
  level: Integer): Integer; cdecl; external name 'ytool_lz4v110_compress_HC';
function ytool_lz4v175_compress_HC(src, dst: Pointer; srcSize, dstCapacity,
  level: Integer): Integer; cdecl; external name 'ytool_lz4v175_compress_HC';

implementation

{$IFDEF LINUX}
{$IFDEF CPUX86_64}
{$L lz4v110.linux.x64.o}
{$L lz4v175.linux.x64.o}
{$ENDIF}
{$IFDEF CPUI386}
{$L lz4v110.linux.x86.o}
{$L lz4v175.linux.x86.o}
{$ENDIF}
{$ENDIF}
{$IFDEF MSWINDOWS}
{$IFDEF CPUX86_64}
{$L lz4v110.win64.x64.o}
{$L lz4v175.win64.x64.o}
{$ENDIF}
{$IFDEF CPUI386}
{$L lz4v110.win32.x86.o}
{$L lz4v175.win32.x86.o}
{$ENDIF}
{$ENDIF}

end.
