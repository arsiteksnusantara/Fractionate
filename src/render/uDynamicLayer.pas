unit uDynamicLayer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, Math,
  BGRABitmap, BGRABitmapTypes,
  uConstants, uTypes, uColorPalette, uStaticLayerCache;

const
  FLOW_PULSE_SPACING_V = 28.0; // Virtual units between animated flow pulses
  FLOW_PULSE_LEN_V     = 11.0; // Virtual length of each moving fluid pulse
  FLOW_BASE_SPEED_V    = 58.0; // Virtual units/sec at VelocityNorm = 1.0

type
  TPipeGeomCache = record
    SegCount: Integer;
    TotalLen: Single;
    SegLen: array[0..MAX_PIPE_POINTS - 2] of Single;
    SegDirX: array[0..MAX_PIPE_POINTS - 2] of Single;
    SegDirY: array[0..MAX_PIPE_POINTS - 2] of Single;
  end;

  { Renders all live animated P&ID visual elements over the cached static layer
    at 30 FPS: directional fluid pulses in pipes, storage tank fill levels,
    furnace burner glow, ADU vapor shimmer, rotating condenser fans & pump
    impellers, flare flame cone, live telemetry tags, alarm auras, and
    selection/hover indicators. Zero runtime heap allocations per frame. }
  TDynamicLayer = class
  private
    FAnimTime: Single;
    FFanAngle: Single;
    FPumpAngles: array[0..MAX_UNITS - 1] of Single;
    FPipePhase: array[0..MAX_PIPES - 1] of Single;
    FPipeGeom: array[0..MAX_PIPES - 1] of TPipeGeomCache;
    FPipeGeomCount: Integer;

    FAlarmPulse: Single;  // Smooth 0..1 sine wave for warning/critical glow
    FFlickerVal: Single;  // High-frequency 0..1 flame flicker

    procedure RebuildPipeGeometry(const ALayout: TRefineryLayout);

    procedure DrawAnimatedPipes(ABmp: TBGRABitmap; const T: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      AEnableAA: Boolean);

    procedure DrawDynamicStorageTank(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AFontPx: Integer);
    procedure DrawDynamicHeatExchanger(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AFontPx: Integer);
    procedure DrawDynamicFurnace(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AFontPx: Integer);
    procedure DrawDynamicColumn(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AFontPx: Integer);
    procedure DrawDynamicCondenser(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState);
    procedure DrawDynamicFlareStack(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState);
    procedure DrawDynamicValve(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AFontPx: Integer);
    procedure DrawDynamicPump(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState; AUnitIdx: Integer);

    procedure DrawUnitStatusDecorators(ABmp: TBGRABitmap; const T: TViewportTransform;
      const R: TRectF2D; const AState: TUnitState;
      AIsSelected, AIsHovered: Boolean; ASmallFontPx: Integer);
    procedure DrawSelectionBrackets(ABmp: TBGRABitmap;
      AX1, AY1, AX2, AY2, AScale: Single; const AColor: TBGRAPixel;
      AStrokeW: Single);
  public
    constructor Create;

    { Precomputes pipe segment lengths and normalized direction vectors once. }
    procedure SetLayout(const ALayout: TRefineryLayout);

    { Resets phase accumulators for a fresh simulation session. }
    procedure ResetAnimation;

    { Advances visual animation timers using real frame delta time (seconds). }
    procedure UpdateAnimation(ADeltaSec: Single;
      const ASnapshot: TSimStateSnapshot; AIsPaused: Boolean);

    { Renders dynamic layer directly onto the compositing target bitmap. }
    procedure Render(ABmp: TBGRABitmap; const ATransform: TViewportTransform;
      const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
      ASelectedUnitIdx, AHoveredUnitIdx: Integer; AEnableAA: Boolean = True);
  end;

implementation

{ TDynamicLayer }

constructor TDynamicLayer.Create;
begin
  inherited Create;
  FPipeGeomCount := 0;
  FillChar(FPipeGeom, SizeOf(FPipeGeom), 0);
  ResetAnimation;
end;

procedure TDynamicLayer.ResetAnimation;
begin
  FAnimTime := 0.0;
  FFanAngle := 0.0;
  FAlarmPulse := 0.5;
  FFlickerVal := 0.5;
  FillChar(FPumpAngles, SizeOf(FPumpAngles), 0);
  FillChar(FPipePhase, SizeOf(FPipePhase), 0);
end;

procedure TDynamicLayer.RebuildPipeGeometry(const ALayout: TRefineryLayout);
var
  I, J, SegCnt: Integer;
  DX, DY, Len, InvLen: Single;
