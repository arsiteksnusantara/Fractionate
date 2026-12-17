unit uColorPalette;

{$mode objfpc}{$H+}

interface

uses
  Graphics, Math, BGRABitmapTypes, uTypes;

const
  // ===========================================================================
  // LCL / TACHART UI THEME COLORS ($00BBGGRR - Industrial SCADA Dark Palette)
  // ===========================================================================
  CL_UI_BG_DARK        : TColor = $0019120D; // #0D1219 Canvas & deep backdrop
  CL_UI_PANEL_BG       : TColor = $00241B14; // #141B24 Primary dock panels
  CL_UI_CARD_BG        : TColor = $0031251C; // #1C2531 Inspector cards & headers
  CL_UI_INPUT_BG       : TColor = $002A2018; // #18202A Input / gauge track fill
  CL_UI_BORDER         : TColor = $004B3A2D; // #2D3A4B Panel dividers
  CL_UI_BORDER_BRIGHT  : TColor = $00665242; // #425266 Active control borders

  CL_UI_TEXT_PRIMARY   : TColor = $00F5EEE8; // #E8EEF5 Primary data readout
  CL_UI_TEXT_SECONDARY : TColor = $00B29E8E; // #8E9EB2 Labels & units
  CL_UI_TEXT_DIM       : TColor = $007D695A; // #5A697D Timestamps & subtle hints

  CL_UI_ACCENT_CYAN    : TColor = $00FFD400; // #00D4FF SCADA highlight & selection
  CL_UI_STATUS_NORMAL  : TColor = $005EC522; // #22C55E Nominal / OK
  CL_UI_STATUS_WARNING : TColor = $000B9EF5; // #F59E0B Warning / Alert
  CL_UI_STATUS_CRIT    : TColor = $004444EF; // #EF4444 Critical alarm
  CL_UI_STATUS_ESD     : TColor = $002626DC; // #DC2626 Emergency shutdown
  CL_UI_STATUS_MAINT   : TColor = $00F6823B; // #3B82F6 Maintenance active
  CL_UI_STATUS_OFFLINE : TColor = $00695547; // #475569 Unit stopped / offline

  // TAChart real-time telemetry series colors
  CL_CHART_TEMP        : TColor = $003C92FB; // #FB923C Temperature (Orange)
  CL_CHART_PRESSURE    : TColor = $00F8BD38; // #38BDF8 Pressure (Sky Blue)
  CL_CHART_FLOW        : TColor = $0099D334; // #34D399 Flow rate (Emerald)
  CL_CHART_GRID        : TColor = $003C2D20; // #202D3C Subtle chart grid

  // Thermal & pressure normalization bounds for heatmap LUTs
  THERMAL_LUT_MIN_C    = 25.0;
  THERMAL_LUT_MAX_C    = 415.0;
  THERMAL_LUT_INV_SPAN = 255.0 / (THERMAL_LUT_MAX_C - THERMAL_LUT_MIN_C);

type
  TColorLUT256 = array[0..255] of TBGRAPixel;

