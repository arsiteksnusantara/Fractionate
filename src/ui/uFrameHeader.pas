unit uFrameHeader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, ExtCtrls, StdCtrls,
  uConstants, uTypes, uColorPalette, uDpiHelper, uInputController;

const
  HEADER_BASE_HEIGHT = 58;

type
  { Zero-HWND lightweight industrial SCADA button for Win32 dark UI.
    Supports active toggle highlighting, danger styling, and hold-to-confirm
    progress fill without Win32 native button theming interference. }
  TScadaHeaderBtn = class(TGraphicControl)
  private
    FActive: Boolean;
    FDanger: Boolean;
    FHovered: Boolean;
    FPressed: Boolean;
    FAccentColor: TColor;
    FProgress: Single;
    procedure SetActive(AValue: Boolean);
    procedure SetDanger(AValue: Boolean);
    procedure SetAccentColor(AValue: TColor);
    procedure SetProgress(AValue: Single);
  protected
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    property Active: Boolean read FActive write SetActive;
    property Danger: Boolean read FDanger write SetDanger;
    property AccentColor: TColor read FAccentColor write SetAccentColor;
    property Progress: Single read FProgress write SetProgress;
    property Caption;
    property Font;
    property Enabled;
    property Hint;
    property ShowHint;
    property OnClick;
    property OnMouseDown;
    property OnMouseUp;
    property OnMouseLeave;
  end;

  { Top SCADA Command & KPI Header Bar.
    Displays shift clock, global alarm badge, cash & profit/hr, production,
    HSE score, active contract status, speed/overlay controls, quick actions,
    and the hold-to-confirm Emergency Shutdown (ESD) control.
    Uses dirty-value caching to minimize Win32 GDI repaints at 10-30 Hz. }
  TFrameHeader = class(TPanel)
  private
    FDpi: TDpiContext;
    FController: TInputController;
    FLastSnapshot: TSimStateSnapshot;
    FHasSnapshot: Boolean;

    // Brand, Clock & Alarm badge
    FLblBrand: TLabel;
    FLblClock: TLabel;
    FPnlAlarmBadge: TPanel;

    // KPI Cards & Readouts
    FLblCashTitle, FLblCashVal, FLblProfitVal: TLabel;
    FLblProdTitle, FLblProdVal, FLblPowerVal: TLabel;
    FLblHSETitle, FLblHSEVal: TLabel;
    FLblContractTitle, FLblContractVal, FLblContractSub: TLabel;

    // Speed buttons (0x, 1x, 2x, 4x)
    FBtnPause: TScadaHeaderBtn;
    FBtnSpeed1x: TScadaHeaderBtn;
    FBtnSpeed2x: TScadaHeaderBtn;
    FBtnSpeed4x: TScadaHeaderBtn;

    // Overlay mode buttons (Normal, Thermal, Pressure)
    FBtnOvNormal: TScadaHeaderBtn;
    FBtnOvThermal: TScadaHeaderBtn;
    FBtnOvPressure: TScadaHeaderBtn;

    // System & ESD buttons
    FBtnSave: TScadaHeaderBtn;
    FBtnLoad: TScadaHeaderBtn;
    FBtnMute: TScadaHeaderBtn;
    FBtnSettings: TScadaHeaderBtn;
    FBtnESD: TScadaHeaderBtn;

    // Dirty-state cache (prevents redundant LCL caption/GDI invalidations)
    FCachedDay: Integer;
    FCachedSec: Integer;
    FCachedTimeScale: Integer;
    FCachedAlarm: TAlarmLevel;
    FCachedGameState: TGameState;
    FCachedIsESD: Boolean;
    FCachedCash: Int64;
    FCachedProfit: Integer;
    FCachedProd: Integer;
    FCachedPower: Integer;
    FCachedHSE: Integer;
    FCachedHasContract: Boolean;
    FCachedContractID: Integer;
    FCachedDelivered: Integer;
    FCachedContractMin: Integer;
    FOverlayMode: TOverlayMode;
    FMuted: Boolean;

    // External UI callbacks
    FOnSaveClick: TNotifyEvent;
    FOnLoadClick: TNotifyEvent;
    FOnMuteClick: TNotifyEvent;
    FOnSettingsClick: TNotifyEvent;

    function CreateHeaderLabel(const ACaption: string; AFontSize: Integer;
      ABold: Boolean; AColor: TColor): TLabel;
    function CreateHeaderButton(const ACaption, AHint: string; ATag: PtrInt;
      AOnClick: TNotifyEvent): TScadaHeaderBtn;
    procedure BuildControls;
    procedure LayoutControls;
    procedure ResetDirtyCache;

    procedure HandleSpeedClick(Sender: TObject);
    procedure HandleOverlayClick(Sender: TObject);
    procedure HandleActionClick(Sender: TObject);
    procedure HandleESDMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure HandleESDMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure HandleESDMouseLeave(Sender: TObject);
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;

    { Binds the shared TInputController for direct command posting. }
    procedure BindController(AController: TInputController);

    { Applies DPI scaling safely via TDpiContext and re-layouts controls. }
    procedure ApplyDPI(ANewDPI: Integer = 0);

    { Refreshes KPIs, clock, alarm badge, speed highlights, and contract status
      using dirty checks so unchanged values incur zero GDI cost. }
    procedure UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot);

    { Synchronizes visual states for overlay buttons, audio mute, and ESD hold. }
    procedure SetOverlayMode(AMode: TOverlayMode);
    procedure SetMuted(AMuted: Boolean);
    procedure SetESDProgress(AProgress: Single; AIsHolding: Boolean);

    property OnSaveClick: TNotifyEvent read FOnSaveClick write FOnSaveClick;
    property OnLoadClick: TNotifyEvent read FOnLoadClick write FOnLoadClick;
    property OnMuteClick: TNotifyEvent read FOnMuteClick write FOnMuteClick;
    property OnSettingsClick: TNotifyEvent read FOnSettingsClick write FOnSettingsClick;
  end;

