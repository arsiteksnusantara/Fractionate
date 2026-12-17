unit uFrameTelemetry;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, ExtCtrls, StdCtrls,
  TAGraph, TASeries, TASources, TACustomSource,
  uConstants, uTypes, uStateSnapshot, uColorPalette, uDpiHelper, uFrameHeader;

const
  TELEMETRY_BASE_HEIGHT = 178;

type
  TTelemetryMetricMode = (tmTemp, tmPressure, tmFlow, tmAllNorm);

  { Bottom-docked real-time SCADA Telemetry Trend Panel powered by TAChart.
    Uses TUserDefinedChartSource backed by a single preallocated sample buffer
    to achieve zero runtime heap allocations during live chart updates.
    Supports throttled refresh, unit auto-fallback (ADU-101), single-metric
    engineering scales, and normalized multi-series trend overlay. }
  TFrameTelemetry = class(TPanel)
  private
    FDpi: TDpiContext;
    FSnapshotStore: TStateSnapshotStore;

    // Header bar controls
    FLblSection: TLabel;
    FLblUnit: TLabel;
    FLblStats: TLabel;
    FBtnTemp: TScadaHeaderBtn;
    FBtnPress: TScadaHeaderBtn;
    FBtnFlow: TScadaHeaderBtn;
    FBtnAll: TScadaHeaderBtn;

    // TAChart and zero-allocation user-defined sources
    FChart: TChart;
    FSeriesTemp: TLineSeries;
    FSeriesPress: TLineSeries;
    FSeriesFlow: TLineSeries;
    FSrcTemp: TUserDefinedChartSource;
    FSrcPress: TUserDefinedChartSource;
    FSrcFlow: TUserDefinedChartSource;

    // Preallocated telemetry working buffer
    FSamples: array of TTelemetrySample;
    FSampleCount: Integer;
    FLatestSimSec: Int64;

    // Target selection, mode, and throttling state
    FSelectedUnitIdx: Integer;
    FActiveUnitIdx: Integer;
    FDefaultUnitIdx: Integer;
    FActiveUnitID: TShortID;
    FActiveUnitName: TShortName;
    FMetricMode: TTelemetryMetricMode;
    FRefreshIntervalMs: QWord;
    FLastRefreshMs: QWord;

    // Dirty-state cache to skip redundant redraws while paused or idle
    FCachedUnitIdx: Integer;
    FCachedMode: TTelemetryMetricMode;
    FCachedSampleCount: Integer;
    FCachedLatestSimSec: Int64;
    FCachedStatsHash: LongWord;

    function CreateHeaderLabel(const ACaption: string; AFontSize: Integer;
      ABold: Boolean; AColor: TColor): TLabel;
    function CreateModeButton(const ACaption, AHint: string;
      AMode: TTelemetryMetricMode; AAccent: TColor): TScadaHeaderBtn;
    procedure BuildControls;
    procedure ConfigureChartAxes;
    procedure LayoutControls;
    procedure EnsureBufferCapacity(ACapacity: Integer);
    procedure ResolveActiveUnit(const ASnapshot: TSimStateSnapshot);
    procedure UpdateAxisForMode;
    procedure UpdateStatsReadout;
    procedure RefreshSeriesNow;

    procedure HandleModeClick(Sender: TObject);
    procedure GetTempDataItem(ASource: TUserDefinedChartSource;
      AIndex: Integer; var AItem: TChartDataItem);
    procedure GetPressDataItem(ASource: TUserDefinedChartSource;
      AIndex: Integer; var AItem: TChartDataItem);
    procedure GetFlowDataItem(ASource: TUserDefinedChartSource;
      AIndex: Integer; var AItem: TChartDataItem);
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    { Binds the thread-safe snapshot store and configures refresh rate (FPS). }
    procedure BindStore(AStore: TStateSnapshotStore;
      ARefreshFPS: Integer = DEFAULT_TELEMETRY_FPS);

    { Changes the telemetry refresh rate at runtime (clamped 1..30 FPS). }
    procedure SetRefreshFPS(ARefreshFPS: Integer);

    { Selects a unit index to trend (-1 automatically falls back to ADU-101). }
    procedure SelectUnit(AUnitIndex: Integer);

    { Switches active trend metric (Temperature, Pressure, Flow, or Normalized All). }
    procedure SetMetricMode(AMode: TTelemetryMetricMode);

    { Clears buffered chart points (used on scenario reset/reload). }
    procedure ClearChart;

    { Polled from main UI timer; self-throttles to RefreshFPS unless AForce=True. }
    procedure UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot;
      AForce: Boolean = False);

    { Applies DPI scaling via TDpiContext and updates internal layout. }
    procedure ApplyDPI(ANewDPI: Integer = 0);

    property MetricMode: TTelemetryMetricMode read FMetricMode write SetMetricMode;
    property SelectedUnitIndex: Integer read FSelectedUnitIdx write SelectUnit;
  end;