begin
  FPipeGeomCount := Min(ALayout.PipeCount, MAX_PIPES);
  for I := 0 to FPipeGeomCount - 1 do
  begin
    FPipeGeom[I] := Default(TPipeGeomCache);
    SegCnt := ALayout.Pipes[I].PointCount - 1;
    if SegCnt < 1 then
      Continue;
    if SegCnt > MAX_PIPE_POINTS - 1 then
      SegCnt := MAX_PIPE_POINTS - 1;

    FPipeGeom[I].SegCount := SegCnt;
    for J := 0 to SegCnt - 1 do
    begin
      DX := ALayout.Pipes[I].Points[J + 1].X - ALayout.Pipes[I].Points[J].X;
      DY := ALayout.Pipes[I].Points[J + 1].Y - ALayout.Pipes[I].Points[J].Y;
      Len := Sqrt(DX * DX + DY * DY);
      FPipeGeom[I].SegLen[J] := Len;
      FPipeGeom[I].TotalLen := FPipeGeom[I].TotalLen + Len;
      if Len > 0.001 then
      begin
        InvLen := 1.0 / Len;
        FPipeGeom[I].SegDirX[J] := DX * InvLen;
        FPipeGeom[I].SegDirY[J] := DY * InvLen;
      end;
    end;
  end;
end;

procedure TDynamicLayer.SetLayout(const ALayout: TRefineryLayout);
begin
  RebuildPipeGeometry(ALayout);
end;

procedure TDynamicLayer.UpdateAnimation(ADeltaSec: Single;
  const ASnapshot: TSimStateSnapshot; AIsPaused: Boolean);
var
  Dt, SpeedScale, Vel, Phase, RadStep: Single;
  I, Lim: Integer;
begin
  Dt := EnsureRange(ADeltaSec, 0.0, 0.1);
  FAnimTime := FAnimTime + Dt;
  if FAnimTime > 3600.0 then
    FAnimTime := FAnimTime - 3600.0;

  // Keep alarm pulse alive even while simulation is paused for clear operator awareness
  FAlarmPulse := 0.5 + 0.5 * Sin(FAnimTime * 5.8);
  FFlickerVal := 0.5 + 0.35 * Sin(FAnimTime * 19.0) + 0.15 * Cos(FAnimTime * 31.0);

  if AIsPaused or (ASnapshot.TimeScale <= TIME_SCALE_PAUSED) then
    Exit;

  // Scale visual speed sublinearly with simulation speed (1x..4x) so motion stays readable
  case ASnapshot.TimeScale of
    1: SpeedScale := 1.0;
    2: SpeedScale := 1.45;
    3: SpeedScale := 1.85;
  else
    SpeedScale := 2.25;
  end;

  // Advance condenser fan rotation
  FFanAngle := FFanAngle + (Dt * 5.5 * SpeedScale);
  if FFanAngle > 6.2831853 then
    FFanAngle := FFanAngle - 6.2831853;

  // Advance pipe fluid flow phases
  Lim := Min(ASnapshot.PipeCount, MAX_PIPES);
  for I := 0 to Lim - 1 do
  begin
    Vel := ASnapshot.Pipes[I].VelocityNorm;
    if Vel > 0.005 then
    begin
      Phase := FPipePhase[I] + (Vel * FLOW_BASE_SPEED_V * SpeedScale * Dt);
      while Phase >= FLOW_PULSE_SPACING_V do
        Phase := Phase - FLOW_PULSE_SPACING_V;
      FPipePhase[I] := Phase;
    end;
  end;

  // Advance individual pump impeller angles proportional to live RPM
  Lim := Min(ASnapshot.UnitCount, MAX_UNITS);
  for I := 0 to Lim - 1 do
  begin
    if (ASnapshot.Units[I].UnitType = utPump) and
       ASnapshot.Units[I].IsRunning and
       (ASnapshot.Units[I].CurrentRPM > 0) then
    begin
      RadStep := (ASnapshot.Units[I].CurrentRPM * 0.0032) * SpeedScale * Dt;
      FPumpAngles[I] := FPumpAngles[I] + RadStep;
      if FPumpAngles[I] > 6.2831853 then
        FPumpAngles[I] := FPumpAngles[I] - 6.2831853;
    end;
  end;
end;

procedure TDynamicLayer.DrawAnimatedPipes(ABmp: TBGRABitmap;
  const T: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; AEnableAA: Boolean);
var
  I, J, PipeLim: Integer;
  Vel, BaseW, PulseW, Dist, SegLen, LocalPos, SegEnd, P1X, P1Y, P2X, P2Y: Single;
  BaseCol, PulseCol, LeakCol: TBGRAPixel;
  Pt0, Pt1: TPointF2D;
  DirX, DirY, MidX, MidY: Single;