implementation

{ TScadaHeaderBtn }

constructor TScadaHeaderBtn.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FActive := False;
  FDanger := False;
  FHovered := False;
  FPressed := False;
  FAccentColor := CL_UI_ACCENT_CYAN;
  FProgress := 0.0;
  Cursor := crHandPoint;
  Font.Name := 'Segoe UI';
  Font.Size := 8;
  Font.Style := [fsBold];
  Font.Color := CL_UI_TEXT_PRIMARY;
end;

procedure TScadaHeaderBtn.SetActive(AValue: Boolean);
begin
  if FActive = AValue then
    Exit;
  FActive := AValue;
  Invalidate;
end;

procedure TScadaHeaderBtn.SetDanger(AValue: Boolean);
begin
  if FDanger = AValue then
    Exit;
  FDanger := AValue;
  Invalidate;
end;

procedure TScadaHeaderBtn.SetAccentColor(AValue: TColor);
begin
  if FAccentColor = AValue then
    Exit;
  FAccentColor := AValue;
  Invalidate;
end;

procedure TScadaHeaderBtn.SetProgress(AValue: Single);
var
  Clamped: Single;
begin
  Clamped := EnsureRange(AValue, 0.0, 1.0);
  if Abs(FProgress - Clamped) < 0.005 then
    Exit;
  FProgress := Clamped;
  Invalidate;
end;

procedure TScadaHeaderBtn.MouseEnter;
begin
  inherited MouseEnter;
  if not FHovered then
  begin
    FHovered := True;
    Invalidate;
  end;
end;

procedure TScadaHeaderBtn.MouseLeave;
begin
  inherited MouseLeave;
  if FHovered or FPressed then
  begin
    FHovered := False;
    FPressed := False;
    Invalidate;
  end;
end;

procedure TScadaHeaderBtn.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  if (Button = mbLeft) and Enabled then
  begin
    FPressed := True;
    Invalidate;
  end;
  inherited MouseDown(Button, Shift, X, Y);
end;

