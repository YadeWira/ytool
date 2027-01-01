unit Utils;

{$POINTERMATH ON}

interface

uses
  WinArgs, // ParamStr keeps accents and ñ on Windows (0.9.9n)
  Threading, Cleanup, VolumeStream, SynCommons, lz4lib, lz4legacy, ZSTDLib, fphttpclient,
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFDEF UNIX}
  BaseUnix, Unix, Process,
{$ENDIF}
  SysUtils, DirUtils, Classes, SyncObjs, Math, Types,
  StrUtils, IniFiles, IOUtils,
  RTLConsts, TypInfo, Character, SysConst,
  Generics.Defaults, Generics.Collections;

procedure ShowMessage(Msg: string; Caption: string = '');
procedure WriteLine(S: String);
var
  // a folder or pattern given as input leaves this file out: the output,
  // when it is written inside what is being read ("ytool precomp * out.ytp");
  // also the parts out.ytp.001... an earlier -chunk left, and no other file
  DirInputExclude: String = '';
// Logical processors. FPC 3.2.2's CPUCount is 1 on Linux (not implemented
// there), which made "-t50p" (the default) one thread on every Linux machine.
function CPUCores: Integer;
function GetModuleName: string;
{$IFDEF UNIX}
procedure StartProcess(Proc: TProcess);
{$ENDIF}

type
  TInt8_BitCount = 1 .. 8;
  TInt8_BitIndex = 0 .. 7;
  TInt16_BitCount = 1 .. 16;
  TInt16_BitIndex = 0 .. 15;
  TInt32_BitCount = 1 .. 32;
  TInt32_BitIndex = 0 .. 31;
  TInt64_BitCount = 1 .. 64;
  TInt64_BitIndex = 0 .. 63;

function GetBits(Data: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount): Int64;
procedure SetBits(var Data: Int8; Value: Int8; Index: TInt8_BitIndex;
  Count: TInt8_BitCount); overload;
procedure SetBits(var Data: UInt8; Value: Int8; Index: TInt8_BitIndex;
  Count: TInt8_BitCount); overload;
procedure SetBits(var Data: Int16; Value: Int16; Index: TInt16_BitIndex;
  Count: TInt16_BitCount); overload;
procedure SetBits(var Data: UInt16; Value: Int16; Index: TInt16_BitIndex;
  Count: TInt16_BitCount); overload;
procedure SetBits(var Data: Int32; Value: Int32; Index: TInt32_BitIndex;
  Count: TInt32_BitCount); overload;
procedure SetBits(var Data: UInt32; Value: Int32; Index: TInt32_BitIndex;
  Count: TInt32_BitCount); overload;
procedure SetBits(var Data: Int64; Value: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount); overload;
procedure SetBits(var Data: UInt64; Value: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount); overload;

type
  TListEx<T> = class(TList<T>)
  private
    FIndex: Integer;
  public
    constructor Create(const AComparer: IComparer<T>); overload;
    procedure Delete(Index: Integer);
    function Get(var Value: T): Integer; overload;
    function Get(var Value: T; Index: Integer): Boolean; overload;
    property Index: Integer read FIndex write FIndex;
  end;

  TSOMethod = (MTF, Transpose, Count);

  TSOList = class(TObject)
  private type
    TSOInfo = record
      Value, Count: Integer;
    end;

    TSOInfoComparer = class(TComparer<TSOInfo>)
    public
      function Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TSOInfo): Integer; override;
    end;
  private
    FComparer: TSOInfoComparer;
    FList: TList<TSOInfo>;
    FSOMethod: TSOMethod;
    FIndex: Integer;
    function GetCount: Integer;
  public
    constructor Create(AValues: TArray<Integer>;
      ASOMethod: TSOMethod = TSOMethod.MTF);
    destructor Destroy; override;
    procedure Update(AValues: TArray<Integer>; Add: Boolean = False);
    procedure Add(Value: Integer);
    function Get(var Value: Integer): Integer;
    property Index: Integer read FIndex write FIndex;
    property Count: Integer read GetCount;
    property Method: TSOMethod read FSOMethod write FSOMethod;
  end;

  TNullStream = class(TStream)
  private
    FPosition, FSize: Int64;
  public
    constructor Create;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

  TArrayStream = class(TStream)
  private type
    _Stream = ^IStream;

    IStream = record
      Instance: TStream;
      Position, Size, MaxSize: Int64;
    end;
  private const
    FMaxStreamSize = $FFFFFFFFFF;
  protected
    function GetSize: Int64; override;
    procedure SetSize(NewSize: LongInt); override;
    procedure SetSize(const NewSize: Int64); override;
  private
    FStreams: TArray<IStream>;
    FPosition, FSize: Int64;
    FIndex, FCount: Integer;
    procedure FSetPos(APosition: Int64);
    procedure FSetSize(ASize: Int64);
    procedure FUpdateRead;
    procedure FUpdateWrite;
  public
    constructor Create;
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    procedure Clear;
    function Add(AStreamType: Pointer; MaxSize: Int64 = FMaxStreamSize)
      : Integer overload;
    function Add(AStream: TStream; MaxSize: Int64 = FMaxStreamSize)
      : Integer overload;
    procedure Update(Index: Integer; MaxSize: Int64);
    function MaxSize(Index: Integer): Int64;
    property Count: Integer read FCount;
  end;

  TMemoryStreamEx = class(TMemoryStream)
  private const
    FIncSize = $2000000;
  private
    FOwnMemory: Boolean;
    FMemory: Pointer;
    FMaxSize: NativeInt;
    FSize, FPosition: NativeInt;
    FCanAccess: Boolean;
    FAccessCount: Integer;
    FStep: NativeInt;
  public
    constructor Create(AOwnMemory: Boolean = True; const AMemory: Pointer = nil;
      AMaxSize: NativeInt = 0); overload;
    destructor Destroy; override;
    function GetSize: Int64; override;
    function GetPosition: Int64; override;
    procedure SetSize(const NewSize: Int64); override;
    procedure SetSize(NewSize: LongInt); override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    procedure Update(const AMemory: Pointer = nil; AMaxSize: NativeInt = 0);
    function Enter: Boolean;
    procedure Leave;
    // 0: grows by 32 MB. Otherwise by a quarter, in multiples of Step.
    property Step: NativeInt read FStep write FStep;
  end;

  TMemoryStreamEx2 = class(TMemoryStream)
  protected
    function Realloc(var NewCapacity: PtrInt): Pointer; override;
  end;

  TFileStreamEx = class(TStream)
  private
    FFileName: String;
    FViewSize: Integer;
    FStream: TFileStream;
    FPosition, FSize, FMaxSize: Int64;
    FMapPos, FMapSize: Int64;
{$IFDEF LINUX}
    FReserved: Int64;
    procedure Reserve(AEnd: Int64);
  private
{$ENDIF}
{$IFDEF MSWINDOWS}
    FSysInfo: TSystemInfo;
{$ENDIF}
    FAllocGranularity: NativeInt;
    FMapHandle: THandle;
    FMapLen: NativeInt;
    FMapBuffer: Pointer;
    function CalcPos(APos: Int64): Int64;
    function CalcSize(ASize: Int64): Int64;
    procedure IncSize(ANewSize: Int64);
    function DoMap(APosition: Int64): Boolean;
    procedure UnmapView;
    procedure CreateMapping;
    function MapView(APos, ASize: Int64): Pointer;
  public
    constructor Create(const AFileName: String; AViewSize: Integer = $400000);
    destructor Destroy; override;
    procedure SetSize(const NewSize: Int64); override;
    procedure SetSize(NewSize: LongInt); override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    function Map(APosition: Int64; ASize: NativeInt): Pointer;
    function CopyTo(Dest: TStream; Count: Int64 = 0): Int64;
    // a cancel's (Cleanup): unmaps the file and closes its handles, so that
    // Windows lets it be deleted. Only with the other threads stopped.
    procedure CleanupRelease;
    procedure Update;
    procedure Fill(Value: Byte; Count: Int64);
    property FileName: String read FFileName;
  end;

  TDirInputStream = class(TStream)
  protected type
    TInState = (iNone, iLength, iFilename, iSize, iData);
    TDirEntry = record
      Path: String;      // full path of the file; '' for an empty folder
      Name: String;      // relative name; an empty folder ends with PathDelim
    end;
  private
    FState: TInState;
    FPath: String;
    FBaseDir: String;
    FList: TArray<TDirEntry>;
    FIndex, FCount: Integer;
    FLength: Word;
    FBytes: TBytes;
    FStream: TFileStream;
    FPosition, FSize, FTotal, FRead: Int64;
  public
    constructor Create(const APath: String);
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    // every byte Read gives: each file's name and size, and its data
    property TotalSize: Int64 read FTotal;
    // after the end: TotalSize, unless a file changed meanwhile
    property BytesRead: Int64 read FRead;
    property FileCount: Integer read FCount;
    // the full path of each file
    function Files: TStringDynArray;
  end;

  TDirOutputStream = class(TStream)
  protected type
    TOutState = (oNone, oLength, oFilename, oSize, oData);
  private
    FState: TOutState;
    FPath: String;
    FLength: Word;
    FBytes: TBytes;
    FStream: TFileStreamEx;
    FPosition, FSize: Int64;
    FNames: TStringList;
    FName: String;
    FEntries: Integer;
    procedure MakeFolder(const Dir: String);
    procedure CheckWindowsName(const FileName: String);
  public
    constructor Create(const APath: String);
    destructor Destroy; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    // everything was written: an error if it ends in the middle of a file
    procedure Finish;
    // files and folders begun
    property Entries: Integer read FEntries;
  end;

  TDownloadStream = class(TStream)
  private const
    FChunkSize = 1048576;
  private
    FUrl: string;
    FMemoryStream: TMemoryStream;
    FSize, FPosition: Int64;
    FHTTPClient: TFPHTTPClient;
  public
    constructor Create(Url: string);
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

  TBufferedStream = class(TStream)
  protected
    function GetSize: Int64; override;
  private
    FSize: Int64;
    FReadMode: Boolean;
    FMemory: PByte;
    FBufferSize: Integer;
    FBufPos, FBufSize: Integer;
  public
    Instance: TStream;
    constructor Create(Stream: TStream; ReadMode: Boolean;
      BufferSize: Integer = 65536);
    destructor Destroy; override;
    function Read(var Buffer; Count: Integer): Integer; override;
    function Write(const Buffer; Count: Integer): Integer; override;
    procedure Flush;
    // forgets what is not written yet: its Instance takes no more
    procedure Discard;
  end;

  // A program run inside this process instead of being started: the same
  // command line, and the three handles it would have as stdin, stdout and
  // stderr (it closes them before returning, as a child process does when
  // it exits). Returns the program's exit code. srep's library (libsrep)
  // registers one; see RegisterInProcess.
  TInProcessRunner = function(const CommandLine, WorkDir: String;
    const Environment: TStringArray; InH, OutH, ErrH: THandle): Integer;

  TProcessStream = class(TStream)
  private
    FInput, FOutput, FError: TStream;
    FTask, FTask2: TTask;
    // in-process mode (a runner registered for FExecutable's name)
    FRunner: TInProcessRunner;
    FLibIn, FLibOut, FLibErr: THandle;
    FChildIn, FChildOut, FChildErr: THandle;
    FLibTask: TTask;
    FLibExit: Integer;
    FLibRunning: Boolean;
    FOutClosed: Boolean;
    FInputFailed: Boolean;
{$IFDEF MSWINDOWS}
    FProcessInfo: TProcessInformation;
    FStdinr, FStdinw: THandle;
    FStdoutr, FStdoutw: THandle;
    FStderrr, FStderrw: THandle;
{$ELSE}
    FProcess: TProcess;
{$ENDIF}
    FExecutable, FCommandLine: String;
    FWorkDir: String;
    FEnvironment: TStringArray;
    FInSize, FOutSize: Int64;
    FExitCode: Integer;
    function LibExecute: Boolean;
    procedure LibRunTask;
    procedure LibReadTask;
    procedure LibWriteTask;
    procedure LibErrorTask;
    function LibDone: Boolean;
    procedure LibFree;
    procedure ExecReadTask;
    procedure ExecWriteTask;
    procedure ExecErrorTask;
  public
    constructor Create(AExecutable, ACommandLine, AWorkDir: String;
      AInput: TStream = nil; AOutput: TStream = nil; AError: TStream = nil;
      const AEnvironment: TStringArray = nil);
    destructor Destroy; override;
    function Read(var Buffer; Count: LongInt): LongInt; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Execute: Boolean;
    procedure Wait;
    // Nobody will read what is left of its output: a program that still
    // writes gets an error instead of waiting for ever (Wait and Done do not
    // end while it does). For after an error.
    procedure CloseOutput;
    // after Done: what it wrote could not be stored (a full disk). Its exit
    // code can be 0 all the same
    function OutputFailed: Boolean;
    function Done: Boolean;
    function Running: Boolean;
    property InSize: Int64 read FInSize;
    property OutSize: Int64 read FOutSize;
    // a Write that the program did not take: it had ended, or closed its input
    property InputFailed: Boolean read FInputFailed;
    // The program's exit code, once Done returned; -1 before.
    property ExitCode: Integer read FExitCode;
  end;

  TStoreStream = class(TMemoryStreamEx)
  private
    FOnFull: TStreamProc;
  public
    constructor Create(ASize: NativeInt); overload;
    destructor Destroy; override;
    function Write(const Buffer; Count: Integer): Integer; override;
    procedure Flush;
    property OnFull: TStreamProc read FOnFull write FOnFull;
  end;

  TCacheCompression = (ccNone, ccLZ4, ccZSTD);

  TCacheReadStream = class(TStream)
  protected
    function FCallback(ASize: Int64): Boolean;
    procedure FOnFull(Stream: TStream);
  private const
    FBufferSize = $400000;
  private
    FSync: TSynLocker;
    FInput, FCache: TStream;
    FStorage1: TStoreStream;
    FStorage2: TMemoryStreamEx;
    FCompBuffer: Pointer;
    FCompBufferSize: Integer;
    FTask: TTask;
    FPosition1, FPosition2: Int64;
    FUsedSize, FMaxSize: Int64;
    FDone: Boolean;
    // what stopped the caching thread: raised again to whoever uses the stream
    FFailed: Boolean;
    FFailClass: ExceptClass;
    FFailMsg: String;
    FComp: TCacheCompression;
    FCCtx: ZSTD_CCtx;
    FDCtx: ZSTD_DCtx;
    FCached: Int64;
    procedure CacheMemory;
    procedure DoCache;
    procedure RaiseFailed;
  public
    constructor Create(Input, Cache: TStream;
      AComp: TCacheCompression = ccNone);
    destructor Destroy; override;
    function Read(var Buffer; Count: Integer): Integer; override;
    function Cached(Compressed: PInt64): Int64;
  end;

  TCacheWriteStream = class(TStream)
  protected
    procedure FOnFull(Stream: TStream);
  private const
    FBufferSize = $400000;
  private
    FSync: TSynLocker;
    FOutput, FCache: TStream;
    FBuffer: Pointer;
    FStorage: TStoreStream;
    FCompBuffer: Pointer;
    FCompBufferSize: Integer;
    FTask: TTask;
    FPosition1, FPosition2: Int64;
    FUsedSize, FMaxSize: Int64;
    FDone: Boolean;
    // what stopped the caching thread: raised again to whoever uses the stream
    FFailed: Boolean;
    FFailClass: ExceptClass;
    FFailMsg: String;
    FComp: TCacheCompression;
    FCCtx: ZSTD_CCtx;
    FDCtx: ZSTD_DCtx;
    FCached: Int64;
    procedure CacheMemory;
    procedure DoCache;
    procedure RaiseFailed;
  public
    constructor Create(Output, Cache: TStream;
      AComp: TCacheCompression = ccNone);
    destructor Destroy; override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    // writes what is left and raises the error there was, if any. To be called
    // before Free, which cannot tell
    procedure Finish;
    function Cached(Compressed: PInt64): Int64;
  end;

  TDataStore = class(TObject)
  public
    function Slot(Index: Integer): TMemoryStream; virtual; abstract;
    function Position(Index: Integer): Int64; virtual; abstract;
    function Size(Index: Integer): NativeInt; virtual; abstract;
    function ActualSize(Index: Integer): NativeInt; virtual; abstract;
    function Slots: NativeInt; virtual; abstract;
    function Done: Boolean; virtual; abstract;
  end;

  TDataStore1 = class(TDataStore)
  private const
    FBufferSize = 65536;
  private
    FSync: TSynLocker;
    FInput: TStream;
    FTemp: TFileStreamEx;
    // what stopped a Read from storing what it had taken from FInput. The
    // codec that asked for it may go on; the run may not (0.9.9ah: with the
    // temporary folder full, the .ytp lacked those bytes and it ended with 0)
    FError: String;
    FTempFile: String;
    FTempPos: Int64;
    // what LoadEx took since the round began, of what follows the memory
    FTaken: Int64;
    FBuffer: array [0 .. FBufferSize - 1] of Byte;
    FDynamic: Boolean;
    FIndex: Integer;
    FSlots, FSize: NativeInt;
    FMemPtr: Pointer;
    FMemStm: TMemoryStreamEx;
    FMemData: TArray<TMemoryStreamEx>;
    FPositions: TArray<Int64>;
    FDone, FFirstRead, FLastRead: Boolean;
  public
    constructor Create(AInput: TStream; ADynamic: Boolean;
      ASlots, ASize: NativeInt; ATempFile: String = '');
    destructor Destroy; override;
    procedure ChangeInput(AInput: TStream);
    function Read(Index: Integer; Position: NativeInt; var Buffer;
      Count: Integer): Integer;
    function Slot(Index: Integer): TMemoryStream; override;
    function Position(Index: Integer): Int64; override;
    function Size(Index: Integer): NativeInt; override;
    function ActualSize(Index: Integer): NativeInt; override;
    function Slots: NativeInt; override;
    function Done: Boolean; override;
    procedure Load;
    procedure LoadEx;
  private
    procedure DoLoadEx;
    function TempRead(Count: Integer): Integer;
  public
  end;

  TDataStore2 = class(TDataStore)
  private
    FSlots: NativeInt;
    FMemData: TArray<TMemoryStream>;
    FPositions, FSizes: TArray<Int64>;
  public
    constructor Create(ASlots: NativeInt);
    destructor Destroy; override;
    function Slot(Index: Integer): TMemoryStream; override;
    function Position(Index: Integer): Int64; override;
    function Size(Index: Integer): NativeInt; override;
    function ActualSize(Index: Integer): NativeInt; override;
    function Slots: NativeInt; override;
    function Done: Boolean; override;
    procedure Load(Index: Integer; Memory: Pointer; Size: Integer);
    procedure Reset(Index: Integer);
  end;

  TDataManager = class(TObject)
  private type
    PBlockInfo = ^TBlockInfo;

    TBlockInfo = record
      ID: Integer;
      Position: Int64;
      CurrSize, FullSize: Integer;
      Count: Integer;
    end;
  private
    FSearchList: TArray<TBlockInfo>;
    FStream: TStream;
    FStreamPos, FStreamSize: Int64;
  public
    constructor Create(AStream: TStream);
    destructor Destroy; override;
    procedure Add(ID: Integer; Size: Integer;
      Count: Integer = Integer.MaxValue);
    procedure Write(ID: Integer; Buffer: Pointer; Size: Integer);
    procedure CopyData(ID: Integer; Stream: TStream); overload;
    function CopyData(ID: Integer; Data: Pointer): Integer; overload;
    procedure Update(ID: Integer; Count: Integer);
    procedure Reset(ID: Integer);
  end;

  TArgParser = class(TObject)
  private
    FArgs: TStringDynArray;
    function Owns(const Arg, Parameter: String): Boolean;
  public
    constructor Create(Arguments: TStringDynArray);
    destructor Destroy; override;
    procedure Add(Arguments: String);
    function AsString(Parameter: String; Index: Integer = 0;
      Default: String = ''): String;
    function AsInteger(Parameter: String; Index: Integer = 0;
      Default: Integer = 0): Integer;
    function AsFloat(Parameter: String; Index: Integer = 0;
      Default: Single = 0.00): Single;
    function AsBoolean(Parameter: String; Index: Integer = 0;
      Default: Boolean = False): Boolean;
  end;

  TDynamicEntropy = class(TObject)
  private
    FFirstBytes: TBytes;
    FFirstBytesPos: Integer;
    FEntropy: Single;
    FIndex, FRange: Integer;
    F1: array [0 .. 255] of Integer;
    F2: array of Byte;
    F3: array of Single;
  public
    constructor Create(ARange: Integer);
    destructor Destroy; override;
    procedure Reset;
    function Value: Single;
    procedure AddByte(AByte: Byte);
    procedure AddData(AData: Pointer; Size: Integer);
    property Range: Integer read FRange;
  end;

  PExecOutput = ^TExecOutput;
  TExecOutput = procedure(Instance: IntPtr; const Buffer: Pointer;
    Size: Integer);
  { FPC 3.2.2 doesn't have function references (TFunc); the only non-nil
    callback used is a method (TCacheReadStream.FCallback), hence "of object". }
  TCopyCallback = function(ASize: Int64): Boolean of object;

{ Compatibility shim for Delphi's atomic intrinsics on top of FPC's InterLocked*.
  AtomicIncrement/Decrement return the NEW value; AtomicExchange returns the OLD one. }
function AtomicIncrement(var Target: longint): longint; overload;
function AtomicIncrement(var Target: Int64): Int64; overload;
function AtomicIncrement(var Target: longint; const Value: longint): longint; overload;
function AtomicIncrement(var Target: Int64; const Value: Int64): Int64; overload;
function AtomicDecrement(var Target: longint): longint; overload;
function AtomicDecrement(var Target: Int64): Int64; overload;
function AtomicDecrement(var Target: longint; const Value: longint): longint; overload;
function AtomicDecrement(var Target: Int64; const Value: Int64): Int64; overload;
function AtomicExchange(var Target: longint; const Value: longint): longint; overload;
function AtomicExchange(var Target: Int64; const Value: Int64): Int64; overload;

function CRC32(CRC: longword; buf: PByte; len: cardinal): longword;
function Hash32(CRC: longword; buf: PByte; len: cardinal): longword;

procedure XORBuffer(InBuff: PByte; InSize: Integer; KeyBuff: PByte;
  KeySize: Integer);

function GenerateGUID: string;

function CalculateEntropy(Buffer: Pointer; BufferSize: Integer): Single;

function CopyStream(AStream1, AStream2: TStream; ASize: Int64 = Int64.MaxValue;
  ACallback: TCopyCallback = nil): Int64;
procedure CopyStreamEx(AStream1, AStream2: TStream; ASize: Int64;
  ACallback: TCopyCallback = nil);

function EndianSwap(A: Single): Single; overload;
function EndianSwap(A: double): double; overload;
function EndianSwap(A: Int64): Int64; overload;
function EndianSwap(A: UInt64): UInt64; overload;
function EndianSwap(A: Int32): Int32; overload;
function EndianSwap(A: UInt32): UInt32; overload;
function EndianSwap(A: Int16): Int16; overload;
function EndianSwap(A: UInt16): UInt16; overload;

function BinarySearch(SrcMem: Pointer; SrcPos, SrcSize: NativeInt;
  SearchMem: Pointer; SearchSize: NativeInt; var ResultPos: NativeInt): Boolean;
function BinarySearch2(SrcMem: Pointer; SrcPos, SrcSize: NativeInt;
  SearchMem: Pointer; SearchSize: NativeInt; var ResultPos: NativeInt): Boolean;
procedure ReverseBytes(Source, Dest: Pointer; Size: NativeInt);

function EncodePatch(OldBuff: Pointer; OldSize: Integer; NewBuff: Pointer;
  NewSize: Integer; PatchBuff: Pointer; PatchSize: Integer): Integer;
function DecodePatch(PatchBuff: Pointer; PatchSize: Integer; OldBuff: Pointer;
  OldSize: Integer; NewBuff: Pointer; NewSize: Integer): Integer;
function CloseValues(Value, Min, Max: Integer): TArray<Integer>;

function CompareSize(Original, New, Current: Int64): Boolean;

function GetIniString(Section, Key, Default, FileName: string): string;
  overload;
function GetIniString(Section, Key, Default: string; Ini: TMemIniFile)
  : string; overload;
procedure SetIniString(Section, Key, Value, FileName: string); overload;
procedure SetIniString(Section, Key, Value: string; Ini: TMemIniFile); overload;
function DecodeStr(str, Dec: string; Count: Integer = Integer.MaxValue - 1)
  : TStringDynArray;
function AnsiDecodeStr(str, Dec: Ansistring): TArray<Ansistring>;
function GetStr(Input: Pointer; MaxLength: Integer; var outStr: string)
  : Integer;
function IndexTextA(AText: PAnsiChar;
  const AValues: array of PAnsiChar): Integer;
function IndexTextW(AText: PWideChar;
  const AValues: array of PWideChar): Integer;
function CaseStr(AIndex: Integer; const AValues: array of String): String;
function CaseInt(AIndex: Integer; const AValues: array of Integer): Integer;

procedure Relocate(AMemory: PByte; ASize: NativeInt; AFrom, ATo: NativeInt);
  deprecated;

function ConvertToBytes(S: string): Int64;
function ConvertToThreads(S: string): Integer;
function ConvertKB2TB(Value: Int64): string;

function BoolArray(const Bool: TArray<Boolean>; Value: Boolean): Boolean;
// codec X of a module is there: X comes from a stream's Option, 3 bits of the
// .ytp, and a damaged one can name a codec the module does not have
function CodecReady(const Available: TArray<Boolean>; X: Integer): Boolean;

function GetUsedProcessMemory(hProcess: THandle): Int64;
function GetFreeSystemMemory: Int64;
function GetUsedSystemMemory: Int64;
function GetTotalSystemMemory: Int64;