begin
  if FPipeGeomCount <> Min(ALayout.PipeCount, MAX_PIPES) then
    RebuildPipeGeometry(ALayout);

  PipeLim := Min(FPipeGeomCount, ASnapshot.PipeCount);
  BaseW := Max(2.0, 3.8 * T.Scale);
  PulseW := Max(2.2, 4.4 * T.Scale);

  ABmp.LineCap := pecRound;

  for I := 0 to PipeLim - 1 do
  begin
    if FPipeGeom[I].SegCount <= 0 then
      Continue;

    Vel := ASnapshot.Pipes[I].VelocityNorm;
    BaseCol := GetProductColorBGRA(ALayout.Pipes[I].Product);

    if Vel <= 0.005 then
      BaseCol.alpha := 75
    else
      BaseCol.alpha := Byte(130 + Round(Vel * 95.0));

    PulseCol := GetProductFlowColorBGRA(ALayout.Pipes[I].Product);
    PulseCol.alpha := Byte(165 + Round(Vel * 90.0));

    // Pass 1: Active fluid core line & animated directional flow pulses per segment
    Dist := 0.0;
    for J := 0 to FPipeGeom[I].SegCount - 1 do
    begin
      SegLen := FPipeGeom[I].SegLen[J];
      if SegLen <= 0.5 then
        Continue;

      Pt0 := ALayout.Pipes[I].Points[J];
      Pt1 := ALayout.Pipes[I].Points[J + 1];
      DirX := FPipeGeom[I].SegDirX[J];
      DirY := FPipeGeom[I].SegDirY[J];

      if AEnableAA then
        ABmp.DrawLineAntialias(
          VToSX(T, Pt0.X), VToSY(T, Pt0.Y),
          VToSX(T, Pt1.X), VToSY(T, Pt1.Y),
          BaseCol, BaseW)
      else
        ABmp.DrawLine(
          Round(VToSX(T, Pt0.X)), Round(VToSY(T, Pt0.Y)),
          Round(VToSX(T, Pt1.X)), Round(VToSY(T, Pt1.Y)),
          BaseCol, True);

      // Draw moving bright dashes along segment when fluid is flowing
      if Vel > 0.005 then
      begin
        // Compute first pulse position aligned seamlessly across bends
        LocalPos := FPipePhase[I] - (Dist - (Floor(Dist / FLOW_PULSE_SPACING_V) * FLOW_PULSE_SPACING_V));
        if LocalPos < -FLOW_PULSE_LEN_V then
          LocalPos := LocalPos + FLOW_PULSE_SPACING_V;

        while LocalPos < SegLen do
        begin
          if LocalPos + FLOW_PULSE_LEN_V > 0.0 then
          begin
            SegEnd := Min(SegLen, LocalPos + FLOW_PULSE_LEN_V);
            P1X := Pt0.X + DirX * Max(0.0, LocalPos);
            P1Y := Pt0.Y + DirY * Max(0.0, LocalPos);
            P2X := Pt0.X + DirX * SegEnd;
            P2Y := Pt0.Y + DirY * SegEnd;

            ABmp.DrawLineAntialias(
              VToSX(T, P1X), VToSY(T, P1Y),
              VToSX(T, P2X), VToSY(T, P2Y),
              PulseCol, PulseW);
          end;
          LocalPos := LocalPos + FLOW_PULSE_SPACING_V;
        end;
      end;

      // Highlight pipe segment midpoint if leaking
      if ASnapshot.Pipes[I].IsLeaking and (J = 0) then
      begin
        MidX := VToSX(T, (Pt0.X + Pt1.X) * 0.5);
        MidY := VToSY(T, (Pt0.Y + Pt1.Y) * 0.5);
        LeakCol := WithAlpha(PAL_STATUS_CRITICAL, Byte(110 + Round(FAlarmPulse * 145.0)));
        ABmp.EllipseAntialias(MidX, MidY,
          7.0 * T.Scale, 7.0 * T.Scale, LeakCol, Max(1.5, 2.0 * T.Scale));
      end;

      Dist := Dist + SegLen;
    end;
  end;
end;