var
  // ===========================================================================
  // PRECOMPUTED BGRABITMAP COLORS (Platform-safe channel order, zero alloc)
  // ===========================================================================
  PAL_CANVAS_BG        : TBGRAPixel;
  PAL_GRID_MINOR       : TBGRAPixel;
  PAL_GRID_MAJOR       : TBGRAPixel;
  PAL_PANEL_GLASS      : TBGRAPixel;

  PAL_STEEL_DARK       : TBGRAPixel;
  PAL_STEEL_MID        : TBGRAPixel;
  PAL_STEEL_LIGHT      : TBGRAPixel;
  PAL_STEEL_OUTLINE    : TBGRAPixel;
  PAL_TANK_INTERIOR    : TBGRAPixel;
  PAL_PIPE_CASING      : TBGRAPixel;
  PAL_PIPE_OUTLINE     : TBGRAPixel;

  PAL_TEXT_PRIMARY     : TBGRAPixel;
  PAL_TEXT_SECONDARY   : TBGRAPixel;
  PAL_TEXT_DARK        : TBGRAPixel;

  PAL_ACCENT_SELECTED  : TBGRAPixel;
  PAL_ACCENT_HOVER     : TBGRAPixel;
  PAL_STATUS_NORMAL    : TBGRAPixel;
  PAL_STATUS_WARNING   : TBGRAPixel;
  PAL_STATUS_CRITICAL  : TBGRAPixel;
  PAL_STATUS_ESD       : TBGRAPixel;
  PAL_STATUS_MAINT     : TBGRAPixel;
  PAL_STATUS_OFFLINE   : TBGRAPixel;

  PAL_FLAME_CORE       : TBGRAPixel;
  PAL_FLAME_OUTER      : TBGRAPixel;
  PAL_STEAM            : TBGRAPixel;
  PAL_SMOKE            : TBGRAPixel;
  PAL_SPARK            : TBGRAPixel;

  // O(1) Lookup Tables initialized once at startup
  PAL_PRODUCT_BASE     : array[TProductType] of TBGRAPixel;
  PAL_PRODUCT_FLOW     : array[TProductType] of TBGRAPixel;
  PAL_PRODUCT_LCL      : array[TProductType] of TColor;
  PAL_ALARM_BGRA       : array[TAlarmLevel] of TBGRAPixel;
  PAL_ALARM_LCL        : array[TAlarmLevel] of TColor;
  PAL_LOG_LCL          : array[TLogSeverity] of TColor;

  PAL_THERMAL_LUT      : TColorLUT256;
  PAL_PRESSURE_LUT     : TColorLUT256;

// =============================================================================
// FAST INLINE COLOR LOOKUP & BLENDING HELPERS
// =============================================================================
function GetProductColorBGRA(AProduct: TProductType): TBGRAPixel; inline;
function GetProductFlowColorBGRA(AProduct: TProductType): TBGRAPixel; inline;
function GetProductColorLCL(AProduct: TProductType): TColor; inline;
function GetAlarmColorBGRA(AAlarm: TAlarmLevel): TBGRAPixel; inline;
function GetAlarmColorLCL(AAlarm: TAlarmLevel): TColor; inline;
function GetLogSeverityColorLCL(ASeverity: TLogSeverity): TColor; inline;

function GetThermalColor(ATempC: Double; AAlpha: Byte = 255): TBGRAPixel; inline;
function GetPressureColor(APressureBar: Double; AMaxBar: Double = 4.5;
  AAlpha: Byte = 255): TBGRAPixel; inline;
function GetHealthColorBGRA(AHealthPct: Double): TBGRAPixel; inline;
function GetHealthColorLCL(AHealthPct: Double): TColor; inline;

function WithAlpha(const AColor: TBGRAPixel; AAlpha: Byte): TBGRAPixel; inline;
function LerpBGRA256(const C1, C2: TBGRAPixel; AWeight256: Integer): TBGRAPixel; inline;
function LerpBGRA(const C1, C2: TBGRAPixel; AT: Single): TBGRAPixel; inline;

implementation

function GetProductColorBGRA(AProduct: TProductType): TBGRAPixel;
begin
  Result := PAL_PRODUCT_BASE[AProduct];
end;

function GetProductFlowColorBGRA(AProduct: TProductType): TBGRAPixel;
begin
  Result := PAL_PRODUCT_FLOW[AProduct];
end;

function GetProductColorLCL(AProduct: TProductType): TColor;
begin
  Result := PAL_PRODUCT_LCL[AProduct];
end;

function GetAlarmColorBGRA(AAlarm: TAlarmLevel): TBGRAPixel;
begin
  Result := PAL_ALARM_BGRA[AAlarm];
end;

