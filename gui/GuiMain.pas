unit GuiMain;

{ ytool-gui's window. Everything is built in code (no .lfm), laid out with
  alignment and auto-size, in the black and coral theme of GuiTheme (its own
  buttons, boxes, tabs and number fields; Ubuntu Mono).

  Four pages, chosen with the tabs at the top:
  - Pack: a file or folder in, a .ytp out, and three columns: the codecs
    (grouped by the kind of data, with Detect, which runs `ytool analyze`
    and ticks what it recommends), the result (final compression with
    fast-lzma2, zpaq-std or a program, and repeated data), and the advanced
    options. Every precomp option has its control.
  - Unpack: a .ytp in, the original out, and decode's options.
  - Analyze: the whole `ytool analyze` report for a file.
  - Tools: find, extract, erase, replace, put back.
  The command line each page would run is always shown, and can be copied.

  Texts come from GuiLang (English, Spanish, Portuguese, Russian). Changing
  the language rebuilds the window's contents (Root) and puts back what was
  filled in (every option control is registered under a key, Keyed); the
  choice is kept in the user's config file. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, DirUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs,
  Graphics, Clipbrd, Process, LCLType, IniFiles, GuiLang, GuiTheme, GuiJobs;

type
  TJobKind = (jkNone, jkPack, jkUnpack, jkAnalyze, jkDetect, jkTool);
  // the Tools page: its actions and the fields they use
  TToolAct = (taFind, taExtract, taErase, taReplace, taPutBack);
  TToolField = (tfStreams, tfOld, tfNew, tfMapIn, tfFile, tfOutFolder, tfMapOut);
  TFieldMode = (fmOpen, fmSave, fmFolder);
  TToolRow = record
    Panel: TPanel;
    Lbl: TLabel;
    Ed: TEdit;
    Btn: TYButton;
    Mode: TFieldMode;
  end;

  TCodecBox = record
    Name: string;
    Box: TYCheck;
  end;

  { TMainForm }

  TMainForm = class(TForm)
  private
    Root, PageHost, PackBody, UnBody: TPanel;
    PackScroll: TScrollBox;
    PagePanels: array[0..3] of TPanel;
    Cols: array[0..2] of TPanel;
    UnCols: array[0..1] of TPanel;
    Tabs: TYSeg;
    LangBox: TYSeg;
    // option controls by key: kept across a rebuild of the window
    Keyed: TStringList;
    // Pack
    PackIn, PackOut: TEdit;
    Codecs: array of TCodecBox;
    MoreCodecs: TEdit;
    DetectBtn: TYButton;
    FinalSeg, ZsMode, DedupSeg, LowMem: TYSeg;
    FlBox, ZsBox, ExBox, ZsLvBox, ZsAlBox, SrepBox, OsrepBox, DmBox: TPanel;
    FlLevel, FlDict, FlOverlap, ZsLevel, ZsBlock, ZsAlgoLevel, SrepMethod: TYNum;
    FlX, FullScan: TYCheck;
    ZsAlgo: TYNum;
    ExProg, SrepParams, SrepSeed, OsrepParams, DedupMem, SplitEd: TEdit;
    ThreadsAuto: TYCheck;
    Threads, Depth, Priority: TYNum;
    ScanBlock, Prefetch, DecBlock, PatchDiff, Rule, XDir, XFail, CfgEd, Extra: TEdit;
    Optimise, PatchAll, Verbose: TYCheck;
    // Unpack
    UnIn, UnOut: TEdit;
    UnThreadsAuto, UnVerbose: TYCheck;
    UnThreads, UnPriority: TYNum;
    UnDedupMem, UnPrefetch, UnSrep, UnProg, UnExtra: TEdit;
    // Analyze
    AnIn, AnInstall: TEdit;
    AnReport: TMemo;
    // Tools
    ToolSeg: TYSeg;
    ToolDesc, InPlaceLbl: TLabel;
    ToolRows: array[TToolField] of TToolRow;
    KeepBox: TYCheck;
    // bottom
    Cmd: TEdit;
    CopyBtn, StartBtn: TYButton;
    Bar: TYBar;
    Status: TLabel;
    Log: TMemo;
    // running job
    Proc: TProcess;
    Timer: TTimer;
    Job: TJobKind;
    JobOutput: string;
    // what it writes, and what it reads and must stay as it is
    JobOuts: TJobOuts;
    JobInputs: TStringArray;
    JobTotal: Int64;
    // what ytool is doing now (its STAGE lines): kind and the programs
    StageKind, StageText: string;
    // decode said BYTES lines (0.9.9ag on): its PROGRESS lines are not needed
    BytesSeen: Boolean;
    Cancelled: Boolean;
    CancelAt: QWord;
    Pending: string;
    Captured: TStringList;
    Missing: TStringList;
    FUpdating: Boolean;
    function YtoolPath: string;
    function ConfigFile: string;
    function PageIdx: Integer;
    procedure SetPage(I: Integer);
    procedure TabsChange(Sender: TObject);
    procedure BuildAll;
    procedure BuildPack(Page: TPanel);
    procedure BuildUnpack(Page: TPanel);
    procedure BuildAnalyze(Page: TPanel);
    procedure BuildTools(Page: TPanel);
    procedure BuildBottom;
    procedure BuildTop;
    // building blocks
    function Section(AParent: TWinControl; const Title: string; AAlign: TAlign): TPanel;
    function Holder(AParent: TWinControl): TPanel;
    function Row(AParent: TWinControl; const ACaption: string; C: TControl;
      Stretch: Boolean; LabelW: Integer = 0): TPanel;
    function EditRow(AParent: TWinControl; const ACaption, Key, AHint: string): TEdit;
    function NumRow(AParent: TWinControl; const ACaption, Key: string;
      AMin, AMax, ADefault: Integer): TYNum;
    function NewNum(AParent: TWinControl; const Key: string; AMin, AMax, ADefault: Integer): TYNum;
    function NewCheck(AParent: TWinControl; const ACaption, Key: string): TYCheck;
    function NewSeg(AParent: TWinControl; const Key: string; const Items: array of string): TYSeg;
    function PathRow(AParent: TWinControl; const ACaption: string; out Ed: TEdit;
      Folder, Save: Boolean; ATag: Integer): TPanel;
    procedure ColsResize(Sender: TObject);
    procedure PackLayout(Sender: TObject);
    procedure LaterLayout(Data: PtrInt);
    procedure UnColsResize(Sender: TObject);
    procedure ShapeChange(Sender: TObject);
    procedure AlgoChange(Sender: TObject);
    procedure AlgoRange(Reset: Boolean);
    procedure ToolActChange(Sender: TObject);
    procedure ToolBrowseClick(Sender: TObject);
    function ToolAct: TToolAct;
    function ToolTarget: string;
    function ToolInPlace: Boolean;
    function SaveState: TStringList;
    procedure LoadState(S: TStringList);
    procedure BrowseClick(Sender: TObject);
    procedure BrowseFolderClick(Sender: TObject);
    procedure AnyChange(Sender: TObject);
    procedure PackInChange(Sender: TObject);
    procedure UnInChange(Sender: TObject);
    procedure LangChange(Sender: TObject);
    procedure Rebuild(Data: PtrInt);
    procedure DetectClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure StartTool;
    procedure TimerTick(Sender: TObject);
    procedure FilesDropped(Sender: TObject; const FileNames: array of string);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormShow(Sender: TObject);
    function Args(Kind: TJobKind): TStringList;
    procedure RefreshCommand;
    procedure RunJob(Kind: TJobKind; A: TStringList; const OutPath: string; Total: Int64);
    function PathOk(const OutP: string; const Ins: array of string; SameOnly: Boolean;
      Parts: Boolean = False): Boolean;
    function MayReplace(const OutP: string; Parts: Boolean): Boolean;
    function DiscardOuts: string;
    function CommitOuts: string;
    procedure EndJob(ExitCode: Integer);
    procedure HandleLine(const Line: string);
    procedure ApplyRecommendation(const Line: string);
    procedure SetRunning(R: Boolean);
    procedure ProbeCodecs;
    procedure MarkMissing;
  public
    constructor Create(TheOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  MainForm: TMainForm;

implementation

uses
  {$IFDEF UNIX}BaseUnix,{$ENDIF}
  Math, StrUtils, LazUTF8;

{$IFDEF WINDOWS}
// these three only: the Windows unit would hide SysUtils' DeleteFile and others
const
  EVENT_MODIFY_STATE = $0002;
function OpenEventA(Access: LongWord; Inherit: LongBool; Name: PAnsiChar): THandle;
  stdcall; external 'kernel32.dll';
function SetEvent(H: THandle): LongBool; stdcall; external 'kernel32.dll';
function CloseHandle(H: THandle): LongBool; stdcall; external 'kernel32.dll';
{$ENDIF}

// 0.9.9k: asks ytool to stop as Ctrl+C does: it stops what it started and
// deletes its temporary files and its unfinished output, then exits (130).
// Killing it (TerminateProcess, SIGKILL) left them all; that is now only the
// last resort, when it does not stop by itself (StopWait).
procedure AskToStop(P: TProcess);
{$IFDEF WINDOWS}
var
  H: THandle;
{$ENDIF}
begin
  if not Assigned(P) or not P.Running then
    exit;
{$IFDEF UNIX}
  FpKill(P.ProcessID, SIGTERM);
{$ENDIF}
{$IFDEF WINDOWS}
  H := OpenEventA(EVENT_MODIFY_STATE, False,
    PAnsiChar('Local\ytool-cancel-' + IntToStr(P.ProcessID)));
  if H <> 0 then
  begin
    SetEvent(H);
    CloseHandle(H);
  end
  else
    // an older ytool, without the event
    P.Terminate(1);
{$ENDIF}
end;

const
  // how long ytool gets to stop and clean up before it is killed
  StopWait = 15000;

const
  // codec groups: what kind of data, and the codecs for it (ytool help precomp)
  GroupTitles: array[0..5] of TStr = (sGrpDeflate, sGrpJpeg, sGrpZstd, sGrpLzma, sGrpLzo, sGrpWav);
  GroupCodecs: array[0..5] of string = (
    'zlib preflate libdeflate png ppa', 'pja brunsli', 'zstd lz4 lz4hc lz4f unity',
    'lzma lzip', 'lzo1x lzo1c lzo2a', 'flac wavpack fsb pmpa poa');
  // a tooltip per codec, in the order of GroupCodecs
  CodecHints: array[0..21] of TStr = (sHZlib, sHPreflate, sHLibdeflate, sHPng,
    sHPpa, sHPja, sHBrunsli, sHZstd, sHLz4, sHLz4hc, sHLz4f, sHUnity, sHLzma, sHLzip,
    sHLzo1x, sHLzo1c, sHLzo2a, sHFlac, sHWavpack, sHFsb, sHPmpa, sHPoa);
  // zpaq-std's algorithms for -zsp:ma: name:lowest:highest:default level
  // (as ZspAlgorithm in PrecompMain)
  ZsAlgos: array[0..28] of string = ('zstd:1:22:3', 'brotli:0:11:11',
    'lzma:0:9:6', 'flzma2:1:10:5', 'uflzma2:1:11:5', 'lz:0:9:6', 'bzip2:1:9:9',
    'deflate:0:12:6', 'lizard:10:49:17', 'lz5:1:15:9', 'lz5hc:1:15:9',
    'lz5f:1:15:9', 'snappy:1:2:2', 'lzfse:0:1:1', 'hs:0:2:1', 'bzip3:1:9:9',
    'bsc:1:10:3', 'lzh:1:4:4', 'ppmd:2:32:6', 'kanzi:1:9:2', 'lz6:1:13:7',
    'lz6hc:1:15:9', 'lz6hc1:0:15:0', 'lz6hc2:1:15:9', 'zxc:1:7:3', 'lz4:1:12:9', 'lz4hc:1:12:9',
    'lz4f:1:12:9', 'lzav:0:1:1');
  // label column width of the option rows
  LblW = 196;
  // the gap under each row
  RowGap = 5;

const
  ToolActNames: array[TToolAct] of TStr = (sActFind, sActExtract, sActErase, sActReplace, sActPutBack);
  ToolActDescs: array[TToolAct] of TStr = (sDescFind, sDescExtract, sDescErase, sDescReplace, sDescPutBack);

function Quote(const S: string): string;
begin
  if (S = '') or (Pos(' ', S) > 0) then
    Result := '"' + S + '"'
  else
    Result := S;
end;

function HumanSize(N: Int64): string;
begin
  if N >= 1 shl 30 then Result := Format('%.2f GB', [N / (1 shl 30)])
  else if N >= 1 shl 20 then Result := Format('%.1f MB', [N / (1 shl 20)])
  else if N >= 1 shl 10 then Result := Format('%.1f KB', [N / (1 shl 10)])
  else Result := IntToStr(N) + ' B';
end;

// the size of P, or of its parts when there is no P but P.001
function OutputSize(const P: string): Int64;
var
  N: Integer;
  SR: TSearchRec;
begin
  Result := 0;
  if FileExists(P) then
    exit;
  N := 1;
  while FileExists(PartName(P, N)) do
  begin
    if FindFirst(PartName(P, N), faAnyFile, SR) = 0 then
    begin
      Inc(Result, SR.Size);
      FindClose(SR);
    end;
    Inc(N);
  end;
end;

function PathSize(const P: string): Int64;

  // Above: the folders over D, for a link back to one of them (ytool skips it)
  function FolderSize(const D: string; const Above: TStringArray): Int64;
  var
    SR: TSearchRec;
    Here: TStringArray;
    F: string;
    I: Integer;
    Loop: Boolean;
  begin
    Result := 0;
    if Length(Above) > 256 then
      Exit;
    Here := Copy(Above);
    SetLength(Here, Length(Here) + 1);
    Here[High(Here)] := D;
    if FindFirst(D + '*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') then
          if (SR.Attr and faDirectory) <> 0 then
          begin
            F := D + SR.Name;
            Loop := False;
            if IsLink(F) then
              for I := 0 to High(Here) do
                Loop := Loop or SameFolder(F + PathDelim, Here[I]);
            if not Loop then
              Inc(Result, FolderSize(F + PathDelim, Here));
          end
          else
            Inc(Result, SR.Size);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
  end;

var
  SR: TSearchRec;
begin
  Result := 0;
  if FileExists(P) then
  begin
    if FindFirst(P, faAnyFile, SR) = 0 then
    begin
      Result := SR.Size;
      FindClose(SR);
    end;
  end
  else if DirectoryExists(P) then
    Result := FolderSize(IncludeTrailingPathDelimiter(P), nil);
end;

var
  StackTop: Integer = 0;

// a check box in a grid of them: a little lower than a row
function GridH: Integer;
begin
  Result := CtlH - 4;
end;

// LCL puts a new alTop control above the ones already there; an ever
// growing Top keeps them in the order they are created
procedure Stack(C: TControl);
begin
  Inc(StackTop, 1000);
  C.Top := StackTop;
end;

// " Result " -> "Result": the old group box captions carry spaces
function Bare(const S: string): string;
begin
  Result := Trim(S);
end;

// a part of a codec spec: the field N (0-based) of 'name:lo:hi:def'
function AlgoField(const Spec: string; N: Integer): string;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    P.Delimiter := ':';
    P.StrictDelimiter := True;
    P.DelimitedText := Spec;
    if N < P.Count then Result := P[N] else Result := '';
  finally
    P.Free;
  end;
end;

{ TMainForm }

function TMainForm.YtoolPath: string;
begin
  Result := ExtractFilePath(Application.ExeName) + 'ytool' +
    {$IFDEF WINDOWS}'.exe'{$ELSE}''{$ENDIF};
end;

// ytool-gui/ytool-gui.cfg in the user's config folder. Spelled out:
// GetAppConfigFile goes by the application's name, which the LCL changes.
function TMainForm.ConfigFile: string;
var
  D: string;
begin
{$IFDEF WINDOWS}
  D := GetEnvironmentVariable('LOCALAPPDATA');
  if D = '' then
    D := GetEnvironmentVariable('APPDATA');
{$ELSE}
  D := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if D = '' then
    D := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME')) + '.config';
{$ENDIF}
  Result := IncludeTrailingPathDelimiter(D) + 'ytool-gui' + PathDelim + 'ytool-gui.cfg';
end;

function TMainForm.PageIdx: Integer;
begin
  if Tabs = nil then
    Result := 0
  else
    Result := Tabs.ItemIndex;
end;

procedure TMainForm.SetPage(I: Integer);
var
  J: Integer;
begin
  Tabs.ItemIndex := I;
  for J := 0 to High(PagePanels) do
    PagePanels[J].Visible := J = Tabs.ItemIndex;
  // Unpack and Tools have few fields: the log takes the room
  if Tabs.ItemIndex in [1, 3] then
    Log.Height := Max(110, ClientHeight div 2 - 60)
  else if ClientHeight < 760 then
    Log.Height := 64
  else if Tabs.ItemIndex = 0 then
    Log.Height := 88
  else
    Log.Height := 110;
end;

procedure TMainForm.TabsChange(Sender: TObject);
begin
  SetPage(Tabs.ItemIndex);
  RefreshCommand;
end;

// --- building blocks -------------------------------------------------------

// a dark card with a coral title; its rows go alTop inside
function TMainForm.Section(AParent: TWinControl; const Title: string; AAlign: TAlign): TPanel;
var
  Lb: TLabel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := AAlign;
  if AAlign = alTop then
  begin
    Stack(Result);
    Result.AutoSize := True;
  end;
  Result.BevelOuter := bvNone;
  Result.Color := cPanel;
  Result.ParentColor := False;
  Result.BorderSpacing.Around := 4;
  Result.ChildSizing.LeftRightSpacing := 12;
  Result.ChildSizing.TopBottomSpacing := 8;
  Lb := TLabel.Create(Self);
  Lb.Parent := Result;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.Caption := Title;
  Lb.Font.Color := cAccent;
  Lb.Font.Style := [fsBold];
  Lb.BorderSpacing.Bottom := 6;
end;

// an invisible box holding controls that come and go, so that showing them
// again keeps their place among the rows around it
function TMainForm.Holder(AParent: TWinControl): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := alTop;
  Stack(Result);
  Result.AutoSize := True;
  Result.BevelOuter := bvNone;
  Result.ParentColor := True;
end;

// label | control
function TMainForm.Row(AParent: TWinControl; const ACaption: string; C: TControl;
  Stretch: Boolean; LabelW: Integer): TPanel;
var
  Lb: TLabel;
begin
  // every row as high as one control, the same gap under each
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := alTop;
  Stack(Result);
  Result.AutoSize := False;
  Result.Height := CtlH;
  Result.BevelOuter := bvNone;
  Result.ParentColor := True;
  Result.BorderSpacing.Bottom := RowGap;
  if LabelW = 0 then
    LabelW := LblW;
  // LabelW < 0: no label, the control takes the whole row
  if LabelW > 0 then
  begin
    Lb := TLabel.Create(Self);
    Lb.Parent := Result;
    Lb.Align := alLeft;
    Lb.AutoSize := False;
    Lb.Width := LabelW;
    Lb.Layout := tlCenter;
    Lb.Caption := ACaption;
    Lb.Font.Color := cDim;
  end;
  C.Parent := Result;
  if Stretch then
    C.Align := alClient
  else
  begin
    C.Align := alLeft;
    C.Left := 5000;
  end;
end;

function TMainForm.EditRow(AParent: TWinControl; const ACaption, Key, AHint: string): TEdit;
var
  F: TYField;
begin
  F := TYField.Create(Self);
  Result := F.Edit;
  Result.TextHint := AHint;
  Result.OnChange := @AnyChange;
  Row(AParent, ACaption, F, True);
  if Key <> '' then
    Keyed.AddObject(Key, Result);
end;

function TMainForm.NewNum(AParent: TWinControl; const Key: string;
  AMin, AMax, ADefault: Integer): TYNum;
begin
  Result := TYNum.Create(Self);
  if AParent <> nil then
    Result.Parent := AParent;
  Result.SetRange(AMin, AMax);
  Result.Value := ADefault;
  Result.OnChange := @AnyChange;
  if Key <> '' then
    Keyed.AddObject(Key, Result);
end;

function TMainForm.NumRow(AParent: TWinControl; const ACaption, Key: string;
  AMin, AMax, ADefault: Integer): TYNum;
begin
  Result := NewNum(nil, Key, AMin, AMax, ADefault);
  Row(AParent, ACaption, Result, True);
end;

function TMainForm.NewCheck(AParent: TWinControl; const ACaption, Key: string): TYCheck;
begin
  Result := TYCheck.Create(Self);
  if AParent <> nil then
    Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.OnChange := @AnyChange;
  if Key <> '' then
    Keyed.AddObject(Key, Result);
end;

function TMainForm.NewSeg(AParent: TWinControl; const Key: string; const Items: array of string): TYSeg;
var
  S: string;
begin
  Result := TYSeg.Create(Self);
  if AParent <> nil then
    Result.Parent := AParent;
  for S in Items do
    Result.Items.Add(S);
  Result.ItemIndex := 0;
  Result.OnChange := @AnyChange;
  if Key <> '' then
    Keyed.AddObject(Key, Result);
end;

function TMainForm.PathRow(AParent: TWinControl; const ACaption: string;
  out Ed: TEdit; Folder, Save: Boolean; ATag: Integer): TPanel;
var
  B: TYButton;
  F: TYField;
begin
  F := TYField.Create(Self);
  Ed := F.Edit;
  Ed.Tag := ATag;
  Result := Row(AParent, ACaption, F, True, 110);
  B := TYButton.Create(Self);
  B.Parent := Result;
  B.Caption := L(sBrowse);
  B.Tag := ATag;
  B.Align := alRight;
  B.BorderSpacing.Left := 6;
  if Save then
    B.HelpKeyword := 'save'
  else
    B.HelpKeyword := 'open';
  B.OnClick := @BrowseClick;
  if Folder then
  begin
    B := TYButton.Create(Self);
    B.Parent := Result;
    B.Caption := L(sFolder);
    B.Tag := ATag;
    B.Align := alRight;
    B.BorderSpacing.Left := 6;
    B.OnClick := @BrowseFolderClick;
  end;
end;

// --- the window ------------------------------------------------------------

procedure TMainForm.BuildTop;
var
  P: TPanel;
  Lb: TLabel;
  G: TLang;
begin
  P := TPanel.Create(Self);
  P.Parent := Root;
  P.Align := alTop;
  P.BevelOuter := bvNone;
  P.AutoSize := True;
  P.Color := cPanel;
  P.ParentColor := False;
  P.ChildSizing.LeftRightSpacing := 12;
  P.ChildSizing.TopBottomSpacing := 4;
  Lb := TLabel.Create(Self);
  Lb.Parent := P;
  Lb.Align := alLeft;
  Lb.Layout := tlCenter;
  Lb.Caption := 'ytool';
  Lb.Font.Color := cAccent;
  Lb.Font.Style := [fsBold];
  Lb.Font.Size := UiFontSize + 5;
  Lb.BorderSpacing.Right := 18;
  Tabs := TYSeg.Create(Self);
  Tabs.Tabs := True;
  Tabs.Parent := P;
  Tabs.Align := alLeft;
  Tabs.Left := 200;
  Tabs.Items.Add(Bare(L(sTabPack)));
  Tabs.Items.Add(Bare(L(sTabUnpack)));
  Tabs.Items.Add(Bare(L(sTabAnalyze)));
  Tabs.Items.Add(Bare(L(sTabTools)));
  Tabs.ItemIndex := 0;
  Tabs.OnChange := @TabsChange;
  LangBox := TYSeg.Create(Self);
  LangBox.Parent := P;
  LangBox.Align := alRight;
  LangBox.BorderSpacing.Top := 6;
  LangBox.BorderSpacing.Bottom := 6;
  for G := Low(TLang) to High(TLang) do
  begin
    LangBox.Items.Add(UpperCase(LangCodes[G]));
    LangBox.Hint := LangBox.Hint + IfThen(LangBox.Hint <> '', ', ', '') + LangNames[G];
  end;
  LangBox.ShowHint := True;
  // alRight goes by Left: the language name, then its choices
  LangBox.Left := 3000;
  LangBox.ItemIndex := Ord(Lang);
  LangBox.OnChange := @LangChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := P;
  Lb.Align := alRight;
  Lb.Layout := tlCenter;
  Lb.BorderSpacing.Right := 8;
  Lb.Font.Color := cDim;
  Lb.Caption := L(sLanguage);
  Lb.Left := 2000;
end;

procedure TMainForm.ColsResize(Sender: TObject);
var
  W: Integer;
begin
  // codecs 30%, the result 32%, the advanced options the rest
  W := PackBody.ClientWidth;
  Cols[0].Width := W * 30 div 100;
  Cols[1].Width := W * 32 div 100;
end;

// how far down the visible contents of P go
function ContentBottom(P: TWinControl): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to P.ControlCount - 1 do
    if P.Controls[I].Visible then
      Result := Max(Result, P.Controls[I].Top + P.Controls[I].Height);
  Inc(Result, P.ChildSizing.TopBottomSpacing);
end;

// the columns as high as the tallest one needs, at least the room there is
procedure TMainForm.PackLayout(Sender: TObject);
var
  I, J, H, Need: Integer;
  C: TControl;
begin
  // only once the rows have their real places (before, Top is Stack's)
  if (PackScroll = nil) or (PackBody = nil) or FUpdating or not Showing then
    exit;
  // the output's button as wide as the input's two: both fields end at the
  // same place
  C := PackOut.Parent.Parent.Controls[PackOut.Parent.Parent.ControlCount - 1];
  I := PackIn.Parent.Parent.ClientWidth - PackIn.Parent.Left - PackIn.Parent.Width
    - C.BorderSpacing.Left;
  if (I > 0) and (C.Constraints.MinWidth <> I) then
    C.Constraints.MinWidth := I;
  Need := 0;
  for I := 0 to 2 do
  begin
    H := 0;
    for J := 0 to Cols[I].ControlCount - 1 do
    begin
      C := Cols[I].Controls[J];
      if not C.Visible then
        continue;
      if C.Align = alClient then
        Inc(H, ContentBottom(TWinControl(C)))
      else
        Inc(H, C.Height);
      Inc(H, C.BorderSpacing.Around * 2);
    end;
    Need := Max(Need, H);
  end;
  PackBody.Height := Max(Min(Need, 4000), PackScroll.ClientHeight);
end;

procedure TMainForm.LaterLayout(Data: PtrInt);
begin
  PackLayout(nil);
end;

procedure TMainForm.UnColsResize(Sender: TObject);
begin
  UnCols[0].Width := (UnBody.ClientWidth - 2 * UnBody.ChildSizing.LeftRightSpacing) div 2;
end;

procedure TMainForm.BuildPack(Page: TPanel);
var
  Names: TStringList;
  G, I, K, W, PW, PH: Integer;
  S, Box, Grid, Flow, R: TPanel;
  Parts: TStringList;
  Lb: TLabel;
  A: string;
begin
  PathRow(Page, L(sInShort), PackIn, True, False, 1);
  PackIn.TextHint := L(sPackIn);
  PackIn.OnChange := @PackInChange;
  PathRow(Page, L(sOutShort), PackOut, False, True, 2);
  PackOut.TextHint := L(sSaveAs);
  PackOut.OnChange := @AnyChange;

  // the columns scroll when the window is too low for them (PackLayout)
  PackScroll := TScrollBox.Create(Self);
  PackScroll.Parent := Page;
  PackScroll.Align := alClient;
  PackScroll.BorderStyle := bsNone;
  PackScroll.HorzScrollBar.Visible := False;
  PackScroll.VertScrollBar.Tracking := True;
  PackScroll.Color := cBg;
  PackScroll.OnResize := @PackLayout;
  PackBody := TPanel.Create(Self);
  PackBody.Parent := PackScroll;
  PackBody.Align := alTop;
  // room for the sections until PackLayout knows: with none, the ones that
  // fill a column loop in LCL's auto-size
  PackBody.Height := 640;
  PackBody.BevelOuter := bvNone;
  PackBody.ParentColor := True;
  PackBody.ChildSizing.LeftRightSpacing := 0;
  PackBody.OnResize := @ColsResize;
  for I := 0 to 2 do
  begin
    Cols[I] := TPanel.Create(Self);
    Cols[I].Parent := PackBody;
    Cols[I].BevelOuter := bvNone;
    Cols[I].ParentColor := True;
    if I < 2 then
    begin
      Cols[I].Align := alLeft;
      Cols[I].Left := I * 1000;
      Cols[I].Width := 380;
    end
    else
      Cols[I].Align := alClient;
  end;

  // --- column 1: codecs
  S := Section(Cols[0], L(sSecCodecs), alClient);
  R := Holder(S);
  DetectBtn := TYButton.Create(Self);
  DetectBtn.Parent := R;
  DetectBtn.Caption := L(sDetect);
  DetectBtn.Align := alTop;
  DetectBtn.OnClick := @DetectClick;
  Lb := TLabel.Create(Self);
  Lb.Parent := S;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.WordWrap := True;
  Lb.Font.Color := cDim;
  Lb.Caption := L(sDetectHint);
  Lb.BorderSpacing.Top := 4;
  Lb.BorderSpacing.Bottom := 6;

  SetLength(Codecs, 0);
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ' ';
    for G := 0 to High(GroupTitles) do
    begin
      Lb := TLabel.Create(Self);
      Lb.Parent := S;
      Lb.Align := alTop;
      Stack(Lb);
      Lb.Caption := L(GroupTitles[G]);
      Lb.Font.Color := cText;
      Lb.Font.Style := [fsBold];
      Lb.BorderSpacing.Top := 4;
      Flow := Holder(S);
      Flow.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
      Flow.ChildSizing.ControlsPerLine := 3;
      Flow.ChildSizing.HorizontalSpacing := 12;
      Flow.BorderSpacing.Left := 8;
      Parts.DelimitedText := GroupCodecs[G];
      for I := 0 to Parts.Count - 1 do
      begin
        K := Length(Codecs);
        SetLength(Codecs, K + 1);
        Codecs[K].Name := Parts[I];
        Codecs[K].Box := NewCheck(Flow, Parts[I], 'codec.' + Parts[I]);
        Codecs[K].Box.Hint := L(CodecHints[K]);
        Codecs[K].Box.ShowHint := True;
      end;
    end;
  finally
    Parts.Free;
  end;
  // every codec box as wide as the widest: the columns line up from one
  // group to the next
  W := 0;
  for K := 0 to High(Codecs) do
  begin
    Codecs[K].Box.GetPreferredSize(PW, PH);
    W := Max(W, PW);
  end;
  for K := 0 to High(Codecs) do
  begin
    Codecs[K].Box.Constraints.MinWidth := W;
    Codecs[K].Box.Constraints.MaxHeight := GridH;
  end;
  Lb := TLabel.Create(Self);
  Lb.Parent := S;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.BorderSpacing.Top := 6;
  MoreCodecs := EditRow(S, L(sMoreCodecs), 'more', L(sMoreHint));
  TPanel(MoreCodecs.Parent.Parent).Controls[0].Width := 90;

  // --- column 2: the result
  S := Section(Cols[1], L(sSecFinal), alTop);
  FinalSeg := NewSeg(nil, 'final', [L(sOff), 'fast-lzma2', 'zpaq-std', UTF8LowerCase(L(sProgram))]);
  // fast-lzma2 -l3 unless changed, as before
  FinalSeg.ItemIndex := 1;
  FinalSeg.OnChange := @ShapeChange;
  Row(S, '', FinalSeg, True, -1).BorderSpacing.Bottom := 2 * RowGap;
  Box := Holder(S);
  // fast-lzma2: -l#[x][:d#][:o#]
  FlBox := Holder(Box);
  FlLevel := NumRow(FlBox, L(sLevel) + ' (-l)', 'fl.level', 1, 10, 3);
  FlX := NewCheck(nil, L(sHighX), 'fl.x');
  Row(FlBox, '', FlX, False, -1);
  FlDict := NewNum(nil, 'fl.dict', 0, 1024, 0);
  FlDict.SetSteps([0, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024]);
  FlDict.Suffix := 'mb';
  FlDict.AutoText := L(sAuto);
  Row(FlBox, L(sDict), FlDict, True);
  FlOverlap := NumRow(FlBox, L(sOverlap), 'fl.overlap', -1, 14, -1);
  FlOverlap.AutoText := L(sAuto);
  // zpaq-std: -zsp[#[#]] or -zsp[#[#]]:ma:<a>[:#]
  ZsBox := Holder(Box);
  ZsMode := NewSeg(nil, 'zs.mode', [L(sZsLevels), L(sZsAlgo)]);
  ZsMode.OnChange := @ShapeChange;
  Row(ZsBox, L(sZsBy), ZsMode, True);
  Grid := Holder(ZsBox);
  ZsLvBox := Holder(Grid);
  ZsLevel := NumRow(ZsLvBox, L(sLevel) + ' (-zsp)', 'zs.level', 0, 5, 2);
  ZsAlBox := Holder(Grid);
  ZsAlgo := TYNum.Create(Self);
  Names := TStringList.Create;
  try
    for A in ZsAlgos do
      Names.Add(AlgoField(A, 0));
    ZsAlgo.SetNames(Names.ToStringArray);
  finally
    Names.Free;
  end;
  ZsAlgo.Value := 0;
  ZsAlgo.OnChange := @AlgoChange;
  Keyed.AddObject('zs.algo', ZsAlgo);
  Row(ZsAlBox, L(sAlgo), ZsAlgo, True);
  ZsAlgoLevel := NumRow(ZsAlBox, L(sLevel), 'zs.alevel', 0, 22, 0);
  AlgoRange(True);
  ZsBlock := NumRow(ZsBox, L(sBlock), 'zs.block', -1, 11, -1);
  ZsBlock.AutoText := L(sAuto);
  // a program: -e
  ExBox := Holder(Box);
  ExProg := EditRow(ExBox, L(sProgram) + ' (-e)', 'ex.prog', L(sProgHint));

  S := Section(Cols[1], L(sRepeated), alTop);
  DedupSeg := NewSeg(nil, 'dedup', [L(sOff), L(sDdMem), 'srep', 'OSREP']);
  DedupSeg.OnChange := @ShapeChange;
  Row(S, '', DedupSeg, True, -1).BorderSpacing.Bottom := 2 * RowGap;
  Box := Holder(S);
  SrepBox := Holder(Box);
  SrepMethod := NumRow(SrepBox, L(sMethod) + ' (-srep:m#)', 'srep.method', 1, 5, 3);
  SrepParams := EditRow(SrepBox, L(sSrepParams), 'srep.sp', L(sSrepHint));
  SrepSeed := EditRow(SrepBox, L(sSeed), 'srep.seed', L(sSeedHint));
  OsrepBox := Holder(Box);
  OsrepParams := EditRow(OsrepBox, L(sOsrepParams), 'osrep.osp', 'm3:l64');
  // in a box of its own: shown again, it would go after the next rows
  DmBox := Holder(Holder(S));
  DedupMem := EditRow(DmBox, L(sDedupMem), 'dedup.dm', '75p');
  FullScan := NewCheck(nil, L(sFullScan), 'dedup.f');
  Row(DmBox, '', FullScan, False, -1);
  R := Holder(S);
  R.BorderSpacing.Top := 10;
  SplitEd := EditRow(R, L(sSplitC), 'chunk', '700mb, 4gb');

  // memory and the size of the blocks ytool works on
  S := Section(Cols[1], L(sSecMem), alClient);
  LowMem := NewSeg(nil, 'lm', ['0', '1', '2', '3']);
  Row(S, L(sLowMem), LowMem, True);
  ScanBlock := EditRow(S, L(sScanBlock), 'c', '16mb');
  Prefetch := EditRow(S, L(sPrefetch), 'p', '0mb');
  DecBlock := EditRow(S, L(sDecBlock), 'db', '512mb');

  // --- column 3: advanced
  S := Section(Cols[2], L(sSecAdv), alClient);
  R := Holder(S);
  ThreadsAuto := NewCheck(nil, L(sAuto), 'threads.auto');
  ThreadsAuto.Checked := True;
  Row(R, L(sThreadsT), ThreadsAuto, False);
  Threads := NewNum(TPanel(ThreadsAuto.Parent), 'threads', 1, 256, 4);
  Threads.Align := alClient;
  Threads.BorderSpacing.Left := 10;
  Depth := NumRow(S, L(sDepthD), 'depth', 0, 10, 0);
  Depth.Hint := L(sDepthHint);
  Depth.ShowHint := True;
  Priority := NumRow(S, L(sPriority), 'priority', 0, 6, 3);
  PatchDiff := EditRow(S, L(sPatchDiff), 'df', '5p, 5p:l3');
  Rule := EditRow(S, L(sRule), 'r', 'zlib=preflate');
  XDir := EditRow(S, L(sXDir), 'x', '');
  XFail := EditRow(S, L(sXFail), 'X', '');
  CfgEd := EditRow(S, L(sCfg), 'cfg', 'zstd:wl22');
  Flow := Holder(S);
  Flow.BorderSpacing.Top := 4;
  Flow.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Flow.ChildSizing.ControlsPerLine := 2;
  Flow.ChildSizing.HorizontalSpacing := 16;
  Flow.ChildSizing.VerticalSpacing := RowGap;
  Optimise := NewCheck(Flow, L(sOptimise), 'o');
  PatchAll := NewCheck(Flow, L(sPatchAll), 'pa');
  Verbose := NewCheck(Flow, L(sVerbose), 'v');
  for I := 0 to Flow.ControlCount - 1 do
    Flow.Controls[I].Constraints.MaxHeight := GridH;
  R := Holder(S);
  R.BorderSpacing.Top := 6;
  Extra := EditRow(R, L(sOther), 'extra', L(sOtherHint));
  ShapeChange(nil);
end;

procedure TMainForm.BuildUnpack(Page: TPanel);
var
  S: TPanel;
  R: TPanel;
begin
  PathRow(Page, L(sInShort), UnIn, False, False, 3);
  UnIn.TextHint := L(sUnIn);
  UnIn.OnChange := @UnInChange;
  PathRow(Page, L(sOutShort), UnOut, True, True, 4);
  UnOut.TextHint := L(sUnOut);
  UnOut.OnChange := @AnyChange;
  UnBody := TPanel.Create(Self);
  UnBody.Parent := Page;
  UnBody.Align := alClient;
  UnBody.BevelOuter := bvNone;
  UnBody.ParentColor := True;
  UnBody.OnResize := @UnColsResize;
  UnCols[0] := TPanel.Create(Self);
  UnCols[0].Parent := UnBody;
  UnCols[0].Align := alLeft;
  UnCols[0].BevelOuter := bvNone;
  UnCols[0].ParentColor := True;
  UnCols[1] := TPanel.Create(Self);
  UnCols[1].Parent := UnBody;
  UnCols[1].Align := alClient;
  UnCols[1].BevelOuter := bvNone;
  UnCols[1].ParentColor := True;

  S := Section(UnCols[0], L(sSecUnpack), alClient);
  R := Holder(S);
  UnThreadsAuto := NewCheck(nil, L(sAuto), 'un.threads.auto');
  UnThreadsAuto.Checked := True;
  Row(R, L(sThreadsT), UnThreadsAuto, False);
  UnThreads := NewNum(TPanel(UnThreadsAuto.Parent), 'un.threads', 1, 256, 4);
  UnThreads.Align := alClient;
  UnThreads.BorderSpacing.Left := 10;
  UnPriority := NumRow(S, L(sPriority), 'un.priority', 0, 6, 3);
  UnDedupMem := EditRow(S, L(sDedupMem), 'un.dm', '75p');
  UnPrefetch := EditRow(S, L(sPrefetch), 'un.p', '0mb');

  S := Section(UnCols[1], Bare(L(sOptions)), alClient);
  UnSrep := EditRow(S, L(sSrepParams), 'un.sp', L(sSrepHint));
  UnProg := EditRow(S, L(sUnProg), 'un.e', L(sProgHint));
  UnExtra := EditRow(S, L(sOther), 'un.extra', L(sOtherHint));
  UnVerbose := NewCheck(nil, L(sVerbose), 'un.v');
  Row(S, '', UnVerbose, False, -1);
end;

procedure TMainForm.BuildAnalyze(Page: TPanel);
var
  Lb: TLabel;
  S: TPanel;
begin
  // 0.9.9n: analyze takes a folder too
  PathRow(Page, L(sInShort), AnIn, True, False, 5);
  AnIn.TextHint := L(sAnIn);
  AnIn.OnChange := @AnyChange;
  S := Section(Page, L(sSecReport), alClient);
  // 0.9.9at: analyze -install:<time>
  AnInstall := EditRow(S, L(sInstallTime), 'an.install', L(sInstallHint));
  Lb := TLabel.Create(Self);
  Lb.Parent := S;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.WordWrap := True;
  Lb.Font.Color := cDim;
  Lb.Caption := L(sAnAbout);
  Lb.BorderSpacing.Bottom := 6;
  AnReport := TMemo.Create(Self);
  AnReport.Parent := S;
  AnReport.Align := alClient;
  AnReport.ReadOnly := True;
  AnReport.ScrollBars := ssAutoBoth;
  AnReport.BorderStyle := bsNone;
  StyleField(AnReport);
end;

procedure TMainForm.BuildTools(Page: TPanel);
var
  S, Acts: TPanel;
  A: TToolAct;
  F: TToolField;
  Fld: TYField;
const
  Modes: array[TToolField] of TFieldMode = (fmFolder, fmFolder, fmFolder, fmOpen, fmOpen, fmFolder, fmSave);
begin
  // the actions as a list on the left, the chosen one's fields on the right
  Acts := Section(Page, L(sWhatToDo), alLeft);
  Acts.AutoSize := True;
  ToolSeg := TYSeg.Create(Self);
  ToolSeg.Vertical := True;
  ToolSeg.Parent := Acts;
  ToolSeg.Align := alTop;
  Stack(ToolSeg);
  for A := Low(TToolAct) to High(TToolAct) do
    ToolSeg.Items.Add(L(ToolActNames[A]));
  ToolSeg.ItemIndex := 0;
  ToolSeg.OnChange := @ToolActChange;
  Keyed.AddObject('tool.act', ToolSeg);
  S := Section(Page, L(sSecTool), alClient);
  ToolDesc := TLabel.Create(Self);
  ToolDesc.Parent := S;
  ToolDesc.Align := alTop;
  Stack(ToolDesc);
  ToolDesc.WordWrap := True;
  ToolDesc.Font.Color := cDim;
  ToolDesc.BorderSpacing.Top := 4;
  ToolDesc.BorderSpacing.Bottom := 10;
  // one row per field, in an order that suits every action; ToolActChange
  // shows the ones the action uses and names them
  for F := Low(TToolField) to High(TToolField) do
  begin
    Fld := TYField.Create(Self);
    ToolRows[F].Ed := Fld.Edit;
    ToolRows[F].Ed.OnChange := @AnyChange;
    Keyed.AddObject('tool.f' + IntToStr(Ord(F)), ToolRows[F].Ed);
    ToolRows[F].Panel := Row(S, '', Fld, True, 280);
    ToolRows[F].Lbl := TLabel(ToolRows[F].Panel.Controls[0]);
    ToolRows[F].Mode := Modes[F];
    ToolRows[F].Btn := TYButton.Create(Self);
    ToolRows[F].Btn.Parent := ToolRows[F].Panel;
    ToolRows[F].Btn.Align := alRight;
    ToolRows[F].Btn.BorderSpacing.Left := 6;
    ToolRows[F].Btn.Tag := Ord(F);
    if Modes[F] = fmFolder then
      ToolRows[F].Btn.Caption := L(sFolder)
    else
      ToolRows[F].Btn.Caption := L(sBrowse);
    ToolRows[F].Btn.OnClick := @ToolBrowseClick;
    if F = tfFile then
    begin
      // right under the file: work on a copy (the default)
      // in rows of their own, under the fields (the same label column)
      KeepBox := TYCheck.Create(Self);
      Row(S, '', KeepBox, False, 280);
      KeepBox.Checked := True;
      Keyed.AddObject('tool.keep', KeepBox);
      // shows or hides the warning, which moves the rows: reorder
      KeepBox.OnChange := @ToolActChange;
      InPlaceLbl := TLabel.Create(Self);
      InPlaceLbl.Font.Style := [fsBold];
      InPlaceLbl.Font.Color := cAccent;
      InPlaceLbl.Caption := L(sInPlace);
      InPlaceLbl.Layout := tlCenter;
      Row(S, '', InPlaceLbl, True, 280);
    end;
  end;
  ToolActChange(nil);
end;

function TMainForm.ToolAct: TToolAct;
begin
  Result := TToolAct(ToolSeg.ItemIndex);
end;

function TMainForm.ToolInPlace: Boolean;
begin
  Result := ToolAct in [taErase, taReplace, taPutBack];
end;

// the file the action changes: the copy when "keep the original" is ticked
function TMainForm.ToolTarget: string;
begin
  Result := ToolRows[tfFile].Ed.Text;
  if ToolInPlace and KeepBox.Checked and (Result <> '') then
    Result := CopyName(Result);
end;

procedure TMainForm.ToolActChange(Sender: TObject);
const
  Uses_: array[TToolAct] of set of TToolField = (
    [tfStreams, tfFile, tfMapOut],            // find
    [tfMapIn, tfFile, tfOutFolder],           // extract
    [tfStreams, tfFile, tfMapOut],            // erase
    [tfOld, tfNew, tfFile, tfMapOut],         // replace
    [tfMapIn, tfStreams, tfFile]);            // put back
  Names: array[TToolField] of TStr = (sFStreams, sFOldFolder, sFNewFolder, sFMapIn,
    sFOriginal, sFOutFolder, sFMapOut);
  // display order: fields (Ord of TToolField), -1 the "keep the original"
  // box, -2 the in-place warning
  Order: array[TToolAct] of array[0..5] of Integer = (
    (Ord(tfStreams), Ord(tfFile), Ord(tfMapOut), 99, 99, 99),
    (Ord(tfMapIn), Ord(tfFile), Ord(tfOutFolder), 99, 99, 99),
    (Ord(tfStreams), Ord(tfFile), -1, -2, Ord(tfMapOut), 99),
    (Ord(tfOld), Ord(tfNew), Ord(tfFile), -1, -2, Ord(tfMapOut)),
    (Ord(tfMapIn), Ord(tfStreams), Ord(tfFile), -1, -2, 99));
var
  F: TToolField;
  A: TToolAct;
  I, T: Integer;
begin
  A := ToolAct;
  ToolDesc.Caption := L(ToolActDescs[A]);
  for F := Low(TToolField) to High(TToolField) do
  begin
    ToolRows[F].Panel.Visible := F in Uses_[A];
    ToolRows[F].Lbl.Caption := L(Names[F]);
  end;
  if ToolInPlace then
    ToolRows[tfFile].Lbl.Caption := L(sFTarget);
  KeepBox.Parent.Visible := ToolInPlace;
  InPlaceLbl.Parent.Visible := ToolInPlace and not KeepBox.Checked;
  // the rows in this action's order (LCL puts a row shown again at the end)
  ToolDesc.Parent.DisableAlign;
  try
    T := ToolDesc.Top;
    for I := 0 to High(Order[A]) do
    begin
      if Order[A][I] = 99 then
        break;
      Inc(T, 10);
      case Order[A][I] of
        -1: KeepBox.Parent.Top := T;
        -2: InPlaceLbl.Parent.Top := T;
      else
        ToolRows[TToolField(Order[A][I])].Panel.Top := T;
      end;
    end;
  finally
    ToolDesc.Parent.EnableAlign;
  end;
  RefreshCommand;
end;

procedure TMainForm.ToolBrowseClick(Sender: TObject);
var
  F: TToolField;
  O: TOpenDialog;
  SD: TSaveDialog;
  D: TSelectDirectoryDialog;
begin
  F := TToolField(TYButton(Sender).Tag);
  case ToolRows[F].Mode of
    fmFolder:
      begin
        D := TSelectDirectoryDialog.Create(Self);
        try
          if D.Execute then
            ToolRows[F].Ed.Text := D.FileName;
        finally
          D.Free;
        end;
      end;
    fmSave:
      begin
        SD := TSaveDialog.Create(Self);
        try
          SD.Filter := L(sFilterMap);
          SD.DefaultExt := 'map';
          if SD.Execute then
            ToolRows[F].Ed.Text := SD.FileName;
        finally
          SD.Free;
        end;
      end;
  else
    begin
      O := TOpenDialog.Create(Self);
      try
        if F = tfMapIn then
          O.Filter := L(sFilterMap)
        else
          O.Filter := L(sFilterAll);
        if O.Execute then
          ToolRows[F].Ed.Text := O.FileName;
      finally
        O.Free;
      end;
    end;
  end;
end;

// the boxes that depend on a choice: final compression, zpaq-std's way,
// repeated data
procedure TMainForm.ShapeChange(Sender: TObject);
begin
  if FinalSeg = nil then
    exit;
  FlBox.Visible := FinalSeg.ItemIndex = 1;
  ZsBox.Visible := FinalSeg.ItemIndex = 2;
  ExBox.Visible := FinalSeg.ItemIndex = 3;
  ZsLvBox.Visible := ZsMode.ItemIndex = 0;
  ZsAlBox.Visible := ZsMode.ItemIndex = 1;
  SrepBox.Visible := DedupSeg.ItemIndex = 2;
  OsrepBox.Visible := DedupSeg.ItemIndex = 3;
  DmBox.Visible := DedupSeg.ItemIndex > 0;
  PackLayout(nil);
  RefreshCommand;
end;

// the chosen algorithm's levels; below them "auto", its own default
procedure TMainForm.AlgoRange(Reset: Boolean);
var
  Spec: string;
  V: Integer;
begin
  Spec := ZsAlgos[ZsAlgo.Value];
  V := ZsAlgoLevel.Value;
  ZsAlgoLevel.SetRange(StrToInt(AlgoField(Spec, 1)) - 1, StrToInt(AlgoField(Spec, 2)));
  ZsAlgoLevel.AutoText := L(sAuto) + ' (' + AlgoField(Spec, 3) + ')';
  if Reset then
    ZsAlgoLevel.Value := ZsAlgoLevel.MinValue
  else
    ZsAlgoLevel.Value := V;
  ZsAlgoLevel.InvalidatePreferredSize;
  ZsAlgoLevel.AdjustSize;
end;

procedure TMainForm.AlgoChange(Sender: TObject);
begin
  AlgoRange(True);
  RefreshCommand;
end;

procedure TMainForm.BuildBottom;
var
  P, Row_: TPanel;
  Lb: TLabel;
  CmdBox: TYField;
begin
  P := TPanel.Create(Self);
  P.Parent := Root;
  P.Align := alBottom;
  P.BevelOuter := bvNone;
  P.AutoSize := True;
  P.Color := cPanel;
  P.ParentColor := False;
  P.ChildSizing.LeftRightSpacing := 12;
  P.ChildSizing.TopBottomSpacing := 8;

  Row_ := Holder(P);
  Row_.AutoSize := False;
  Row_.Height := CtlH;
  // alRight: the one created last sits at the far left of them
  StartBtn := TYButton.Create(Self);
  StartBtn.Parent := Row_;
  StartBtn.Align := alRight;
  StartBtn.Accent := True;
  StartBtn.Constraints.MinWidth := 150;
  StartBtn.BorderSpacing.Left := 8;
  StartBtn.OnClick := @StartClick;
  CopyBtn := TYButton.Create(Self);
  CopyBtn.Parent := Row_;
  CopyBtn.Align := alRight;
  CopyBtn.Caption := L(sCopy);
  CopyBtn.BorderSpacing.Left := 8;
  CopyBtn.OnClick := @CopyClick;
  Lb := TLabel.Create(Self);
  Lb.Parent := Row_;
  Lb.Align := alLeft;
  Lb.Layout := tlCenter;
  Lb.Font.Color := cDim;
  Lb.Caption := L(sCommand);
  Lb.BorderSpacing.Right := 8;
  CmdBox := TYField.Create(Self);
  CmdBox.Parent := Row_;
  CmdBox.Align := alClient;
  Cmd := CmdBox.Edit;
  Cmd.ReadOnly := True;
  Cmd.Font.Color := cAccentHi;

  Row_ := Holder(P);
  Row_.BorderSpacing.Top := 6;
  Status := TLabel.Create(Self);
  Status.Parent := Row_;
  Status.Align := alTop;
  Stack(Status);
  Status.Caption := L(sReady);
  Bar := TYBar.Create(Self);
  Bar.Parent := Row_;
  Bar.Align := alTop;
  Stack(Bar);
  Bar.Height := 6;
  Bar.BorderSpacing.Top := 4;

  Log := TMemo.Create(Self);
  Log.Parent := P;
  Log.Align := alTop;
  Stack(Log);
  Log.Height := 110;
  Log.BorderSpacing.Top := 8;
  Log.ReadOnly := True;
  Log.ScrollBars := ssAutoVertical;
  Log.BorderStyle := bsNone;
  StyleField(Log);
end;

procedure TMainForm.BuildAll;
var
  I: Integer;
begin
  FUpdating := True;
  Keyed.Clear;
  Root := TPanel.Create(Self);
  Root.Parent := Self;
  Root.Align := alClient;
  Root.BevelOuter := bvNone;
  Root.ParentColor := True;
  BuildTop;
  BuildBottom;
  PageHost := TPanel.Create(Self);
  PageHost.Parent := Root;
  PageHost.Align := alClient;
  PageHost.BevelOuter := bvNone;
  PageHost.ParentColor := True;
  for I := 0 to High(PagePanels) do
  begin
    PagePanels[I] := TPanel.Create(Self);
    PagePanels[I].Parent := PageHost;
    PagePanels[I].Align := alClient;
    PagePanels[I].BevelOuter := bvNone;
    PagePanels[I].ParentColor := True;
    PagePanels[I].ChildSizing.LeftRightSpacing := 10;
    PagePanels[I].ChildSizing.TopBottomSpacing := 10;
    PagePanels[I].Visible := I = 0;
  end;
  BuildPack(PagePanels[0]);
  BuildUnpack(PagePanels[1]);
  BuildAnalyze(PagePanels[2]);
  BuildTools(PagePanels[3]);
  FUpdating := False;
  MarkMissing;
end;

// what was filled in, as key=value
function TMainForm.SaveState: TStringList;
var
  I: Integer;
  O: TObject;
  V: string;
begin
  Result := TStringList.Create;
  for I := 0 to Keyed.Count - 1 do
  begin
    O := Keyed.Objects[I];
    if O is TEdit then V := TEdit(O).Text
    else if O is TYCheck then V := IntToStr(Ord(TYCheck(O).Checked))
    else if O is TYSeg then V := IntToStr(TYSeg(O).ItemIndex)
    else if O is TYNum then V := IntToStr(TYNum(O).Value)
    else continue;
    Result.Values[Keyed[I]] := V;
  end;
  Result.Values['@page'] := IntToStr(PageIdx);
  Result.Values['@packin'] := PackIn.Text;
  Result.Values['@packout'] := PackOut.Text;
  Result.Values['@unin'] := UnIn.Text;
  Result.Values['@unout'] := UnOut.Text;
  Result.Values['@anin'] := AnIn.Text;
  Result.Values['@status'] := Status.Caption;
  // the texts with line breaks go as objects
  Result.AddObject('@log', TStringList.Create);
  TStringList(Result.Objects[Result.Count - 1]).Text := Log.Text;
  Result.AddObject('@report', TStringList.Create);
  TStringList(Result.Objects[Result.Count - 1]).Text := AnReport.Text;
end;

procedure TMainForm.LoadState(S: TStringList);
var
  I, J: Integer;
  O: TObject;
  V: string;
begin
  FUpdating := True;
  try
    for I := 0 to Keyed.Count - 1 do
    begin
      J := S.IndexOfName(Keyed[I]);
      if J < 0 then
        continue;
      V := S.ValueFromIndex[J];
      O := Keyed.Objects[I];
      if O is TEdit then TEdit(O).Text := V
      else if O is TYCheck then TYCheck(O).Checked := V = '1'
      else if O is TYSeg then TYSeg(O).ItemIndex := StrToIntDef(V, 0)
      else if O is TYNum then
      begin
        TYNum(O).Value := StrToIntDef(V, 0);
        // its levels before the level (registered right after it)
        if O = ZsAlgo then
          AlgoRange(False);
      end;
    end;
    SetPage(StrToIntDef(S.Values['@page'], 0));
    PackIn.Text := S.Values['@packin'];
    PackOut.Text := S.Values['@packout'];
    UnIn.Text := S.Values['@unin'];
    UnOut.Text := S.Values['@unout'];
    AnIn.Text := S.Values['@anin'];
    I := S.IndexOf('@log');
    if I >= 0 then
      Log.Text := TStringList(S.Objects[I]).Text;
    I := S.IndexOf('@report');
    if I >= 0 then
      AnReport.Text := TStringList(S.Objects[I]).Text;
  finally
    FUpdating := False;
  end;
  ShapeChange(nil);
  ToolActChange(nil);
end;

constructor TMainForm.Create(TheOwner: TComponent);
var
  Ini: TIniFile;
begin
  inherited CreateNew(TheOwner, 1);
  Caption := 'ytool';
  Color := cBg;
  Font.Name := UiFontName;
  Font.Size := UiFontSize;
  Font.Color := cText;
  Width := 1260;
  Height := 860;
  Constraints.MinWidth := 1000;
  Constraints.MinHeight := 640;
  // never bigger than the screen's work area
  if Width > Screen.WorkAreaWidth - 20 then
    Width := Screen.WorkAreaWidth - 20;
  if Height > Screen.WorkAreaHeight - 40 then
    Height := Screen.WorkAreaHeight - 40;
  Position := poScreenCenter;
  ShowHint := True;
  Application.HintColor := cHover;
  Screen.HintFont.Color := cText;
  Screen.HintFont.Name := UiFontName;
  AllowDropFiles := True;
  OnDropFiles := @FilesDropped;
  OnCloseQuery := @FormCloseQuery;
  OnShow := @FormShow;
  Captured := TStringList.Create;
  Missing := TStringList.Create;
  Keyed := TStringList.Create;

  // the language: the one chosen last time, or the system's
  Lang := SystemLang;
  try
    Ini := TIniFile.Create(ConfigFile);
    try
      Lang := LangFromCode(Ini.ReadString('gui', 'language', LangCodes[Lang]), Lang);
    finally
      Ini.Free;
    end;
  except
  end;

  Timer := TTimer.Create(Self);
  Timer.Interval := 100;
  Timer.Enabled := False;
  Timer.OnTimer := @TimerTick;

  ProbeCodecs;
  BuildAll;
  if not FileExists(YtoolPath) then
    Log.Lines.Add(Format(L(sNoYtool), [YtoolPath]));
  RefreshCommand;
end;

destructor TMainForm.Destroy;
begin
  Captured.Free;
  Missing.Free;
  Keyed.Free;
  inherited Destroy;
end;

procedure TMainForm.FormShow(Sender: TObject);
var
  W, H, MinW, MinH, X, Y: Integer;
begin
  // the size again, now scaled to the screen's DPI, and the minimum too: at
  // 200% it was larger than the screen, and the window's top went off it
  W := Width;
  H := Height;
  MinW := Constraints.MinWidth;
  MinH := Constraints.MinHeight;
  FitWindow(Screen.WorkAreaLeft, Screen.WorkAreaTop, Screen.WorkAreaWidth,
    Screen.WorkAreaHeight, W, H, MinW, MinH, X, Y);
  Constraints.MinWidth := MinW;
  Constraints.MinHeight := MinH;
  SetBounds(X, Y, W, H);
  SetPage(PageIdx);
  Application.QueueAsyncCall(@LaterLayout, 0);
  DarkenNative(Self);
end;

procedure TMainForm.LangChange(Sender: TObject);
var
  Ini: TIniFile;
begin
  if (Job <> jkNone) or (TLang(LangBox.ItemIndex) = Lang) then
    exit;
  Lang := TLang(LangBox.ItemIndex);
  try
    ForceDirectories(ExtractFilePath(ConfigFile));
    Ini := TIniFile.Create(ConfigFile);
    try
      Ini.WriteString('gui', 'language', LangCodes[Lang]);
    finally
      Ini.Free;
    end;
  except
  end;
  // rebuilt after this event returns: LangBox itself goes with the old Root
  Application.QueueAsyncCall(@Rebuild, 0);
end;

procedure TMainForm.Rebuild(Data: PtrInt);
var
  S: TStringList;
  I: Integer;
begin
  S := SaveState;
  try
    DisableAutoSizing;
    try
      // the form still points at the old focused control: let go of it
      // before it is freed with Root
      ActiveControl := nil;
      Root.Free;
      Tabs := nil;
      PackScroll := nil;
      PackBody := nil;
      FinalSeg := nil;
      StackTop := 0;
      BuildAll;
      LoadState(S);
      Status.Caption := L(sReady);
    finally
      EnableAutoSizing;
    end;
  finally
    for I := 0 to S.Count - 1 do
      S.Objects[I].Free;
    S.Free;
  end;
  DarkenNative(Self);
  Application.QueueAsyncCall(@LaterLayout, 0);
  RefreshCommand;
end;

// which codecs this ytool lacks a library for: `ytool help precomp` marks
// them with a *; their boxes are disabled (MarkMissing)
procedure TMainForm.ProbeCodecs;
var
  Txt: string;
  S, W: TStringList;
  I, J: Integer;
begin
  if not FileExists(YtoolPath) then
    exit;
  // RunCommand reads while ytool writes: waiting for it to exit first
  // deadlocks once the help outgrows the pipe (4 KB on Windows)
  if not RunCommand(YtoolPath, ['help', 'precomp'], Txt, [poNoConsole]) then
    exit;
  S := TStringList.Create;
  W := TStringList.Create;
  try
    S.Text := Txt;
    W.Delimiter := ' ';
    for I := 0 to S.Count - 1 do
      if Pos('*', S[I]) > 0 then
      begin
        W.DelimitedText := S[I];
        for J := 0 to W.Count - 1 do
          if (Length(W[J]) > 1) and (W[J][Length(W[J])] = '*') then
            Missing.Add(Copy(W[J], 1, Length(W[J]) - 1));
      end;
  finally
    W.Free;
    S.Free;
  end;
end;

procedure TMainForm.MarkMissing;
var
  I: Integer;
begin
  for I := 0 to High(Codecs) do
    if Missing.IndexOf(Codecs[I].Name) >= 0 then
    begin
      Codecs[I].Box.Enabled := False;
      Codecs[I].Box.Hint := Codecs[I].Box.Hint + L(sNoLibrary);
    end;
  // ytool's help marks zpaq-std "zsp*" when it has no zpaq-std: inside the
  // full build, its library next to ytool-plugins
  if not FileExists(YtoolPath) or (Missing.IndexOf('zsp') >= 0) then
    FinalSeg.SetItemEnabled(2, False);
end;

// the text of an option field, '' when empty
function Opt(E: TEdit): string;
begin
  Result := Trim(E.Text);
end;

function TMainForm.Args(Kind: TJobKind): TStringList;
var
  I: Integer;
  M, S: string;
  W: TStringList;
begin
  Result := TStringList.Create;
  case Kind of
    jkPack:
      begin
        Result.Add('precomp');
        M := '';
        for I := 0 to High(Codecs) do
          if Codecs[I].Box.Checked and Codecs[I].Box.Enabled then
          begin
            if M <> '' then M := M + '+';
            M := M + Codecs[I].Name;
          end;
        // more codecs and plugins, by name, joined with +
        S := StringReplace(StringReplace(Opt(MoreCodecs), ' ', '+', [rfReplaceAll]),
          ',', '+', [rfReplaceAll]);
        while Pos('++', S) > 0 do
          S := StringReplace(S, '++', '+', [rfReplaceAll]);
        if S <> '' then
        begin
          if M <> '' then M := M + '+';
          M := M + S;
        end;
        if M <> '' then
          Result.Add('-m' + M);
        // repeated data
        case DedupSeg.ItemIndex of
          1: Result.Add('-dd');
          2:
            begin
              // 0.9.9j: one option, -srep:m<method>[:<params>]
              if Opt(SrepParams) <> '' then
                Result.Add('-srep:m' + IntToStr(SrepMethod.Value) + ':' + Opt(SrepParams))
              else
                Result.Add('-srep:m' + IntToStr(SrepMethod.Value));
              if Opt(SrepSeed) <> '' then Result.Add('-seed' + Opt(SrepSeed));
            end;
          3:
            begin
              if Opt(OsrepParams) <> '' then
                Result.Add('-osrep:' + Opt(OsrepParams))
              else
                Result.Add('-osrep');
            end;
        end;
        if DedupSeg.ItemIndex > 0 then
        begin
          if Opt(DedupMem) <> '' then Result.Add('-dm' + Opt(DedupMem));
          if FullScan.Checked then Result.Add('-f');
        end;
        // final compression
        case FinalSeg.ItemIndex of
          1:
            begin
              S := '-l' + IntToStr(FlLevel.Value);
              if FlX.Checked then S := S + 'x';
              if not FlDict.IsAuto then S := S + ':d' + IntToStr(FlDict.Value) + 'mb';
              if not FlOverlap.IsAuto then S := S + ':o' + IntToStr(FlOverlap.Value);
              Result.Add(S);
            end;
          2:
            if ZsMode.ItemIndex = 0 then
            begin
              S := '-zsp' + IntToStr(ZsLevel.Value);
              if not ZsBlock.IsAuto then S := S + IntToStr(ZsBlock.Value);
              Result.Add(S);
            end
            else
            begin
              // the level number does not count with :ma, the block does
              S := '-zsp';
              if not ZsBlock.IsAuto then S := S + '2' + IntToStr(ZsBlock.Value);
              S := S + ':ma:' + ZsAlgo.Text;
              if not ZsAlgoLevel.IsAuto then S := S + ':' + IntToStr(ZsAlgoLevel.Value);
              Result.Add(S);
            end;
          3:
            if Opt(ExProg) <> '' then
              Result.Add('-e' + Opt(ExProg));
        end;
        if Opt(SplitEd) <> '' then
          Result.Add('-chunk' + Opt(SplitEd));
        // advanced
        if not ThreadsAuto.Checked then
          Result.Add('-t' + IntToStr(Threads.Value));
        if Depth.Value > 0 then
          Result.Add('-d' + IntToStr(Depth.Value));
        if LowMem.ItemIndex > 0 then
          Result.Add('-lm' + IntToStr(LowMem.ItemIndex));
        if Priority.Value <> 3 then
          Result.Add('-T' + IntToStr(Priority.Value));
        if Opt(ScanBlock) <> '' then Result.Add('-c' + Opt(ScanBlock));
        if Opt(Prefetch) <> '' then Result.Add('-p' + Opt(Prefetch));
        if Opt(DecBlock) <> '' then Result.Add('-db' + Opt(DecBlock));
        if Opt(PatchDiff) <> '' then Result.Add('-df' + Opt(PatchDiff));
        if Opt(Rule) <> '' then Result.Add('-r' + Opt(Rule));
        if Opt(XDir) <> '' then Result.Add('-x' + Opt(XDir));
        if Opt(XFail) <> '' then Result.Add('-X' + Opt(XFail));
        if Opt(CfgEd) <> '' then
        begin
          // several, separated by spaces: each its own -cfg
          W := TStringList.Create;
          try
            W.Delimiter := ' ';
            W.StrictDelimiter := True;
            W.DelimitedText := Opt(CfgEd);
            for S in W do
              if Trim(S) <> '' then
                if Copy(S, 1, 4) = '-cfg' then Result.Add(S) else Result.Add('-cfg' + S);
          finally
            W.Free;
          end;
        end;
        if Optimise.Checked then Result.Add('-o');
        if PatchAll.Checked then Result.Add('-pa');
        if Verbose.Checked then Result.Add('-v');
        if Opt(Extra) <> '' then
          AddOptions(Result, Opt(Extra));
        Result.Add(PackIn.Text);
        Result.Add(PackOut.Text);
      end;
    jkUnpack:
      begin
        Result.Add('decode');
        if not UnThreadsAuto.Checked then
          Result.Add('-t' + IntToStr(UnThreads.Value));
        if UnPriority.Value <> 3 then
          Result.Add('-T' + IntToStr(UnPriority.Value));
        if Opt(UnDedupMem) <> '' then Result.Add('-dm' + Opt(UnDedupMem));
        if Opt(UnPrefetch) <> '' then Result.Add('-p' + Opt(UnPrefetch));
        if Opt(UnSrep) <> '' then Result.Add('-srep:' + Opt(UnSrep));
        if Opt(UnProg) <> '' then Result.Add('-e' + Opt(UnProg));
        if UnVerbose.Checked then Result.Add('-v');
        if Opt(UnExtra) <> '' then
          AddOptions(Result, Opt(UnExtra));
        Result.Add(UnIn.Text);
        Result.Add(UnOut.Text);
      end;
    jkTool:
      case ToolAct of
        taFind, taErase:
          begin
            if ToolAct = taFind then Result.Add('find') else Result.Add('erase');
            Result.Add(ToolRows[tfStreams].Ed.Text);
            Result.Add(ToolTarget);
            if Trim(ToolRows[tfMapOut].Ed.Text) <> '' then
              Result.Add(ToolRows[tfMapOut].Ed.Text);
          end;
        taExtract:
          begin
            Result.Add('extract');
            Result.Add(ToolRows[tfMapIn].Ed.Text);
            Result.Add(ToolTarget);
            Result.Add(ToolRows[tfOutFolder].Ed.Text);
          end;
        taReplace:
          begin
            Result.Add('replace');
            Result.Add(ToolRows[tfOld].Ed.Text);
            Result.Add(ToolRows[tfNew].Ed.Text);
            Result.Add(ToolTarget);
            if Trim(ToolRows[tfMapOut].Ed.Text) <> '' then
              Result.Add(ToolRows[tfMapOut].Ed.Text);
          end;
        taPutBack:
          begin
            // decode with a map: ytool decode map streams original
            Result.Add('decode');
            Result.Add(ToolRows[tfMapIn].Ed.Text);
            Result.Add(ToolRows[tfStreams].Ed.Text);
            Result.Add(ToolTarget);
          end;
      end;
    jkAnalyze, jkDetect:
      begin
        Result.Add('analyze');
        if (Kind = jkAnalyze) and (Trim(AnInstall.Text) <> '') then
          Result.Add('-install:' + StringReplace(Trim(AnInstall.Text), ' ', '',
            [rfReplaceAll]));
        if Kind = jkDetect then
          Result.Add(PackIn.Text)
        else
          Result.Add(AnIn.Text);
      end;
  end;
end;

procedure TMainForm.RefreshCommand;
var
  A: TStringList;
  S: string;
  I: Integer;
  K: TJobKind;
begin
  if FUpdating or (Cmd = nil) or (Tabs = nil) or (ToolSeg = nil) then
    exit;
  case PageIdx of
    0: K := jkPack;
    1: K := jkUnpack;
    2: K := jkAnalyze;
  else
    K := jkTool;
  end;
  A := Args(K);
  try
    S := 'ytool';
    for I := 0 to A.Count - 1 do
      S := S + ' ' + Quote(A[I]);
    Cmd.Text := S;
  finally
    A.Free;
  end;
  if Job = jkNone then
    case K of
      jkPack: StartBtn.Caption := L(sBtnPack);
      jkUnpack: StartBtn.Caption := L(sBtnUnpack);
      jkTool: StartBtn.Caption := L(sBtnRun);
    else
      StartBtn.Caption := L(sBtnAnalyze);
    end;
  if KeepBox <> nil then
    if Trim(ToolRows[tfFile].Ed.Text) = '' then
      KeepBox.Caption := Format(L(sKeepOriginal), ['...'])
    else
      KeepBox.Caption := Format(L(sKeepOriginal), [ExtractFileName(CopyName(ToolRows[tfFile].Ed.Text))]);
  Threads.Enabled := not ThreadsAuto.Checked;
  UnThreads.Enabled := not UnThreadsAuto.Checked;
end;

procedure TMainForm.AnyChange(Sender: TObject);
begin
  RefreshCommand;
end;

procedure TMainForm.PackInChange(Sender: TObject);
var
  S: string;
begin
  if FUpdating then
    exit;
  S := ExcludeTrailingPathDelimiter(PackIn.Text);
  if S <> '' then
    PackOut.Text := S + '.ytp';
  RefreshCommand;
end;

procedure TMainForm.UnInChange(Sender: TObject);
var
  S: string;
begin
  if FUpdating then
    exit;
  S := UnIn.Text;
  // the first of a set of parts (-chunk): x.ytp.001 -> x.ytp
  if SameText(ExtractFileExt(S), '.001') then
    S := ChangeFileExt(S, '');
  if SameText(ExtractFileExt(S), '.ytp') then
    S := ChangeFileExt(S, '')
  else if S <> '' then
    S := S + '.out';
  // never suggest a file that is there (often the very original): name.ext
  // -> "name (restored).ext"
  if (S <> '') and (FileExists(S) or DirectoryExists(S)) then
    S := ChangeFileExt(S, '') + ' (restored)' + ExtractFileExt(S);
  UnOut.Text := S;
  RefreshCommand;
end;

procedure TMainForm.BrowseClick(Sender: TObject);
var
  O: TOpenDialog;
  SD: TSaveDialog;
  Ed: TEdit;
begin
  case TYButton(Sender).Tag of
    1: Ed := PackIn;
    2: Ed := PackOut;
    3: Ed := UnIn;
    4: Ed := UnOut;
  else
    Ed := AnIn;
  end;
  if TYButton(Sender).HelpKeyword = 'save' then
  begin
    SD := TSaveDialog.Create(Self);
    try
      SD.FileName := Ed.Text;
      if Ed = PackOut then
        SD.Filter := L(sFilterYtp)
      else
        SD.Filter := L(sFilterAll);
      if SD.Execute then
        Ed.Text := SD.FileName;
    finally
      SD.Free;
    end;
  end
  else
  begin
    O := TOpenDialog.Create(Self);
    try
      if Ed = UnIn then
        O.Filter := L(sFilterYtp)
      else
        O.Filter := L(sFilterAll);
      if O.Execute then
        Ed.Text := O.FileName;
    finally
      O.Free;
    end;
  end;
end;

procedure TMainForm.BrowseFolderClick(Sender: TObject);
var
  D: TSelectDirectoryDialog;
begin
  D := TSelectDirectoryDialog.Create(Self);
  try
    // Pack's input, or Unpack's output: the folder to unpack into (ytool
    // makes it; a file .ytp goes into it under its own name)
    if D.Execute then
      if TYButton(Sender).Tag = 4 then
        UnOut.Text := D.FileName
      else if TYButton(Sender).Tag = 5 then
        AnIn.Text := D.FileName
      else
        PackIn.Text := D.FileName;
  finally
    D.Free;
  end;
end;

procedure TMainForm.FilesDropped(Sender: TObject; const FileNames: array of string);
var
  F: string;
begin
  if (Length(FileNames) = 0) or (Job <> jkNone) then
    exit;
  F := FileNames[0];
  if SameText(ExtractFileExt(F), '.ytp') then
  begin
    SetPage(1);
    UnIn.Text := F;
  end
  else if PageIdx = 2 then
    AnIn.Text := F
  else
  begin
    SetPage(0);
    PackIn.Text := F;
  end;
  RefreshCommand;
end;

procedure TMainForm.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := Cmd.Text;
end;

procedure TMainForm.DetectClick(Sender: TObject);
begin
  if Job <> jkNone then
    exit;
  if not (FileExists(PackIn.Text) or DirectoryExists(PackIn.Text)) then
  begin
    MessageDlg(L(sDetectFile), mtInformation, [mbOK], 0);
    exit;
  end;
  RunJob(jkDetect, Args(jkDetect), '', 0);
end;

procedure TMainForm.StartClick(Sender: TObject);
var
  K: TJobKind;
  A: TStringList;
  InP, OutP: string;
  InSize: Int64;
  O: TJobOut;
  Parts: Boolean;
begin
  if Job <> jkNone then
  begin
    // Cancel. A killed process may still report exit code 0 (a signal on
    // Linux), so the job remembers it was cancelled.
    if Cancelled then
      exit; // asked already: it is cleaning up
    Cancelled := True;
    CancelAt := GetTickCount64;
    AskToStop(Proc);
    Status.Caption := L(sCancelled) + '...';
    exit;
  end;
  if PageIdx = 3 then
  begin
    StartTool;
    exit;
  end;
  case PageIdx of
    0: K := jkPack;
    1: K := jkUnpack;
  else
    K := jkAnalyze;
  end;
  case K of
    jkPack: begin InP := PackIn.Text; OutP := PackOut.Text; end;
    jkUnpack: begin InP := UnIn.Text; OutP := UnOut.Text; end;
  else
    begin InP := AnIn.Text; OutP := ''; end;
  end;
  if (InP = '') or not (FileExists(InP) or DirectoryExists(InP)) then
  begin
    MessageDlg(L(sChooseFirst), mtInformation, [mbOK], 0);
    exit;
  end;
  A := Args(K);
  // without -chunk, x.001... are other files: neither written nor deleted
  Parts := (K = jkPack) and HasChunk(A);
  if K <> jkAnalyze then
  begin
    // without one, ytool works for nothing: a test run
    if (Trim(OutP) = '') or (Trim(OutP) = '-') then
    begin
      A.Free;
      MessageDlg(L(sChooseOutput), mtInformation, [mbOK], 0);
      exit;
    end;
    if not PathOk(OutP, [InP], False, Parts) then
    begin
      A.Free;
      exit;
    end;
  end;
  if (K = jkPack) and not HasWork(A) then
  begin
    A.Free;
    MessageDlg(L(sTickOne), mtInformation, [mbOK], 0);
    exit;
  end;
  if (K = jkPack) and not HasCodec(A) then
    if MessageDlg(L(sNoCodec), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    begin
      A.Free;
      exit;
    end;
  JobOuts := nil;
  JobInputs := nil;
  if K <> jkAnalyze then
  begin
    if not MayReplace(OutP, Parts) then
    begin
      A.Free;
      exit;
    end;
    try
      if (K = jkUnpack) and DirectoryExists(OutP) then
        O := JobFolder(OutP)
      else
        O := JobFile(OutP, Parts);
    except
      on E: Exception do
      begin
        A.Free;
        Status.Caption := E.Message;
        exit;
      end;
    end;
    JobOuts := [O];
    JobInputs := [InP];
    // the output is the last argument
    A[A.Count - 1] := O.Path;
  end;
  // a set of parts (-chunk) counts whole: x.ytp.001 or x.ytp with only parts
  if SameText(ExtractFileExt(InP), '.001') then
    InSize := OutputSize(ChangeFileExt(InP, ''))
  else
    InSize := PathSize(InP) + OutputSize(InP);
  RunJob(K, A, OutP, InSize);
end;

// False, after saying why, when writing OutP would harm what the job reads
// (Parts: -chunk writes it in parts)
function TMainForm.PathOk(const OutP: string; const Ins: array of string;
  SameOnly, Parts: Boolean): Boolean;
var
  I: Integer;
  C: TClash;
  Shown: string;
begin
  Result := True;
  for I := 0 to High(Ins) do
  begin
    C := OutputClash(OutP, Ins[I], Parts);
    if (C = clNone) or (SameOnly and (C <> clSame)) then
      continue;
    Shown := OutP;
    // when it is a part of it that is there
    if not OutputThere(OutP, False) then
      if C = clSame then
        Shown := Ins[I]
      else
        Shown := WhatIsThere(OutP, Parts);
    if C = clSame then
      MessageDlg(Format(L(sSameFile), [Shown]), mtWarning, [mbOK], 0)
    else
      MessageDlg(Format(L(sInsideInput), [Shown]), mtWarning, [mbOK], 0);
    exit(False);
  end;
end;

// names every file that would go
function TMainForm.MayReplace(const OutP: string; Parts: Boolean): Boolean;
var
  S: string;
  N: Integer;
begin
  S := AllThere(OutP, Parts, N);
  if N > 1 then
    S := Format(L(sExistAll), [S])
  else
    S := Format(L(sExists), [S]);
  Result := (N = 0) or (MessageDlg(S, mtConfirmation, [mbYes, mbNo], 0) = mrYes);
end;

// the Tools page: every field the action shows is needed but the map to
// write; an in-place action on "keep the original" first copies the file.
// What the window made itself (that copy, a new map) is what a cancelled or
// failed job removes, never the user's own file.
procedure TMainForm.StartTool;
var
  F: TToolField;
  Src, Dst, Map, Made: string;
  Act: TToolAct;
  Ins: TStringArray;
  A: TStringList;
  O: TJobOut;

  // what ytool writes, by the name it is to use meanwhile: argument At
  procedure AddOut(At: Integer);
  begin
    JobOuts := Concat(JobOuts, [O]);
    A[At] := O.Path;
  end;

begin
  Act := ToolAct;
  for F := Low(TToolField) to High(TToolField) do
    if ToolRows[F].Panel.Visible and (F <> tfMapOut) and (Trim(ToolRows[F].Ed.Text) = '') then
    begin
      MessageDlg(L(sChooseFirst) + ' (' + ToolRows[F].Lbl.Caption + ')', mtInformation, [mbOK], 0);
      exit;
    end;
  Src := ToolRows[tfFile].Ed.Text;
  if not FileExists(Src) then
  begin
    MessageDlg(L(sChooseFirst) + ' (' + ToolRows[tfFile].Lbl.Caption + ')', mtInformation, [mbOK], 0);
    exit;
  end;
  // what it reads besides the file
  Ins := nil;
  for F in [tfStreams, tfOld, tfNew, tfMapIn] do
    if ToolRows[F].Panel.Visible then
      Ins := Concat(Ins, [ToolRows[F].Ed.Text]);
  Dst := '';
  if ToolInPlace and KeepBox.Checked then
    Dst := ToolTarget;
  Map := '';
  if ToolRows[tfMapOut].Panel.Visible and (Trim(ToolRows[tfMapOut].Ed.Text) <> '') then
    Map := ToolRows[tfMapOut].Ed.Text;
  if ToolInPlace and (Dst = '') and not PathOk(Src, Ins, True) then
    exit;
  if (Dst <> '') and not (PathOk(Dst, Ins, False) and PathOk(Dst, [Src], False)) then
    exit;
  if (Map <> '') and not (PathOk(Map, Ins, False) and PathOk(Map, [Src, Dst], False)) then
    exit;
  if (Act = taExtract) and FileExists(ToolRows[tfOutFolder].Ed.Text) then
  begin
    // ytool would take the folder it is in
    MessageDlg(L(sChooseOutput) + ' (' + ToolRows[tfOutFolder].Lbl.Caption + ')', mtInformation, [mbOK], 0);
    exit;
  end;
  if (Map <> '') and not MayReplace(Map, False) then
    exit;
  if (Dst <> '') and not MayReplace(Dst, False) then
    exit;
  JobOuts := nil;
  JobInputs := Concat(Ins, [Src]);
  Made := Map;
  A := Args(jkTool);
  try
    if Act = taExtract then
    begin
      ForceDirectories(ToolRows[tfOutFolder].Ed.Text);
      O := JobFolder(ToolRows[tfOutFolder].Ed.Text);
      AddOut(A.Count - 1);
    end;
    if Dst <> '' then
    begin
      Status.Caption := L(sCopying);
      Application.ProcessMessages;
      O := JobCopy(Src, Dst);
      AddOut(A.Count - 1 - Ord(Map <> ''));   // the map goes after it
      Made := Dst;
    end;
    // after the copy: its place is not taken unless that one's was
    if Map <> '' then
    begin
      O := JobFile(Map, False);
      // without it, a file changed in place could not be put back
      if ToolInPlace and (Dst = '') then
        O.Map := True;
      AddOut(A.Count - 1);
    end;
  except
    on E: Exception do
    begin
      A.Free;
      DiscardOuts;
      Status.Caption := E.Message;
      exit;
    end;
  end;
  RunJob(jkTool, A, Made, 0);
end;

// '' or where the map of a file changed in place was left
function TMainForm.DiscardOuts: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(JobOuts) do
  begin
    JobDiscard(JobOuts[I]);
    if JobOuts[I].Map and FileExists(JobOuts[I].Path) then
    begin
      Result := Format(L(sMapLeft), [JobOuts[I].Path]);
      Log.Lines.Add(Result);
    end;
  end;
  JobOuts := nil;
end;

// the job ended well: what it wrote takes its place. '' or what did not
function TMainForm.CommitOuts: string;
var
  I, N: Integer;
  E: string;
begin
  Result := '';
  for I := 0 to High(JobOuts) do
    if (JobOuts[I].Final = JobOutput) and not JobWrote(JobOuts[I]) then
      JobOutput := '';
  N := JobsCommit(JobOuts, JobInputs, E);
  if E <> '' then
  begin
    Result := Format(L(sNotReplaced), [E, JobLeft(JobOuts[N])]);
    Log.Lines.Add(Result);
    // what comes after a copy is its map
    for I := N + 1 to High(JobOuts) do
      if JobWrote(JobOuts[I]) then
        Log.Lines.Add(Format(L(sMapLeft), [JobOuts[I].Path]));
  end;
  JobOuts := nil;
end;

procedure TMainForm.RunJob(Kind: TJobKind; A: TStringList; const OutPath: string; Total: Int64);
begin
  try
    Proc := TProcess.Create(nil);
    Proc.Executable := YtoolPath;
    // -bar: PROGRESS lines for programs; it goes right after the command
    if Kind in [jkPack, jkUnpack] then
      A.Insert(1, '-bar');
    Proc.Parameters.Assign(A);
    Proc.Options := [poUsePipes, poStderrToOutPut, poNoConsole];
    Job := Kind;
    JobOutput := OutPath;
    JobTotal := Total;
    StageKind := '';
    StageText := '';
    BytesSeen := False;
    Cancelled := False;
    Pending := '';
    Captured.Clear;
    Log.Clear;
    Log.Lines.Add('> ' + Cmd.Text);
    if Kind = jkAnalyze then
      AnReport.Clear;
    Bar.Position := 0;
    Bar.Marquee := Kind in [jkAnalyze, jkDetect, jkTool];
    SetRunning(True);
    Proc.Execute;
    // nothing is ever sent to it: whatever reads it gets the end, not a wait
    // for ever
    Proc.CloseInput;
    Timer.Enabled := True;
  except
    on E: Exception do
    begin
      Log.Lines.Add('ytool: ' + E.Message);
      FreeAndNil(Proc);
      Job := jkNone;
      DiscardOuts;
      SetRunning(False);
    end;
  end;
  A.Free;
end;

procedure TMainForm.SetRunning(R: Boolean);
begin
  PageHost.Enabled := not R;
  Tabs.Enabled := not R;
  CopyBtn.Enabled := not R;
  DetectBtn.Enabled := not R;
  LangBox.Enabled := not R;
  if R then
  begin
    StartBtn.Caption := L(sBtnCancel);
    case Job of
      jkPack: Status.Caption := L(sPacking);
      jkUnpack: Status.Caption := L(sUnpacking);
      jkDetect: Status.Caption := L(sTrying);
      jkTool: Status.Caption := L(sWorking);
    else
      Status.Caption := L(sAnalyzing);
    end;
  end
  else
    RefreshCommand;
end;

procedure TMainForm.HandleLine(const Line: string);
var
  T: string;
  W: TStringList;
  Done, Whole: Int64;
  Share: Double;
  I: Integer;
  Final: string;
begin
  // STAGE precomp [final] | dedup <srep|osrep> [final] | final <final> |
  // decode [final] [srep|osrep]
  if Copy(Line, 1, 6) = 'STAGE ' then
  begin
    W := TStringList.Create;
    try
      W.Delimiter := ' ';
      W.DelimitedText := Line;
      StageKind := W[1];
      Final := '';
      if StageKind = 'precomp' then
      begin
        if W.Count > 2 then
          Final := W[2];
        StageText := IfThen(Final <> '', Format(L(sStageWith), [Final]), '');
        Bar.Marquee := False;
      end
      else if StageKind = 'dedup' then
      begin
        if W.Count > 3 then
          Final := W[3];
        StageText := Format(L(sStageDedup), [IfThen(W[2] = 'osrep', 'OSREP', W[2])]) +
          IfThen(Final <> '', ' ' + Format(L(sStageWith), [Final]), '');
        // srep/OSREP's own progress is not seen: working, not a share
        Bar.Marquee := True;
        Status.Caption := StageText;
      end
      else if StageKind = 'final' then
      begin
        StageText := Format(L(sStageFinal), [W[2]]);
        Bar.Marquee := True;
        Status.Caption := StageText;
      end
      else if StageKind = 'decode' then
      begin
        StageText := '';
        for I := 2 to W.Count - 1 do
          StageText := StageText + IfThen(W[I] = 'osrep', 'OSREP', W[I]) + ' > ';
        if StageText <> '' then
          StageText := StageText + 'ytool';
      end;
      if StageKind = 'precomp' then
        Log.Lines.Add('· ' + L(sStagePrecomp) + IfThen(StageText <> '', ' ' + StageText, ''))
      else if StageText <> '' then
        Log.Lines.Add('· ' + StageText);
    finally
      W.Free;
    end;
    exit;
  end;
  // 0.9.9m: "DEDUP <per mille> <pass>": srep's/OSREP's own progress (pass 1
  // or 2 of srep; 0 for OSREP's single measure)
  if Copy(Line, 1, 6) = 'DEDUP ' then
  begin
    W := TStringList.Create;
    try
      W.Delimiter := ' ';
      W.DelimitedText := Line;
      if (W.Count >= 3) and (StageKind = 'dedup') then
      begin
        I := StrToIntDef(W[1], -1);
        if (I >= 0) and (I <= 1000) then
        begin
          Bar.Marquee := False;
          Bar.Position := I;
          Status.Caption := StageText + Format('  %d%%', [I div 10]) +
            IfThen(StrToIntDef(W[2], 0) > 0, Format(' (%s/2)', [W[2]]), '');
        end;
      end;
    finally
      W.Free;
    end;
    exit;
  end;
  // 0.9.9m: "FINAL <per mille>": zpaq-std's own progress (-zsp)
  if Copy(Line, 1, 6) = 'FINAL ' then
  begin
    I := StrToIntDef(Trim(Copy(Line, 7, MaxInt)), -1);
    if (I >= 0) and (I <= 1000) and (StageKind = 'final') then
    begin
      Bar.Marquee := False;
      Bar.Position := I;
      Status.Caption := StageText + Format('  %d%%', [I div 10]);
    end;
    exit;
  end;
  // 0.9.9ag: "BYTES <written> <of> <read> <of>", decode's; a total not known
  // is 0. What it will write when the .ytp says it, else the share read.
  if Copy(Line, 1, 6) = 'BYTES ' then
  begin
    W := TStringList.Create;
    try
      W.Delimiter := ' ';
      W.DelimitedText := Line;
      if (W.Count >= 5) and (Job = jkUnpack) then
      begin
        BytesSeen := True;
        I := 1;
        if StrToInt64Def(W[2], 0) <= 0 then
          I := 3;
        Done := StrToInt64Def(W[I], 0);
        Whole := StrToInt64Def(W[I + 1], 0);
        if Whole > 0 then
        begin
          Share := Min(1, Done / Whole);
          // 0.9.9am: with zpaq-std and OSREP nearly all is read first and then
          // written: half and half, like ytool's own bar
          if (I = 1) and (StrToInt64Def(W[4], 0) > 0) then
            Share := (Share + Min(1, StrToInt64Def(W[3], 0) /
              StrToInt64Def(W[4], 0))) / 2;
          Bar.Position := Round(1000 * Share);
          Status.Caption := Format(L(sUnpackingOf), [HumanSize(Done), HumanSize(Whole)]) +
            IfThen(StageText <> '', '  (' + StageText + ')', '');
        end;
      end;
    finally
      W.Free;
    end;
    exit;
  end;
  if Copy(Line, 1, 9) = 'PROGRESS ' then
  begin
    W := TStringList.Create;
    try
      W.Delimiter := ' ';
      W.DelimitedText := Line;
      if W.Count >= 3 then
      begin
        Done := StrToInt64Def(W[2], 0);
        // after precomp (srep/OSREP, the final compressor's end) the
        // counters stand still: the stage says what is going on
        if (Job = jkPack) and (JobTotal > 0) and (StageKind <> 'dedup') and
          (StageKind <> 'final') then
        begin
          Bar.Position := Round(1000 * Done / JobTotal);
          Status.Caption := Format(L(sPackingOf), [HumanSize(Done), HumanSize(JobTotal)]) +
            IfThen(StageText <> '', '  ' + StageText, '');
        end
        else if (Job = jkUnpack) and (Done > 0) and not BytesSeen then
        begin
          Bar.Position := Round(1000 * StrToInt64Def(W[1], 0) / Done);
          Status.Caption := Format(L(sUnpackingOf), [W[1], W[2]]) +
            IfThen(StageText <> '', '  (' + StageText + ')', '');
        end;
      end;
    finally
      W.Free;
    end;
    exit;
  end;
  if Trim(Line) = '' then
    exit;
  if Copy(Line, 1, 6) = 'ytool ' then
    exit; // the banner
  // the names the user gave, not those the job writes under
  T := JobText(JobOuts, Line);
  // decode into a folder: where the file went
  if (Job = jkUnpack) and (Copy(T, 1, 11) = 'Written to ') then
  begin
    T := Copy(T, 12, MaxInt);
    if not SamePath(T, JobOutput) then
      JobOutput := T;
    T := 'Written to ' + T;
  end;
  Captured.Add(T);
  if Job = jkAnalyze then
    AnReport.Lines.Add(T)
  else
    Log.Lines.Add(T);
end;

procedure TMainForm.TimerTick(Sender: TObject);
var
  Buf: array[0..65535] of Char;
  N, P: Integer;
  Running: Boolean;
begin
  if Proc = nil then
    exit;
  Running := Proc.Running;
  while Proc.Output.NumBytesAvailable > 0 do
  begin
    N := Proc.Output.Read(Buf, SizeOf(Buf));
    if N <= 0 then
      break;
    Pending := Pending + Copy(Buf, 0, N);
  end;
  // lines end in LF; the console's status line uses CR
  Pending := StringReplace(Pending, #13#10, #10, [rfReplaceAll]);
  Pending := StringReplace(Pending, #13, #10, [rfReplaceAll]);
  repeat
    P := Pos(#10, Pending);
    if P > 0 then
    begin
      HandleLine(Copy(Pending, 1, P - 1));
      Delete(Pending, 1, P);
    end;
  until P = 0;
  // asked to stop and still running after StopWait: killed
  if Running and Cancelled and (GetTickCount64 - CancelAt > StopWait) then
    Proc.Terminate(1);
  if not Running then
  begin
    if Pending <> '' then
      HandleLine(Pending);
    Pending := '';
    Timer.Enabled := False;
    EndJob(JobCode(Proc.ExitCode, Proc.ExitStatus));
  end;
end;

procedure TMainForm.ApplyRecommendation(const Line: string);
var
  W: TStringList;
  I, J: Integer;
  M: string;
begin
  // "Recommended: ytool precomp -mzlib -dd -l3 input output"
  W := TStringList.Create;
  try
    W.Delimiter := ' ';
    W.DelimitedText := Copy(Line, Pos('precomp', Line) + 7, MaxInt);
    FUpdating := True;
    for J := 0 to High(Codecs) do
      Codecs[J].Box.Checked := False;
    DedupSeg.ItemIndex := 0;
    FinalSeg.ItemIndex := 0;
    ScanBlock.Text := '';
    Depth.Value := 0;
    for I := 0 to W.Count - 1 do
    begin
      if Copy(W[I], 1, 2) = '-m' then
      begin
        M := '+' + Copy(W[I], 3, MaxInt) + '+';
        for J := 0 to High(Codecs) do
          Codecs[J].Box.Checked := Pos('+' + Codecs[J].Name + '+', M) > 0;
      end
      else if W[I] = '-dd' then
        DedupSeg.ItemIndex := 1
      else if W[I] = '-ddo' then
        DedupSeg.ItemIndex := 3
      else if (W[I] = '-osrep') or (Copy(W[I], 1, 7) = '-osrep:') then
      begin
        DedupSeg.ItemIndex := 3;
        OsrepParams.Text := Copy(W[I], 8, MaxInt);
      end
      else if (W[I] = '-srep') or (Copy(W[I], 1, 6) = '-srep:') then
      begin
        // -srep[:m#][:params]: the method to its box, the rest to the params
        DedupSeg.ItemIndex := 2;
        SrepMethod.Value := 3;
        M := Copy(W[I], 7, MaxInt);
        if (Length(M) >= 2) and (M[1] = 'm') and (M[2] in ['1' .. '5']) and
          ((Length(M) = 2) or (M[3] = ':')) then
        begin
          SrepMethod.Value := Ord(M[2]) - Ord('0');
          M := Copy(M, 4, MaxInt);
        end;
        SrepParams.Text := M;
      end
      else if (Length(W[I]) = 4) and (Copy(W[I], 1, 3) = '-dd') and (W[I][4] in ['1' .. '5']) then
      begin
        DedupSeg.ItemIndex := 2;
        SrepMethod.Value := Ord(W[I][4]) - Ord('0');
      end
      else if (Copy(W[I], 1, 2) = '-l') and (Length(W[I]) > 2) and (W[I][3] in ['0' .. '9']) then
      begin
        FinalSeg.ItemIndex := 1;
        FlLevel.Value := StrToIntDef(Copy(W[I], 3, 2), 5);
      end
      else if Copy(W[I], 1, 4) = '-zsp' then
      begin
        // -zsp, or -zsp<level><block> as -zsp36
        FinalSeg.ItemIndex := 2;
        ZsMode.ItemIndex := 0;
        ZsLevel.Value := 2;
        ZsBlock.Value := -1;
        if (Length(W[I]) > 4) and (W[I][5] in ['1' .. '5']) then
          ZsLevel.Value := Ord(W[I][5]) - Ord('0');
        // 0.9.9at: -zsp[<level><block>]:ma:<algorithm>[:<level>]
        J := Pos(':ma:', W[I]);
        if J > 0 then
        begin
          M := Copy(W[I], J + 4, MaxInt);
          ZsMode.ItemIndex := 1;
          for J := 0 to High(ZsAlgos) do
            if AlgoField(ZsAlgos[J], 0) = AlgoField(M, 0) then
              ZsAlgo.Value := J;
          AlgoRange(True);
          if Pos(':', M) > 0 then
            ZsAlgoLevel.Value := StrToIntDef(AlgoField(M, 1), ZsAlgoLevel.Value);
          M := Copy(W[I], 1, Pos(':', W[I]) - 1);
        end
        else
          M := W[I];
        if Length(M) > 5 then
          ZsBlock.Value := StrToIntDef(Copy(M, 6, 2), ZsBlock.Value);
      end
      else if (Copy(W[I], 1, 2) = '-c') and (Length(W[I]) > 2) and (W[I][3] in ['0' .. '9']) then
        ScanBlock.Text := Copy(W[I], 3, MaxInt)
      else if (Length(W[I]) = 3) and (Copy(W[I], 1, 2) = '-d') and (W[I][3] in ['0' .. '9']) then
        Depth.Value := Ord(W[I][3]) - Ord('0');
    end;
  finally
    FUpdating := False;
    W.Free;
  end;
  ShapeChange(nil);
end;

procedure TMainForm.EndJob(ExitCode: Integer);
var
  I: Integer;
  Rec, Err: string;
  Kind: TJobKind;
begin
  Kind := Job;
  Job := jkNone;
  FreeAndNil(Proc);
  Bar.Marquee := False;
  SetRunning(False);
  if Cancelled then
  begin
    Bar.Position := 0;
    Status.Caption := L(sCancelled);
    Log.Lines.Add(L(sCancelled));
    // no half-written output left behind
    DiscardOuts;
  end
  else if ExitCode = 0 then
  begin
    Err := CommitOuts;
    if Err <> '' then
    begin
      Bar.Position := 0;
      Status.Caption := Err;
      exit;
    end;
    Bar.Position := Bar.Max;
    case Kind of
      jkPack, jkUnpack:
        if FileExists(JobOutput) or DirectoryExists(JobOutput) or
          FileExists(PartName(JobOutput, 1)) then
        begin
          Status.Caption := Format(L(sDoneSizes), [ExtractFileName(ExcludeTrailingPathDelimiter(JobOutput)),
            HumanSize(JobTotal), HumanSize(PathSize(JobOutput) + OutputSize(JobOutput))]);
          if not FileExists(JobOutput) and not DirectoryExists(JobOutput) then
          begin
            // -chunk: the parts, not a file that is not there
            I := 1;
            while FileExists(PartName(JobOutput, I + 1)) do
              Inc(I);
            Log.Lines.Add(L(sSavedAs) + PartName(JobOutput, 1) + ' .. ' +
              ExtractFileName(PartName(JobOutput, I)));
          end
          else
            Log.Lines.Add(L(sSavedAs) + JobOutput);
        end
        else
          Status.Caption := L(sDone);
      jkDetect:
        begin
          Rec := '';
          for I := 0 to Captured.Count - 1 do
            if Copy(Trim(Captured[I]), 1, 12) = 'Recommended:' then
              Rec := Trim(Captured[I]);
          if Rec <> '' then
          begin
            ApplyRecommendation(Rec);
            Status.Caption := L(sTicked);
          end
          else
            Status.Caption := L(sNothingHelps);
        end;
      jkTool:
        begin
          Status.Caption := L(sDone);
          if (JobOutput <> '') and FileExists(JobOutput) then
            Log.Lines.Add(L(sSavedAs) + JobOutput);
        end;
    else
      Status.Caption := L(sDone);
    end;
  end
  else
  begin
    Bar.Position := 0;
    Status.Caption := Format(L(sFailed), [ExitCode]);
    // a failed job leaves no half-written output behind
    DiscardOuts;
  end;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
var
  T0: QWord;
  MapLeft: string;
begin
  CanClose := True;
  if Job <> jkNone then
  begin
    CanClose := MessageDlg(L(sStillWorking), mtConfirmation, [mbYes, mbNo], 0) = mrYes;
    if CanClose and Assigned(Proc) and Proc.Running then
    begin
      // a clean stop first (AskToStop), as the Cancel button
      Screen.Cursor := crHourGlass;
      try
        AskToStop(Proc);
        T0 := GetTickCount64;
        while Proc.Running and (GetTickCount64 - T0 < StopWait) do
          Sleep(50);
      finally
        Screen.Cursor := crDefault;
      end;
      if Proc.Running then
        Proc.Terminate(1);
      Timer.Enabled := False;
      // the log goes with the window, and only that map can undo the changes
      MapLeft := DiscardOuts;
      if MapLeft <> '' then
        MessageDlg(MapLeft, mtInformation, [mbOK], 0);
    end;
  end;
end;

end.
