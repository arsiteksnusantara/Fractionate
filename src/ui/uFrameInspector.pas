unit uFrameInspector;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, ExtCtrls, StdCtrls,
  uConstants, uTypes, uScenarioLoader, uColorPalette, uDpiHelper,
  uInputController, uFrameHeader;

const
  INSPECTOR_BASE_WIDTH = 308;

type
  TScadaSliderChangeEvent = procedure(Sender: TObject; AValue: Double;
    AIsFinal: Boolean) of object;

  { Zero-HWND dark-mode SCADA horizontal progress/gauge bar. }
  TScadaGaugeBar = class(TGraphicControl)
  private
    FValuePct: Single;
    FBarColor: TColor;
    FTextOverlay: string;
    procedure SetValuePct(AValue: Single);
    procedure SetBarColor(AValue: TColor);
    procedure SetTextOverlay(const AValue: string);
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    property ValuePct: Single read FValuePct write SetValuePct;
    property BarColor: TColor read FBarColor write SetBarColor;
    property TextOverlay: string read FTextOverlay write SetTextOverlay;
  end;

  { Zero-HWND dark-mode industrial SCADA setpoint slider with click/drag
    support, step quantization, and lock guard during live drag operations. }
  TScadaSlider = class(TGraphicControl)
  private
    FMinVal: Double;
    FMaxVal: Double;
    FValue: Double;
    FStep: Double;
    FAccentColor: TColor;
    FIsDragging: Boolean;
    FHovered: Boolean;
    FOnValueChanged: TScadaSliderChangeEvent;

    function Quantize(AVal: Double): Double; inline;
    function XToValue(AX: Integer): Double;
    procedure SetRange(AMin, AMax, AStep: Double);
    procedure SetValueSilent(AVal: Double);
    procedure ApplyMouseX(AX: Integer; AIsFinal: Boolean);
  protected
    procedure Paint; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(AMin, AMax, AStep: Double; AAccent: TColor);
    procedure SyncExternalValue(AVal: Double);
    procedure Nudge(ADelta: Double);

    property MinVal: Double read FMinVal;
    property MaxVal: Double read FMaxVal;
    property Value: Double read FValue;
    property IsDragging: Boolean read FIsDragging;
    property OnValueChanged: TScadaSliderChangeEvent read FOnValueChanged write FOnValueChanged;
  end;

  { Right-docked Unit Inspector & Operator Control Panel.
    Displays live telemetry, health, diagnostic alerts, setpoint sliders
    (Furnace temperature / Control valve opening), unit actions (Power,
    Backup Pump, Maintenance, Sensor Calibration), and active plant incidents.
    Uses dirty-value caching for low-CPU Win32 GDI updates. }
  TFrameInspector = class(TPanel)
  private
    FDpi: TDpiContext;
    FController: TInputController;
    FUnitSpecs: TUnitSpecArray;

    FSelectedUnitIdx: Integer;
    FLastSnapshot: TSimStateSnapshot;
    FHasSnapshot: Boolean;
    FCurrentUnitType: TUnitType;
    FHasCurrentSpec: Boolean;
    FCurrentSpec: TUnitSpec;

    // Header & Unit Identity
    FLblSectionTitle: TLabel;
    FLblUnitID: TLabel;
    FLblUnitName: TLabel;
    FLblUnitMeta: TLabel;
    FPnlStatusPill: TPanel;

    // Health & Optional Tank Level Bar
    FLblHealthCap: TLabel;
    FLblHealthVal: TLabel;
    FBarHealth: TScadaGaugeBar;

    FLblExtraBarCap: TLabel;
    FLblExtraBarVal: TLabel;
    FBarExtra: TScadaGaugeBar;

    // 4-Tile Live Telemetry Grid (2x2)
    FPnlTile1, FPnlTile2, FPnlTile3, FPnlTile4: TPanel;
    FLblT1Cap, FLblT1Val, FLblT1Sub: TLabel;
    FLblT2Cap, FLblT2Val, FLblT2Sub: TLabel;
    FLblT3Cap, FLblT3Val, FLblT3Sub: TLabel;
    FLblT4Cap, FLblT4Val, FLblT4Sub: TLabel;

    // Fault / Diagnostic Alert Banner
    FPnlFaultBanner: TPanel;
    FLblFaultText: TLabel;

    // Operator Setpoint Control Group (Furnace Temp / Valve Opening)
    FPnlControlBox: TPanel;
    FLblCtrlTitle: TLabel;
    FLblCtrlValue: TLabel;
    FBtnStepDown: TScadaHeaderBtn;
    FBtnStepUp: TScadaHeaderBtn;
    FSlider: TScadaSlider;

    // Operator Action Buttons
    FBtnPower: TScadaHeaderBtn;
    FBtnBackup: TScadaHeaderBtn;
    FBtnMaint: TScadaHeaderBtn;
    FBtnCalib: TScadaHeaderBtn;

    // Bottom Plant Incidents / Contract Summary Card
    FPnlIncidentsBox: TPanel;
    FLblIncTitle: TLabel;
    FLblIncLines: array[0..3] of TLabel;

    // Dirty-state cache to prevent redundant GDI updates
    FCachedUnitIdx: Integer;
    FCachedTemp10: Integer;
    FCachedPress100: Integer;
    FCachedFlow: Integer;
    FCachedHealth: Integer;
    FCachedLevel10: Integer;
    FCachedTarget10: Integer;
    FCachedValve: Integer;
    FCachedRPM: Integer;
    FCachedQuality10: Integer;
    FCachedFlare100: Integer;
    FCachedEff: Integer;
    FCachedFlagsMask: LongWord;
    FCachedAlarm: TAlarmLevel;
    FCachedMaintMin: Integer;
    FCachedEventHash: LongWord;
    FCachedESD: Boolean;

    function CreateLabel(AParent: TWinControl; const ACaption: string;
      AFontSize: Integer; ABold: Boolean; AColor: TColor): TLabel;
    function CreateTile(out ACap, AVal, ASub: TLabel): TPanel;
    procedure BuildControls;
    procedure LayoutControls;
    procedure ResetDirtyCache;
    procedure ResolveSelectedSpec;

    procedure UpdateOverviewMode(const ASnapshot: TSimStateSnapshot);
    procedure UpdateUnitMode(const ASnapshot: TSimStateSnapshot;
      const ASt: TUnitState);
    procedure UpdateIncidentsCard(const ASnapshot: TSimStateSnapshot);
    procedure ApplySetpointCommand(AValue: Double);

    procedure HandleSliderChanged(Sender: TObject; AValue: Double;
      AIsFinal: Boolean);
    procedure HandleStepClick(Sender: TObject);
    procedure HandlePowerClick(Sender: TObject);
    procedure HandleBackupClick(Sender: TObject);
    procedure HandleMaintClick(Sender: TObject);
    procedure HandleCalibClick(Sender: TObject);
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;

    { Binds the shared input controller for posting simulation commands. }
    procedure BindController(AController: TInputController);

    { Provides static unit specifications (min/max limits, maintenance cost, etc.). }
    procedure SetUnitSpecs(const ASpecs: TUnitSpecArray);

    { Selects a unit index to inspect (-1 displays plant overview mode). }
    procedure SelectUnit(AUnitIndex: Integer);

    { Updates all inspector telemetry and controls from the latest snapshot. }
    procedure UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot);

    { Applies DPI scaling via TDpiContext and re-computes internal geometry. }
    procedure ApplyDPI(ANewDPI: Integer = 0);

    property SelectedUnitIndex: Integer read FSelectedUnitIdx write SelectUnit;
  end;

implementation

{ TScadaGaugeBar }

constructor TScadaGaugeBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FValuePct := 0.0;
  FBarColor := CL_UI_STATUS_NORMAL;
  FTextOverlay := '';
  Font.Name := 'Segoe UI';
  Font.Size := 7;
  Font.Style := [fsBold];
  Font.Color := CL_UI_TEXT_PRIMARY;