procedure TDynamicLayer.DrawDynamicStorageTank(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AFontPx: Integer);
var
  X1, Y1, W, H, DomeH, InnerL, InnerT, InnerR, InnerB, FillH, FillTop: Single;
  FillCol, SurfaceCol: TBGRAPixel;
  LevelFrac: Single;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;
  DomeH := Min(H * 0.14, 10.0 * T.Scale);

  InnerL := X1 + 4.0 * T.Scale;
  InnerR := X1 + W - 4.0 * T.Scale;
  InnerT := Y1 + DomeH * 0.72;
  InnerB := Y1 + H - 4.0 * T.Scale;

  LevelFrac := EnsureRange(AState.LevelPct * 0.01, 0.0, 1.0);
  FillH := (InnerB - InnerT) * LevelFrac;

  if FillH >= 1.5 then
  begin
    FillTop := InnerB - FillH;
    FillCol := GetProductColorBGRA(AState.Product);
    FillCol.alpha := 205;
    SurfaceCol := GetProductFlowColorBGRA(AState.Product);
    SurfaceCol.alpha := 240;

    ABmp.FillRectAntialias(InnerL, FillTop, InnerR, InnerB, FillCol);
    // Crisp top meniscus highlight line
    ABmp.DrawLineAntialias(InnerL, FillTop, InnerR, FillTop,
      SurfaceCol, Max(1.2, 2.0 * T.Scale));
  end;

  // High-contrast tank fill percentage readout centered in tank window
  ABmp.FontHeight := AFontPx;
  ABmp.FontStyle := [fsBold];
  ABmp.TextOut(
    Round((InnerL + InnerR) * 0.5),
    Round(((InnerT + InnerB) * 0.5) - (AFontPx * 0.55)),
    Format('%.0f%%', [AState.LevelPct]),
    PAL_TEXT_PRIMARY, taCenter);
end;

procedure TDynamicLayer.DrawDynamicHeatExchanger(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AFontPx: Integer);
var
  X1, Y1, W, H, HeatFrac: Single;
  GlowCol: TBGRAPixel;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;

  if AState.IsRunning then
  begin
    HeatFrac := EnsureRange((AState.CurrentTempC - 40.0) / 180.0, 0.0, 1.0);
    GlowCol := GetThermalColor(AState.CurrentTempC, Byte(45 + Round(HeatFrac * 95.0)));
    ABmp.FillRoundRectAntialias(
      X1 + W * 0.16, Y1 + H * 0.16,
      X1 + W * 0.84, Y1 + H * 0.84,
      H * 0.30, H * 0.30, GlowCol);
  end;

  ABmp.FontHeight := AFontPx;
  ABmp.FontStyle := [fsBold];
  ABmp.TextOut(
    Round(X1 + W * 0.5),
    Round(Y1 + (H * 0.5) - (AFontPx * 0.55)),
    Format('%.0f°C', [AState.DisplayTempC]),
    PAL_TEXT_PRIMARY, taCenter);
end;

procedure TDynamicLayer.DrawDynamicFurnace(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AFontPx: Integer);
var
  X1, Y1, W, H, BodyTop, FireL, FireT, FireR, FireB, Intensity, FlameH: Single;
  OuterCol, InnerCol: TBGRAPixel;
  TriPts: array[0..2] of TPointF;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;
  BodyTop := Y1 + H * 0.26;

  FireL := X1 + W * 0.18;
  FireR := X1 + W * 0.82;
  FireT := BodyTop + H * 0.15;
  FireB := Y1 + H - H * 0.17;

  if AState.IsRunning and (AState.CurrentTempC > 80.0) then
  begin
    Intensity := EnsureRange((AState.CurrentTempC - 120.0) / 280.0, 0.15, 1.0);
    OuterCol := LerpBGRA(PAL_FLAME_OUTER, PAL_STATUS_CRITICAL,
      EnsureRange((AState.CurrentTempC - 360.0) / 50.0, 0.0, 1.0));
    OuterCol.alpha := Byte(125 + Round(Intensity * 105.0));

    // Refractory heat glow inside firebox
    ABmp.FillRoundRectAntialias(FireL, FireT, FireR, FireB,
      2.5 * T.Scale, 2.5 * T.Scale, WithAlpha(OuterCol, Byte(70 + Round(Intensity * 85.0))));

    // Flickering burner flame tongues
    FlameH := (FireB - FireT) * (0.45 + 0.45 * Intensity) * (0.88 + 0.22 * FFlickerVal);
    TriPts[0] := PointF(FireL + 2.0, FireB);
    TriPts[1] := PointF((FireL + FireR) * 0.5, FireB - FlameH);
    TriPts[2] := PointF(FireR - 2.0, FireB);
    ABmp.FillPolyAntialias(TriPts, OuterCol);

    InnerCol := WithAlpha(PAL_FLAME_CORE, Byte(150 + Round(Intensity * 95.0)));
    TriPts[0] := PointF(FireL + (FireR - FireL) * 0.24, FireB);
    TriPts[1] := PointF((FireL + FireR) * 0.5, FireB - FlameH * 0.62);
    TriPts[2] := PointF(FireR - (FireR - FireL) * 0.24, FireB);
    ABmp.FillPolyAntialias(TriPts, InnerCol);
  end;

  ABmp.FontHeight := AFontPx;
  ABmp.FontStyle := [fsBold];
  ABmp.TextOut(
    Round(X1 + W * 0.5),
    Round(BodyTop + ((Y1 + H - BodyTop) * 0.5) - (AFontPx * 0.55)),
    Format('%.0f°C', [AState.DisplayTempC]),
    PAL_TEXT_PRIMARY, taCenter);
