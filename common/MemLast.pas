unit MemLast;

{ 0.9.9ak: an error for "no memory" that can be raised.

  FPC's raise takes a little memory itself. With none left at all, that failed
  too, and the program ended with exit code 217 and not a word (decode -t8 with
  130 MB, where the other tasks take whatever one gives back).

  1024 places of 512 bytes, in the program's own data, serve the small
  requests that the heap cannot: the error is raised and takes its usual way
  (decode tries that stream again; anything else ends with a message and exit
  code 1). A larger request, or one with every place taken, is EOutOfMemory.

  After SysUtils in the program's uses clause, and before any unit of ours. }

interface

implementation

uses
  SysUtils;

const
  PLACE_SIZE = 512;
  PLACES = 1024;
  RAISE_PLACES = 64; // the last ones: only for what the raise itself asks for

type
  TPlace = array [0 .. PLACE_SIZE - 1] of Byte;

var
  Old: TMemoryManager;
  Room: array [0 .. PLACES] of TPlace; // one more, to align the first
  First: PtrUInt;
  Taken: array [0 .. PLACES - 1] of Longint;

function IsPlace(P: Pointer): Boolean; inline;
begin
  // two comparisons: in a 32-bit build FPC subtracts as signed 64-bit, and nil
  // or anything below First passed for a place
  Result := (PtrUInt(P) >= First) and
    (PtrUInt(P) < First + PtrUInt(PLACES * PLACE_SIZE));
end;

threadvar
  Raising: Boolean;

// the heap gave nothing
function LastGet(Size: PtrUInt): Pointer;
var
  I, N: Integer;
begin
  N := PLACES;
  if not Raising then
    Dec(N, RAISE_PLACES);
  if Size <= PLACE_SIZE then
    for I := 0 to N - 1 do
      if (Taken[I] = 0) and (InterlockedExchange(Taken[I], 1) = 0) then
        exit(Pointer(First + PtrUInt(I) * PLACE_SIZE));
  Result := nil;
  Raising := True;
  try
    OutOfMemoryError;
  finally
    Raising := False; // once the error is on its way
  end;
end;

function LastFree(P: Pointer): PtrUInt;
begin
  InterlockedExchange(Taken[(PtrUInt(P) - First) div PLACE_SIZE], 0);
  Result := PLACE_SIZE;
end;

function MGet(Size: PtrUInt): Pointer;
begin
  Result := Old.GetMem(Size);
  if Result = nil then
    Result := LastGet(Size);
end;

function MFree(P: Pointer): PtrUInt;
begin
  if IsPlace(P) then
    Result := LastFree(P)
  else
    Result := Old.FreeMem(P);
end;

function MFreeSize(P: Pointer; Size: PtrUInt): PtrUInt;
begin
  if IsPlace(P) then
    Result := LastFree(P)
  else
    Result := Old.FreeMemSize(P, Size);
end;

function MAlloc(Size: PtrUInt): Pointer;
begin
  Result := MGet(Size);
  FillChar(Result^, Size, 0);
end;

function MSize(P: Pointer): PtrUInt;
begin
  if IsPlace(P) then
    Result := PLACE_SIZE
  else
    Result := Old.MemSize(P);
end;

// The heap's own, but the old block stays if there is no memory for the new
// one: with ReturnNilIfGrowHeapFails the heap would have freed it.
function MRealloc(var P: Pointer; Size: PtrUInt): Pointer;
var
  N, Want: PtrUInt;
begin
  if Size = 0 then
  begin
    if P <> nil then
      MFree(P);
    P := nil;
  end
  else if P = nil then
    P := MGet(Size)
  else
  begin
    N := MSize(P);
    if IsPlace(P) then
    begin
      if Size <= N then
        exit(P);
    end
    else if SysTryResizeMem(P, Size) then
      exit(P);
    // as the heap does: a small block that grows gets twice its size
    Want := Size;
    if (N <= 512) and (Want < N * 2 + 16) then
      Want := N * 2 + 16;
    Result := MGet(Want);
    if N > Size then
      N := Size;
    Move(P^, Result^, N);
    MFree(P);
    P := Result;
  end;
  Result := P;
end;

var
  Mine: TMemoryManager;

initialization

First := (PtrUInt(@Room) + PLACE_SIZE - 1) and not PtrUInt(PLACE_SIZE - 1);
GetMemoryManager(Old);
Mine := Old;
Mine.GetMem := @MGet;
Mine.FreeMem := @MFree;
Mine.FreeMemSize := @MFreeSize;
Mine.AllocMem := @MAlloc;
Mine.MemSize := @MSize;
Mine.ReAllocMem := @MRealloc;
// nil and not an error, or the heap would raise it before we are asked
ReturnNilIfGrowHeapFails := True;
SetMemoryManager(Mine);

end.
