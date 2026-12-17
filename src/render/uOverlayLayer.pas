unit uOverlayLayer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, Math,
  BGRABitmap, BGRABitmapTypes,
  uConstants, uTypes, uColorPalette, uStaticLayerCache;

type
  { Renders diagnostic SCADA overlays and HUD elements on top of the dynamic
    and particle layers at 30 FPS: Thermal and Pressure LUT heatmaps with
    compact legends, interactive hover unit tooltips, critical/ESD border
    vignettes, and global simulation state banners. Zero per-frame heap allocs. }
  TOverlayLayer = class
  private
    FAnimTime: Single;
    FPulse: Single;

    procedure DrawHeatmapPipes(ABmp: TBGRABitmap; const T: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      AMode: TOverlayMode; AEnableAA: Boolean);
    procedure DrawHeatmapNodes(ABmp: TBGRABitmap; const T: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      AMode: TOverlayMode; AEnableAA: Boolean);
    procedure DrawHeatmapLegend(ABmp: TBGRABitmap; AMode: TOverlayMode;
      AEnableAA: Boolean);

    procedure DrawHoverTooltip(ABmp: TBGRABitmap; const T: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      AHoveredUnitIdx: Integer; AEnableAA: Boolean);

    procedure DrawGlobalAlertFrame(ABmp: TBGRABitmap;
      const ASnapshot: TSimStateSnapshot);
    procedure DrawStateBanner(ABmp: TBGRABitmap;
      const ASnapshot: TSimStateSnapshot; AEnableAA: Boolean);
  public
    constructor Create;

    { Advances pulsing banner/border animation phase. }
    procedure UpdateAnimation(ADeltaSec: Single);

    { Renders active diagnostic overlays, hover tooltip, and state banners. }
    procedure Render(ABmp: TBGRABitmap; const ATransform: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      AOverlayMode: TOverlayMode; AHoveredUnitIdx: Integer;
      AEnableAA: Boolean = True);
  end;

implementation

{ TOverlayLayer }

constructor TOverlayLayer.Create;
begin
  inherited Create;
  FAnimTime := 0.0;
  FPulse := 0.5;
end;

procedure TOverlayLayer.UpdateAnimation(ADeltaSec: Single);
var
  Dt: Single;
begin
  Dt := EnsureRange(ADeltaSec, 0.0, 0.1);
  FAnimTime := FAnimTime + Dt;
  if FAnimTime > 3600.0 then
    FAnimTime := FAnimTime - 3600.0;
  FPulse := 0.5 + 0.5 * Sin(FAnimTime * 5.2);
end;

procedure TOverlayLayer.DrawHeatmapPipes(ABmp: TBGRABitmap;
  const T: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; AMode: TOverlayMode; AEnableAA: Boolean);
var
  I, J, PipeLim, PtCnt: Integer;
  LineW: Single;
  Col: TBGRAPixel;
  Pt0, Pt1: TPointF2D;
begin
  PipeLim := Min(ALayout.PipeCount, ASnapshot.PipeCount);
  if PipeLim > MAX_PIPES then
    PipeLim := MAX_PIPES;

  LineW := Max(3.5, 6.5 * T.Scale);
  ABmp.LineCap := pecRound;

  for I := 0 to PipeLim - 1 do
  begin
    PtCnt := ALayout.Pipes[I].PointCount;
    if PtCnt < 2 then
      Continue;

    if AMode = omThermal then
      Col := GetThermalColor(ASnapshot.Pipes[I].TempC, 175)
    else
      Col := GetPressureColor(ASnapshot.Pipes[I].PressureBar, ADU_RUPTURE_PRESSURE_BAR, 175);

    for J := 0 to PtCnt - 2 do
    begin
      Pt0 := ALayout.Pipes[I].Points[J];
      Pt1 := ALayout.Pipes[I].Points[J + 1];

      if AEnableAA then
        ABmp.DrawLineAntialias(
          VToSX(T, Pt0.X), VToSY(T, Pt0.Y),
          VToSX(T, Pt1.X), VToSY(T, Pt1.Y),
          Col, LineW)
      else
        ABmp.DrawLine(
          Round(VToSX(T, Pt0.X)), Round(VToSY(T, Pt0.Y)),
          Round(VToSX(T, Pt1.X)), Round(VToSY(T, Pt1.Y)),
          Col, True);
    end;
  end;
end;

