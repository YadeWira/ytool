unit GuiTheme;

{ ytool-gui's look: a black theme with a coral red accent, in Ubuntu Mono.

  Windows (win32 widgets) and GTK2 do not let a program paint their buttons,
  check boxes, tabs or progress bars, so those are drawn here (TYButton,
  TYCheck, TYSeg, TYNum, TYBar). Text fields, memos and drop-down lists stay
  native and are darkened per platform: on GTK2 with a gtkrc style, on
  Windows 10 and later with its dark control themes (and a dark title bar).
  On Windows 7 those stay light; everything else is the same.

  The font goes inside the program (gui/fonts, the Ubuntu Font Licence 1.0
  allows it): loaded for this process only, nothing is installed. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, DirUtils, Controls, Graphics, ExtCtrls, Forms, StdCtrls, LCLType, LCLIntf, Types;

const
  // colours are $BBGGRR
  cBg = $1E1E1E;          // window
  cPanel = $262525;       // sections
  cField = $363232;       // text fields, unticked boxes
  cHover = $3A3737;
  cBorder = $474444;
  cText = $E6E6E6;
  cDim = $9A9A9A;
  cOff = $666666;         // disabled
  cAccent = $616FFF;      // coral red, #FF6F61
  cAccentHi = $7E8AFF;
  cAccentLo = $4A55C8;
  cOnAccent = $1A1A1A;    // text on coral

  UiFontName = 'Ubuntu Mono';
  UiFontSize = 11;

type
  { a button; Accent fills it with coral (the main action) }
  TYButton = class(TCustomControl)
  private
    FHover, FDown, FAccent: Boolean;
    procedure SetAccent(V: Boolean);
  protected
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
      WithThemeSpace: Boolean); override;
    procedure TextChanged; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Accent: Boolean read FAccent write SetAccent;
  published
    property Caption;
    property OnClick;
  end;

  { a check box }
  TYCheck = class(TCustomControl)
  private
    FChecked, FHover: Boolean;
    FOnChange: TNotifyEvent;
    procedure SetChecked(V: Boolean);
  protected
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure Click; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
      WithThemeSpace: Boolean); override;
    procedure TextChanged; override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Checked: Boolean read FChecked write SetChecked;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  published
    property Caption;
  end;

  { one choice out of a few, side by side: pills, or tabs (a coral line
    under the chosen one) }
  TYSeg = class(TCustomControl)
  private
    FItems: TStringList;
    FIndex, FHot: Integer;
    FTabs, FVertical: Boolean;
    FOnChange: TNotifyEvent;
    FDisabled: set of 0..31;
    function ItemHeight: Integer;
    procedure SetIndex(V: Integer);
    procedure ItemsChanged(Sender: TObject);
    function ItemAt(X: Integer): Integer;
    function ItemRect(I: Integer): TRect;
    function ItemWidth(I: Integer): Integer;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
      WithThemeSpace: Boolean); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetItemEnabled(I: Integer; V: Boolean);
    function ItemEnabled(I: Integer): Boolean;
    property Items: TStringList read FItems;
    property ItemIndex: Integer read FIndex write SetIndex;
    property Tabs: Boolean read FTabs write FTabs;
    // one under the other, as a list
    property Vertical: Boolean read FVertical write FVertical;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  { a number: [-] value [+], or one of a list of names (SetNames: a click
    on the name opens them all). The mouse wheel, the arrow keys and typed
    digits change it too. Steps, when set, are the only values it takes
    (1, 2, 4... mb); AutoText is shown for Min (meaning "ytool decides") }
  TYNum = class(TCustomControl)
  private
    FValue, FMin, FMax: Integer;
    FSteps: array of Integer;
    FAutoText, FSuffix, FTyped: string;
    FTypedAt: QWord;
    FHot, FPress: Integer;   // -1 minus, 1 plus, 0 none
    FRepeat: TTimer;
    FOnChange: TNotifyEvent;
    FNames: TStringList;
    procedure SetValue(V: Integer);
    procedure Step(D: Integer);
    procedure ShowList;
    procedure RepeatTick(Sender: TObject);
    function PartAt(X: Integer): Integer;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure UTF8KeyPress(var UTF8Key: TUTF8Char); override;
    procedure CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
      WithThemeSpace: Boolean); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetRange(AMin, AMax: Integer);
    procedure SetSteps(const A: array of Integer);
    function IsAuto: Boolean;
    // a choice among names instead of a number: Value is the index
    procedure SetNames(const A: array of string);
    function Text: string;
    property Value: Integer read FValue write SetValue;
    property MinValue: Integer read FMin;
    property MaxValue: Integer read FMax;
    property AutoText: string read FAutoText write FAutoText;
    property Suffix: string read FSuffix write FSuffix;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  { a text field: a native edit, without its frame, inside a box drawn like
    the other controls (same height, border and corners on every platform) }
  TYField = class(TCustomControl)
  private
    FEdit: TEdit;
    procedure EdFocus(Sender: TObject);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
      WithThemeSpace: Boolean); override;
  public
    constructor Create(AOwner: TComponent); override;
    property Edit: TEdit read FEdit;
  end;

  { a progress bar; Marquee for work of unknown length }
  TYBar = class(TCustomControl)
  private
    FPos, FMax, FPhase: Integer;
    FMarquee: Boolean;
    FTimer: TTimer;
    procedure SetPos(V: Integer);
    procedure SetMarquee(V: Boolean);
    procedure Tick(Sender: TObject);
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Position: Integer read FPos write SetPos;
    property Max: Integer read FMax write FMax;
    property Marquee: Boolean read FMarquee write SetMarquee;
  end;

// the one height of every control in a row: fields, buttons, numbers,
// choices and check boxes
function CtlH: Integer;
// the narrowest a button gets (Browse..., Folder..., Copy line up)
function BtnW: Integer;

// the text field look: dark field, light text (native controls)
procedure StyleField(C: TControl);
// after the window's handles exist: the native parts' dark mode (Windows)
procedure DarkenNative(Form: TCustomForm);
// before any control is made: the GTK2 style, and the font for this process
procedure ThemeStart;