function FileSize(const AFileName: string): Int64;
{$IFDEF MSWINDOWS}
// 0.9.9n: CreateProcess with the command line and folder in UTF-8, as every
// name here is (see WinArgs): the ANSI one turned an accent or ñ in a path
// (srep.exe's folder, a temporary file under C:\Users\Sebastián) into
// another name. StartupInfo is the ANSI record: the wide one has the same
// layout, and its strings are not used here.
function CreateProcessU(const CmdLine: String; Inherit: BOOL; Flags: DWORD;
  Env: Pointer; WorkDir: PChar; var SI: TStartupInfo;
  var PI: TProcessInformation): BOOL;
{$ENDIF}
function GetFileList(const APath: TArray<string>; SubDir: Boolean = True)
  : TArray<string>;
function SafeRelativeName(const Name: String): String;
procedure FileReadBuffer(Handle: THandle; var Buffer; Count: NativeInt);
procedure FileWriteBuffer(Handle: THandle; const Buffer; Count: NativeInt);
procedure CloseHandleEx(var Handle: THandle);
function ExpandPath(const AFileName: string;
  AFullPath: Boolean = False): String;

function Exec(Executable, CommandLine, WorkDir: string): Boolean;
function ExecStdin(Executable, CommandLine, WorkDir: string; InBuff: Pointer;
  InSize: Integer): Boolean overload;
function ExecStdin(Executable, CommandLine, WorkDir: string; InStream: TStream)
  : Boolean overload;
function ExecStdout(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  Output: TExecOutput): Boolean;
function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InBuff: Pointer; InSize: Integer; Output: TExecOutput): Boolean overload;
function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InStream: TStream; Output: TExecOutput): Boolean overload;
function GetCmdStr(CommandLine: String; Index: Integer;
  KeepQuotes: Boolean = False): string;
function GetCmdCount(CommandLine: String): Integer;

// From now on, a TProcessStream for a program with one of these file names
// runs Runner in this process instead of starting the program.
procedure RegisterInProcess(const ExeNames: array of String;
  Runner: TInProcessRunner);

implementation

function FindInProcess(const Executable: String): TInProcessRunner; forward;

{$IFDEF UNIX}
var
  SpawnLock: TCriticalSection;

// Every child process ytool starts goes through here. TProcess leaves the
// parent's ends of its pipes inheritable, so a process started by one worker
// thread kept a copy of the stdin pipe of a process another worker had just
// started: that one never saw the end of its input, and both waited forever
// (an <stdin>/<stdout> plugin codec at -t4 hung). Starting them one at a time
// and marking the parent's ends close-on-exec before the next start keeps
// each pipe in the one process it belongs to.
procedure StartProcess(Proc: TProcess);

  procedure NoInherit(S: THandleStream);
  begin
    if Assigned(S) then
      FpFcntl(S.Handle, F_SETFD, 1); // FD_CLOEXEC
  end;

begin
  SpawnLock.Acquire;
  try
    Proc.Execute;
    if poUsePipes in Proc.Options then
    begin
      NoInherit(Proc.Input);
      NoInherit(Proc.Output);
      if not(poStderrToOutPut in Proc.Options) then
        NoInherit(Proc.Stderr);
    end;
  finally
    SpawnLock.Release;
  end;
end;
{$ENDIF}

function GetBits(Data: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount): Int64;
begin
  Result := (Data shr Index) and ((1 shl Count) - 1);
end;

procedure SetBits(var Data: Int8; Value: Int8; Index: TInt8_BitIndex;
  Count: TInt8_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: UInt8; Value: Int8; Index: TInt8_BitIndex;
  Count: TInt8_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: Int16; Value: Int16; Index: TInt16_BitIndex;
  Count: TInt16_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: UInt16; Value: Int16; Index: TInt16_BitIndex;
  Count: TInt16_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: Int32; Value: Int32; Index: TInt32_BitIndex;
  Count: TInt32_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: UInt32; Value: Int32; Index: TInt32_BitIndex;
  Count: TInt32_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: Int64; Value: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

procedure SetBits(var Data: UInt64; Value: Int64; Index: TInt64_BitIndex;
  Count: TInt64_BitCount);
var
  I: Integer;
begin
  I := Index + Count;
  if Index > 0 then
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index) or GetBits(Data, 0, Index)
  else
    Data := (GetBits(Data, I, Data.Size * 8 - I) shl I) or
      (GetBits(Value, 0, Count) shl Index);
end;

function AtomicIncrement(var Target: longint): longint;
begin
  Result := InterLockedIncrement(Target);
end;

{$IFNDEF CPU64}
{ FPC's System unit has no InterLocked*64 on i386 at all, and the MSVC-style
  names (InterlockedIncrement64 etc.) aren't real kernel32 exports either --
  only InterlockedCompareExchange64 genuinely is (confirmed: links AND runs;
  the others link but the process fails to start, STATUS_DLL_NOT_FOUND,
  since they're MSVC compiler intrinsics, not actual DLL symbols). Every
  Int64 atomic op below is built as a compare-and-swap retry loop on top of
  that one real primitive. }
{$IFDEF MSWINDOWS}
function Win32InterlockedCompareExchange64(var Destination: Int64;
  Exchange, Comparand: Int64): Int64; stdcall;
  external 'kernel32' name 'InterlockedCompareExchange64';
{$ELSE}
{ Linux i386: no kernel32, so the same primitive straight from the CPU
  (lock cmpxchg8b, Pentium and later). Returns the value Destination had. }
{$ASMMODE INTEL}
function Win32InterlockedCompareExchange64(var Destination: Int64;
  Exchange, Comparand: Int64): Int64; stdcall; assembler; nostackframe;
asm
  push ebx
  push edi
  mov edi, [esp + 12]
  mov ebx, [esp + 16]
  mov ecx, [esp + 20]
  mov eax, [esp + 24]
  mov edx, [esp + 28]
  lock cmpxchg8b [edi]
  pop edi
  pop ebx
  ret 20
end;
{$ENDIF}
{$ENDIF}

function AtomicIncrement(var Target: Int64): Int64;
{$IFDEF CPU64}
begin
  Result := InterLockedIncrement64(Target);
end;
{$ELSE}
var
  OldVal: Int64;
begin
  repeat
    OldVal := Target;
    Result := OldVal + 1;
  until Win32InterlockedCompareExchange64(Target, Result, OldVal) = OldVal;
end;
{$ENDIF}

function AtomicIncrement(var Target: longint; const Value: longint): longint;
begin
  Result := InterLockedExchangeAdd(Target, Value) + Value;
end;

function AtomicIncrement(var Target: Int64; const Value: Int64): Int64;
{$IFDEF CPU64}
begin
  Result := InterLockedExchangeAdd64(Target, Value) + Value;
end;
{$ELSE}
var
  OldVal: Int64;
begin
  repeat
    OldVal := Target;
    Result := OldVal + Value;
  until Win32InterlockedCompareExchange64(Target, Result, OldVal) = OldVal;
end;
{$ENDIF}

function AtomicDecrement(var Target: longint): longint;
begin
  Result := InterLockedDecrement(Target);
end;

function AtomicDecrement(var Target: Int64): Int64;
{$IFDEF CPU64}
begin
  Result := InterLockedDecrement64(Target);
end;
{$ELSE}
var
  OldVal: Int64;
begin
  repeat
    OldVal := Target;
    Result := OldVal - 1;
  until Win32InterlockedCompareExchange64(Target, Result, OldVal) = OldVal;
end;
{$ENDIF}

function AtomicDecrement(var Target: longint; const Value: longint): longint;
begin
  Result := InterLockedExchangeAdd(Target, -Value) - Value;
end;

function AtomicDecrement(var Target: Int64; const Value: Int64): Int64;
{$IFDEF CPU64}
begin
  Result := InterLockedExchangeAdd64(Target, -Value) - Value;
end;
{$ELSE}
var
  OldVal: Int64;
begin
  repeat
    OldVal := Target;
    Result := OldVal - Value;
  until Win32InterlockedCompareExchange64(Target, Result, OldVal) = OldVal;
end;
{$ENDIF}

function AtomicExchange(var Target: longint; const Value: longint): longint;
begin
  Result := InterLockedExchange(Target, Value);
end;

function AtomicExchange(var Target: Int64; const Value: Int64): Int64;
{$IFDEF CPU64}
begin
  Result := InterLockedExchange64(Target, Value);
end;
{$ELSE}
var
  OldVal: Int64;
begin
  repeat
    OldVal := Target;
  until Win32InterlockedCompareExchange64(Target, Value, OldVal) = OldVal;
  Result := OldVal;
end;
{$ENDIF}

procedure ShowMessage(Msg: string; Caption: string = '');
begin
{$IFDEF MSWINDOWS}
  MessageBox(0, PChar(Msg), PChar(Caption), MB_OK or MB_TASKMODAL);
{$ELSE}
  if Caption <> '' then
    WriteLn(ErrOutput, Caption, ': ', Msg)
  else
    WriteLn(ErrOutput, Msg);
{$ENDIF}
end;

{$IFDEF LINUX}
function libc_sysconf(name: LongInt): PtrInt; cdecl; external 'c' name 'sysconf';
{$ENDIF}

function CPUCores: Integer;
begin
{$IFDEF LINUX}
  Result := libc_sysconf(84);   // _SC_NPROCESSORS_ONLN
{$ELSE}
  Result := CPUCount;
{$ENDIF}
  if Result < 1 then
    Result := 1;
end;

procedure WriteLine(S: String);
begin
  // WriteConsole(GetStdHandle(STD_ERROR_HANDLE),...) required a real console
  // handle; over SSH without a pty (or with stdout/stderr redirected to a
  // file/pipe) that handle is a pipe/file and WriteConsole failed silently
  // (no exception, no output, exit 0). WriteLn(ErrOutput,...) is just as
  // valid with a real console and also works redirected -> same path as Unix.
  WriteLn(ErrOutput, S);
  // FPC's ErrOutput is a threadvar with its own buffer per thread, flushed
  // only at a line end on a terminal. Redirected, the main thread's lines sat
  // in its buffer until exit and came out after the stats thread's.
  Flush(ErrOutput);
end;

function GetModuleName: string;
{$IFDEF MSWINDOWS}
// 0.9.9n: the wide one, in UTF-8 like every name here (see WinArgs): the
// ANSI one gave "?" for an accent or ñ in ytool's folder, and the plugins
// next to it were not found
var
  szFileName: array [0 .. 32767] of WideChar;
  N: DWORD;
  W: UnicodeString;
begin
  N := GetModuleFileNameW(hInstance, @szFileName[0], Length(szFileName));
  SetString(W, PWideChar(@szFileName[0]), N);
  Result := UTF8Encode(W);
end;
{$ELSE}
begin
  Result := ParamStr(0);
end;
{$ENDIF}

constructor TListEx<T>.Create(const AComparer: IComparer<T>);
begin
  inherited Create(AComparer);
end;

procedure TListEx<T>.Delete(Index: Integer);
begin
  inherited Delete(Index);
  if (Index < FIndex) then
    Dec(FIndex);
end;

function TListEx<T>.Get(var Value: T): Integer;
begin
  Result := -1;
  if (InRange(FIndex, 0, Pred(Count)) = False) or (Count <= 0) then
    exit;
  Value := Self[FIndex];
  Result := FIndex;
  Inc(FIndex);
end;

function TListEx<T>.Get(var Value: T; Index: Integer): Boolean;
begin
  Result := False;
  if (InRange(Index, 0, Pred(Count)) = False) or (Count <= 0) then
    exit;
  Value := Self[Index];
  Result := True;
end;

constructor TSOList.Create(AValues: TArray<Integer>; ASOMethod: TSOMethod);
var
  I: Integer;
  FInfo: TSOInfo;
begin
  inherited Create;
  FComparer := TSOInfoComparer.Create;
  FList := TList<TSOInfo>.Create(FComparer);
  FList.Count := Length(AValues);
  for I := 0 to FList.Count - 1 do
  begin
    FInfo.Value := AValues[Low(AValues) + I];
    FInfo.Count := 0;
    FList[I] := FInfo;
  end;
  FSOMethod := ASOMethod;
  FIndex := 0;
end;

destructor TSOList.Destroy;
begin
  FList.Free;
  inherited Destroy;
end;

function TSOList.TSOInfoComparer.Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TSOInfo): Integer;
begin
  Result := Right.Count - Left.Count;
end;

procedure TSOList.Update(AValues: TArray<Integer>; Add: Boolean);
var
  I: Integer;
  FInfo: TSOInfo;
begin
  if not Add then
    FList.Count := Length(AValues);
  for I := Low(AValues) to High(AValues) do
  begin
    FInfo.Value := AValues[I];
    FInfo.Count := 0;
    if Add then
      FList.Add(FInfo)
    else
      FList[I] := FInfo;
  end;
  FIndex := 0;
end;

function TSOList.Get(var Value: Integer): Integer;
begin
  Result := -1;
  if (InRange(FIndex, 0, Pred(Count)) = False) or (Count <= 0) then
    exit;
  try
    Value := FList[FIndex].Value;
    Result := FIndex;
    Inc(FIndex);
  except
  end;
end;

procedure TSOList.Add(Value: Integer);
var
  I: Integer;
  FInfo: TSOInfo;
begin
  case FSOMethod of
    TSOMethod.MTF:
      for I := 0 to FList.Count - 1 do
        if FList[I].Value = Value then
        begin
          FList.Move(I, 0);
          break;
        end;
    TSOMethod.Transpose:
      for I := 1 to FList.Count - 1 do
        if FList[I].Value = Value then
        begin
          FList.Move(I, I - 1);
          break;
        end;
    TSOMethod.Count:
      for I := 0 to FList.Count - 1 do
        if FList[I].Value = Value then
        begin
          FInfo := FList[I];
          Inc(FInfo.Count);
          FList[I] := FInfo;
          FList.Sort;
          break;
        end;
  end;
end;

function TSOList.GetCount: Integer;
begin
  Result := FList.Count;
end;

constructor TNullStream.Create;
begin
  inherited Create;
  FPosition := 0;
  FSize := 0;
end;

function TNullStream.Read(var Buffer; Count: LongInt): LongInt;
begin
  Inc(FPosition, Count);
  Result := Count;
end;

function TNullStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  Inc(FPosition, Count);
  if FSize < FPosition then
    FSize := FPosition;
  Result := Count;
end;

function TNullStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  case Origin of
    soBeginning:
      FPosition := Offset;
    soCurrent:
      Inc(FPosition, Offset);
    soEnd:
      FPosition := FSize + Offset;
  end;
  Result := Position;
end;

constructor TArrayStream.Create;
begin
  inherited Create;
  Clear;
end;

destructor TArrayStream.Destroy;
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do
    FStreams[I].Instance.Free;
  Clear;
  inherited Destroy;
end;

procedure TArrayStream.FSetPos(APosition: Int64);
var
  I: Integer;
  LPosition, LSize: Int64;
  B: Boolean;
begin
  FIndex := 0;
  LPosition := 0;
  LSize := 0;
  B := False;
  for I := 0 to FCount - 1 do
  begin
    FStreams[I].Position := Min(FStreams[I].Size, Max(0, APosition - LSize));
    FStreams[I].Instance.Position := FStreams[I].Position;
    if (B = False) and (APosition <= LSize + FStreams[I].Size) then
    begin
      FIndex := I;
      B := True;
    end;
    Inc(LPosition, FStreams[I].Position);
    Inc(LSize, FStreams[I].Size);
  end;
  FPosition := LPosition;
end;

procedure TArrayStream.FSetSize(ASize: Int64);
var
  I: Integer;
  LSize: Int64;
begin
  LSize := 0;
  for I := 0 to FCount - 1 do
  begin
    FStreams[I].Size := Min(FStreams[I].MaxSize, Max(0, ASize - LSize));
    FStreams[I].Instance.Size := FStreams[I].Size;
    Inc(LSize, FStreams[I].Size);
  end;
  FSize := LSize;
end;

procedure TArrayStream.FUpdateRead;
begin
  if FStreams[FIndex].Position = FStreams[FIndex].Size then
  begin
    while Succ(FIndex) < FCount do
    begin
      Inc(FIndex);
      FStreams[FIndex].Instance.Position := 0;
      FStreams[FIndex].Position := 0;
      if FStreams[FIndex].Position < FStreams[FIndex].Size then
        break;
    end;
  end;
end;

procedure TArrayStream.FUpdateWrite;
begin
  if FStreams[FIndex].Position = FStreams[FIndex].MaxSize then
  begin
    while Succ(FIndex) < FCount do
    begin
      Inc(FIndex);
      FStreams[FIndex].Instance.Position := 0;
      FStreams[FIndex].Position := 0;
      if FStreams[FIndex].Position < FStreams[FIndex].MaxSize then
        break;
    end;
  end;
end;

function TArrayStream.GetSize: Int64;
begin
  Result := FSize;
end;

procedure TArrayStream.SetSize(NewSize: LongInt);
begin
  SetSize(Int64(NewSize));
end;

procedure TArrayStream.SetSize(const NewSize: Int64);
begin
  FSetSize(NewSize);
  FSize := NewSize;
  if FPosition > NewSize then
    Seek(0, soEnd);
end;

function TArrayStream.Read(var Buffer; Count: LongInt): LongInt;
var
  LCount: Int64;
begin
  Result := 0;
  if FCount = 0 then
    exit;
  FUpdateRead;
  LCount := Min(FStreams[FIndex].Size - FStreams[FIndex].Position,
    Int64(Count));
  Result := FStreams[FIndex].Instance.Read(Buffer, LCount);
  Inc(FStreams[FIndex].Position, Result);
  Inc(FPosition, Result);
end;

function TArrayStream.Write(const Buffer; Count: LongInt): LongInt;
var
  LCount: Int64;
begin
  Result := 0;
  if FCount = 0 then
    exit;
  FUpdateWrite;
  LCount := Min(FStreams[FIndex].MaxSize - FStreams[FIndex].Position,
    Int64(Count));
  Result := FStreams[FIndex].Instance.Write(Buffer, LCount);
  Inc(FStreams[FIndex].Position, Result);
  FStreams[FIndex].Size := Max(FStreams[FIndex].Position,
    FStreams[FIndex].Size);
  Inc(FPosition, Result);
  FSize := Max(FPosition, FSize);
end;

function TArrayStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  case Origin of
    soBeginning:
      FPosition := Offset;
    soCurrent:
      Inc(FPosition, Offset);
    soEnd:
      FPosition := FSize + Offset;
  end;
  FSetPos(FPosition);
  Result := FPosition;
end;

procedure TArrayStream.Clear;
begin
  SetLength(FStreams, 0);
  FPosition := 0;
  FSize := 0;
  FIndex := 0;
  FCount := 0;
end;

function TArrayStream.Add(AStreamType: Pointer; MaxSize: Int64): Integer;
var
  LTypeData: PTypeData;
begin
  Result := FCount;
  Inc(FCount);
  SetLength(FStreams, FCount);
  LTypeData := GetTypeData(AStreamType);
  FStreams[Pred(FCount)].Instance := TStream(LTypeData^.ClassType.Create);
  FStreams[Pred(FCount)].Instance.Position := 0;
  FStreams[Pred(FCount)].Instance.Size := 0;
  FStreams[Pred(FCount)].Position := 0;
  FStreams[Pred(FCount)].Size := 0;
  FStreams[Pred(FCount)].MaxSize := EnsureRange(MaxSize, 0, FMaxStreamSize);
end;

function TArrayStream.Add(AStream: TStream; MaxSize: Int64): Integer;
begin
  Result := FCount;
  Inc(FCount);
  SetLength(FStreams, FCount);
  FStreams[Pred(FCount)].Instance := AStream;
  FStreams[Pred(FCount)].Instance.Position := 0;
  FStreams[Pred(FCount)].Instance.Size := 0;
  FStreams[Pred(FCount)].Position := 0;
  FStreams[Pred(FCount)].Size := 0;
  FStreams[Pred(FCount)].MaxSize := EnsureRange(MaxSize, 0, FMaxStreamSize);
end;

procedure TArrayStream.Update(Index: Integer; MaxSize: Int64);
begin
  if FStreams[Index].Size < MaxSize then
    FStreams[Index].MaxSize := MaxSize;
end;

function TArrayStream.MaxSize(Index: Integer): Int64;
begin
  Result := FStreams[Index].MaxSize;
end;

constructor TMemoryStreamEx.Create(AOwnMemory: Boolean; const AMemory: Pointer;
  AMaxSize: NativeInt);
begin
  inherited Create;
  FOwnMemory := AOwnMemory;
  FMemory := AMemory;
  SetPointer(FMemory, 0);
  FMaxSize := AMaxSize;
  FPosition := 0;
  FSize := 0;
  FCanAccess := True;
  FAccessCount := 0;
end;

destructor TMemoryStreamEx.Destroy;
begin
  SetPointer(nil, 0);
  if FOwnMemory then
    FreeMemory(FMemory);
  inherited Destroy;
end;

function TMemoryStreamEx.GetSize: Int64;
begin
  Result := FSize;
end;

function TMemoryStreamEx.GetPosition: Int64;
begin
  Result := FPosition;
end;

procedure TMemoryStreamEx.SetSize(NewSize: LongInt);
begin
  SetSize(Int64(NewSize));
end;

procedure TMemoryStreamEx.SetSize(const NewSize: Int64);
var
  OldPosition: NativeInt;
begin
  OldPosition := FPosition;
  if NewSize <= FMaxSize then
    FSize := NewSize;
  if OldPosition > NewSize then
    Seek(0, soEnd);
end;

function TMemoryStreamEx.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  if (FPosition >= 0) and (Count >= 0) then
  begin
    if FSize - FPosition > 0 then
    begin
      if FSize > Count + FPosition then
        Result := Count
      else
        Result := FSize - FPosition;
      Move((PByte(Memory) + FPosition)^, Buffer, Result);
      Inc(FPosition, Result);
    end;
  end;
end;

function TMemoryStreamEx.Write(const Buffer; Count: LongInt): LongInt;
var
  LCount: LongInt;
  LSize: NativeInt;
  LAccessCount: Integer;
begin
  Result := 0;
  LCount := Count;
  if FOwnMemory and (FStep > 0) and (FPosition + LCount > FMaxSize) then
  begin
    LSize := FPosition + LCount;
    LSize := ((LSize + LSize div 4) div FStep + 1) * FStep;
    if FMaxSize = 0 then
      FMemory := GetMemory(LSize)
    else
      FMemory := ReallocMemory(FMemory, LSize);
    if FMemory = nil then
      raise EOutOfMemory.Create('out of memory');
    FMaxSize := LSize;
    SetPointer(FMemory, FMaxSize);
  end;
  if FOwnMemory and (FPosition + LCount > FMaxSize) then
  begin
    FCanAccess := False;
    Sleep(10);
    AtomicExchange(LAccessCount, FAccessCount);
    while LAccessCount > 0 do
    begin
      Sleep(1);
      AtomicExchange(LAccessCount, FAccessCount);
    end;
    LSize := IfThen((FPosition + LCount) mod FIncSize = 0,
      FIncSize * ((FPosition + LCount) div FIncSize),
      FIncSize + FIncSize * ((FPosition + LCount) div FIncSize));
    if FMaxSize = 0 then
    begin
      FMemory := GetMemory(LSize);
      FMaxSize := LSize;
    end
    else
    begin
      FMemory := ReallocMemory(FMemory, LSize);
      FMaxSize := LSize;
    end;
    SetPointer(FMemory, FMaxSize);
    FCanAccess := True;
  end;
  if FPosition + LCount > FMaxSize then
    LCount := FMaxSize - FPosition;
  if (FPosition >= 0) and (LCount >= 0) then
  begin
    System.Move(Buffer, (PByte(Memory) + FPosition)^, LCount);
    Inc(FPosition, LCount);
    if FPosition > FSize then
      FSize := FPosition;
    Result := LCount;
  end;
end;

function TMemoryStreamEx.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  case Origin of
    soBeginning:
      FPosition := Offset;
    soCurrent:
      Inc(FPosition, Offset);
    soEnd:
      FPosition := FSize + Offset;
  end;
  Result := Min(FPosition, FMaxSize);
end;

procedure TMemoryStreamEx.Update(const AMemory: Pointer; AMaxSize: NativeInt);
var
  LSize: NativeInt;
begin
  if FOwnMemory then
    FreeMemory(FMemory);
  LSize := Min(FSize, AMaxSize);
  FMemory := AMemory;
  SetPointer(AMemory, LSize);
  FMaxSize := AMaxSize;
  SetSize(LSize);
end;

function TMemoryStreamEx.Enter: Boolean;
begin
  Result := FCanAccess;
  if Result then
    AtomicIncrement(FAccessCount);
end;

procedure TMemoryStreamEx.Leave;
begin
  AtomicDecrement(FAccessCount);
end;

function TMemoryStreamEx2.Realloc(var NewCapacity: PtrInt): Pointer;
const
  MemoryDelta = $2000;
begin
  if (NewCapacity > 0) and (NewCapacity <> Self.Size) then
    NewCapacity := (NewCapacity + (MemoryDelta - 1)) and not(MemoryDelta - 1);
  Result := Memory;
  if NewCapacity <> Self.Size then
  begin
    if NewCapacity = 0 then
    begin
      FreeMemory(Memory);
      Result := nil;
    end
    else
    begin
      if Capacity = 0 then
        Result := GetMemory(NewCapacity)
      else
        Result := ReallocMemory(Result, NewCapacity);
      if Result = nil then
        raise EStreamError.CreateRes(@SMemoryStreamError);
    end;
  end;
end;

constructor TFileStreamEx.Create(const AFileName: string; AViewSize: Integer);
  function FSMode(OpenAndUse: Boolean): Word;
  begin
    if OpenAndUse then
      Result := fmOpenReadWrite or fmShareDenyNone
    else
      Result := fmCreate or fmShareDenyNone;
  end;

var
  I64: Int64;
