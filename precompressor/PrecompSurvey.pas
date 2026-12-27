unit PrecompSurvey;

// What is where in a large input, for ytool analyze (0.9.9an).
//
// One pass over all of it looks for the starts of the data the codecs know
// (deflate, FSB5, JPEG, PNG, Unity...), and follows what says no size
// (deflate, JPEG, PNG, zstd, lz4) to its end. Then the input is divided into units of a few MB, from one start
// to another, none of which cuts a file or a stream in two; each byte is in
// one unit. analyze takes whole units of each kind as its samples, and counts
// each sample by all the units of its kind.
//
// Until 0.9.9am the sample was 8 pieces of 8 MB at fixed places. Timberborn
// (2.03 GB) keeps its 1200 zlib streams in 9 of its 260 pieces of that size:
// analyze said "No codec makes this folder smaller", where preflate alone
// takes 6% off the whole game. Most of it is in four zlib streams of 44 to 70
// MB: the sample has a whole one.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}
{$R-}{$Q-}

interface

uses
  SysUtils, Classes, Math, ZLibDLL;

const
  CellSize = 1024 * 1024;

type
  TDataKind = (dkRest, dkUnity, dkAudio, dkImage, dkDeflate, dkLong, dkOther);
  TDataKinds = set of TDataKind;

const
  // dkLong: a deflate stream longer than precomp reads at a time (-c16mb)
  LongStream = 16 * CellSize;
  KindNames: array [TDataKind] of String = ('the rest', 'Unity bundles',
    'audio', 'images', 'deflate', 'long deflate streams',
    'other compressed data');

type
  TPiece = record
    Start, Stop: Int64;
  end;

  TPieces = TArray<TPiece>;

  // where something starts, and where it ends if it says so (0: it does not)
  TStart = record
    Kind: TDataKind;
    At, Stop: Int64;
  end;

  // a part of the input: Kind is what most of it is, Seen all that starts in
  // it, Known the bytes in streams and containers whose end is known; Whole:
  // it has a file over LongStream, of no use if cut
  TUnit = record
    Start, Stop, Known: Int64;
    Kind: TDataKind;
    Seen: TDataKinds;
    Whole: Boolean;
  end;

  // a deflate stream being followed: its start, where to go on, its checksum
  TFollow = record
    Z: z_stream;
    Ready, Active: Boolean;
    From, Next: Int64;
    Tail: Integer;
  end;

  // a file followed by its headers
  TWalkKind = (wkPng, wkJpeg, wkZstd, wkLz4);

  TWalk = record
    Kind: TWalkKind;
    Active, InScan, Last: Boolean;
    From, Next: Int64;
    Sum, BlockSum: Integer; // bytes after the last block, after each
  end;

  // whole units of a kind, in order; Stands: the bytes of all of that kind
  TKindSample = record
    Pieces: TPieces;
    Stands: Int64;
    Seen: TDataKinds;
    Unknown: Boolean; // a part of it may be data with no signature (raw lz4)
  end;

  TSurvey = class
  private
    FSize: Int64;
    FStarts: TArray<TStart>;
    FStartCount: Integer;
    FLastAt: array [TDataKind] of Int64; // the last start kept of each kind
    FSpans: TPieces;                     // not to be cut
    FSpanCount: Integer;
    FKnown: TArray<Int64>;               // by cell: bytes in FSpans, and less
    FCover: Int64;                       // where the last of them ends
    FLongs, FWholes: TPieces;            // over LongStream: deflate, all files
    FUnits: TArray<TUnit>;
    FLongest: Int64;
    FFollows: array [0 .. 3] of TFollow;
    FWalks: array [0 .. 3] of TWalk;
    FDone, FWalkDone: Int64;             // the end of the last one that ended
    FWasted: Int64;                      // bytes read in those that did not
    FLastRead: Boolean;
    FOut: TBytes;
    FMarks: TArray<UInt64>;              // hashes seen, open addressing
    FMarkAt: TArray<Int64>;
    FMarkCount, FFar: Int64;
    FMarkMask, FLastMark: UInt64;
    procedure Hit(Kind: TDataKind; At, Stop: Int64);
    procedure Span(Start, Stop: Int64);
    procedure Look(P: PByte; Avail: Integer; At: Int64);
    procedure Mark(H: UInt64; At: Int64);
    procedure Follow(At, Data: Int64; Tail: Integer);
    procedure Feed(var F: TFollow; P: PByte; Count: Integer; At: Int64);
    procedure Walk(Kind: TWalkKind; At: Int64);
    procedure Step(var W: TWalk; P: PByte; Count: Integer; At: Int64);
    procedure MakeUnits;
  public
    // reads ASize bytes of Src from where it is
    constructor Create(Src: TStream; ASize: Int64);
    destructor Destroy; override;
    // about Budget bytes of a kind from all over the input. A long stream has
    // to be whole: with none of up to MostLong bytes, no pieces
    function Sample(Kind: TDataKind; Budget, MostLong: Int64): TKindSample;
    // the part (0..1) of the input that is also further back than FarFrom
    function FarRepeats: Double;
    // the bytes of the longest stream or file that precomp needs whole
    property Longest: Int64 read FLongest;
    property Units: TArray<TUnit> read FUnits;
  end;