end;

procedure TDynamicLayer.DrawDynamicColumn(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AFontPx: Integer);
var
  X1, Y1, W, H, InL, InT, InR, InB, BubY, BubX, Phase: Single;
  TopCol, BotCol, BubCol: TBGRAPixel;
  I: Integer;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;

  InL := X1 + 6.0 * T.Scale;
  InR := X1 + W - 6.0 * T.Scale;
  InT := Y1 + 14.0 * T.Scale;
  InB := Y1 + H - 14.0 * T.Scale;

  if AState.IsRunning and (AState.CurrentFlowBPH > 10.0) then
  begin
    // Vertical fractionation thermal profile (cool overhead -> hot flash zone)
    TopCol := WithAlpha(PAL_PRODUCT_BASE[ptLPG], 72);
    BotCol := GetThermalColor(AState.CurrentTempC, 118);

    ABmp.GradientFill(
      Round(InL), Round(InT), Round(InR), Round(InB),
      TopCol, BotCol, gtLinear,
      PointF(InL, InT), PointF(InL, InB),
      dmDrawWithTransparency);

    // Rising vapor bubbles ascending through fractionation trays
    BubCol := WithAlpha(PAL_TEXT_PRIMARY, 115);
    for I := 0 to 5 do
    begin
      Phase := Frac((FAnimTime * 0.38) + (I * 0.167));
      BubY := InB - (Phase * (InB - InT));
      BubX := InL + ((InR - InL) * (0.25 + 0.50 * ((I * 37) mod 10) * 0.1));
      ABmp.FillEllipseAntialias(BubX, BubY,
        Max(1.2, 2.0 * T.Scale), Max(1.2, 2.0 * T.Scale), BubCol);
    end;
  end;

  // Live ADU primary telemetry readout inside column midsection
  ABmp.FontHeight := AFontPx;
  ABmp.FontStyle := [fsBold];
  ABmp.TextOut(
    Round(X1 + W * 0.5),
    Round(Y1 + H * 0.42),
    Format('%.0f°C', [AState.DisplayTempC]),
    PAL_TEXT_PRIMARY, taCenter);

  ABmp.TextOut(
    Round(X1 + W * 0.5),
    Round(Y1 + H * 0.42 + AFontPx + 2.0),
    Format('%.1fb', [AState.DisplayPressureBar]),
    GetAlarmColorBGRA(AState.AlarmLevel), taCenter);
end;

procedure TDynamicLayer.DrawDynamicCondenser(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState);
var
  X1, Y1, W, H, MidY, FanR, Angle, DX, DY, BladeW: Single;
  BladeCol: TBGRAPixel;

  procedure DrawFanBlades(ACX, ACY, AAngle: Single);
  var
    K: Integer;
    A: Single;
  begin
    for K := 0 to 2 do
    begin
      A := AAngle + (K * 2.0943951); // 120 deg apart
      DX := Cos(A) * FanR * 0.78;
      DY := Sin(A) * FanR * 0.78;
      ABmp.DrawLineAntialias(ACX - DX, ACY - DY, ACX + DX, ACY + DY, BladeCol, BladeW);
    end;
    ABmp.FillEllipseAntialias(ACX, ACY,
      Max(1.5, 2.5 * T.Scale), Max(1.5, 2.5 * T.Scale), PAL_STEEL_OUTLINE);
  end;

begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;
  MidY := Y1 + H * 0.5;
  FanR := Min(W * 0.20, H * 0.34);
  BladeW := Max(1.3, 2.0 * T.Scale);

  if AState.IsRunning then
  begin
    if AState.BackupEngaged then
      BladeCol := PAL_ACCENT_SELECTED
    else
      BladeCol := PAL_PRODUCT_FLOW[ptAvtur];
    Angle := FFanAngle;
  end
  else
  begin
    BladeCol := PAL_STATUS_OFFLINE;
    Angle := 0.3;
  end;

  DrawFanBlades(X1 + W * 0.30, MidY, Angle);
  DrawFanBlades(X1 + W * 0.70, MidY, -Angle + 0.5);
end;

procedure TDynamicLayer.DrawDynamicFlareStack(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState);
var
  MidX, TipY, BurnNorm, FlameH, FlameW, Sway: Single;
  OuterPts, InnerPts: array[0..2] of TPointF;
  OuterCol, InnerCol: TBGRAPixel;