implementation

uses
  {$IFDEF WINDOWS}Windows,{$ENDIF}
  {$IFDEF LCLGTK2}gtk2, glib2,{$ENDIF}
  {$IFDEF UNIX}dynlibs,{$ENDIF}
  Math;

{$R ytool-gui-fonts.res}

// --- helpers ---------------------------------------------------------------

var
  Measure: Graphics.TBitmap = nil;

function TextSize(F: TFont; const S: string): TSize;
begin
  if Measure = nil then
  begin
    Measure := Graphics.TBitmap.Create;
    Measure.SetSize(1, 1);
  end;
  Measure.Canvas.Font.Assign(F);
  Result := Measure.Canvas.TextExtent(S);
  if Result.cy = 0 then
    Result.cy := Abs(F.Height);
  if Result.cy = 0 then
    Result.cy := 15;
end;

var
  FCtlH: Integer = 0;
  FBtnW: Integer = 0;

procedure Metrics;
var
  F: TFont;
begin
  F := TFont.Create;
  try
    F.Name := UiFontName;
    F.Size := UiFontSize;
    FCtlH := TextSize(F, 'Ay').cy + 10;
    FBtnW := TextSize(F, 'M').cx * 12 + 24;
  finally
    F.Free;
  end;
end;

function CtlH: Integer;
begin
  if FCtlH = 0 then
    Metrics;
  Result := FCtlH;
end;

function BtnW: Integer;
begin
  if FBtnW = 0 then
    Metrics;
  Result := FBtnW;
end;

procedure RoundBox(C: TCanvas; const R: TRect; Fill, Line: TColor; Rad: Integer);
begin
  C.Brush.Style := bsSolid;
  C.Brush.Color := Fill;
  C.Pen.Color := Line;
  C.Pen.Width := 1;
  C.RoundRect(R.Left, R.Top, R.Right, R.Bottom, Rad, Rad);
end;

procedure CenterText(C: TCanvas; const R: TRect; const S: string);
var
  Sz: TSize;
begin
  Sz := C.TextExtent(S);
  C.Brush.Style := bsClear;
  C.TextOut(R.Left + (R.Right - R.Left - Sz.cx) div 2, R.Top + (R.Bottom - R.Top - Sz.cy) div 2, S);
end;

procedure FocusLine(C: TCanvas; const R: TRect);
begin
  C.Brush.Style := bsClear;
  C.Pen.Color := cAccentHi;
  C.Pen.Style := psDot;
  C.Rectangle(R.Left + 2, R.Top + 2, R.Right - 2, R.Bottom - 2);
  C.Pen.Style := psSolid;
end;

// --- TYButton --------------------------------------------------------------

constructor TYButton.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csSetCaption, csClickEvents] - [csAcceptsControls];
  TabStop := True;
  AutoSize := True;
  Cursor := crHandPoint;
  ParentColor := True;
end;

procedure TYButton.SetAccent(V: Boolean);
begin
  FAccent := V;
  Invalidate;
end;

procedure TYButton.CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
  WithThemeSpace: Boolean);
var
  Sz: TSize;
begin
  Sz := TextSize(Font, Caption);
  PreferredWidth := Max(Sz.cx + 32, BtnW);
  PreferredHeight := CtlH;
end;

procedure TYButton.TextChanged;
begin
  inherited TextChanged;
  InvalidatePreferredSize;
  AdjustSize;
  Invalidate;
end;

procedure TYButton.Paint;
var
  Fill, Line, Txt: TColor;
  R: TRect;
begin
  R := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(R);
  if FAccent then
  begin
    Fill := cAccent; Line := cAccent; Txt := cOnAccent;
    if FHover then Fill := cAccentHi;
    if FDown then Fill := cAccentLo;
    if not Enabled then begin Fill := cField; Line := cBorder; Txt := cOff; end;
  end
  else
  begin
    Fill := cField; Line := cBorder; Txt := cText;
    if FHover then begin Fill := cHover; Line := cAccent; end;
    if FDown then Fill := cBorder;
    if not Enabled then begin Fill := cPanel; Txt := cOff; end;
  end;
  RoundBox(Canvas, R, Fill, Line, 8);
  Canvas.Font.Assign(Font);
  Canvas.Font.Color := Txt;
  if FAccent then
    Canvas.Font.Style := [fsBold];
  CenterText(Canvas, R, Caption);
  if Focused then
    FocusLine(Canvas, R);
end;

procedure TYButton.MouseEnter;
begin
  inherited MouseEnter;
  FHover := True;
  Invalidate;
end;

procedure TYButton.MouseLeave;
begin
  inherited MouseLeave;
  FHover := False;
  FDown := False;
  Invalidate;
end;

procedure TYButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button = mbLeft then
  begin
    FDown := True;
    Invalidate;
  end;
end;

procedure TYButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FDown := False;
  Invalidate;
  inherited MouseUp(Button, Shift, X, Y);
end;

procedure TYButton.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Key in [VK_RETURN, VK_SPACE] then
  begin
    Key := 0;
    Click;
  end;
end;

procedure TYButton.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TYButton.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

// --- TYCheck ---------------------------------------------------------------

const
  BoxSize = 15;

constructor TYCheck.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csSetCaption, csClickEvents] - [csAcceptsControls];
  TabStop := True;
  AutoSize := True;
  Cursor := crHandPoint;
  ParentColor := True;
end;

procedure TYCheck.SetChecked(V: Boolean);
begin
  if V = FChecked then
    exit;
  FChecked := V;
  Invalidate;
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TYCheck.CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
  WithThemeSpace: Boolean);
var
  Sz: TSize;
begin
  Sz := TextSize(Font, Caption);
  if Caption = '' then
    PreferredWidth := BoxSize + 4
  else
    PreferredWidth := BoxSize + 8 + Sz.cx + 2;
  PreferredHeight := CtlH;
