unit uStaticLayerCache;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, Math,
  BGRABitmap, BGRABitmapTypes,
  uConstants, uTypes, uScenarioLoader, uColorPalette;

type
  { Shared aspect-preserving transform between virtual P&ID space (1000x520)
    and physical Win32 viewport pixels. Consumed by all render layers and input
    hit-testing for pixel-exact alignment across any DPI or window size. }
  TViewportTransform = record
    ViewportW: Integer;
    ViewportH: Integer;
    VirtualW: Single;
    VirtualH: Single;
    Scale: Single;
    InvScale: Single;
    OffsetX: Single;
    OffsetY: Single;
  end;

  { Pre-renders and caches all non-animated refinery P&ID elements (blueprint grid,
    zone headers, pipe casings, equipment silhouettes, tray lines, static unit IDs)
    into an offscreen TBGRABitmap. Rebuilds strictly on resize/layout/AA changes;
    every 30 FPS frame simply performs a direct scanline memory copy. }
  TStaticLayerCache = class
  private
    FCacheBmp: TBGRABitmap;
    FTransform: TViewportTransform;
    FEnableAA: Boolean;
    FIsDirty: Boolean;
    FHasData: Boolean;
    FLayout: TRefineryLayout;
    FUnitSpecs: TUnitSpecArray;

    function SX(AX: Single): Single; inline;
    function SY(AY: Single): Single; inline;
    function SW(AW: Single): Single; inline;
    function SH(AH: Single): Single; inline;

    function ResolveUnitSpec(const ANode: TNodeLayout;
      out ASpec: TUnitSpec): Boolean;

    procedure DrawBackgroundGrid(ABmp: TBGRABitmap);
    procedure DrawProcessZoneHeaders(ABmp: TBGRABitmap);
    procedure DrawStaticPipes(ABmp: TBGRABitmap);
    procedure DrawStaticNodes(ABmp: TBGRABitmap);

    procedure DrawStorageTankShell(ABmp: TBGRABitmap; const R: TRectF2D;
      AIsFeedstock: Boolean);
    procedure DrawHeatExchangerShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawFurnaceShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawDistillationColumnShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawCondenserShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawFlareStackShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawControlValveShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawPumpShell(ABmp: TBGRABitmap; const R: TRectF2D);
    procedure DrawNodeLabel(ABmp: TBGRABitmap; const ANode: TNodeLayout;
      const ASpec: TUnitSpec; AHasSpec: Boolean);
  public
    constructor Create;
    destructor Destroy; override;

    { Assigns static refinery layout and unit specifications; marks cache dirty. }
    procedure SetScenarioData(const ALayout: TRefineryLayout;
      const AUnits: TUnitSpecArray);

    { Marks the cached static layer for rebuild on the next EnsureBuilt call. }
    procedure Invalidate; inline;

    { Ensures the cached bitmap matches the target viewport and AA setting.
      Rebuilds only when dimensions, AA setting, or scenario data changed. }
    function EnsureBuilt(AViewportW, AViewportH: Integer;
      AEnableAA: Boolean = True): Boolean;

    { Copies the cached static layer onto ADest using a zero-blend fast memory
      copy when dimensions match. }
    procedure BlitTo(ADest: TBGRABitmap); inline;

    property CacheBitmap: TBGRABitmap read FCacheBmp;
    property Transform: TViewportTransform read FTransform;
    property IsDirty: Boolean read FIsDirty;
  end;

// =============================================================================
// INLINE VIEWPORT COORDINATE MAPPING HELPERS
// =============================================================================
function CalcViewportTransform(AViewportW, AViewportH,
  AVirtualW, AVirtualH: Integer; APaddingPx: Single = 12.0): TViewportTransform;
function VToSX(const T: TViewportTransform; AX: Single): Single; inline;
function VToSY(const T: TViewportTransform; AY: Single): Single; inline;
function SToVX(const T: TViewportTransform; AX: Single): Single; inline;
function SToVY(const T: TViewportTransform; AY: Single): Single; inline;

implementation

function CalcViewportTransform(AViewportW, AViewportH,
  AVirtualW, AVirtualH: Integer; APaddingPx: Single): TViewportTransform;
