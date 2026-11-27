{ PJA built into ytool (0.9.9g): the four functions ytool calls in libpja
  (imports/PJADLL.pas), as PJA's own pas/lib/pjalib.pas has them at the
  pinned release (v0.9.14, contrib/pin-repo.sh PJA_REF), over the same units.

  Compiled apart, with PJA's own flags (-O3 -dPJA_FAST, its C objects from
  its pas/build_c.sh), by contrib/build-pja.sh; ytool then takes the units
  already compiled. The -plugins packages (-dYTOOL_PLUGINS) still load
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
  { the same units as pjalib.pas: some set things up in their initialization
    (with fewer, a v7 stream failed its round trip: NoRoundTrip) }
  Classes, SysUtils, pjacodec, pjapack, pjaformat, pjablake3, pjacpu, pjav7, pjaj2km, pjaj2kpx, pjamodel;

const
  PJA_OK = 0;
  PJA_E_NOT_TAKEN = 1;
  PJA_E_DATA = 2;
  PJA_E_MEMORY = 3;
  PJA_E_ARG = 6;
  PJA_E_VERSION = 7;
  MAX_ORIGINAL = QWord(1) shl 31;
  VERSION_TEXT: PChar = 'pja ' + PJA_VERSION;

{ from here to the end, pjalib.pas v0.9.14's code }

function HostAlloc(size: SizeUInt): Pointer;
begin
  try
    Result := GetMem(size);
  except
    Result := nil;
  end;
end;

function Hand(const b: TBytes; out output: PByte; out outSize: SizeUInt): Boolean;
begin
  outSize := Length(b);
  output := HostAlloc(outSize + 1);
  Result := output <> nil;
  if Result and (outSize > 0) then Move(b[0], output^, outSize);
end;

function InBytes(input: PByte; size: SizeUInt): TBytes;
begin
  SetLength(Result, size);
  if size > 0 then Move(input^, Result[0], size);
end;

function Threads1to64(threads: LongInt): LongInt;
begin
  if threads < 1 then Result := 1
  else if threads > 64 then Result := 64
  else Result := threads;
end;

function ypja_version: PChar; cdecl;
begin
  Result := VERSION_TEXT;
end;

function ypja_compress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  threads: LongInt): LongInt; cdecl;
var pja: TBytes; r: TPackResult;
begin
  if (output = nil) or (outSize = nil) then Exit(PJA_E_ARG);
  output^ := nil; outSize^ := 0;
  if (input = nil) and (size > 0) then Exit(PJA_E_ARG);
  threads := Threads1to64(threads);
  try
    UnparkThreadModels;
    try
      r := Pack(InBytes(input, size), pja, threads, False, True, '', True);
      if not r.Ok or r.codec.asBytes then Exit(PJA_E_NOT_TAKEN);
      if Hand(pja, output^, outSize^) then Result := PJA_OK else Result := PJA_E_MEMORY;
    finally
      ParkThreadModels;
    end;
  except
    Result := PJA_E_MEMORY;
  end;
end;

function ypja_decompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
  maxSize: SizeUInt; threads: LongInt): LongInt; cdecl;
var original: TBytes; expected: THash16; r: TPackResult; cap: QWord;
begin
  if (output = nil) or (outSize = nil) then Exit(PJA_E_ARG);
  output^ := nil; outSize^ := 0;
  if (input = nil) and (size > 0) then Exit(PJA_E_ARG);
  threads := Threads1to64(threads);
  cap := MAX_ORIGINAL;
  if (maxSize > 0) and (maxSize < cap) then cap := maxSize;
  try
    UnparkThreadModels;
    try
      r := Unpack(InBytes(input, size), cap, original, expected, threads);
      if r.err = ukTooLarge then Exit(PJA_E_MEMORY);
      if ((r.err = ukFormat) and (r.fmt.err = peFutureVersion)) or
         ((r.err = ukCodec) and (r.codec.err = ceFutureVersion)) then Exit(PJA_E_VERSION);
      if not r.Ok then Exit(PJA_E_DATA);
      if Hand(original, output^, outSize^) then Result := PJA_OK else Result := PJA_E_MEMORY;
    finally
      ParkThreadModels;
    end;
  except
    Result := PJA_E_MEMORY;
  end;
end;

procedure ypja_free(p: Pointer); cdecl;
begin
  FreeMem(p);
end;

end.