end;

procedure TYCheck.TextChanged;
begin
  inherited TextChanged;
  InvalidatePreferredSize;
  AdjustSize;
  Invalidate;
end;

procedure TYCheck.Paint;
var
  R, B: TRect;
  Fill, Line: TColor;
  Sz: TSize;
begin
  R := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(R);
  B := Types.Rect(1, (R.Bottom - BoxSize) div 2, 1 + BoxSize, (R.Bottom - BoxSize) div 2 + BoxSize);
  if FChecked then
  begin
    Fill := cAccent; Line := cAccent;
    if FHover then Fill := cAccentHi;
  end
  else
  begin
    Fill := cField; Line := cBorder;
    if FHover then Line := cAccent;
  end;
  if not Enabled then
  begin
    Fill := cPanel; Line := cBorder;
  end;
  RoundBox(Canvas, B, Fill, Line, 5);
  if FChecked then
  begin
    // the tick
    if Enabled then Canvas.Pen.Color := cOnAccent else Canvas.Pen.Color := cOff;
    Canvas.Pen.Width := 2;
    Canvas.MoveTo(B.Left + 3, B.Top + 7);
    Canvas.LineTo(B.Left + 6, B.Top + 10);
    Canvas.LineTo(B.Left + 11, B.Top + 4);
    Canvas.Pen.Width := 1;
  end;
  Canvas.Font.Assign(Font);
  if Enabled then Canvas.Font.Color := cText else Canvas.Font.Color := cOff;
  Canvas.Brush.Style := bsClear;
  Sz := Canvas.TextExtent(Caption);
  Canvas.TextOut(B.Right + 7, (R.Bottom - Sz.cy) div 2, Caption);
  if Focused then
    FocusLine(Canvas, R);
end;

procedure TYCheck.MouseEnter;
begin
  inherited MouseEnter;
  FHover := True;
  Invalidate;
end;

procedure TYCheck.MouseLeave;
begin
  inherited MouseLeave;
  FHover := False;
  Invalidate;
end;

procedure TYCheck.Click;
begin
  if Enabled then
    Checked := not Checked;
  inherited Click;
end;

procedure TYCheck.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Key = VK_SPACE then
  begin
    Key := 0;
    Click;
  end;
end;

procedure TYCheck.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TYCheck.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

// --- TYSeg -----------------------------------------------------------------

constructor TYSeg.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle - [csAcceptsControls];
  FItems := TStringList.Create;
  FItems.OnChange := @ItemsChanged;
  FIndex := 0;
  FHot := -1;
  TabStop := True;
  AutoSize := True;
  Cursor := crHandPoint;
  ParentColor := True;
end;

destructor TYSeg.Destroy;
begin
  FItems.Free;
  inherited Destroy;
end;

procedure TYSeg.ItemsChanged(Sender: TObject);
begin
  InvalidatePreferredSize;
  AdjustSize;
  Invalidate;
end;

procedure TYSeg.SetItemEnabled(I: Integer; V: Boolean);
begin
  if (I < 0) or (I > 31) then
    exit;
  if V then Exclude(FDisabled, I) else Include(FDisabled, I);
  Invalidate;
end;

function TYSeg.ItemEnabled(I: Integer): Boolean;
begin
  Result := not ((I >= 0) and (I <= 31) and (I in FDisabled));
end;

procedure TYSeg.SetIndex(V: Integer);
begin
  if (V < 0) or (V >= FItems.Count) then
    V := 0;
  if V = FIndex then
    exit;
  FIndex := V;
  Invalidate;
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

function TYSeg.ItemWidth(I: Integer): Integer;
begin
  if FTabs then
    Result := TextSize(Font, FItems[I]).cx + 36
  else
    Result := TextSize(Font, FItems[I]).cx + 22;
end;

function TYSeg.ItemHeight: Integer;
begin
  Result := CtlH;
end;

function TYSeg.ItemRect(I: Integer): TRect;
var
  J, X, All, Extra: Integer;
begin
  if FVertical then
    exit(Types.Rect(0, I * ItemHeight, ClientWidth, (I + 1) * ItemHeight));
  // wider than the items need (a row that fills its column): the room left
  // is shared out, the last one up to the edge
  All := 0;
  for J := 0 to FItems.Count - 1 do
    Inc(All, ItemWidth(J));
  // narrower than they need: each gives up the same share
  Extra := 0;
  if not FTabs and (ClientWidth > 0) and (ClientWidth <> All) and (FItems.Count > 0) then
    Extra := (ClientWidth - All) div FItems.Count;
  X := 0;
  for J := 0 to I - 1 do
    Inc(X, ItemWidth(J) + Extra);
  Result := Types.Rect(X, 0, X + ItemWidth(I) + Extra, ClientHeight);
  if (Extra <> 0) and (I = FItems.Count - 1) then
    Result.Right := ClientWidth;
end;

function TYSeg.ItemAt(X: Integer): Integer;
var
  I: Integer;
  R: TRect;
begin
  Result := -1;
  if FVertical then
  begin
    I := ScreenToClient(Mouse.CursorPos).Y div ItemHeight;
    if (I >= 0) and (I < FItems.Count) then
      Result := I;
    exit;
  end;
  for I := 0 to FItems.Count - 1 do
  begin
    R := ItemRect(I);
    if (X >= R.Left) and (X < R.Right) then
      exit(I);
  end;
end;

procedure TYSeg.CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
  WithThemeSpace: Boolean);
var
  I: Integer;
begin
  PreferredWidth := 0;
  if FVertical then
  begin
    for I := 0 to FItems.Count - 1 do
      PreferredWidth := Max(PreferredWidth, ItemWidth(I));
    PreferredHeight := FItems.Count * ItemHeight;
    exit;
  end;
  for I := 0 to FItems.Count - 1 do
    Inc(PreferredWidth, ItemWidth(I));
  if PreferredWidth = 0 then
    PreferredWidth := 20;
  PreferredHeight := CtlH;
  if FTabs then
    Inc(PreferredHeight, 6);
