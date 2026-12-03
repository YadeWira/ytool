unit GuiMain;

{ ytool-gui's window. Everything is built in code (no .lfm), laid out with
  alignment and auto-size, so it reads as text and follows the system's font.

  Three pages:
  - Pack: a file or folder in, a .ytp out. Codecs grouped by the kind of data
    they handle, a Detect button that runs `ytool analyze` and ticks what it
    recommends, two plain choices (final compression, repeated data), and an
    Advanced box for the rest.
  - Unpack: a .ytp in, the original out.
  - Analyze: the whole `ytool analyze` report for a file.
  The command line each page would run is always shown, and can be copied.

  Texts come from GuiLang (English, Spanish, Portuguese, Russian). Changing
  the language rebuilds the window's contents (Root) and puts back what was
  filled in; the choice is kept in the user's config file. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
  Spin, Graphics, Clipbrd, Process, LCLType, IniFiles, GuiLang;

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
    Btn: TButton;
    Mode: TFieldMode;
  end;

  TCodecBox = record
    Name: string;
    Box: TCheckBox;
  end;

  // what the user filled in, kept across a rebuild of the window
  TState = record
    Valid: Boolean;
    Page: Integer;
    PackIn, PackOut, Extra, UnIn, UnOut, AnIn, AnReport, Log, Status: string;
    Ticked: string;
    Level, Dedup, Threads, Depth, UnThreads: Integer;
    Adv, ThreadsAuto, UnThreadsAuto: Boolean;
    Split: string;
    ToolAct: Integer;
    ToolText: array[TToolField] of string;
    Keep: Boolean;
  end;

  { TMainForm }

  TMainForm = class(TForm)
  private
    Root: TPanel;
    Pages: TPageControl;
    LangBox: TComboBox;
    // Pack
    PackIn, PackOut: TEdit;
    Codecs: array of TCodecBox;
    LevelBox, DedupBox: TComboBox;
    AdvBox: TGroupBox;
    AdvToggle: TCheckBox;
    ThreadsAuto: TCheckBox;
    Threads, Depth: TSpinEdit;
    Extra, SplitEd: TEdit;
    // what each entry of LevelBox passes: '', -l#, -zsp#
    LevelArgList: TStringList;
    DetectBtn: TButton;
    // Unpack
    UnIn, UnOut: TEdit;
    UnThreadsAuto: TCheckBox;
    UnThreads: TSpinEdit;
    // Analyze
    AnIn: TEdit;
    AnReport: TMemo;
    // Tools
    ToolBox: TComboBox;
    ToolDesc, InPlaceLbl: TLabel;
    ToolRows: array[TToolField] of TToolRow;
    KeepBox: TCheckBox;
    // bottom
    Cmd: TEdit;
    CopyBtn, StartBtn: TButton;
    Bar: TProgressBar;
    Status: TLabel;
    Log: TMemo;
    // running job
    Proc: TProcess;
    Timer: TTimer;
    Job: TJobKind;
    JobOutput: string;
    JobTotal: Int64;
    Cancelled: Boolean;
    Pending: string;
    Captured: TStringList;
    Missing: TStringList;
    FUpdating: Boolean;
    function YtoolPath: string;
    function ConfigFile: string;
    procedure BuildAll;
    procedure BuildPack(Tab: TTabSheet);
    procedure BuildUnpack(Tab: TTabSheet);
    procedure BuildAnalyze(Tab: TTabSheet);
    procedure BuildTools(Tab: TTabSheet);
    procedure ToolActChange(Sender: TObject);
    procedure ToolBrowseClick(Sender: TObject);
    function ToolAct: TToolAct;
    function ToolTarget: string;
    function ToolInPlace: Boolean;
    procedure BuildBottom;
    procedure BuildTop;
    function SaveState: TState;
    procedure LoadState(const S: TState);
    function PathRow(AParent: TWinControl; const ACaption: string; out Ed: TEdit;
      Folder, Save: Boolean; ATag: Integer): TPanel;
    procedure BrowseClick(Sender: TObject);
    procedure BrowseFolderClick(Sender: TObject);
    procedure AnyChange(Sender: TObject);
    procedure PackInChange(Sender: TObject);
    procedure UnInChange(Sender: TObject);
    procedure AdvToggleClick(Sender: TObject);
    procedure LangChange(Sender: TObject);
    procedure Rebuild(Data: PtrInt);
    procedure DetectClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure StartTool;
    procedure TimerTick(Sender: TObject);
    procedure FilesDropped(Sender: TObject; const FileNames: array of string);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    function Args(Kind: TJobKind): TStringList;
    procedure RefreshCommand;
    procedure RunJob(Kind: TJobKind; A: TStringList; const OutPath: string; Total: Int64);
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

const
  // codec groups: what kind of data, and the codecs for it (ytool help precomp)
  GroupTitles: array[0..5] of TStr = (sGrpDeflate, sGrpJpeg, sGrpZstd, sGrpLzma, sGrpLzo, sGrpWav);
  GroupCodecs: array[0..5] of string = (
    'zlib preflate libdeflate png', 'pja brunsli', 'zstd lz4 lz4hc lz4f',
    'lzma lzip', 'lzo1x lzo1c lzo2a', 'flac wavpack');
  // a tooltip per codec, in the order of GroupCodecs
  CodecHints: array[0..17] of TStr = (sHZlib, sHPreflate, sHLibdeflate, sHPng,
    sHPja, sHBrunsli, sHZstd, sHLz4, sHLz4hc, sHLz4f, sHLzma, sHLzip,
    sHLzo1x, sHLzo1c, sHLzo2a, sHFlac, sHWavpack, sHWavpack);
  // the final compression: ytool's -l
  LevelNames: array[0..5] of TStr = (sLvOff, sLvFast, sLvNormal, sLvGood, sLvStrong, sLvMax);
  LevelArgs: array[0..5] of string = ('', '-l1', '-l3', '-l5', '-l7', '-l9');
  DedupNames: array[0..2] of TStr = (sDdOff, sDdStreams, sDdOsrep);
  DedupArgs: array[0..2] of string = ('', '-dd', '-ddo');

const
  ToolActNames: array[TToolAct] of TStr = (sActFind, sActExtract, sActErase, sActReplace, sActPutBack);
  ToolActDescs: array[TToolAct] of TStr = (sDescFind, sDescExtract, sDescErase, sDescReplace, sDescPutBack);

// "game.pak" -> "game (modified).pak": the copy an in-place tool works on
function CopyName(const F: string): string;
begin
  Result := ChangeFileExt(F, '') + ' (modified)' + ExtractFileExt(F);
end;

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

// -chunk's parts of P: P.001, P.002...
function PartName(const P: string; N: Integer): string;
begin
  Result := P + '.' + Format('%.3d', [N]);
end;

// the size of P, or of its parts when there is no P but P.001
function OutputSize(const P: string): Int64;
var
  N: Integer;
  SR: TSearchRec;
begin
  Result := 0;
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

procedure DropParts(const P: string);
var
  N: Integer;
begin
  N := 1;
  while FileExists(PartName(P, N)) do
  begin
    DeleteFile(PartName(P, N));
    Inc(N);
  end;
end;

function PathSize(const P: string): Int64;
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
  begin
    if FindFirst(IncludeTrailingPathDelimiter(P) + '*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') then
          if (SR.Attr and faDirectory) <> 0 then
            Inc(Result, PathSize(IncludeTrailingPathDelimiter(P) + SR.Name))
          else
            Inc(Result, SR.Size);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
  end;
end;

var
  StackTop: Integer = 0;

// LCL puts a new alTop control above the ones already there; an ever
// growing Top keeps them in the order they are created
procedure Stack(C: TControl);
begin
  Inc(StackTop, 1000);
  C.Top := StackTop;
end;

function MonoFont: string;
begin
  Result := {$IFDEF WINDOWS}'Consolas'{$ELSE}'Monospace'{$ENDIF};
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

function TMainForm.PathRow(AParent: TWinControl; const ACaption: string;
  out Ed: TEdit; Folder, Save: Boolean; ATag: Integer): TPanel;
var
  Lb: TLabel;
  B: TButton;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := alTop;
  Stack(Result);
  Result.BevelOuter := bvNone;
  Result.AutoSize := True;
  Result.BorderSpacing.Bottom := 6;
  Lb := TLabel.Create(Self);
  Lb.Parent := Result;
  Lb.Caption := ACaption;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.BorderSpacing.Bottom := 2;
  B := TButton.Create(Self);
  B.Parent := Result;
  B.Caption := L(sBrowse);
  B.Tag := ATag;
  B.AutoSize := True;
  B.Align := alRight;
  B.BorderSpacing.Left := 4;
  if Save then
    B.Hint := 'save'
  else
    B.Hint := 'open';
  B.ShowHint := False;
  B.OnClick := @BrowseClick;
  if Folder then
  begin
    B := TButton.Create(Self);
    B.Parent := Result;
    B.Caption := L(sFolder);
    B.Tag := ATag;
    B.AutoSize := True;
    B.Align := alRight;
    B.BorderSpacing.Left := 4;
    B.OnClick := @BrowseFolderClick;
  end;
  Ed := TEdit.Create(Self);
  Ed.Parent := Result;
  Ed.Align := alClient;
  Ed.Tag := ATag;
end;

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
  P.BorderSpacing.Around := 6;
  LangBox := TComboBox.Create(Self);
  LangBox.Parent := P;
  LangBox.Align := alRight;
  LangBox.Style := csDropDownList;
  LangBox.Width := 130;
  for G := Low(TLang) to High(TLang) do
    LangBox.Items.Add(LangNames[G]);
  LangBox.ItemIndex := Ord(Lang);
  LangBox.OnChange := @LangChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := P;
  Lb.Align := alRight;
  Lb.Layout := tlCenter;
  Lb.BorderSpacing.Right := 6;
  Lb.Caption := L(sLanguage);
end;

procedure TMainForm.BuildPack(Tab: TTabSheet);
var
  SB: TScrollBox;
  G, I, K: Integer;
  Box: TGroupBox;
  Parts: TStringList;
  Row: TPanel;
  Grid: TPanel;
  Lb: TLabel;
  N: TStr;
begin
  // the page scrolls when Advanced options do not fit
  SB := TScrollBox.Create(Self);
  SB.Parent := Tab;
  SB.Align := alClient;
  SB.BorderStyle := bsNone;
  SB.HorzScrollBar.Visible := False;
  SB.VertScrollBar.Tracking := True;
  SB.ChildSizing.LeftRightSpacing := 10;
  SB.ChildSizing.TopBottomSpacing := 8;

  PathRow(SB, L(sPackIn), PackIn, True, False, 1);
  PackIn.OnChange := @PackInChange;
  PathRow(SB, L(sSaveAs), PackOut, False, True, 2);
  PackOut.OnChange := @AnyChange;

  // codecs
  Box := TGroupBox.Create(Self);
  Box.Parent := SB;
  Box.Align := alTop;
  Stack(Box);
  Box.AutoSize := True;
  Box.Caption := L(sWhatInside);
  Box.BorderSpacing.Bottom := 6;
  Box.ChildSizing.LeftRightSpacing := 8;
  Box.ChildSizing.TopBottomSpacing := 4;

  Row := TPanel.Create(Self);
  Row.Parent := Box;
  Row.Align := alTop;
  Stack(Row);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  DetectBtn := TButton.Create(Self);
  DetectBtn.Parent := Row;
  DetectBtn.Caption := L(sDetect);
  DetectBtn.AutoSize := True;
  DetectBtn.Align := alLeft;
  DetectBtn.OnClick := @DetectClick;
  Lb := TLabel.Create(Self);
  Lb.Parent := Row;
  Lb.Align := alClient;
  Lb.Layout := tlCenter;
  Lb.BorderSpacing.Left := 8;
  Lb.WordWrap := True;
  Lb.Caption := L(sDetectHint);

  Grid := TPanel.Create(Self);
  Grid.Parent := Box;
  Grid.Align := alTop;
  Stack(Grid);
  Grid.BevelOuter := bvNone;
  Grid.AutoSize := True;
  Grid.BorderSpacing.Top := 6;
  Grid.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Grid.ChildSizing.ControlsPerLine := 2;
  Grid.ChildSizing.HorizontalSpacing := 16;
  Grid.ChildSizing.VerticalSpacing := 2;

  SetLength(Codecs, 0);
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ' ';
    for G := 0 to High(GroupTitles) do
    begin
      Lb := TLabel.Create(Self);
      Lb.Parent := Grid;
      Lb.Caption := L(GroupTitles[G]);
      Lb.Font.Style := [fsBold];
      Row := TPanel.Create(Self);
      Row.Parent := Grid;
      Row.BevelOuter := bvNone;
      Row.AutoSize := True;
      Row.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
      Row.ChildSizing.ControlsPerLine := 4;
      Row.ChildSizing.HorizontalSpacing := 10;
      Parts.DelimitedText := GroupCodecs[G];
      for I := 0 to Parts.Count - 1 do
      begin
        K := Length(Codecs);
        SetLength(Codecs, K + 1);
        Codecs[K].Name := Parts[I];
        Codecs[K].Box := TCheckBox.Create(Self);
        Codecs[K].Box.Parent := Row;
        Codecs[K].Box.Caption := Parts[I];
        Codecs[K].Box.Hint := L(CodecHints[K]);
        Codecs[K].Box.ShowHint := True;
        Codecs[K].Box.OnChange := @AnyChange;
      end;
    end;
  finally
    Parts.Free;
  end;

  // the two plain choices
  Box := TGroupBox.Create(Self);
  Box.Parent := SB;
  Box.Align := alTop;
  Stack(Box);
  Box.AutoSize := True;
  Box.Caption := L(sResult);
  Box.BorderSpacing.Bottom := 6;
  Box.ChildSizing.LeftRightSpacing := 8;
  Box.ChildSizing.TopBottomSpacing := 4;
  Box.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Box.ChildSizing.ControlsPerLine := 2;
  Box.ChildSizing.HorizontalSpacing := 8;
  Box.ChildSizing.VerticalSpacing := 4;
  Lb := TLabel.Create(Self);
  Lb.Parent := Box;
  Lb.Caption := L(sCompressResult);
  LevelBox := TComboBox.Create(Self);
  LevelBox.Parent := Box;
  LevelBox.Style := csDropDownList;
  LevelBox.Constraints.MinWidth := 460;
  // fast-lzma2's levels (built in), then zpaq-std's when ytool has it
  // (-zsp, 0.9.9g)
  LevelArgList.Clear;
  for I := 0 to High(LevelNames) do
  begin
    if I = 0 then
      LevelBox.Items.Add(L(LevelNames[I]))
    else
      LevelBox.Items.Add('fast-lzma2: ' + L(LevelNames[I]));
    LevelArgList.Add(LevelArgs[I]);
  end;
  // ytool's help marks zpaq-std "zsp*" when it has no zpaq-std: inside the
  // full build, its library next to ytool-plugins
  if FileExists(YtoolPath) and (Missing.IndexOf('zsp') < 0) then
    for I := 1 to 5 do
    begin
      LevelBox.Items.Add(Format(L(sLvZsp), [I, I]));
      LevelArgList.Add('-zsp' + IntToStr(I));
    end;
  LevelBox.ItemIndex := 2;
  LevelBox.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := Box;
  Lb.Caption := L(sRepeated);
  DedupBox := TComboBox.Create(Self);
  DedupBox.Parent := Box;
  DedupBox.Style := csDropDownList;
  DedupBox.Constraints.MinWidth := 460;
  for N in DedupNames do
    DedupBox.Items.Add(L(N));
  DedupBox.ItemIndex := 0;
  DedupBox.OnChange := @AnyChange;

  // advanced
  AdvToggle := TCheckBox.Create(Self);
  AdvToggle.Parent := SB;
  AdvToggle.Align := alTop;
  Stack(AdvToggle);
  AdvToggle.Caption := L(sAdvanced);
  AdvToggle.OnChange := @AdvToggleClick;
  AdvBox := TGroupBox.Create(Self);
  AdvBox.Parent := SB;
  AdvBox.Align := alTop;
  Stack(AdvBox);
  AdvBox.AutoSize := True;
  AdvBox.Visible := False;
  AdvBox.ChildSizing.LeftRightSpacing := 8;
  AdvBox.ChildSizing.TopBottomSpacing := 4;
  AdvBox.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  AdvBox.ChildSizing.ControlsPerLine := 3;
  AdvBox.ChildSizing.HorizontalSpacing := 8;
  AdvBox.ChildSizing.VerticalSpacing := 4;
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sThreads);
  ThreadsAuto := TCheckBox.Create(Self);
  ThreadsAuto.Parent := AdvBox;
  ThreadsAuto.Caption := L(sThreadsAuto);
  ThreadsAuto.Checked := True;
  ThreadsAuto.OnChange := @AnyChange;
  Threads := TSpinEdit.Create(Self);
  Threads.Parent := AdvBox;
  Threads.MinValue := 1;
  Threads.MaxValue := 256;
  Threads.Value := 4;
  Threads.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sDepth);
  Depth := TSpinEdit.Create(Self);
  Depth.Parent := AdvBox;
  Depth.MinValue := 0;
  Depth.MaxValue := 10;
  Depth.Value := 0;
  Depth.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sDepthHint);
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sOther);
  Extra := TEdit.Create(Self);
  Extra.Parent := AdvBox;
  Extra.Width := 220;
  Extra.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sOtherHint);
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sSplit);
  SplitEd := TEdit.Create(Self);
  SplitEd.Parent := AdvBox;
  SplitEd.Width := 220;
  SplitEd.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := AdvBox;
  Lb.Caption := L(sSplitHint);