implementation

const
  NORM_MAX_TEMP_C      = 450.0;
  NORM_MAX_PRESS_BAR   = 5.0;
  NORM_MAX_FLOW_BPD    = 15000.0;
  INV_NORM_TEMP        = 100.0 / NORM_MAX_TEMP_C;
  INV_NORM_PRESS       = 100.0 / NORM_MAX_PRESS_BAR;
  INV_NORM_FLOW        = 100.0 / NORM_MAX_FLOW_BPD;
  INV_SECONDS_PER_MIN  = 1.0 / 60.0;

{ TFrameTelemetry }

constructor TFrameTelemetry.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FDpi.Init(DESIGN_DPI);
  FSnapshotStore := nil;

  FSelectedUnitIdx := -1;
  FActiveUnitIdx := 0;
  FDefaultUnitIdx := 0;
  FActiveUnitID := UNIT_ID_ADU_COLUMN;
  FActiveUnitName := 'Atmospheric Distillation';
  FMetricMode := tmTemp;
  FRefreshIntervalMs := 1000 div DEFAULT_TELEMETRY_FPS;
  FLastRefreshMs := 0;

  FSampleCount := 0;
  FLatestSimSec := 0;
  FCachedUnitIdx := -2;
  FCachedMode := High(TTelemetryMetricMode);
  FCachedSampleCount := -1;
  FCachedLatestSimSec := -1;
  FCachedStatsHash := $FFFFFFFF;

  Align := alBottom;
  Height := TELEMETRY_BASE_HEIGHT;
  Constraints.MinHeight := 128;
  BevelOuter := bvNone;
  BevelInner := bvNone;
  Caption := '';
  Color := CL_UI_PANEL_BG;
  DoubleBuffered := True;
  ParentBackground := False;
  ParentColor := False;

  EnsureBufferCapacity(DEFAULT_TELEMETRY_SAMPLES);
  BuildControls;
  UpdateAxisForMode;
  LayoutControls;
end;

destructor TFrameTelemetry.Destroy;
begin
  FSamples := nil;
  inherited Destroy;
end;

procedure TFrameTelemetry.EnsureBufferCapacity(ACapacity: Integer);
var
  TargetCap: Integer;
begin
  TargetCap := Max(32, ACapacity);
  if Length(FSamples) < TargetCap then
    SetLength(FSamples, TargetCap);
end;