end;

procedure TYSeg.Paint;
var
  I: Integer;
  R, All: TRect;
  Fill: TColor;
begin
  All := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(All);
  Canvas.Font.Assign(Font);
  if not FTabs and not FVertical and (FItems.Count > 0) then
  begin
    R := All;
    R.Right := ItemRect(FItems.Count - 1).Right;
    RoundBox(Canvas, R, cField, cBorder, 8);
  end;
  for I := 0 to FItems.Count - 1 do
  begin
    R := ItemRect(I);
    if FTabs then
    begin
      if I = FIndex then
        Canvas.Font.Color := cText
      else if (I = FHot) and ItemEnabled(I) then
        Canvas.Font.Color := cAccentHi
      else
        Canvas.Font.Color := cDim;
      if I = FIndex then
        Canvas.Font.Style := [fsBold]
      else
        Canvas.Font.Style := [];
      CenterText(Canvas, Types.Rect(R.Left, R.Top, R.Right, R.Bottom - 3), FItems[I]);
      if I = FIndex then
      begin
        Canvas.Brush.Style := bsSolid;
        Canvas.Brush.Color := cAccent;
        Canvas.FillRect(Types.Rect(R.Left + 6, R.Bottom - 3, R.Right - 6, R.Bottom));
      end;
    end
    else
    begin
      if I = FIndex then
      begin
        Fill := cAccent;
        if not Enabled then Fill := cBorder;
        RoundBox(Canvas, Types.Rect(R.Left + 2, R.Top + 2, R.Right - 2, R.Bottom - 2), Fill, Fill, 6);
        Canvas.Font.Color := cOnAccent;
        Canvas.Font.Style := [fsBold];
      end
      else
      begin
        if (I = FHot) and ItemEnabled(I) and Enabled then
          RoundBox(Canvas, Types.Rect(R.Left + 2, R.Top + 2, R.Right - 2, R.Bottom - 2), cHover, cHover, 6);
        if ItemEnabled(I) and Enabled then Canvas.Font.Color := cText else Canvas.Font.Color := cOff;
        Canvas.Font.Style := [];
      end;
      if FVertical then
      begin
        Canvas.Brush.Style := bsClear;
        Canvas.TextOut(R.Left + 12, R.Top + (R.Bottom - R.Top - Canvas.TextHeight('Ay')) div 2, FItems[I]);
      end
      else
        CenterText(Canvas, R, FItems[I]);
    end;
  end;
  if Focused and not FTabs then
    FocusLine(Canvas, ItemRect(FIndex));
end;

procedure TYSeg.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  H: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  H := ItemAt(X);
  if H <> FHot then
  begin
    FHot := H;
    Invalidate;
  end;
end;

procedure TYSeg.MouseLeave;
begin
  inherited MouseLeave;
  FHot := -1;
  Invalidate;
end;

procedure TYSeg.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or not Enabled then
    exit;
  I := ItemAt(X);
  if (I >= 0) and ItemEnabled(I) then
    ItemIndex := I;
end;

procedure TYSeg.KeyDown(var Key: Word; Shift: TShiftState);
var
  I: Integer;
begin
  inherited KeyDown(Key, Shift);
  if Key in [VK_LEFT, VK_UP] then
  begin
    I := FIndex - 1;
    while (I >= 0) and not ItemEnabled(I) do Dec(I);
    if I >= 0 then ItemIndex := I;
    Key := 0;
  end
  else if Key in [VK_RIGHT, VK_DOWN] then
  begin
    I := FIndex + 1;
    while (I < FItems.Count) and not ItemEnabled(I) do Inc(I);
    if I < FItems.Count then ItemIndex := I;
    Key := 0;
  end;
end;

procedure TYSeg.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TYSeg.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

// --- TYNum -----------------------------------------------------------------

const
  NumBtn = 24;

constructor TYNum.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle - [csAcceptsControls];
  FMin := 0;
  FMax := 100;
  TabStop := True;
  AutoSize := True;
  ParentColor := True;
  FRepeat := TTimer.Create(Self);
  FRepeat.Enabled := False;
  FRepeat.OnTimer := @RepeatTick;
end;

procedure TYNum.SetRange(AMin, AMax: Integer);
begin
  FMin := AMin;
  FMax := AMax;
  SetLength(FSteps, 0);
  FValue := EnsureRange(FValue, FMin, FMax);
  InvalidatePreferredSize;
  AdjustSize;
  Invalidate;
end;

procedure TYNum.SetSteps(const A: array of Integer);
var
  I: Integer;
begin
  SetLength(FSteps, Length(A));
  for I := 0 to High(A) do
    FSteps[I] := A[I];
  FMin := A[0];
  FMax := A[High(A)];
  FValue := FMin;
  InvalidatePreferredSize;
  AdjustSize;
  Invalidate;
end;

procedure TYNum.SetNames(const A: array of string);
var
  N: string;
begin
  if FNames = nil then
    FNames := TStringList.Create;
  FNames.Clear;
  for N in A do
    FNames.Add(N);
  SetRange(0, FNames.Count - 1);
end;

function TYNum.Text: string;
begin
  if (FNames <> nil) and (FValue >= 0) and (FValue < FNames.Count) then
    Result := FNames[FValue]
  else
    Result := IntToStr(FValue);
end;

{ the list of names: a small borderless window, drawn in the theme, with
  the names in columns; a click picks one, Escape or a click elsewhere
  closes it }
type
  TNamePop = class(TForm)
  public
    Num: TYNum;
    Names: TStringList;
    Hot, Rows, ColW, RowH: Integer;
    Done: Boolean;
    constructor CreatePop(ANum: TYNum; ANames: TStringList);
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Deact(Sender: TObject);
    function At(X, Y: Integer): Integer;
  end;

constructor TNamePop.CreatePop(ANum: TYNum; ANames: TStringList);
var
  I, Cols: Integer;