var
  UsableW, UsableH, ScaleX, ScaleY: Single;
begin
  Result := Default(TViewportTransform);
  Result.ViewportW := Max(1, AViewportW);
  Result.ViewportH := Max(1, AViewportH);
  Result.VirtualW := Max(100, AVirtualW);
  Result.VirtualH := Max(100, AVirtualH);

  UsableW := Max(32.0, Result.ViewportW - (APaddingPx * 2.0));
  UsableH := Max(32.0, Result.ViewportH - (APaddingPx * 2.0));

  ScaleX := UsableW / Result.VirtualW;
  ScaleY := UsableH / Result.VirtualH;
  Result.Scale := Max(0.1, Min(ScaleX, ScaleY));
  Result.InvScale := 1.0 / Result.Scale;

  Result.OffsetX := (Result.ViewportW - (Result.VirtualW * Result.Scale)) * 0.5;
  Result.OffsetY := (Result.ViewportH - (Result.VirtualH * Result.Scale)) * 0.5;
end;

function VToSX(const T: TViewportTransform; AX: Single): Single;
begin
  Result := T.OffsetX + (AX * T.Scale);
end;

function VToSY(const T: TViewportTransform; AY: Single): Single;
begin
  Result := T.OffsetY + (AY * T.Scale);
end;

function SToVX(const T: TViewportTransform; AX: Single): Single;
begin
  Result := (AX - T.OffsetX) * T.InvScale;
end;

function SToVY(const T: TViewportTransform; AY: Single): Single;
begin
  Result := (AY - T.OffsetY) * T.InvScale;
end;

{ TStaticLayerCache }

constructor TStaticLayerCache.Create;
begin
  inherited Create;
  FCacheBmp := TBGRABitmap.Create(1, 1, PAL_CANVAS_BG);
  FTransform := CalcViewportTransform(1, 1, VIRTUAL_CANVAS_WIDTH, VIRTUAL_CANVAS_HEIGHT);
  FEnableAA := True;
  FIsDirty := True;
  FHasData := False;
  FLayout := Default(TRefineryLayout);
  FLayout.VirtualWidth := VIRTUAL_CANVAS_WIDTH;
  FLayout.VirtualHeight := VIRTUAL_CANVAS_HEIGHT;
  FLayout.GridSize := CANVAS_GRID_SIZE;
  FUnitSpecs := nil;
end;

destructor TStaticLayerCache.Destroy;
begin
  FreeAndNil(FCacheBmp);
  FUnitSpecs := nil;
  inherited Destroy;
end;

function TStaticLayerCache.SX(AX: Single): Single;
begin
  Result := FTransform.OffsetX + (AX * FTransform.Scale);
end;

function TStaticLayerCache.SY(AY: Single): Single;
begin
  Result := FTransform.OffsetY + (AY * FTransform.Scale);
end;

function TStaticLayerCache.SW(AW: Single): Single;
begin
  Result := AW * FTransform.Scale;
end;

function TStaticLayerCache.SH(AH: Single): Single;
begin
  Result := AH * FTransform.Scale;
end;

function TStaticLayerCache.ResolveUnitSpec(const ANode: TNodeLayout;
  out ASpec: TUnitSpec): Boolean;
var
  I: Integer;
begin
  if (ANode.UnitIndex >= 0) and (ANode.UnitIndex <= High(FUnitSpecs)) then
  begin
    ASpec := FUnitSpecs[ANode.UnitIndex];
    Exit(True);
  end;

  for I := 0 to High(FUnitSpecs) do
  begin
    if FUnitSpecs[I].UnitID = ANode.UnitID then
    begin
      ASpec := FUnitSpecs[I];
      Exit(True);
    end;
  end;

  ASpec := Default(TUnitSpec);
  Result := False;
end;

procedure TStaticLayerCache.SetScenarioData(const ALayout: TRefineryLayout;
  const AUnits: TUnitSpecArray);
var
  I: Integer;