function TFrameTelemetry.CreateHeaderLabel(const ACaption: string;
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

function TFrameTelemetry.CreateModeButton(const ACaption, AHint: string;
  AMode: TTelemetryMetricMode; AAccent: TColor): TScadaHeaderBtn;
begin
  Result := TScadaHeaderBtn.Create(Self);
  Result.Parent := Self;
  Result.Caption := ACaption;
  Result.Hint := AHint;
  Result.ShowHint := True;
  Result.Tag := Ord(AMode);
  Result.AccentColor := AAccent;
  Result.OnClick := @HandleModeClick;
end;

procedure TFrameTelemetry.BuildControls;
begin
  DisableAutoSizing;
  try
    FLblSection := CreateHeaderLabel('TELEMETRY TREND', 7, True, CL_UI_TEXT_DIM);
    FLblUnit    := CreateHeaderLabel('ADU-101  Atmospheric Distillation', 8, True, CL_UI_ACCENT_CYAN);
    FLblStats   := CreateHeaderLabel('CUR: --   MIN: --   MAX: --', 8, False, CL_UI_TEXT_SECONDARY);

    FBtnTemp  := CreateModeButton('TEMP', 'Temperature Trend (°C)', tmTemp, CL_CHART_TEMP);
    FBtnPress := CreateModeButton('PRESS', 'Pressure Trend (bar)', tmPressure, CL_CHART_PRESSURE);
    FBtnFlow  := CreateModeButton('FLOW', 'Flow Rate Trend (BPD)', tmFlow, CL_CHART_FLOW);
    FBtnAll   := CreateModeButton('ALL %', 'Normalized Multi-Channel Overlay (0-100%)', tmAllNorm, CL_UI_ACCENT_CYAN);
    FBtnTemp.Active := True;

    // Zero-allocation data sources bound directly to FSamples[]
    FSrcTemp := TUserDefinedChartSource.Create(Self);
    FSrcTemp.PointsNumber := 0;
    FSrcTemp.OnGetChartDataItem := @GetTempDataItem;

    FSrcPress := TUserDefinedChartSource.Create(Self);
    FSrcPress.PointsNumber := 0;
    FSrcPress.OnGetChartDataItem := @GetPressDataItem;

    FSrcFlow := TUserDefinedChartSource.Create(Self);
    FSrcFlow.PointsNumber := 0;
    FSrcFlow.OnGetChartDataItem := @GetFlowDataItem;

    // TAChart styled for dark industrial SCADA readability
    FChart := TChart.Create(Self);
    FChart.Parent := Self;
    FChart.Color := CL_UI_PANEL_BG;
    FChart.BackColor := CL_UI_BG_DARK;
    FChart.AllowZoom := False;
    FChart.Title.Visible := False;
    FChart.Foot.Visible := False;
    FChart.Legend.Visible := False;
    FChart.Frame.Visible := True;
    FChart.Frame.Color := CL_UI_BORDER;
    FChart.Margins.Left := 4;
    FChart.Margins.Right := 6;
    FChart.Margins.Top := 4;
    FChart.Margins.Bottom := 2;

    ConfigureChartAxes;

    FSeriesTemp := TLineSeries.Create(FChart);
    FSeriesTemp.Title := 'Temp (°C)';
    FSeriesTemp.SeriesColor := CL_CHART_TEMP;
    FSeriesTemp.LinePen.Color := CL_CHART_TEMP;
    FSeriesTemp.LinePen.Width := 2;
    FSeriesTemp.ShowPoints := False;
    FSeriesTemp.Source := FSrcTemp;
    FChart.AddSeries(FSeriesTemp);

    FSeriesPress := TLineSeries.Create(FChart);
    FSeriesPress.Title := 'Pressure (bar)';
    FSeriesPress.SeriesColor := CL_CHART_PRESSURE;
    FSeriesPress.LinePen.Color := CL_CHART_PRESSURE;
    FSeriesPress.LinePen.Width := 2;
    FSeriesPress.ShowPoints := False;
    FSeriesPress.Source := FSrcPress;
    FChart.AddSeries(FSeriesPress);

    FSeriesFlow := TLineSeries.Create(FChart);
    FSeriesFlow.Title := 'Flow (BPD)';
    FSeriesFlow.SeriesColor := CL_CHART_FLOW;
    FSeriesFlow.LinePen.Color := CL_CHART_FLOW;
    FSeriesFlow.LinePen.Width := 2;
    FSeriesFlow.ShowPoints := False;
    FSeriesFlow.Source := FSrcFlow;
    FChart.AddSeries(FSeriesFlow);
  finally
    EnableAutoSizing;
  end;
end;

procedure TFrameTelemetry.ConfigureChartAxes;
begin
  with FChart.LeftAxis do
  begin
    AxisPen.Color := CL_UI_BORDER;
    AxisPen.Visible := True;
    TickColor := CL_UI_BORDER;
    Grid.Visible := True;
    Grid.Color := CL_CHART_GRID;
    Grid.Style := psDot;
    Marks.LabelFont.Name := 'Segoe UI';
    Marks.LabelFont.Size := 7;
    Marks.LabelFont.Color := CL_UI_TEXT_SECONDARY;
    Intervals.MinLength := 18;
    Intervals.MaxLength := 44;
  end;

  with FChart.BottomAxis do
  begin
    AxisPen.Color := CL_UI_BORDER;
    AxisPen.Visible := True;
    TickColor := CL_UI_BORDER;
    Grid.Visible := True;
    Grid.Color := CL_CHART_GRID;
    Grid.Style := psDot;
    Marks.LabelFont.Name := 'Segoe UI';
    Marks.LabelFont.Size := 7;
    Marks.LabelFont.Color := CL_UI_TEXT_SECONDARY;
    Marks.Format := '%0:.0fm';
    Intervals.MinLength := 40;
    Intervals.MaxLength := 90;
  end;
end;

procedure TFrameTelemetry.LayoutControls;
var
  PadX, TopH, BtnW, BtnH, BtnY, Gap, RightX, LeftX, StatsW: Integer;
begin
  if (ClientWidth <= 20) or (ClientHeight <= 40) or (FBtnAll = nil) then
    Exit;

  PadX := FDpi.S(10);
  TopH := FDpi.S(28);
  BtnH := FDpi.S(20);
  BtnY := (TopH - BtnH) div 2 + FDpi.S(2);
  Gap  := FDpi.S(4);

  // Right-aligned metric mode selector buttons
  RightX := ClientWidth - PadX;

  BtnW := FDpi.S(46);
  Dec(RightX, BtnW);
  FBtnAll.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(46);
  Dec(RightX, BtnW);
  FBtnFlow.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(48);
  Dec(RightX, BtnW);
  FBtnPress.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(46);
  Dec(RightX, BtnW);
  FBtnTemp.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, FDpi.S(10));

  // Left-aligned section header & active unit readout
  LeftX := PadX;
  FLblSection.SetBounds(LeftX, BtnY + FDpi.S(3), FDpi.S(96), FDpi.S(14));
  Inc(LeftX, FDpi.S(100));

  FLblUnit.SetBounds(LeftX, BtnY + FDpi.S(2), FDpi.S(190), FDpi.S(16));
  Inc(LeftX, FDpi.S(196));

  // Center live Min/Max/Current stats readout (auto-hides on narrow panels)
  StatsW := RightX - LeftX;
  FLblStats.Visible := StatsW >= FDpi.S(160);
  if FLblStats.Visible then
    FLblStats.SetBounds(LeftX, BtnY + FDpi.S(2), StatsW, FDpi.S(16));

  // Chart fills remaining bottom area cleanly
  FChart.SetBounds(
    FDpi.S(4),
    TopH + FDpi.S(2),
    ClientWidth - FDpi.S(8),
    Max(40, ClientHeight - TopH - FDpi.S(6)));