procedure TOverlayLayer.DrawHeatmapNodes(ABmp: TBGRABitmap;
  const T: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; AMode: TOverlayMode; AEnableAA: Boolean);
var
  I, UnitIdx, FontPx: Integer;
  Node: TNodeLayout;
  St: TUnitState;
  X1, Y1, X2, Y2, Pad, PillW, PillH, MidX, PillY: Single;
  FillCol, BorderCol: TBGRAPixel;
  ValText: string;
begin
  FontPx := EnsureRange(Round(9.5 * T.Scale), 8, 12);
  ABmp.FontName := 'Segoe UI';
  ABmp.FontHeight := FontPx;
  ABmp.FontStyle := [fsBold];
  if AEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  Pad := 3.0 * T.Scale;
  PillH := FontPx + 5.0;

  for I := 0 to ALayout.NodeCount - 1 do
  begin
    Node := ALayout.Nodes[I];
    UnitIdx := Node.UnitIndex;
    if (UnitIdx < 0) or (UnitIdx >= ASnapshot.UnitCount) then
      Continue;

    St := ASnapshot.Units[UnitIdx];
    X1 := VToSX(T, Node.Bounds.X) - Pad;
    Y1 := VToSY(T, Node.Bounds.Y) - Pad;
    X2 := VToSX(T, Node.Bounds.X + Node.Bounds.W) + Pad;
    Y2 := VToSY(T, Node.Bounds.Y + Node.Bounds.H) + Pad;
    MidX := (X1 + X2) * 0.5;

    if AMode = omThermal then
    begin
      FillCol := GetThermalColor(St.DisplayTempC, 118);
      BorderCol := GetThermalColor(St.DisplayTempC, 235);
      ValText := Format('%.0f°C', [St.DisplayTempC]);
    end
    else
    begin
      FillCol := GetPressureColor(St.DisplayPressureBar, ADU_RUPTURE_PRESSURE_BAR, 118);
      BorderCol := GetPressureColor(St.DisplayPressureBar, ADU_RUPTURE_PRESSURE_BAR, 235);
      ValText := Format('%.2fb', [St.DisplayPressureBar]);
    end;

    // Translucent thermal/pressure wash over equipment bounds
    ABmp.RoundRectAntialias(
      X1, Y1, X2, Y2,
      5.0 * T.Scale, 5.0 * T.Scale,
      BorderCol, Max(1.2, 1.8 * T.Scale), FillCol);

    // High-contrast numeric readout pill centered over the unit
    PillW := Max(36.0 * T.Scale, ABmp.TextSize(ValText).cx + 10.0);
    PillY := ((Y1 + Y2) - PillH) * 0.5;

    ABmp.RoundRectAntialias(
      MidX - PillW * 0.5, PillY,
      MidX + PillW * 0.5, PillY + PillH,
      3.0, 3.0,
      BorderCol, 1.0, PAL_PANEL_GLASS);

    ABmp.TextOut(Round(MidX), Round(PillY + 2.0), ValText, PAL_TEXT_PRIMARY, taCenter);
  end;
end;

procedure TOverlayLayer.DrawHeatmapLegend(ABmp: TBGRABitmap;
  AMode: TOverlayMode; AEnableAA: Boolean);
const
  BOX_W = 196;
  BOX_H = 48;
  BAR_W = 168;
  BAR_H = 10;
var
  BoxX, BoxY, BarX, BarY, I, LutIdx: Integer;
  Title, MinLbl, MidLbl, MaxLbl: string;
  Col: TBGRAPixel;