end;

procedure TMainForm.BuildUnpack(Tab: TTabSheet);
var
  Box: TGroupBox;
begin
  Tab.ChildSizing.LeftRightSpacing := 10;
  Tab.ChildSizing.TopBottomSpacing := 8;
  PathRow(Tab, L(sUnIn), UnIn, False, False, 3);
  UnIn.OnChange := @UnInChange;
  PathRow(Tab, L(sUnOut), UnOut, False, True, 4);
  UnOut.OnChange := @AnyChange;
  Box := TGroupBox.Create(Self);
  Box.Parent := Tab;
  Box.Align := alTop;
  Stack(Box);
  Box.AutoSize := True;
  Box.Caption := L(sOptions);
  Box.ChildSizing.LeftRightSpacing := 8;
  Box.ChildSizing.TopBottomSpacing := 4;
  Box.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Box.ChildSizing.ControlsPerLine := 2;
  Box.ChildSizing.HorizontalSpacing := 8;
  UnThreadsAuto := TCheckBox.Create(Self);
  UnThreadsAuto.Parent := Box;
  UnThreadsAuto.Caption := L(sUnThreadsAuto);
  UnThreadsAuto.Checked := True;
  UnThreadsAuto.OnChange := @AnyChange;
  UnThreads := TSpinEdit.Create(Self);
  UnThreads.Parent := Box;
  UnThreads.MinValue := 1;
  UnThreads.MaxValue := 256;
  UnThreads.Value := 4;
  UnThreads.OnChange := @AnyChange;