end;

procedure TFrameTelemetry.Paint;
begin
  inherited Paint;
  // Crisp top SCADA divider line
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Line(0, 0, ClientWidth, 0);
end;

procedure TFrameTelemetry.Resize;
begin
  inherited Resize;
  LayoutControls;
end;

procedure TFrameTelemetry.BindStore(AStore: TStateSnapshotStore;
  ARefreshFPS: Integer);
begin
  FSnapshotStore := AStore;
  if FSnapshotStore <> nil then
    EnsureBufferCapacity(FSnapshotStore.TelemetryCapacity);
  SetRefreshFPS(ARefreshFPS);
  ClearChart;
end;

procedure TFrameTelemetry.SetRefreshFPS(ARefreshFPS: Integer);
var
  ClampedFPS: Integer;
begin
  ClampedFPS := EnsureRange(ARefreshFPS, 1, 30);
  FRefreshIntervalMs := QWord(1000 div ClampedFPS);
end;

procedure TFrameTelemetry.SelectUnit(AUnitIndex: Integer);
begin
  if AUnitIndex < 0 then
    AUnitIndex := -1;
  if FSelectedUnitIdx = AUnitIndex then
    Exit;

  FSelectedUnitIdx := AUnitIndex;
  FCachedUnitIdx := -2;
  FLastRefreshMs := 0;