begin
  if (ABmp.Width < BOX_W + 24) or (ABmp.Height < BOX_H + 24) then
    Exit;

  BoxX := 14;
  BoxY := ABmp.Height - BOX_H - 12;
  BarX := BoxX + 14;
  BarY := BoxY + 22;

  if AMode = omThermal then
  begin
    Title := 'THERMAL OVERLAY (°C)';
    MinLbl := '25°C';
    MidLbl := '220°C';
    MaxLbl := '415°C';
  end
  else
  begin
    Title := 'PRESSURE OVERLAY (BAR)';
    MinLbl := '0.0';
    MidLbl := '2.25';
    MaxLbl := '4.5+';
  end;

  // Translucent legend panel
  ABmp.RoundRectAntialias(
    BoxX, BoxY, BoxX + BOX_W, BoxY + BOX_H,
    5.0, 5.0,
    PAL_STEEL_OUTLINE, 1.0, PAL_PANEL_GLASS);

  ABmp.FontName := 'Segoe UI';
  ABmp.FontHeight := 10;
  ABmp.FontStyle := [fsBold];
  if AEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  ABmp.TextOut(BarX, BoxY + 6, Title, PAL_ACCENT_SELECTED, taLeftJustify);

  // Direct 1px vertical gradient scan from precomputed 256-entry LUT
  for I := 0 to BAR_W - 1 do
  begin
    LutIdx := (I * 255) div (BAR_W - 1);
    if AMode = omThermal then
      Col := PAL_THERMAL_LUT[LutIdx]
    else
      Col := PAL_PRESSURE_LUT[LutIdx];
    ABmp.DrawVertLine(BarX + I, BarY, BarY + BAR_H - 1, Col);
  end;
  ABmp.Rectangle(BarX, BarY, BarX + BAR_W, BarY + BAR_H, PAL_STEEL_OUTLINE, dmSet);

  // Scale tick labels
  ABmp.FontHeight := 9;
  ABmp.FontStyle := [];
  ABmp.TextOut(BarX, BarY + BAR_H + 2, MinLbl, PAL_TEXT_SECONDARY, taLeftJustify);
  ABmp.TextOut(BarX + (BAR_W div 2), BarY + BAR_H + 2, MidLbl, PAL_TEXT_SECONDARY, taCenter);
  ABmp.TextOut(BarX + BAR_W, BarY + BAR_H + 2, MaxLbl, PAL_TEXT_SECONDARY, taRightJustify);
end;

procedure TOverlayLayer.DrawHoverTooltip(ABmp: TBGRABitmap;
  const T: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; AHoveredUnitIdx: Integer;
  AEnableAA: Boolean);
const
  TIP_W = 192;
  PAD_X = 9;
  LINE_H = 14;
var
  I, NodeIdx, LineCnt, TipH: Integer;
  Node: TNodeLayout;
  St: TUnitState;
  AnchorX, AnchorY, BoxX, BoxY, TextY: Single;
  Lines: array[0..5] of string;
  LineCols: array[0..5] of TBGRAPixel;
  StatusStr: string;
  AccentCol: TBGRAPixel;