const
  // a repeat nearer than this is found by the final compressor too
  FarFrom = 64 * 1024 * 1024;

// A dynamic deflate block starts at P: its three code tables are whole.
function DynamicBlock(P: PByte; Avail: Integer): Boolean;

implementation

const
  Ahead = 4096;             // what Look may read after a start
  ReadSize = 4 * 1024 * 1024;
  MaxMarks = 1 shl 21;

var
  Gear: array [Byte] of UInt64;
  IsStart: array [Word] of Boolean; // by the first two bytes

function DynamicBlock(P: PByte; Avail: Integer): Boolean;
const
  Order: array [0 .. 18] of Byte = (16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4,
    12, 3, 13, 2, 14, 1, 15);
var
  Bits: UInt32;
  Have, Pos, NLit, NDist, NLen, I, N, S, Rep, Code, First, Index: Integer;
  Len: array [0 .. 18] of Byte;
  Lens: array [0 .. 319] of Byte;
  Count: array [0 .. 15] of Integer;
  Sorted: array [0 .. 18] of Byte;
  Ofs: array [0 .. 8] of Integer;
  Bad: Boolean;

  function Get(K: Integer): Integer;
  begin
    while Have < K do
    begin
      if Pos >= Avail then
      begin
        Bad := True;
        exit(0);
      end;
      Bits := Bits or (UInt32(P[Pos]) shl Have);
      Inc(Pos);
      Inc(Have, 8);
    end;
    Result := Bits and ((1 shl K) - 1);
    Bits := Bits shr K;
    Dec(Have, K);
  end;

  // the codes of Lens[From .. From + Cnt - 1] use all the code space; one
  // code alone may not (a block with one distance)
  function Whole(From, Cnt: Integer; OneMay: Boolean): Boolean;
  var
    K, Left, Used: Integer;
    C: array [0 .. 15] of Integer;
  begin
    FillChar(C, SizeOf(C), 0);
    for K := From to From + Cnt - 1 do
      Inc(C[Lens[K]]);
    Used := Cnt - C[0];
    Left := 1;
    for K := 1 to 15 do
    begin
      Left := Left * 2 - C[K];
      if Left < 0 then
        exit(False);
    end;
    Result := (Left = 0) or (OneMay and (Used <= 1));
  end;

begin
  Result := False;
  Bits := 0;
  Have := 0;
  Pos := 0;
  Bad := False;
  Get(1);
  if Get(2) <> 2 then
    exit;
  NLit := Get(5) + 257;
  NDist := Get(5) + 1;
  NLen := Get(4) + 4;
  if Bad or (NLit > 286) or (NDist > 30) then
    exit;
  FillChar(Len, SizeOf(Len), 0);
  FillChar(Count, SizeOf(Count), 0);
  for I := 0 to NLen - 1 do
    Len[Order[I]] := Get(3);
  if Bad then
    exit;
  for I := 0 to 18 do
    Inc(Count[Len[I]]);
  Count[0] := 0;
  N := 1;
  for I := 1 to 7 do
  begin
    N := N * 2 - Count[I];
    if N < 0 then
      exit;
  end;
  if N <> 0 then
    exit;
  Ofs[1] := 0;
  for I := 1 to 7 do
    Ofs[I + 1] := Ofs[I] + Count[I];
  for I := 0 to 18 do
    if Len[I] <> 0 then
    begin
      Sorted[Ofs[Len[I]]] := I;
      Inc(Ofs[Len[I]]);
    end;
  N := 0;
  while N < NLit + NDist do
  begin
    Code := 0;
    First := 0;
    Index := 0;
    S := -1;
    for I := 1 to 7 do
    begin
      Code := Code or Get(1);
      if Code - Count[I] < First then
      begin
        S := Sorted[Index + (Code - First)];
        break;
      end;
      Inc(Index, Count[I]);
      First := (First + Count[I]) shl 1;
      Code := Code shl 1;
    end;
    if Bad or (S < 0) then
      exit;
    if S < 16 then
    begin
      Lens[N] := S;
      Inc(N);
      continue;
    end;
    I := 0;
    case S of
      16:
        begin
          if N = 0 then
            exit;
          I := Lens[N - 1];
          Rep := 3 + Get(2);
        end;
      17:
        Rep := 3 + Get(3);
    else
      Rep := 11 + Get(7);
    end;
    if Bad or (N + Rep > NLit + NDist) then
      exit;
    while Rep > 0 do
    begin
      Lens[N] := I;
      Inc(N);
      Dec(Rep);
    end;
  end;
  Result := (Lens[256] <> 0) and Whole(0, NLit, False) and
    Whole(NLit, NDist, True);
end;

function U32LE(P: PByte): UInt32; inline;
begin
  Result := P[0] or (UInt32(P[1]) shl 8) or (UInt32(P[2]) shl 16) or
    (UInt32(P[3]) shl 24);
end;

{ TSurvey }

constructor TSurvey.Create(Src: TStream; ASize: Int64);
var
  Buf: TBytes;
  Base, Done: Int64;
  Got, Fill, Limit, I, J, N: Integer;
  H: UInt64;
  P: PByte;