end;

procedure TMainForm.BuildAnalyze(Tab: TTabSheet);
var
  Lb: TLabel;
begin
  Tab.ChildSizing.LeftRightSpacing := 10;
  Tab.ChildSizing.TopBottomSpacing := 8;
  PathRow(Tab, L(sAnIn), AnIn, False, False, 5);
  AnIn.OnChange := @AnyChange;
  Lb := TLabel.Create(Self);
  Lb.Parent := Tab;
  Lb.Align := alTop;
  Stack(Lb);
  Lb.WordWrap := True;
  Lb.Caption := L(sAnAbout);
  Lb.BorderSpacing.Bottom := 6;
  AnReport := TMemo.Create(Self);
  AnReport.Parent := Tab;
  AnReport.Align := alClient;
  AnReport.ReadOnly := True;
  AnReport.ScrollBars := ssAutoBoth;
  AnReport.Font.Name := MonoFont;
end;

procedure TMainForm.BuildTools(Tab: TTabSheet);
var
  P: TPanel;
  Lb: TLabel;
  A: TToolAct;
  F: TToolField;
const
  Modes: array[TToolField] of TFieldMode = (fmFolder, fmFolder, fmFolder, fmOpen, fmOpen, fmFolder, fmSave);
begin
  Tab.ChildSizing.LeftRightSpacing := 10;
  Tab.ChildSizing.TopBottomSpacing := 8;
  P := TPanel.Create(Self);
  P.Parent := Tab;
  P.Align := alTop;
  Stack(P);
  P.BevelOuter := bvNone;
  P.AutoSize := True;
  P.BorderSpacing.Bottom := 4;
  Lb := TLabel.Create(Self);
  Lb.Parent := P;
  Lb.Align := alLeft;
  Lb.Layout := tlCenter;
  Lb.BorderSpacing.Right := 8;
  Lb.Caption := L(sWhatToDo);
  ToolBox := TComboBox.Create(Self);
  ToolBox.Parent := P;
  ToolBox.Align := alClient;
  ToolBox.Style := csDropDownList;
  for A := Low(TToolAct) to High(TToolAct) do
    ToolBox.Items.Add(L(ToolActNames[A]));
  ToolBox.ItemIndex := 0;
  ToolBox.OnChange := @ToolActChange;
  ToolDesc := TLabel.Create(Self);
  ToolDesc.Parent := Tab;
  ToolDesc.Align := alTop;
  Stack(ToolDesc);
  ToolDesc.WordWrap := True;
  ToolDesc.BorderSpacing.Bottom := 8;
  // one row per field, in an order that suits every action; ToolActChange
  // shows the ones the action uses and names them
  for F := Low(TToolField) to High(TToolField) do
  begin
    P := TPanel.Create(Self);
    P.Parent := Tab;
    P.Align := alTop;
    Stack(P);
    P.BevelOuter := bvNone;
    P.AutoSize := True;
    P.BorderSpacing.Bottom := 6;
    ToolRows[F].Panel := P;
    ToolRows[F].Mode := Modes[F];
    ToolRows[F].Lbl := TLabel.Create(Self);
    ToolRows[F].Lbl.Parent := P;
    ToolRows[F].Lbl.Align := alTop;
    Stack(ToolRows[F].Lbl);
    ToolRows[F].Lbl.BorderSpacing.Bottom := 2;
    ToolRows[F].Btn := TButton.Create(Self);
    ToolRows[F].Btn.Parent := P;
    ToolRows[F].Btn.Align := alRight;
    ToolRows[F].Btn.AutoSize := True;
    ToolRows[F].Btn.BorderSpacing.Left := 4;
    ToolRows[F].Btn.Tag := Ord(F);
    if Modes[F] = fmFolder then
      ToolRows[F].Btn.Caption := L(sFolder)
    else
      ToolRows[F].Btn.Caption := L(sBrowse);
    ToolRows[F].Btn.OnClick := @ToolBrowseClick;
    ToolRows[F].Ed := TEdit.Create(Self);
    ToolRows[F].Ed.Parent := P;
    ToolRows[F].Ed.Align := alClient;
    ToolRows[F].Ed.OnChange := @AnyChange;
    if F = tfFile then
    begin
      // right under the file: work on a copy (the default)
      KeepBox := TCheckBox.Create(Self);
      KeepBox.Parent := Tab;
      KeepBox.Align := alTop;
      Stack(KeepBox);
      KeepBox.Checked := True;
      // shows or hides the warning, which moves the rows: reorder
      KeepBox.OnChange := @ToolActChange;
      InPlaceLbl := TLabel.Create(Self);
      InPlaceLbl.Parent := Tab;
      InPlaceLbl.Align := alTop;
      Stack(InPlaceLbl);
      InPlaceLbl.Font.Style := [fsBold];
      InPlaceLbl.Caption := L(sInPlace);
      InPlaceLbl.BorderSpacing.Bottom := 6;
    end;
  end;
  ToolActChange(nil);