procedure TScadaHeaderBtn.MouseUp(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  if FPressed then
  begin
    FPressed := False;
    Invalidate;
  end;
  inherited MouseUp(Button, Shift, X, Y);
end;

procedure TScadaHeaderBtn.Paint;
var
  R: TRect;
  BgCol, BorderCol, TxtCol: TColor;
  ProgW, TxtX, TxtY: Integer;
  Ext: TSize;
begin
  R := ClientRect;
  if (R.Right <= 0) or (R.Bottom <= 0) then
    Exit;

  if not Enabled then
  begin
    BgCol := CL_UI_INPUT_BG;
    BorderCol := CL_UI_BORDER;
    TxtCol := CL_UI_TEXT_DIM;
  end
  else if FDanger then
  begin
    if FActive then
    begin
      BgCol := CL_UI_STATUS_ESD;
      BorderCol := CL_UI_TEXT_PRIMARY;
      TxtCol := CL_UI_TEXT_PRIMARY;
    end
    else if FPressed then
    begin
      BgCol := $001B1B99;
      BorderCol := CL_UI_STATUS_CRIT;
      TxtCol := CL_UI_TEXT_PRIMARY;
    end
    else if FHovered then
    begin
      BgCol := $00242466;
      BorderCol := CL_UI_STATUS_CRIT;
      TxtCol := CL_UI_TEXT_PRIMARY;
    end
    else
    begin
      BgCol := $001C1C48;
      BorderCol := CL_UI_STATUS_ESD;
      TxtCol := $009E9EFF;
    end;
  end
  else if FActive then
  begin
    BgCol := $00403224;
    BorderCol := FAccentColor;
    TxtCol := FAccentColor;
  end
  else if FPressed then
  begin
    BgCol := CL_UI_INPUT_BG;
    BorderCol := FAccentColor;
    TxtCol := CL_UI_TEXT_PRIMARY;
  end
  else if FHovered then
  begin
    BgCol := $003C2E24;
    BorderCol := CL_UI_BORDER_BRIGHT;
    TxtCol := CL_UI_TEXT_PRIMARY;
  end
  else
  begin
    BgCol := CL_UI_CARD_BG;
    BorderCol := CL_UI_BORDER;
    TxtCol := CL_UI_TEXT_SECONDARY;
  end;

  // Base fill
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := BgCol;
  Canvas.FillRect(R);

  // Hold-to-confirm fill bar (used for ESD confirmation)
  if FProgress > 0.005 then
  begin
    ProgW := Round((R.Right - 2) * FProgress);
    if ProgW > 0 then
    begin
      Canvas.Brush.Color := CL_UI_STATUS_ESD;
      Canvas.FillRect(Rect(1, 1, 1 + ProgW, R.Bottom - 1));
    end;
  end;

  // Crisp 1px SCADA border + 2px bottom accent bar when active
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := BorderCol;
  Canvas.Brush.Style := bsClear;
  Canvas.Rectangle(0, 0, R.Right, R.Bottom);

  if FActive and (not FDanger) then
  begin
    Canvas.Brush.Style := bsSolid;
    Canvas.Brush.Color := FAccentColor;
    Canvas.FillRect(Rect(1, R.Bottom - 3, R.Right - 1, R.Bottom - 1));
  end;

  // Centered label text
  Canvas.Font.Assign(Font);
  Canvas.Font.Color := TxtCol;
  Canvas.Brush.Style := bsClear;
  Ext := Canvas.TextExtent(Caption);
  TxtX := (R.Right - Ext.cx) div 2;
  TxtY := (R.Bottom - Ext.cy) div 2;
  Canvas.TextOut(TxtX, TxtY, Caption);
end;

{ TFrameHeader }

constructor TFrameHeader.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FDpi.Init(DESIGN_DPI);
  FController := nil;
  FHasSnapshot := False;
  FOverlayMode := omNormal;
  FMuted := False;

  Align := alTop;
  Height := HEADER_BASE_HEIGHT;
  BevelOuter := bvNone;
  BevelInner := bvNone;
  Caption := '';
  Color := CL_UI_PANEL_BG;
  DoubleBuffered := True;
  ParentBackground := False;
  ParentColor := False;

  ResetDirtyCache;
  BuildControls;
  LayoutControls;
end;

procedure TFrameHeader.ResetDirtyCache;
begin
  FCachedDay := -1;
  FCachedSec := -1;
  FCachedTimeScale := -1;
  FCachedAlarm := High(TAlarmLevel);
  FCachedGameState := High(TGameState);
  FCachedIsESD := False;
  FCachedCash := Low(Int64);
  FCachedProfit := Low(Integer);
  FCachedProd := -1;
  FCachedPower := -1;
  FCachedHSE := -1;
  FCachedHasContract := False;
  FCachedContractID := -1;
  FCachedDelivered := -1;
  FCachedContractMin := -1;
end;

function TFrameHeader.CreateHeaderLabel(const ACaption: string;
  AFontSize: Integer; ABold: Boolean; AColor: TColor): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.AutoSize := False;
  Result.Transparent := True;
  Result.Caption := ACaption;
  Result.Font.Name := 'Segoe UI';
  Result.Font.Size := AFontSize;
  if ABold then
    Result.Font.Style := [fsBold]
  else
    Result.Font.Style := [];
  Result.Font.Color := AColor;
end;

function TFrameHeader.CreateHeaderButton(const ACaption, AHint: string;
  ATag: PtrInt; AOnClick: TNotifyEvent): TScadaHeaderBtn;
begin
  Result := TScadaHeaderBtn.Create(Self);
  Result.Parent := Self;
  Result.Caption := ACaption;
  Result.Hint := AHint;
  Result.ShowHint := AHint <> '';
  Result.Tag := ATag;
  Result.OnClick := AOnClick;
end;

procedure TFrameHeader.BuildControls;
begin
  DisableAutoSizing;
  try
    // 1. Brand, Clock & Global Alarm Badge
    FLblBrand := CreateHeaderLabel('FRACTIONATE SCADA', 9, True, CL_UI_ACCENT_CYAN);
    FLblClock := CreateHeaderLabel('DAY 1  |  08:00:00', 10, True, CL_UI_TEXT_PRIMARY);

    FPnlAlarmBadge := TPanel.Create(Self);
    FPnlAlarmBadge.Parent := Self;
    FPnlAlarmBadge.BevelOuter := bvNone;
    FPnlAlarmBadge.Color := $0022421A;
    FPnlAlarmBadge.Caption := 'NOMINAL';
    FPnlAlarmBadge.Font.Name := 'Segoe UI';
    FPnlAlarmBadge.Font.Size := 8;
    FPnlAlarmBadge.Font.Style := [fsBold];
    FPnlAlarmBadge.Font.Color := CL_UI_STATUS_NORMAL;
    FPnlAlarmBadge.ParentBackground := False;
    FPnlAlarmBadge.ParentColor := False;

    // 2. KPI Readouts
    FLblCashTitle := CreateHeaderLabel('CASH RESERVE', 7, True, CL_UI_TEXT_DIM);
    FLblCashVal   := CreateHeaderLabel('$1,000,000', 10, True, CL_UI_TEXT_PRIMARY);
    FLblProfitVal := CreateHeaderLabel('+$0/hr', 8, True, CL_UI_STATUS_NORMAL);

    FLblProdTitle := CreateHeaderLabel('THROUGHPUT', 7, True, CL_UI_TEXT_DIM);
    FLblProdVal   := CreateHeaderLabel('0 BPD', 10, True, CL_UI_TEXT_PRIMARY);
    FLblPowerVal  := CreateHeaderLabel('PWR 0%', 8, False, CL_UI_TEXT_SECONDARY);

    FLblHSETitle  := CreateHeaderLabel('HSE SCORE', 7, True, CL_UI_TEXT_DIM);
    FLblHSEVal    := CreateHeaderLabel('100%', 11, True, CL_UI_STATUS_NORMAL);

    FLblContractTitle := CreateHeaderLabel('ACTIVE CONTRACT', 7, True, CL_UI_TEXT_DIM);
    FLblContractVal   := CreateHeaderLabel('NO ACTIVE CONTRACT', 8, True, CL_UI_TEXT_PRIMARY);
    FLblContractSub   := CreateHeaderLabel('--', 8, False, CL_UI_TEXT_SECONDARY);

    // 3. Simulation Speed Buttons
    FBtnPause   := CreateHeaderButton('||', 'Pause Simulation (Space / 0)', TIME_SCALE_PAUSED, @HandleSpeedClick);
    FBtnSpeed1x := CreateHeaderButton('1x', 'Normal Speed (1)', TIME_SCALE_1X, @HandleSpeedClick);
    FBtnSpeed2x := CreateHeaderButton('2x', 'Fast Speed (2)', 2, @HandleSpeedClick);
    FBtnSpeed4x := CreateHeaderButton('4x', 'Ultra Speed (4)', TIME_SCALE_4X, @HandleSpeedClick);
    FBtnSpeed1x.Active := True;

    // 4. Diagnostic Overlay Mode Buttons
    FBtnOvNormal   := CreateHeaderButton('NORM', 'Normal P&ID View (N)', Ord(omNormal), @HandleOverlayClick);
    FBtnOvThermal  := CreateHeaderButton('THERM', 'Thermal Heatmap Overlay (T)', Ord(omThermal), @HandleOverlayClick);
    FBtnOvPressure := CreateHeaderButton('PRESS', 'Pressure Heatmap Overlay (P)', Ord(omPressure), @HandleOverlayClick);
    FBtnOvNormal.Active := True;
    FBtnOvThermal.AccentColor := CL_CHART_TEMP;
    FBtnOvPressure.AccentColor := CL_CHART_PRESSURE;

    // 5. System Actions & ESD Hold Button
    FBtnSave     := CreateHeaderButton('SAVE', 'Quick Save (F5)', 1, @HandleActionClick);
    FBtnLoad     := CreateHeaderButton('LOAD', 'Quick Load (F9)', 2, @HandleActionClick);
    FBtnMute     := CreateHeaderButton('SFX', 'Toggle Audio Mute (M)', 3, @HandleActionClick);
    FBtnSettings := CreateHeaderButton('CFG', 'Settings & Options', 4, @HandleActionClick);

    FBtnESD := TScadaHeaderBtn.Create(Self);
    FBtnESD.Parent := Self;
    FBtnESD.Caption := 'HOLD ESD';
    FBtnESD.Hint := 'Press & Hold to trigger Emergency Shutdown (ESD)';
    FBtnESD.ShowHint := True;
    FBtnESD.Danger := True;
    FBtnESD.OnMouseDown := @HandleESDMouseDown;
    FBtnESD.OnMouseUp := @HandleESDMouseUp;
    FBtnESD.OnMouseLeave := @HandleESDMouseLeave;
  finally
    EnableAutoSizing;
  end;
end;

procedure TFrameHeader.LayoutControls;
var
  H, PadX, PadY, BtnH, BtnTop, X, RightX, Gap, SmallGap: Integer;
  ShowContract: Boolean;
begin
  H := ClientHeight;
    if (H <= 0) or (FLblBrand = nil) then
      Exit;

  PadX := FDpi.S(10);
  PadY := FDpi.S(6);
  BtnH := FDpi.S(30);
  BtnTop := (H - BtnH) div 2;
  Gap := FDpi.S(10);
  SmallGap := FDpi.S(4);

  // ===========================================================================
  // LEFT ANCHORED: Brand, Clock, Alarm Badge & KPI Readouts
  // ===========================================================================
  X := PadX;

  FLblBrand.SetBounds(X, PadY, FDpi.S(136), FDpi.S(16));
  FLblClock.SetBounds(X, PadY + FDpi.S(20), FDpi.S(136), FDpi.S(20));
  Inc(X, FDpi.S(142));

  FPnlAlarmBadge.SetBounds(X, (H - FDpi.S(28)) div 2, FDpi.S(78), FDpi.S(28));
  Inc(X, FDpi.S(88));

  // Cash & Profit/hr
  FLblCashTitle.SetBounds(X, PadY, FDpi.S(134), FDpi.S(13));
  FLblCashVal.SetBounds(X, PadY + FDpi.S(13), FDpi.S(134), FDpi.S(18));
  FLblProfitVal.SetBounds(X, PadY + FDpi.S(31), FDpi.S(134), FDpi.S(15));
  Inc(X, FDpi.S(140));

  // Throughput & Power Load
  FLblProdTitle.SetBounds(X, PadY, FDpi.S(102), FDpi.S(13));
  FLblProdVal.SetBounds(X, PadY + FDpi.S(13), FDpi.S(102), FDpi.S(18));
  FLblPowerVal.SetBounds(X, PadY + FDpi.S(31), FDpi.S(102), FDpi.S(15));
  Inc(X, FDpi.S(108));

  // HSE Score
  FLblHSETitle.SetBounds(X, PadY, FDpi.S(68), FDpi.S(13));
  FLblHSEVal.SetBounds(X, PadY + FDpi.S(15), FDpi.S(68), FDpi.S(24));
  Inc(X, FDpi.S(76));

  // ===========================================================================
  // RIGHT ANCHORED: ESD, System Actions, Overlay Modes, Speed Controls
  // ===========================================================================
  RightX := ClientWidth - PadX;

  // ESD Button
  Dec(RightX, FDpi.S(86));
  FBtnESD.SetBounds(RightX, BtnTop, FDpi.S(86), BtnH);
  Dec(RightX, Gap);

  // Settings, Mute, Load, Save
  Dec(RightX, FDpi.S(36));
  FBtnSettings.SetBounds(RightX, BtnTop, FDpi.S(36), BtnH);
  Dec(RightX, SmallGap + FDpi.S(36));
  FBtnMute.SetBounds(RightX, BtnTop, FDpi.S(36), BtnH);
  Dec(RightX, SmallGap + FDpi.S(42));
  FBtnLoad.SetBounds(RightX, BtnTop, FDpi.S(42), BtnH);
  Dec(RightX, SmallGap + FDpi.S(42));
  FBtnSave.SetBounds(RightX, BtnTop, FDpi.S(42), BtnH);
  Dec(RightX, Gap);

  // Overlay Buttons
  Dec(RightX, FDpi.S(46));
  FBtnOvPressure.SetBounds(RightX, BtnTop, FDpi.S(46), BtnH);
  Dec(RightX, SmallGap + FDpi.S(48));
  FBtnOvThermal.SetBounds(RightX, BtnTop, FDpi.S(48), BtnH);
  Dec(RightX, SmallGap + FDpi.S(44));
  FBtnOvNormal.SetBounds(RightX, BtnTop, FDpi.S(44), BtnH);
  Dec(RightX, Gap);

  // Speed Buttons
  Dec(RightX, FDpi.S(30));
  FBtnSpeed4x.SetBounds(RightX, BtnTop, FDpi.S(30), BtnH);
  Dec(RightX, SmallGap + FDpi.S(30));
  FBtnSpeed2x.SetBounds(RightX, BtnTop, FDpi.S(30), BtnH);
  Dec(RightX, SmallGap + FDpi.S(30));
  FBtnSpeed1x.SetBounds(RightX, BtnTop, FDpi.S(30), BtnH);
  Dec(RightX, SmallGap + FDpi.S(30));
  FBtnPause.SetBounds(RightX, BtnTop, FDpi.S(30), BtnH);

  // ===========================================================================
  // FLEXIBLE CENTER SLOT: Active Contract Status (auto-hides if narrow window)
  // ===========================================================================
  ShowContract := (RightX - X) >= FDpi.S(155);
  FLblContractTitle.Visible := ShowContract;
  FLblContractVal.Visible := ShowContract;
  FLblContractSub.Visible := ShowContract;

  if ShowContract then
  begin
    FLblContractTitle.SetBounds(X, PadY, RightX - X - Gap, FDpi.S(13));
    FLblContractVal.SetBounds(X, PadY + FDpi.S(13), RightX - X - Gap, FDpi.S(17));
    FLblContractSub.SetBounds(X, PadY + FDpi.S(31), RightX - X - Gap, FDpi.S(15));
  end;
end;

procedure TFrameHeader.Paint;
begin
  inherited Paint;
  // Crisp bottom SCADA divider line
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Line(0, ClientHeight - 1, ClientWidth, ClientHeight - 1);
end;

procedure TFrameHeader.Resize;
begin
  inherited Resize;
  LayoutControls;
end;

procedure TFrameHeader.BindController(AController: TInputController);
begin
  FController := AController;
end;

procedure TFrameHeader.ApplyDPI(ANewDPI: Integer);
begin
  if FDpi.ApplyTo(Self, ANewDPI, True) then
    Height := FDpi.S(HEADER_BASE_HEIGHT);
  LayoutControls;
end;

procedure TFrameHeader.HandleSpeedClick(Sender: TObject);
begin
  if (FController <> nil) and (Sender is TComponent) then
    FController.RequestTimeScale(Integer(TComponent(Sender).Tag));
end;

procedure TFrameHeader.HandleOverlayClick(Sender: TObject);
var
  Mode: TOverlayMode;
begin
  if not (Sender is TComponent) then
    Exit;
  Mode := TOverlayMode(EnsureRange(TComponent(Sender).Tag,
    Ord(Low(TOverlayMode)), Ord(High(TOverlayMode))));
  SetOverlayMode(Mode);
  if FController <> nil then
    FController.RequestOverlayMode(Mode);
end;

procedure TFrameHeader.HandleActionClick(Sender: TObject);
begin
  if not (Sender is TComponent) then
    Exit;

  case TComponent(Sender).Tag of
    1: if Assigned(FOnSaveClick) then FOnSaveClick(Self);
    2: if Assigned(FOnLoadClick) then FOnLoadClick(Self);
    3: if Assigned(FOnMuteClick) then FOnMuteClick(Self);
    4: if Assigned(FOnSettingsClick) then FOnSettingsClick(Self);
  end;
end;

procedure TFrameHeader.HandleESDMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button <> mbLeft) or (FController = nil) or (not FHasSnapshot) then
    Exit;

  if FLastSnapshot.IsESDActive then
    FController.RequestResetESD
  else
    FController.BeginESDHold(FLastSnapshot);