begin
  inherited Create;
  FSize := ASize;
  SetLength(FKnown, (ASize + CellSize - 1) div CellSize);
  FillChar(FLastAt, SizeOf(FLastAt), $FF); // -1
  // about one mark in 4 KB, fewer on a very large input: at most half of
  // the table's MaxMarks * 2 places
  N := 12;
  while (ASize shr N) > MaxMarks div 2 do
    Inc(N);
  FMarkMask := ((UInt64(1) shl N) - 1) shl (64 - N);
  SetLength(FMarks, MaxMarks * 2);
  SetLength(FMarkAt, MaxMarks * 2);
  SetLength(Buf, ReadSize + Ahead + 1);
  Base := 0; // where Buf[0] is in the input
  Done := 0;
  Fill := 0;
  H := 0;
  while Base < ASize do
  begin
    while (Fill < ReadSize + Ahead) and (Done < ASize) do
    begin
      Got := Src.Read(Buf[Fill], Min(Int64(ReadSize + Ahead - Fill), ASize - Done));
      if Got <= 0 then
        raise EReadError.Create('analyze: the input ended before its size');
      Inc(Fill, Got);
      Inc(Done, Got);
    end;
    // the last Ahead bytes are looked at with the next read, or at the end
    if Done < ASize then
      Limit := Fill - Ahead
    else
      Limit := Fill;
    FLastRead := Done >= ASize;
    P := @Buf[0];
    for J := 0 to High(FFollows) do
      if FFollows[J].Active then
        Feed(FFollows[J], P, Limit, Base);
    for J := 0 to High(FWalks) do
      if FWalks[J].Active then
        Step(FWalks[J], P, Fill, Base);
    for I := 0 to Limit - 1 do
    begin
      H := (H shl 1) + Gear[P[I]];
      if (H and FMarkMask) = 0 then
        Mark(H, Base + I);
      if IsStart[PWord(P + I)^] and (Fill - I >= 4) then
      begin
        Look(P + I, Fill - I, Base + I);
        for J := 0 to High(FFollows) do
          if FFollows[J].Active and (FFollows[J].From = Base + I) then
            Feed(FFollows[J], P, Limit, Base);
        for J := 0 to High(FWalks) do
          if FWalks[J].Active and (FWalks[J].From = Base + I) then
            Step(FWalks[J], P, Fill, Base);
      end;
    end;
    Move(Buf[Limit], Buf[0], Fill - Limit);
    Inc(Base, Limit);
    Dec(Fill, Limit);
  end;
  MakeUnits;
  FMarks := nil;
  FMarkAt := nil;
end;

destructor TSurvey.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FFollows) do
    if FFollows[I].Ready then
      inflateEnd(FFollows[I].Z);
  inherited;
end;

// A deflate stream that starts at At, its first block at Data: where does it
// end? A few at a time: one that is none may fail only in the next read.
procedure TSurvey.Follow(At, Data: Int64; Tail: Integer);
var
  I: Integer;
begin
  // inside the last one; or most of the work so far went into starts that
  // were none (bytes made for it: each start inflates up to the same end)
  if (Data < FDone) or (FWasted > 4 * At + 64 * CellSize) then
    exit;
  I := 0;
  while FFollows[I].Active do
  begin
    Inc(I);
    if I > High(FFollows) then
      exit;
  end;
  with FFollows[I] do
  begin
    if Ready then
      inflateReset(Z)
    else
    begin
      FillChar(Z, SizeOf(Z), 0);
      if inflateInit2(Z, -15) <> Z_OK then
        exit;
      Ready := True;
      if FOut = nil then
        SetLength(FOut, 1 shl 18);
    end;
    Active := True;
    From := At;
    Next := Data;
  end;
  FFollows[I].Tail := Tail;
end;

// P has Count bytes of the input from At on.
procedure TSurvey.Feed(var F: TFollow; P: PByte; Count: Integer; At: Int64);
var
  Res: Integer;
  Q: TPiece;
begin
  if F.Next >= At + Count then
    exit;
  F.Z.next_in := P + (F.Next - At);
  F.Z.avail_in := At + Count - F.Next;
  repeat
    F.Z.next_out := @FOut[0];
    F.Z.avail_out := Length(FOut);
    Res := inflate(F.Z, Z_NO_FLUSH);
  until (Res <> Z_OK) or ((F.Z.avail_in = 0) and (F.Z.avail_out > 0));
  F.Next := At + Count - Int64(F.Z.avail_in);
  if (Res = Z_OK) or ((Res = Z_BUF_ERROR) and (F.Z.avail_in = 0)) then
    exit; // more in the next buffer
  F.Active := False;
  if Res <> Z_STREAM_END then
  begin
    Inc(FWasted, F.Next - F.From);
    exit;
  end;
  FDone := Max(FDone, F.Next);
  Q.Start := F.From;
  Q.Stop := Min(F.Next + F.Tail, FSize);
  Span(Q.Start, Q.Stop);
  FLongest := Max(FLongest, Q.Stop - Q.Start);
  if Q.Stop - Q.Start > LongStream then
  begin
    Insert(Q, FLongs, Length(FLongs));
    Insert(Q, FWholes, Length(FWholes));
  end;