begin
  inherited Create;
  FFileName := AFileName;
  if AViewSize <= 0 then
    raise ERangeError.CreateRes(@SRangeError);
  FViewSize := AViewSize;
  FStream := TFileStream.Create(AFileName, FSMode(FileExists(AFileName)));
  FPosition := 0;
  FSize := FileSize(FStream.FileName);
  FMaxSize := FSize;
{$IFDEF LINUX}
  FReserved := FSize;
{$ENDIF}
{$IFDEF MSWINDOWS}
  GetSystemInfo(FSysInfo);
  FAllocGranularity := FSysInfo.dwAllocationGranularity;
{$ELSE}
  FAllocGranularity := 4096;
{$ENDIF}
  FMapHandle := 0;
  CreateMapping;
end;

destructor TFileStreamEx.Destroy;
begin
  UnmapView;
{$IFDEF MSWINDOWS}
  CloseHandleEx(FMapHandle);
{$ENDIF}
  // 0.9.9k: when Create failed (a folder it cannot write to, a name Windows
  // refuses) FStream is nil here, and "FStream.Size" was an access violation
  // that hid the real error
  if Assigned(FStream) then
  begin
    FStream.Size := FSize;
    FStream.Free;
  end;
  inherited Destroy;
end;

procedure TFileStreamEx.UnmapView;
begin
  if Assigned(FMapBuffer) then
  begin
{$IFDEF MSWINDOWS}
    UnmapViewOfFile(FMapBuffer);
{$ELSE}
    fpmunmap(FMapBuffer, FMapLen);
{$ENDIF}
    FMapBuffer := nil;
  end;
end;

procedure TFileStreamEx.CleanupRelease;
begin
{$IFDEF MSWINDOWS}
  if Assigned(FMapBuffer) then
    UnmapViewOfFile(FMapBuffer);
  FMapBuffer := nil;
  if (FMapHandle <> 0) and (FMapHandle <> INVALID_HANDLE_VALUE) then
    CloseHandle(FMapHandle);
  FMapHandle := 0;
  if Assigned(FStream) then
    CloseHandle(FStream.Handle);
{$ENDIF}
end;

procedure TFileStreamEx.CreateMapping;
begin
{$IFDEF MSWINDOWS}
  if FMaxSize > 0 then
    FMapHandle := CreateFileMapping(FStream.Handle, nil, PAGE_READWRITE,
      Int64Rec(FMaxSize).Hi, Int64Rec(FMaxSize).Lo, '')
  else
    FMapHandle := 0;
{$ENDIF}
  // On Linux the mapping is per-view (mmap of the fd), there's no global handle.
end;

function TFileStreamEx.MapView(APos, ASize: Int64): Pointer;
begin
  FMapPos := CalcPos(APos);
  FMapSize := Min(FMaxSize - FMapPos, ASize);
  UnmapView;
{$IFDEF MSWINDOWS}
  if FMapHandle <> 0 then
    FMapBuffer := MapViewOfFile(FMapHandle, FILE_MAP_ALL_ACCESS,
      Int64Rec(FMapPos).Hi, Int64Rec(FMapPos).Lo, FMapSize);
{$ELSE}
  if FMaxSize > 0 then
  begin
    FMapBuffer := fpmmap(nil, FMapSize, PROT_READ or PROT_WRITE, MAP_SHARED,
      FStream.Handle, FMapPos);
    if FMapBuffer = MAP_FAILED then
      FMapBuffer := nil
    else
      FMapLen := FMapSize;
  end;
{$ENDIF}
  Result := FMapBuffer;
end;

function TFileStreamEx.CalcPos(APos: Int64): Int64;
begin
  Result := FAllocGranularity * (APos div FAllocGranularity);
end;

function TFileStreamEx.CalcSize(ASize: Int64): Int64;
begin
  Result := IfThen(ASize mod FViewSize = 0, FViewSize * (ASize div FViewSize),
    FViewSize + FViewSize * (ASize div FViewSize));
end;

procedure TFileStreamEx.IncSize(ANewSize: Int64);
begin
  UnmapView;
{$IFDEF MSWINDOWS}
  CloseHandleEx(FMapHandle);
{$ENDIF}
  FMaxSize := CalcSize(ANewSize);
  FStream.Size := FMaxSize;
  CreateMapping;
end;

{$IFDEF LINUX}
function posix_fallocate64(fd: LongInt; Offset, Len: Int64): LongInt; cdecl;
  external 'c' name 'posix_fallocate64';

// 0.9.9ah: the disk space up to AEnd is taken before it is written. IncSize
// makes a file with holes, and writing to one through the mapping with the disk
// full is a SIGBUS: a folder decode ended with "Access violation". It takes a
// little more than asked (fewer calls), never the whole view: a file has to
// fit where it did. Other errors (a file system that cannot do this) leave it
// as it was.
procedure TFileStreamEx.Reserve(AEnd: Int64);
var
  LTo: Int64;
  LErr: Integer;

  function Take(ATo: Int64): Integer;
  begin
    repeat
      Result := posix_fallocate64(FStream.Handle, FReserved, ATo - FReserved);
    until Result <> ESysEINTR;
  end;

begin
  if AEnd <= FReserved then
    exit;
  LTo := AEnd + EnsureRange(AEnd div 8, 4096, $100000);
  LTo := Min(FMaxSize, (LTo + 4095) and not Int64(4095));
  LErr := Take(LTo);
  if (LErr = ESysENOSPC) or (LErr = ESysEDQUOT) or (LErr = ESysEFBIG) then
  begin
    LTo := AEnd;
    LErr := Take(LTo);
  end;
  if (LErr = ESysENOSPC) or (LErr = ESysEDQUOT) or (LErr = ESysEFBIG) or
    (LErr = ESysEIO) then
    raise EWriteError.CreateFmt('cannot write %s: %s', [FFileName,
      SysErrorMessage(LErr)]);
  FReserved := LTo;
end;
{$ENDIF}

function TFileStreamEx.DoMap(APosition: Int64): Boolean;
begin
  Result := Assigned(MapView(APosition, FViewSize));
end;

procedure TFileStreamEx.SetSize(NewSize: LongInt);
begin
  SetSize(Int64(NewSize));
end;

procedure TFileStreamEx.SetSize(const NewSize: Int64);
var
  OldPosition: NativeInt;
begin
  OldPosition := FPosition;
  if NewSize <= FMaxSize then
    FSize := NewSize;
  if OldPosition > NewSize then
    Seek(0, soEnd);
end;

function TFileStreamEx.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  if (FPosition >= 0) and (Count >= 0) then
  begin
    if FSize - FPosition > 0 then
    begin
      if (Assigned(FMapBuffer) = False) or
        (InRange(FPosition, FMapPos, FMapPos + FMapSize - 1) = False) then
        if not DoMap(FPosition) then
          exit(0);
      if FSize > Count + FPosition then
        Result := Count
      else
        Result := FSize - FPosition;
      Result := Min(Result, FMapSize + FMapPos - FPosition);
      Move((PByte(FMapBuffer) + NativeInt(FPosition - FMapPos))^,
        Buffer, Result);
      Inc(FPosition, Result);
    end;
  end;
end;

function TFileStreamEx.Write(const Buffer; Count: LongInt): LongInt;
var
  LCount: LongInt;
begin
  Result := 0;
  LCount := Count;
  if (FPosition >= 0) and (LCount >= 0) then
  begin
    if FPosition + LCount > FMaxSize then
      IncSize(FPosition + LCount);
    if (Assigned(FMapBuffer) = False) or
      (InRange(FPosition, FMapPos, FMapPos + FMapSize - 1) = False) then
      if not DoMap(FPosition) then
        exit(0);
    LCount := Min(LCount, FMapSize + FMapPos - FPosition);
{$IFDEF LINUX}
    Reserve(FPosition + LCount);
{$ENDIF}
    Move(Buffer, (PByte(FMapBuffer) + NativeInt(FPosition - FMapPos))^, LCount);
    Inc(FPosition, LCount);
    if FPosition > FSize then
      FSize := FPosition;
    Result := LCount;
  end;
end;

function TFileStreamEx.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  case Origin of
    soBeginning:
      FPosition := Offset;
    soCurrent:
      Inc(FPosition, Offset);
    soEnd:
      FPosition := FSize + Offset;
  end;
  Result := Min(FPosition, FMaxSize);
end;

function TFileStreamEx.Map(APosition: Int64; ASize: NativeInt): Pointer;
begin
  Result := MapView(APosition, ASize);
end;

function TFileStreamEx.CopyTo(Dest: TStream; Count: Int64): Int64;
var
  LCount: LongInt;
  LSize: Int64;
begin
  Result := 0;
  if Count <= 0 then
    exit;
  LSize := Count;
  while LSize > 0 do
    if FPosition >= 0 then
    begin
      if FPosition + LSize > FMaxSize then
        IncSize(FPosition + LSize);
      if (Assigned(FMapBuffer) = False) or
        (InRange(FPosition, FMapPos, FMapPos + FMapSize - 1) = False) then
        if not DoMap(FPosition) then
          exit;
      LCount := Min(LSize, FMapSize + FMapPos - FPosition);
      Dest.WriteBuffer((PByte(FMapBuffer) + NativeInt(FPosition - FMapPos))
        ^, LCount);
      Inc(FPosition, LCount);
      if FPosition > FSize then
        FSize := FPosition;
      Inc(Result, LCount);
      Dec(LSize, LCount);
    end
    else
      break;
end;

procedure TFileStreamEx.Update;
begin
  UnmapView;
{$IFDEF MSWINDOWS}
  CloseHandleEx(FMapHandle);
{$ENDIF}
  FMaxSize := FSize;
{$IFDEF LINUX}
  FReserved := Min(FReserved, FSize);
{$ENDIF}
  FStream.Size := FMaxSize;
  CreateMapping;
end;

procedure TFileStreamEx.Fill(Value: Byte; Count: Int64);
var
  LCount: LongInt;
  LSize: Int64;
begin
  LSize := Count;
  while LSize > 0 do
    if FPosition >= 0 then
    begin
      if FPosition + LSize > FMaxSize then
        IncSize(FPosition + LSize);
      if (Assigned(FMapBuffer) = False) or
        (InRange(FPosition, FMapPos, FMapPos + FMapSize - 1) = False) then
        if not DoMap(FPosition) then
          exit;
      LCount := Min(LSize, FMapSize + FMapPos - FPosition);
{$IFDEF LINUX}
      Reserve(FPosition + LCount);
{$ENDIF}
      FillChar((PByte(FMapBuffer) + NativeInt(FPosition - FMapPos))^,
        LCount, Value);
      Inc(FPosition, LCount);
      if FPosition > FSize then
        FSize := FPosition;
      Dec(LSize, LCount);
    end;
end;

// 0.9.9k: the list a folder (or a pattern) gives, made here instead of with
// GetFileList, and sorted by name:
// - a folder with nothing in it is kept, as its name with a PathDelim at the
//   end (a .ytp of 0.9.9j or older cannot decode such an entry);
// - a link back to a folder above it hung ytool (it went round for ever): it
//   is skipped, with a warning, and so is a link to nothing, a fifo, a device;
// - on Linux a name with "\" in it was stored under another name, empty (the
//   format reads "\" as a separator): such a name is refused;
// - the order was the file system's, so the same folder gave another .ytp on
//   another disk: it is the order of the names now.
const
  MaxFolderDepth = 256;

procedure DirWarn(const What, Path: String);
begin
  WriteLine(Format('warning: %s skipped (%s)', [Path, What]));
end;