function GetAlarmColorLCL(AAlarm: TAlarmLevel): TColor;
begin
  Result := PAL_ALARM_LCL[AAlarm];
end;

function GetLogSeverityColorLCL(ASeverity: TLogSeverity): TColor;
begin
  Result := PAL_LOG_LCL[ASeverity];
end;

function GetThermalColor(ATempC: Double; AAlpha: Byte): TBGRAPixel;
var
  Idx: Integer;
begin
  Idx := Round((ATempC - THERMAL_LUT_MIN_C) * THERMAL_LUT_INV_SPAN);
  if Idx < 0 then
    Idx := 0
  else if Idx > 255 then
    Idx := 255;

  Result := PAL_THERMAL_LUT[Idx];
  Result.alpha := AAlpha;
end;

function GetPressureColor(APressureBar: Double; AMaxBar: Double;
  AAlpha: Byte): TBGRAPixel;
var
  Idx: Integer;
begin
  if AMaxBar <= 0.01 then
    Idx := 0
  else
  begin
    Idx := Round((APressureBar / AMaxBar) * 255.0);
    if Idx < 0 then
      Idx := 0
    else if Idx > 255 then
      Idx := 255;
  end;

  Result := PAL_PRESSURE_LUT[Idx];
  Result.alpha := AAlpha;
end;

function GetHealthColorBGRA(AHealthPct: Double): TBGRAPixel;
begin
  if AHealthPct <= 30.0 then
    Result := PAL_STATUS_CRITICAL
  else if AHealthPct <= 60.0 then
    Result := PAL_STATUS_WARNING
  else
    Result := PAL_STATUS_NORMAL;
end;

function GetHealthColorLCL(AHealthPct: Double): TColor;
begin
  if AHealthPct <= 30.0 then
    Result := CL_UI_STATUS_CRIT
  else if AHealthPct <= 60.0 then
    Result := CL_UI_STATUS_WARNING
  else
    Result := CL_UI_STATUS_NORMAL;
end;

function WithAlpha(const AColor: TBGRAPixel; AAlpha: Byte): TBGRAPixel;
begin
  Result := AColor;
  Result.alpha := AAlpha;
end;

function LerpBGRA256(const C1, C2: TBGRAPixel; AWeight256: Integer): TBGRAPixel;
var
  InvW: Integer;
begin
  if AWeight256 <= 0 then
    Exit(C1);
  if AWeight256 >= 256 then
    Exit(C2);

  InvW := 256 - AWeight256;
  Result.red   := Byte((Integer(C1.red)   * InvW + Integer(C2.red)   * AWeight256) shr 8);
  Result.green := Byte((Integer(C1.green) * InvW + Integer(C2.green) * AWeight256) shr 8);
  Result.blue  := Byte((Integer(C1.blue)  * InvW + Integer(C2.blue)  * AWeight256) shr 8);
  Result.alpha := Byte((Integer(C1.alpha) * InvW + Integer(C2.alpha) * AWeight256) shr 8);
end;

function LerpBGRA(const C1, C2: TBGRAPixel; AT: Single): TBGRAPixel;
begin
  Result := LerpBGRA256(C1, C2, Round(EnsureRange(AT, 0.0, 1.0) * 256.0));
end;

procedure BuildThermalLUT;
var
  I, W: Integer;
  C0, C1, C2, C3, C4: TBGRAPixel;
begin
  C0 := BGRA(28,  92, 212, 255); // Cool ambient (25C)
  C1 := BGRA(22, 198, 224, 255); // Warm pre-heat (~120C)
  C2 := BGRA(128, 224, 64, 255); // Mid-cut (~220C)
  C3 := BGRA(248, 146, 24, 255); // Hot furnace (~320C)
  C4 := BGRA(255,  42, 42, 255); // Extreme / coking (>400C)

  for I := 0 to 255 do
  begin
    if I < 64 then
    begin
      W := I shl 2;
      PAL_THERMAL_LUT[I] := LerpBGRA256(C0, C1, W);
    end
    else if I < 128 then
    begin
      W := (I - 64) shl 2;
      PAL_THERMAL_LUT[I] := LerpBGRA256(C1, C2, W);
    end
    else if I < 192 then
    begin
      W := (I - 128) shl 2;
      PAL_THERMAL_LUT[I] := LerpBGRA256(C2, C3, W);
    end
    else
    begin
      W := ((I - 192) * 256) div 63;
      PAL_THERMAL_LUT[I] := LerpBGRA256(C3, C4, W);
    end;
  end;