end;

procedure TSurvey.Walk(Kind: TWalkKind; At: Int64);
var
  I: Integer;
begin
  if (At < FWalkDone) or (FWasted > 4 * At + 64 * CellSize) then
    exit;
  for I := 0 to High(FWalks) do
    if not FWalks[I].Active then
    begin
      FWalks[I] := Default(TWalk);
      FWalks[I].Active := True;
      FWalks[I].Kind := Kind;
      FWalks[I].From := At;
      FWalks[I].Next := At;
      exit;
    end;
end;

// From header to header, as far as P's Count bytes from At on go.
procedure TSurvey.Step(var W: TWalk; P: PByte; Count: Integer; At: Int64);
const
  Most = 32; // what is read at each stop
var
  I, N: Integer;
  L, Began: Int64;
  Ended: Boolean;
  Q: TPiece;

  function U32BE(P: PByte): UInt32;
  begin
    Result := (UInt32(P[0]) shl 24) or (UInt32(P[1]) shl 16) or
      (UInt32(P[2]) shl 8) or P[3];
  end;

begin
  Ended := False;
  Began := W.Next;
  while W.Active and not Ended do
  begin
    if W.Next + Most > At + Count then
    begin
      if not FLastRead then
        exit; // in the next buffer
      // the end of the input: what is left has to be enough
      if W.Next + 4 > At + Count then
      begin
        Ended := (W.Next = At + Count) and W.Last;
        W.Active := False;
        break;
      end;
    end;
    I := W.Next - At;
    case W.Kind of
      wkPng:
        if W.Next = W.From then
          Inc(W.Next, 8)
        else if I + 12 > Count then
          W.Active := False
        else
        begin
          L := U32BE(P + I);
          for N := 4 to 7 do
            if not (P[I + N] in [65 .. 90, 97 .. 122]) then
              W.Active := False;
          if L > $7FFFFFFF then
            W.Active := False;
          Inc(W.Next, L + 12);
          Ended := U32BE(P + I + 4) = $49454E44; // IEND
        end;
      wkJpeg:
        if W.InScan then
        begin
          // to a marker that is no part of the coded data
          while (I + 1 < Count) and not ((P[I] = $FF) and
            not (P[I + 1] in [0, $D0 .. $D7, $FF])) do
            Inc(I);
          W.Next := At + I;
          if I + 1 < Count then
            W.InScan := False
          else if FLastRead then
            W.Active := False;
        end
        else if P[I] <> $FF then
          W.Active := False
        else
          case P[I + 1] of
            $FF:
              Inc(W.Next);
            $D8, $01, $D0 .. $D7:
              Inc(W.Next, 2);
            $D9:
              begin
                Inc(W.Next, 2);
                Ended := True;
              end;
            $C0 .. $CF, $DA .. $DF, $E0 .. $FE:
              begin
                L := Integer(P[I + 2]) shl 8 + P[I + 3];
                W.InScan := P[I + 1] = $DA;
                Inc(W.Next, L + 2);
                if L < 2 then
                  W.Active := False;
              end;
          else
            W.Active := False;
          end;
      wkZstd:
        if W.Next = W.From then
        begin
          N := P[I + 4];
          if (N and 8 <> 0) or (I + 6 > Count) then
            W.Active := False;
          L := 5 + Ord(N and 32 = 0) + (1 shl (N and 3)) shr 1;
          case N shr 6 of
            0: Inc(L, Ord(N and 32 <> 0));
            1: Inc(L, 2);
            2: Inc(L, 4);
          else
            Inc(L, 8);
          end;
          W.Sum := N and 4;
          Inc(W.Next, L);
        end
        else
        begin
          L := P[I] or (Integer(P[I + 1]) shl 8) or (Integer(P[I + 2]) shl 16);
          Ended := L and 1 <> 0;
          N := (L shr 1) and 3;
          L := L shr 3;
          if (N = 3) or (L > 128 * 1024) then
            W.Active := False;
          if N = 1 then
            L := 1;
          Inc(W.Next, 3 + L);
          if Ended then
            Inc(W.Next, W.Sum);
        end;
      wkLz4:
        if W.Next = W.From then
        begin
          N := P[I + 4];
          if (N shr 6 <> 1) or (I + 8 > Count) then
            W.Active := False;
          W.Sum := N and 4;
          W.BlockSum := (N and 16) shr 2;
          Inc(W.Next, 7 + N and 8 + (N and 1) * 4);
        end
        else
        begin
          L := U32LE(P + I) and $7FFFFFFF;
          Ended := U32LE(P + I) = 0;
          if L > 4 * CellSize then
            W.Active := False;
          Inc(W.Next, 4 + L);
          if Ended then
            Inc(W.Next, W.Sum)
          else
            Inc(W.Next, W.BlockSum);
        end;
    end;
    if W.Next > FSize then
      W.Active := False; // cut
  end;
  if not (W.Active and Ended) then
  begin
    Inc(FWasted, W.Next - Began);
    exit;
  end;
  W.Active := False;
  FWalkDone := Max(FWalkDone, W.Next);
  Q.Start := W.From;
  Q.Stop := W.Next;
  Span(Q.Start, Q.Stop);
  FLongest := Max(FLongest, Q.Stop - Q.Start);
  if Q.Stop - Q.Start > LongStream then
    Insert(Q, FWholes, Length(FWholes));