procedure DirCheckName(const Name, Path: String);
begin
{$IFDEF UNIX}
  if Pos('\', Name) > 0 then
    raise EFOpenError.CreateFmt('%s: a file name with "\" in it cannot be ' +
      'stored (the .ytp keeps "\" and "/" as folder separators); rename it',
      [Path]);
{$ENDIF}
end;

function IsThisProgram(const F: String): Boolean;
{$IFDEF UNIX}
var
  A, B: Stat;
{$ENDIF}
begin
  Result := SameFileName(ExtractFileName(F), ExtractFileName(ParamStr(0)));
  if Result then
{$IFDEF UNIX}
    // the file, not its name: a link may lead to it
    Result := (FpStat(F, A) = 0) and (FpStat(ParamStr(0), B) = 0) and
      (A.st_dev = B.st_dev) and (A.st_ino = B.st_ino);
{$ELSE}
    Result := SameFileName(F, TPath.GetFullPath(ParamStr(0)));
{$ENDIF}
end;

constructor TDirInputStream.Create(const APath: String);
var
  LCount: Integer;
{$IFDEF UNIX}
  Seen: array of record Dev, Ino: UInt64; end;
{$ELSE}
  Seen: array of String;
{$ENDIF}

  procedure Add(const P, N: String);
  begin
    if LCount = Length(FList) then
      SetLength(FList, LCount * 2 + 64);
    FList[LCount].Path := P;
    FList[LCount].Name := N;
    Inc(LCount);
  end;

  // Dir and Rel end with PathDelim (Rel is '' for the folder given)
  procedure Walk(const Dir, Rel: String; Depth: Integer);
  var
    Full: String;
    Entries: Integer;
{$IFDEF UNIX}
    St: Stat;
    I, Mark: Integer;
    Loop: Boolean;
    D: PDir;
    E: PDirent;
    Name: String;
{$ELSE}
    SR: TSearchRec;
    I, Mark: Integer;
    Loop: Boolean;
{$ENDIF}
  begin
    if Depth > MaxFolderDepth then
      raise EFOpenError.CreateFmt('%s: more than %d folders deep (a link ' +
        'loop?)', [Dir, MaxFolderDepth]);
{$IFDEF UNIX}
    Mark := Length(Seen);
    if FpStat(Dir, St) = 0 then
    begin
      SetLength(Seen, Mark + 1);
      Seen[Mark].Dev := St.st_dev;
      Seen[Mark].Ino := St.st_ino;
    end;
{$ELSE}
    Mark := Length(Seen);
    SetLength(Seen, Mark + 1);
    Seen[Mark] := Dir;
{$ENDIF}
    Entries := 0;
{$IFDEF UNIX}
    // opendir/readdir, not FindFirst: FPC's takes "\" in a name for a
    // separator, and a file "a\b" came back as "b" (missing, skipped)
    D := FpOpenDir(Dir);
    // 0.9.9af: it was stored as an empty folder, without a word
    // (a link to one is skipped, with a warning)
    if D = nil then
    begin
      I := fpgeterrno;
      if (Rel = '') or not IsLink(Dir) then
        raise EFOpenError.CreateFmt('cannot read the folder %s: %s', [Dir,
          SysErrorMessage(I)]);
      DirWarn('a link that cannot be opened', ExcludeTrailingPathDelimiter(Dir));
      SetLength(Seen, Mark);
      exit;
    end;
    begin
      try
        repeat
          E := FpReadDir(D^);
          if E = nil then
            break;
          Name := StrPas(PChar(@E^.d_name[0]));
          if (Name = '.') or (Name = '..') then
            continue;
          Inc(Entries);
          Full := Dir + Name;
          DirCheckName(Name, Full);
          if FpStat(Full, St) <> 0 then
          begin
            I := fpgeterrno;
            if IsLink(Full) then
              DirWarn('a link to nothing', Full)
            else if I <> ESysENOENT then   // that one: deleted meanwhile
              raise EFOpenError.CreateFmt('cannot read %s: %s', [Full,
                SysErrorMessage(I)]);
            continue;
          end;
          if FpS_ISDIR(St.st_mode) then
          begin
            Loop := False;
            for I := 0 to High(Seen) do
              if (Seen[I].Dev = St.st_dev) and (Seen[I].Ino = St.st_ino) then
                Loop := True;
            if Loop then
              DirWarn('a link to a folder above it', Full)
            else
              Walk(Full + PathDelim, Rel + Name + PathDelim, Succ(Depth));
          end
          else if FpS_ISREG(St.st_mode) then
            Add(Full, Rel + Name)
          else
            DirWarn('not a regular file: a fifo, socket or device', Full);
        until False;
      finally
        FpCloseDir(D^);
      end;
    end;
{$ELSE}
    I := FindFirst(Dir + '*', faAnyFile or faDirectory or faHidden or
      faSysFile, SR);
    // 0.9.9af: it was stored as an empty folder, without a word. Of the links
    // some are not to be opened (Windows has them in every user's folder)
    if (I <> 0) and (I <> ERROR_FILE_NOT_FOUND) and (I <> ERROR_NO_MORE_FILES)
    then
    begin
      FindClose(SR);
      if (Rel = '') or not IsLink(Dir) then
        raise EFOpenError.CreateFmt('cannot read the folder %s: %s', [Dir,
          SysErrorMessage(I)]);
      DirWarn('a link that cannot be opened', ExcludeTrailingPathDelimiter(Dir));
      SetLength(Seen, Mark);
      exit;
    end;
    if I = 0 then
    begin
      try
        repeat
          if (SR.Name = '.') or (SR.Name = '..') then
            continue;
          Inc(Entries);
          Full := Dir + SR.Name;
          if (SR.Attr and faDirectory) <> 0 then
          begin
            Loop := False;
            if (SR.Attr and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then
              for I := 0 to High(Seen) do
                Loop := Loop or SameFolder(Full + PathDelim, Seen[I]);
            if Loop then
              DirWarn('a link to a folder above it', Full)
            else
              Walk(Full + PathDelim, Rel + SR.Name + PathDelim, Succ(Depth));
          end
          else
            Add(Full, Rel + SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    end;
{$ENDIF}
    if (Entries = 0) and (Rel <> '') then
      Add('', Rel);
    SetLength(Seen, Mark);
  end;

  // merge sort by name (CompareStr: byte order, the same on every system)
  procedure SortEntries;
  var
    Tmp: TArray<TDirEntry>;

    procedure MSort(L, R: Integer);
    var
      M, I, J, K: Integer;
    begin
      if R - L < 1 then
        exit;
      M := (L + R) div 2;
      MSort(L, M);
      MSort(M + 1, R);
      I := L;
      J := M + 1;
      K := L;
      while (I <= M) and (J <= R) do
      begin
        if CompareStr(FList[I].Name, FList[J].Name) <= 0 then
        begin
          Tmp[K] := FList[I];
          Inc(I);
        end
        else
        begin
          Tmp[K] := FList[J];
          Inc(J);
        end;
        Inc(K);
      end;
      while I <= M do
      begin
        Tmp[K] := FList[I];
        Inc(I);
        Inc(K);
      end;
      while J <= R do
      begin
        Tmp[K] := FList[J];
        Inc(J);
        Inc(K);
      end;
      for K := L to R do
        FList[K] := Tmp[K];
    end;

  begin
    SetLength(Tmp, Length(FList));
    MSort(0, High(FList));
  end;

var
  I: Integer;
  Older: Integer;
  X, Left: String;
  LFiles: TArray<String>;
begin
  inherited Create;
  FState := TInState.iNone;
  FPath := TPath.GetFullPath(APath);
  LCount := 0;
  if DirectoryExists(FPath) then
  begin
    FBaseDir := IncludeTrailingPathDelimiter(FPath);
    Walk(FBaseDir, '', 0);
  end
  else
  begin
    // a pattern ("Folder/*.pak", also in subfolders) or a single file
    FBaseDir := ExtractFilePath(FPath);
    LFiles := GetFileList([FPath], True);
    for X in LFiles do
    begin
      // the name below the pattern's folder (Copy, not ReplaceText: that
      // also cut the folder's name where it came again further down)
      DirCheckName(ExtractFileName(X), X);
      if SameText(Copy(X, 1, Length(FBaseDir)), FBaseDir) then
        Add(X, Copy(X, Length(FBaseDir) + 1, MaxInt))
      else
        Add(X, ExtractFileName(X));
    end;
  end;
  SetLength(FList, LCount);
  SortEntries;
  if DirInputExclude <> '' then
  begin
    X := TPath.GetFullPath(DirInputExclude);
    Older := OlderVolumes(X);
    Left := '';
    I := 0;
    while I < Length(FList) do
      if (FList[I].Path <> '') and (SameFileName(FList[I].Path, X) or
        InRange(VolumeNumber(FList[I].Path, X), 1, Older)) then
      begin
        Left := Left + ', ' + FList[I].Name;
        Delete(FList, I, 1);
      end
      else
        Inc(I);
    // 0.9.9au: without a word, and a file of the user's could be one of them
    if Left <> '' then
      WriteLine('note: left out of the input, as the output has that name: ' +
        Copy(Left, 3, MaxInt));
  end;
  // 0.9.9am: "ytool precomp * out.ytp" in ytool's own folder took ytool too
  for I := 0 to High(FList) do
    if (FList[I].Path <> '') and IsThisProgram(FList[I].Path) then
      WriteLine(Format('warning: %s, this ytool, is one of the input files; ' +
        'run it from another folder to leave it out', [FList[I].Name]));
  FCount := Length(FList);
  FTotal := 0;
  for I := 0 to FCount - 1 do
  begin
    Inc(FTotal, SizeOf(Word) + Length(BytesOf(FList[I].Name)) + SizeOf(Int64));
    if FList[I].Path <> '' then
      Inc(FTotal, FileSize(FList[I].Path));
  end;
  if FCount = 0 then
    // 0.9.9f: it said "No file name specified"
    raise EFOpenError.CreateFmt('no files in %s (an empty folder, or a ' +
      'pattern nothing matches)', [APath]);
  FIndex := -1;
  FStream := nil;
end;

function TDirInputStream.Files: TStringDynArray;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FCount - 1 do
    if FList[I].Path <> '' then
      Insert(FList[I].Path, Result, Length(Result));
end;

destructor TDirInputStream.Destroy;
begin
  if Assigned(FStream) then
    FStream.Free;
  FStream := nil;
  inherited Destroy;
end;

function TDirInputStream.Read(var Buffer; Count: LongInt): LongInt;
var
  LCount, Got: Integer;
begin
  Result := 0;
  if Count <= 0 then
    exit;
  if FState = TInState.iNone then
  begin
    if Succ(FIndex) >= FCount then
      exit;
    Inc(FIndex);
    FBytes := BytesOf(FList[FIndex].Name);
    FLength := Length(FBytes);
    FPosition := 0;
    if FList[FIndex].Path = '' then
      FSize := 0
    else
      FSize := FileSize(FList[FIndex].Path);
    Inc(FRead, SizeOf(Word) + FLength + SizeOf(Int64) + FSize);
    FState := TInState.iLength;
  end;
  if FState = TInState.iLength then
    if FPosition < FLength.Size then
    begin
      LCount := Min(FLength.Size - FPosition, Count);
      Move(PByte(@FLength)[FPosition], Buffer, LCount);
      Inc(FPosition, LCount);
      if FPosition = FLength.Size then
      begin
        FState := TInState.iFilename;
        FPosition := 0;
      end;
      exit(LCount);
    end;
  if FState = TInState.iFilename then
    if FPosition < FLength then
    begin
      LCount := Min(FLength - FPosition, Count);
      Move(FBytes[FPosition], Buffer, LCount);
      Inc(FPosition, LCount);
      if FPosition = FLength then
      begin
        FState := TInState.iSize;
        FPosition := 0;
      end;
      exit(LCount);
    end;
  if FState = TInState.iSize then
    if FPosition < FSize.Size then
    begin
      LCount := Min(FSize.Size - FPosition, Count);
      Move(Int64Rec(FSize).Bytes[FPosition], Buffer, LCount);
      Inc(FPosition, LCount);
      if FPosition = FSize.Size then
      begin
        if FSize = 0 then
          FState := TInState.iNone
        else
        begin
          FState := TInState.iData;
          FPosition := 0;
          FStream := TInputFile.Create(FList[FIndex].Path, fmShareDenyNone);
        end;
      end;
      exit(LCount);
    end;
  if FState = TInState.iData then
    if FPosition < FSize then
    begin
      // 0.9.9k: "LCount := FStream.Read(Buffer, LCount)" here came out of
      // FPC 3.2.2 -O2 (x86_64) without the store into LCount: Read returned
      // what was asked, not what was read. A file that got shorter while it
      // was read (or one in /sys, whose size is not its length) then gave
      // the .ytp stale bytes, and with -t1 a .ytp that grew for ever. The
      // count goes through Got now, and a short file is an error: its size
      // is already in the .ytp.
      LCount := Min(FSize - FPosition, Count);
      Got := FStream.Read(Buffer, LCount);
      if Got <= 0 then
        raise EReadError.CreateFmt('%s changed while ytool read it: %d ' +
          'bytes, it ended after %d (a file that is being written? close ' +
          'the program that writes it)', [FList[FIndex].Path, FSize,
          FPosition]);
      LCount := Got;
      Inc(FPosition, LCount);
      if FPosition = FSize then
      begin
        FState := TInState.iNone;
        FStream.Free;
        FStream := nil;
      end;
      exit(LCount);
    end;
end;

constructor TDirOutputStream.Create(const APath: String);
begin
  inherited Create;
  FState := TOutState.oNone;
  FPath := IncludeTrailingPathDelimiter(TPath.GetFullPath(APath));
  FStream := nil;
  FEntries := 0;
  FNames := TStringList.Create;
  FNames.CaseSensitive := False;
  FNames.Sorted := True;
end;

destructor TDirOutputStream.Destroy;
begin
  if Assigned(FStream) then
  begin
    CleanupSetCloser(FName, nil);
    FStream.Free;
  end;
  FStream := nil;
  FNames.Free;
  inherited Destroy;
end;

// A name from folder data, for a message: damaged data has anything in it, and
// up to 32 KB of it went to the terminal as it was (0.9.9au)
function ShownName(const Name: String): String;
var
  I: Integer;
  Ascii: Boolean;
begin
  Result := Copy(Name, 1, 200);
  Ascii := not IsValidUTF8WithoutControlChars(RawUTF8(Name));
  for I := 1 to Length(Result) do
    if (Result[I] < ' ') or (Result[I] = #127) or
      (Ascii and (Result[I] > #127)) then
      Result[I] := '?';
  if Length(Name) > Length(Result) then
    Result := Result + '...';
end;

// 0.9.9f: a name from folder data, made safe to write under the output
// folder. The separator was the encoding system's ('\' on Windows): both are
// accepted, so a folder packed on Windows rebuilds on Linux. A name that is
// absolute or climbs out with ".." (damaged or hostile data) is refused
// instead of writing outside the folder.
// 0.9.9k: a name that ends with a separator is an empty folder; "c:x" is a
// fine name on Linux (it was refused there too, so a folder with such a file
// packed and did not decode), and on Windows it is refused with the reason.
function SafeRelativeName(const Name: String): String;
var
  Parts: TStringDynArray;
  P: String;
  I: Integer;
begin
  Result := StringReplace(StringReplace(Name, '\', '/', [rfReplaceAll]),
    '/', PathDelim, [rfReplaceAll]);
  if (Result = '') or (Result[1] = PathDelim) then
    raise EWriteError.CreateFmt('folder data: unsafe file name "%s"',
      [ShownName(Name)]);
{$IFDEF MSWINDOWS}
  if Pos(':', Result) > 0 then
    raise EWriteError.CreateFmt('folder data: "%s" cannot be written on ' +
      'Windows (a ":" in a file name)', [ShownName(Name)]);
{$ENDIF}
  Parts := DecodeStr(ExcludeTrailingPathDelimiter(Result), PathDelim);
  for I := 0 to High(Parts) do
  begin
    P := Parts[I];
    if (P = '..') or (P = '') then
      raise EWriteError.CreateFmt('folder data: unsafe file name "%s"',
        [ShownName(Name)]);
  end;
end;

procedure TDirOutputStream.MakeFolder(const Dir: String);
var
  D: String;
begin
  D := ExcludeTrailingPathDelimiter(Dir);
  if DirectoryExists(D) then
    exit;
{$IFDEF MSWINDOWS}
  if Length(UnicodeString(D)) >= 248 then
    raise EWriteError.CreateFmt('cannot create the folder %s: its path has ' +
      '%d characters, more than Windows allows here (248); decode to a ' +
      'shorter folder, such as C:\x', [D, Length(UnicodeString(D))]);
{$ENDIF}
  MakeFolder(ExtractFilePath(D));
  if FileExists(D) then
    raise EWriteError.CreateFmt('cannot create the folder %s: a file has ' +
      'that name', [D]);
  if not CreateDir(D) and not DirectoryExists(D) then
    raise EWriteError.CreateFmt('cannot create the folder %s (no permission ' +
      'to write there?)', [D]);
  CleanupAddOutput(D + PathDelim);
end;

// Windows: a name it does not allow, or two names that are one for it
procedure TDirOutputStream.CheckWindowsName(const FileName: String);
{$IFDEF MSWINDOWS}
const
  Reserved: array [0 .. 21] of String = ('CON', 'PRN', 'AUX', 'NUL', 'COM1',
    'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9', 'LPT1',
    'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9');
var
  N, B: String;
  C: Char;
  R: String;
{$ENDIF}
begin
{$IFDEF MSWINDOWS}
  if Length(UnicodeString(FileName)) >= 260 then
    raise EWriteError.CreateFmt('cannot create %s: its path has %d ' +
      'characters, more than Windows allows here (259); decode to a shorter ' +
      'folder, such as C:\x', [FileName, Length(UnicodeString(FileName))]);
  N := ExtractFileName(FileName);
  for C in N do
    if (C in ['<', '>', '"', '|', '?', '*']) or (Ord(C) < 32) then
      raise EWriteError.CreateFmt('cannot create %s: Windows does not allow ' +
        '"%s" in a file name', [FileName, C]);
  if (N <> '') and (N[Length(N)] in ['.', ' ']) then
    raise EWriteError.CreateFmt('cannot create %s: Windows does not allow a ' +
      'file name that ends with a dot or a space (it would save it as ' +
      'another name)', [FileName]);
  B := UpperCase(ChangeFileExt(N, ''));
  for R in Reserved do
    if B = R then
      raise EWriteError.CreateFmt('cannot create %s: %s is a device name ' +
        'on Windows', [FileName, N]);
  if FNames.IndexOf(FileName) >= 0 then
    WriteLine(Format('warning: %s: written twice, the last one stays (two ' +
      'files whose names differ only in capitals are one file on Windows)',
      [FileName]))
  else
    FNames.Add(FileName);
{$ENDIF}
end;

function TDirOutputStream.Write(const Buffer; Count: LongInt): LongInt;
var
  LCount: Integer;
  LStr: String;
begin
  Result := 0;
  if Count <= 0 then
    exit;
  if FState = TOutState.oNone then
  begin
    FPosition := 0;
    FState := TOutState.oLength;
  end;
  if FState = TOutState.oLength then
    if FPosition < FLength.Size then
    begin
      LCount := Min(FLength.Size - FPosition, Count);
      Move(Buffer, PByte(@FLength)[FPosition], LCount);
      Inc(FPosition, LCount);
      if FPosition = FLength.Size then
      begin
        // 0.9.9f: a damaged length asked SetLength for anything
        if (FLength <= 0) or (FLength > 32768) then
          raise EWriteError.CreateFmt('folder data: a file name of %d bytes ' +
            '(damaged?)', [FLength]);
        SetLength(FBytes, FLength);
        FState := TOutState.oFilename;
        FPosition := 0;
      end;
      exit(LCount);
    end;
  if FState = TOutState.oFilename then
    if FPosition < FLength then
    begin
      LCount := Min(FLength - FPosition, Count);
      Move(Buffer, FBytes[FPosition], LCount);
      Inc(FPosition, LCount);
      if FPosition = FLength then
      begin
        FState := TOutState.oSize;
        FPosition := 0;
      end;
      exit(LCount);
    end;
  if FState = TOutState.oSize then
    if FPosition < FSize.Size then
    begin
      LCount := Min(FSize.Size - FPosition, Count);
      Move(Buffer, Int64Rec(FSize).Bytes[FPosition], LCount);
      Inc(FPosition, LCount);
      if FPosition = FSize.Size then
      begin
        LStr := SafeRelativeName(StringOf(FBytes));
        if FSize < 0 then
          raise EWriteError.CreateFmt('folder data: %s has a size of %d ' +
            '(damaged?)', [ShownName(LStr), FSize]);
        Inc(FEntries);
        if LStr[Length(LStr)] = PathDelim then
        begin
          // an empty folder (0.9.9k)
          if FSize <> 0 then
            raise EWriteError.CreateFmt('folder data: the folder %s has a ' +
              'size of %d (damaged?)', [ShownName(LStr), FSize]);
          MakeFolder(FPath + LStr);
          FState := TOutState.oNone;
          exit(LCount);
        end;
        LStr := FPath + LStr;
        CheckWindowsName(LStr);
        MakeFolder(ExtractFilePath(LStr));
        // 0.9.9k: an existing file was opened as it was, not emptied: one
        // longer than the new one kept its old end (the decode said nothing,
        // exit code 0). It is replaced now.
        if FileExists(LStr) and not DeleteFile(LStr) then
          raise EWriteError.CreateFmt('cannot replace %s (read-only, or open ' +
            'in another program)', [LStr]);
        CleanupAddOutput(LStr);
        FStream := TFileStreamEx.Create(LStr, $100000);
        FName := LStr;
        CleanupSetCloser(FName, FStream.CleanupRelease);
        if FSize = 0 then
        begin
          FState := TOutState.oNone;
          CleanupSetCloser(FName, nil);
          FStream.Free;
          FStream := nil;
        end
        else
        begin
          FState := TOutState.oData;
          FPosition := 0;
        end;
      end;
      exit(LCount);
    end;
  if FState = TOutState.oData then
    if FPosition < FSize then
    begin
      LCount := Min(FSize - FPosition, Count);
      LCount := FStream.Write(Buffer, LCount);
      Inc(FPosition, LCount);
      if FPosition = FSize then
      begin
        FState := TOutState.oNone;
        CleanupSetCloser(FName, nil);
        FStream.Free;
        FStream := nil;
      end;
      exit(LCount);
    end;
end;

procedure TDirOutputStream.Finish;
begin
  case FState of
    oNone:
      ;
    oData:
      raise EWriteError.CreateFmt('folder data: it ends in the middle of %s',
        [FName]);
  else
    raise EWriteError.Create('folder data: it ends in the middle of a file name');
  end;
end;

constructor TDownloadStream.Create(Url: string);
begin
  inherited Create;
  FUrl := Url;
  FPosition := 0;
  FSize := 0;
  FHTTPClient := TFPHTTPClient.Create(nil);
  FHTTPClient.AllowRedirect := True;
  // 0.9.9au: any failure here (nobody answers, a 404) was a size of 0: precomp
  // wrote an empty .ytp, exit code 0
  try
    FHTTPClient.HTTPMethod('HEAD', FUrl, nil, [200]);
  except
    on E: Exception do
      raise EFOpenError.CreateFmt('cannot download %s: %s', [FUrl, E.Message]);
  end;
  FSize := StrToInt64Def(Trim(TFPHTTPClient.GetHeader(
    FHTTPClient.ResponseHeaders, 'Content-Length')), -1);
  if FSize < 0 then
    raise EFOpenError.CreateFmt('cannot download %s: the server does not say ' +
      'its size', [FUrl]);
  FMemoryStream := TMemoryStream.Create;
  FMemoryStream.Size := FChunkSize;
end;

destructor TDownloadStream.Destroy;
begin
  FMemoryStream.Free;
  FHTTPClient.Free;
  inherited Destroy;
end;

function TDownloadStream.Read(var Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  if (FPosition >= 0) and (Count >= 0) and (FSize - FPosition > 0) then
  begin
    if FSize > Count + FPosition then
      Result := Count
    else
      Result := FSize - FPosition;
    Result := Min(Result, FChunkSize);
    FMemoryStream.Position := 0;
    FMemoryStream.Size := 0;
    FHTTPClient.RequestHeaders.Clear;
    FHTTPClient.AddHeader('Range', 'bytes=' + IntToStr(FPosition) + '-' +
      IntToStr(FPosition + Result - 1));
    try
      FHTTPClient.HTTPMethod('GET', FUrl, FMemoryStream, [200, 206]);
    except
      on E: Exception do
        raise EReadError.CreateFmt('cannot download %s: %s', [FUrl, E.Message]);
    end;
    // 200: the server does not do ranges and sent the whole file. It was
    // copied into Buffer whatever its size (0.9.9ag)
    if (FHTTPClient.ResponseStatusCode = 200) and ((FPosition > 0) or
      (FMemoryStream.Size > Result)) then
      raise EReadError.Create('the server cannot send parts of a file ' +
        '(HTTP ranges): download it first, ' + FUrl);
    Result := Min(FMemoryStream.Size, Result);
    // nothing, before the end: not to be taken for it
    if Result <= 0 then
      raise EReadError.CreateFmt('cannot download %s: it stopped after %d of ' +
        '%d bytes', [FUrl, FPosition, FSize]);
    Move(FMemoryStream.Memory^, Buffer, Result);
    Inc(FPosition, Result);
  end;
end;

function TDownloadStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  case Origin of
    soBeginning:
      FPosition := Offset;
    soCurrent:
      Inc(FPosition, Offset);
    soEnd:
      FPosition := FSize + Offset;
  end;
  Result := FPosition;
end;

constructor TBufferedStream.Create(Stream: TStream; ReadMode: Boolean;
  BufferSize: Integer);
begin
  inherited Create;
  FReadMode := ReadMode;
  FBufSize := 0;
  FBufPos := 0;
  // 0.9.9ak: Stream is ours only once nothing can fail. An error in here runs
  // Destroy, which freed it, and its owner went on to use it.
  GetMem(FMemory, BufferSize);
  FBufferSize := BufferSize;
  if FReadMode then
    FBufSize := Stream.Read(FMemory^, FBufferSize);
  Instance := Stream;
end;

destructor TBufferedStream.Destroy;
begin
  Flush;
  FreeMem(FMemory);
  Instance.Free;
  inherited Destroy;
end;

procedure TBufferedStream.Discard;
begin
  if not FReadMode then
    FBufSize := 0;
end;

function TBufferedStream.GetSize: Int64;
begin
  Result := FSize;
end;

function TBufferedStream.Read(var Buffer; Count: Integer): Integer;
var
  I, FCount: Integer;
  FSrc, FDest: PByte;
begin
  if FReadMode = False then
    raise EReadError.CreateRes(@SReadError);
  Result := 0;
  FCount := Count;
  if (Count <= 0) or (FBufSize = 0) then
    exit;
  while (FCount > 0) and (FBufSize - FBufPos > 0) do
  begin
    FSrc := FMemory + FBufPos;
    FDest := PByte(@Buffer) + (Count - FCount);
    if FCount > (FBufSize - FBufPos) then
      I := (FBufSize - FBufPos)
    else
      I := FCount;
    case I of
      sizeof(Byte):
        PByte(FDest)^ := PByte(FSrc)^;
      sizeof(Word):
        PWord(FDest)^ := PWord(FSrc)^;
      sizeof(cardinal):
        PCardinal(FDest)^ := PCardinal(FSrc)^;
      sizeof(UInt64):
        PUInt64(FDest)^ := PUInt64(FSrc)^;
    else
      Move(FSrc^, FDest^, I);
    end;
    Dec(FCount, I);
    Inc(FBufPos, I);
    if FBufPos = FBufSize then
    begin
      FBufPos := 0;
      FBufSize := Instance.Read(FMemory^, FBufferSize);
    end;
  end;
  Result := Count - FCount;
  Inc(FSize, Result);
end;

function TBufferedStream.Write(const Buffer; Count: Integer): Integer;
var
  I, FCount: Integer;
  FSrc, FDest: PByte;
begin
  if FReadMode = True then
    raise EWriteError.CreateRes(@SWriteError);
  Result := 0;
  if Count <= 0 then
    exit;
  FCount := Count;
  while (FCount > 0) do
  begin
    FSrc := PByte(@Buffer) + (Count - FCount);
    FDest := FMemory + FBufSize;
    if (FBufSize = 0) and (FCount >= FBufferSize) then
    begin
      Instance.WriteBuffer(FSrc^, FBufferSize);
      Dec(FCount, FBufferSize);
    end
    else if (FBufSize = FBufferSize) then
    begin
      Instance.WriteBuffer(FMemory^, FBufSize);
      FBufSize := 0;
    end
    else
    begin
      if FCount > (FBufferSize - FBufSize) then
        I := (FBufferSize - FBufSize)
      else
        I := FCount;
      case I of
        sizeof(Byte):
          PByte(FDest)^ := PByte(FSrc)^;
        sizeof(Word):
          PWord(FDest)^ := PWord(FSrc)^;
        sizeof(cardinal):
          PCardinal(FDest)^ := PCardinal(FSrc)^;
        sizeof(UInt64):
          PUInt64(FDest)^ := PUInt64(FSrc)^;
      else
        Move(FSrc^, FDest^, I);
      end;
      Dec(FCount, I);
      Inc(FBufSize, I);
    end;
  end;
  Result := Count - FCount;
  Inc(FSize, Result);
end;

procedure TBufferedStream.Flush;
begin
  if (FReadMode = False) and (Instance <> nil) then
  begin
    Instance.WriteBuffer(FMemory^, FBufSize);
    FBufSize := 0;
  end;
end;

constructor TProcessStream.Create(AExecutable, ACommandLine, AWorkDir: String;
  AInput: TStream; AOutput: TStream; AError: TStream;
  const AEnvironment: TStringArray);
begin
  inherited Create;
  FEnvironment := AEnvironment;
  FInput := AInput;
  FOutput := AOutput;
  FError := AError;
  FExecutable := AExecutable;
  FCommandLine := ACommandLine;
  FWorkDir := AWorkDir;
  FExitCode := -1;
  FInSize := 0;
  FOutSize := 0;
  FTask := TTask.Create;
  FTask2 := TTask.Create;
  FRunner := FindInProcess(AExecutable);
end;

{$IFDEF MSWINDOWS}
destructor TProcessStream.Destroy;
begin
  LibFree;
  CloseHandleEx(FStdinr);
  CloseHandleEx(FStdinw);
  CloseHandleEx(FStdoutr);
  CloseHandleEx(FStdoutw);
  CloseHandleEx(FStderrr);
  CloseHandleEx(FStderrw);
  CloseHandleEx(FProcessInfo.hProcess);
  FTask.Free;
  FTask2.Free;
  inherited Destroy;
end;

function TProcessStream.Read(var Buffer; Count: LongInt): LongInt;
var
  BytesRead: DWORD;
begin
  Result := 0;
  if FOutClosed then
    exit;
  if Assigned(FRunner) then
  begin
    if Assigned(FOutput) then
      raise EReadError.CreateRes(@SReadError);
    Result := Max(0, FileRead(FLibOut, Buffer, Count));
    Inc(FOutSize, Result);
    exit;
  end;
  if Assigned(FOutput) then
    raise EReadError.CreateRes(@SReadError);
  if ReadFile(FStdoutr, Buffer, Count, BytesRead, nil) then
    Result := BytesRead;
  Inc(FOutSize, Result);
end;

function TProcessStream.Write(const Buffer; Count: LongInt): LongInt;
var
  BytesWritten: DWORD;
  Res: Boolean;
begin
  Result := 0;
  if Assigned(FRunner) then
  begin
    if Assigned(FInput) then
      raise EWriteError.CreateRes(@SWriteError);
    if Count = 0 then
      CloseHandleEx(FLibIn)
    else
      Result := Max(0, FileWrite(FLibIn, Buffer, Count));
    if (Count > 0) and (Result <= 0) then
      FInputFailed := True;
    Inc(FInSize, Result);
    exit;
  end;
  if Assigned(FInput) then
    raise EWriteError.CreateRes(@SWriteError);
  if Count = 0 then
    CloseHandleEx(FStdinw)
  else if WriteFile(FStdinw, Buffer, Count, BytesWritten, nil) then
    Result := BytesWritten;
  if (Count > 0) and (Result <= 0) then
    FInputFailed := True;
  Inc(FInSize, Result);
end;

procedure TProcessStream.ExecReadTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesRead: DWORD;
begin
  // closed also when the output cannot be written: see LibReadTask
  try
    while ReadFile(FStdoutr, Buffer[0], Length(Buffer), BytesRead, nil) and
      (BytesRead > 0) do
    begin
      Inc(FOutSize, BytesRead);
      FOutput.WriteBuffer(Buffer[0], BytesRead);
    end;
  finally
    CloseHandleEx(FStdoutr);
  end;
end;

procedure TProcessStream.ExecWriteTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesWritten: DWORD;
begin
  // closed also when the input cannot be read: the program waited for more
  try
    BytesWritten := FInput.Read(Buffer[0], BufferSize);
    while WriteFile(FStdinw, Buffer[0], BytesWritten, BytesWritten, nil) and
      (BytesWritten > 0) do
    begin
      Inc(FInSize, BytesWritten);
      BytesWritten := FInput.Read(Buffer[0], BufferSize);
    end;
  finally
    CloseHandleEx(FStdinw);
  end;
end;

procedure TProcessStream.ExecErrorTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesRead: DWORD;
begin
  while ReadFile(FStderrr, Buffer[0], Length(Buffer), BytesRead, nil) and
    (BytesRead > 0) do
    if Assigned(FError) then
      FError.WriteBuffer(Buffer[0], BytesRead);
  CloseHandleEx(FStderrr);
end;

function TProcessStream.Execute: Boolean;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
var
  StartupInfo: TStartupInfo;
  dwExitCode: DWORD;
  LWorkDir: PChar;
  EnvBlock: AnsiString;
  EnvPtr: Pointer;
  I, J: Integer;
  S: String;
  Overridden: Boolean;
begin
  Result := False;
  if Assigned(FRunner) then
    exit(LibExecute);
  // The environment the caller adds (SREP_SEED_HEX for srep, from -seed) was
  // never passed here: CreateProcess got nil, the parent's environment, so on
  // Windows -seed did not reach srep and its archives were not reproducible.
  // A block of the parent's variables, with these added or replaced.
  EnvPtr := nil;
  if Length(FEnvironment) > 0 then
  begin
    EnvBlock := '';
    for I := 1 to GetEnvironmentVariableCount do
    begin
      S := GetEnvironmentString(I);
      if S = '' then
        continue;
      Overridden := False;
      for J := Low(FEnvironment) to High(FEnvironment) do
        if (Pos('=', S) > 1) and SameText(Copy(S, 1, Pos('=', S)),
          Copy(FEnvironment[J], 1, Pos('=', FEnvironment[J]))) then
          Overridden := True;
      if not Overridden then
        EnvBlock := EnvBlock + AnsiString(S) + #0;
    end;
    for J := Low(FEnvironment) to High(FEnvironment) do
      EnvBlock := EnvBlock + AnsiString(FEnvironment[J]) + #0;
    EnvBlock := EnvBlock + #0;
    EnvPtr := PAnsiChar(EnvBlock);
  end;
  CreatePipe(FStdinr, FStdinw, @PipeSecurityAttributes, 0);
  CreatePipe(FStdoutr, FStdoutw, @PipeSecurityAttributes, 0);
  CreatePipe(FStderrr, FStderrw, @PipeSecurityAttributes, 0);
  SetHandleInformation(FStdinw, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(FStdoutr, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(FStderrr, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := FStdinr;
  StartupInfo.hStdOutput := FStdoutw;
  StartupInfo.hStdError := FStderrw;
  ZeroMemory(@FProcessInfo, sizeof(FProcessInfo));
  if FWorkDir <> '' then
    LWorkDir := Pointer(FWorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + FExecutable + '" ' + FCommandLine, True, 0, EnvPtr,
    LWorkDir, StartupInfo, FProcessInfo) then
  begin
    CloseHandleEx(FProcessInfo.hThread);
    CloseHandleEx(FStdinr);
    CloseHandleEx(FStdoutw);
    CloseHandleEx(FStderrw);
    FTask2.Perform(ExecErrorTask);
    FTask2.Start;
    if Assigned(FOutput) and not Assigned(FInput) then
    begin
      FTask.Perform(ExecReadTask);
      FTask.Start;
      Result := True;
    end
    else if Assigned(FInput) and not Assigned(FOutput) then
    begin
      FTask.Perform(ExecWriteTask);
      FTask.Start;
      Result := True;
    end
    else if Assigned(FInput) and Assigned(FOutput) then
    begin
      FTask.Perform(ExecReadTask);
      FTask.Start;
      ExecWriteTask;
      FTask.Wait;
      WaitForSingleObject(FProcessInfo.hProcess, INFINITE);
      GetExitCodeProcess(FProcessInfo.hProcess, dwExitCode);
      CloseHandleEx(FProcessInfo.hProcess);
      if FTask.Status <> TThreadStatus.tsErrored then
        FTask.RaiseLastError;
      Result := dwExitCode = 0;
    end;
  end
  else
  begin
    CloseHandleEx(FStdinr);
    CloseHandleEx(FStdinw);
    CloseHandleEx(FStdoutr);
    CloseHandleEx(FStdoutw);
    CloseHandleEx(FStderrr);
    CloseHandleEx(FStderrw);
    RaiseLastOSError;
  end;
end;

procedure TProcessStream.Wait;
begin
  if Assigned(FRunner) then
    FLibTask.Wait
  else
    WaitForSingleObject(FProcessInfo.hProcess, INFINITE);
end;

function TProcessStream.Done: Boolean;
var
  dwExitCode: DWORD;
begin
  Result := False;
  if Assigned(FRunner) then
    exit(LibDone);
  // 0.9.9af: an end that a task uses is closed by that task. Closed here, the
  // rest of the program's output was lost when ytool's output was slow, with
  // exit code 0 (precomp -e).
  if not Assigned(FInput) then
    CloseHandleEx(FStdinw);
  if not Assigned(FOutput) then
    CloseHandleEx(FStdoutr);
  FTask.Wait;
  FTask2.Wait;
  WaitForSingleObject(FProcessInfo.hProcess, INFINITE);
  GetExitCodeProcess(FProcessInfo.hProcess, dwExitCode);
  CloseHandleEx(FProcessInfo.hProcess);
  FExitCode := Integer(dwExitCode);
  if FTask.Status <> TThreadStatus.tsErrored then
    FTask.RaiseLastError;
  Result := (dwExitCode = 0) and not OutputFailed;
end;

function TProcessStream.Running: Boolean;
begin
  if Assigned(FRunner) then
    Result := FLibRunning
  else
    Result := WaitForSingleObject(FProcessInfo.hProcess, 0) = WAIT_TIMEOUT;
end;
{$ELSE}
destructor TProcessStream.Destroy;
begin
  LibFree;
  FProcess.Free;
  FTask.Free;
  FTask2.Free;
  inherited Destroy;
end;

function TProcessStream.Read(var Buffer; Count: LongInt): LongInt;
begin
  if Assigned(FOutput) then
    raise EReadError.CreateRes(@SReadError);
  if FOutClosed then
    exit(0);
  if Assigned(FRunner) then
  begin
    Result := Max(0, FileRead(FLibOut, Buffer, Count));
    Inc(FOutSize, Result);
    exit;
  end;
  Result := FProcess.Output.Read(Buffer, Count);
  Inc(FOutSize, Result);
end;

function TProcessStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  if Assigned(FInput) then
    raise EWriteError.CreateRes(@SWriteError);
  if Assigned(FRunner) then
  begin
    if Count = 0 then
      CloseHandleEx(FLibIn)
    else
      Result := Max(0, FileWrite(FLibIn, Buffer, Count));
    if (Count > 0) and (Result <= 0) then
      FInputFailed := True;
    Inc(FInSize, Result);
    exit;
  end;
  if Count = 0 then
    FProcess.CloseInput
  else
    Result := FProcess.Input.Write(Buffer, Count);
  if (Count > 0) and (Result <= 0) then
    FInputFailed := True;
  Inc(FInSize, Result);
end;

procedure TProcessStream.ExecReadTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  // closed also when the output cannot be written: see LibReadTask
  try
    repeat
      BytesRead := FProcess.Output.Read(Buffer[0], BufferSize);
      if BytesRead > 0 then
      begin
        Inc(FOutSize, BytesRead);
        FOutput.WriteBuffer(Buffer[0], BytesRead);
      end;
    until BytesRead <= 0;
  finally
    FProcess.CloseOutput;
  end;
end;

procedure TProcessStream.ExecWriteTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  // closed also when the input cannot be read: the program waited for more
  try
    BytesRead := FInput.Read(Buffer[0], BufferSize);
    while BytesRead > 0 do
    begin
      FProcess.Input.WriteBuffer(Buffer[0], BytesRead);
      Inc(FInSize, BytesRead);
      BytesRead := FInput.Read(Buffer[0], BufferSize);
    end;
  finally
    FProcess.CloseInput;
  end;
end;

procedure TProcessStream.ExecErrorTask;
const
  BufferSize = 65536;
var
  Buffer: array [0 .. BufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  repeat
    BytesRead := FProcess.Stderr.Read(Buffer[0], BufferSize);
    if (BytesRead > 0) and Assigned(FError) then
      FError.WriteBuffer(Buffer[0], BytesRead);
  until BytesRead <= 0;
end;

function TProcessStream.Execute: Boolean;
var
  I: Integer;
begin
  Result := False;
  if Assigned(FRunner) then
    exit(LibExecute);
  FProcess := TProcess.Create(nil);
  FProcess.Executable := '/bin/sh';
  FProcess.Parameters.Add('-c');
  FProcess.Parameters.Add('"' + FExecutable + '" ' + FCommandLine);
  if FWorkDir <> '' then
    FProcess.CurrentDirectory := FWorkDir
  else
    FProcess.CurrentDirectory := GetCurrentDir;
  FProcess.Options := [poUsePipes];
  if Length(FEnvironment) > 0 then
    for I := 0 to High(FEnvironment) do
      FProcess.Environment.Add(FEnvironment[I]);
  StartProcess(FProcess);
  FTask2.Perform(ExecErrorTask);
  FTask2.Start;
  if Assigned(FOutput) and not Assigned(FInput) then
  begin
    FTask.Perform(ExecReadTask);
    FTask.Start;
    Result := True;
  end
  else if Assigned(FInput) and not Assigned(FOutput) then
  begin
    FTask.Perform(ExecWriteTask);
    FTask.Start;
    Result := True;
  end
  else if Assigned(FInput) and Assigned(FOutput) then
  begin
    FTask.Perform(ExecReadTask);
    FTask.Start;
    ExecWriteTask;
    FTask.Wait;
    FProcess.WaitOnExit;
    if FTask.Status <> TThreadStatus.tsErrored then
      FTask.RaiseLastError;
    Result := FProcess.ExitStatus = 0;
  end;
end;

procedure TProcessStream.Wait;
begin
  if Assigned(FRunner) then
    FLibTask.Wait
  else
    FProcess.WaitOnExit;
end;

function TProcessStream.Done: Boolean;
begin
  if Assigned(FRunner) then
    exit(LibDone);
  // with FInput, ExecWriteTask uses it and closes it
  if not Assigned(FInput) then
    FProcess.CloseInput;
  FTask.Wait;
  FTask2.Wait;
  FProcess.WaitOnExit;
  // ExitStatus is the raw wait() status (4 << 8 for exit 4); ExitCode is it.
  FExitCode := FProcess.ExitCode;
  // FPC's ExitCode read 0 for a program that exited 3 under /bin/sh -c
  if (FExitCode = 0) and (FProcess.ExitStatus <> 0) then
    if FProcess.ExitStatus > 255 then
      FExitCode := (FProcess.ExitStatus shr 8) and $FF
    else
      FExitCode := FProcess.ExitStatus;
  if FTask.Status <> TThreadStatus.tsErrored then
    FTask.RaiseLastError;
  Result := (FProcess.ExitStatus = 0) and not OutputFailed;
end;

function TProcessStream.Running: Boolean;
begin
  if Assigned(FRunner) then
    Result := FLibRunning
  else
    Result := FProcess.Running;
end;
{$ENDIF}

// ---- in-process mode ------------------------------------------------------

var
  InProcessNames: TArray<String>;
  InProcessRunners: TArray<TInProcessRunner>;

procedure RegisterInProcess(const ExeNames: array of String;
  Runner: TInProcessRunner);
var
  I: Integer;
begin
  for I := Low(ExeNames) to High(ExeNames) do
  begin
    Insert(ExeNames[I], InProcessNames, Length(InProcessNames));
    Insert(Runner, InProcessRunners, Length(InProcessRunners));
  end;
end;

function FindInProcess(const Executable: String): TInProcessRunner;
var
  I: Integer;
begin
  Result := nil;
  for I := Low(InProcessNames) to High(InProcessNames) do
    if SameText(ExtractFileName(Executable), InProcessNames[I]) then
      exit(InProcessRunners[I]);
end;

// A pipe whose ends no child process inherits.
function LibPipe(out R, W: THandle): Boolean;
{$IFDEF UNIX}
var
  Fds: TFilDes;
{$ENDIF}
begin
{$IFDEF MSWINDOWS}
  Result := CreatePipe(R, W, nil, 0);
{$ELSE}
  Result := FpPipe(Fds) = 0;
  if Result then
  begin
    R := Fds[0];
    W := Fds[1];
    FpFcntl(R, F_SETFD, 1); // FD_CLOEXEC
    FpFcntl(W, F_SETFD, 1);
  end;
{$ENDIF}
end;

function TProcessStream.OutputFailed: Boolean;
begin
  Result := Assigned(FOutput) and (FTask.Status = TThreadStatus.tsErrored);
end;

procedure TProcessStream.CloseOutput;
begin
  if FOutClosed or Assigned(FOutput) then
    exit;
  FOutClosed := True;
  if Assigned(FRunner) then
    CloseHandleEx(FLibOut)
  else
{$IFDEF MSWINDOWS}
    CloseHandleEx(FStdoutr);
{$ELSE}
  if Assigned(FProcess) then
    FProcess.CloseOutput;
{$ENDIF}
end;

procedure TProcessStream.LibRunTask;
begin
  try
    FLibExit := FRunner(FCommandLine, FWorkDir, FEnvironment, FChildIn,
      FChildOut, FChildErr);
  finally
    // the runner closed them
    FChildIn := 0;
    FChildOut := 0;
    FChildErr := 0;
    FLibRunning := False;
  end;
end;

procedure TProcessStream.LibReadTask;
var
  Buffer: array [0 .. 65535] of Byte;
  N: Integer;
begin
  // 0.9.9ad: closed also when the output cannot be written (full disk, reader
  // gone): the runner waited for ever for somebody to empty the pipe.
  try
    repeat
      N := FileRead(FLibOut, Buffer[0], Length(Buffer));
      if N > 0 then
      begin
        Inc(FOutSize, N);
        FOutput.WriteBuffer(Buffer[0], N);
      end;
    until N <= 0;
  finally
    CloseHandleEx(FLibOut);
  end;
end;

procedure TProcessStream.LibWriteTask;
var
  Buffer: array [0 .. 65535] of Byte;
  N: Integer;
begin
  try
    N := FInput.Read(Buffer[0], Length(Buffer));
    while (N > 0) and (FileWrite(FLibIn, Buffer[0], N) = N) do
    begin
      Inc(FInSize, N);
      N := FInput.Read(Buffer[0], Length(Buffer));
    end;
  finally
    CloseHandleEx(FLibIn);
  end;
end;

procedure TProcessStream.LibErrorTask;
var
  Buffer: array [0 .. 65535] of Byte;
  N: Integer;
begin
  repeat
    N := FileRead(FLibErr, Buffer[0], Length(Buffer));
    if (N > 0) and Assigned(FError) then
      FError.WriteBuffer(Buffer[0], N);
  until N <= 0;
  CloseHandleEx(FLibErr);
end;

function TProcessStream.LibExecute: Boolean;
begin
  Result := False;
  if not(LibPipe(FChildIn, FLibIn) and LibPipe(FLibOut, FChildOut) and
    LibPipe(FLibErr, FChildErr)) then
    RaiseLastOSError;
  FLibRunning := True;
  FLibExit := -1;
  FLibTask := TTask.Create;
  FLibTask.Perform(LibRunTask);
  FLibTask.Start;
  FTask2.Perform(LibErrorTask);
  FTask2.Start;
  if Assigned(FOutput) and not Assigned(FInput) then
  begin
    FTask.Perform(LibReadTask);
    FTask.Start;
    Result := True;
  end
  else if Assigned(FInput) and not Assigned(FOutput) then
  begin
    FTask.Perform(LibWriteTask);
    FTask.Start;
    Result := True;
  end
  else if Assigned(FInput) and Assigned(FOutput) then
  begin
    FTask.Perform(LibReadTask);
    FTask.Start;
    LibWriteTask;
    FTask.Wait;
    FLibTask.Wait;
    if FTask.Status <> TThreadStatus.tsErrored then
      FTask.RaiseLastError;
    Result := FLibExit = 0;
  end
  else
    Result := True;
end;

function TProcessStream.LibDone: Boolean;
begin
  // with FInput, LibWriteTask uses it and closes it (closed here, it went on
  // writing to handle 0, the terminal)
  if not Assigned(FInput) then
    CloseHandleEx(FLibIn);
  FTask.Wait;
  FTask2.Wait;
  FLibTask.Wait;
  FExitCode := FLibExit;
  if FTask.Status <> TThreadStatus.tsErrored then
    FTask.RaiseLastError;
  Result := (FLibExit = 0) and not OutputFailed;
end;

procedure TProcessStream.LibFree;
begin
  if not Assigned(FRunner) then
    exit;
  if Assigned(FLibTask) then
  begin
    if not Assigned(FInput) then
      CloseHandleEx(FLibIn);
    FLibTask.Wait;
    FTask.Wait;
    FTask2.Wait;
    FreeAndNil(FLibTask);
  end;
  CloseHandleEx(FLibIn);
  CloseHandleEx(FLibOut);
  CloseHandleEx(FLibErr);
end;

constructor TStoreStream.Create(ASize: NativeInt);
begin
  inherited Create(False, GetMemory(ASize), ASize);
end;

destructor TStoreStream.Destroy;
begin
  if Assigned(FOnFull) then
    if Size > 0 then
      FOnFull(Self);
  if Assigned(FMemory) then
    FreeMemory(FMemory);
  inherited Destroy;
end;

function TStoreStream.Write(const Buffer; Count: Integer): Integer;
begin
  if FSize = FMaxSize then
  begin
    if Assigned(FOnFull) then
      FOnFull(Self);
    Position := 0;
    Size := 0;
  end;
  Result := inherited Write(Buffer, Count);
end;

procedure TStoreStream.Flush;
begin
  if Assigned(FOnFull) then
    if Size > 0 then
      FOnFull(Self);
  Position := 0;
  Size := 0;
end;

constructor TCacheReadStream.Create(Input, Cache: TStream;
  AComp: TCacheCompression);
begin
  inherited Create;
  FSync.Init;
  FInput := Input;
  FCache := Cache;
  FPosition1 := 0;
  FPosition2 := 0;
  FUsedSize := 0;
  if Assigned(FCache) then
    FMaxSize := FCache.Size
  else
    FMaxSize := 0;
  FDone := False;
  FComp := AComp;
  FTask := TTask.Create;
  FTask.Perform(CacheMemory);
  if FMaxSize > FBufferSize then
  begin
    FStorage1 := TStoreStream.Create(FBufferSize);
    FStorage1.OnFull := FOnFull;
    FStorage2 := TMemoryStreamEx.Create(False, GetMemory(FBufferSize),
      FBufferSize);
    case FComp of
      ccLZ4:
        FCompBufferSize := LZ4_compressBound(FBufferSize);
      ccZSTD:
        begin
          FCCtx := ZSTD_createCCtx;
          FDCtx := ZSTD_createDCtx;
          FCompBufferSize := ZSTD_compressBound(FBufferSize);
        end;
    else
      FCompBufferSize := FBufferSize;
    end;
    if FComp > ccNone then
      GetMem(FCompBuffer, FCompBufferSize);
    FTask.Start;
  end;
end;

destructor TCacheReadStream.Destroy;
begin
  FDone := True;
  if FMaxSize > FBufferSize then
  begin
    FTask.Wait;
    case FComp of
      ccZSTD:
        begin
          ZSTD_freeCCtx(FCCtx);
          ZSTD_freeDCtx(FDCtx);
        end;
    end;
    FStorage1.Free;
    if Assigned(FStorage2) and Assigned(FStorage2.Memory) then
      FreeMemory(FStorage2.Memory);
    FStorage2.Free;
    if FComp > ccNone then
      FreeMem(FCompBuffer);
  end;
  FTask.Free;
  if FMaxSize > FBufferSize then
    FCache.Free;
  FSync.Done;
  inherited Destroy;
end;

procedure TCacheReadStream.DoCache;
begin
  CopyStream(FInput, FStorage1, Int64.MaxValue, FCallback);
  if not FDone then
    FStorage1.Flush;
end;

// 0.9.9au: an error here (the input cannot be read, or a file got shorter) left
// FDone unset, and Read waited for ever for data that would not come
procedure TCacheReadStream.CacheMemory;
begin
  try
    DoCache;
  except
    on E: Exception do
    begin
      FFailClass := ExceptClass(E.ClassType);
      FFailMsg := E.Message;
      ReadWriteBarrier;
      FFailed := True;
    end;
  end;
  ReadWriteBarrier;
  FDone := True;
end;

procedure TCacheReadStream.RaiseFailed;
begin
  ReadBarrier;
  raise FFailClass.Create(FFailMsg);
end;

function TCacheReadStream.Read(var Buffer; Count: Integer): Integer;
var
  I: Int64;
  J: Integer;
  Last: Boolean;

  procedure DoRead;
  begin
    J := I;
    if (FPosition2 mod FMaxSize) + FCompBufferSize + J.Size >= FMaxSize then
      FCache.ReadBuffer(FStorage2.Memory^, I)
    else
    begin
      if FComp > ccNone then
      begin
        FCache.ReadBuffer(J, J.Size);
        FCache.ReadBuffer(FCompBuffer^, J);
        I := J.Size + J;
      end;
      case FComp of
        ccLZ4:
          J := ytool_lz4v112_decompress_safe(FCompBuffer, FStorage2.Memory, J,
            FCompBufferSize);
        ccZSTD:
          J := ZSTD_decompressDCtx(FDCtx, FStorage2.Memory, FCompBufferSize,
            FCompBuffer, J);
      else
        FCache.ReadBuffer(FStorage2.Memory^, I);
      end;
    end;
    FStorage2.Size := J;
    AtomicDecrement(FCached, J);
  end;

begin
  if FMaxSize <= FBufferSize then
  begin
    Result := FInput.Read(Buffer, Count);
    exit;
  end;
  if Count <= 0 then
    exit(0);
  if FStorage2.Position = FStorage2.Size then
  begin
    // FDone is looked at before the size: after it, the last data could come
    // in between, and be taken for the end of the input
    repeat
      if FFailed then
        RaiseFailed;
      Last := FDone;
      ReadBarrier;
      AtomicExchange(I, FUsedSize);
      if (I > 0) or Last then
        break;
      Sleep(1);
    until False;
    // (it failed between the two)
    if (I = 0) and FFailed then
      RaiseFailed;
    I := Min(FBufferSize, Min(I, FMaxSize - (FPosition2 mod FMaxSize)));
    if I <= 0 then
      exit(0);
    FSync.Lock;
    try
      FCache.Position := FPosition2 mod FMaxSize;
      DoRead;
    finally
      FSync.UnLock;
    end;
    Inc(FPosition2, I);
    AtomicDecrement(FUsedSize, I);
    FStorage2.Position := 0;
  end;
  Result := FStorage2.Read(Buffer, Count);
end;

function TCacheReadStream.FCallback(ASize: Int64): Boolean;
begin
  Result := FDone = False;
end;

procedure TCacheReadStream.FOnFull(Stream: TStream);
var
  I: Int64;
  J, X: Integer;
  Ptr: PByte;
begin
  X := 0;
  while X < Stream.Size do
  begin
    AtomicExchange(I, FUsedSize);
    while FMaxSize - I < FBufferSize do
    begin
      Sleep(1);
      AtomicExchange(I, FUsedSize);
      if FDone then
        exit;
    end;
    I := Min(Stream.Size - X, Min(FMaxSize - I,
      FMaxSize - (FPosition1 mod FMaxSize)));
    AtomicIncrement(FCached, I);
    Ptr := PByte(TStoreStream(Stream).Memory) + X;
    Inc(X, I);
    FSync.Lock;
    try
      FCache.Position := FPosition1 mod FMaxSize;
      if (FPosition1 mod FMaxSize) + FCompBufferSize + J.Size >= FMaxSize then
        FCache.WriteBuffer(Pointer(Ptr)^, I)
      else
      begin
        case FComp of
          ccLZ4:
            J := LZ4_compress_fast(Pointer(Ptr), FCompBuffer, I,
              FCompBufferSize, 1);
          ccZSTD:
            J := ZSTD_compressCCtx(FCCtx, FCompBuffer, FCompBufferSize,
              Pointer(Ptr), I, 1);
        else
          FCache.WriteBuffer(Pointer(Ptr)^, I);
        end;
        if FComp > ccNone then
        begin
          FCache.WriteBuffer(J, J.Size);
          FCache.WriteBuffer(FCompBuffer^, J);
          I := J.Size + J;
        end;
      end;
    finally
      FSync.UnLock;
    end;
    Inc(FPosition1, I);
    AtomicIncrement(FUsedSize, I);
  end;
end;

function TCacheReadStream.Cached(Compressed: PInt64): Int64;
begin
  AtomicExchange(Result, FUsedSize);
  if Assigned(Compressed) then
    if FComp > ccNone then
      Compressed^ := FCached
    else
      Compressed^ := 0;
end;

constructor TCacheWriteStream.Create(Output, Cache: TStream;
  AComp: TCacheCompression);
begin
  inherited Create;
  FSync.Init;
  FOutput := Output;
  FCache := Cache;
  FPosition1 := 0;
  FPosition2 := 0;
  FUsedSize := 0;
  if Assigned(FCache) then
    FMaxSize := FCache.Size
  else
    FMaxSize := 0;
  FDone := False;
  FComp := AComp;
  FTask := TTask.Create;
  FTask.Perform(CacheMemory);
  if FMaxSize > FBufferSize then
  begin
    GetMem(FBuffer, FBufferSize);
    FStorage := TStoreStream.Create(FBufferSize);
    FStorage.OnFull := FOnFull;
    case FComp of
      ccLZ4:
        FCompBufferSize := LZ4_compressBound(FBufferSize);
      ccZSTD:
        begin
          FCCtx := ZSTD_createCCtx;
          FDCtx := ZSTD_createDCtx;
          FCompBufferSize := ZSTD_compressBound(FBufferSize);
        end;
    else
      FCompBufferSize := FBufferSize;
    end;
    if FComp > ccNone then
      GetMem(FCompBuffer, FCompBufferSize);
    FTask.Start;
  end;
  FCached := 0;
end;

destructor TCacheWriteStream.Destroy;
var
  I: Int64;
begin
  if FMaxSize > FBufferSize then
  begin
    // (an error is Finish's to tell)
    FStorage.OnFull := nil;
    FStorage.Free;
    FDone := True;
    FTask.Wait;
    case FComp of
      ccZSTD:
        begin
          ZSTD_freeCCtx(FCCtx);
          ZSTD_freeDCtx(FDCtx);
        end;
    end;
    FreeMem(FBuffer);
    if FComp > ccNone then
      FreeMem(FCompBuffer);
  end;
  FTask.Free;
  if FMaxSize > FBufferSize then
    FCache.Free;
  FSync.Done;
  inherited Destroy;
end;

procedure TCacheWriteStream.DoCache;
var
  I: Int64;
  J: Integer;
  Last: Boolean;

  procedure DoRead;
  begin
    J := I;
    if (FPosition1 mod FMaxSize) + FCompBufferSize + J.Size >= FMaxSize then
      FCache.ReadBuffer(FBuffer^, I)
    else
    begin
      if FComp > ccNone then
      begin
        FCache.ReadBuffer(J, J.Size);
        FCache.ReadBuffer(FCompBuffer^, J);
        I := J.Size + J;
      end;
      case FComp of
        ccLZ4:
          J := ytool_lz4v112_decompress_safe(FCompBuffer, FBuffer, J, FCompBufferSize);
        ccZSTD:
          J := ZSTD_decompressDCtx(FDCtx, FBuffer, FCompBufferSize,
            FCompBuffer, J);
      else
        FCache.ReadBuffer(FBuffer^, I);
      end;
    end;
    AtomicDecrement(FCached, J);
  end;

begin
  while True do
  begin
    // FDone before the size, as in TCacheReadStream.Read
    repeat
      Last := FDone;
      ReadBarrier;
      AtomicExchange(I, FUsedSize);
      if (I > 0) or Last then
        break;
      Sleep(1);
    until False;
    I := Min(FBufferSize, Min(I, FMaxSize - (FPosition1 mod FMaxSize)));
    if I <= 0 then
      exit;
    FSync.Lock;
    try
      FCache.Position := FPosition1 mod FMaxSize;
      DoRead;
    finally
      FSync.UnLock;
    end;
    FOutput.WriteBuffer(FBuffer^, J);
    Inc(FPosition1, I);
    AtomicDecrement(FUsedSize, I);
    if FDone and (FPosition1 = FPosition2) then
      break;
  end;
end;

// 0.9.9au: an error here (a full disk) was kept in the task: FOnFull waited for
// ever for room, or, with little left to write, nobody was told
procedure TCacheWriteStream.CacheMemory;
begin
  try
    DoCache;
  except
    on E: Exception do
    begin
      FFailClass := ExceptClass(E.ClassType);
      FFailMsg := E.Message;
      ReadWriteBarrier;
      FFailed := True;
    end;
  end;
end;

procedure TCacheWriteStream.RaiseFailed;
begin
  ReadBarrier;
  raise FFailClass.Create(FFailMsg);
end;

procedure TCacheWriteStream.Finish;
begin
  if FMaxSize <= FBufferSize then
    exit;
  FStorage.Flush;
  ReadWriteBarrier;
  FDone := True;
  FTask.Wait;
  if FFailed then
    RaiseFailed;
end;

function TCacheWriteStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  // <=, as the constructor's "> FBufferSize" test for creating FStorage. With
  // "<" a cache of exactly FBufferSize (4 MB: precomp -p8mb, half of which is
  // the write cache) wrote into an FStorage that was never created: access
  // violation, exit 1, a 22-byte .ytp.
  if FMaxSize <= FBufferSize then
  begin
    FOutput.WriteBuffer(Buffer, Count);
    exit(Count);
  end;
  if Count <= 0 then
    exit(0);
  Result := FStorage.Write(Buffer, Count);
end;

procedure TCacheWriteStream.FOnFull(Stream: TStream);
var
  I: Int64;
  J, X, Y: Integer;
  Ptr: PByte;
begin
  X := 0;
  while X < Stream.Size do
  begin
    AtomicExchange(I, FUsedSize);
    if FFailed then
      RaiseFailed;
    while FMaxSize - I < FBufferSize do
    begin
      Sleep(1);
      AtomicExchange(I, FUsedSize);
      if FFailed then
        RaiseFailed;
    end;
    I := Min(Stream.Size - X, Min(FMaxSize - I,
      FMaxSize - (FPosition2 mod FMaxSize)));
    AtomicIncrement(FCached, I);
    Ptr := PByte(TStoreStream(Stream).Memory) + X;
    Inc(X, I);
    FSync.Lock;
    try
      FCache.Position := FPosition2 mod FMaxSize;
      if (FPosition2 mod FMaxSize) + FCompBufferSize + J.Size >= FMaxSize then
        FCache.WriteBuffer(Ptr^, I)
      else
      begin
        case FComp of
          ccLZ4:
            J := LZ4_compress_fast(Pointer(Ptr), FCompBuffer, I,
              FCompBufferSize, 1);
          ccZSTD:
            J := ZSTD_compressCCtx(FCCtx, FCompBuffer, FCompBufferSize,
              Pointer(Ptr), I, 1);
        else
          FCache.WriteBuffer(Ptr^, I);
        end;
        if FComp > ccNone then
        begin
          FCache.WriteBuffer(J, J.Size);
          FCache.WriteBuffer(FCompBuffer^, J);
          I := J.Size + J;
        end;
      end;
    finally
      FSync.UnLock;
    end;
    Inc(FPosition2, I);
    AtomicIncrement(FUsedSize, I);
  end;
end;

function TCacheWriteStream.Cached(Compressed: PInt64): Int64;
begin
  AtomicExchange(Result, FUsedSize);
  if Assigned(Compressed) then
    if FComp > ccNone then
      Compressed^ := FCached
    else
      Compressed^ := 0;
end;

constructor TDataStore1.Create(AInput: TStream; ADynamic: Boolean;
  ASlots, ASize: NativeInt; ATempFile: String);
var
  I: Integer;
begin
  inherited Create;
  FSync.Init;
  FInput := AInput;
  FTemp := nil;
  // Was 'datastore.tmp' for every run: two find/erase/replace/generate in
  // one folder shared it. The process ID keeps them apart.
  // 0.9.9k: next to the output (Cleanup), and deleted by a cancel
  if ATempFile = '' then
    ATempFile := CleanupTempName('datastore')
  else
    CleanupAddTemp(ATempFile);
  FTempFile := ATempFile;
  FTempPos := 0;
  FTaken := 0;
  FDynamic := ADynamic;
  FIndex := 0;
  FSlots := ASlots;
  FSize := ASize;
  // in Int64: on 32 bits (slots + 1) x size wrapped, GetMemory got a small or
  // negative size, and the first write was an access violation (0.9.9g)
  if (Int64(FSlots) + 1) * FSize > High(NativeInt) then
    raise EOutOfMemory.CreateFmt('not enough memory: %d chunks of %d MB do not ' +
      'fit in this process (use fewer threads, -t, or a smaller -c)',
      [FSlots + 1, FSize div (1024 * 1024)]);
  if FDynamic then
  begin
    FMemPtr := GetMemory((FSlots + 1) * FSize);
    FMemStm := TMemoryStreamEx.Create(False, FMemPtr, (FSlots + 1) * FSize);
    FMemStm.Size := (FSlots + 1) * FSize;
  end
  else
  begin
    FMemPtr := GetMemory(FSlots * FSize);
    FMemStm := TMemoryStreamEx.Create(False, FMemPtr, FSlots * FSize);
    FMemStm.Size := FSlots * FSize;
  end;
  SetLength(FMemData, FSlots);
  SetLength(FPositions, FSlots);
  for I := Low(FMemData) to High(FMemData) do
  begin
    if FDynamic then
      FMemData[I] := TMemoryStreamEx.Create(False,
        (PByte(FMemStm.Memory) + (I * FSize)), FSize * 2)
    else
      FMemData[I] := TMemoryStreamEx.Create(False,
        (PByte(FMemStm.Memory) + (I * FSize)), FSize);
    FPositions[I] := (I * FSize) - (Length(FMemData) * FSize);
  end;
  FDone := False;
  FFirstRead := True;
  FLastRead := False;
end;

destructor TDataStore1.Destroy;
var
  I: Integer;
begin
  if Assigned(FTemp) then
  begin
    CleanupSetCloser(FTempFile, nil);
    FTemp.Free;
    DeleteFile(FTempFile);
  end;
  CleanupRemove(FTempFile);
  for I := Low(FMemData) to High(FMemData) do
    FMemData[I].Free;
  FMemStm.Free;
  FreeMemory(FMemPtr);
  FSync.Done;
  inherited Destroy;
end;

procedure TDataStore1.ChangeInput(AInput: TStream);
var
  I: Integer;
begin
  FInput := AInput;
  FIndex := 0;
  FTaken := 0;
  if FDynamic then
    FMemStm.Size := (FSlots + 1) * FSize
  else
    FMemStm.Size := FSlots * FSize;
  for I := Low(FMemData) to High(FMemData) do
  begin
    FMemData[I].Position := 0;
    FMemData[I].Size := 0;
    FPositions[I] := (I * FSize) - (Length(FMemData) * FSize);
  end;
  FDone := False;
  FFirstRead := True;
  FLastRead := False;
end;

function TDataStore1.Read(Index: Integer; Position: NativeInt; var Buffer;
  Count: Integer): Integer;
const
  BuffSize = 65536;
var
  Buff: array [0 .. BuffSize - 1] of Byte;
  I: Integer;
  // Int64: a place in the temporary file, past 2 GB on 32 bits too
  LPos, LMemSize: Int64;
begin
  Result := 0;
  LPos := Position;
  if LPos < 0 then
    exit;
  LMemSize := 0;
  for I := Index to High(FMemData) do
    Inc(LMemSize, IfThen(I = High(FMemData), ActualSize(I), Size(I)));
  if LPos < LMemSize then
  begin
    I := Min(LMemSize - LPos, Count);
    Move((PByte(FMemData[Index].Memory) + LPos)^, Buffer, I);
    Result := I;
  end
  else
  begin
    if Count = 0 then
      exit;
    FSync.Lock;
    try
      if FError <> '' then
        raise EWriteError.Create(FError);
      try
      if not Assigned(FTemp) then
      begin
        FTemp := TFileStreamEx.Create(FTempFile, $100000);
        CleanupSetCloser(FTempFile, TFileStreamEx(FTemp).CleanupRelease);
      end;
      // 0.9.9au: from where the temporary file is read next, not from its
      // start (what was read ahead in an earlier round came again, and the
      // streams of a .xtl were not found), less what LoadEx has taken
      Dec(LPos, LMemSize + FTaken);
      if LPos < 0 then
        exit;
      Inc(LPos, FTempPos);
      if LPos > FTemp.Size then
      begin
        FTemp.Position := FTemp.Size;
        while LPos > FTemp.Size do
        begin
          I := FInput.Read(Buff[0], BuffSize);
          if I = 0 then
            exit;
          FTemp.WriteBuffer(Buff[0], I);
        end;
      end;
      // (not only if it is there already: another thread may have moved it, and
      // the read below found the end)
      if LPos = FTemp.Size then
      begin
        FTemp.Position := LPos;
        I := FInput.Read(Buffer, Count);
        FTemp.WriteBuffer(Buffer, I);
        Result := I;
      end
      else
      begin
        FTemp.Position := LPos;
        Result := FTemp.Read(Buffer, Count)
      end;
      except
        on E: Exception do
        begin
          FError := E.Message;
          raise;
        end;
      end;
    finally
      FSync.UnLock;
    end;
  end;
end;

function TDataStore1.Slot(Index: Integer): TMemoryStream;
begin
  Result := FMemData[Index];
end;

function TDataStore1.Position(Index: Integer): Int64;
begin
  Result := FPositions[Index];
end;

function TDataStore1.Size(Index: Integer): NativeInt;
begin
  Result := Min(FSize, FMemData[Index].Size);
end;

function TDataStore1.ActualSize(Index: Integer): NativeInt;
begin
  Result := FMemData[Index].Size;
end;

function TDataStore1.Slots: NativeInt;
begin
  Result := FSlots;
end;

function TDataStore1.Done: Boolean;
begin
  Result := FDone;
end;

// The next Count bytes of the temporary file, into FBuffer.
// 0.9.9au: what was read stayed in the file until its end was reached, and with
// a reader always ahead (a .xtl) it never was: the file grew to the size of the
// input. What is left goes to its start when it is no more than what was read,
// so that each byte is copied once at most.
function TDataStore1.TempRead(Count: Integer): Integer;
const
  MinDrop = 16 * 1024 * 1024;
  CopySize = 1024 * 1024;
var
  Buff: PByte;
  Done, Left: Int64;
  N: Integer;
begin
  FTemp.Position := FTempPos;
  Result := FTemp.Read(FBuffer[0], Count);
  // (it was taken for the end of the input)
  if Result <= 0 then
    raise EReadError.CreateFmt('cannot read the temporary file %s',
      [FTempFile]);
  Inc(FTempPos, Result);
  Left := FTemp.Size - FTempPos;
  if Left = 0 then
  begin
    FTempPos := 0;
    FTemp.Size := 0;
  end
  else if (FTempPos >= MinDrop) and (FTempPos >= Left) then
  begin
    GetMem(Buff, CopySize);
    try
      Done := 0;
      while Done < Left do
      begin
        N := Min(CopySize, Left - Done);
        FTemp.Position := FTempPos + Done;
        FTemp.ReadBuffer(Buff^, N);
        FTemp.Position := Done;
        FTemp.WriteBuffer(Buff^, N);
        Inc(Done, N);
      end;
    finally
      FreeMem(Buff);
    end;
    FTemp.Size := Left;
    FTempPos := 0;
  end;
end;

procedure TDataStore1.Load;
var
  I: Integer;
  W, X: Int64;
begin
  if FError <> '' then
    raise EWriteError.Create(FError);
  for I := Low(FMemData) to High(FMemData) do
    Inc(FPositions[I], Length(FMemData) * FSize);
  if FDynamic then
  begin
    if FFirstRead then
    begin
      FMemStm.Position := 0;
      FFirstRead := False;
    end
    else
    begin
      W := Min(FSize, Max(0, FMemStm.Position - (FSlots * FSize)));
      Move((PByte(FMemStm.Memory) + (FSlots * FSize))^, FMemStm.Memory^, W);
      FMemStm.Position := W;
    end;
    while FMemStm.Position < FMemStm.Size do
    begin
      if Assigned(FTemp) and (FTempPos < FTemp.Size) then
        X := TempRead(Min(FMemStm.Size - FMemStm.Position, FBufferSize))
      else
        X := FInput.Read(FBuffer[0], Min(FMemStm.Size - FMemStm.Position,
          FBufferSize));
      if X > 0 then
        FMemStm.WriteBuffer(FBuffer[0], X)
      else
      begin
        FLastRead := True;
        break;
      end;
    end;
    for I := Low(FMemData) to High(FMemData) do
      FMemData[I].Size := Min(FSize * 2,
        Max(0, FMemStm.Position - (I * FSize)));
  end
  else
  begin
    FMemStm.Position := 0;
    while FMemStm.Position < FMemStm.Size do
    begin
      if Assigned(FTemp) and (FTempPos < FTemp.Size) then
        X := TempRead(Min(FMemStm.Size - FMemStm.Position, FBufferSize))
      else
        X := FInput.Read(FBuffer[0], Min(FMemStm.Size - FMemStm.Position,
          FBufferSize));
      if X > 0 then
        FMemStm.WriteBuffer(FBuffer[0], X)
      else
      begin
        FDone := True;
        break;
      end;
    end;
    for I := Low(FMemData) to High(FMemData) do
      FMemData[I].Size := Min(FSize, Max(0, FMemStm.Position - (I * FSize)));
  end;
  FDone := FMemData[0].Size = 0;
end;

// 0.9.9au: under the lock of Read. A library plugin can read ahead (ReadFuture)
// from Process, while the main thread is here for the blocks already written:
// both moved in the same temporary file and input, and the .ytp got wrong data
procedure TDataStore1.LoadEx;
begin
  FSync.Lock;
  try
    DoLoadEx;
  finally
    FSync.UnLock;
  end;
end;

procedure TDataStore1.DoLoadEx;
var
  W, X: Int64;
begin
  if FError <> '' then
    raise EWriteError.Create(FError);
  Inc(FPositions[FIndex], Length(FMemData) * FSize);
  if FDynamic then
  begin
    if FIndex = 0 then
    begin
      W := Min(FSize, Max(0, FMemStm.Position - (FSlots * FSize)));
      Move((PByte(FMemStm.Memory) + (FSlots * FSize))^, FMemStm.Memory^, W);
      FMemStm.Position := W;
    end;
    W := FMemStm.Position + FSize;
    while FMemStm.Position < W do
    begin
      if Assigned(FTemp) and (FTempPos < FTemp.Size) then
        X := TempRead(Min(W - FMemStm.Position, FBufferSize))
      else
        X := FInput.Read(FBuffer[0], Min(W - FMemStm.Position, FBufferSize));
      Inc(FTaken, X);
      if X > 0 then
        FMemStm.WriteBuffer(FBuffer[0], X)
      else
      begin
        FLastRead := True;
        break;
      end;
    end;
    FMemData[FIndex].Size :=
      Min(FSize * 2, Max(0, FMemStm.Position - (FIndex * FSize)));
  end
  else
  begin
    FMemStm.Position := FIndex * FSize;
    W := FMemStm.Position + FSize;
    while FMemStm.Position < W do
    begin
      if Assigned(FTemp) and (FTempPos < FTemp.Size) then
        X := TempRead(Min(W - FMemStm.Position, FBufferSize))
      else
        X := FInput.Read(FBuffer[0], Min(W - FMemStm.Position, FBufferSize));
      Inc(FTaken, X);
      if X > 0 then
        FMemStm.WriteBuffer(FBuffer[0], X)
      else
      begin
        FDone := True;
        break;
      end;
    end;
    FMemData[FIndex].Size :=
      Min(FSize, Max(0, FMemStm.Position - (FIndex * FSize)));
  end;
  Inc(FIndex);
  if FIndex = FSlots then
  begin
    FIndex := 0;
    FTaken := 0; // every block is a new one: a new round
  end;
  FDone := FMemData[0].Size = 0;
end;

constructor TDataStore2.Create(ASlots: NativeInt);
var
  I: Integer;
begin
  inherited Create;
  FSlots := ASlots;
  SetLength(FMemData, FSlots);
  SetLength(FPositions, FSlots);
  SetLength(FSizes, FSlots);
  for I := Low(FMemData) to High(FMemData) do
  begin
    FMemData[I] := TMemoryStream.Create;
    FPositions[I] := 0;
    FSizes[I] := 0;
  end;
end;

destructor TDataStore2.Destroy;
var
  I: Integer;
begin
  for I := Low(FMemData) to High(FMemData) do
    FMemData[I].Free;
  inherited Destroy;
end;

function TDataStore2.Slot(Index: Integer): TMemoryStream;
begin
  Result := FMemData[Index];
end;

function TDataStore2.Position(Index: Integer): Int64;
begin
  Result := FPositions[Index];
end;

function TDataStore2.Size(Index: Integer): NativeInt;
begin
  Result := FSizes[Index];
end;

function TDataStore2.ActualSize(Index: Integer): NativeInt;
begin
  Result := FSizes[Index];
end;

function TDataStore2.Slots: NativeInt;
begin
  Result := FSlots;
end;

function TDataStore2.Done: Boolean;
begin
  Result := False;
end;

procedure TDataStore2.Load(Index: Integer; Memory: Pointer; Size: Integer);
begin
  FMemData[Index].WriteBuffer(Memory^, Size);
  Inc(FSizes[Index], Size);
end;

procedure TDataStore2.Reset(Index: Integer);
begin
  FMemData[Index].Position := 0;
  FSizes[Index] := 0;
end;

constructor TDataManager.Create(AStream: TStream);
begin
  inherited Create;
  FStream := AStream;
  FStreamPos := FStream.Position;
  FStreamSize := 0;
end;

destructor TDataManager.Destroy;
begin
  inherited Destroy;
end;

procedure TDataManager.Add(ID: Integer; Size: Integer; Count: Integer);
var
  I: Integer;
  LBlockInfo: TBlockInfo;
begin
  if Count <= 0 then
    exit;
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (FSearchList[I].Count <= 0) and (Size <= FSearchList[I].FullSize) then
    begin
      FSearchList[I].ID := ID;
      FSearchList[I].CurrSize := 0;
      FSearchList[I].Count := Count;
      exit;
    end;
  end;
  LBlockInfo.ID := ID;
  LBlockInfo.Position := FStreamPos + FStreamSize;
  LBlockInfo.CurrSize := 0;
  LBlockInfo.FullSize := Size;
  LBlockInfo.Count := Count;
  Insert(LBlockInfo, FSearchList, Length(FSearchList));
  Inc(FStreamSize, Size);
end;

procedure TDataManager.Write(ID: Integer; Buffer: Pointer; Size: Integer);
var
  I: Integer;
begin
  if Size <= 0 then
    exit;
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (ID = FSearchList[I].ID) and (FSearchList[I].Count > 0) then
    begin
      if FSearchList[I].CurrSize + Size > FSearchList[I].FullSize then
        raise EWriteError.CreateRes(@SWriteError);
      FStream.Position := FSearchList[I].Position + FSearchList[I].CurrSize;
      FStream.WriteBuffer(Buffer^, Size);
      Inc(FSearchList[I].CurrSize, Size);
      exit;
    end;
  end;
  raise Exception.Create('Item not found');
end;

procedure TDataManager.CopyData(ID: Integer; Stream: TStream);
var
  I: Integer;
begin
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (ID = FSearchList[I].ID) and (FSearchList[I].Count > 0) then
    begin
      FStream.Position := FSearchList[I].Position;
      CopyStreamEx(FStream, Stream, FSearchList[I].CurrSize);
      Dec(FSearchList[I].Count);
      exit;
    end;
  end;
  raise Exception.Create('Item not found');
end;

function TDataManager.CopyData(ID: Integer; Data: Pointer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (ID = FSearchList[I].ID) and (FSearchList[I].Count > 0) then
    begin
      FStream.Position := FSearchList[I].Position;
      FStream.ReadBuffer(Data^, FSearchList[I].CurrSize);
      Result := FSearchList[I].CurrSize;
      Dec(FSearchList[I].Count);
      if FSearchList[I].Count = 0 then
        FSearchList[I].ID := -1;
      exit;
    end;
  end;
  raise Exception.Create('Item not found');
end;

procedure TDataManager.Update(ID: Integer; Count: Integer);
var
  I: Integer;
begin
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (ID = FSearchList[I].ID) then
    begin
      FSearchList[I].Count := Count;
      exit;
    end;
  end;
  raise Exception.Create('Item not found');
end;

procedure TDataManager.Reset(ID: Integer);
var
  I: Integer;
begin
  for I := Low(FSearchList) to High(FSearchList) do
  begin
    if (ID = FSearchList[I].ID) and (FSearchList[I].Count > 0) then
    begin
      FSearchList[I].CurrSize := 0;
      exit;
    end;
  end;
  raise Exception.Create('Item not found');
end;

constructor TArgParser.Create(Arguments: TStringDynArray);
var
  I: Integer;
begin
  inherited Create;
  SetLength(FArgs, Length(Arguments));
  for I := Low(FArgs) to High(FArgs) do
    FArgs[I] := Arguments[I];
end;

destructor TArgParser.Destroy;
begin
  SetLength(FArgs, 0);
  inherited Destroy;
end;

{ 0.9.9g: options are matched by prefix, so a shorter one took a longer
  one's argument: -c (scanning range) took -chunk4gb and -cfgzstd..., -o
  (optimise decode) took -oodle<path>, -l took -lz4<path> and -lzo<path>.
  These names are reserved: an argument that starts with one of them belongs
  to it, never to a shorter option it starts with. (Not the families read
  through a short option on purpose: -d reads -dd, -ddo, -db, -dm; -s, -sp;
  -l, -lm.) }
const
  ReservedOptions: array [0 .. 10] of String = ('-chunk', '-cfg', '-zsp',
    '-zlib', '-zstd', '-lz4', '-lzo', '-oodle', '-srep', '-osrep', '-cancel');

function TArgParser.Owns(const Arg, Parameter: String): Boolean;
var
  R: String;
begin
  Result := Arg.StartsWith(Parameter, False);
  if Result then
    for R in ReservedOptions do
      if (R.Length > Parameter.Length) and R.StartsWith(Parameter, False) and
        Arg.StartsWith(R, False) then
        exit(False);
end;

procedure TArgParser.Add(Arguments: String);
var
  I: Integer;
  List: TStringDynArray;
begin
  if Arguments = '' then
    exit;
  List := DecodeStr(Arguments, ' ');
  for I := Low(List) to High(List) do
    Insert(List[I], FArgs, Length(FArgs));
end;

function TArgParser.AsString(Parameter: String; Index: Integer;
  Default: String): String;
var
  I, J: Integer;
begin
  Result := Default;
  J := 0;
  for I := Low(FArgs) to High(FArgs) do
    if Owns(FArgs[I], Parameter) then
    begin
      if J >= Index then
      begin
        Result := FArgs[I].Substring(Parameter.Length);
        break;
      end
      else
        Inc(J);
    end;
end;

function TArgParser.AsInteger(Parameter: String; Index: Integer;
  Default: Integer): Integer;
var
  I, J: Integer;
begin
  Result := Default;
  J := 0;
  for I := Low(FArgs) to High(FArgs) do
    if Owns(FArgs[I], Parameter) then
    begin
      if J >= Index then
      begin
        try
          Result := FArgs[I].Substring(Parameter.Length).ToInteger;
          break;
        except
        end;
      end
      else
        Inc(J);
    end;
end;

function TArgParser.AsFloat(Parameter: String; Index: Integer;
  Default: Single): Single;
var
  I, J: Integer;
begin
  Result := Default;
  J := 0;
  for I := Low(FArgs) to High(FArgs) do
    if Owns(FArgs[I], Parameter) then
    begin
      if J >= Index then
      begin
        try
          Result := FArgs[I].Substring(Parameter.Length).ToSingle;
          break;
        except
        end;
      end
      else
        Inc(J);
    end;
end;

function TArgParser.AsBoolean(Parameter: String; Index: Integer;
  Default: Boolean): Boolean;
var
  I, J: Integer;
begin
  Result := Default;
  J := 0;
  for I := Low(FArgs) to High(FArgs) do
    if Owns(FArgs[I], Parameter) then
    begin
      if J >= Index then
      begin
        if SameText(Parameter, FArgs[I]) then
        begin
          Result := True;
          break;
        end
        else
          try
            Result := FArgs[I].Substring(Parameter.Length).ToBoolean;
            break;
          except
          end;
      end
      else
        Inc(J);
    end;
end;

constructor TDynamicEntropy.Create(ARange: Integer);
var
  I: Integer;
begin
  inherited Create;
  SetLength(FFirstBytes, ARange);
  FFirstBytesPos := 0;
  FEntropy := 0.00;
  FIndex := 0;
  FRange := ARange;
  FillChar(F1[0], sizeof(F1), 0);
  F1[0] := FRange;
  SetLength(F2, FRange);
  FillChar(F2[0], Length(F2), 0);
  SetLength(F3, FRange + 1);
  for I := Low(F3) to High(F3) do
  begin
    F3[I] := I / FRange;
    if I > 0 then
      F3[I] := (F3[I] * log2(F3[I]));
  end;
end;

destructor TDynamicEntropy.Destroy;
begin
  SetLength(FFirstBytes, 0);
  SetLength(F2, 0);
  SetLength(F3, 0);
  inherited Destroy;
end;

procedure TDynamicEntropy.Reset;
begin
  FFirstBytesPos := 0;
  FEntropy := 0.00;
  FIndex := 0;
  FillChar(F1[0], sizeof(F1), 0);
  F1[0] := FRange;
  FillChar(F2[0], Length(F2), 0);
end;

function TDynamicEntropy.Value: Single;
begin
  if FFirstBytesPos < FRange then
    Result := CalculateEntropy(@FFirstBytes[0], Succ(FFirstBytesPos))
  else
    Result := Abs(FEntropy);
end;

procedure TDynamicEntropy.AddByte(AByte: Byte);
begin
  if FFirstBytesPos < FRange then
  begin
    FFirstBytes[FFirstBytesPos] := AByte;
    Inc(FFirstBytesPos);
  end;
  if F2[FIndex] <> AByte then
  begin
    FEntropy := FEntropy - (F3[F1[F2[FIndex]]] - F3[Pred(F1[F2[FIndex]])]);
    Dec(F1[F2[FIndex]]);
    FEntropy := FEntropy + (F3[Succ(F1[AByte])] - F3[F1[AByte]]);
    Inc(F1[AByte]);
    F2[FIndex] := AByte;
  end;
  if Succ(FIndex) = FRange then
    FIndex := 0
  else
    Inc(FIndex);
end;

procedure TDynamicEntropy.AddData(AData: Pointer; Size: Integer);
var
  I: Integer;
begin
  for I := 0 to Size - 1 do
    AddByte((PByte(AData) + I)^);
end;

var
  CRC32Table: array [0 .. 255] of longword;
  CRC32Ready: Boolean = False;

// zlib's crc32() (reflected 0xEDB88320, inverted in and out), in Pascal: the
// FPC ZLib unit bound the system libz (a NEEDED of ytool) just for this
function CRC32(CRC: longword; buf: PByte; len: cardinal): longword;
var
  I, J: Integer;
  C: longword;
begin
  if not CRC32Ready then
  begin
    for I := 0 to 255 do
    begin
      C := I;
      for J := 0 to 7 do
        if C and 1 <> 0 then
          C := (C shr 1) xor $EDB88320
        else
          C := C shr 1;
      CRC32Table[I] := C;
    end;
    CRC32Ready := True;
  end;
  if buf = nil then
    exit(0);
  Result := CRC xor $FFFFFFFF;
  while len > 0 do
  begin
    Result := CRC32Table[(Result xor buf^) and $FF] xor (Result shr 8);
    Inc(buf);
    Dec(len);
  end;
  Result := Result xor $FFFFFFFF;
end;

function Hash32(CRC: longword; buf: PByte; len: cardinal): longword;
begin
  Result := crc32c(CRC, PAnsiChar(buf), len);
end;

procedure XORBuffer(InBuff: PByte; InSize: Integer; KeyBuff: PByte;
  KeySize: Integer);
var
  I: Integer;
begin
  Assert(Assigned(InBuff));
  Assert(Assigned(KeyBuff));
  for I := 0 to InSize - 1 do
  begin
    InBuff^ := InBuff^ xor KeyBuff^;
    Inc(InBuff);
    Inc(KeyBuff);
    if I mod KeySize = Pred(KeySize) then
      KeyBuff := KeyBuff - KeySize;
  end;
end;

function GenerateGUID: string;
var
  GUID: TGUID;
begin
  CreateGUID(GUID);
  Result := GUIDToString(GUID);
end;

function CalculateEntropy(Buffer: Pointer; BufferSize: Integer): Single;
var
  Entropy: Single;
  Entries: array [0 .. 255] of Integer;
  I: Integer;
  Temp: Single;
begin
  Entropy := 0.00;
  if BufferSize > 0 then
  begin
    FillChar(Entries[0], sizeof(Entries), 0);
    for I := 0 to (BufferSize - 1) do
      Inc(Entries[(PByte(Buffer) + I)^]);
    for I := Low(Entries) to High(Entries) do
    begin
      Temp := Entries[I] / BufferSize;
      if (Temp > 0) then
        Entropy := Entropy + Temp * log2(Temp);
    end;
  end;
  Result := Abs(Entropy);
end;

function CopyStream(AStream1, AStream2: TStream; ASize: Int64;
  ACallback: TCopyCallback): Int64;
const
  FBufferSize = 65536;
var
  I: Integer;
  FSize: Int64;
  FBuff: array [0 .. FBufferSize - 1] of Byte;
begin
  Result := 0;
  if ASize <= 0 then
    exit;
  FSize := ASize;
  I := AStream1.Read(FBuff[0], Min(FBufferSize, FSize));
  while I > 0 do
  begin
    AStream2.WriteBuffer(FBuff[0], I);
    Dec(FSize, I);
    if Assigned(ACallback) then
      if not ACallback(ASize - FSize) then
        break;
    Result := ASize - FSize;
    I := AStream1.Read(FBuff[0], Min(FBufferSize, FSize));
  end;
end;

procedure CopyStreamEx(AStream1, AStream2: TStream; ASize: Int64;
  ACallback: TCopyCallback);
const
  FBufferSize = 65536;
var
  I: Integer;
  FSize: Int64;
  FBuff: array [0 .. FBufferSize - 1] of Byte;
begin
  if ASize <= 0 then
    exit;
  FSize := ASize;
  I := Min(FBufferSize, FSize);
  AStream1.ReadBuffer(FBuff[0], I);
  while I > 0 do
  begin
    AStream2.WriteBuffer(FBuff[0], I);
    Dec(FSize, I);
    if Assigned(ACallback) then
      if not ACallback(ASize - FSize) then
        break;
    I := Min(FBufferSize, FSize);
    AStream1.ReadBuffer(FBuff[0], I);
  end;
end;

function EndianSwap(A: Single): Single;
var
  C: array [0 .. 3] of Byte absolute Result;
  d: array [0 .. 3] of Byte absolute A;
begin
  C[0] := d[3];
  C[1] := d[2];
  C[2] := d[1];
  C[3] := d[0];
end;

function EndianSwap(A: double): double;
var
  C: array [0 .. 7] of Byte absolute Result;
  d: array [0 .. 7] of Byte absolute A;
begin
  C[0] := d[7];
  C[1] := d[6];
  C[2] := d[5];
  C[3] := d[4];
  C[4] := d[3];
  C[5] := d[2];
  C[6] := d[1];
  C[7] := d[0];
end;

function EndianSwap(A: Int64): Int64;
var
  C: array [0 .. 7] of Byte absolute Result;
  d: array [0 .. 7] of Byte absolute A;
begin
  C[0] := d[7];
  C[1] := d[6];
  C[2] := d[5];
  C[3] := d[4];
  C[4] := d[3];
  C[5] := d[2];
  C[6] := d[1];
  C[7] := d[0];
end;

function EndianSwap(A: UInt64): UInt64;
var
  C: array [0 .. 7] of Byte absolute Result;
  d: array [0 .. 7] of Byte absolute A;
begin
  C[0] := d[7];
  C[1] := d[6];
  C[2] := d[5];
  C[3] := d[4];
  C[4] := d[3];
  C[5] := d[2];
  C[6] := d[1];
  C[7] := d[0];
end;

function EndianSwap(A: Int32): Int32;
var
  C: array [0 .. 3] of Byte absolute Result;
  d: array [0 .. 3] of Byte absolute A;
begin
  C[0] := d[3];
  C[1] := d[2];
  C[2] := d[1];
  C[3] := d[0];
end;

function EndianSwap(A: UInt32): UInt32;
var
  C: array [0 .. 3] of Byte absolute Result;
  d: array [0 .. 3] of Byte absolute A;
begin
  C[0] := d[3];
  C[1] := d[2];
  C[2] := d[1];
  C[3] := d[0];
end;

function EndianSwap(A: Int16): Int16;
var
  C: array [0 .. 1] of Byte absolute Result;
  d: array [0 .. 1] of Byte absolute A;
begin
  C[0] := d[1];
  C[1] := d[0];
end;

function EndianSwap(A: UInt16): UInt16;
var
  C: array [0 .. 1] of Byte absolute Result;
  d: array [0 .. 1] of Byte absolute A;
begin
  C[0] := d[1];
  C[1] := d[0];
end;

function BinarySearch(SrcMem: Pointer; SrcPos, SrcSize: NativeInt;
  SearchMem: Pointer; SearchSize: NativeInt; var ResultPos: NativeInt): Boolean;
var
  Pos: NativeInt;
begin
  Result := False;
  if (SearchSize <= 0) then
    exit;
  case SearchSize of
    sizeof(Byte):
      begin
        Pos := SrcPos;
        while Pos <= (SrcSize - SearchSize) do
        begin
          if PByte(PByte(SrcMem) + Pos)^ = PByte(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Inc(Pos);
        end;
      end;
    sizeof(Word):
      begin
        Pos := SrcPos;
        while Pos <= (SrcSize - SearchSize) do
        begin
          if PWord(PByte(SrcMem) + Pos)^ = PWord(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Inc(Pos);
        end;
      end;
    sizeof(cardinal):
      begin
        Pos := SrcPos;
        while Pos <= (SrcSize - SearchSize) do
        begin
          if PCardinal(PByte(SrcMem) + Pos)^ = PCardinal(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Inc(Pos);
        end;
      end;
    sizeof(UInt64):
      begin
        Pos := SrcPos;
        while Pos <= (SrcSize - SearchSize) do
        begin
          if PUInt64(PByte(SrcMem) + Pos)^ = PUInt64(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Inc(Pos);
        end;
      end;
  else
    Pos := SrcPos;
    while Pos <= (SrcSize - SearchSize) do
    begin
      if PWord(PByte(SrcMem) + Pos)^ = PWord(SearchMem)^ then
        if CompareMem(PByte(SrcMem) + Pos, SearchMem, SearchSize) then
        begin
          ResultPos := Pos;
          Result := True;
          break;
        end;
      Inc(Pos);
    end;
  end;
end;

function BinarySearch2(SrcMem: Pointer; SrcPos, SrcSize: NativeInt;
  SearchMem: Pointer; SearchSize: NativeInt; var ResultPos: NativeInt): Boolean;
var
  Pos: NativeInt;
begin
  Result := False;
  if (SearchSize <= 0) then
    exit;
  case SearchSize of
    sizeof(Byte):
      begin
        Pos := SrcPos - SearchSize;
        while Pos >= SrcPos do
        begin
          if PByte(PByte(SrcMem) + Pos)^ = PByte(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Dec(Pos);
        end;
      end;
    sizeof(Word):
      begin
        Pos := SrcPos - SearchSize;
        while Pos >= SrcPos do
        begin
          if PWord(PByte(SrcMem) + Pos)^ = PWord(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Dec(Pos);
        end;
      end;
    sizeof(cardinal):
      begin
        Pos := SrcPos - SearchSize;
        while Pos >= SrcPos do
        begin
          if PCardinal(PByte(SrcMem) + Pos)^ = PCardinal(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Dec(Pos);
        end;
      end;
    sizeof(UInt64):
      begin
        Pos := SrcPos - SearchSize;
        while Pos >= SrcPos do
        begin
          if PUInt64(PByte(SrcMem) + Pos)^ = PUInt64(SearchMem)^ then
          begin
            ResultPos := Pos;
            Result := True;
            break;
          end;
          Dec(Pos);
        end;
      end;
  else
    Pos := SrcPos - SearchSize;
    while Pos >= SrcPos do
    begin
      if PWord(PByte(SrcMem) + Pos)^ = PWord(SearchMem)^ then
        if CompareMem(PByte(SrcMem) + Pos, SearchMem, SearchSize) then
        begin
          ResultPos := Pos;
          Result := True;
          break;
        end;
      Dec(Pos);
    end;
  end;
end;

procedure ReverseBytes(Source, Dest: Pointer; Size: NativeInt);
begin
  Dest := PByte(NativeInt(Dest) + Size - 1);
  while (Size > 0) do
  begin
    PByte(Dest)^ := PByte(Source)^;
    Inc(PByte(Source));
    Dec(PByte(Dest));
    Dec(Size);
  end;
end;

function EncodePatch(OldBuff: Pointer; OldSize: Integer; NewBuff: Pointer;
  NewSize: Integer; PatchBuff: Pointer; PatchSize: Integer): Integer;

  function highbit64(V: UInt64): cardinal;
  var
    Count: cardinal;
  begin
    Count := 0;
    Assert(V <> 0);
    V := V shr 1;
    while V <> 0 do
    begin
      V := V shr 1;
      Inc(Count);
    end;
    Result := Count;
  end;

var
  Ctx: ZSTD_CCtx;
  Inp: ZSTD_inBuffer;
  Oup: ZSTD_outBuffer;
  Res: NativeInt;
begin
  Result := 0;
  if (OldSize <= 0) or (NewSize <= 0) then
    exit;
  Ctx := ZSTD_createCCtx;
  try
    Oup.dst := PatchBuff;
    Oup.Size := PatchSize;
    Oup.Pos := 0;
    Inp.src := OldBuff;
    Inp.Size := OldSize;
    Inp.Pos := 0;
    ZSTD_initCStream(Ctx, 1);
    ZSTD_CCtx_setParameter(Ctx, ZSTD_cParameter.ZSTD_c_windowLog,
      Max(10, highbit64(NewSize) + 1));
    ZSTD_CCtx_setParameter(Ctx,
      ZSTD_cParameter.ZSTD_c_enableLongDistanceMatching, 1);
    ZSTD_CCtx_refPrefix(Ctx, NewBuff, NewSize);
    while Inp.Pos < Inp.Size do
    begin
      Res := ZSTD_compressStream(Ctx, Oup, Inp);
      if (Res < 0) or (Oup.Pos >= Oup.Size) then
        exit(0);
    end;
    // 0.9.9af: 0 when the patch does not fit; it gave a cut one as good
    if (ZSTD_flushStream(Ctx, Oup) <> 0) or (ZSTD_endStream(Ctx, Oup) <> 0) then
      exit(0);
    Result := Oup.Pos;
  finally
    ZSTD_freeCCtx(Ctx);
  end;
end;

function DecodePatch(PatchBuff: Pointer; PatchSize: Integer; OldBuff: Pointer;
  OldSize: Integer; NewBuff: Pointer; NewSize: Integer): Integer;
var
  Ctx: ZSTD_DCtx;
  Inp: ZSTD_inBuffer;
  Oup: ZSTD_outBuffer;
begin
  Ctx := ZSTD_createDCtx;
  try
    Oup.dst := NewBuff;
    Oup.Size := NewSize;
    Oup.Pos := 0;
    Inp.src := PatchBuff;
    Inp.Size := PatchSize;
    Inp.Pos := 0;
    ZSTD_initDStream(Ctx);
    // 0.9.9af: zstd's own limit is 27, and against 128 MB or more EncodePatch
    // goes over it (30 is the most on 32 bits)
    ZSTD_DCtx_setParameter(Ctx, ZSTD_dParameter.ZSTD_d_windowLogMax,
      {$IFDEF CPU64}31{$ELSE}30{$ENDIF});
    ZSTD_DCtx_refPrefix(Ctx, OldBuff, OldSize);
    while Inp.Pos < Inp.Size do
    begin
      if ZSTD_decompressStream(Ctx, Oup, Inp) <= 0 then
        break;
    end;
    Result := Oup.Pos;
  finally
    ZSTD_freeDCtx(Ctx);
  end;
end;

function CloseValues(Value, Min, Max: Integer): TArray<Integer>;
var
  I, Init, Index: Integer;
  Up: Boolean;
begin
  SetLength(Result, Succ(Max - Min));
  if InRange(Value, Min, Max) then
    Init := Value
  else
    Init := Min + (Max - Min) div 2;
  Index := 0;
  for I := Low(Result) to High(Result) do
  begin
    Up := Odd(I);
    if Up then
      Up := Init + Index <= Max
    else
      Up := Init - Index < Min;
    if Up then
      Result[I] := Init + Index
    else
      Result[I] := Init - Index;
    if (Odd(I) = False) or (Init - Index < Min) or (Init + Index > Max) then
      Inc(Index);
  end;
end;

function CompareSize(Original, New, Current: Int64): Boolean;
begin
  Result := (Max(Original, New) - Min(Original, New)) <=
    (Max(Original, Current) - Min(Original, Current));
end;

function GetIniString(Section, Key, Default, FileName: string): string;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(FileName);
  with Ini do
    try
      Result := Ini.ReadString(Section, Key, Default);
    finally
      Free;
    end;
end;

function GetIniString(Section, Key, Default: string; Ini: TMemIniFile): string;
begin
  Result := Ini.ReadString(Section, Key, Default);
end;

procedure SetIniString(Section, Key, Value, FileName: string);
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(FileName);
  with Ini do
    try
      Ini.WriteString(Section, Key, Value);
    finally
      Free;
    end;
end;

procedure SetIniString(Section, Key, Value: string; Ini: TMemIniFile);
begin
  Ini.WriteString(Section, Key, Value);
end;

function DecodeStr(str, Dec: string; Count: Integer): TStringDynArray;
var
  tmp, S: string;
  I: Integer;
begin
  tmp := str;
  SetLength(Result, Succ(Min(Length(tmp) - Length(ReplaceText(tmp, Dec, '')
    ), Count)));
  for I := Low(Result) to High(Result) do
  begin
    if I = High(Result) then
      Result[I] := tmp
    else
    begin
      S := Copy(tmp, 1, Pos(Dec, tmp) - 1);
      Delete(tmp, 1, Pos(Dec, tmp));
      Result[I] := S;
    end;
  end;
end;

function AnsiDecodeStr(str, Dec: Ansistring): TArray<Ansistring>;
var
  tmp, S: Ansistring;
  I: Integer;
begin
  tmp := str + Dec;
  SetLength(Result, Length(tmp) - Length(AnsiReplaceText(tmp, Dec, '')));
  for I := Low(Result) to High(Result) do
  begin
    S := Copy(tmp, 1, AnsiPos(Dec, tmp) - 1);
    Delete(tmp, 1, AnsiPos(Dec, tmp));
    Result[I] := S;
  end;
end;

function GetStr(Input: Pointer; MaxLength: Integer; var outStr: string)
  : Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to MaxLength do
  begin
    if (PByte(Input) + I - 1)^ = 0 then
      break;
    Inc(Result);
  end;
  outStr := Copy(String(PAnsiChar(Input)), 0, Result);
end;

function IndexTextA(AText: PAnsiChar;
  const AValues: array of PAnsiChar): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := Low(AValues) to High(AValues) do
    if AnsiSameText(AText, AValues[I]) then
    begin
      Result := I;
      break;
    end;
end;

function IndexTextW(AText: PWideChar;
  const AValues: array of PWideChar): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := Low(AValues) to High(AValues) do
    if SameText(AText, AValues[I]) then
    begin
      Result := I;
      break;
    end;
end;

function CaseStr(AIndex: Integer; const AValues: array of String): String;
begin
  Result := '';
  if AIndex in [Low(AValues) .. High(AValues)] then
    Result := AValues[AIndex];
end;

function CaseInt(AIndex: Integer; const AValues: array of Integer): Integer;
begin
  Result := 0;
  if AIndex in [Low(AValues) .. High(AValues)] then
    Result := AValues[AIndex];
end;

procedure Relocate(AMemory: PByte; ASize: NativeInt; AFrom, ATo: NativeInt);
const
  BuffSize = 65536;
var
  Buff: array [0 .. BuffSize - 1] of Byte;
  Pos: NativeInt;
begin
  if Max(AFrom, ATo) - Min(AFrom, ATo) >= ASize then
    Move((AMemory + AFrom)^, (AMemory + ATo)^, ASize)
  else
  begin
    Pos := 0;
    while Pos < ASize do
    begin
      Move((AMemory + AFrom + Pos)^, Buff[0], Min(BuffSize, ASize));
      Move(Buff[0], (AMemory + ATo + Pos)^, Min(BuffSize, ASize));
      Inc(Pos, BuffSize);
    end;
  end;
end;

function ConvertToBytes(S: string): Int64;
begin
  if ContainsText(S, 'kb') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 2)) * Power(1024, 1));
    exit;
  end;
  if ContainsText(S, 'mb') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 2)) * Power(1024, 2));
    exit;
  end;
  if ContainsText(S, 'gb') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 2)) * Power(1024, 3));
    exit;
  end;
  if ContainsText(S, 'k') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 1)) * Power(1024, 1));
    exit;
  end;
  if ContainsText(S, 'm') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 1)) * Power(1024, 2));
    exit;
  end;
  if ContainsText(S, 'g') then
  begin
    Result := Round(StrToFloat(Copy(S, 1, Length(S) - 1)) * Power(1024, 3));
    exit;
  end;
  Result := StrToInt64(S);
end;

function ConvertToThreads(S: string): Integer;
// 0.9.9g: -t was evaluated as an expression and anything below 1 became 1:
// -tabc, -t0 and -t-1 ran on one thread without a word, and -t9999 started
// 9999 threads (46 s and gigabytes of buffers for a 55 KB file). Now it is a
// whole number (-t4) or a share of the CPUs (-t50p, -t50%); anything else
// is an error, and more than Max(64, 4 x CPUs) is lowered, with a note.
var
  T: string;
  V, Cap: Integer;
  Share: Boolean;
begin
  T := Trim(S);
  Share := (T <> '') and CharInSet(T[Length(T)], ['p', 'P', '%']);
  if Share then
    Delete(T, Length(T), 1);
  if not TryStrToInt(T, V) or (T = '') or not CharInSet(T[1], ['0' .. '9'])
    or (V < 1) then
    raise Exception.CreateFmt('-t%s: give a number of threads, 1 or more ' +
      '(-t4), or a share of the CPUs (-t50p)', [S]);
  if Share then
    Result := Max(1, Round(CPUCores * Int64(V) / 100))
  else
    Result := V;
  Cap := Max(64, 4 * CPUCores);
  if Result > Cap then
  begin
    WriteLine(Format('note: -t%s is more threads than this machine can use: ' +
      '%d instead', [S, Cap]));
    Result := Cap;
  end;
end;

function ConvertKB2TB(Value: Int64): string;
  function NumToStr(Float: Single; DeciCount: Integer): string;
  begin
    Result := Format('%.' + IntToStr(DeciCount) + 'n', [Float]);
    Result := ReplaceStr(Result, ',', '');
  end;

const
  MV = 1024;
var
  S, MB, GB, TB: string;
begin
  MB := 'MB';
  GB := 'GB';
  TB := 'TB';
  if Value < Power(1000, 2) then
  begin
    S := NumToStr(Value / Power(MV, 1), 2);
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 1 then
      Result := NumToStr(Value / Power(MV, 1), 2) + ' ' + MB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 2 then
      Result := NumToStr(Value / Power(MV, 1), 1) + ' ' + MB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 3 then
      Result := NumToStr(Value / Power(MV, 1), 0) + ' ' + MB;
  end
  else if Value < Power(1000, 3) then
  begin
    S := NumToStr(Value / Power(MV, 2), 2);
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 1 then
      Result := NumToStr(Value / Power(MV, 2), 2) + ' ' + GB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 2 then
      Result := NumToStr(Value / Power(MV, 2), 1) + ' ' + GB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 3 then
      Result := NumToStr(Value / Power(MV, 2), 0) + ' ' + GB;
  end
  else if Value < Power(1000, 4) then
  begin
    S := NumToStr(Value / Power(MV, 3), 2);
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 1 then
      Result := NumToStr(Value / Power(MV, 3), 2) + ' ' + TB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 2 then
      Result := NumToStr(Value / Power(MV, 3), 1) + ' ' + TB;
    if Length(AnsiLeftStr(S, AnsiPos('.', S) - 1)) = 3 then
      Result := NumToStr(Value / Power(MV, 3), 0) + ' ' + TB;
  end;
end;

function CodecReady(const Available: TArray<Boolean>; X: Integer): Boolean;
begin
  Result := (X >= 0) and (X < Length(Available)) and Available[X];
end;

function BoolArray(const Bool: TArray<Boolean>; Value: Boolean): Boolean;
var
  I: Integer;
begin
  for I := Low(Bool) to High(Bool) do
  begin
    if Bool[I] <> Value then
    begin
      Result := False;
      exit;
    end;
  end;
  Result := True;
end;

{$IFDEF MSWINDOWS}
type
  // FPC doesn't ship Delphi's PsAPI unit; declare the minimum from psapi.dll.
  TProcessMemoryCounters = record
    cb: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: SIZE_T;
    WorkingSetSize: SIZE_T;
    QuotaPeakPagedPoolUsage: SIZE_T;
    QuotaPagedPoolUsage: SIZE_T;
    QuotaPeakNonPagedPoolUsage: SIZE_T;
    QuotaNonPagedPoolUsage: SIZE_T;
    PagefileUsage: SIZE_T;
    PeakPagefileUsage: SIZE_T;
  end;

function GetProcessMemoryInfo(Process: THandle; ppsmemCounters: Pointer;
  cb: DWORD): BOOL; stdcall; external 'psapi.dll' name 'GetProcessMemoryInfo';

type
  // MEMORYSTATUSEX: also not in FPC 3.2.2's Windows unit.
  TMemoryStatusEx = record
    dwLength: DWORD;
    dwMemoryLoad: DWORD;
    ullTotalPhys: UInt64;
    ullAvailPhys: UInt64;
    ullTotalPageFile: UInt64;
    ullAvailPageFile: UInt64;
    ullTotalVirtual: UInt64;
    ullAvailVirtual: UInt64;
    ullAvailExtendedVirtual: UInt64;
  end;

function GlobalMemoryStatusEx(var lpBuffer: TMemoryStatusEx): BOOL; stdcall;
  external 'kernel32.dll' name 'GlobalMemoryStatusEx';

function GetUsedProcessMemory(hProcess: THandle): Int64;
var
  memCounters: TProcessMemoryCounters;
  cb: DWORD;
begin
  Result := 0;
  FillChar(memCounters, sizeof(TProcessMemoryCounters), 0);
  cb := sizeof(TProcessMemoryCounters);
  memCounters.cb := cb;
  if GetProcessMemoryInfo(hProcess, @memCounters, cb) then
    Result := memCounters.WorkingSetSize;
end;

function GetFreeSystemMemory: Int64;
var
  MemoryStatus: TMemoryStatusEx;
begin
  Result := 0;
  FillChar(MemoryStatus, sizeof(TMemoryStatusEx), 0);
  MemoryStatus.dwLength := sizeof(TMemoryStatusEx);
  if GlobalMemoryStatusEx(MemoryStatus) then
    Result := MemoryStatus.ullAvailPhys;
end;

function GetUsedSystemMemory: Int64;
var
  MemoryStatus: TMemoryStatusEx;
begin
  Result := 0;
  FillChar(MemoryStatus, sizeof(TMemoryStatusEx), 0);
  MemoryStatus.dwLength := sizeof(TMemoryStatusEx);
  if GlobalMemoryStatusEx(MemoryStatus) then
    Result := MemoryStatus.ullTotalPhys - MemoryStatus.ullAvailPhys;
end;

function GetTotalSystemMemory: Int64;
var
  MemoryStatus: TMemoryStatusEx;
begin
  Result := 0;
  FillChar(MemoryStatus, sizeof(TMemoryStatusEx), 0);
  MemoryStatus.dwLength := sizeof(TMemoryStatusEx);
  if GlobalMemoryStatusEx(MemoryStatus) then
    Result := MemoryStatus.ullTotalPhys;
end;
{$ELSE}
function ReadProcValueKB(const AFileName, AKey: string): Int64;
var
  F: TextFile;
  Line, S: string;
  P: Integer;
begin
  Result := 0;
  AssignFile(F, AFileName);
{$I-}
  Reset(F);
{$I+}
  if IOResult <> 0 then
    exit;
  try
    while not Eof(F) do
    begin
      ReadLn(F, Line);
      if Pos(AKey, Line) = 1 then
      begin
        S := Trim(Copy(Line, Length(AKey) + 1, MaxInt));
        P := Pos(' ', S);
        if P > 0 then
          S := Copy(S, 1, P - 1);
        Result := StrToInt64Def(Trim(S), 0) * 1024;
        break;
      end;
    end;
  finally
    CloseFile(F);
  end;
end;

function GetUsedProcessMemory(hProcess: THandle): Int64;
begin
  Result := ReadProcValueKB('/proc/self/status', 'VmRSS:');
end;

function GetFreeSystemMemory: Int64;
begin
  Result := ReadProcValueKB('/proc/meminfo', 'MemAvailable:');
end;

function GetUsedSystemMemory: Int64;
begin
  Result := GetTotalSystemMemory - GetFreeSystemMemory;
end;

function GetTotalSystemMemory: Int64;
begin
  Result := ReadProcValueKB('/proc/meminfo', 'MemTotal:');
end;
{$ENDIF}

{$IFDEF MSWINDOWS}
function CreateProcessU(const CmdLine: String; Inherit: BOOL; Flags: DWORD;
  Env: Pointer; WorkDir: PChar; var SI: TStartupInfo;
  var PI: TProcessInformation): BOOL;
var
  C, D: UnicodeString;
  PD: PWideChar;
begin
  // CreateProcessW may write into the command line: a copy of its own
  C := UnicodeString(CmdLine);
  UniqueString(C);
  PD := nil;
  if WorkDir <> nil then
  begin
    D := UnicodeString(String(WorkDir));
    PD := PWideChar(D);
  end;
  Result := CreateProcessW(nil, PWideChar(C), nil, nil, Inherit, Flags, Env,
    PD, PStartupInfoW(@SI)^, PI);
end;

function FileSize(const AFileName: string): Int64;
var
  AttributeData: TWin32FileAttributeData;
begin
  // 0.9.9n: the wide one (the ANSI one read a UTF-8 name as another, and a
  // file in a folder with an ñ was 0 bytes long)
  if GetFileAttributesExW(PWideChar(UnicodeString(AFileName)),
    GetFileExInfoStandard, @AttributeData) then
  begin
    Int64Rec(Result).Lo := AttributeData.nFileSizeLow;
    Int64Rec(Result).Hi := AttributeData.nFileSizeHigh;
  end
  else
    Result := 0;
end;
{$ELSE}
function FileSize(const AFileName: string): Int64;
var
  Info: stat;
begin
  if FpStat(AFileName, Info) = 0 then
    Result := Info.st_size
  else
    Result := 0;
end;
{$ENDIF}

{$IFDEF UNIX}
// "*" and "?", as FPC's FindFirst (its own function for this is private)
function MaskMatch(const Mask, Name: String): Boolean;
var
  M, N, Star, Mark: Integer;
begin
  M := 1;
  N := 1;
  Star := 0;
  Mark := 0;
  while N <= Length(Name) do
    if (M <= Length(Mask)) and (Mask[M] = '*') then
    begin
      Star := M;
      Mark := N;
      Inc(M);
    end
    else if (M <= Length(Mask)) and ((Mask[M] = '?') or (Mask[M] = Name[N])) then
    begin
      Inc(N);
      // "?" is a character, not a byte (UTF-8)
      if (Mask[M] = '?') and (Name[Pred(N)] >= #$C0) then
        while (N <= Length(Name)) and (Name[N] in [#$80 .. #$BF]) do
          Inc(N);
      Inc(M);
    end
    else if Star > 0 then
    begin
      Inc(Mark);
      N := Mark;
      M := Succ(Star);
    end
    else
      exit(False);
  while (M <= Length(Mask)) and (Mask[M] = '*') do
    Inc(M);
  Result := M > Length(Mask);
end;
{$ENDIF}

// The files of Dir that match Mask and, with Sub, those of its folders. 0.9.9ah:
// a folder that cannot be read was left out without a word, links back to a
// folder above went round until the system refused, and hidden folders were
// left out (a folder given as the input has none of these since 0.9.9af).
function ListFiles(const Dir, Mask: String; Sub: Boolean): TArray<String>;
var
  Above: TArray<String>;
  Count: Integer;
  List: TArray<String>;

  procedure Add(const F: String);
  begin
    if Count = Length(List) then
      SetLength(List, Count * 2 + 64);
    List[Count] := F;
    Inc(Count);
  end;

  // D ends with PathDelim
  procedure Walk(const D: String);

  var
    SR: TSearchRec;
    I, N, Err: Integer;
    Loop: Boolean;
    Full: String;
    Folders: TArray<String>;
    FCount: Integer;
{$IFDEF UNIX}
    P: PDir;
    E: PDirent;
    St: Stat;
{$ENDIF}

    // room for more at a time: Windows has folders with 20000 in them
    procedure AddFolder(const Name: String);
    begin
      if FCount = Length(Folders) then
        SetLength(Folders, FCount * 2 + 16);
      Folders[FCount] := Name;
      Inc(FCount);
    end;

  begin
    FCount := 0;
    SetLength(Folders, 0);
    if Length(Above) > MaxFolderDepth then
      raise EFOpenError.CreateFmt('%s: more than %d folders deep (a link ' +
        'loop?)', [D, MaxFolderDepth]);
{$IFDEF UNIX}
    Err := 0;
    P := FpOpenDir(D);
    if P = nil then
      Err := fpgeterrno;
{$ELSE}
    Err := FindFirst(D + '*', faAnyFile, SR);
    if (Err = 0) and Sub then
      repeat
        // a link is marked with a "/", which no name has
        if ((SR.Attr and faDirectory) <> 0) and (SR.Name <> '.') and
          (SR.Name <> '..') then
          if (SR.Attr and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then
            AddFolder('/' + SR.Name)
          else
            AddFolder(SR.Name);
      until FindNext(SR) <> 0;
    FindClose(SR);
    if (Err = ERROR_FILE_NOT_FOUND) or (Err = ERROR_NO_MORE_FILES) then
      Err := 0;
{$ENDIF}
    if Err <> 0 then
    begin
      // in the root of a disk, only for the system: "D:\*.pak" goes on
      if (Length(Above) = 1) and (Err = {$IFDEF UNIX}ESysEACCES{$ELSE}
        ERROR_ACCESS_DENIED{$ENDIF}) and
        (IndexText(ExtractFileName(ExcludeTrailingPathDelimiter(D)),
        ['lost+found', 'System Volume Information', '$RECYCLE.BIN']) >= 0) then
      begin
        DirWarn('a system folder that cannot be read',
          ExcludeTrailingPathDelimiter(D));
        exit;
      end;
      if (Length(Above) = 0) or not IsLink(D) then
        raise EFOpenError.CreateFmt('cannot read the folder %s: %s', [D,
          SysErrorMessage(Err)]);
      DirWarn('a link that cannot be opened', ExcludeTrailingPathDelimiter(D));
      exit;
    end;
{$IFDEF UNIX}
    // not FindFirst, as in TDirInputStream.Walk and with its rules: a file
    // "a\b" was stored as "b", empty, and what could not be read was left out
    try
      repeat
        E := FpReadDir(P^);
        if E = nil then
          break;
        Full := StrPas(PChar(@E^.d_name[0]));
        if (Full = '.') or (Full = '..') then
          continue;
        if FpStat(D + Full, St) <> 0 then
        begin
          Err := fpgeterrno;
          if IsLink(D + Full) then
          begin
            if MaskMatch(Mask, Full) then
              DirWarn('a link to nothing', D + Full);
          end
          else if Err <> ESysENOENT then
            raise EFOpenError.CreateFmt('cannot read %s: %s', [D + Full,
              SysErrorMessage(Err)]);
        end
        else if FpS_ISDIR(St.st_mode) then
        begin
          if Sub then
            AddFolder(Full);
        end
        else if MaskMatch(Mask, Full) then
          if FpS_ISREG(St.st_mode) then
          begin
            DirCheckName(Full, D + Full);
            Add(D + Full);
          end
          else
            DirWarn('not a regular file: a fifo, socket or device', D + Full);
      until False;
    finally
      FpCloseDir(P^);
    end;
    if not Sub then
      exit;
{$ELSE}
    if FindFirst(D + Mask, faAnyFile, SR) = 0 then
      repeat
        if (SR.Attr and faDirectory) = 0 then
          Add(D + SR.Name);
      until FindNext(SR) <> 0;
    FindClose(SR);
    if not Sub then
      exit;
{$ENDIF}
    Insert(D, Above, Length(Above));
    for N := 0 to Pred(FCount) do
    begin
      Full := Folders[N];
      Loop := False;
{$IFDEF UNIX}
      DirCheckName(Full, D + Full);
      if IsLink(D + Full) then
{$ELSE}
      if Full[1] = '/' then
      begin
        Delete(Full, 1, 1);
{$ENDIF}
        for I := 0 to High(Above) do
          Loop := Loop or SameFolder(D + Full + PathDelim, Above[I]);
{$IFDEF MSWINDOWS}
      end;
{$ENDIF}
      if Loop then
        DirWarn('a link to a folder above it', D + Full)
      else
        Walk(D + Full + PathDelim);
    end;
    SetLength(Above, Pred(Length(Above)));
  end;

begin
  Count := 0;
  SetLength(Above, 0);
  Walk(IncludeTrailingPathDelimiter(Dir));
  SetLength(List, Count);
  Result := List;
end;

function GetFileList(const APath: TArray<string>; SubDir: Boolean)
  : TArray<string>;
var
  I: Integer;
  LList: TArray<String>;
  LPath: String;
begin
  SetLength(Result, 0);
  for I := Low(APath) to High(APath) do
  begin
    LPath := TPath.GetFullPath(APath[I]);
    if FileExists(LPath) then
      Insert(LPath, Result, Length(Result))
    else if DirectoryExists(LPath) then
    begin
      LList := ListFiles(LPath, '*', SubDir);
      Insert(LList, Result, Length(Result));
    end
    else if (Pos('*', LPath) > 0) or (Pos('?', LPath) > 0) then
    begin
      LList := ListFiles(IfThen(ExtractFileDir(LPath) = '',
        GetCurrentDir, ExtractFilePath(LPath)), ExtractFileName(LPath), SubDir);
      Insert(LList, Result, Length(Result));
    end;
  end;
  SetLength(LList, 0);
end;

procedure FileReadBuffer(Handle: THandle; var Buffer; Count: NativeInt);
var
  LTotalCount, LReadCount: NativeInt;
begin
  LTotalCount := FileRead(Handle, Buffer, Count);
  if LTotalCount < 0 then
    raise EReadError.CreateRes(@SReadError);
  while (LTotalCount < Count) do
  begin
    LReadCount := FileRead(Handle, (PByte(@Buffer) + LTotalCount)^,
      (Count - LTotalCount));
    if LReadCount <= 0 then
      raise EReadError.CreateRes(@SReadError)
    else
      Inc(LTotalCount, LReadCount);
  end
end;

procedure FileWriteBuffer(Handle: THandle; const Buffer; Count: NativeInt);
var
  LTotalCount, LWrittenCount: NativeInt;
begin
  LTotalCount := FileWrite(Handle, Buffer, Count);
  if LTotalCount < 0 then
    raise EWriteError.CreateRes(@SWriteError);
  while (LTotalCount < Count) do
  begin
    LWrittenCount := FileWrite(Handle, (PByte(@Buffer) + LTotalCount)^,
      (Count - LTotalCount));
    if LWrittenCount <= 0 then
      raise EWriteError.CreateRes(@SWriteError)
    else
      Inc(LTotalCount, LWrittenCount);
  end
end;

procedure CloseHandleEx(var Handle: THandle);
{$IFDEF MSWINDOWS}
var
  lpdwFlags: DWORD;
begin
  if Handle = 0 then
    exit;
  if GetHandleInformation(Handle, lpdwFlags) then
    if lpdwFlags <> HANDLE_FLAG_PROTECT_FROM_CLOSE then
    begin
      CloseHandle(Handle);
      Handle := 0;
    end;
end;
{$ELSE}
begin
  if Handle = 0 then
    exit;
  FileClose(Handle);
  Handle := 0;
end;
{$ENDIF}

function ExpandPath(const AFileName: string; AFullPath: Boolean): String;
begin
  if AFileName = '' then
    Result := ''
  else if Pos(':', AFileName) > 0 then
    Result := AFileName
  else if (AFileName[1] = '/') or (AFileName[1] = '\') then
    // Una ruta que arranca con separador ya es absoluta (o relativa a la raiz
    // en Windows) y no lleva prefijo. Antes solo se reconocia la forma con
    // dos puntos, que es la letra de unidad de Windows: en Unix ninguna ruta
    // absoluta la tiene, asi que todas caian en el else y se les anteponia el
    // directorio del ejecutable. Medido con -lz4: pedir
    // -lz4/tmp/x/mylz4.so abria <dir-del-exe>/tmp/x/mylz4.so, fallaba con
    // ENOENT y caia en silencio a la libreria del sistema, ignorando lo que
    // el usuario habia pedido explicitamente.
    Result := AFileName
  else
    Result := ExtractFilePath(GetModuleName) + AFileName;
  if AFullPath then
    Result := TPath.GetFullPath(Result);
end;

{$IFDEF MSWINDOWS}
function Exec(Executable, CommandLine, WorkDir: string): Boolean;
var
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  LWorkDir: PChar;
begin
  Result := False;
  FillChar(StartupInfo, sizeof(StartupInfo), #0);
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := 0;
  StartupInfo.hStdOutput := 0;
  StartupInfo.hStdError := 0;
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, False, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    Result := dwExitCode = 0;
  end
  else
    RaiseLastOSError;
end;

function ExecStdin(Executable, CommandLine, WorkDir: string; InBuff: Pointer;
  InSize: Integer): Boolean;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
var
  hstdinr, hstdinw: THandle;
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  LWorkDir: PChar;
begin
  Result := False;
  CreatePipe(hstdinr, hstdinw, @PipeSecurityAttributes, 0);
  SetHandleInformation(hstdinw, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := hstdinr;
  StartupInfo.hStdOutput := 0;
  StartupInfo.hStdError := 0;
  ZeroMemory(@ProcessInfo, sizeof(ProcessInfo));
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, True, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    CloseHandleEx(hstdinr);
    try
      FileWriteBuffer(hstdinw, InBuff^, InSize);
    finally
      CloseHandleEx(hstdinw);
    end;
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    Result := dwExitCode = 0;
  end
  else
  begin
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdinw);
    RaiseLastOSError;
  end;
end;

function ExecStdin(Executable, CommandLine, WorkDir: string; InStream: TStream)
  : Boolean overload;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
  LBufferSize = 65536;
var
  hstdinr, hstdinw: THandle;
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  LWorkDir: PChar;
  LReadBytes: Integer;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
begin
  Result := False;
  CreatePipe(hstdinr, hstdinw, @PipeSecurityAttributes, 0);
  SetHandleInformation(hstdinw, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := hstdinr;
  StartupInfo.hStdOutput := 0;
  StartupInfo.hStdError := 0;
  ZeroMemory(@ProcessInfo, sizeof(ProcessInfo));
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, True, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    CloseHandleEx(hstdinr);
    try
      LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
      while LReadBytes > 0 do
      begin
        FileWriteBuffer(hstdinw, LBuffer[0], LReadBytes);
        LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
      end;
    finally
      CloseHandleEx(hstdinw);
    end;
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    Result := dwExitCode = 0;
  end
  else
  begin
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdinw);
    RaiseLastOSError;
  end;
end;

function ExecStdout(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  Output: TExecOutput): Boolean;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
  LBufferSize = 65536;
var
  hstdoutr, hstdoutw: THandle;
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  BytesRead: DWORD;
  LWorkDir: PChar;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
begin
  Result := False;
  CreatePipe(hstdoutr, hstdoutw, @PipeSecurityAttributes, 0);
  SetHandleInformation(hstdoutr, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := 0;
  StartupInfo.hStdOutput := hstdoutw;
  StartupInfo.hStdError := 0;
  ZeroMemory(@ProcessInfo, sizeof(ProcessInfo));
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, True, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    CloseHandleEx(hstdoutw);
    try
      while ReadFile(hstdoutr, LBuffer, LBufferSize, BytesRead, nil) and
        (BytesRead > 0) do
        Output(Instance, @LBuffer[0], BytesRead);
    finally
      CloseHandleEx(hstdoutr);
    end;
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    Result := dwExitCode = 0;
  end
  else
  begin
    CloseHandleEx(hstdoutr);
    CloseHandleEx(hstdoutw);
    RaiseLastOSError;
  end;
end;

procedure ExecReadTask(Handle, Instance, Stream, Done: IntPtr);
const
  LBufferSize = 65536;
var
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  BytesRead: DWORD;
begin
  PBoolean(Pointer(Done))^ := False;
  while ReadFile(Handle, LBuffer[0], LBufferSize, BytesRead, nil) and
    (BytesRead > 0) do
    PExecOutput(Pointer(Stream))^(Instance, @LBuffer[0], BytesRead);
  PBoolean(Pointer(Done))^ := BytesRead = 0;
end;

function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InBuff: Pointer; InSize: Integer; Output: TExecOutput): Boolean;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
var
  hstdinr, hstdinw: THandle;
  hstdoutr, hstdoutw: THandle;
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  LWorkDir: PChar;
  LTask: TTask;
  LDone: Boolean;
begin
  Result := False;
  CreatePipe(hstdinr, hstdinw, @PipeSecurityAttributes, 0);
  CreatePipe(hstdoutr, hstdoutw, @PipeSecurityAttributes, 0);
  SetHandleInformation(hstdinw, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(hstdoutr, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := hstdinr;
  StartupInfo.hStdOutput := hstdoutw;
  StartupInfo.hStdError := 0;
  ZeroMemory(@ProcessInfo, sizeof(ProcessInfo));
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, True, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdoutw);
    LTask := TTask.Create(hstdoutr, Instance, NativeInt(@@Output),
      NativeInt(@LDone));
    LTask.Perform(ExecReadTask);
    LTask.Start;
    try
      FileWriteBuffer(hstdinw, InBuff^, InSize);
    finally
      CloseHandleEx(hstdinw);
      LTask.Wait;
      if LTask.Status <> TThreadStatus.tsErrored then
      begin
        LTask.Free;
        LTask := nil;
      end;
      CloseHandleEx(hstdoutr);
    end;
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    if Assigned(LTask) then
      if LTask.Status <> TThreadStatus.tsErrored then
        try
          LTask.RaiseLastError;
        finally
          LTask.Free;
        end;
    Result := dwExitCode = 0;
  end
  else
  begin
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdinw);
    CloseHandleEx(hstdoutr);
    CloseHandleEx(hstdoutw);
    RaiseLastOSError;
  end;
end;

function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InStream: TStream; Output: TExecOutput): Boolean;
const
  PipeSecurityAttributes: TSecurityAttributes =
    (nLength: sizeof(PipeSecurityAttributes); bInheritHandle: True);
  LBufferSize = 65536;
var
  hstdinr, hstdinw: THandle;
  hstdoutr, hstdoutw: THandle;
  StartupInfo: TStartupInfo;
  ProcessInfo: TProcessInformation;
  dwExitCode: DWORD;
  LWorkDir: PChar;
  LReadBytes: Integer;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  LTask: TTask;
  LDone: Boolean;
begin
  Result := False;
  CreatePipe(hstdinr, hstdinw, @PipeSecurityAttributes, 0);
  CreatePipe(hstdoutr, hstdoutw, @PipeSecurityAttributes, 0);
  SetHandleInformation(hstdinw, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(hstdoutr, HANDLE_FLAG_INHERIT, 0);
  ZeroMemory(@StartupInfo, sizeof(StartupInfo));
  StartupInfo.cb := sizeof(StartupInfo);
  StartupInfo.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  StartupInfo.wShowWindow := SW_HIDE;
  StartupInfo.hStdInput := hstdinr;
  StartupInfo.hStdOutput := hstdoutw;
  StartupInfo.hStdError := 0;
  ZeroMemory(@ProcessInfo, sizeof(ProcessInfo));
  if WorkDir <> '' then
    LWorkDir := Pointer(WorkDir)
  else
    LWorkDir := Pointer(GetCurrentDir);
  if CreateProcessU('"' + Executable + '" ' + CommandLine, True, 0, nil,
    LWorkDir, StartupInfo, ProcessInfo) then
  begin
    CloseHandleEx(ProcessInfo.hThread);
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdoutw);
    LTask := TTask.Create(hstdoutr, Instance, NativeInt(@@Output),
      NativeInt(@LDone));
    LTask.Perform(ExecReadTask);
    LTask.Start;
    try
      LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
      while LReadBytes > 0 do
      begin
        FileWriteBuffer(hstdinw, LBuffer[0], LReadBytes);
        LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
      end;
    finally
      CloseHandleEx(hstdinw);
      LTask.Wait;
      if LTask.Status <> TThreadStatus.tsErrored then
      begin
        LTask.Free;
        LTask := nil;
      end;
      CloseHandleEx(hstdoutr);
    end;
    WaitForSingleObject(ProcessInfo.hProcess, INFINITE);
    GetExitCodeProcess(ProcessInfo.hProcess, dwExitCode);
    CloseHandleEx(ProcessInfo.hProcess);
    if Assigned(LTask) then
      if LTask.Status <> TThreadStatus.tsErrored then
        try
          LTask.RaiseLastError;
        finally
          LTask.Free;
        end;
    Result := dwExitCode = 0;
  end
  else
  begin
    CloseHandleEx(hstdinr);
    CloseHandleEx(hstdinw);
    CloseHandleEx(hstdoutr);
    CloseHandleEx(hstdoutw);
    RaiseLastOSError;
  end;
end;
{$ELSE}
{ Linux: same pipe/thread architecture as the Windows implementations above,
  built on FPC's TProcess instead of CreateProcess. CommandLine is a single
  pre-built string (Windows CreateProcess convention); routed through
  "/bin/sh -c" like TProcessStream's own Linux branch already does, since
  there is no argv to split on this side of the API. Any stdout/stderr the
  child produces that the caller doesn't want is still drained in the
  background so a chatty child can't deadlock on a full pipe. }
procedure ExecPrepareProcess(Proc: TProcess; Executable, CommandLine,
  WorkDir: string);
begin
  Proc.Executable := '/bin/sh';
  Proc.Parameters.Add('-c');
  Proc.Parameters.Add('"' + Executable + '" ' + CommandLine);
  if WorkDir <> '' then
    Proc.CurrentDirectory := WorkDir
  else
    Proc.CurrentDirectory := GetCurrentDir;
  Proc.Options := [poUsePipes];
end;

procedure ExecDrainDiscard(StreamPtr: IntPtr);
const
  LBufferSize = 65536;
var
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  repeat
    BytesRead := TStream(Pointer(StreamPtr)).Read(LBuffer[0], LBufferSize);
  until BytesRead <= 0;
end;

procedure ExecReadCallbackTask(StreamPtr, Instance, OutputPtr, Done: IntPtr);
const
  LBufferSize = 65536;
var
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  PBoolean(Pointer(Done))^ := False;
  repeat
    BytesRead := TStream(Pointer(StreamPtr)).Read(LBuffer[0], LBufferSize);
    if BytesRead > 0 then
      PExecOutput(Pointer(OutputPtr))^(Instance, @LBuffer[0], BytesRead);
  until BytesRead <= 0;
  PBoolean(Pointer(Done))^ := True;
end;

procedure ExecWaitTask(Task: TTask);
begin
  Task.Wait;
  try
    Task.RaiseLastError;
  finally
    Task.Free;
  end;
end;

function Exec(Executable, CommandLine, WorkDir: string): Boolean;
var
  Proc: TProcess;
  LTaskOut, LTaskErr: TTask;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    Proc.CloseInput;
    LTaskOut := TTask.Create(IntPtr(Pointer(Proc.Output)));
    LTaskOut.Perform(ExecDrainDiscard);
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskOut.Start;
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    ExecWaitTask(LTaskOut);
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;

function ExecStdin(Executable, CommandLine, WorkDir: string; InBuff: Pointer;
  InSize: Integer): Boolean;
var
  Proc: TProcess;
  LTaskOut, LTaskErr: TTask;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    LTaskOut := TTask.Create(IntPtr(Pointer(Proc.Output)));
    LTaskOut.Perform(ExecDrainDiscard);
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskOut.Start;
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    if InSize > 0 then
      Proc.Input.WriteBuffer(InBuff^, InSize);
    Proc.CloseInput;
    ExecWaitTask(LTaskOut);
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;

function ExecStdin(Executable, CommandLine, WorkDir: string;
  InStream: TStream): Boolean;
const
  LBufferSize = 65536;
var
  Proc: TProcess;
  LTaskOut, LTaskErr: TTask;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  LReadBytes: Integer;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    LTaskOut := TTask.Create(IntPtr(Pointer(Proc.Output)));
    LTaskOut.Perform(ExecDrainDiscard);
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskOut.Start;
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
    while LReadBytes > 0 do
    begin
      Proc.Input.WriteBuffer(LBuffer[0], LReadBytes);
      LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
    end;
    Proc.CloseInput;
    ExecWaitTask(LTaskOut);
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;

function ExecStdout(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  Output: TExecOutput): Boolean;
const
  LBufferSize = 65536;
var
  Proc: TProcess;
  LTaskErr: TTask;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  BytesRead: LongInt;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    Proc.CloseInput;
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    repeat
      BytesRead := Proc.Output.Read(LBuffer[0], LBufferSize);
      if BytesRead > 0 then
        Output(Instance, @LBuffer[0], BytesRead);
    until BytesRead <= 0;
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;

function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InBuff: Pointer; InSize: Integer; Output: TExecOutput): Boolean;
var
  Proc: TProcess;
  LTaskOut, LTaskErr: TTask;
  LDone: Boolean;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    LTaskOut := TTask.Create(IntPtr(Pointer(Proc.Output)), Instance,
      IntPtr(@@Output), IntPtr(@LDone));
    LTaskOut.Perform(ExecReadCallbackTask);
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskOut.Start;
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    if InSize > 0 then
      Proc.Input.WriteBuffer(InBuff^, InSize);
    Proc.CloseInput;
    ExecWaitTask(LTaskOut);
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;

function ExecStdio(Instance: IntPtr; Executable, CommandLine, WorkDir: string;
  InStream: TStream; Output: TExecOutput): Boolean;
const
  LBufferSize = 65536;
var
  Proc: TProcess;
  LTaskOut, LTaskErr: TTask;
  LDone: Boolean;
  LBuffer: array [0 .. LBufferSize - 1] of Byte;
  LReadBytes: Integer;
begin
  Proc := TProcess.Create(nil);
  try
    ExecPrepareProcess(Proc, Executable, CommandLine, WorkDir);
    StartProcess(Proc);
    LTaskOut := TTask.Create(IntPtr(Pointer(Proc.Output)), Instance,
      IntPtr(@@Output), IntPtr(@LDone));
    LTaskOut.Perform(ExecReadCallbackTask);
    LTaskErr := TTask.Create(IntPtr(Pointer(Proc.Stderr)));
    LTaskOut.Start;
    LTaskErr.Perform(ExecDrainDiscard);
    LTaskErr.Start;
    LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
    while LReadBytes > 0 do
    begin
      Proc.Input.WriteBuffer(LBuffer[0], LReadBytes);
      LReadBytes := InStream.Read(LBuffer[0], LBufferSize);
    end;
    Proc.CloseInput;
    ExecWaitTask(LTaskOut);
    ExecWaitTask(LTaskErr);
    Proc.WaitOnExit;
    Result := Proc.ExitStatus = 0;
  finally
    Proc.Free;
  end;
end;
{$ENDIF}

function GetCmdStr(CommandLine: String; Index: Integer;
  KeepQuotes: Boolean): string;
var
  I, J, Idx: Integer;
  Quoted: Boolean;
begin
  Result := '';
  Quoted := False;
  Idx := 0;
  I := 1;
  while Idx <= Index do
  begin
    Quoted := False;
    while (I <= CommandLine.Length) and
      ((CommandLine[I] = ' ') or (CommandLine[I] = #09)) do
      Inc(I);
    if I > CommandLine.Length then
      break;
    Quoted := CommandLine[I] = '"';
    J := Succ(I);
    if Quoted then
      Inc(I);
    if Quoted then
    begin
      while (J <= CommandLine.Length) and (CommandLine[J] <> '"') do
        Inc(J);
    end
    else
    begin
      while (J <= CommandLine.Length) and
        (not(CharInSet(CommandLine[J], [' ', '"']))) do
        Inc(J);
    end;
    if Idx = Index then
      if (CommandLine[I] = '"') and (CommandLine[I] = CommandLine[Succ(I)]) then
        Result := ''
      else
        Result := CommandLine.Substring(Pred(I), J - I);
    if (Quoted = False) and (CommandLine[J] = '"') then
      I := J
    else
      I := Succ(J);
    Inc(Idx);
  end;
  if KeepQuotes and Quoted then
    Result := '"' + Result + '"';
end;

function GetCmdCount(CommandLine: String): Integer;
begin
  Result := 0;
  while GetCmdStr(CommandLine, Result, True) <> '' do
    Inc(Result);
end;

{$IFDEF UNIX}
initialization

// Not freed: a process can still be started while other units finalize.
SpawnLock := TCriticalSection.Create;
// 0.9.9d: a pipe whose reader has gone (srep or osrep exiting on bad data
// while ytool still writes to it, or "ytool decode x - | head") killed ytool
// with SIGPIPE: no message, exit 141, the partial output left behind. Ignored,
// the write fails and ytool stops with its error, cleaned up.
FpSignal(SIGPIPE, SignalHandler(SIG_IGN));
{$ENDIF}

end.