end;

procedure BuildPressureLUT;
var
  I, W: Integer;
  C0, C1, C2, C3: TBGRAPixel;
begin
  C0 := BGRA(32, 138, 196, 255); // Atmospheric / Low
  C1 := BGRA(38, 198, 126, 255); // Nominal operating pressure
  C2 := BGRA(245, 168, 22, 255); // Elevated / Warning
  C3 := BGRA(242,  36, 92, 255); // Overpressure / Critical

  for I := 0 to 255 do
  begin
    if I < 100 then
    begin
      W := (I * 256) div 100;
      PAL_PRESSURE_LUT[I] := LerpBGRA256(C0, C1, W);
    end
    else if I < 190 then
    begin
      W := ((I - 100) * 256) div 90;
      PAL_PRESSURE_LUT[I] := LerpBGRA256(C1, C2, W);
    end
    else
    begin
      W := ((I - 190) * 256) div 65;
      PAL_PRESSURE_LUT[I] := LerpBGRA256(C2, C3, W);
    end;
  end;
end;

procedure InitColorPalette;
begin
  // Canvas & blueprint grid
  PAL_CANVAS_BG       := BGRA(13, 18, 25, 255);
  PAL_GRID_MINOR      := BGRA(22, 31, 42, 255);
  PAL_GRID_MAJOR      := BGRA(33, 46, 62, 255);
  PAL_PANEL_GLASS     := BGRA(16, 23, 33, 215);

  // Industrial steel & pipe structure
  PAL_STEEL_DARK      := BGRA(32, 42, 56, 255);
  PAL_STEEL_MID       := BGRA(46, 59, 76, 255);
  PAL_STEEL_LIGHT     := BGRA(68, 84, 106, 255);
  PAL_STEEL_OUTLINE   := BGRA(112, 130, 154, 255);
  PAL_TANK_INTERIOR   := BGRA(16, 22, 30, 255);
  PAL_PIPE_CASING     := BGRA(24, 33, 44, 255);
  PAL_PIPE_OUTLINE    := BGRA(66, 82, 104, 255);

  // Typography
  PAL_TEXT_PRIMARY    := BGRA(232, 238, 245, 255);
  PAL_TEXT_SECONDARY  := BGRA(148, 163, 184, 255);
  PAL_TEXT_DARK       := BGRA(15, 20, 28, 255);

  // Accents & status indicators
  PAL_ACCENT_SELECTED := BGRA(0, 212, 255, 255);
  PAL_ACCENT_HOVER    := BGRA(88, 226, 255, 200);
  PAL_STATUS_NORMAL   := BGRA(34, 197, 94, 255);
  PAL_STATUS_WARNING  := BGRA(245, 158, 11, 255);
  PAL_STATUS_CRITICAL := BGRA(239, 68, 68, 255);
  PAL_STATUS_ESD      := BGRA(220, 38, 38, 255);
  PAL_STATUS_MAINT    := BGRA(59, 130, 246, 255);
  PAL_STATUS_OFFLINE  := BGRA(71, 85, 105, 255);

  // Particle effects
  PAL_FLAME_CORE      := BGRA(255, 236, 130, 245);
  PAL_FLAME_OUTER     := BGRA(255, 112, 24, 220);
  PAL_STEAM           := BGRA(216, 232, 248, 175);
  PAL_SMOKE           := BGRA(102, 114, 128, 165);
  PAL_SPARK           := BGRA(255, 214, 72, 255);

  // Hydrocarbon stream colors (Base pipe fluid & Bright animated flow pulses)
  PAL_PRODUCT_BASE[ptNone]     := BGRA(100, 116, 139, 255);
  PAL_PRODUCT_BASE[ptCrudeOil] := BGRA(122,  92,  66, 255);
  PAL_PRODUCT_BASE[ptLPG]      := BGRA( 56, 189, 248, 255);
  PAL_PRODUCT_BASE[ptNaphtha]  := BGRA(168,  85, 247, 255);
  PAL_PRODUCT_BASE[ptAvtur]    := BGRA( 34, 211, 238, 255);
  PAL_PRODUCT_BASE[ptDiesel]   := BGRA(245, 158,  11, 255);
  PAL_PRODUCT_BASE[ptResidue]  := BGRA(154,  72,  28, 255);
  PAL_PRODUCT_BASE[ptFlareGas] := BGRA(249, 115,  22, 255);

  PAL_PRODUCT_FLOW[ptNone]     := BGRA(160, 176, 198, 255);
  PAL_PRODUCT_FLOW[ptCrudeOil] := BGRA(186, 146, 108, 255);
  PAL_PRODUCT_FLOW[ptLPG]      := BGRA(178, 234, 255, 255);
  PAL_PRODUCT_FLOW[ptNaphtha]  := BGRA(222, 180, 255, 255);
  PAL_PRODUCT_FLOW[ptAvtur]    := BGRA(170, 246, 255, 255);
  PAL_PRODUCT_FLOW[ptDiesel]   := BGRA(255, 224, 130, 255);
  PAL_PRODUCT_FLOW[ptResidue]  := BGRA(218, 132,  76, 255);
  PAL_PRODUCT_FLOW[ptFlareGas] := BGRA(255, 210, 115, 255);

  PAL_PRODUCT_LCL[ptNone]      := $008B7464;
  PAL_PRODUCT_LCL[ptCrudeOil]  := $00425C7A;
  PAL_PRODUCT_LCL[ptLPG]       := $00F8BD38;
  PAL_PRODUCT_LCL[ptNaphtha]   := $00F755A8;
  PAL_PRODUCT_LCL[ptAvtur]     := $00EED322;
  PAL_PRODUCT_LCL[ptDiesel]    := $000B9EF5;
  PAL_PRODUCT_LCL[ptResidue]   := $001C489A;
  PAL_PRODUCT_LCL[ptFlareGas]  := $001673F9;

  // Alarm lookup arrays
  PAL_ALARM_BGRA[alNormal]   := PAL_STATUS_NORMAL;
  PAL_ALARM_BGRA[alWarning]  := PAL_STATUS_WARNING;
  PAL_ALARM_BGRA[alCritical] := PAL_STATUS_CRITICAL;
  PAL_ALARM_BGRA[alESD]      := PAL_STATUS_ESD;

  PAL_ALARM_LCL[alNormal]    := CL_UI_STATUS_NORMAL;
  PAL_ALARM_LCL[alWarning]   := CL_UI_STATUS_WARNING;
  PAL_ALARM_LCL[alCritical]  := CL_UI_STATUS_CRIT;
  PAL_ALARM_LCL[alESD]       := CL_UI_STATUS_ESD;

  // Event log severity colors
  PAL_LOG_LCL[lsInfo]     := CL_UI_TEXT_SECONDARY;
  PAL_LOG_LCL[lsOk]       := CL_UI_STATUS_NORMAL;
  PAL_LOG_LCL[lsAlert]    := CL_UI_STATUS_WARNING;
  PAL_LOG_LCL[lsCritical] := CL_UI_STATUS_CRIT;

  BuildThermalLUT;
  BuildPressureLUT;
end;

initialization
  InitColorPalette;

end.