end;

// Start to Stop is one stream, bank or bundle.
procedure TSurvey.Span(Start, Stop: Int64);
begin
  // the small ones are only counted, unless inside another
  if Stop - Start < 4096 then
  begin
    if Start >= FCover then
      Inc(FKnown[Start div CellSize], Stop - Start);
    exit;
  end;
  FCover := Max(FCover, Stop);
  if FSpanCount = Length(FSpans) then
    SetLength(FSpans, Max(256, FSpanCount * 2));
  FSpans[FSpanCount].Start := Start;
  FSpans[FSpanCount].Stop := Stop;
  Inc(FSpanCount);
end;

procedure SortByStart(var A: TPieces; L, R: Integer);
var
  I, J: Integer;
  M: Int64;
  T: TPiece;
begin
  while L < R do
  begin
    I := L;
    J := R;
    M := A[(L + R) div 2].Start;
    repeat
      while A[I].Start < M do
        Inc(I);
      while A[J].Start > M do
        Dec(J);
      if I <= J then
      begin
        T := A[I];
        A[I] := A[J];
        A[J] := T;
        Inc(I);
        Dec(J);
      end;
    until I > J;
    if J - L < R - I then
    begin
      SortByStart(A, L, J);
      L := I;
    end
    else
    begin
      SortByStart(A, I, R);
      R := J;
    end;
  end;
end;

procedure TSurvey.MakeUnits;
const
  Least = CellSize;      // a start after this many bytes begins a new unit
  Plain = 2 * CellSize;  // with nothing known in it, a unit is this long
  Reach = 16 * CellSize; // a FLAC, an Ogg...: it ends somewhere here
var
  U: TUnit;
  N, I, E, L, W, Count: Integer;
  Limit, Next, Stop, Hold, From: Int64;
  K, Best: TDataKind;
  By: array [TDataKind] of Int64;

  // At is inside a span: its end, or 0
  function Inside(At: Int64): Int64;
  var
    A, B, M: Integer;
  begin
    A := 0;
    B := N;
    while A < B do
    begin
      M := (A + B) div 2;
      if FSpans[M].Start < At then
        A := M + 1
      else
        B := M;
    end;
    if (A > 0) and (FSpans[A - 1].Stop > At) then
      Result := FSpans[A - 1].Stop
    else
      Result := 0;
  end;

  // the end of what starts at At, or has it inside
  function EndOf(At: Int64): Int64;
  begin
    Result := Inside(At + 1);
  end;

  procedure Take(Upto: Int64);
  begin
    if Upto > From then
      Inc(By[K], Upto - From);
  end;

begin
  // the spans, those that overlap as one
  SortByStart(FSpans, 0, FSpanCount - 1);
  N := 0;
  for I := 0 to FSpanCount - 1 do
    if (N > 0) and (FSpans[I].Start < FSpans[N - 1].Stop) then
      FSpans[N - 1].Stop := Max(FSpans[N - 1].Stop, FSpans[I].Stop)
    else
    begin
      FSpans[N] := FSpans[I];
      Inc(N);
    end;
  for I := 0 to N - 1 do
    for W := FSpans[I].Start div CellSize to (FSpans[I].Stop - 1) div
      CellSize do
      Inc(FKnown[W], Min(FSpans[I].Stop, Int64(W + 1) * CellSize) -
        Max(FSpans[I].Start, Int64(W) * CellSize));
  if Length(FLongs) > 1 then
    SortByStart(FLongs, 0, High(FLongs));
  if Length(FWholes) > 1 then
    SortByStart(FWholes, 0, High(FWholes));
  W := 0;
  Count := 0;
  U.Start := 0;
  E := 0;
  L := 0;
  while U.Start < FSize do
  begin
    Limit := U.Start + Plain;
    I := E;
    repeat
      Next := FSize;
      if I < FStartCount then
        Next := FStarts[I].At;
      if (Next < Limit) and (I < FStartCount) then
      begin
        if Inside(Next) = 0 then
        begin
          if Next - U.Start >= Least then
          begin
            Stop := Next;
            break;
          end;
          if (FStarts[I].Kind <> dkDeflate) and (EndOf(Next) = 0) then
            Limit := Max(Limit, Next + Reach);
        end;
        Inc(I);
        continue;
      end;
      Stop := Min(Limit, FSize);
      Limit := Inside(Stop);
    until Limit = 0;
    U.Stop := Stop;
    // what it is: each byte is of the last thing that started before it
    FillChar(By, SizeOf(By), 0);
    U.Seen := [];
    K := dkRest;
    From := U.Start;
    Hold := 0;
    while (E < FStartCount) and (FStarts[E].At < Stop) do
    begin
      with FStarts[E] do
      begin
        Include(U.Seen, Kind);
        // in a bank, a bundle, a PNG: part of it
        if At >= Hold then
        begin
          if Hold > 0 then
            Take(Min(Hold, At))
          else
            Take(At);
          K := Kind;
          From := At;
          Hold := EndOf(At);
        end;
      end;
      Inc(E);
    end;
    if (Hold > 0) and (Hold < Stop) then
      Take(Hold)
    else
      Take(Stop);
    Best := dkRest;
    By[dkRest] := 0;
    for K := Succ(dkRest) to High(TDataKind) do
      if By[K] > By[Best] then
        Best := K;
    U.Kind := Best;
    while (L < Length(FLongs)) and (FLongs[L].Start < Stop) do
    begin
      U.Kind := dkLong;
      Inc(L);
    end;
    U.Whole := False;
    while (W < Length(FWholes)) and (FWholes[W].Start < Stop) do
    begin
      U.Whole := True;
      Inc(W);
    end;
    U.Known := 0;
    for I := U.Start div CellSize to (Stop - 1) div CellSize do
      Inc(U.Known, Min(FKnown[I], CellSize) * (Min(Stop, Int64(I + 1) *
        CellSize) - Max(U.Start, Int64(I) * CellSize)) div CellSize);
    if Count = Length(FUnits) then
      SetLength(FUnits, Max(256, Count * 2));
    FUnits[Count] := U;
    Inc(Count);
    U.Start := Stop;
  end;
  SetLength(FUnits, Count);
  FStarts := nil;
  FSpans := nil;
  FKnown := nil;