end;

function TMainForm.ToolAct: TToolAct;
begin
  Result := TToolAct(ToolBox.ItemIndex);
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
  KeepBox.Visible := ToolInPlace;
  InPlaceLbl.Visible := ToolInPlace and not KeepBox.Checked;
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
        -1: KeepBox.Top := T;
        -2: InPlaceLbl.Top := T;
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
  F := TToolField(TButton(Sender).Tag);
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

procedure TMainForm.BuildBottom;
var
  P, Row: TPanel;
  Lb: TLabel;
begin
  P := TPanel.Create(Self);
  P.Parent := Root;
  P.Align := alBottom;
  P.BevelOuter := bvNone;
  P.AutoSize := True;
  P.ChildSizing.LeftRightSpacing := 10;
  P.ChildSizing.TopBottomSpacing := 6;

  Row := TPanel.Create(Self);
  Row.Parent := P;
  Row.Align := alTop;
  Stack(Row);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Row.BorderSpacing.Top := 6;
  Status := TLabel.Create(Self);
  Status.Parent := Row;
  Status.Align := alTop;
  Stack(Status);
  Status.Caption := L(sReady);
  Bar := TProgressBar.Create(Self);
  Bar.Parent := Row;
  Bar.Align := alTop;
  Stack(Bar);
  Bar.Max := 1000;
  Bar.BorderSpacing.Top := 2;

  Row := TPanel.Create(Self);
  Row.Parent := P;
  Row.Align := alTop;
  Stack(Row);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Row.BorderSpacing.Top := 6;
  // alRight: the one created last sits at the far right
  CopyBtn := TButton.Create(Self);
  CopyBtn.Parent := Row;
  CopyBtn.Align := alRight;
  CopyBtn.AutoSize := True;
  CopyBtn.Caption := L(sCopy);
  CopyBtn.BorderSpacing.Left := 4;
  CopyBtn.OnClick := @CopyClick;
  StartBtn := TButton.Create(Self);
  StartBtn.Parent := Row;
  StartBtn.Align := alRight;
  StartBtn.AutoSize := True;
  StartBtn.Constraints.MinWidth := 130;
  StartBtn.Default := True;
  StartBtn.BorderSpacing.Left := 6;
  StartBtn.OnClick := @StartClick;
  Lb := TLabel.Create(Self);
  Lb.Parent := Row;
  Lb.Align := alLeft;
  Lb.Layout := tlCenter;
  Lb.Caption := L(sCommand);
  Cmd := TEdit.Create(Self);
  Cmd.Parent := Row;
  Cmd.Align := alClient;
  Cmd.ReadOnly := True;
  Cmd.Font.Name := MonoFont;

  Log := TMemo.Create(Self);
  Log.Parent := P;
  Log.Align := alTop;
  Stack(Log);
  Log.Height := 130;
  Log.BorderSpacing.Top := 6;
  Log.ReadOnly := True;
  Log.ScrollBars := ssAutoVertical;
  Log.Font.Name := MonoFont;