begin
  FLayout := ALayout;
  if FLayout.VirtualWidth <= 0 then
    FLayout.VirtualWidth := VIRTUAL_CANVAS_WIDTH;
  if FLayout.VirtualHeight <= 0 then
    FLayout.VirtualHeight := VIRTUAL_CANVAS_HEIGHT;
  if FLayout.GridSize <= 0 then
    FLayout.GridSize := CANVAS_GRID_SIZE;

  SetLength(FUnitSpecs, Length(AUnits));
  for I := 0 to High(AUnits) do
    FUnitSpecs[I] := AUnits[I];

  FHasData := True;
  FIsDirty := True;
end;

procedure TStaticLayerCache.Invalidate;
begin
  FIsDirty := True;
end;

procedure TStaticLayerCache.DrawBackgroundGrid(ABmp: TBGRABitmap);
var
  StepPx, StartX, StartY, X, Y: Single;
  Idx, MajorEvery, W, H: Integer;
  Col: TBGRAPixel;
  BoxL, BoxT, BoxR, BoxB: Integer;
begin
  W := ABmp.Width;
  H := ABmp.Height;
  ABmp.Fill(PAL_CANVAS_BG);

  StepPx := Max(8.0, FLayout.GridSize * FTransform.Scale);
  MajorEvery := 5;

  // Align grid lines to virtual (0,0) across the full viewport
  Idx := Floor(-FTransform.OffsetX / StepPx);
  StartX := FTransform.OffsetX + (Idx * StepPx);
  X := StartX;
  while X < W do
  begin
    if (Idx mod MajorEvery) = 0 then
      Col := PAL_GRID_MAJOR
    else
      Col := PAL_GRID_MINOR;
    ABmp.DrawVertLine(Round(X), 0, H - 1, Col);
    X := X + StepPx;
    Inc(Idx);
  end;

  Idx := Floor(-FTransform.OffsetY / StepPx);
  StartY := FTransform.OffsetY + (Idx * StepPx);
  Y := StartY;
  while Y < H do
  begin
    if (Idx mod MajorEvery) = 0 then
      Col := PAL_GRID_MAJOR
    else
      Col := PAL_GRID_MINOR;
    ABmp.DrawHorizLine(0, Round(Y), W - 1, Col);
    Y := Y + StepPx;
    Inc(Idx);
  end;

  // Subtle blueprint work-area boundary frame
  BoxL := Round(SX(4));
  BoxT := Round(SY(4));
  BoxR := Round(SX(FLayout.VirtualWidth - 4));
  BoxB := Round(SY(FLayout.VirtualHeight - 4));
  ABmp.Rectangle(BoxL, BoxT, BoxR, BoxB, WithAlpha(PAL_GRID_MAJOR, 190), dmDrawWithTransparency);
end;

procedure TStaticLayerCache.DrawProcessZoneHeaders(ABmp: TBGRABitmap);
var
  FontPx: Integer;
  HeaderCol, DivCol: TBGRAPixel;
  YTop: Single;

  procedure DrawZone(AX1, AX2: Single; const ATitle: string);
  var
    MidX: Integer;
  begin
    MidX := Round(SX((AX1 + AX2) * 0.5));
    ABmp.TextOut(MidX, Round(YTop), ATitle, HeaderCol, taCenter);
  end;

begin
  FontPx := EnsureRange(Round(9.5 * FTransform.Scale), 8, 13);
  ABmp.FontName := 'Segoe UI';
  ABmp.FontHeight := FontPx;
  ABmp.FontStyle := [fsBold];
  if FEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  HeaderCol := WithAlpha(PAL_TEXT_SECONDARY, 125);
  DivCol := WithAlpha(PAL_GRID_MAJOR, 150);
  YTop := SY(10);

  DrawZone(15,  155, 'FEEDSTOCK');
  DrawZone(175, 380, 'PREHEAT & FURNACE');
  DrawZone(395, 625, 'DISTILLATION & OVERHEAD');
  DrawZone(635, 760, 'VALVES & PUMPS');
  DrawZone(775, 985, 'PRODUCT STORAGE');

  // Subtle vertical zone divider guides
  ABmp.DrawVertLine(Round(SX(165)), Round(SY(12)), Round(SY(FLayout.VirtualHeight - 12)), DivCol);
  ABmp.DrawVertLine(Round(SX(390)), Round(SY(12)), Round(SY(FLayout.VirtualHeight - 12)), DivCol);
  ABmp.DrawVertLine(Round(SX(618)), Round(SY(12)), Round(SY(FLayout.VirtualHeight - 12)), DivCol);
  ABmp.DrawVertLine(Round(SX(768)), Round(SY(12)), Round(SY(FLayout.VirtualHeight - 12)), DivCol);