end;

function TSurvey.Sample(Kind: TDataKind; Budget, MostLong: Int64): TKindSample;
var
  Idx: TArray<Integer>;
  Taken: TArray<Boolean>;
  I, J, N, K, Count: Integer;
  Total, Known, Len: Int64;
  X: Double;

  // Only a large bank or bundle is cut: its codec takes it by parts.
  procedure Take(K: Integer);
  const
    Most = 40 * CellSize;
  var
    Q: TPiece;
    J: Integer;
  begin
    Q.Start := FUnits[K].Start;
    Q.Stop := FUnits[K].Stop;
    if not FUnits[K].Whole then
      Q.Stop := Min(Q.Stop, Q.Start + Most)
    else if Q.Stop - Q.Start > MostLong then
      exit;
    J := Length(Result.Pieces);
    while (J > 0) and (Result.Pieces[J - 1].Start > Q.Start) do
      Dec(J);
    Insert(Q, Result.Pieces, J);
    Result.Seen := Result.Seen + FUnits[K].Seen;
    Inc(Total, Q.Stop - Q.Start);
    Inc(Known, Min(FUnits[K].Known, Q.Stop - Q.Start));
    Inc(Count);
  end;

begin
  Result.Pieces := nil;
  Result.Stands := 0;
  Result.Seen := [];
  Result.Unknown := False;
  N := 0;
  SetLength(Idx, Length(FUnits));
  for I := 0 to High(FUnits) do
    if FUnits[I].Kind = Kind then
    begin
      Idx[N] := I;
      Inc(N);
      Inc(Result.Stands, FUnits[I].Stop - FUnits[I].Start);
    end;
  if N = 0 then
    exit;
  Total := 0;
  Known := 0;
  Count := 0;
  if Kind = dkLong then
  begin
    // the one of middle length first (the shortest of Timberborn's four gains
    // 15% unpacked, another 55%), then its neighbours, while they fit
    for I := 1 to N - 1 do
    begin
      K := Idx[I];
      Len := FUnits[K].Stop - FUnits[K].Start;
      J := I;
      while (J > 0) and (FUnits[Idx[J - 1]].Stop - FUnits[Idx[J - 1]].Start >
        Len) do
      begin
        Idx[J] := Idx[J - 1];
        Dec(J);
      end;
      Idx[J] := K;
    end;
    for I := 0 to 2 * N do
    begin
      J := N div 2 + IfThen(Odd(I), (I + 1) div 2, -(I div 2));
      if (J < 0) or (J >= N) then
        continue;
      Len := FUnits[Idx[J]].Stop - FUnits[Idx[J]].Start;
      if (Len <= MostLong) and ((Total = 0) or (Total + Len <= Budget)) then
        Take(Idx[J]);
    end;
  end
  else if Result.Stands <= Budget then
    for I := 0 to N - 1 do
      Take(Idx[I])
  else
  begin
    // the golden ratio's steps: any number of them is spread evenly
    SetLength(Taken, N);
    X := 0.5;
    for I := 1 to 4096 do
    begin
      // a few at least: one alone may be unlike the others
      if (Total >= Budget) and ((Count >= 3) or (Total >= 2 * Budget)) then
        break;
      K := Min(N - 1, Trunc(X * N));
      X := Frac(X + 0.6180339887498949);
      if Taken[K] then
        continue;
      Taken[K] := True;
      Take(Idx[K]);
    end;
  end;
  Result.Unknown := Known < Total - Total div 10;
end;

// H is of the last 64 bytes before At. Seen before, far back: a repeat. The
// place kept is the last one, as a compressor would take it.
procedure TSurvey.Mark(H: UInt64; At: Int64);
var
  I: Integer;
