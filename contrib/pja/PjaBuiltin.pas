{ PJA built into ytool (0.9.9g): the four functions ytool calls in libpja
  (imports/PJADLL.pas), from PJA's own pas/pjaembed.pas (PJA 0.9.15 on,
  made for this: the same code pjalib.pas exports, with the units whose
  initialization the codec needs) at the pinned release
  (contrib/build-pja.sh PJA_REF).

  Compiled apart, with PJA's own flags (-O3 -dPJA_FAST, its C objects from
  its pas/build_c.sh), by contrib/build-pja.sh; ytool then takes the units
  already compiled. Only renames: PJADLL's function variables carry
  pjaembed's names. The -plugins packages (-dYTOOL_PLUGINS) still load
  libpja. PJA is MIT (github.com/YadeWira/PJA). }
unit PjaBuiltin;

{$mode objfpc}{$H+}

interface

function ypja_version: PChar; cdecl;
function ypja_compress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  threads: LongInt): LongInt; cdecl;
function ypja_decompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  maxSize: SizeUInt; threads: LongInt): LongInt; cdecl;
procedure ypja_free(p: Pointer); cdecl;

implementation

uses
  pjaembed;

function ypja_version: PChar; cdecl;
begin
  Result := pja_version;
end;

function ypja_compress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  threads: LongInt): LongInt; cdecl;
begin
  Result := pja_compress(input, size, output, outSize, threads);
end;

function ypja_decompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  maxSize: SizeUInt; threads: LongInt): LongInt; cdecl;
begin
  Result := pja_decompress(input, size, output, outSize, maxSize, threads);
end;

procedure ypja_free(p: Pointer); cdecl;
begin
  pja_free(p);
end;

end.