begin
  if AState.FlareBurnTonHr <= 0.05 then
    Exit;

  MidX := VToSX(T, R.X + R.W * 0.5);
  TipY := VToSY(T, R.Y + R.H * 0.04);
  BurnNorm := EnsureRange(AState.FlareBurnTonHr / 10.0, 0.12, 1.35);

  FlameH := (10.0 + BurnNorm * 26.0) * T.Scale * (0.86 + 0.28 * FFlickerVal);
  FlameW := (4.0 + BurnNorm * 8.5) * T.Scale;
  Sway := Sin(FAnimTime * 11.0) * (2.5 * T.Scale * BurnNorm);

  OuterCol := WithAlpha(PAL_FLAME_OUTER, 225);
  InnerCol := WithAlpha(PAL_FLAME_CORE, 245);

  // Soft heat halo around flare tip
  ABmp.FillEllipseAntialias(MidX + Sway * 0.3, TipY - FlameH * 0.35,
    FlameW * 1.45, FlameH * 0.65, WithAlpha(PAL_FLAME_OUTER, 65));

  OuterPts[0] := PointF(MidX - FlameW, TipY);
  OuterPts[1] := PointF(MidX + Sway, TipY - FlameH);
  OuterPts[2] := PointF(MidX + FlameW, TipY);
  ABmp.FillPolyAntialias(OuterPts, OuterCol);

  InnerPts[0] := PointF(MidX - FlameW * 0.48, TipY);
  InnerPts[1] := PointF(MidX + Sway * 0.6, TipY - FlameH * 0.58);
  InnerPts[2] := PointF(MidX + FlameW * 0.48, TipY);
  ABmp.FillPolyAntialias(InnerPts, InnerCol);
end;

procedure TDynamicLayer.DrawDynamicValve(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AFontPx: Integer);
var
  X1, Y1, W, H, MidX, MidY, DotR: Single;
  FillCol: TBGRAPixel;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;
  MidX := X1 + W * 0.5;
  MidY := Y1 + H * 0.56;
  DotR := Max(2.5, 4.0 * T.Scale);

  if AState.IsActuatorLocked then
    FillCol := PAL_STATUS_CRITICAL
  else if AState.ValveOpeningPct <= 1.0 then
    FillCol := PAL_STATUS_OFFLINE
  else
    FillCol := LerpBGRA(PAL_STATUS_WARNING, PAL_STATUS_NORMAL,
      EnsureRange(AState.ValveOpeningPct * 0.01, 0.0, 1.0));

  // Center valve position indicator light
  ABmp.FillEllipseAntialias(MidX, MidY, DotR, DotR, FillCol);

  // Compact opening readout above actuator dome
  ABmp.FontHeight := Max(8, AFontPx - 1);
  ABmp.FontStyle := [];
  ABmp.TextOut(
    Round(MidX),
    Round(Y1 - (AFontPx + 3.0)),
    Format('%.0f%%', [AState.ValveOpeningPct]),
    PAL_TEXT_SECONDARY, taCenter);
end;

procedure TDynamicLayer.DrawDynamicPump(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AUnitIdx: Integer);
var
  X1, Y1, W, H, MidX, MidY, Rad, JitterX, JitterY, Ang, DX, DY, BladeW: Single;
  ImpCol: TBGRAPixel;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  W  := R.W * T.Scale;
  H  := R.H * T.Scale;
  MidX := X1 + W * 0.5;
  MidY := Y1 + H * 0.5;
  Rad := Min(W, H) * 0.34;
  BladeW := Max(1.3, 1.9 * T.Scale);

  // Visual mechanical vibration shake during pump cavitation
  if AState.IsCavitating then
  begin
    JitterX := Sin(FAnimTime * 55.0 + AUnitIdx) * (1.8 * T.Scale);
    JitterY := Cos(FAnimTime * 48.0 + AUnitIdx) * (1.5 * T.Scale);
    MidX := MidX + JitterX;
    MidY := MidY + JitterY;
  end;

  if not AState.IsRunning then
    ImpCol := PAL_STATUS_OFFLINE
  else if AState.IsCavitating then
    ImpCol := PAL_STATUS_WARNING
  else if AState.BackupEngaged then
    ImpCol := PAL_ACCENT_SELECTED
  else
    ImpCol := PAL_STATUS_NORMAL;

  Ang := FPumpAngles[AUnitIdx];
  DX := Cos(Ang) * Rad;
  DY := Sin(Ang) * Rad;
  ABmp.DrawLineAntialias(MidX - DX, MidY - DY, MidX + DX, MidY + DY, ImpCol, BladeW);
  ABmp.DrawLineAntialias(MidX + DY, MidY - DX, MidX - DY, MidY + DX, ImpCol, BladeW);
  ABmp.FillEllipseAntialias(MidX, MidY,
    Max(1.5, 2.4 * T.Scale), Max(1.5, 2.4 * T.Scale), ImpCol);