begin
  // zeros, or any run of one byte: the same hash at every byte
  if H = FLastMark then
    exit;
  FLastMark := H;
  Inc(FMarkCount);
  I := (H * UInt64($9E3779B97F4A7C15)) shr 42; // 22 bits: MaxMarks * 2
  while FMarks[I] <> 0 do
  begin
    if FMarks[I] = H then
    begin
      if At - FMarkAt[I] > FarFrom then
        Inc(FFar);
      FMarkAt[I] := At;
      exit;
    end;
    I := (I + 1) and (MaxMarks * 2 - 1);
  end;
  // never full: one place in two stays free (an input whose bytes give far
  // more marks than chance would stops adding)
  if FMarkCount < MaxMarks then
  begin
    FMarks[I] := H;
    FMarkAt[I] := At;
  end;
end;

function TSurvey.FarRepeats: Double;
begin
  if FMarkCount < 64 then
    exit(0);
  Result := FFar / FMarkCount;
end;

procedure TSurvey.Hit(Kind: TDataKind; At, Stop: Int64);
begin
  Stop := Min(Stop, FSize);
  if Stop > 0 then
    Span(At, Stop)
  // one of a kind in 64 KB is enough to know what is there
  else if (FLastAt[Kind] >= 0) and (At - FLastAt[Kind] < 65536) then
    exit;
  FLastAt[Kind] := At;
  if FStartCount = Length(FStarts) then
    SetLength(FStarts, Max(1024, FStartCount * 2));
  FStarts[FStartCount].Kind := Kind;
  FStarts[FStartCount].At := At;
  FStarts[FStartCount].Stop := Stop;
  Inc(FStartCount);
end;

// The first block of a deflate stream: a dynamic one, or a stored one (its
// length twice, the second time inverted).
function FirstBlock(P: PByte; Avail: Integer): Boolean;
begin
  if Avail < 6 then
    exit(False);
  if P[0] <= 1 then
    Result := (P[1] or P[2] <> 0) and (P[1] xor P[3] = $FF) and
      (P[2] xor P[4] = $FF)
  else
    Result := ((P[0] shr 1) and 3 = 2) and DynamicBlock(P, Avail);
end;

// Three MPEG audio layer III frames in a row start at P.
function MpegFrames(P: PByte; Avail: Integer): Boolean;
const
  Rate1: array [1 .. 14] of Integer = (32, 40, 48, 56, 64, 80, 96, 112, 128,
    160, 192, 224, 256, 320);
  Rate2: array [1 .. 14] of Integer = (8, 16, 24, 32, 40, 48, 56, 64, 80, 96,
    112, 128, 144, 160);
  Freq: array [0 .. 2] of Integer = (44100, 48000, 32000);
var
  I, N, B, F: Integer;
begin
  Result := False;
  I := 0;
  for N := 1 to 3 do
  begin
    // the same version, layer and frequency in all
    if (I + 4 > Avail) or (P[I] <> $FF) or (P[I + 1] <> P[1]) or
      ((P[I + 2] xor P[2]) and $0C <> 0) then
      exit;
    B := P[I + 2] shr 4;
    F := (P[I + 2] shr 2) and 3;
    if (B in [0, 15]) or (F = 3) then
      exit;
    if P[1] and 8 <> 0 then
      Inc(I, 144000 * Rate1[B] div Freq[F] + (P[I + 2] shr 1) and 1)
    else
      Inc(I, 144000 * Rate2[B] div Freq[F] + (P[I + 2] shr 1) and 1);
  end;
  Result := True;
end;

procedure TSurvey.Look(P: PByte; Avail: Integer; At: Int64);
var
  I, N: Integer;
  V, L: Int64;
  Q: TPiece;