end;

procedure TScadaGaugeBar.SetValuePct(AValue: Single);
var
  Clamped: Single;
begin
  Clamped := EnsureRange(AValue, 0.0, 100.0);
  if Abs(FValuePct - Clamped) < 0.25 then
    Exit;
  FValuePct := Clamped;
  Invalidate;
end;

procedure TScadaGaugeBar.SetBarColor(AValue: TColor);
begin
  if FBarColor = AValue then
    Exit;
  FBarColor := AValue;
  Invalidate;
end;

procedure TScadaGaugeBar.SetTextOverlay(const AValue: string);
begin
  if FTextOverlay = AValue then
    Exit;
  FTextOverlay := AValue;
  Invalidate;
end;

procedure TScadaGaugeBar.Paint;
var
  R: TRect;
  FillW: Integer;
  Ext: TSize;
begin
  R := ClientRect;
  if (R.Right <= 0) or (R.Bottom <= 0) then
    Exit;

  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := CL_UI_INPUT_BG;
  Canvas.FillRect(R);

  FillW := Round((R.Right - 2) * (FValuePct * 0.01));
  if FillW > 0 then
  begin
    Canvas.Brush.Color := FBarColor;
    Canvas.FillRect(Rect(1, 1, 1 + FillW, R.Bottom - 1));
  end;

  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Brush.Style := bsClear;
  Canvas.Rectangle(0, 0, R.Right, R.Bottom);

  if FTextOverlay <> '' then
  begin
    Canvas.Font.Assign(Font);
    Canvas.Brush.Style := bsClear;
    Ext := Canvas.TextExtent(FTextOverlay);
    Canvas.TextOut((R.Right - Ext.cx) div 2, (R.Bottom - Ext.cy) div 2, FTextOverlay);
  end;
end;

{ TScadaSlider }

constructor TScadaSlider.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FMinVal := 0.0;
  FMaxVal := 100.0;
  FValue := 50.0;
  FStep := 1.0;
  FAccentColor := CL_UI_ACCENT_CYAN;
  FIsDragging := False;
  FHovered := False;
  Cursor := crHandPoint;
end;

function TScadaSlider.Quantize(AVal: Double): Double;
var
  Clamped: Double;
begin
  Clamped := EnsureRange(AVal, FMinVal, FMaxVal);
  if FStep > 0.0 then
    Result := EnsureRange(FMinVal + Round((Clamped - FMinVal) / FStep) * FStep, FMinVal, FMaxVal)
  else
    Result := Clamped;
end;

function TScadaSlider.XToValue(AX: Integer): Double;
var
  Pad, TrackW: Integer;
  FracPos: Double;
begin
  Pad := 8;
  TrackW := Max(1, ClientWidth - (Pad * 2));
  FracPos := EnsureRange((AX - Pad) / TrackW, 0.0, 1.0);
  Result := Quantize(FMinVal + FracPos * (FMaxVal - FMinVal));
end;

procedure TScadaSlider.SetRange(AMin, AMax, AStep: Double);
begin
  if AMax <= AMin then
    AMax := AMin + 1.0;
  FMinVal := AMin;
  FMaxVal := AMax;
  FStep := Max(0.1, AStep);
  FValue := Quantize(FValue);
  Invalidate;
end;

procedure TScadaSlider.SetValueSilent(AVal: Double);
var
  Q: Double;
begin
  Q := Quantize(AVal);
  if Abs(Q - FValue) < 0.001 then
    Exit;
  FValue := Q;
  Invalidate;
end;

procedure TScadaSlider.Configure(AMin, AMax, AStep: Double; AAccent: TColor);
begin
  FAccentColor := AAccent;
  SetRange(AMin, AMax, AStep);
end;

procedure TScadaSlider.SyncExternalValue(AVal: Double);
begin
  if not FIsDragging then
    SetValueSilent(AVal);
end;

procedure TScadaSlider.Nudge(ADelta: Double);
var
  NewVal: Double;
begin
  if not Enabled then
    Exit;
  NewVal := Quantize(FValue + ADelta);
  if Abs(NewVal - FValue) >= 0.001 then
  begin
    FValue := NewVal;
    Invalidate;
    if Assigned(FOnValueChanged) then
      FOnValueChanged(Self, FValue, True);
  end;
end;

procedure TScadaSlider.ApplyMouseX(AX: Integer; AIsFinal: Boolean);
var
  NewVal: Double;
  AChanged: Boolean;
begin
  NewVal := XToValue(AX);
  AChanged := Abs(NewVal - FValue) >= 0.001;
  if AChanged then
  begin
    FValue := NewVal;
    Invalidate;
  end;
  if (AChanged or AIsFinal) and Assigned(FOnValueChanged) then
    FOnValueChanged(Self, FValue, AIsFinal);
end;

procedure TScadaSlider.MouseEnter;
begin
  inherited MouseEnter;
  FHovered := True;
  Invalidate;
end;

procedure TScadaSlider.MouseLeave;
begin
  inherited MouseLeave;
  FHovered := False;
  Invalidate;
end;

procedure TScadaSlider.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button = mbLeft) and Enabled then
  begin
    FIsDragging := True;
    ApplyMouseX(X, False);
  end;
end;

procedure TScadaSlider.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if FIsDragging and Enabled then
    ApplyMouseX(X, False);
end;

