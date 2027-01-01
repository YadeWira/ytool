unit VorbisSetups;

// 0.9.9au: the Vorbis setup headers that FMOD's encoder uses. An FSB5 bank
// has only the CRC32 of its sounds' header, and POA knows by it only part of
// them (issue #7: 1882 of 2148 sounds left as they were): -mfsb gives POA the
// header itself. The list is python-fsb5's (contrib/vorbis-setups.py).

interface

// the setup header with that CRC32, and its size; False if it is not in the
// list. Safe from several threads; the memory stays this unit's.
function FindVorbisSetup(Crc: Cardinal; out Setup: PByte;
  out Size: Cardinal): Boolean;

implementation

uses
  ZSTDDLL, SysUtils;

const
{$I VorbisSetups.inc}

var
  Raw: TBytes;
  Tried: Boolean = False;
  Lock: TRTLCriticalSection;

procedure Load;
begin
  EnterCriticalSection(Lock);
  try
    if Tried then
      exit;
    SetLength(Raw, SETUP_RAW);
    if ZSTD_decompress(@Raw[0], SETUP_RAW, @SETUP_ZSTD[0], SizeOf(SETUP_ZSTD))
      <> SETUP_RAW then
      SetLength(Raw, 0);
    Tried := True;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function FindVorbisSetup(Crc: Cardinal; out Setup: PByte;
  out Size: Cardinal): Boolean;
var
  I: Integer;
  P: PCardinal;
begin
  Result := False;
  Setup := nil;
  Size := 0;
  if not Tried then
    Load;
  if Length(Raw) = 0 then
    exit;
  P := @Raw[0];
  Setup := PByte(P) + SETUP_COUNT * 8;
  for I := 1 to SETUP_COUNT do
  begin
    Size := P[1];
    if P[0] = Crc then
      exit(True);
    Inc(Setup, Size);
    Inc(P, 2);
  end;
  Setup := nil;
  Size := 0;
end;

initialization

InitCriticalSection(Lock);

finalization

DoneCriticalSection(Lock);

end.