begin
  inherited CreateNew(nil, 1);
  Num := ANum;
  Names := ANames;
  BorderStyle := bsNone;
  FormStyle := fsStayOnTop;
  ShowInTaskBar := stNever;
  KeyPreview := True;
  Color := cField;
  Font.Assign(ANum.Font);
  Hot := ANum.Value;
  RowH := TextSize(Font, 'Ay').cy + 8;
  ColW := 0;
  for I := 0 to Names.Count - 1 do
    ColW := Max(ColW, TextSize(Font, Names[I]).cx);
  Inc(ColW, 28);
  Rows := Min(Names.Count, 10);
  Cols := (Names.Count + Rows - 1) div Rows;
  SetBounds(0, 0, Cols * ColW + 8, Rows * RowH + 8);
  OnDeactivate := @Deact;
end;

function TNamePop.At(X, Y: Integer): Integer;
begin
  Result := -1;
  if (X < 4) or (Y < 4) then
    exit;
  Result := ((X - 4) div ColW) * Rows + (Y - 4) div RowH;
  if ((Y - 4) div RowH >= Rows) or (Result >= Names.Count) then
    Result := -1;
end;

procedure TNamePop.Paint;
var
  I, X, Y: Integer;
  R: TRect;
begin
  Canvas.Brush.Color := cField;
  Canvas.Pen.Color := cAccent;
  Canvas.Rectangle(0, 0, Width, Height);
  Canvas.Font.Assign(Font);
  for I := 0 to Names.Count - 1 do
  begin
    X := 4 + (I div Rows) * ColW;
    Y := 4 + (I mod Rows) * RowH;
    R := Types.Rect(X, Y, X + ColW - 2, Y + RowH - 1);
    if I = Num.Value then
    begin
      RoundBox(Canvas, R, cAccent, cAccent, 6);
      Canvas.Font.Color := cOnAccent;
      Canvas.Font.Style := [fsBold];
    end
    else
    begin
      if I = Hot then
        RoundBox(Canvas, R, cHover, cHover, 6);
      Canvas.Font.Color := cText;
      Canvas.Font.Style := [];
    end;
    Canvas.Brush.Style := bsClear;
    Canvas.TextOut(X + 10, Y + 4, Names[I]);
  end;
end;

procedure TNamePop.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  H: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  H := At(X, Y);
  if H <> Hot then
  begin
    Hot := H;
    Invalidate;
  end;
end;

procedure TNamePop.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited MouseUp(Button, Shift, X, Y);
  I := At(X, Y);
  if I >= 0 then
    Num.Value := I;
  Close;
end;

procedure TNamePop.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  case Key of
    VK_ESCAPE: Close;
    VK_RETURN:
      begin
        if Hot >= 0 then
          Num.Value := Hot;
        Close;
      end;
    VK_UP: if Hot > 0 then begin Dec(Hot); Invalidate; end;
    VK_DOWN: if Hot < Names.Count - 1 then begin Inc(Hot); Invalidate; end;
    VK_LEFT: if Hot >= Rows then begin Dec(Hot, Rows); Invalidate; end;
    VK_RIGHT: if Hot + Rows < Names.Count then begin Inc(Hot, Rows); Invalidate; end;
  end;
  Key := 0;
end;

procedure TNamePop.Deact(Sender: TObject);
begin
  Close;
end;

// all the names, the chosen one in coral
procedure TYNum.ShowList;
var
  P: TPoint;
  Pop: TNamePop;
begin
  Pop := TNamePop.CreatePop(Self, FNames);
  P := ClientToScreen(Types.Point(0, Height + 2));
  // inside the screen
  P.X := Min(P.X, Screen.Width - Pop.Width);
  if P.Y + Pop.Height > Screen.Height then
    P.Y := ClientToScreen(Types.Point(0, 0)).Y - Pop.Height - 2;
  Pop.Left := P.X;
  Pop.Top := P.Y;
  Pop.ShowModal;
  Pop.Free;
  SetFocus;
end;

function TYNum.IsAuto: Boolean;
begin
  Result := (FAutoText <> '') and (FValue = FMin);
end;

procedure TYNum.SetValue(V: Integer);
var
  I: Integer;
begin
  V := EnsureRange(V, FMin, FMax);
  // with steps: the nearest step at or below
  if Length(FSteps) > 0 then
    for I := High(FSteps) downto 0 do
      if FSteps[I] <= V then
      begin
        V := FSteps[I];
        break;
      end;
  if V = FValue then
    exit;
  FValue := V;
  Invalidate;
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TYNum.Step(D: Integer);
var
  I: Integer;
begin
  if Length(FSteps) = 0 then
  begin
    Value := FValue + D;
    exit;
  end;
  for I := 0 to High(FSteps) do
    if FSteps[I] = FValue then
    begin
      Value := FSteps[EnsureRange(I + D, 0, High(FSteps))];
      exit;
    end;
  Value := FSteps[0];
end;

procedure TYNum.RepeatTick(Sender: TObject);
begin
  FRepeat.Interval := 60;
  if FPress <> 0 then
    Step(FPress);
end;

function TYNum.PartAt(X: Integer): Integer;
begin
  if X < NumBtn then
    Result := -1
  else if X >= ClientWidth - NumBtn then
    Result := 1
  else
    Result := 0;
end;

procedure TYNum.CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
  WithThemeSpace: Boolean);
var
  W, I: Integer;
begin
  W := Max(TextSize(Font, IntToStr(FMax) + FSuffix).cx, TextSize(Font, IntToStr(FMin) + FSuffix).cx);
  if FNames <> nil then
    for I := 0 to FNames.Count - 1 do
      W := Max(W, TextSize(Font, FNames[I]).cx);
  if FAutoText <> '' then
    W := Max(W, TextSize(Font, FAutoText).cx);
  PreferredWidth := 2 * NumBtn + W + 16;
  PreferredHeight := CtlH;
end;

procedure TYNum.Paint;
var
  R, B: TRect;
  S: string;
  Txt: TColor;