end;

procedure TMainForm.BuildAll;
var
  T: TTabSheet;
begin
  FUpdating := True;
  Root := TPanel.Create(Self);
  Root.Parent := Self;
  Root.Align := alClient;
  Root.BevelOuter := bvNone;
  BuildTop;
  BuildBottom;
  Pages := TPageControl.Create(Self);
  Pages.Parent := Root;
  Pages.Align := alClient;
  Pages.BorderSpacing.Left := 6;
  Pages.BorderSpacing.Right := 6;
  Pages.OnChange := @AnyChange;
  T := Pages.AddTabSheet;
  T.Caption := L(sTabPack);
  BuildPack(T);
  T := Pages.AddTabSheet;
  T.Caption := L(sTabUnpack);
  BuildUnpack(T);
  T := Pages.AddTabSheet;
  T.Caption := L(sTabAnalyze);
  BuildAnalyze(T);
  T := Pages.AddTabSheet;
  T.Caption := L(sTabTools);
  BuildTools(T);
  FUpdating := False;
  MarkMissing;
end;

function TMainForm.SaveState: TState;
var
  I: Integer;
  F: TToolField;
begin
  Result.Valid := True;
  Result.Page := Pages.ActivePageIndex;
  Result.PackIn := PackIn.Text;
  Result.PackOut := PackOut.Text;
  Result.Extra := Extra.Text;
  Result.UnIn := UnIn.Text;
  Result.UnOut := UnOut.Text;
  Result.AnIn := AnIn.Text;
  Result.AnReport := AnReport.Text;
  Result.Log := Log.Text;
  Result.Status := Status.Caption;
  Result.Ticked := ' ';
  for I := 0 to High(Codecs) do
    if Codecs[I].Box.Checked then
      Result.Ticked := Result.Ticked + Codecs[I].Name + ' ';
  Result.Level := LevelBox.ItemIndex;
  Result.Dedup := DedupBox.ItemIndex;
  Result.Threads := Threads.Value;
  Result.Depth := Depth.Value;
  Result.UnThreads := UnThreads.Value;
  Result.Adv := AdvToggle.Checked;
  Result.Split := SplitEd.Text;
  Result.ThreadsAuto := ThreadsAuto.Checked;
  Result.UnThreadsAuto := UnThreadsAuto.Checked;
  Result.ToolAct := ToolBox.ItemIndex;
  for F := Low(TToolField) to High(TToolField) do
    Result.ToolText[F] := ToolRows[F].Ed.Text;
  Result.Keep := KeepBox.Checked;