end;

procedure TFrameTelemetry.UpdateAxisForMode;
begin
  FChart.DisableRedrawing;
  try
    FSeriesTemp.Active  := FMetricMode in [tmTemp, tmAllNorm];
    FSeriesPress.Active := FMetricMode in [tmPressure, tmAllNorm];
    FSeriesFlow.Active  := FMetricMode in [tmFlow, tmAllNorm];

    case FMetricMode of
      tmTemp:
        begin
          FChart.LeftAxis.Marks.Format := '%0:.0f°C';
          FChart.LeftAxis.Range.UseMin := False;
          FChart.LeftAxis.Range.UseMax := False;
        end;
      tmPressure:
        begin
          FChart.LeftAxis.Marks.Format := '%0:.2fb';
          FChart.LeftAxis.Range.UseMin := True;
          FChart.LeftAxis.Range.Min := 0.0;
          FChart.LeftAxis.Range.UseMax := False;
        end;
      tmFlow:
        begin
          FChart.LeftAxis.Marks.Format := '%0:.0f';
          FChart.LeftAxis.Range.UseMin := True;
          FChart.LeftAxis.Range.Min := 0.0;
          FChart.LeftAxis.Range.UseMax := False;
        end;
      tmAllNorm:
        begin
          FChart.LeftAxis.Marks.Format := '%0:.0f%%';
          FChart.LeftAxis.Range.UseMin := True;
          FChart.LeftAxis.Range.Min := 0.0;
          FChart.LeftAxis.Range.UseMax := True;
          FChart.LeftAxis.Range.Max := 100.0;
        end;
    end;
  finally
    FChart.EnableRedrawing;
  end;

  FBtnTemp.Active  := FMetricMode = tmTemp;
  FBtnPress.Active := FMetricMode = tmPressure;
  FBtnFlow.Active  := FMetricMode = tmFlow;
  FBtnAll.Active   := FMetricMode = tmAllNorm;
end;

procedure TFrameTelemetry.SetMetricMode(AMode: TTelemetryMetricMode);
begin
  if FMetricMode = AMode then
    Exit;

  FMetricMode := AMode;
  FCachedMode := High(TTelemetryMetricMode);
  FCachedStatsHash := $FFFFFFFF;
  UpdateAxisForMode;
  RefreshSeriesNow;
  UpdateStatsReadout;
end;

procedure TFrameTelemetry.HandleModeClick(Sender: TObject);
begin
  if Sender is TComponent then
    SetMetricMode(TTelemetryMetricMode(EnsureRange(
      TComponent(Sender).Tag,
      Ord(Low(TTelemetryMetricMode)),
      Ord(High(TTelemetryMetricMode)))));
end;

procedure TFrameTelemetry.ClearChart;
begin
  FSampleCount := 0;
  FLatestSimSec := 0;
  FCachedSampleCount := -1;
  FCachedLatestSimSec := -1;
  FCachedStatsHash := $FFFFFFFF;
  RefreshSeriesNow;
  FLblStats.Caption := 'CUR: --   MIN: --   MAX: --';
end;

procedure TFrameTelemetry.ResolveActiveUnit(const ASnapshot: TSimStateSnapshot);
var
  I, TargetIdx: Integer;
begin
  if ASnapshot.UnitCount <= 0 then
  begin
    FActiveUnitIdx := -1;
    Exit;
  end;

  if (FSelectedUnitIdx >= 0) and (FSelectedUnitIdx < ASnapshot.UnitCount) then
    TargetIdx := FSelectedUnitIdx
  else
  begin
    // Fallback to ADU-101 when no unit is explicitly selected on P&ID
    if (FDefaultUnitIdx < 0) or (FDefaultUnitIdx >= ASnapshot.UnitCount) or
       (ASnapshot.Units[FDefaultUnitIdx].UnitID <> UNIT_ID_ADU_COLUMN) then
    begin
      FDefaultUnitIdx := 0;
      for I := 0 to ASnapshot.UnitCount - 1 do
      begin
        if ASnapshot.Units[I].UnitID = UNIT_ID_ADU_COLUMN then
        begin
          FDefaultUnitIdx := I;
          Break;
        end;
      end;
    end;
    TargetIdx := FDefaultUnitIdx;
  end;

  FActiveUnitIdx := TargetIdx;
  FActiveUnitID := ASnapshot.Units[TargetIdx].UnitID;
  FActiveUnitName := ASnapshot.Units[TargetIdx].UnitName;

  if FActiveUnitIdx <> FCachedUnitIdx then
  begin
    if FSelectedUnitIdx < 0 then
      FLblUnit.Caption := Format('%s  %s (DEFAULT)',
        [string(FActiveUnitID), Copy(string(FActiveUnitName), 1, 20)])
    else
      FLblUnit.Caption := Format('%s  %s',
        [string(FActiveUnitID), Copy(string(FActiveUnitName), 1, 24)]);
  end;