end;

procedure TFrameHeader.HandleESDMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (FController <> nil) then
    FController.CancelESDHold;
end;

procedure TFrameHeader.HandleESDMouseLeave(Sender: TObject);
begin
  if FController <> nil then
    FController.CancelESDHold;
end;

procedure TFrameHeader.UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot);
var
  CashRound: Int64;
  ProfitRound, ProdRound, PowerRound, HSERound, DelivRound, RemMin: Integer;
  RemHrs, RemM: Integer;
  BadgeBg: TColor;
begin
  FLastSnapshot := ASnapshot;
  FHasSnapshot := True;

  // 1. Shift Day & Simulation Clock
  if (ASnapshot.SimDay <> FCachedDay) or (ASnapshot.SimSecondsOfDay <> FCachedSec) then
  begin
    FCachedDay := ASnapshot.SimDay;
    FCachedSec := ASnapshot.SimSecondsOfDay;
    FLblClock.Caption := Format('DAY %d  |  %s',
      [FCachedDay, string(FormatSimClock(FCachedSec))]);
  end;

  // 2. Global Alarm / ESD Status Badge
  if (ASnapshot.GlobalAlarm <> FCachedAlarm) or
     (ASnapshot.IsESDActive <> FCachedIsESD) or
     (ASnapshot.GameState <> FCachedGameState) then
  begin
    FCachedAlarm := ASnapshot.GlobalAlarm;
    FCachedIsESD := ASnapshot.IsESDActive;
    FCachedGameState := ASnapshot.GameState;

    if ASnapshot.IsESDActive then
    begin
      FPnlAlarmBadge.Caption := 'ESD ACTIVE';
      FPnlAlarmBadge.Font.Color := CL_UI_TEXT_PRIMARY;
      BadgeBg := CL_UI_STATUS_ESD;
    end
    else
    begin
      case ASnapshot.GlobalAlarm of
        alWarning:
          begin
            FPnlAlarmBadge.Caption := 'WARNING';
            FPnlAlarmBadge.Font.Color := CL_UI_STATUS_WARNING;
            BadgeBg := $00122E44;
          end;
        alCritical:
          begin
            FPnlAlarmBadge.Caption := 'CRITICAL';
            FPnlAlarmBadge.Font.Color := CL_UI_STATUS_CRIT;
            BadgeBg := $001C1C4E;
          end;
        alESD:
          begin
            FPnlAlarmBadge.Caption := 'ESD';
            FPnlAlarmBadge.Font.Color := CL_UI_TEXT_PRIMARY;
            BadgeBg := CL_UI_STATUS_ESD;
          end;
      else
        FPnlAlarmBadge.Caption := 'NOMINAL';
        FPnlAlarmBadge.Font.Color := CL_UI_STATUS_NORMAL;
        BadgeBg := $0022421A;
      end;
    end;
    FPnlAlarmBadge.Color := BadgeBg;

    // Update ESD button label/mode
    FBtnESD.Active := ASnapshot.IsESDActive;
    if ASnapshot.IsESDActive then
    begin
      FBtnESD.Caption := 'RESET ESD';
      FBtnESD.Hint := 'Click to clear Emergency Shutdown once ADU-101 < 3.6 bar';
      FBtnESD.Progress := 0.0;
    end
    else
    begin
      FBtnESD.Caption := 'HOLD ESD';
      FBtnESD.Hint := 'Press & Hold to trigger Emergency Shutdown (ESD)';
    end;
  end;

  // 3. Speed Control Highlights
  if ASnapshot.TimeScale <> FCachedTimeScale then
  begin
    FCachedTimeScale := ASnapshot.TimeScale;
    FBtnPause.Active   := FCachedTimeScale = TIME_SCALE_PAUSED;
    FBtnSpeed1x.Active := FCachedTimeScale = TIME_SCALE_1X;
    FBtnSpeed2x.Active := FCachedTimeScale = 2;
    FBtnSpeed4x.Active := FCachedTimeScale >= TIME_SCALE_4X;
  end;

  // 4. Cash Reserve & Profit/hr
  CashRound := Round(ASnapshot.CashUSD);
  if CashRound <> FCachedCash then
  begin
    FCachedCash := CashRound;
    if CashRound < 0 then
    begin
      FLblCashVal.Caption := '-$' + FormatFloat('#,##0', Abs(CashRound));
      FLblCashVal.Font.Color := CL_UI_STATUS_CRIT;
    end
    else
    begin
      FLblCashVal.Caption := '$' + FormatFloat('#,##0', CashRound);
      FLblCashVal.Font.Color := CL_UI_TEXT_PRIMARY;
    end;
  end;

  ProfitRound := Round(ASnapshot.ProfitPerHr);
  if ProfitRound <> FCachedProfit then
  begin
    FCachedProfit := ProfitRound;
    if ProfitRound >= 0 then
    begin
      FLblProfitVal.Caption := '+$' + FormatFloat('#,##0', ProfitRound) + '/hr';
      FLblProfitVal.Font.Color := CL_UI_STATUS_NORMAL;
    end
    else
    begin
      FLblProfitVal.Caption := '-$' + FormatFloat('#,##0', Abs(ProfitRound)) + '/hr';
      FLblProfitVal.Font.Color := CL_UI_STATUS_CRIT;
    end;
  end;

  // 5. Production Throughput & Power Load
  ProdRound := Round(ASnapshot.TotalProductionBPD);
  if ProdRound <> FCachedProd then
  begin
    FCachedProd := ProdRound;
    FLblProdVal.Caption := FormatFloat('#,##0', ProdRound) + ' BPD';
  end;

  PowerRound := Round(ASnapshot.PowerLoadPct);
  if PowerRound <> FCachedPower then
  begin
    FCachedPower := PowerRound;
    FLblPowerVal.Caption := Format('PWR %d%%', [PowerRound]);
    if PowerRound > 105 then
      FLblPowerVal.Font.Color := CL_UI_STATUS_CRIT
    else if PowerRound > 90 then
      FLblPowerVal.Font.Color := CL_UI_STATUS_WARNING
    else
      FLblPowerVal.Font.Color := CL_UI_TEXT_SECONDARY;
  end;

  // 6. HSE Compliance Score
  HSERound := Round(ASnapshot.HSEScore);
  if HSERound <> FCachedHSE then
  begin
    FCachedHSE := HSERound;
    FLblHSEVal.Caption := Format('%d%%', [HSERound]);
    if HSERound >= Round(HSE_SCORE_OPTIMAL) then
      FLblHSEVal.Font.Color := CL_UI_STATUS_NORMAL
    else if HSERound >= 60 then
      FLblHSEVal.Font.Color := CL_UI_STATUS_WARNING
    else
      FLblHSEVal.Font.Color := CL_UI_STATUS_CRIT;
  end;

  // 7. Active Contract Summary
  DelivRound := Round(ASnapshot.ActiveContract.DeliveredBBL);
  RemMin := Max(0, ASnapshot.ActiveContract.RemainingSec div 60);

  if (ASnapshot.HasActiveContract <> FCachedHasContract) or
     (ASnapshot.ActiveContract.ContractID <> FCachedContractID) or
     (DelivRound <> FCachedDelivered) or
     (RemMin <> FCachedContractMin) then
  begin
    FCachedHasContract := ASnapshot.HasActiveContract;
    FCachedContractID := ASnapshot.ActiveContract.ContractID;
    FCachedDelivered := DelivRound;
    FCachedContractMin := RemMin;

    if FCachedHasContract then
    begin
      FLblContractVal.Caption := Format('%s  %s',
        [string(ASnapshot.ActiveContract.Code),
         ProductTypeToStr(ASnapshot.ActiveContract.Product)]);
      FLblContractVal.Font.Color := GetProductColorLCL(ASnapshot.ActiveContract.Product);

      RemHrs := RemMin div 60;
      RemM := RemMin mod 60;
      FLblContractSub.Caption := Format('%s / %s bbl  (%dh %02dm)',
        [FormatFloat('#,##0', DelivRound),
         FormatFloat('#,##0', Round(ASnapshot.ActiveContract.TargetBBL)),
         RemHrs, RemM]);

      if RemHrs < 2 then
        FLblContractSub.Font.Color := CL_UI_STATUS_WARNING
      else
        FLblContractSub.Font.Color := CL_UI_TEXT_SECONDARY;
    end
    else
    begin
      FLblContractVal.Caption := 'ALL CONTRACTS COMPLETE';
      FLblContractVal.Font.Color := CL_UI_STATUS_NORMAL;
      FLblContractSub.Caption := 'Free Operation Mode';
      FLblContractSub.Font.Color := CL_UI_TEXT_SECONDARY;
    end;
  end;