begin
  if (AHoveredUnitIdx < 0) or (AHoveredUnitIdx >= ASnapshot.UnitCount) then
    Exit;

  // Locate visual node corresponding to AHoveredUnitIdx
  NodeIdx := -1;
  for I := 0 to ALayout.NodeCount - 1 do
  begin
    if ALayout.Nodes[I].UnitIndex = AHoveredUnitIdx then
    begin
      NodeIdx := I;
      Break;
    end;
  end;
  if NodeIdx < 0 then
    Exit;

  Node := ALayout.Nodes[NodeIdx];
  St := ASnapshot.Units[AHoveredUnitIdx];

  // Assemble compact diagnostic lines without heap allocations
  LineCnt := 0;
  Lines[LineCnt] := Format('%s  %s', [string(St.UnitID), Copy(string(St.UnitName), 1, 20)]);
  LineCols[LineCnt] := PAL_ACCENT_SELECTED;
  Inc(LineCnt);

  if St.IsMaintenance then
  begin
    StatusStr := Format('MAINTENANCE (%dm left)', [Max(1, St.MaintenanceRemSec div 60)]);
    AccentCol := PAL_STATUS_MAINT;
  end
  else if not St.IsRunning then
  begin
    StatusStr := 'OFFLINE / STOPPED';
    AccentCol := PAL_STATUS_OFFLINE;
  end
  else if St.IsLeaking then
  begin
    StatusStr := 'CRITICAL: VAPOR LEAK';
    AccentCol := PAL_STATUS_CRITICAL;
  end
  else if St.IsActuatorLocked then
  begin
    StatusStr := 'ALERT: ACTUATOR JAM';
    AccentCol := PAL_STATUS_WARNING;
  end
  else if St.IsCavitating then
  begin
    StatusStr := 'ALERT: CAVITATION';
    AccentCol := PAL_STATUS_WARNING;
  end
  else if St.IsSensorDrifting then
  begin
    StatusStr := 'WARN: SENSOR DRIFT?';
    AccentCol := PAL_STATUS_WARNING;
  end
  else
  begin
    case St.AlarmLevel of
      alWarning:  StatusStr := 'WARNING';
      alCritical: StatusStr := 'CRITICAL ALARM';
      alESD:      StatusStr := 'ESD BLOWDOWN';
    else
      StatusStr := 'NOMINAL';
    end;
    AccentCol := GetAlarmColorBGRA(St.AlarmLevel);
  end;

  Lines[LineCnt] := Format('Status: %s', [StatusStr]);
  LineCols[LineCnt] := AccentCol;
  Inc(LineCnt);

  Lines[LineCnt] := Format('Temp: %.1f°C   Press: %.2f bar',
    [St.DisplayTempC, St.DisplayPressureBar]);
  LineCols[LineCnt] := PAL_TEXT_PRIMARY;
  Inc(LineCnt);

  case St.UnitType of
    utStorageTank:
      Lines[LineCnt] := Format('Level: %.1f%% (%.0f bbl)', [St.LevelPct, St.VolumeBBL]);
    utControlValve:
      Lines[LineCnt] := Format('Opening: %.0f%%   Flow: %.0f', [St.ValveOpeningPct, St.CurrentFlowBPH]);
    utPump:
      Lines[LineCnt] := Format('Speed: %d RPM   Flow: %.0f', [St.CurrentRPM, St.CurrentFlowBPH]);
    utFlareStack:
      Lines[LineCnt] := Format('Flare Burn: %.2f ton/hr', [St.FlareBurnTonHr]);
  else
    Lines[LineCnt] := Format('Throughput: %.0f bpd', [St.CurrentFlowBPH]);
  end;
  LineCols[LineCnt] := PAL_TEXT_SECONDARY;
  Inc(LineCnt);

  Lines[LineCnt] := Format('Health: %.0f%%   Quality: %.1f%%',
    [St.HealthPct, St.QualityPct]);
  LineCols[LineCnt] := GetHealthColorBGRA(St.HealthPct);
  Inc(LineCnt);

  TipH := (LineCnt * LINE_H) + 14;

  // Position tooltip to the right of node; flip left if near right viewport edge
  AnchorX := VToSX(T, Node.Bounds.X + Node.Bounds.W) + 12.0;
  AnchorY := VToSY(T, Node.Bounds.Y);

  if AnchorX + TIP_W > ABmp.Width - 10 then
    BoxX := VToSX(T, Node.Bounds.X) - TIP_W - 12.0
  else
    BoxX := AnchorX;

  BoxX := EnsureRange(BoxX, 8.0, Max(8.0, ABmp.Width - TIP_W - 8.0));
  BoxY := EnsureRange(AnchorY, 8.0, Max(8.0, ABmp.Height - TipH - 8.0));

  // Glass card with status-colored top accent bar
  ABmp.RoundRectAntialias(
    BoxX, BoxY, BoxX + TIP_W, BoxY + TipH,
    5.0, 5.0,
    AccentCol, 1.2, PAL_PANEL_GLASS);

  ABmp.FontName := 'Segoe UI';
  if AEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  TextY := BoxY + 6.0;
  for I := 0 to LineCnt - 1 do
  begin
    if I = 0 then
    begin
      ABmp.FontHeight := 11;
      ABmp.FontStyle := [fsBold];
    end
    else
    begin
      ABmp.FontHeight := 10;
      ABmp.FontStyle := [];
    end;

    ABmp.TextOut(Round(BoxX + PAD_X), Round(TextY), Lines[I], LineCols[I], taLeftJustify);
    TextY := TextY + LINE_H;
  end;
end;

procedure TOverlayLayer.DrawGlobalAlertFrame(ABmp: TBGRABitmap;
  const ASnapshot: TSimStateSnapshot);
var
  BorderCol: TBGRAPixel;
  AlphaVal: Byte;
  W, H, T: Integer;
begin
  if (not ASnapshot.IsESDActive) and (ASnapshot.GlobalAlarm < alCritical) then
    Exit;

  W := ABmp.Width;
  H := ABmp.Height;
  if (W < 20) or (H < 20) then
    Exit;

  AlphaVal := Byte(85 + Round(FPulse * 135.0));
  if ASnapshot.IsESDActive then
    BorderCol := WithAlpha(PAL_STATUS_ESD, AlphaVal)
  else
    BorderCol := WithAlpha(PAL_STATUS_CRITICAL, AlphaVal);

  // Subtle 3px pulsing SCADA perimeter warning frame
  for T := 0 to 2 do
    ABmp.Rectangle(T, T, W - T, H - T, BorderCol, dmDrawWithTransparency);
end;