begin
  R := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(R);
  if Focused then
    RoundBox(Canvas, R, cField, cAccent, 8)
  else
    RoundBox(Canvas, R, cField, cBorder, 8);
  Canvas.Font.Assign(Font);
  // - and +
  B := Types.Rect(R.Left + 1, R.Top + 1, R.Left + NumBtn, R.Bottom - 1);
  if Enabled and (FHot = -1) then
    RoundBox(Canvas, B, cHover, cHover, 6);
  B := Types.Rect(R.Right - NumBtn, R.Top + 1, R.Right - 1, R.Bottom - 1);
  if Enabled and (FHot = 1) then
    RoundBox(Canvas, B, cHover, cHover, 6);
  if Enabled then Txt := cAccent else Txt := cOff;
  Canvas.Font.Color := Txt;
  Canvas.Font.Style := [fsBold];
  CenterText(Canvas, Types.Rect(R.Left, R.Top, R.Left + NumBtn, R.Bottom), '-');
  CenterText(Canvas, Types.Rect(R.Right - NumBtn, R.Top, R.Right, R.Bottom), '+');
  Canvas.Font.Style := [];
  if IsAuto then
  begin
    S := FAutoText;
    if Enabled then Canvas.Font.Color := cDim else Canvas.Font.Color := cOff;
  end
  else
  begin
    S := Text + FSuffix;
    if Enabled then Canvas.Font.Color := cText else Canvas.Font.Color := cOff;
  end;
  CenterText(Canvas, Types.Rect(R.Left + NumBtn, R.Top, R.Right - NumBtn, R.Bottom), S);
end;

procedure TYNum.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  H: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  H := PartAt(X);
  if H <> FHot then
  begin
    FHot := H;
    if H = 0 then Cursor := crDefault else Cursor := crHandPoint;
    Invalidate;
  end;
end;

procedure TYNum.MouseLeave;
begin
  inherited MouseLeave;
  FHot := 0;
  FPress := 0;
  FRepeat.Enabled := False;
  Invalidate;
end;

procedure TYNum.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if CanFocus then
    SetFocus;
  if (Button <> mbLeft) or not Enabled then
    exit;
  FPress := PartAt(X);
  if (FPress = 0) and (FNames <> nil) then
    ShowList
  else if FPress <> 0 then
  begin
    Step(FPress);
    // held down: it keeps going
    FRepeat.Interval := 400;
    FRepeat.Enabled := True;
  end;
end;

procedure TYNum.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  FPress := 0;
  FRepeat.Enabled := False;
end;

function TYNum.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
begin
  Result := True;
  if not Enabled then
    exit;
  if WheelDelta > 0 then Step(1) else Step(-1);
end;

procedure TYNum.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  case Key of
    VK_UP, VK_RIGHT: begin Step(1); Key := 0; end;
    VK_DOWN, VK_LEFT: begin Step(-1); Key := 0; end;
    VK_PRIOR: begin Step(10); Key := 0; end;
    VK_NEXT: begin Step(-10); Key := 0; end;
    VK_HOME: begin Value := FMin; Key := 0; end;
    VK_END: begin Value := FMax; Key := 0; end;
    VK_BACK:
      begin
        Delete(FTyped, Length(FTyped), 1);
        if FTyped <> '' then Value := StrToIntDef(FTyped, FValue) else Value := FMin;
        Key := 0;
      end;
  end;
end;

procedure TYNum.UTF8KeyPress(var UTF8Key: TUTF8Char);
var
  I: Integer;
begin
  inherited UTF8KeyPress(UTF8Key);
  if (Length(UTF8Key) = 1) and (UTF8Key[1] in ['0' .. '9']) then
  begin
    // digits typed within a second make one number
    if GetTickCount64 - FTypedAt > 1000 then
      FTyped := '';
    FTypedAt := GetTickCount64;
    FTyped := FTyped + UTF8Key;
    if Length(FTyped) > 6 then
      FTyped := UTF8Key;
    Value := StrToIntDef(FTyped, FValue);
    UTF8Key := '';
  end
  else if (FNames <> nil) and (UTF8Key <> '') and (UTF8Key <> ' ') then
  begin
    // a letter: the next name that starts with it
    for I := 1 to FNames.Count do
      if SameText(Copy(FNames[(FValue + I) mod FNames.Count], 1, Length(UTF8Key)), UTF8Key) then
      begin
        Value := (FValue + I) mod FNames.Count;
        break;
      end;
    UTF8Key := '';
  end
  else if (FNames <> nil) and (UTF8Key = ' ') then
  begin
    ShowList;
    UTF8Key := '';
  end;
end;

procedure TYNum.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TYNum.DoExit;
begin
  inherited DoExit;
  FTyped := '';
  Invalidate;
end;

// --- TYBar -----------------------------------------------------------------

destructor TYNum.Destroy;
begin
  FNames.Free;
  inherited Destroy;
end;

constructor TYBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FMax := 1000;
  Height := 8;
  ParentColor := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 40;
  FTimer.OnTimer := @Tick;
end;

procedure TYBar.SetPos(V: Integer);
begin
  V := EnsureRange(V, 0, FMax);
  if V = FPos then
    exit;
  FPos := V;
  Invalidate;
end;

procedure TYBar.SetMarquee(V: Boolean);
begin
  FMarquee := V;
  FTimer.Enabled := V;
  Invalidate;
end;

procedure TYBar.Tick(Sender: TObject);
begin
  FPhase := (FPhase + 6) mod 1000;
  Invalidate;
end;

procedure TYBar.Paint;
var
  R: TRect;
  W, X, L: Integer;