end;

procedure TFrameTelemetry.RefreshSeriesNow;
begin
  FChart.DisableRedrawing;
  try
    if FSeriesTemp.Active then
    begin
      FSrcTemp.PointsNumber := FSampleCount;
      FSrcTemp.Reset;
    end;
    if FSeriesPress.Active then
    begin
      FSrcPress.PointsNumber := FSampleCount;
      FSrcPress.Reset;
    end;
    if FSeriesFlow.Active then
    begin
      FSrcFlow.PointsNumber := FSampleCount;
      FSrcFlow.Reset;
    end;
  finally
    FChart.EnableRedrawing;
  end;
end;

procedure TFrameTelemetry.UpdateStatsReadout;
var
  I: Integer;
  CurV, MinV, MaxV, V: Double;
  Hash: LongWord;
begin
  if FSampleCount <= 0 then
  begin
    if FCachedStatsHash <> 0 then
    begin
      FCachedStatsHash := 0;
      FLblStats.Caption := 'Awaiting telemetry samples...';
      FLblStats.Font.Color := CL_UI_TEXT_DIM;
    end;
    Exit;
  end;

  if FMetricMode = tmAllNorm then
  begin
    CurV := FSamples[FSampleCount - 1].TempC;
    MinV := FSamples[FSampleCount - 1].PressureBar;
    MaxV := FSamples[FSampleCount - 1].FlowBPH;
    Hash := LongWord(Round(CurV * 10.0)) xor
            (LongWord(Round(MinV * 100.0)) shl 10) xor
            (LongWord(Round(MaxV)) shl 20);
    if Hash = FCachedStatsHash then
      Exit;
    FCachedStatsHash := Hash;

    FLblStats.Caption := Format('T: %.1f°C   P: %.2f bar   F: %.0f bpd',
      [CurV, MinV, MaxV]);
    FLblStats.Font.Color := CL_UI_TEXT_PRIMARY;
    Exit;
  end;

  MinV := 1E30;
  MaxV := -1E30;
  CurV := 0.0;

  for I := 0 to FSampleCount - 1 do
  begin
    case FMetricMode of
      tmTemp:     V := FSamples[I].TempC;
      tmPressure: V := FSamples[I].PressureBar;
    else
      V := FSamples[I].FlowBPH;
    end;

    if V < MinV then MinV := V;
    if V > MaxV then MaxV := V;
    if I = FSampleCount - 1 then
      CurV := V;
  end;

  Hash := LongWord(Ord(FMetricMode) + 1) xor
          (LongWord(Round(CurV * 100.0)) shl 3) xor
          (LongWord(Round(MinV * 100.0)) shl 13) xor
          (LongWord(Round(MaxV * 100.0)) shl 22);
  if Hash = FCachedStatsHash then
    Exit;
  FCachedStatsHash := Hash;

  case FMetricMode of
    tmTemp:
      begin
        FLblStats.Caption := Format('CUR: %.1f°C   MIN: %.1f°C   MAX: %.1f°C',
          [CurV, MinV, MaxV]);
        FLblStats.Font.Color := CL_CHART_TEMP;
      end;
    tmPressure:
      begin
        FLblStats.Caption := Format('CUR: %.2f bar   MIN: %.2f   MAX: %.2f',
          [CurV, MinV, MaxV]);
        FLblStats.Font.Color := CL_CHART_PRESSURE;
      end;
    tmFlow:
      begin
        FLblStats.Caption := Format('CUR: %.0f bpd   MIN: %.0f   MAX: %.0f',
          [CurV, MinV, MaxV]);
        FLblStats.Font.Color := CL_CHART_FLOW;
      end;
  else
    ;
  end;