end;

procedure TMainForm.LoadState(const S: TState);
var
  I: Integer;
  F: TToolField;
begin
  FUpdating := True;
  try
    Pages.ActivePageIndex := S.Page;
    PackIn.Text := S.PackIn;
    PackOut.Text := S.PackOut;
    Extra.Text := S.Extra;
    UnIn.Text := S.UnIn;
    UnOut.Text := S.UnOut;
    AnIn.Text := S.AnIn;
    AnReport.Text := S.AnReport;
    Log.Text := S.Log;
    for I := 0 to High(Codecs) do
      Codecs[I].Box.Checked := Pos(' ' + Codecs[I].Name + ' ', S.Ticked) > 0;
    LevelBox.ItemIndex := S.Level;
    DedupBox.ItemIndex := S.Dedup;
    Threads.Value := S.Threads;
    Depth.Value := S.Depth;
    UnThreads.Value := S.UnThreads;
    AdvToggle.Checked := S.Adv;
    SplitEd.Text := S.Split;
    AdvBox.Visible := S.Adv;
    ThreadsAuto.Checked := S.ThreadsAuto;
    UnThreadsAuto.Checked := S.UnThreadsAuto;
    ToolBox.ItemIndex := S.ToolAct;
    for F := Low(TToolField) to High(TToolField) do
      ToolRows[F].Ed.Text := S.ToolText[F];
    KeepBox.Checked := S.Keep;
  finally
    FUpdating := False;
  end;
  ToolActChange(nil);
end;

constructor TMainForm.Create(TheOwner: TComponent);
var
  Ini: TIniFile;
begin
  inherited CreateNew(TheOwner, 1);
  Caption := 'ytool';
  Width := 840;
  Height := 860;
  // never taller than the screen's work area
  if Height > Screen.WorkAreaHeight - 40 then
    Height := Screen.WorkAreaHeight - 40;
  Position := poScreenCenter;
  ShowHint := True;
  AllowDropFiles := True;
  OnDropFiles := @FilesDropped;
  OnCloseQuery := @FormCloseQuery;
  Captured := TStringList.Create;
  Missing := TStringList.Create;
  LevelArgList := TStringList.Create;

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
  LevelArgList.Free;
  inherited Destroy;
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
  S: TState;