end;

procedure TDynamicLayer.DrawSelectionBrackets(ABmp: TBGRABitmap;
  AX1, AY1, AX2, AY2, AScale: Single; const AColor: TBGRAPixel;
  AStrokeW: Single);
var
  Corner: Single;
begin
  Corner := Min(12.0 * AScale, Min(AX2 - AX1, AY2 - AY1) * 0.32);

  // Top-left
  ABmp.DrawLineAntialias(AX1, AY1 + Corner, AX1, AY1, AColor, AStrokeW);
  ABmp.DrawLineAntialias(AX1, AY1, AX1 + Corner, AY1, AColor, AStrokeW);
  // Top-right
  ABmp.DrawLineAntialias(AX2 - Corner, AY1, AX2, AY1, AColor, AStrokeW);
  ABmp.DrawLineAntialias(AX2, AY1, AX2, AY1 + Corner, AColor, AStrokeW);
  // Bottom-left
  ABmp.DrawLineAntialias(AX1, AY2 - Corner, AX1, AY2, AColor, AStrokeW);
  ABmp.DrawLineAntialias(AX1, AY2, AX1 + Corner, AY2, AColor, AStrokeW);
  // Bottom-right
  ABmp.DrawLineAntialias(AX2 - Corner, AY2, AX2, AY2, AColor, AStrokeW);
  ABmp.DrawLineAntialias(AX2, AY2, AX2, AY2 - Corner, AColor, AStrokeW);
end;

procedure TDynamicLayer.DrawUnitStatusDecorators(ABmp: TBGRABitmap;
  const T: TViewportTransform; const R: TRectF2D; const AState: TUnitState;
  AIsSelected, AIsHovered: Boolean; ASmallFontPx: Integer);
var
  X1, Y1, X2, Y2, Pad, LedR, BarW, BarH, BarX, BarY: Single;
  LedCol, AuraCol: TBGRAPixel;
  TagText: string;
begin
  X1 := VToSX(T, R.X);
  Y1 := VToSY(T, R.Y);
  X2 := X1 + (R.W * T.Scale);
  Y2 := Y1 + (R.H * T.Scale);
  Pad := 4.5 * T.Scale;

  // 1. Pulsing alarm border for Warning / Critical / ESD states
  if (AState.AlarmLevel >= alWarning) and (not AState.IsMaintenance) then
  begin
    AuraCol := GetAlarmColorBGRA(AState.AlarmLevel);
    if AState.AlarmLevel >= alCritical then
      AuraCol.alpha := Byte(95 + Round(FAlarmPulse * 160.0))
    else
      AuraCol.alpha := Byte(75 + Round(FAlarmPulse * 110.0));

    ABmp.RoundRectAntialias(
      X1 - Pad, Y1 - Pad, X2 + Pad, Y2 + Pad,
      6.0 * T.Scale, 6.0 * T.Scale,
      AuraCol, Max(1.6, 2.4 * T.Scale));
  end;

  // 2. Hover or Active Selection tactical SCADA corner brackets
  if AIsSelected then
  begin
    ABmp.FillRoundRectAntialias(
      X1 - Pad, Y1 - Pad, X2 + Pad, Y2 + Pad,
      5.0 * T.Scale, 5.0 * T.Scale,
      WithAlpha(PAL_ACCENT_SELECTED, 26));
    DrawSelectionBrackets(ABmp, X1 - Pad, Y1 - Pad, X2 + Pad, Y2 + Pad,
      T.Scale, PAL_ACCENT_SELECTED, Max(1.8, 2.4 * T.Scale));
  end
  else if AIsHovered then
    DrawSelectionBrackets(ABmp, X1 - Pad * 0.8, Y1 - Pad * 0.8,
      X2 + Pad * 0.8, Y2 + Pad * 0.8,
      T.Scale, PAL_ACCENT_HOVER, Max(1.3, 1.7 * T.Scale));

  // 3. Status LED indicator dot in top-right corner of unit bounding box
  LedR := Max(2.5, 3.6 * T.Scale);
  if AState.IsMaintenance then
    LedCol := WithAlpha(PAL_STATUS_MAINT, Byte(140 + Round(FAlarmPulse * 115.0)))
  else if not AState.IsRunning then
    LedCol := PAL_STATUS_OFFLINE
  else
    LedCol := GetAlarmColorBGRA(AState.AlarmLevel);

  ABmp.EllipseAntialias(X2 - 2.0 * T.Scale, Y1 + 2.0 * T.Scale,
    LedR, LedR, PAL_CANVAS_BG, 1.0, LedCol);

  // 4. Compact health strip on top edge when unit has noticeable wear (< 90%)
  if AState.HealthPct < 90.0 then
  begin
    BarW := Max(18.0, (X2 - X1) * 0.72);
    BarH := Max(2.5, 3.2 * T.Scale);
    BarX := (X1 + X2 - BarW) * 0.5;
    BarY := Y1 - BarH - 2.5 * T.Scale;
    ABmp.FillRectAntialias(BarX, BarY, BarX + BarW, BarY + BarH, PAL_TANK_INTERIOR);
    ABmp.FillRectAntialias(BarX, BarY,
      BarX + BarW * EnsureRange(AState.HealthPct * 0.01, 0.0, 1.0),
      BarY + BarH, GetHealthColorBGRA(AState.HealthPct));
  end;

  // 5. Special state badge (MAINT / BKP / DRIFT / JAM)
  TagText := '';
  if AState.IsMaintenance then
    TagText := 'MAINT'
  else if AState.IsActuatorLocked then
    TagText := 'JAM'
  else if AState.IsSensorDrifting then
    TagText := 'DRIFT?'
  else if AState.BackupEngaged then
    TagText := 'BKP';

  if TagText <> '' then
  begin
    ABmp.FontHeight := ASmallFontPx;
    ABmp.FontStyle := [fsBold];
    if AState.IsMaintenance then
      AuraCol := PAL_STATUS_MAINT
    else if AState.BackupEngaged and (TagText = 'BKP') then
      AuraCol := PAL_ACCENT_SELECTED
    else
      AuraCol := PAL_STATUS_WARNING;

    ABmp.TextOut(Round((X1 + X2) * 0.5), Round(Y1 - ASmallFontPx - 5.0 * T.Scale),
      TagText, AuraCol, taCenter);
  end;