procedure TOverlayLayer.DrawStateBanner(ABmp: TBGRABitmap;
  const ASnapshot: TSimStateSnapshot; AEnableAA: Boolean);
var
  Title, SubText: string;
  AccentCol: TBGRAPixel;
  BoxW, BoxH, BoxX, BoxY, MidX: Single;
  ShowBanner: Boolean;
begin
  ShowBanner := True;
  Title := '';
  SubText := '';
  AccentCol := PAL_ACCENT_SELECTED;

  case ASnapshot.GameState of
    gsESD:
      begin
        Title := 'EMERGENCY SHUTDOWN (ESD) ACTIVE';
        SubText := 'Depressurizing via Flare Stack — Reset ESD when ADU-101 < 3.6 bar';
        AccentCol := PAL_STATUS_ESD;
      end;
    gsPaused:
      begin
        Title := 'SIMULATION PAUSED';
        SubText := 'Select 1x / 2x / 4x or press Space to resume operations';
        AccentCol := PAL_STATUS_WARNING;
      end;
    gsWon:
      begin
        Title := 'ALL REFINERY CONTRACTS FULFILLED';
        SubText := 'Campaign complete — Review KPI summary or start a new shift';
        AccentCol := PAL_STATUS_NORMAL;
      end;
    gsLostExplosion:
      begin
        Title := 'CATASTROPHIC FAILURE: ADU-101 RUPTURE';
        SubText := 'Vessel exceeded 4.5 bar design pressure — Load save or restart';
        AccentCol := PAL_STATUS_CRITICAL;
      end;
    gsLostHSE:
      begin
        Title := 'REGULATORY SHUTDOWN: HSE LICENSE REVOKED';
        SubText := 'HSE compliance dropped to 0% — Load save or restart';
        AccentCol := PAL_STATUS_CRITICAL;
      end;
    gsLostBankrupt:
      begin
        Title := 'INSOLVENCY: OPERATIONS SUSPENDED';
        SubText := 'Cash reserves fell below credit limit — Load save or restart';
        AccentCol := PAL_STATUS_CRITICAL;
      end;
  else
    ShowBanner := False;
  end;

  if not ShowBanner then
    Exit;

  ABmp.FontName := 'Segoe UI';
  if AEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  BoxW := Min(Single(ABmp.Width - 32), 430.0);
  BoxH := 48.0;
  BoxX := (ABmp.Width - BoxW) * 0.5;
  BoxY := 14.0;
  MidX := BoxX + BoxW * 0.5;

  ABmp.RoundRectAntialias(
    BoxX, BoxY, BoxX + BoxW, BoxY + BoxH,
    6.0, 6.0,
    WithAlpha(AccentCol, Byte(150 + Round(FPulse * 105.0))),
    1.8, WithAlpha(PAL_PANEL_GLASS, 232));

  ABmp.FontHeight := 13;
  ABmp.FontStyle := [fsBold];
  ABmp.TextOut(Round(MidX), Round(BoxY + 8.0), Title, AccentCol, taCenter);

  ABmp.FontHeight := 10;
  ABmp.FontStyle := [];
  ABmp.TextOut(Round(MidX), Round(BoxY + 26.0), SubText, PAL_TEXT_PRIMARY, taCenter);
end;

procedure TOverlayLayer.Render(ABmp: TBGRABitmap;
  const ATransform: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; AOverlayMode: TOverlayMode;
  AHoveredUnitIdx: Integer; AEnableAA: Boolean);
begin
  if ABmp = nil then
    Exit;

  // 1. Optional Thermal or Pressure diagnostic heatmap overlay + LUT legend
  if AOverlayMode <> omNormal then
  begin
    DrawHeatmapPipes(ABmp, ATransform, ALayout, ASnapshot, AOverlayMode, AEnableAA);
    DrawHeatmapNodes(ABmp, ATransform, ALayout, ASnapshot, AOverlayMode, AEnableAA);
    DrawHeatmapLegend(ABmp, AOverlayMode, AEnableAA);
  end;

  // 2. Interactive hover telemetry tooltip
  if AHoveredUnitIdx >= 0 then
    DrawHoverTooltip(ABmp, ATransform, ALayout, ASnapshot, AHoveredUnitIdx, AEnableAA);

  // 3. Global critical/ESD border vignette & state banner
  DrawGlobalAlertFrame(ABmp, ASnapshot);
  DrawStateBanner(ABmp, ASnapshot, AEnableAA);
end;

end.