begin
  R := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(R);
  RoundBox(Canvas, R, cField, cField, R.Bottom);
  if FMarquee then
  begin
    // a quarter of the bar sliding across
    L := R.Right div 4;
    X := Round((R.Right + L) * FPhase / 1000) - L;
    R := Types.Rect(Math.Max(0, X), 0, Math.Min(ClientWidth, X + L), ClientHeight);
    if R.Right > R.Left then
      RoundBox(Canvas, R, cAccent, cAccent, R.Bottom);
  end
  else if (FMax > 0) and (FPos > 0) then
  begin
    W := Round(ClientWidth * FPos / FMax);
    if W > 0 then
      RoundBox(Canvas, Types.Rect(0, 0, Math.Max(W, ClientHeight), ClientHeight), cAccent, cAccent, ClientHeight);
  end;
end;

// --- TYField ---------------------------------------------------------------

constructor TYField.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle - [csAcceptsControls];
  ParentColor := True;
  Cursor := crIBeam;
  FEdit := TEdit.Create(Self);
  FEdit.Parent := Self;
  // the edit is made before the field has a parent: it would keep the
  // system font on Windows
  FEdit.ParentFont := False;
  FEdit.Font.Name := UiFontName;
  FEdit.Font.Size := UiFontSize;
  StyleField(FEdit);
  {$IFNDEF LCLGTK2}
  FEdit.BorderStyle := bsNone;
  {$ENDIF}
  FEdit.BorderSpacing.Left := 8;
  FEdit.BorderSpacing.Right := 8;
  FEdit.AnchorSideLeft.Control := Self;
  FEdit.AnchorSideLeft.Side := asrLeft;
  FEdit.AnchorSideRight.Control := Self;
  FEdit.AnchorSideRight.Side := asrRight;
  FEdit.AnchorVerticalCenterTo(Self);
  FEdit.Anchors := [akLeft, akRight, akTop];
  FEdit.OnEnter := @EdFocus;
  FEdit.OnExit := @EdFocus;
end;

procedure TYField.EdFocus(Sender: TObject);
begin
  Invalidate;
end;

procedure TYField.CalculatePreferredSize(var PreferredWidth, PreferredHeight: Integer;
  WithThemeSpace: Boolean);
begin
  PreferredWidth := 120;
  PreferredHeight := CtlH;
end;

procedure TYField.Paint;
var
  R: TRect;
begin
  R := ClientRect;
  Canvas.Brush.Color := Parent.Brush.Color;
  Canvas.FillRect(R);
  if FEdit.Focused then
    RoundBox(Canvas, R, cField, cAccent, 8)
  else
    RoundBox(Canvas, R, cField, cBorder, 8);
end;

procedure TYField.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if FEdit.CanFocus then
    FEdit.SetFocus;
end;

// --- native controls -------------------------------------------------------

procedure StyleField(C: TControl);
begin
  {$IFDEF LCLGTK2}
  // GTK2 draws the frame of a field in light colours: a flat field instead;
  // a drop-down list takes its colours from the gtkrc style
  if C is TCustomComboBox then
    exit;
  if C is TCustomEdit then
    TCustomEdit(C).BorderStyle := bsNone;
  {$ENDIF}
  C.Color := cField;
  C.Font.Color := cText;
end;

{$IFDEF WINDOWS}
type
  TSetWindowTheme = function(h: HWND; App, Id: PWideChar): HRESULT; stdcall;
  TDwmSetWindowAttribute = function(h: HWND; Attr: DWORD; Value: Pointer; Size: DWORD): HRESULT; stdcall;
  TRtlGetNtVersionNumbers = procedure(out Major, Minor, Build: DWORD); stdcall;
  TSetPreferredAppMode = function(Mode: Integer): Integer; stdcall;
  TAllowDarkModeForWindow = function(h: HWND; Allow: BOOL): BOOL; stdcall;
  TAddFontMemResourceEx = function(pb: Pointer; cb: DWORD; pdv: Pointer; pcFonts: PDWORD): THandle; stdcall;

var
  WinBuild: DWORD = 0;
  UxTheme: HMODULE = 0;

function Build: DWORD;
var
  Ma, Mi, B: DWORD;
  P: TRtlGetNtVersionNumbers;
begin
  if WinBuild = 0 then
  begin
    WinBuild := 1;
    P := TRtlGetNtVersionNumbers(GetProcAddress(GetModuleHandle('ntdll.dll'), 'RtlGetNtVersionNumbers'));
    if Assigned(P) then
    begin
      P(Ma, Mi, B);
      if Ma >= 10 then
        WinBuild := B and $0FFFFFFF;
    end;
  end;
  Result := WinBuild;
end;

// Windows 10 1809 (17763) and later: dark scroll bars, fields and lists
function DarkOK: Boolean;
begin
  Result := Build >= 17763;
end;

procedure Theme(h: HWND; const Name: WideString);
var
  P: TSetWindowTheme;
  A: TAllowDarkModeForWindow;
begin
  if UxTheme = 0 then
    exit;
  A := TAllowDarkModeForWindow(GetProcAddress(UxTheme, PChar(133)));
  if Assigned(A) then
    A(h, True);
  P := TSetWindowTheme(GetProcAddress(UxTheme, 'SetWindowTheme'));
  if Assigned(P) then
    P(h, PWideChar(Name), nil);
end;

procedure DarkenNative(Form: TCustomForm);
var
  I: Integer;
  C: TComponent;
  V: BOOL;
  D: TDwmSetWindowAttribute;
  Dwm: HMODULE;
begin
  if not DarkOK then
    exit;
  // the title bar (attribute 20; 19 before Windows 10 20H1)
  Dwm := LoadLibrary('dwmapi.dll');
  if Dwm <> 0 then
  begin
    D := TDwmSetWindowAttribute(GetProcAddress(Dwm, 'DwmSetWindowAttribute'));
    if Assigned(D) then
    begin
      V := True;
      if D(Form.Handle, 20, @V, SizeOf(V)) <> S_OK then
        D(Form.Handle, 19, @V, SizeOf(V));
    end;
  end;
  for I := 0 to Form.ComponentCount - 1 do
  begin
    C := Form.Components[I];
    if not (C is TWinControl) or not TWinControl(C).HandleAllocated then
      continue;
    if (C is TCustomComboBox) or (C is TCustomEdit) and not (C is TCustomMemo) then
      Theme(TWinControl(C).Handle, 'DarkMode_CFD')
    else if (C is TCustomMemo) or (C is TScrollingWinControl) then
      Theme(TWinControl(C).Handle, 'DarkMode_Explorer');
  end;