begin
  S := SaveState;
  DisableAutoSizing;
  try
    // the form still points at the old Pack button and focused control:
    // let go of them before they are freed with Root
    DefaultControl := nil;
    ActiveControl := nil;
    Root.Free;
    StackTop := 0;
    BuildAll;
    LoadState(S);
    Status.Caption := L(sReady);
  finally
    EnableAutoSizing;
  end;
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
end;

function TMainForm.Args(Kind: TJobKind): TStringList;
var
  I: Integer;
  M: string;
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
        if M <> '' then
          Result.Add('-m' + M);
        if DedupArgs[DedupBox.ItemIndex] <> '' then
          Result.Add(DedupArgs[DedupBox.ItemIndex]);
        if LevelArgList[LevelBox.ItemIndex] <> '' then
          Result.Add(LevelArgList[LevelBox.ItemIndex]);
        if Trim(SplitEd.Text) <> '' then
          Result.Add('-chunk' + Trim(SplitEd.Text));
        if not ThreadsAuto.Checked then
          Result.Add('-t' + IntToStr(Threads.Value));
        if Depth.Value > 0 then
          Result.Add('-d' + IntToStr(Depth.Value));
        if Trim(Extra.Text) <> '' then
          Result.AddDelimitedText(Trim(Extra.Text), ' ', True);
        Result.Add(PackIn.Text);
        Result.Add(PackOut.Text);
      end;
    jkUnpack:
      begin
        Result.Add('decode');
        if not UnThreadsAuto.Checked then
          Result.Add('-t' + IntToStr(UnThreads.Value));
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
  if FUpdating or (Cmd = nil) or (Pages = nil) then
    exit;
  case Pages.ActivePageIndex of
    0: K := jkPack;
    1: K := jkUnpack;
    2: K := jkAnalyze;
  else
    K := jkTool;
  end;
  if (K = jkTool) and (ToolBox = nil) then
    exit;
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

procedure TMainForm.AdvToggleClick(Sender: TObject);
begin
  AdvBox.Visible := AdvToggle.Checked;
end;

procedure TMainForm.BrowseClick(Sender: TObject);
var
  O: TOpenDialog;
  SD: TSaveDialog;
  Ed: TEdit;
begin
  case TButton(Sender).Tag of
    1: Ed := PackIn;
    2: Ed := PackOut;
    3: Ed := UnIn;
    4: Ed := UnOut;
  else
    Ed := AnIn;
  end;
  if TButton(Sender).Hint = 'save' then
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
    if D.Execute then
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
    Pages.ActivePageIndex := 1;
    UnIn.Text := F;
  end
  else if Pages.ActivePageIndex = 2 then
    AnIn.Text := F
  else
  begin
    Pages.ActivePageIndex := 0;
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
  if not FileExists(PackIn.Text) then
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
  HasM: Boolean;
  I: Integer;