end;

procedure TDynamicLayer.Render(ABmp: TBGRABitmap;
  const ATransform: TViewportTransform; const ALayout: TRefineryLayout;
  const ASnapshot: TSimStateSnapshot; ASelectedUnitIdx, AHoveredUnitIdx: Integer;
  AEnableAA: Boolean);
var
  I, UnitIdx, FontPx, SmallFontPx: Integer;
  Node: TNodeLayout;
  UnitState: TUnitState;
begin
  if ABmp = nil then
    Exit;

  // 1. Render animated process pipe flows beneath unit equipment
  DrawAnimatedPipes(ABmp, ATransform, ALayout, ASnapshot, AEnableAA);

  // Configure shared typography once per frame
  FontPx := EnsureRange(Round(9.8 * ATransform.Scale), 8, 13);
  SmallFontPx := EnsureRange(Round(8.0 * ATransform.Scale), 7, 11);
  ABmp.FontName := 'Segoe UI';
  if AEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  // 2. Render live equipment animations, gauges, and status decorators
  for I := 0 to ALayout.NodeCount - 1 do
  begin
    Node := ALayout.Nodes[I];
    UnitIdx := Node.UnitIndex;
    if (UnitIdx < 0) or (UnitIdx >= ASnapshot.UnitCount) then
      Continue;

    UnitState := ASnapshot.Units[UnitIdx];

    case UnitState.UnitType of
      utStorageTank:
        DrawDynamicStorageTank(ABmp, ATransform, Node.Bounds, UnitState, FontPx);
      utHeatExchanger:
        DrawDynamicHeatExchanger(ABmp, ATransform, Node.Bounds, UnitState, FontPx);
      utFurnace:
        DrawDynamicFurnace(ABmp, ATransform, Node.Bounds, UnitState, FontPx);
      utDistillationColumn:
        DrawDynamicColumn(ABmp, ATransform, Node.Bounds, UnitState, FontPx);
      utCondenser:
        DrawDynamicCondenser(ABmp, ATransform, Node.Bounds, UnitState);
      utFlareStack:
        DrawDynamicFlareStack(ABmp, ATransform, Node.Bounds, UnitState);
      utControlValve:
        DrawDynamicValve(ABmp, ATransform, Node.Bounds, UnitState, FontPx);
      utPump:
        DrawDynamicPump(ABmp, ATransform, Node.Bounds, UnitState, UnitIdx);
    else
      ;
    end;

    DrawUnitStatusDecorators(
      ABmp, ATransform, Node.Bounds, UnitState,
      UnitIdx = ASelectedUnitIdx,
      UnitIdx = AHoveredUnitIdx,
      SmallFontPx);
  end;
end;

end.