procedure TScadaSlider.MouseUp(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if FIsDragging and (Button = mbLeft) then
  begin
    FIsDragging := False;
    if Enabled then
      ApplyMouseX(X, True);
    Invalidate;
  end;
end;

procedure TScadaSlider.Paint;
var
  R: TRect;
  Pad, TrackY, TrackH, TrackW, KnobX, KnobW, KnobH: Integer;
  FracPos: Double;
  ActiveCol, KnobCol: TColor;
begin
  R := ClientRect;
  if (R.Right <= 0) or (R.Bottom <= 0) then
    Exit;

  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := CL_UI_CARD_BG;
  Canvas.FillRect(R);

  Pad := 8;
  TrackH := 6;
  TrackY := (R.Bottom - TrackH) div 2;
  TrackW := Max(1, R.Right - (Pad * 2));

  if FMaxVal > FMinVal then
    FracPos := EnsureRange((FValue - FMinVal) / (FMaxVal - FMinVal), 0.0, 1.0)
  else
    FracPos := 0.0;

  KnobX := Pad + Round(TrackW * FracPos);
  if Enabled then
    ActiveCol := FAccentColor
  else
    ActiveCol := CL_UI_STATUS_OFFLINE;

  // Recessed track background
  Canvas.Brush.Color := CL_UI_INPUT_BG;
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Rectangle(Pad, TrackY, Pad + TrackW, TrackY + TrackH);

  // Active filled portion
  if KnobX > Pad + 1 then
  begin
    Canvas.Brush.Color := ActiveCol;
    Canvas.FillRect(Rect(Pad + 1, TrackY + 1, KnobX, TrackY + TrackH - 1));
  end;

  // Industrial thumb slider block
  KnobW := 10;
  KnobH := Min(R.Bottom - 4, 16);
  if not Enabled then
    KnobCol := CL_UI_STATUS_OFFLINE
  else if FIsDragging or FHovered then
    KnobCol := CL_UI_TEXT_PRIMARY
  else
    KnobCol := ActiveCol;

  Canvas.Brush.Color := KnobCol;
  Canvas.Pen.Color := CL_UI_BG_DARK;
  Canvas.Rectangle(
    KnobX - (KnobW div 2),
    (R.Bottom - KnobH) div 2,
    KnobX + (KnobW div 2),
    (R.Bottom + KnobH) div 2);
end;

{ TFrameInspector }

constructor TFrameInspector.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FDpi.Init(DESIGN_DPI);
  FController := nil;
  FUnitSpecs := nil;
  FSelectedUnitIdx := -1;
  FHasSnapshot := False;
  FCurrentUnitType := Default(TUnitType);
  FHasCurrentSpec := False;

  Align := alRight;
  Width := INSPECTOR_BASE_WIDTH;
  Constraints.MinWidth := 250;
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

procedure TFrameInspector.ResetDirtyCache;
begin
  FCachedUnitIdx := -2;
  FCachedTemp10 := Low(Integer);
  FCachedPress100 := Low(Integer);
  FCachedFlow := Low(Integer);
  FCachedHealth := -1;
  FCachedLevel10 := -1;
  FCachedTarget10 := Low(Integer);
  FCachedValve := -1;
  FCachedRPM := -1;
  FCachedQuality10 := -1;
  FCachedFlare100 := -1;
  FCachedEff := -1;
  FCachedFlagsMask := $FFFFFFFF;
  FCachedAlarm := High(TAlarmLevel);
  FCachedMaintMin := -1;
  FCachedEventHash := $FFFFFFFF;
  FCachedESD := False;
end;

function TFrameInspector.CreateLabel(AParent: TWinControl;
  const ACaption: string; AFontSize: Integer; ABold: Boolean;
  AColor: TColor): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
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

function TFrameInspector.CreateTile(out ACap, AVal, ASub: TLabel): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := Self;
  Result.BevelOuter := bvNone;
  Result.Color := CL_UI_CARD_BG;
  Result.Caption := '';
  Result.ParentBackground := False;
  Result.ParentColor := False;

  ACap := CreateLabel(Result, '--', 7, True, CL_UI_TEXT_DIM);
  AVal := CreateLabel(Result, '--', 11, True, CL_UI_TEXT_PRIMARY);
  ASub := CreateLabel(Result, '', 7, False, CL_UI_TEXT_SECONDARY);
end;

procedure TFrameInspector.BuildControls;
var
  I: Integer;
begin
  DisableAutoSizing;
  try
    // 1. Header Identity
    FLblSectionTitle := CreateLabel(Self, 'UNIT INSPECTOR', 7, True, CL_UI_TEXT_DIM);
    FLblUnitID   := CreateLabel(Self, 'PLANT OVERVIEW', 12, True, CL_UI_ACCENT_CYAN);
    FLblUnitName := CreateLabel(Self, 'Click any unit on P&ID to control', 9, False, CL_UI_TEXT_PRIMARY);
    FLblUnitMeta := CreateLabel(Self, 'Atmospheric Distillation Unit (MVP)', 8, False, CL_UI_TEXT_SECONDARY);

    FPnlStatusPill := TPanel.Create(Self);
    FPnlStatusPill.Parent := Self;
    FPnlStatusPill.BevelOuter := bvNone;
    FPnlStatusPill.Color := $0022421A;
    FPnlStatusPill.Caption := 'NOMINAL';
    FPnlStatusPill.Font.Name := 'Segoe UI';
    FPnlStatusPill.Font.Size := 8;
    FPnlStatusPill.Font.Style := [fsBold];
    FPnlStatusPill.Font.Color := CL_UI_STATUS_NORMAL;
    FPnlStatusPill.ParentBackground := False;
    FPnlStatusPill.ParentColor := False;

    // 2. Health & Secondary Progress Bars
    FLblHealthCap := CreateLabel(Self, 'EQUIPMENT INTEGRITY', 7, True, CL_UI_TEXT_DIM);
    FLblHealthVal := CreateLabel(Self, '100%', 8, True, CL_UI_STATUS_NORMAL);
    FLblHealthVal.Alignment := taRightJustify;
    FBarHealth := TScadaGaugeBar.Create(Self);
    FBarHealth.Parent := Self;
    FBarHealth.ValuePct := 100.0;

    FLblExtraBarCap := CreateLabel(Self, 'TANK LEVEL', 7, True, CL_UI_TEXT_DIM);
    FLblExtraBarVal := CreateLabel(Self, '0%', 8, True, CL_UI_TEXT_PRIMARY);
    FLblExtraBarVal.Alignment := taRightJustify;
    FBarExtra := TScadaGaugeBar.Create(Self);
    FBarExtra.Parent := Self;

    // 3. 2x2 Telemetry Grid
    FPnlTile1 := CreateTile(FLblT1Cap, FLblT1Val, FLblT1Sub);
    FPnlTile2 := CreateTile(FLblT2Cap, FLblT2Val, FLblT2Sub);
    FPnlTile3 := CreateTile(FLblT3Cap, FLblT3Val, FLblT3Sub);
    FPnlTile4 := CreateTile(FLblT4Cap, FLblT4Val, FLblT4Sub);

    // 4. Diagnostic Fault Banner
    FPnlFaultBanner := TPanel.Create(Self);
    FPnlFaultBanner.Parent := Self;
    FPnlFaultBanner.BevelOuter := bvNone;
    FPnlFaultBanner.Color := $001C1C48;
    FPnlFaultBanner.Caption := '';
    FPnlFaultBanner.ParentBackground := False;
    FPnlFaultBanner.ParentColor := False;
    FPnlFaultBanner.Visible := False;
    FLblFaultText := CreateLabel(FPnlFaultBanner, '', 8, True, CL_UI_STATUS_WARNING);
    FLblFaultText.WordWrap := True;

    // 5. Operator Setpoint Slider Card
    FPnlControlBox := TPanel.Create(Self);
    FPnlControlBox.Parent := Self;
    FPnlControlBox.BevelOuter := bvNone;
    FPnlControlBox.Color := CL_UI_CARD_BG;
    FPnlControlBox.Caption := '';
    FPnlControlBox.ParentBackground := False;
    FPnlControlBox.ParentColor := False;

    FLblCtrlTitle := CreateLabel(FPnlControlBox, 'SETPOINT CONTROL', 7, True, CL_UI_TEXT_DIM);
    FLblCtrlValue := CreateLabel(FPnlControlBox, '--', 9, True, CL_UI_ACCENT_CYAN);
    FLblCtrlValue.Alignment := taRightJustify;

    FBtnStepDown := TScadaHeaderBtn.Create(Self);
    FBtnStepDown.Parent := FPnlControlBox;
    FBtnStepDown.Caption := '-';
    FBtnStepDown.Tag := -1;
    FBtnStepDown.OnClick := @HandleStepClick;

    FBtnStepUp := TScadaHeaderBtn.Create(Self);
    FBtnStepUp.Parent := FPnlControlBox;
    FBtnStepUp.Caption := '+';
    FBtnStepUp.Tag := 1;
    FBtnStepUp.OnClick := @HandleStepClick;

    FSlider := TScadaSlider.Create(Self);
    FSlider.Parent := FPnlControlBox;
    FSlider.OnValueChanged := @HandleSliderChanged;

    // 6. Operator Action Buttons (2x2)
    FBtnPower := TScadaHeaderBtn.Create(Self);
    FBtnPower.Parent := Self;
    FBtnPower.Caption := 'STOP UNIT';
    FBtnPower.OnClick := @HandlePowerClick;

    FBtnBackup := TScadaHeaderBtn.Create(Self);
    FBtnBackup.Parent := Self;
    FBtnBackup.Caption := 'BACKUP PUMP';
    FBtnBackup.OnClick := @HandleBackupClick;

    FBtnMaint := TScadaHeaderBtn.Create(Self);
    FBtnMaint.Parent := Self;
    FBtnMaint.Caption := 'MAINTENANCE';
    FBtnMaint.AccentColor := CL_UI_STATUS_MAINT;
    FBtnMaint.OnClick := @HandleMaintClick;

    FBtnCalib := TScadaHeaderBtn.Create(Self);
    FBtnCalib.Parent := Self;
    FBtnCalib.Caption := 'CALIBRATE';
    FBtnCalib.AccentColor := CL_UI_STATUS_WARNING;
    FBtnCalib.OnClick := @HandleCalibClick;

    // 7. Bottom Active Plant Incidents Summary
    FPnlIncidentsBox := TPanel.Create(Self);
    FPnlIncidentsBox.Parent := Self;
    FPnlIncidentsBox.BevelOuter := bvNone;
    FPnlIncidentsBox.Color := CL_UI_CARD_BG;
    FPnlIncidentsBox.Caption := '';
    FPnlIncidentsBox.ParentBackground := False;
    FPnlIncidentsBox.ParentColor := False;

    FLblIncTitle := CreateLabel(FPnlIncidentsBox, 'ACTIVE PLANT INCIDENTS', 7, True, CL_UI_TEXT_DIM);
    for I := 0 to High(FLblIncLines) do
      FLblIncLines[I] := CreateLabel(FPnlIncidentsBox, '', 8, False, CL_UI_TEXT_SECONDARY);
  finally
    EnableAutoSizing;
  end;
end;

procedure TFrameInspector.LayoutControls;
var
  Pad, W, ContentW, Y, Gap, HalfW, TileH, BtnH, PillW, StepW, IncH, I: Integer;
  ShowExtraBar, ShowSlider, ShowActions: Boolean;

  procedure LayoutTile(APnl: TPanel; ACap, AVal, ASub: TLabel;
    ALeft, ATop, AWidth, AHeight: Integer);
  begin
    APnl.SetBounds(ALeft, ATop, AWidth, AHeight);
    ACap.SetBounds(FDpi.S(8), FDpi.S(5), AWidth - FDpi.S(16), FDpi.S(12));
    AVal.SetBounds(FDpi.S(8), FDpi.S(18), AWidth - FDpi.S(16), FDpi.S(20));
    ASub.SetBounds(FDpi.S(8), FDpi.S(39), AWidth - FDpi.S(16), FDpi.S(13));
  end;

begin
  W := ClientWidth;
  if (W <= 20) or (FLblSectionTitle = nil) then
    Exit;

  Pad := FDpi.S(12);
  Gap := FDpi.S(8);
  ContentW := W - (Pad * 2);
  HalfW := (ContentW - Gap) div 2;
  Y := FDpi.S(10);

  // 1. Header Identity & Status Pill
  PillW := FDpi.S(76);
  FLblSectionTitle.SetBounds(Pad, Y, ContentW - PillW - Gap, FDpi.S(13));
  FPnlStatusPill.SetBounds(Pad + ContentW - PillW, Y, PillW, FDpi.S(24));
  Inc(Y, FDpi.S(14));

  FLblUnitID.SetBounds(Pad, Y, ContentW - PillW - Gap, FDpi.S(22));
  Inc(Y, FDpi.S(22));

  FLblUnitName.SetBounds(Pad, Y, ContentW, FDpi.S(16));
  Inc(Y, FDpi.S(16));

  FLblUnitMeta.SetBounds(Pad, Y, ContentW, FDpi.S(14));
  Inc(Y, FDpi.S(20));

  // 2. Primary Health / HSE Bar
  FLblHealthCap.SetBounds(Pad, Y, ContentW - FDpi.S(56), FDpi.S(13));
  FLblHealthVal.SetBounds(Pad + ContentW - FDpi.S(56), Y, FDpi.S(56), FDpi.S(13));
  Inc(Y, FDpi.S(15));
  FBarHealth.SetBounds(Pad, Y, ContentW, FDpi.S(10));
  Inc(Y, FDpi.S(16));

  // 3. Secondary Bar (Storage Tank Level or Contract Progress in Overview)
  ShowExtraBar := (FSelectedUnitIdx < 0) or (FCurrentUnitType = utStorageTank);
  FLblExtraBarCap.Visible := ShowExtraBar;
  FLblExtraBarVal.Visible := ShowExtraBar;
  FBarExtra.Visible := ShowExtraBar;

  if ShowExtraBar then
  begin
    FLblExtraBarCap.SetBounds(Pad, Y, ContentW - FDpi.S(70), FDpi.S(13));
    FLblExtraBarVal.SetBounds(Pad + ContentW - FDpi.S(70), Y, FDpi.S(70), FDpi.S(13));
    Inc(Y, FDpi.S(15));
    FBarExtra.SetBounds(Pad, Y, ContentW, FDpi.S(12));
    Inc(Y, FDpi.S(18));
  end;

  // 4. 2x2 Telemetry Grid
  TileH := FDpi.S(56);
  LayoutTile(FPnlTile1, FLblT1Cap, FLblT1Val, FLblT1Sub, Pad, Y, HalfW, TileH);
  LayoutTile(FPnlTile2, FLblT2Cap, FLblT2Val, FLblT2Sub, Pad + HalfW + Gap, Y, ContentW - HalfW - Gap, TileH);
  Inc(Y, TileH + Gap);

  LayoutTile(FPnlTile3, FLblT3Cap, FLblT3Val, FLblT3Sub, Pad, Y, HalfW, TileH);
  LayoutTile(FPnlTile4, FLblT4Cap, FLblT4Val, FLblT4Sub, Pad + HalfW + Gap, Y, ContentW - HalfW - Gap, TileH);
  Inc(Y, TileH + Gap);

  // 5. Diagnostic Fault Banner (shown dynamically when active)
  if FPnlFaultBanner.Visible then
  begin
    FPnlFaultBanner.SetBounds(Pad, Y, ContentW, FDpi.S(38));
    FLblFaultText.SetBounds(FDpi.S(8), FDpi.S(5), ContentW - FDpi.S(16), FDpi.S(28));
    Inc(Y, FDpi.S(44));
  end;

  // 6. Setpoint Slider Card (Furnace & Control Valves only)
  ShowSlider := (FSelectedUnitIdx >= 0) and
                (FCurrentUnitType in [utFurnace, utControlValve]);
  FPnlControlBox.Visible := ShowSlider;

  if ShowSlider then
  begin
    FPnlControlBox.SetBounds(Pad, Y, ContentW, FDpi.S(58));
    FLblCtrlTitle.SetBounds(FDpi.S(8), FDpi.S(6), ContentW - FDpi.S(88), FDpi.S(14));
    FLblCtrlValue.SetBounds(ContentW - FDpi.S(84), FDpi.S(5), FDpi.S(76), FDpi.S(16));

    StepW := FDpi.S(26);
    FBtnStepDown.SetBounds(FDpi.S(8), FDpi.S(26), StepW, FDpi.S(24));
    FBtnStepUp.SetBounds(ContentW - FDpi.S(8) - StepW, FDpi.S(26), StepW, FDpi.S(24));
    FSlider.SetBounds(
      FDpi.S(12) + StepW, FDpi.S(26),
      ContentW - (FDpi.S(24) + StepW * 2), FDpi.S(24));

    Inc(Y, FDpi.S(66));
  end;

  // 7. Operator Action Buttons (2x2 grid when a unit is selected)
  ShowActions := FSelectedUnitIdx >= 0;
  FBtnPower.Visible := ShowActions;
  FBtnBackup.Visible := ShowActions;
  FBtnMaint.Visible := ShowActions;
  FBtnCalib.Visible := ShowActions;

  if ShowActions then
  begin
    BtnH := FDpi.S(30);
    FBtnPower.SetBounds(Pad, Y, HalfW, BtnH);
    FBtnBackup.SetBounds(Pad + HalfW + Gap, Y, ContentW - HalfW - Gap, BtnH);
    Inc(Y, BtnH + Gap);

    FBtnMaint.SetBounds(Pad, Y, HalfW, BtnH);
    FBtnCalib.SetBounds(Pad + HalfW + Gap, Y, ContentW - HalfW - Gap, BtnH);
    Inc(Y, BtnH + FDpi.S(12));
  end;

  // 8. Active Plant Incidents Card anchored cleanly into remaining space
  IncH := Max(FDpi.S(88), ClientHeight - Y - Pad);
  FPnlIncidentsBox.SetBounds(Pad, Y, ContentW, IncH);
  FLblIncTitle.SetBounds(FDpi.S(8), FDpi.S(6), ContentW - FDpi.S(16), FDpi.S(14));

  for I := 0 to High(FLblIncLines) do
    FLblIncLines[I].SetBounds(
      FDpi.S(8),
      FDpi.S(24 + I * 16),
      ContentW - FDpi.S(16),
      FDpi.S(15));
end;

procedure TFrameInspector.Paint;
begin
  inherited Paint;
  // Crisp left SCADA panel divider
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Line(0, 0, 0, ClientHeight);
end;

procedure TFrameInspector.Resize;
begin
  inherited Resize;
  LayoutControls;
end;

procedure TFrameInspector.BindController(AController: TInputController);
begin
  FController := AController;
end;

procedure TFrameInspector.SetUnitSpecs(const ASpecs: TUnitSpecArray);
var
  I: Integer;
begin
  SetLength(FUnitSpecs, Length(ASpecs));
  for I := 0 to High(ASpecs) do
    FUnitSpecs[I] := ASpecs[I];
  ResolveSelectedSpec;
  ResetDirtyCache;
end;

procedure TFrameInspector.ResolveSelectedSpec;
begin
  FHasCurrentSpec := False;
  FCurrentSpec := Default(TUnitSpec);
  FCurrentUnitType := Default(TUnitType);

  if (FSelectedUnitIdx >= 0) and (FSelectedUnitIdx <= High(FUnitSpecs)) then
  begin
    FCurrentSpec := FUnitSpecs[FSelectedUnitIdx];
    FCurrentUnitType := FCurrentSpec.UnitType;
    FHasCurrentSpec := True;
  end
  else if FHasSnapshot and (FSelectedUnitIdx >= 0) and
          (FSelectedUnitIdx < FLastSnapshot.UnitCount) then
    FCurrentUnitType := FLastSnapshot.Units[FSelectedUnitIdx].UnitType;
end;

procedure TFrameInspector.SelectUnit(AUnitIndex: Integer);
begin
  if AUnitIndex < 0 then
    AUnitIndex := -1;

  if FSelectedUnitIdx = AUnitIndex then
    Exit;

  FSelectedUnitIdx := AUnitIndex;
  ResolveSelectedSpec;
  ResetDirtyCache;

  // Configure slider range immediately upon switching to Furnace or Valve
  if FSelectedUnitIdx >= 0 then
  begin
    if FCurrentUnitType = utFurnace then
    begin
      if FHasCurrentSpec then
        FSlider.Configure(FCurrentSpec.MinTargetTempC, FCurrentSpec.MaxTargetTempC, 1.0, CL_CHART_TEMP)
      else
        FSlider.Configure(FURNACE_MIN_TEMP_C, FURNACE_MAX_TEMP_C, 1.0, CL_CHART_TEMP);
    end
    else if FCurrentUnitType = utControlValve then
      FSlider.Configure(0.0, 100.0, 1.0, CL_UI_ACCENT_CYAN);
  end;

  LayoutControls;
  if FHasSnapshot then
    UpdateFromSnapshot(FLastSnapshot);
end;

procedure TFrameInspector.ApplyDPI(ANewDPI: Integer);
begin
  if FDpi.ApplyTo(Self, ANewDPI, True) then
    Width := FDpi.S(INSPECTOR_BASE_WIDTH);
  LayoutControls;
end;

procedure TFrameInspector.ApplySetpointCommand(AValue: Double);
var
  UnitID: TShortID;
begin
  if (FController = nil) or (FSelectedUnitIdx < 0) then
    Exit;

  if FHasCurrentSpec then
    UnitID := FCurrentSpec.UnitID
  else if FHasSnapshot and (FSelectedUnitIdx < FLastSnapshot.UnitCount) then
    UnitID := FLastSnapshot.Units[FSelectedUnitIdx].UnitID
  else
    Exit;

  if FCurrentUnitType = utFurnace then
  begin
    FLblCtrlValue.Caption := Format('%.0f°C', [AValue]);
    FController.RequestFurnaceTemp(FSelectedUnitIdx, UnitID, AValue);
  end
  else if FCurrentUnitType = utControlValve then
  begin
    FLblCtrlValue.Caption := Format('%.0f%%', [AValue]);
    FController.RequestValveOpening(FSelectedUnitIdx, UnitID, AValue);
  end;
end;

procedure TFrameInspector.HandleSliderChanged(Sender: TObject; AValue: Double;
  AIsFinal: Boolean);
begin
  ApplySetpointCommand(AValue);
end;

procedure TFrameInspector.HandleStepClick(Sender: TObject);
var
  Dir, StepDelta: Double;
begin
  if not (Sender is TComponent) then
    Exit;
  Dir := TComponent(Sender).Tag;
  if FCurrentUnitType = utFurnace then
    StepDelta := 5.0 * Dir
  else
    StepDelta := 5.0 * Dir;
  FSlider.Nudge(StepDelta);
end;

procedure TFrameInspector.HandlePowerClick(Sender: TObject);
var
  St: TUnitState;
begin
  if (FController = nil) or (not FHasSnapshot) or
     (FSelectedUnitIdx < 0) or (FSelectedUnitIdx >= FLastSnapshot.UnitCount) then
    Exit;

  St := FLastSnapshot.Units[FSelectedUnitIdx];
  FController.RequestToggleUnitPower(FSelectedUnitIdx, St.UnitID, not St.IsRunning);
end;

procedure TFrameInspector.HandleBackupClick(Sender: TObject);
var
  St: TUnitState;
begin
  if (FController = nil) or (not FHasSnapshot) or
     (FSelectedUnitIdx < 0) or (FSelectedUnitIdx >= FLastSnapshot.UnitCount) then
    Exit;

  St := FLastSnapshot.Units[FSelectedUnitIdx];
  FController.RequestToggleBackupPump(FSelectedUnitIdx, St.UnitID, not St.BackupEngaged);
end;

procedure TFrameInspector.HandleMaintClick(Sender: TObject);
var
  St: TUnitState;
begin
  if (FController = nil) or (not FHasSnapshot) or
     (FSelectedUnitIdx < 0) or (FSelectedUnitIdx >= FLastSnapshot.UnitCount) then
    Exit;

  St := FLastSnapshot.Units[FSelectedUnitIdx];
  FController.RequestDispatchMaintenance(FSelectedUnitIdx, St.UnitID);
end;

procedure TFrameInspector.HandleCalibClick(Sender: TObject);
var
  St: TUnitState;
begin
  if (FController = nil) or (not FHasSnapshot) or
     (FSelectedUnitIdx < 0) or (FSelectedUnitIdx >= FLastSnapshot.UnitCount) then
    Exit;

  St := FLastSnapshot.Units[FSelectedUnitIdx];
  FController.RequestCalibrateSensor(FSelectedUnitIdx, St.UnitID);
end;

procedure TFrameInspector.UpdateOverviewMode(const ASnapshot: TSimStateSnapshot);
var
  HSEVal, ProdVal, PowerVal, DelivPct: Integer;
  SumHealth: Double;
  I, OnlineCnt: Integer;
  AvgHealth: Integer;
begin
  if FCachedUnitIdx <> -1 then
  begin
    FCachedUnitIdx := -1;
    FLblSectionTitle.Caption := 'REFINERY OVERVIEW';
    FLblUnitID.Caption := 'PLANT STATUS';
    FLblUnitName.Caption := 'Select any unit on P&ID to inspect';
    FLblUnitMeta.Caption := 'Shortcuts: [Tab] Cycle  [T] Therm  [P] Press';

    FLblHealthCap.Caption := 'AVERAGE FLEET INTEGRITY';
    FLblExtraBarCap.Caption := 'CONTRACT COMPLETION';
    FLblT1Cap.Caption := 'TOTAL THROUGHPUT';
    FLblT2Cap.Caption := 'ELECTRICAL LOAD';
    FLblT3Cap.Caption := 'HSE COMPLIANCE';
    FLblT4Cap.Caption := 'UNITS ONLINE';

    FPnlFaultBanner.Visible := False;
    LayoutControls;
  end;

  // Compute average equipment health and online unit count
  SumHealth := 0.0;
  OnlineCnt := 0;
  for I := 0 to ASnapshot.UnitCount - 1 do
  begin
    SumHealth := SumHealth + ASnapshot.Units[I].HealthPct;
    if ASnapshot.Units[I].IsRunning then
      Inc(OnlineCnt);
  end;
  if ASnapshot.UnitCount > 0 then
    AvgHealth := Round(SumHealth / ASnapshot.UnitCount)
  else
    AvgHealth := 100;

  if AvgHealth <> FCachedHealth then
  begin
    FCachedHealth := AvgHealth;
    FLblHealthVal.Caption := Format('%d%%', [AvgHealth]);
    FLblHealthVal.Font.Color := GetHealthColorLCL(AvgHealth);
    FBarHealth.ValuePct := AvgHealth;
    FBarHealth.BarColor := GetHealthColorLCL(AvgHealth);
  end;

  // Active contract bar
  if ASnapshot.HasActiveContract and (ASnapshot.ActiveContract.TargetBBL > 0.0) then
  begin
    DelivPct := Round(EnsureRange(
      (ASnapshot.ActiveContract.DeliveredBBL / ASnapshot.ActiveContract.TargetBBL) * 100.0,
      0.0, 100.0));
    if DelivPct <> FCachedLevel10 then
    begin
      FCachedLevel10 := DelivPct;
      FLblExtraBarCap.Caption := Format('CONTRACT %s (%s)',
        [string(ASnapshot.ActiveContract.Code),
         ProductTypeToStr(ASnapshot.ActiveContract.Product)]);
      FLblExtraBarVal.Caption := Format('%d%%', [DelivPct]);
      FBarExtra.ValuePct := DelivPct;
      FBarExtra.BarColor := GetProductColorLCL(ASnapshot.ActiveContract.Product);
      FBarExtra.TextOverlay := Format('%.0f / %.0f bbl',
        [ASnapshot.ActiveContract.DeliveredBBL, ASnapshot.ActiveContract.TargetBBL]);
    end;
  end
  else if FCachedLevel10 <> -99 then
  begin
    FCachedLevel10 := -99;
    FLblExtraBarCap.Caption := 'CONTRACT STATUS';
    FLblExtraBarVal.Caption := 'DONE';
    FBarExtra.ValuePct := 100.0;
    FBarExtra.BarColor := CL_UI_STATUS_NORMAL;
    FBarExtra.TextOverlay := 'All Contracts Fulfilled';
  end;

  // Status Pill
  if (ASnapshot.GlobalAlarm <> FCachedAlarm) or (ASnapshot.IsESDActive <> FCachedESD) then
  begin
    FCachedAlarm := ASnapshot.GlobalAlarm;
    FCachedESD := ASnapshot.IsESDActive;
    if ASnapshot.IsESDActive then
    begin
      FPnlStatusPill.Caption := 'ESD';
      FPnlStatusPill.Color := CL_UI_STATUS_ESD;
      FPnlStatusPill.Font.Color := CL_UI_TEXT_PRIMARY;
    end
    else
    begin
      case ASnapshot.GlobalAlarm of
        alWarning:
          begin
            FPnlStatusPill.Caption := 'WARNING';
            FPnlStatusPill.Color := $00122E44;
            FPnlStatusPill.Font.Color := CL_UI_STATUS_WARNING;
          end;
        alCritical:
          begin
            FPnlStatusPill.Caption := 'CRITICAL';
            FPnlStatusPill.Color := $001C1C4E;
            FPnlStatusPill.Font.Color := CL_UI_STATUS_CRIT;
          end;
      else
        FPnlStatusPill.Caption := 'NOMINAL';
        FPnlStatusPill.Color := $0022421A;
        FPnlStatusPill.Font.Color := CL_UI_STATUS_NORMAL;
      end;
    end;
  end;

  // KPI Tiles
  ProdVal := Round(ASnapshot.TotalProductionBPD);
  if ProdVal <> FCachedFlow then
  begin
    FCachedFlow := ProdVal;
    FLblT1Val.Caption := FormatFloat('#,##0', ProdVal);
    FLblT1Sub.Caption := 'Barrels / Day';
  end;

  PowerVal := Round(ASnapshot.PowerLoadPct);
  if PowerVal <> FCachedRPM then
  begin
    FCachedRPM := PowerVal;
    FLblT2Val.Caption := Format('%d%%', [PowerVal]);
    if PowerVal > 105 then
      FLblT2Val.Font.Color := CL_UI_STATUS_CRIT
    else if PowerVal > 90 then
      FLblT2Val.Font.Color := CL_UI_STATUS_WARNING
    else
      FLblT2Val.Font.Color := CL_UI_TEXT_PRIMARY;
    FLblT2Sub.Caption := Format('Cap: %.0f%%', [ASnapshot.PowerCapPct]);
  end;

  HSEVal := Round(ASnapshot.HSEScore);
  if HSEVal <> FCachedEff then
  begin
    FCachedEff := HSEVal;
    FLblT3Val.Caption := Format('%d%%', [HSEVal]);
    FLblT3Val.Font.Color := GetHealthColorLCL(HSEVal);
    FLblT3Sub.Caption := 'Regulatory Index';
  end;

  if OnlineCnt <> FCachedValve then
  begin
    FCachedValve := OnlineCnt;
    FLblT4Val.Caption := Format('%d / %d', [OnlineCnt, ASnapshot.UnitCount]);
    FLblT4Sub.Caption := 'Active Units';
  end;
end;

procedure TFrameInspector.UpdateUnitMode(const ASnapshot: TSimStateSnapshot;
  const ASt: TUnitState);
var
  Temp10, Press100, FlowInt, HealthInt, Level10, Target10, ValveInt,
  RPMInt, Qual10, Flare100, EffInt, MaintMin: Integer;
  FlagsMask: LongWord;
  FaultMsg: string;
  NeedRelayout, BannerWasVis: Boolean;
  MaintCost: Double;
begin
  NeedRelayout := False;

  // Unit identity header (only updated when selection switches)
  if FCachedUnitIdx <> FSelectedUnitIdx then
  begin
    FCachedUnitIdx := FSelectedUnitIdx;
    ResolveSelectedSpec;

    FLblSectionTitle.Caption := 'SELECTED EQUIPMENT';
    FLblUnitID.Caption := string(ASt.UnitID);
    FLblUnitName.Caption := string(ASt.UnitName);
    if ASt.Product <> ptNone then
      FLblUnitMeta.Caption := 'Stream: ' + ProductTypeToStr(ASt.Product)
    else
      FLblUnitMeta.Caption := 'Refinery Process Unit';

    FLblHealthCap.Caption := 'EQUIPMENT INTEGRITY';
    FLblExtraBarCap.Caption := 'STORAGE LEVEL';
    FLblT1Cap.Caption := 'TEMPERATURE';
    FLblT2Cap.Caption := 'PRESSURE';
    FLblT3Cap.Caption := 'FLOW RATE';

    case ASt.UnitType of
      utStorageTank:        FLblT4Cap.Caption := 'QUALITY / API';
      utFurnace:            FLblT4Cap.Caption := 'TARGET SETPOINT';
      utDistillationColumn: FLblT4Cap.Caption := 'CUT QUALITY';
      utHeatExchanger:      FLblT4Cap.Caption := 'THERMAL EFF.';
      utControlValve:       FLblT4Cap.Caption := 'VALVE OPENING';
      utPump:               FLblT4Cap.Caption := 'PUMP SPEED';
      utFlareStack:         FLblT4Cap.Caption := 'FLARE BURN';
      utCondenser:          FLblT4Cap.Caption := 'COOLING MODE';
    else
      FLblT4Cap.Caption := 'QUALITY';
    end;

    if ASt.UnitType = utFurnace then
      FLblCtrlTitle.Caption := 'FURNACE TARGET TEMP (°C)'
    else if ASt.UnitType = utControlValve then
      FLblCtrlTitle.Caption := 'VALVE ACTUATOR OPENING (%)';

    if FHasCurrentSpec then
      MaintCost := FCurrentSpec.MaintenanceCostUSD
    else
      MaintCost := 5000.0;
    FBtnMaint.Caption := Format('REPAIR ($%.0fK)', [MaintCost * 0.001]);

    NeedRelayout := True;
  end;

  // Pack boolean flags into a bitmask for fast dirty detection
  FlagsMask :=
    (Ord(ASt.IsRunning)        shl 0) or
    (Ord(ASt.BackupEngaged)    shl 1) or
    (Ord(ASt.IsMaintenance)    shl 2) or
    (Ord(ASt.IsActuatorLocked) shl 3) or
    (Ord(ASt.IsLeaking)        shl 4) or
    (Ord(ASt.IsCavitating)     shl 5) or
    (Ord(ASt.IsSensorDrifting) shl 6) or
    (Ord(ASnapshot.IsESDActive) shl 7);

  // 1. Health Integrity Bar
  HealthInt := Round(ASt.HealthPct);
  if HealthInt <> FCachedHealth then
  begin
    FCachedHealth := HealthInt;
    FLblHealthVal.Caption := Format('%d%%', [HealthInt]);
    FLblHealthVal.Font.Color := GetHealthColorLCL(HealthInt);
    FBarHealth.ValuePct := HealthInt;
    FBarHealth.BarColor := GetHealthColorLCL(HealthInt);
  end;

  // 2. Storage Tank Level Bar
  if ASt.UnitType = utStorageTank then
  begin
    Level10 := Round(ASt.LevelPct * 10.0);
    if Level10 <> FCachedLevel10 then
    begin
      FCachedLevel10 := Level10;
      FLblExtraBarVal.Caption := Format('%.1f%%', [ASt.LevelPct]);
      FBarExtra.ValuePct := ASt.LevelPct;
      if ASt.LevelPct >= TANK_OVERFILL_LIMIT_PCT then
        FBarExtra.BarColor := CL_UI_STATUS_CRIT
      else
        FBarExtra.BarColor := GetProductColorLCL(ASt.Product);
      if FHasCurrentSpec and (FCurrentSpec.CapacityBBL > 0.0) then
        FBarExtra.TextOverlay := Format('%.0f / %.0f bbl', [ASt.VolumeBBL, FCurrentSpec.CapacityBBL])
      else
        FBarExtra.TextOverlay := Format('%.0f bbl', [ASt.VolumeBBL]);
    end;
  end;

  // 3. Telemetry Tiles
  Temp10 := Round(ASt.DisplayTempC * 10.0);
  if Temp10 <> FCachedTemp10 then
  begin
    FCachedTemp10 := Temp10;
    FLblT1Val.Caption := Format('%.1f°C', [ASt.DisplayTempC]);
    if ASt.IsSensorDrifting then
      FLblT1Val.Font.Color := CL_UI_STATUS_WARNING
    else
      FLblT1Val.Font.Color := CL_CHART_TEMP;

    if FHasCurrentSpec then
      FLblT1Sub.Caption := Format('Max: %.0f°C', [FCurrentSpec.MaxTempC])
    else
      FLblT1Sub.Caption := '';
  end;

  Press100 := Round(ASt.DisplayPressureBar * 100.0);
  if Press100 <> FCachedPress100 then
  begin
    FCachedPress100 := Press100;
    FLblT2Val.Caption := Format('%.2f b', [ASt.DisplayPressureBar]);
    if (FHasCurrentSpec) and (ASt.DisplayPressureBar >= FCurrentSpec.WarningPressureBar) then
      FLblT2Val.Font.Color := CL_UI_STATUS_CRIT
    else
      FLblT2Val.Font.Color := CL_CHART_PRESSURE;

    if FHasCurrentSpec then
      FLblT2Sub.Caption := Format('Design: %.1f bar', [FCurrentSpec.DesignPressureBar])
    else
      FLblT2Sub.Caption := '';
  end;

  FlowInt := Round(ASt.CurrentFlowBPH);
  if FlowInt <> FCachedFlow then
  begin
    FCachedFlow := FlowInt;
    FLblT3Val.Caption := FormatFloat('#,##0', FlowInt);
    FLblT3Val.Font.Color := CL_CHART_FLOW;
    FLblT3Sub.Caption := 'BPD Equivalent';
  end;

  // 4th Context-Specific Tile
  case ASt.UnitType of
    utStorageTank:
      begin
        Qual10 := Round(ASt.QualityPct * 10.0);
        if Qual10 <> FCachedQuality10 then
        begin
          FCachedQuality10 := Qual10;
          if ASt.Product = ptCrudeOil then
          begin
            FLblT4Val.Caption := Format('%.1f API', [ASt.APIGravity]);
            FLblT4Sub.Caption := Format('Sulfur: %.2f%%', [ASt.SulfurWtPct]);
          end
          else
          begin
            FLblT4Val.Caption := Format('%.1f%%', [ASt.QualityPct]);
            FLblT4Sub.Caption := 'Spec Purity';
          end;
        end;
      end;

    utFurnace:
      begin
        Target10 := Round(ASt.TargetTempC * 10.0);
        if Target10 <> FCachedTarget10 then
        begin
          FCachedTarget10 := Target10;
          FLblT4Val.Caption := Format('%.0f°C', [ASt.TargetTempC]);
          FLblT4Sub.Caption := Format('Coke > %.0f°C', [FURNACE_COKING_TEMP_C]);
          FLblCtrlValue.Caption := Format('%.0f°C', [ASt.TargetTempC]);
          FSlider.SyncExternalValue(ASt.TargetTempC);
        end;
      end;

    utDistillationColumn:
      begin
        Qual10 := Round(ASt.QualityPct * 10.0);
        if Qual10 <> FCachedQuality10 then
        begin
          FCachedQuality10 := Qual10;
          FLblT4Val.Caption := Format('%.1f%%', [ASt.QualityPct]);
          FLblT4Sub.Caption := Format('dP: %.2f bar', [ASt.TrayDiffBar]);
        end;
      end;

    utHeatExchanger:
      begin
        EffInt := Round(ASt.ThermalEfficiency * 100.0);
        if EffInt <> FCachedEff then
        begin
          FCachedEff := EffInt;
          FLblT4Val.Caption := Format('%d%%', [EffInt]);
          FLblT4Sub.Caption := 'Heat Transfer';
        end;
      end;

    utControlValve:
      begin
        ValveInt := Round(ASt.ValveOpeningPct);
        if ValveInt <> FCachedValve then
        begin
          FCachedValve := ValveInt;
          FLblT4Val.Caption := Format('%d%%', [ValveInt]);
          FLblT4Sub.Caption := 'Actuator Pos.';
          FLblCtrlValue.Caption := Format('%d%%', [ValveInt]);
          FSlider.SyncExternalValue(ASt.ValveOpeningPct);
        end;
      end;

    utPump:
      begin
        RPMInt := ASt.CurrentRPM;
        if RPMInt <> FCachedRPM then
        begin
          FCachedRPM := RPMInt;
          FLblT4Val.Caption := FormatFloat('#,##0', RPMInt);
          FLblT4Sub.Caption := 'Shaft RPM';
        end;
      end;

    utFlareStack:
      begin
        Flare100 := Round(ASt.FlareBurnTonHr * 100.0);
        if Flare100 <> FCachedFlare100 then
        begin
          FCachedFlare100 := Flare100;
          FLblT4Val.Caption := Format('%.2f', [ASt.FlareBurnTonHr]);
          FLblT4Sub.Caption := 'ton/hr (Warn >2.5)';
        end;
      end;

    utCondenser:
      begin
        if FlagsMask <> FCachedFlagsMask then
        begin
          if ASt.BackupEngaged then
            FLblT4Val.Caption := 'BACKUP'
          else if ASt.IsRunning then
            FLblT4Val.Caption := 'PRIMARY'
          else
            FLblT4Val.Caption := 'OFF';
          FLblT4Sub.Caption := 'Cooling Loop';
        end;
      end;
  end;

  // 4. Status Pill, Fault Banner & Action Button States
  MaintMin := Max(0, (ASt.MaintenanceRemSec + 59) div 60);
  if (FlagsMask <> FCachedFlagsMask) or (ASt.AlarmLevel <> FCachedAlarm) or
     (MaintMin <> FCachedMaintMin) then
  begin
    FCachedFlagsMask := FlagsMask;
    FCachedAlarm := ASt.AlarmLevel;
    FCachedMaintMin := MaintMin;

    // Status Pill
    if ASt.IsMaintenance then
    begin
      FPnlStatusPill.Caption := 'MAINT';
      FPnlStatusPill.Color := $004C2B14;
      FPnlStatusPill.Font.Color := CL_UI_STATUS_MAINT;
    end
    else if ASnapshot.IsESDActive then
    begin
      FPnlStatusPill.Caption := 'ESD';
      FPnlStatusPill.Color := CL_UI_STATUS_ESD;
      FPnlStatusPill.Font.Color := CL_UI_TEXT_PRIMARY;
    end
    else if not ASt.IsRunning then
    begin
      FPnlStatusPill.Caption := 'OFFLINE';
      FPnlStatusPill.Color := CL_UI_INPUT_BG;
      FPnlStatusPill.Font.Color := CL_UI_TEXT_DIM;
    end
    else
    begin
      case ASt.AlarmLevel of
        alWarning:
          begin
            FPnlStatusPill.Caption := 'WARNING';
            FPnlStatusPill.Color := $00122E44;
            FPnlStatusPill.Font.Color := CL_UI_STATUS_WARNING;
          end;
        alCritical:
          begin
            FPnlStatusPill.Caption := 'CRITICAL';
            FPnlStatusPill.Color := $001C1C4E;
            FPnlStatusPill.Font.Color := CL_UI_STATUS_CRIT;
          end;
      else
        FPnlStatusPill.Caption := 'ONLINE';
        FPnlStatusPill.Color := $0022421A;
        FPnlStatusPill.Font.Color := CL_UI_STATUS_NORMAL;
      end;
    end;

    // Diagnostic Fault Banner
    FaultMsg := '';
    if ASt.IsMaintenance then
      FaultMsg := Format('MAINTENANCE IN PROGRESS — %d min remaining.', [MaintMin])
    else if ASt.IsLeaking then
      FaultMsg := 'CRITICAL: Vapor leak detected! Dispatch maintenance immediately.'
    else if ASt.IsActuatorLocked then
      FaultMsg := 'FAULT: Valve actuator jammed! Dispatch maintenance to unlock.'
    else if ASt.IsCavitating then
      FaultMsg := 'WARNING: Pump cavitation! Check T-101 level or engage backup.'
    else if ASt.IsSensorDrifting then
      FaultMsg := 'ALERT: Suspected sensor drift! Run instrumentation calibration.';

    BannerWasVis := FPnlFaultBanner.Visible;
    FPnlFaultBanner.Visible := FaultMsg <> '';
    if FPnlFaultBanner.Visible then
    begin
      FLblFaultText.Caption := FaultMsg;
      if ASt.IsMaintenance then
      begin
        FPnlFaultBanner.Color := $003C2412;
        FLblFaultText.Font.Color := CL_UI_STATUS_MAINT;
      end
      else if ASt.IsLeaking then
      begin
        FPnlFaultBanner.Color := $001D1D4E;
        FLblFaultText.Font.Color := CL_UI_STATUS_CRIT;
      end
      else
      begin
        FPnlFaultBanner.Color := $00122C42;
        FLblFaultText.Font.Color := CL_UI_STATUS_WARNING;
      end;
    end;
    if BannerWasVis <> FPnlFaultBanner.Visible then
      NeedRelayout := True;

    // Slider lock state
    FSlider.Enabled := (not ASt.IsMaintenance) and (not ASt.IsActuatorLocked) and
                       (not ASnapshot.IsESDActive);
    FBtnStepDown.Enabled := FSlider.Enabled;
    FBtnStepUp.Enabled := FSlider.Enabled;

    // Action Buttons state
    FBtnPower.Enabled := (ASt.UnitType in [utFurnace, utPump, utHeatExchanger, utCondenser]) and
                         (not ASt.IsMaintenance) and (not ASnapshot.IsESDActive);
    if ASt.IsRunning then
    begin
      FBtnPower.Caption := 'STOP UNIT';
      FBtnPower.Active := False;
      FBtnPower.AccentColor := CL_UI_STATUS_WARNING;
    end
    else
    begin
      FBtnPower.Caption := 'START UNIT';
      FBtnPower.Active := True;
      FBtnPower.AccentColor := CL_UI_STATUS_NORMAL;
    end;

    FBtnBackup.Enabled := FHasCurrentSpec and FCurrentSpec.HasBackupPump and
                          (not ASnapshot.IsESDActive);
    FBtnBackup.Active := ASt.BackupEngaged;
    if ASt.BackupEngaged then
      FBtnBackup.Caption := 'BACKUP: ON'
    else
      FBtnBackup.Caption := 'BACKUP PUMP';

    FBtnMaint.Enabled := not ASt.IsMaintenance;
    FBtnMaint.Active := ASt.IsMaintenance;

    FBtnCalib.Enabled := not ASt.IsMaintenance;
    FBtnCalib.Active := ASt.IsSensorDrifting;
  end;

  if NeedRelayout then
    LayoutControls;
end;

procedure TFrameInspector.UpdateIncidentsCard(const ASnapshot: TSimStateSnapshot);
var
  Hash: LongWord;
  I, Cnt, RemMin: Integer;
  Evt: TActiveEvent;
begin
  // Compute compact hash over active events to skip redundant label updates
  Cnt := Min(ASnapshot.ActiveEventCount, MAX_ACTIVE_EVENTS);
  Hash := LongWord(Cnt);
  for I := 0 to Cnt - 1 do
    Hash := (Hash * 33) xor LongWord(ASnapshot.ActiveEvents[I].EventDefIndex + 1) xor
            LongWord((ASnapshot.ActiveEvents[I].RemainingSec div 60) shl 8) xor
            LongWord(ASnapshot.ActiveEvents[I].TargetUnitIndex shl 16);

  if Hash = FCachedEventHash then
    Exit;
  FCachedEventHash := Hash;

  if Cnt = 0 then
  begin
    FLblIncLines[0].Caption := 'No active incidents — Plant stable.';
    FLblIncLines[0].Font.Color := CL_UI_STATUS_NORMAL;
    for I := 1 to High(FLblIncLines) do
      FLblIncLines[I].Caption := '';
    Exit;
  end;

  for I := 0 to High(FLblIncLines) do
  begin
    if I < Cnt then
    begin
      Evt := ASnapshot.ActiveEvents[I];
      RemMin := Max(1, (Evt.RemainingSec + 59) div 60);
      FLblIncLines[I].Caption := Format('[%s] %s (%dm)',
        [string(Evt.TargetUnitID), string(Evt.EventCode), RemMin]);
      FLblIncLines[I].Font.Color := GetLogSeverityColorLCL(Evt.Severity);
    end
    else
      FLblIncLines[I].Caption := '';
  end;
end;

procedure TFrameInspector.UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot);
begin
  FLastSnapshot := ASnapshot;
  FHasSnapshot := True;

  if (FSelectedUnitIdx >= 0) and (FSelectedUnitIdx < ASnapshot.UnitCount) then
    UpdateUnitMode(ASnapshot, ASnapshot.Units[FSelectedUnitIdx])
  else
    UpdateOverviewMode(ASnapshot);

  UpdateIncidentsCard(ASnapshot);
end;

end.
