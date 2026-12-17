unit uCanvasRenderer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, Math,
  BGRABitmap, BGRABitmapTypes,
  uConstants, uTypes, uScenarioLoader, uColorPalette,
  uStaticLayerCache, uDynamicLayer, uParticleSystem, uOverlayLayer;

const
  HIT_TEST_PADDING_V = 6.0; // Virtual-space click tolerance for compact valves/pumps

type
  { Master 4-layer BGRABitmap P&ID compositor optimized for 30 FPS Win32 (i386).
    Pipeline per frame (zero heap allocations):
      1. StaticLayerCache -> fast contiguous memory blit into BackBuffer
      2. DynamicLayer     -> animated pipes, tank fills, flames, fans, impellers
      3. ParticleSystem   -> flare smoke/flames, steam, leaks, sparks
      4. OverlayLayer     -> Thermal/Pressure LUT heatmaps, hover tooltip, banners
    Presents to any LCL TCanvas via opaque DIB blit for flicker-free rendering. }
  TCanvasRenderer = class
  private
    FBackBuffer: TBGRABitmap;
    FStaticLayer: TStaticLayerCache;
    FDynamicLayer: TDynamicLayer;
    FParticleSys: TParticleSystem;
    FOverlayLayer: TOverlayLayer;

    FLayout: TRefineryLayout;
    FHasScenario: Boolean;
    FHasRenderedFrame: Boolean;

    FOverlayMode: TOverlayMode;
    FEnableAA: Boolean;
    FSelectedUnitIdx: Integer;
    FHoveredUnitIdx: Integer;

    // Lightweight FPS & frame-time diagnostics
    FShowPerfOverlay: Boolean;
    FLastFrameMs: Single;
    FCurrentFPS: Single;
    FFpsAccumFrames: Integer;
    FFpsWindowStartMs: QWord;

    procedure EnsureBackBufferSize(AWidth, AHeight: Integer); inline;
    procedure UpdatePerfStats(AFrameStartMs: QWord); inline;
    procedure DrawPerfOverlay(ABmp: TBGRABitmap);
  public
    constructor Create;
    destructor Destroy; override;

    { Binds static refinery P&ID layout and unit specs to all render layers. }
    procedure SetScenarioData(const ALayout: TRefineryLayout;
      const AUnits: TUnitSpecArray); overload;
    procedure SetScenarioData(const AScenario: TScenarioPack); overload;

    { Resets animated phases, clears active particles, and clears hover state. }
    procedure ResetVisuals;

    { Explicitly resizes backbuffer and invalidates static cache on viewport resize. }
    procedure Resize(AWidth, AHeight: Integer);

    { Forces rebuild of the static background/equipment layer on the next frame. }
    procedure InvalidateStaticLayer; inline;

    { Advances animations/particles and composites all 4 layers into BackBuffer.
      Call from the 30 FPS UI render timer, then invalidate the paint surface. }
    procedure RenderFrame(AViewportW, AViewportH: Integer; ADeltaSec: Single;
      const ASnapshot: TSimStateSnapshot);

    { Presents the already-composited BackBuffer to an LCL TCanvas (OnPaint).
      Performs an opaque blit with zero re-rendering overhead. }
    procedure PresentToCanvas(ACanvas: TCanvas; AX: Integer = 0; AY: Integer = 0); inline;

    { Converts physical screen coordinates into virtual P&ID coordinates (1000x520). }
    procedure ScreenToVirtual(AScreenX, AScreenY: Integer;
      out AVirtX, AVirtY: Single); inline;

    { Performs pixel-accurate hit-testing against all P&ID equipment nodes.
      Exact bounding-box hits take priority over padded hits for tight layouts.
      Returns the unit's array index (0..UnitCount-1), or -1 if empty space. }
    function HitTestUnitIndex(AScreenX, AScreenY: Integer): Integer;
    function HitTestUnit(AScreenX, AScreenY: Integer;
      out AUnitID: TShortID): Integer;

    { Updates hovered unit index from mouse position. Returns True if changed. }
    function UpdateHoverFromMouse(AScreenX, AScreenY: Integer): Boolean;

    { Selects a unit by index or UnitID (-1 or '' clears selection). }
    procedure SelectUnitByIndex(AUnitIndex: Integer);
    procedure SelectUnitByID(const AUnitID: TShortID);

    { Diagnostic overlay and quality controls. }
    procedure SetOverlayMode(AMode: TOverlayMode);
    procedure SetAntiAliasing(AEnabled: Boolean);

    { Saves the current rendered frame to disk (PNG/BMP by extension). }
    function ExportScreenshot(const AFilePath: string): Boolean;

    function GetTransform: TViewportTransform; inline;
    function GetParticleCount: Integer; inline;

    property BackBuffer: TBGRABitmap read FBackBuffer;
    property OverlayMode: TOverlayMode read FOverlayMode write SetOverlayMode;
    property EnableAA: Boolean read FEnableAA write SetAntiAliasing;
    property SelectedUnitIndex: Integer read FSelectedUnitIdx write SelectUnitByIndex;
    property HoveredUnitIndex: Integer read FHoveredUnitIdx write FHoveredUnitIdx;
    property ShowPerfOverlay: Boolean read FShowPerfOverlay write FShowPerfOverlay;
    property CurrentFPS: Single read FCurrentFPS;
    property LastFrameMs: Single read FLastFrameMs;
    property HasRenderedFrame: Boolean read FHasRenderedFrame;
  end;

implementation

{ TCanvasRenderer }

constructor TCanvasRenderer.Create;
begin
  inherited Create;
  FBackBuffer := TBGRABitmap.Create(1, 1, PAL_CANVAS_BG);
  FStaticLayer := TStaticLayerCache.Create;
  FDynamicLayer := TDynamicLayer.Create;
  FParticleSys := TParticleSystem.Create;
  FOverlayLayer := TOverlayLayer.Create;

  FLayout := Default(TRefineryLayout);
  FHasScenario := False;
  FHasRenderedFrame := False;

  FOverlayMode := omNormal;
  FEnableAA := True;
  FSelectedUnitIdx := -1;
  FHoveredUnitIdx := -1;

  FShowPerfOverlay := False;
  FLastFrameMs := 0.0;
  FCurrentFPS := 0.0;
  FFpsAccumFrames := 0;
  FFpsWindowStartMs := GetTickCount64;
end;

destructor TCanvasRenderer.Destroy;
begin
  FreeAndNil(FOverlayLayer);
  FreeAndNil(FParticleSys);
  FreeAndNil(FDynamicLayer);
  FreeAndNil(FStaticLayer);
  FreeAndNil(FBackBuffer);
  inherited Destroy;
end;

procedure TCanvasRenderer.EnsureBackBufferSize(AWidth, AHeight: Integer);
begin
  if (FBackBuffer.Width <> AWidth) or (FBackBuffer.Height <> AHeight) then
    FBackBuffer.SetSize(AWidth, AHeight);
end;

procedure TCanvasRenderer.UpdatePerfStats(AFrameStartMs: QWord);
var
  NowMs, WindowElapsed: QWord;
begin
  NowMs := GetTickCount64;
  if NowMs >= AFrameStartMs then
    FLastFrameMs := NowMs - AFrameStartMs;

  Inc(FFpsAccumFrames);
  if NowMs >= FFpsWindowStartMs then
  begin
    WindowElapsed := NowMs - FFpsWindowStartMs;
    if WindowElapsed >= 500 then
    begin
      FCurrentFPS := (FFpsAccumFrames * 1000.0) / WindowElapsed;
      FFpsAccumFrames := 0;
      FFpsWindowStartMs := NowMs;
    end;
  end;
end;

procedure TCanvasRenderer.DrawPerfOverlay(ABmp: TBGRABitmap);
var
  PerfStr: string;
  BoxW, BoxX, BoxY: Integer;
begin
  if (ABmp.Width < 180) or (ABmp.Height < 40) then
    Exit;

  PerfStr := Format('%.1f FPS | %.1f ms | P:%d',
    [FCurrentFPS, FLastFrameMs, FParticleSys.ActiveCount]);

  ABmp.FontName := 'Segoe UI';
  ABmp.FontHeight := 10;
  ABmp.FontStyle := [];
  ABmp.FontQuality := fqSystem;

  BoxW := 152;
  BoxX := ABmp.Width - BoxW - 10;
  BoxY := ABmp.Height - 26;

  ABmp.FillRoundRectAntialias(BoxX, BoxY, BoxX + BoxW, BoxY + 18,
    3.0, 3.0, PAL_PANEL_GLASS);
  ABmp.TextOut(BoxX + (BoxW div 2), BoxY + 3, PerfStr, PAL_TEXT_SECONDARY, taCenter);
end;

procedure TCanvasRenderer.SetScenarioData(const ALayout: TRefineryLayout;
  const AUnits: TUnitSpecArray);
begin
  FLayout := ALayout;
  FHasScenario := True;
  FStaticLayer.SetScenarioData(ALayout, AUnits);
  FDynamicLayer.SetLayout(ALayout);
  FParticleSys.Clear;
  FHasRenderedFrame := False;
end;

procedure TCanvasRenderer.SetScenarioData(const AScenario: TScenarioPack);
begin
  SetScenarioData(AScenario.Layout, AScenario.Units);
end;

procedure TCanvasRenderer.ResetVisuals;
begin
  FDynamicLayer.ResetAnimation;
  FParticleSys.Clear;
  FHoveredUnitIdx := -1;
  FStaticLayer.Invalidate;
  FHasRenderedFrame := False;
end;

procedure TCanvasRenderer.Resize(AWidth, AHeight: Integer);
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit;

  EnsureBackBufferSize(AWidth, AHeight);
  FStaticLayer.EnsureBuilt(AWidth, AHeight, FEnableAA);
end;

procedure TCanvasRenderer.InvalidateStaticLayer;
begin
  FStaticLayer.Invalidate;
end;

procedure TCanvasRenderer.RenderFrame(AViewportW, AViewportH: Integer;
  ADeltaSec: Single; const ASnapshot: TSimStateSnapshot);
var
  FrameStartMs: QWord;
  IsAnimPaused: Boolean;
  Trans: TViewportTransform;
begin
  if (AViewportW <= 0) or (AViewportH <= 0) then
    Exit;

  FrameStartMs := GetTickCount64;
  EnsureBackBufferSize(AViewportW, AViewportH);

  // Layer 1: Ensure static blueprint/equipment cache matches viewport, then fast blit
  FStaticLayer.EnsureBuilt(AViewportW, AViewportH, FEnableAA);
  FStaticLayer.BlitTo(FBackBuffer);

  if not FHasScenario then
  begin
    FHasRenderedFrame := True;
    UpdatePerfStats(FrameStartMs);
    Exit;
  end;

  Trans := FStaticLayer.Transform;
  IsAnimPaused := (not (ASnapshot.GameState in [gsRunning, gsESD])) or
                  (ASnapshot.TimeScale <= TIME_SCALE_PAUSED);

  // Layer 2: Update & render live animated pipes, equipment, and status decorators
  FDynamicLayer.UpdateAnimation(ADeltaSec, ASnapshot, IsAnimPaused);
  FDynamicLayer.Render(
    FBackBuffer, Trans, FLayout, ASnapshot,
    FSelectedUnitIdx, FHoveredUnitIdx, FEnableAA);

  // Layer 3: Update & render refinery particle effects (flare, smoke, steam, leaks)
  FParticleSys.Update(ADeltaSec, FLayout, ASnapshot, IsAnimPaused);
  FParticleSys.Render(FBackBuffer, Trans, FEnableAA);

  // Layer 4: Update & render diagnostic heatmaps, hover tooltip, and state banners
  FOverlayLayer.UpdateAnimation(ADeltaSec);
  FOverlayLayer.Render(
    FBackBuffer, Trans, FLayout, ASnapshot,
    FOverlayMode, FHoveredUnitIdx, FEnableAA);

  if FShowPerfOverlay then
    DrawPerfOverlay(FBackBuffer);

  FHasRenderedFrame := True;
  UpdatePerfStats(FrameStartMs);
end;

procedure TCanvasRenderer.PresentToCanvas(ACanvas: TCanvas; AX, AY: Integer);
begin
  if (ACanvas = nil) or (FBackBuffer = nil) then
    Exit;

  // Opaque = True skips alpha-blending against background for max Win32 BitBlt speed
  FBackBuffer.Draw(ACanvas, AX, AY, True);
end;

procedure TCanvasRenderer.ScreenToVirtual(AScreenX, AScreenY: Integer;
  out AVirtX, AVirtY: Single);
var
  Trans: TViewportTransform;
begin
  Trans := FStaticLayer.Transform;
  AVirtX := SToVX(Trans, AScreenX);
  AVirtY := SToVY(Trans, AScreenY);
end;

function TCanvasRenderer.HitTestUnitIndex(AScreenX, AScreenY: Integer): Integer;
var
  VX, VY, BestPadDistSq, DX, DY, DistSq: Single;
  I, BestPadUnit: Integer;
  R: TRectF2D;
  CX, CY: Single;
begin
  Result := -1;
  if not FHasScenario then
    Exit(-1);

  ScreenToVirtual(AScreenX, AScreenY, VX, VY);
  BestPadUnit := -1;
  BestPadDistSq := 1E20;

  for I := 0 to FLayout.NodeCount - 1 do
  begin
    if FLayout.Nodes[I].UnitIndex < 0 then
      Continue;

    R := FLayout.Nodes[I].Bounds;

    // Exact bounding-box hit returns immediately
    if (VX >= R.X) and (VX <= R.X + R.W) and
       (VY >= R.Y) and (VY <= R.Y + R.H) then
      Exit(FLayout.Nodes[I].UnitIndex);

    // Fallback padded hit prefers closest unit center (helpful for small valves/pumps)
    if (VX >= R.X - HIT_TEST_PADDING_V) and (VX <= R.X + R.W + HIT_TEST_PADDING_V) and
       (VY >= R.Y - HIT_TEST_PADDING_V) and (VY <= R.Y + R.H + HIT_TEST_PADDING_V) then
    begin
      CX := R.X + (R.W * 0.5);
      CY := R.Y + (R.H * 0.5);
      DX := VX - CX;
      DY := VY - CY;
      DistSq := (DX * DX) + (DY * DY);
      if DistSq < BestPadDistSq then
      begin
        BestPadDistSq := DistSq;
        BestPadUnit := FLayout.Nodes[I].UnitIndex;
      end;
    end;
  end;

  Result := BestPadUnit;
end;

function TCanvasRenderer.HitTestUnit(AScreenX, AScreenY: Integer;
  out AUnitID: TShortID): Integer;
var
  I: Integer;
begin
  AUnitID := '';
  Result := HitTestUnitIndex(AScreenX, AScreenY);
  if Result < 0 then
    Exit;

  for I := 0 to FLayout.NodeCount - 1 do
  begin
    if FLayout.Nodes[I].UnitIndex = Result then
    begin
      AUnitID := FLayout.Nodes[I].UnitID;
      Exit;
    end;
  end;
end;

function TCanvasRenderer.UpdateHoverFromMouse(AScreenX,
  AScreenY: Integer): Boolean;
var
  NewHover: Integer;
begin
  NewHover := HitTestUnitIndex(AScreenX, AScreenY);
  Result := NewHover <> FHoveredUnitIdx;
  FHoveredUnitIdx := NewHover;
end;

procedure TCanvasRenderer.SelectUnitByIndex(AUnitIndex: Integer);
begin
  if AUnitIndex < 0 then
    FSelectedUnitIdx := -1
  else
    FSelectedUnitIdx := AUnitIndex;
end;

procedure TCanvasRenderer.SelectUnitByID(const AUnitID: TShortID);
var
  I: Integer;
begin
  if AUnitID = '' then
  begin
    FSelectedUnitIdx := -1;
    Exit;
  end;

  for I := 0 to FLayout.NodeCount - 1 do
  begin
    if FLayout.Nodes[I].UnitID = AUnitID then
    begin
      FSelectedUnitIdx := FLayout.Nodes[I].UnitIndex;
      Exit;
    end;
  end;
end;

procedure TCanvasRenderer.SetOverlayMode(AMode: TOverlayMode);
begin
  FOverlayMode := AMode;
end;

procedure TCanvasRenderer.SetAntiAliasing(AEnabled: Boolean);
begin
  if FEnableAA = AEnabled then
    Exit;
  FEnableAA := AEnabled;
  FStaticLayer.Invalidate;
end;

function TCanvasRenderer.ExportScreenshot(const AFilePath: string): Boolean;
begin
  Result := False;
  if (FBackBuffer = nil) or (not FHasRenderedFrame) or (Trim(AFilePath) = '') then
    Exit(False);

  try
    FBackBuffer.SaveToFile(AFilePath);
    Result := True;
  except
    Result := False;
  end;
end;

function TCanvasRenderer.GetTransform: TViewportTransform;
begin
  Result := FStaticLayer.Transform;
end;

function TCanvasRenderer.GetParticleCount: Integer;
begin
  Result := FParticleSys.ActiveCount;
end;

end.