begin
  if Job <> jkNone then
  begin
    // Cancel. A killed process may still report exit code 0 (a signal on
    // Linux), so the job remembers it was cancelled.
    Cancelled := True;
    if Assigned(Proc) and Proc.Running then
      Proc.Terminate(1);
    exit;
  end;
  if Pages.ActivePageIndex = 3 then
  begin
    StartTool;
    exit;
  end;
  case Pages.ActivePageIndex of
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
  if K = jkPack then
  begin
    HasM := False;
    for I := 0 to High(Codecs) do
      if Codecs[I].Box.Checked and Codecs[I].Box.Enabled then
        HasM := True;
    if not HasM then
    begin
      MessageDlg(L(sTickOne), mtInformation, [mbOK], 0);
      exit;
    end;
  end;
  if (OutP <> '') and (FileExists(OutP) or DirectoryExists(OutP) or
    FileExists(PartName(OutP, 1))) then
    if MessageDlg(Format(L(sExists), [OutP]), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
      exit
    else
    begin
      if FileExists(OutP) then
        DeleteFile(OutP);
      DropParts(OutP);
    end;
  A := Args(K);
  // a set of parts (-chunk) counts whole: x.ytp.001 or x.ytp with only parts
  if SameText(ExtractFileExt(InP), '.001') then
    InSize := OutputSize(ChangeFileExt(InP, ''))
  else
    InSize := PathSize(InP) + OutputSize(InP);
  RunJob(K, A, OutP, InSize);
end;

// the Tools page: every field the action shows is needed but the map to
// write; an in-place action on "keep the original" first copies the file.
// What the window made itself (that copy, a new map) is what a cancelled or
// failed job removes, never the user's own file.
procedure TMainForm.StartTool;
var
  F: TToolField;
  Src, Dst, Made: string;
  A: TToolAct;
  InS, OutS: TFileStream;
begin
  A := ToolAct;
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
  Made := '';
  if ToolRows[tfMapOut].Panel.Visible and (Trim(ToolRows[tfMapOut].Ed.Text) <> '') then
  begin
    Dst := ToolRows[tfMapOut].Ed.Text;
    if FileExists(Dst) then
      if MessageDlg(Format(L(sExists), [Dst]), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
        exit
      else
        DeleteFile(Dst);
    Made := Dst;
  end;
  if A = taExtract then
    ForceDirectories(ToolRows[tfOutFolder].Ed.Text);
  if ToolInPlace and KeepBox.Checked then
  begin
    Dst := ToolTarget;
    if FileExists(Dst) then
      if MessageDlg(Format(L(sExists), [Dst]), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
        exit;
    Status.Caption := L(sCopying);
    Application.ProcessMessages;
    try
      InS := TFileStream.Create(Src, fmOpenRead or fmShareDenyWrite);
      try
        OutS := TFileStream.Create(Dst, fmCreate);
        try
          OutS.CopyFrom(InS, 0);
        finally
          OutS.Free;
        end;
      finally
        InS.Free;
      end;
    except
      on E: Exception do
      begin
        Status.Caption := E.Message;
        exit;
      end;
    end;
    // the copy is the window's: removed if the job does not finish
    Made := Dst;
  end;
  RunJob(jkTool, Args(jkTool), Made, 0);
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
    Cancelled := False;
    Pending := '';
    Captured.Clear;
    Log.Clear;
    Log.Lines.Add('> ' + Cmd.Text);
    if Kind = jkAnalyze then
      AnReport.Clear;
    Bar.Position := 0;
    Bar.Style := pbstNormal;
    if Kind in [jkAnalyze, jkDetect, jkTool] then
      Bar.Style := pbstMarquee;
    SetRunning(True);
    Proc.Execute;
    Timer.Enabled := True;
  except
    on E: Exception do
    begin
      Log.Lines.Add('ytool: ' + E.Message);
      FreeAndNil(Proc);
      Job := jkNone;
      SetRunning(False);
    end;
  end;
  A.Free;
end;

procedure TMainForm.SetRunning(R: Boolean);
begin
  Pages.Enabled := not R;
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
  W: TStringList;
  Done: Int64;
begin
  if Copy(Line, 1, 9) = 'PROGRESS ' then
  begin
    W := TStringList.Create;
    try
      W.Delimiter := ' ';
      W.DelimitedText := Line;
      if W.Count >= 3 then
      begin
        Done := StrToInt64Def(W[2], 0);
        if (Job = jkPack) and (JobTotal > 0) then
        begin
          Bar.Position := Round(1000 * Done / JobTotal);
          Status.Caption := Format(L(sPackingOf), [HumanSize(Done), HumanSize(JobTotal)]);
        end
        else if (Job = jkUnpack) and (Done > 0) then
        begin
          Bar.Position := Round(1000 * StrToInt64Def(W[1], 0) / Done);
          Status.Caption := Format(L(sUnpackingOf), [W[1], W[2]]);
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
  Captured.Add(Line);
  if Job = jkAnalyze then
    AnReport.Lines.Add(Line)
  else
    Log.Lines.Add(Line);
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
  if not Running then
  begin
    if Pending <> '' then
      HandleLine(Pending);
    Pending := '';
    Timer.Enabled := False;
    EndJob(Proc.ExitCode);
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
    DedupBox.ItemIndex := 0;
    LevelBox.ItemIndex := 0;
    for I := 0 to W.Count - 1 do
    begin
      if Copy(W[I], 1, 2) = '-m' then
      begin
        M := '+' + Copy(W[I], 3, MaxInt) + '+';
        for J := 0 to High(Codecs) do
          Codecs[J].Box.Checked := Pos('+' + Codecs[J].Name + '+', M) > 0;
      end
      else if W[I] = '-dd' then
        DedupBox.ItemIndex := 1
      else if W[I] = '-ddo' then
        DedupBox.ItemIndex := 2
      else if Copy(W[I], 1, 2) = '-l' then
        for J := 1 to High(LevelArgs) do
          if LevelArgs[J] = W[I] then
            LevelBox.ItemIndex := J;
    end;
    if (LevelBox.ItemIndex = 0) and (Pos(' -l', Line) > 0) then
      LevelBox.ItemIndex := 2;
  finally
    FUpdating := False;
    W.Free;
  end;
  RefreshCommand;
end;

procedure TMainForm.EndJob(ExitCode: Integer);
var
  I: Integer;
  Rec: string;
  Kind: TJobKind;
begin
  Kind := Job;
  Job := jkNone;
  FreeAndNil(Proc);
  Bar.Style := pbstNormal;
  SetRunning(False);
  if Cancelled then
  begin
    Bar.Position := 0;
    Status.Caption := L(sCancelled);
    Log.Lines.Add(L(sCancelled));
    // no half-written output left behind
    if (Kind in [jkPack, jkUnpack, jkTool]) and (JobOutput <> '') and FileExists(JobOutput) then
      DeleteFile(JobOutput);
    if Kind = jkPack then
      DropParts(JobOutput);
  end
  else if ExitCode = 0 then
  begin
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
    if (Kind in [jkPack, jkUnpack, jkTool]) and (JobOutput <> '') and FileExists(JobOutput) then
      DeleteFile(JobOutput);
    if Kind = jkPack then
      DropParts(JobOutput);
  end;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
  if Job <> jkNone then
  begin
    CanClose := MessageDlg(L(sStillWorking), mtConfirmation, [mbYes, mbNo], 0) = mrYes;
    if CanClose and Assigned(Proc) and Proc.Running then
    begin
      Proc.Terminate(1);
      if FileExists(JobOutput) then
        DeleteFile(JobOutput);
    end;
  end;
end;

end.