end;

procedure TStaticLayerCache.DrawStaticPipes(ABmp: TBGRABitmap);
var
  I, J, PtCnt: Integer;
  Pts: array of TPointF;
  OuterW, InnerW, CoreW: Single;
  ProdCol: TBGRAPixel;
begin
  ABmp.LineCap := pecRound;
  ABmp.JoinStyle := pjsRound;

  OuterW := Max(5.0, 9.0 * FTransform.Scale);
  InnerW := Max(3.0, 6.2 * FTransform.Scale);
  CoreW  := Max(1.2, 2.2 * FTransform.Scale);

  for I := 0 to FLayout.PipeCount - 1 do
  begin
    PtCnt := FLayout.Pipes[I].PointCount;
    if PtCnt < 2 then
      Continue;

    SetLength(Pts, PtCnt);
    for J := 0 to PtCnt - 1 do
      Pts[J] := PointF(SX(FLayout.Pipes[I].Points[J].X),
                       SY(FLayout.Pipes[I].Points[J].Y));

    ProdCol := WithAlpha(GetProductColorBGRA(FLayout.Pipes[I].Product), 90);

    // 3-pass industrial pipe casing: outer metallic border, dark channel, product core
    if FEnableAA then
    begin
      ABmp.DrawPolyLineAntialias(Pts, PAL_PIPE_OUTLINE, OuterW);
      ABmp.DrawPolyLineAntialias(Pts, PAL_PIPE_CASING, InnerW);
      ABmp.DrawPolyLineAntialias(Pts, ProdCol, CoreW);
    end
    else
    begin
      for J := 0 to PtCnt - 2 do
      begin
        ABmp.DrawLine(
          Round(Pts[J].x), Round(Pts[J].y),
          Round(Pts[J + 1].x), Round(Pts[J + 1].y),
          PAL_PIPE_OUTLINE, False);
        ABmp.DrawLine(
          Round(Pts[J].x), Round(Pts[J].y),
          Round(Pts[J + 1].x), Round(Pts[J + 1].y),
          ProdCol, False);
      end;
    end;

    // Subtle flange/elbow joint rings at bends
    for J := 1 to PtCnt - 2 do
      ABmp.EllipseAntialias(Pts[J].x, Pts[J].y,
        OuterW * 0.42, OuterW * 0.42,
        PAL_PIPE_OUTLINE, Max(1.0, FTransform.Scale), PAL_STEEL_DARK);
  end;
end;

procedure TStaticLayerCache.DrawStorageTankShell(ABmp: TBGRABitmap;
  const R: TRectF2D; AIsFeedstock: Boolean);