begin
  case P[0] of
    $48, $58, $68, $78: // zlib
      if ((Integer(P[0]) shl 8 + P[1]) mod 31 = 0) and (P[1] and $20 = 0) and
        FirstBlock(P + 2, Avail - 2) then
      begin
        Hit(dkDeflate, At, 0);
        Follow(At, At + 2, 4);
      end;
    $1F: // gzip
      if (P[1] = $8B) and (P[2] = 8) and (P[3] < 32) and (Avail > 18) and
        (P[8] in [0, 2, 4]) and (P[9] in [0 .. 13, 255]) then
      begin
        I := 10;
        if P[3] and 4 <> 0 then
          Inc(I, 2 + P[10] + Integer(P[11]) shl 8);
        for N := 1 to 2 do
          if P[3] and (4 shl N) <> 0 then // name, comment
          begin
            while (I < Avail) and (P[I] <> 0) do
              Inc(I);
            Inc(I);
          end;
        if P[3] and 2 <> 0 then
          Inc(I, 2);
        // the header is proof enough for a fixed first block
        if (I < Avail) and (FirstBlock(P + I, Avail - I) or
          ((P[I] shr 1) and 3 = 1)) then
        begin
          Hit(dkDeflate, At, 0);
          Follow(At, At + I, 8);
        end;
      end;
    $50: // a deflated file of a zip
      if (P[1] = $4B) and (P[2] = 3) and (P[3] = 4) and (Avail > 30) and
        (P[8] = 8) and (P[9] = 0) then
      begin
        Hit(dkDeflate, At, 0);
        Follow(At, At + 30 + P[26] + Integer(P[27]) shl 8 + P[28] +
          Integer(P[29]) shl 8, 0);
      end;
    $89:
      if (P[1] = $50) and (P[2] = $4E) and (P[3] = $47) then
      begin
        Hit(dkImage, At, 0);
        Walk(wkPng, At);
      end;
    $FF:
      if (P[1] = $D8) and (P[2] = $FF) and
        (P[3] in [$C0 .. $C2, $C4, $DB, $DD, $E0 .. $EF, $FE]) and (Avail > 5) then
      begin
        // the first segment ends where another marker starts
        I := 4 + Integer(P[4]) shl 8 + P[5];
        if (I >= 8) and ((I + 1 >= Avail) and (P[3] in [$E0 .. $EF]) or
          (I + 1 < Avail) and (P[I] = $FF) and (P[I + 1] >= $C0)) then
        begin
          Hit(dkImage, At, 0);
          Walk(wkJpeg, At);
        end;
      end
      else if (P[1] in [$F2, $F3, $FA, $FB]) and MpegFrames(P, Avail) then
        Hit(dkAudio, At, 0);
    $46: // FSB5
      if (P[1] = $53) and (P[2] = $42) and (P[3] = $35) and (Avail >= 28) then
      begin
        L := Int64(60) + U32LE(P + 12) + U32LE(P + 16) + U32LE(P + 20);
        if At + L <= FSize then
          Hit(dkAudio, At, At + L);
      end;
    $52: // RIFF....WAVE
      if (Avail >= 12) and CompareMem(P, PAnsiChar('RIFF'), 4) and
        CompareMem(P + 8, PAnsiChar('WAVE'), 4) then
      begin
        // written to a pipe, its size is FFFFFFFF
        L := Int64(8) + U32LE(P + 4);
        if (L >= $7FFFFFFF) or (At + L > FSize) then
          L := 0;
        Hit(dkAudio, At, IfThen(L = 0, Int64(0), At + L));
        FLongest := Max(FLongest, L);
        if L > LongStream then
        begin
          Q.Start := At;
          Q.Stop := At + L;
          Insert(Q, FWholes, Length(FWholes));
        end;
      end;
    $4F: // OggS, the first page of a stream
      if (P[1] = $67) and (P[2] = $67) and (P[3] = $53) and (Avail > 5) and
        (P[4] = 0) and (P[5] and 2 <> 0) then
        Hit(dkAudio, At, 0);
    $66: // fLaC
      if (P[1] = $4C) and (P[2] = $61) and (P[3] = $43) and (Avail >= 8) and
        (P[4] and $7F = 0) and (P[5] = 0) and (P[6] = 0) and (P[7] = 34) then
        Hit(dkAudio, At, 0);
    $77: // wvpk
      if (P[1] = $76) and (P[2] = $70) and (P[3] = $6B) then
        Hit(dkAudio, At, 0);
    $28: // zstd
      if (P[1] = $B5) and (P[2] = $2F) and (P[3] = $FD) then
      begin
        Hit(dkOther, At, 0);
        Walk(wkZstd, At);
      end;
    $04: // lz4 frame
      if (P[1] = $22) and (P[2] = $4D) and (P[3] = $18) then
      begin
        Hit(dkOther, At, 0);
        Walk(wkLz4, At);
      end;
    $4C: // LZIP
      if (P[1] = $5A) and (P[2] = $49) and (P[3] = $50) then
        Hit(dkOther, At, 0);
    $55: // UnityFS: two versions as text, then the bundle's size
      if (Avail >= 64) and CompareMem(P, PAnsiChar('UnityFS'#0), 8) then
      begin
        I := 12;
        for N := 1 to 2 do
        begin
          while (I < 56) and (P[I] <> 0) do
            Inc(I);
          Inc(I);
        end;
        V := 0;
        if I + 8 <= Avail then
          for N := 0 to 7 do
            V := (V shl 8) or P[I + N];
        if (V < 32) or (V > FSize - At) then
          V := 0; // cut, or not a size
        Hit(dkUnity, At, IfThen(V = 0, Int64(0), At + V));
      end;
  end;
end;

procedure InitTables;
const
  // little-endian; Look checks the rest
  Starts: array [0 .. 16] of Word = ($8B1F, $4B50, $5089, $D8FF, $5346, $674F,
    $4C66, $7677, $B528, $2204, $5A4C, $6E55,
    $4952, $F2FF, $F3FF, $FAFF, $FBFF);
var
  I, J: Integer;
  S, Z: UInt64;
begin
  S := $79746F6F6C;
  for I := 0 to 255 do
  begin
    S := S + UInt64($9E3779B97F4A7C15);
    Z := S;
    Z := (Z xor (Z shr 30)) * UInt64($BF58476D1CE4E5B9);
    Z := (Z xor (Z shr 27)) * UInt64($94D049BB133111EB);
    Gear[I] := Z xor (Z shr 31);
  end;
  for I := 0 to High(Starts) do
    IsStart[Starts[I]] := True;
  // zlib: a method and window byte, and one that makes the pair whole
  for I := 0 to 255 do
    for J := 4 to 7 do
      if ((J shl 4 + 8) shl 8 + I) mod 31 = 0 then
        IsStart[J shl 4 + 8 + I shl 8] := True;
end;

initialization
  InitTables;

end.