end;

procedure TFrameTelemetry.UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot;
  AForce: Boolean);
var
  NowMs: QWord;
  Copied: Integer;
  NewLatestSec: Int64;
begin
  if FSnapshotStore = nil then
    Exit;

  ResolveActiveUnit(ASnapshot);
  if FActiveUnitIdx < 0 then
    Exit;

  NowMs := GetTickCount64;
  if (not AForce) and (FActiveUnitIdx = FCachedUnitIdx) and
     (FMetricMode = FCachedMode) and (NowMs >= FLastRefreshMs) and
     ((NowMs - FLastRefreshMs) < FRefreshIntervalMs) then
    Exit;

  FLastRefreshMs := NowMs;
  Copied := FSnapshotStore.CopyUnitTelemetry(FActiveUnitIdx, FSamples);

  if Copied > 0 then
    NewLatestSec := FSamples[Copied - 1].SimTimeSec
  else
    NewLatestSec := 0;

  // Skip costly chart repaint when buffered series data is identical
  if (not AForce) and
     (FActiveUnitIdx = FCachedUnitIdx) and
     (FMetricMode = FCachedMode) and
     (Copied = FCachedSampleCount) and
     (NewLatestSec = FCachedLatestSimSec) then
    Exit;

  FSampleCount := Copied;
  FLatestSimSec := NewLatestSec;
  FCachedUnitIdx := FActiveUnitIdx;
  FCachedMode := FMetricMode;
  FCachedSampleCount := Copied;
  FCachedLatestSimSec := NewLatestSec;

  RefreshSeriesNow;
  UpdateStatsReadout;
end;

procedure TFrameTelemetry.GetTempDataItem(ASource: TUserDefinedChartSource;
  AIndex: Integer; var AItem: TChartDataItem);
begin
  if (AIndex < 0) or (AIndex >= FSampleCount) then
    Exit;
  AItem.X := (FSamples[AIndex].SimTimeSec - FLatestSimSec) * INV_SECONDS_PER_MIN;
  if FMetricMode = tmAllNorm then
    AItem.Y := EnsureRange(FSamples[AIndex].TempC * INV_NORM_TEMP, 0.0, 100.0)
  else
    AItem.Y := FSamples[AIndex].TempC;
end;

procedure TFrameTelemetry.GetPressDataItem(ASource: TUserDefinedChartSource;
  AIndex: Integer; var AItem: TChartDataItem);
begin
  if (AIndex < 0) or (AIndex >= FSampleCount) then
    Exit;
  AItem.X := (FSamples[AIndex].SimTimeSec - FLatestSimSec) * INV_SECONDS_PER_MIN;
  if FMetricMode = tmAllNorm then
    AItem.Y := EnsureRange(FSamples[AIndex].PressureBar * INV_NORM_PRESS, 0.0, 100.0)
  else
    AItem.Y := FSamples[AIndex].PressureBar;
end;

procedure TFrameTelemetry.GetFlowDataItem(ASource: TUserDefinedChartSource;
  AIndex: Integer; var AItem: TChartDataItem);
begin
  if (AIndex < 0) or (AIndex >= FSampleCount) then
    Exit;
  AItem.X := (FSamples[AIndex].SimTimeSec - FLatestSimSec) * INV_SECONDS_PER_MIN;
  if FMetricMode = tmAllNorm then
    AItem.Y := EnsureRange(FSamples[AIndex].FlowBPH * INV_NORM_FLOW, 0.0, 100.0)
  else
    AItem.Y := FSamples[AIndex].FlowBPH;
end;

procedure TFrameTelemetry.ApplyDPI(ANewDPI: Integer);
begin
  if FDpi.ApplyTo(Self, ANewDPI, True) then
    Height := FDpi.S(TELEMETRY_BASE_HEIGHT);
  LayoutControls;
end;

end.