var
  X1, Y1, X2, Y2, W, H, DomeH, StrokeW, TickY, TickX1, TickX2: Single;
  I: Integer;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  StrokeW := Max(1.2, 1.8 * FTransform.Scale);
  DomeH := Min(H * 0.14, 10.0 * FTransform.Scale);

  // Tank roof dome & structural shell
  ABmp.EllipseAntialias((X1 + X2) * 0.5, Y1 + DomeH * 0.5,
    W * 0.48, DomeH, PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_MID);

  // Main cylindrical vessel body with recessed interior window
  ABmp.RoundRectAntialias(X1, Y1 + DomeH * 0.35, X2, Y2,
    4.0 * FTransform.Scale, 4.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  ABmp.RectangleAntialias(
    X1 + 3.0 * FTransform.Scale,
    Y1 + DomeH * 0.65,
    X2 - 3.0 * FTransform.Scale,
    Y2 - 3.0 * FTransform.Scale,
    WithAlpha(PAL_STEEL_MID, 140), 1.0, PAL_TANK_INTERIOR);

  // Graduated level gauge ticks (25%, 50%, 75%)
  TickX1 := X1 + 4.0 * FTransform.Scale;
  TickX2 := TickX1 + 6.0 * FTransform.Scale;
  for I := 1 to 3 do
  begin
    TickY := Y2 - ((Y2 - (Y1 + DomeH)) * (I * 0.25));
    ABmp.DrawLineAntialias(TickX1, TickY, TickX2, TickY,
      WithAlpha(PAL_STEEL_OUTLINE, 150), 1.0);
  end;

  // Heavy base foundation plinth for main feedstock tank
  if AIsFeedstock then
    ABmp.RectangleAntialias(X1 - 3.0 * FTransform.Scale, Y2,
      X2 + 3.0 * FTransform.Scale, Y2 + 4.0 * FTransform.Scale,
      PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_LIGHT);
end;

procedure TStaticLayerCache.DrawHeatExchangerShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, MidY, Rad, StrokeW: Single;
  CoilPts: array of TPointF;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  MidY := (Y1 + Y2) * 0.5;
  Rad := H * 0.46;
  StrokeW := Max(1.2, 1.8 * FTransform.Scale);

  // Shell-and-tube horizontal capsule body
  ABmp.RoundRectAntialias(X1, Y1, X2, Y2, Rad, Rad,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Vertical baffle flange rings
  ABmp.DrawLineAntialias(X1 + W * 0.18, Y1 + 2.0, X1 + W * 0.18, Y2 - 2.0,
    PAL_STEEL_LIGHT, Max(1.0, 1.2 * FTransform.Scale));
  ABmp.DrawLineAntialias(X2 - W * 0.18, Y1 + 2.0, X2 - W * 0.18, Y2 - 2.0,
    PAL_STEEL_LIGHT, Max(1.0, 1.2 * FTransform.Scale));

  // Internal serpentine heat-transfer coil symbol
  SetLength(CoilPts, 6);
  CoilPts[0] := PointF(X1 + W * 0.14, MidY);
  CoilPts[1] := PointF(X1 + W * 0.30, Y1 + H * 0.28);
  CoilPts[2] := PointF(X1 + W * 0.44, Y2 - H * 0.28);
  CoilPts[3] := PointF(X1 + W * 0.58, Y1 + H * 0.28);
  CoilPts[4] := PointF(X1 + W * 0.72, Y2 - H * 0.28);
  CoilPts[5] := PointF(X1 + W * 0.86, MidY);
  ABmp.DrawPolyLineAntialias(CoilPts, WithAlpha(PAL_TEXT_SECONDARY, 190),
    Max(1.2, 1.6 * FTransform.Scale));
end;

procedure TStaticLayerCache.DrawFurnaceShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, StackW, StackH, StrokeW: Single;
  BodyTop: Single;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  StrokeW := Max(1.2, 1.8 * FTransform.Scale);

  // Top exhaust flue stack
  StackW := W * 0.36;
  StackH := H * 0.26;
  BodyTop := Y1 + StackH;

  ABmp.RectangleAntialias(
    (X1 + X2 - StackW) * 0.5, Y1,
    (X1 + X2 + StackW) * 0.5, BodyTop + 2.0,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_MID);

  // Main refractory furnace firebox casing
  ABmp.RoundRectAntialias(X1, BodyTop, X2, Y2,
    4.0 * FTransform.Scale, 4.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Dark combustion chamber viewport (dynamic burner glow rendered over this)
  ABmp.RoundRectAntialias(
    X1 + W * 0.14, BodyTop + H * 0.12,
    X2 - W * 0.14, Y2 - H * 0.14,
    3.0 * FTransform.Scale, 3.0 * FTransform.Scale,
    PAL_STEEL_LIGHT, 1.0, PAL_TANK_INTERIOR);

  // Structural base legs
  ABmp.RectangleAntialias(X1 - 2.0 * FTransform.Scale, Y2,
    X2 + 2.0 * FTransform.Scale, Y2 + 4.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_LIGHT);
end;

procedure TStaticLayerCache.DrawDistillationColumnShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, CapR, StrokeW, TrayY: Single;
  I: Integer;
  TrayCol: TBGRAPixel;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  CapR := W * 0.44;
  StrokeW := Max(1.4, 2.0 * FTransform.Scale);

  // Tall fractional distillation vessel with hemispherical head/sump
  ABmp.RoundRectAntialias(X1, Y1, X2, Y2, CapR, CapR * 0.85,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Inner column cavity
  ABmp.RoundRectAntialias(
    X1 + 4.0 * FTransform.Scale, Y1 + 5.0 * FTransform.Scale,
    X2 - 4.0 * FTransform.Scale, Y2 - 5.0 * FTransform.Scale,
    CapR * 0.78, CapR * 0.70,
    WithAlpha(PAL_STEEL_LIGHT, 120), 1.0, PAL_TANK_INTERIOR);

  // Internal horizontal fractionation trays (separating LPG..Residue zones)
  TrayCol := WithAlpha(PAL_STEEL_OUTLINE, 155);
  for I := 1 to 6 do
  begin
    TrayY := Y1 + (H * (0.14 + (I - 1) * 0.135));
    if (I and 1) = 1 then
      ABmp.DrawLineAntialias(X1 + 6.0 * FTransform.Scale, TrayY,
        X2 - 12.0 * FTransform.Scale, TrayY, TrayCol, Max(1.0, 1.4 * FTransform.Scale))
    else
      ABmp.DrawLineAntialias(X1 + 12.0 * FTransform.Scale, TrayY,
        X2 - 6.0 * FTransform.Scale, TrayY, TrayCol, Max(1.0, 1.4 * FTransform.Scale));
  end;

  // Heavy tower support skirt
  ABmp.RectangleAntialias(X1 + W * 0.12, Y2 - 2.0,
    X2 - W * 0.12, Y2 + 6.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_MID);
end;

procedure TStaticLayerCache.DrawCondenserShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, FanR, MidY, StrokeW: Single;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  MidY := (Y1 + Y2) * 0.5;
  FanR := Min(W * 0.20, H * 0.34);
  StrokeW := Max(1.2, 1.8 * FTransform.Scale);

  // Cooling bank housing
  ABmp.RoundRectAntialias(X1, Y1, X2, Y2,
    4.0 * FTransform.Scale, 4.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Twin overhead cooling fan shrouds
  ABmp.EllipseAntialias(X1 + W * 0.30, MidY, FanR, FanR,
    PAL_STEEL_LIGHT, Max(1.0, 1.3 * FTransform.Scale), PAL_TANK_INTERIOR);
  ABmp.EllipseAntialias(X1 + W * 0.70, MidY, FanR, FanR,
    PAL_STEEL_LIGHT, Max(1.0, 1.3 * FTransform.Scale), PAL_TANK_INTERIOR);
end;

procedure TStaticLayerCache.DrawFlareStackShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, MidX, PipeW, StrokeW, YStep: Single;
  I: Integer;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  MidX := (X1 + X2) * 0.5;
  PipeW := Max(4.0, W * 0.28);
  StrokeW := Max(1.1, 1.5 * FTransform.Scale);

  // Support lattice legs (tapered derrick frame)
  ABmp.DrawLineAntialias(MidX - PipeW * 0.8, Y1 + H * 0.16, X1 + 2.0, Y2,
    PAL_STEEL_LIGHT, StrokeW);
  ABmp.DrawLineAntialias(MidX + PipeW * 0.8, Y1 + H * 0.16, X2 - 2.0, Y2,
    PAL_STEEL_LIGHT, StrokeW);

  // Cross-bracing rungs
  for I := 1 to 4 do
  begin
    YStep := Y1 + H * (0.24 + I * 0.16);
    ABmp.DrawLineAntialias(X1 + W * 0.18, YStep, X2 - W * 0.18, YStep,
      WithAlpha(PAL_STEEL_LIGHT, 160), 1.0);
  end;

  // Central flare riser chimney
  ABmp.RectangleAntialias(
    MidX - PipeW * 0.5, Y1 + H * 0.10,
    MidX + PipeW * 0.5, Y2,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Flare burner tip nozzle
  ABmp.RectangleAntialias(
    MidX - PipeW * 0.72, Y1 + H * 0.04,
    MidX + PipeW * 0.72, Y1 + H * 0.14,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_MID);

  // Concrete anchor pad
  ABmp.RectangleAntialias(X1, Y2 - 2.0, X2, Y2 + 3.0 * FTransform.Scale,
    PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_LIGHT);
end;

procedure TStaticLayerCache.DrawControlValveShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, MidX, MidY, StrokeW: Single;
  TriPts: array of TPointF;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  MidX := (X1 + X2) * 0.5;
  MidY := Y1 + H * 0.54;
  StrokeW := Max(1.1, 1.6 * FTransform.Scale);

  // Classic P&ID bowtie valve symbol (two opposing triangles)
  SetLength(TriPts, 4);
  TriPts[0] := PointF(X1, Y1 + H * 0.22);
  TriPts[1] := PointF(X2, Y2);
  TriPts[2] := PointF(X2, Y1 + H * 0.22);
  TriPts[3] := PointF(X1, Y2);
  ABmp.FillPolyAntialias(TriPts, PAL_STEEL_DARK);
  ABmp.DrawPolygonAntialias(TriPts, PAL_STEEL_OUTLINE, StrokeW);

  // Actuator stem & diaphragm dome on top
  ABmp.DrawLineAntialias(MidX, MidY, MidX, Y1, PAL_STEEL_OUTLINE, StrokeW);
  ABmp.EllipseAntialias(MidX, Y1, W * 0.26, H * 0.18,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_MID);
end;

procedure TStaticLayerCache.DrawPumpShell(ABmp: TBGRABitmap;
  const R: TRectF2D);
var
  X1, Y1, X2, Y2, W, H, MidX, MidY, Rad, StrokeW: Single;
begin
  X1 := SX(R.X);
  Y1 := SY(R.Y);
  W  := SW(R.W);
  H  := SH(R.H);
  X2 := X1 + W;
  Y2 := Y1 + H;
  MidX := (X1 + X2) * 0.5;
  MidY := (Y1 + Y2) * 0.5;
  Rad := Min(W, H) * 0.44;
  StrokeW := Max(1.2, 1.7 * FTransform.Scale);

  // Base pedestal
  ABmp.RectangleAntialias(MidX - Rad * 0.85, MidY + Rad * 0.65,
    MidX + Rad * 0.85, Y2 + 1.0,
    PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_MID);

  // Centrifugal pump circular volute casing
  ABmp.EllipseAntialias(MidX, MidY, Rad, Rad,
    PAL_STEEL_OUTLINE, StrokeW, PAL_STEEL_DARK);

  // Tangential discharge flange nozzle
  ABmp.RectangleAntialias(MidX, MidY - Rad,
    X2 + 1.0, MidY - Rad * 0.45,
    PAL_STEEL_OUTLINE, 1.0, PAL_STEEL_MID);
end;

procedure TStaticLayerCache.DrawNodeLabel(ABmp: TBGRABitmap;
  const ANode: TNodeLayout; const ASpec: TUnitSpec; AHasSpec: Boolean);
var
  FontPx, SubFontPx: Integer;
  XPos, YPos: Single;
  Align: TAlignment;
  ProdLabel: string;
begin
  FontPx := EnsureRange(Round(10.5 * FTransform.Scale), 9, 14);
  SubFontPx := EnsureRange(Round(8.5 * FTransform.Scale), 8, 11);

  ABmp.FontName := 'Segoe UI';
  ABmp.FontHeight := FontPx;
  ABmp.FontStyle := [fsBold];
  if FEnableAA then
    ABmp.FontQuality := fqFineAntialiasing
  else
    ABmp.FontQuality := fqSystem;

  // Product storage tanks (LabelOffsetY = 0) place ID + Product cleanly to the right
  if (Abs(ANode.LabelOffsetY) < 0.5) and AHasSpec and (ASpec.UnitRole = urProduct) then
  begin
    XPos := SX(ANode.Bounds.X + ANode.Bounds.W + 8.0);
    YPos := SY(ANode.Bounds.Y + 6.0);
    Align := taLeftJustify;
    ABmp.TextOut(Round(XPos), Round(YPos), string(ANode.UnitID), PAL_TEXT_PRIMARY, Align);

    ProdLabel := ProductTypeToStr(ASpec.Product);
    ABmp.FontHeight := SubFontPx;
    ABmp.FontStyle := [];
    ABmp.TextOut(Round(XPos), Round(YPos + FontPx + 2.0), ProdLabel,
      GetProductColorBGRA(ASpec.Product), Align);
  end
  else
  begin
    XPos := SX(ANode.Bounds.X + ANode.Bounds.W * 0.5);
    Align := taCenter;
    if ANode.LabelOffsetY < 0.0 then
      YPos := SY(ANode.Bounds.Y + ANode.LabelOffsetY)
    else
      YPos := SY(ANode.Bounds.Y + ANode.Bounds.H + ANode.LabelOffsetY - 4.0);

    ABmp.TextOut(Round(XPos), Round(YPos), string(ANode.UnitID), PAL_TEXT_PRIMARY, Align);
  end;
end;

procedure TStaticLayerCache.DrawStaticNodes(ABmp: TBGRABitmap);
var
  I: Integer;
  Node: TNodeLayout;
  Spec: TUnitSpec;
  HasSpec: Boolean;
begin
  for I := 0 to FLayout.NodeCount - 1 do
  begin
    Node := FLayout.Nodes[I];
    HasSpec := ResolveUnitSpec(Node, Spec);

    if HasSpec then
    begin
      case Spec.UnitType of
        utStorageTank:
          DrawStorageTankShell(ABmp, Node.Bounds, Spec.UnitRole = urFeedstock);
        utHeatExchanger:
          DrawHeatExchangerShell(ABmp, Node.Bounds);
        utFurnace:
          DrawFurnaceShell(ABmp, Node.Bounds);
        utDistillationColumn:
          DrawDistillationColumnShell(ABmp, Node.Bounds);
        utCondenser:
          DrawCondenserShell(ABmp, Node.Bounds);
        utFlareStack:
          DrawFlareStackShell(ABmp, Node.Bounds);
        utControlValve:
          DrawControlValveShell(ABmp, Node.Bounds);
        utPump:
          DrawPumpShell(ABmp, Node.Bounds);
      else
        DrawStorageTankShell(ABmp, Node.Bounds, False);
      end;
    end
    else
      DrawStorageTankShell(ABmp, Node.Bounds, False);

    DrawNodeLabel(ABmp, Node, Spec, HasSpec);
  end;
end;

function TStaticLayerCache.EnsureBuilt(AViewportW, AViewportH: Integer;
  AEnableAA: Boolean): Boolean;
var
  NeedRebuild: Boolean;
begin
  if (AViewportW <= 0) or (AViewportH <= 0) then
    Exit(False);

  NeedRebuild := FIsDirty or
                 (FCacheBmp.Width <> AViewportW) or
                 (FCacheBmp.Height <> AViewportH) or
                 (FEnableAA <> AEnableAA);

  if not NeedRebuild then
    Exit(False);

  FEnableAA := AEnableAA;
  if (FCacheBmp.Width <> AViewportW) or (FCacheBmp.Height <> AViewportH) then
    FCacheBmp.SetSize(AViewportW, AViewportH);

  FTransform := CalcViewportTransform(
    AViewportW, AViewportH,
    FLayout.VirtualWidth, FLayout.VirtualHeight);

  DrawBackgroundGrid(FCacheBmp);
  DrawProcessZoneHeaders(FCacheBmp);

  if FHasData then
  begin
    DrawStaticPipes(FCacheBmp);
    DrawStaticNodes(FCacheBmp);
  end;

  FIsDirty := False;
  Result := True;
end;

procedure TStaticLayerCache.BlitTo(ADest: TBGRABitmap);
begin
  if (ADest = nil) or (FCacheBmp = nil) then
    Exit;

  if (ADest.Width = FCacheBmp.Width) and (ADest.Height = FCacheBmp.Height) and
     (FCacheBmp.NbPixels > 0) then
    // Fastest possible full-frame copy (direct contiguous memory move, zero blending)
    Move(FCacheBmp.Data^, ADest.Data^, FCacheBmp.NbPixels * SizeOf(TBGRAPixel))
  else
    ADest.PutImage(0, 0, FCacheBmp, dmSet);
end;

end.