end;

procedure TFrameHeader.SetOverlayMode(AMode: TOverlayMode);
begin
  FOverlayMode := AMode;
  FBtnOvNormal.Active   := AMode = omNormal;
  FBtnOvThermal.Active  := AMode = omThermal;
  FBtnOvPressure.Active := AMode = omPressure;
end;

procedure TFrameHeader.SetMuted(AMuted: Boolean);
begin
  if FMuted = AMuted then
    Exit;
  FMuted := AMuted;
  if FMuted then
  begin
    FBtnMute.Caption := 'MUTE';
    FBtnMute.Active := True;
    FBtnMute.AccentColor := CL_UI_STATUS_WARNING;
  end
  else
  begin
    FBtnMute.Caption := 'SFX';
    FBtnMute.Active := False;
    FBtnMute.AccentColor := CL_UI_ACCENT_CYAN;
  end;
end;

procedure TFrameHeader.SetESDProgress(AProgress: Single; AIsHolding: Boolean);
begin
  if AIsHolding then
  begin
    FBtnESD.Progress := AProgress;
    FBtnESD.Caption := Format('ESD %d%%', [Round(EnsureRange(AProgress, 0.0, 1.0) * 100.0)]);
  end
  else
  begin
    FBtnESD.Progress := 0.0;
    if FHasSnapshot and FLastSnapshot.IsESDActive then
      FBtnESD.Caption := 'RESET ESD'
    else
      FBtnESD.Caption := 'HOLD ESD';
  end;
end;

end.