end;

procedure LoadFonts;
const
  Names: array[0..1] of string = ('UBUNTUMONO_R', 'UBUNTUMONO_B');
var
  N: string;
  R: TResourceStream;
  Add: TAddFontMemResourceEx;
  Count: DWORD;
begin
  Add := TAddFontMemResourceEx(GetProcAddress(GetModuleHandle('gdi32.dll'), 'AddFontMemResourceEx'));
  if not Assigned(Add) then
    exit;
  for N in Names do
    try
      R := TResourceStream.Create(HInstance, N, RT_RCDATA);
      try
        Count := 0;
        Add(R.Memory, R.Size, nil, @Count);
      finally
        R.Free;
      end;
    except
    end;
end;

procedure ThemeStart;
var
  P: TSetPreferredAppMode;
begin
  LoadFonts;
  if not DarkOK then
    exit;
  UxTheme := LoadLibrary('uxtheme.dll');
  // dark menus and scroll bars for the whole program (1903 and later)
  if (UxTheme <> 0) and (Build >= 18362) then
  begin
    P := TSetPreferredAppMode(GetProcAddress(UxTheme, PChar(135)));
    if Assigned(P) then
      P(1);
  end;
end;

{$ELSE}

procedure DarkenNative(Form: TCustomForm);
begin
end;

function SizeOf_(const F: string): Int64;
var
  SR: TSearchRec;
begin
  Result := -1;
  if FindFirst(F, faAnyFile, SR) = 0 then
  begin
    Result := SR.Size;
    FindClose(SR);
  end;
end;

// the font: fontconfig takes it for this process from a copy in the user's
// cache folder (unless the system has Ubuntu Mono)
procedure LoadFonts;
const
  Names: array[0..1] of string = ('UBUNTUMONO_R', 'UBUNTUMONO_B');
  Files: array[0..1] of string = ('UbuntuMono-Regular.ttf', 'UbuntuMono-Bold.ttf');
type
  TFcAdd = function(Config: Pointer; F: PChar): LongInt; cdecl;
var
  Lib: TLibHandle;
  Add: TFcAdd;
  D, F: string;
  I: Integer;
  R: TResourceStream;
begin
  Lib := LoadLibrary('libfontconfig.so.1');
  if Lib = NilHandle then
    exit;
  Add := TFcAdd(GetProcAddress(Lib, 'FcConfigAppFontAddFile'));
  if not Assigned(Add) then
    exit;
  D := GetEnvironmentVariable('XDG_CACHE_HOME');
  if D = '' then
    D := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME')) + '.cache';
  D := IncludeTrailingPathDelimiter(D) + 'ytool-gui' + PathDelim + 'fonts' + PathDelim;
  for I := 0 to High(Names) do
    try
      R := TResourceStream.Create(HInstance, Names[I], RT_RCDATA);
      try
        F := D + Files[I];
        if not FileExists(F) or (SizeOf_(F) <> R.Size) then
        begin
          ForceDirectories(D);
          R.SaveToFile(F);
        end;
      finally
        R.Free;
      end;
      Add(nil, PChar(F));
    except
    end;
end;

procedure ThemeStart;
begin
  LoadFonts;
  {$IFDEF LCLGTK2}
  // the plain GTK theme for this process: one drawn with images (Breeze,
  // Adwaita) keeps its light buttons and frames whatever the colours
  gtk_settings_set_string_property(gtk_settings_get_default, 'gtk-theme-name',
    'Raleigh', 'ytool-gui');
  // what LCL leaves to GTK (lists, spin and scroll bars, menus, dialogs)
  gtk_rc_parse_string(PChar(
    'gtk-font-name = "' + UiFontName + ' ' + IntToStr(UiFontSize) + '"'#10 +
    'style "ytool" {'#10 +
    '  font_name = "' + UiFontName + ' ' + IntToStr(UiFontSize) + '"'#10 +
    '  bg[NORMAL] = "#252526" bg[PRELIGHT] = "#37373A" bg[ACTIVE] = "#2D2D30"'#10 +
    '  bg[SELECTED] = "#FF6F61" bg[INSENSITIVE] = "#252526"'#10 +
    '  fg[NORMAL] = "#E6E6E6" fg[PRELIGHT] = "#FFFFFF" fg[ACTIVE] = "#E6E6E6"'#10 +
    '  fg[SELECTED] = "#1A1A1A" fg[INSENSITIVE] = "#666666"'#10 +
    '  base[NORMAL] = "#2D2D30" base[PRELIGHT] = "#37373A" base[ACTIVE] = "#444447"'#10 +
    '  base[SELECTED] = "#FF6F61" base[INSENSITIVE] = "#252526"'#10 +
    '  text[NORMAL] = "#E6E6E6" text[PRELIGHT] = "#FFFFFF" text[ACTIVE] = "#E6E6E6"'#10 +
    '  text[SELECTED] = "#1A1A1A" text[INSENSITIVE] = "#666666"'#10 +
    '  GtkWidget::cursor-color = "#FF6F61"'#10 +
    '  GtkWidget::focus-line-width = 0'#10 +
    '}'#10 +
    'widget_class "*" style : highest "ytool"'#10 +
    'class "*" style : highest "ytool"'#10 +
    // a scroll bar's slider stands out from its trough
    'style "ytool-bar" = "ytool" {'#10 +
    '  bg[NORMAL] = "#55555A" bg[PRELIGHT] = "#FF6F61" bg[ACTIVE] = "#2A2A2D"'#10 +
    '}'#10 +
    'class "GtkScrollbar" style : highest "ytool-bar"'#10));
  gtk_rc_reset_styles(gtk_settings_get_default);
  {$ENDIF}
end;
{$ENDIF}

finalization
  Measure.Free;
end.
