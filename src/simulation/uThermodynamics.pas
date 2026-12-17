unit uThermodynamics;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, uConstants, uTypes, uRefineryUnits;

const
  // Converts daily-equivalent display flow (BPD/BPH scale) into actual barrels per sim hour
  FLOW_DISPLAY_TO_BBL_PER_HR = 1.0 / 24.0;
  NOMINAL_CRUDE_FEED_RATE    = 12450.0;
  INBOUND_CRUDE_SUPPLY_RATE  = 12600.0;

type
  { Per-tick output summary produced by the thermodynamic & mass-balance solver
    for consumption by uEconomyHSE and uSimEngine. Pure POD record (zero alloc). }
  TThermoStepResult = record
    CrudeConsumedBBL: Double;
    ProducedBBL: array[TProductType] of Double;
    ProductQualityPct: array[TProductType] of Double;
    TotalProductionBPD: Double;
    FuelCostUSD: Double;
    FlareBurnTonHr: Double;
    FlareGasBurnedTon: Double;
    BackpressureBar: Double;
    AverageQualityPct: Double;
    IsOverpressureRupture: Boolean;
    IsPowerOverloaded: Boolean;
  end;

  { Real-time refinery process physics solver.
    Simulates heat transfer (E-101, F-101), atmospheric fractionation (ADU-101),
    overhead condensation (C-101), relief flaring (FL-01), pump cavitation,
    tank mass-balance, and pipe telemetry with realistic thermal/pressure lag. }
  TThermodynamicsSolver = class
  private
    FOscPhase: Double; // Phase accumulator for pump cavitation oscillation

    function Approach(ACurrent, ATarget, ARatePerSec, ADtSec: Double): Double; inline;
    function CalcFractionQuality(AAduTempC, AOptimalTempC, ASulfurWtPct,
      AYieldLossPct: Double): Double; inline;
    procedure UpdatePipeStates(AUnits: TRefineryUnitManager;
      const ALayout: TRefineryLayout; var APipeStates: array of TPipeFlowState);
  public
    constructor Create;

    procedure Reset;

    { Executes one deterministic process step for ASimDeltaSec simulated seconds. }
    procedure StepProcess(AUnits: TRefineryUnitManager;
      const ALayout: TRefineryLayout;
      ASimDeltaSec: Double;
      AIsESDActive: Boolean;
      APowerLoadPct: Double;
      var APipeStates: array of TPipeFlowState;
      out AResult: TThermoStepResult);
  end;

implementation

{ TThermodynamicsSolver }

constructor TThermodynamicsSolver.Create;
begin
  inherited Create;
  FOscPhase := 0.0;
end;

procedure TThermodynamicsSolver.Reset;
begin
  FOscPhase := 0.0;
end;

function TThermodynamicsSolver.Approach(ACurrent, ATarget, ARatePerSec,
  ADtSec: Double): Double;
var
  Alpha: Double;
begin
  // Exponential first-order process lag: stable for any timestep size
  Alpha := EnsureRange(ARatePerSec * ADtSec, 0.0, 1.0);
  Result := ACurrent + (ATarget - ACurrent) * Alpha;
end;

function TThermodynamicsSolver.CalcFractionQuality(AAduTempC, AOptimalTempC,
  ASulfurWtPct, AYieldLossPct: Double): Double;
var
  TempErr, SulfurPen, LossPen: Double;
begin
  TempErr := Abs(AAduTempC - AOptimalTempC);
  // Small +-5C band stays on-spec; wider deviation degrades cut sharpness
  if TempErr <= 5.0 then
    TempErr := TempErr * 0.25
  else
    TempErr := 1.25 + (TempErr - 5.0) * 0.65;

  SulfurPen := Max(0.0, (ASulfurWtPct - 0.85) * 4.0);
  LossPen := AYieldLossPct * 0.25;
  Result := EnsureRange(99.2 - TempErr - SulfurPen - LossPen, 40.0, 99.8);
end;

procedure TThermodynamicsSolver.UpdatePipeStates(AUnits: TRefineryUnitManager;
  const ALayout: TRefineryLayout; var APipeStates: array of TPipeFlowState);
var
  I, PipeLim, FromIdx, ToIdx: Integer;
  FromSt, ToSt: PUnitState;
  MaxRefFlow, FlowVal, TempVal, PressVal: Double;
  Leaking: Boolean;
begin
  PipeLim := ALayout.PipeCount;
  if PipeLim > Length(APipeStates) then
    PipeLim := Length(APipeStates);
  if PipeLim > MAX_PIPES then
    PipeLim := MAX_PIPES;

  for I := 0 to PipeLim - 1 do
  begin
    FromIdx := ALayout.Pipes[I].FromUnitIdx;
    ToIdx := ALayout.Pipes[I].ToUnitIdx;

    FlowVal := 0.0;
    TempVal := AMBIENT_TEMP_C;
    PressVal := AMBIENT_PRESSURE_BAR;
    Leaking := False;
    MaxRefFlow := 5000.0;

    if AUnits.IsValidIndex(FromIdx) then
      FromSt := AUnits.GetStatePtr(FromIdx)
    else
      FromSt := nil;

    if AUnits.IsValidIndex(ToIdx) then
      ToSt := AUnits.GetStatePtr(ToIdx)
    else
      ToSt := nil;

    // Determine representative pipe flow based on product stream role
    case ALayout.Pipes[I].Product of
      ptCrudeOil:
        begin
          MaxRefFlow := 15000.0;
          if FromSt <> nil then
          begin
            FlowVal := FromSt^.CurrentFlowBPH;
            TempVal := FromSt^.CurrentTempC;
            PressVal := FromSt^.CurrentPressureBar;
            Leaking := FromSt^.IsLeaking;
          end;
          if (ToSt <> nil) and (ToSt^.CurrentFlowBPH < FlowVal) then
            FlowVal := ToSt^.CurrentFlowBPH;
        end;

      ptFlareGas:
        begin
          MaxRefFlow := 1500.0;
          if ToSt <> nil then
          begin
            FlowVal := ToSt^.FlareBurnTonHr * 100.0;
            TempVal := ToSt^.CurrentTempC;
            PressVal := ToSt^.CurrentPressureBar;
          end;
        end;
    else
      begin
        // Fraction product lines (LPG, Naphtha, Avtur, Diesel, Residue)
        MaxRefFlow := 4500.0;
        if (ToSt <> nil) and (ToSt^.UnitType in [utControlValve, utPump, utCondenser]) then
        begin
          FlowVal := ToSt^.CurrentFlowBPH;
          TempVal := ToSt^.CurrentTempC;
          PressVal := ToSt^.CurrentPressureBar;
          Leaking := ToSt^.IsLeaking;
        end
        else if FromSt <> nil then
        begin
          FlowVal := FromSt^.CurrentFlowBPH;
          TempVal := FromSt^.CurrentTempC;
          PressVal := FromSt^.CurrentPressureBar;
          Leaking := FromSt^.IsLeaking;
        end;
      end;
    end;

    if (FromSt <> nil) and FromSt^.IsLeaking then
      Leaking := True;

    APipeStates[I].PipeIndex := I;
    APipeStates[I].Product := ALayout.Pipes[I].Product;
    APipeStates[I].FlowBPH := Max(0.0, FlowVal);
    APipeStates[I].TempC := TempVal;
    APipeStates[I].PressureBar := PressVal;
    APipeStates[I].VelocityNorm := EnsureRange(FlowVal / MaxRefFlow, 0.0, 1.0);
    APipeStates[I].IsLeaking := Leaking;
  end;
end;

procedure TThermodynamicsSolver.StepProcess(AUnits: TRefineryUnitManager;
  const ALayout: TRefineryLayout; ASimDeltaSec: Double;
  AIsESDActive: Boolean; APowerLoadPct: Double;
  var APipeStates: array of TPipeFlowState; out AResult: TThermoStepResult);
var
  Idx: TRefineryUnitIndices;
  DeltaHrs, PowerScale, OscFactor: Double;
  CrudeSt, PreSt, FurnSt, AduSt, CondSt, FlareSt: PUnitState;
  VLpgSt, PNaphSt, PReflSt, VDiesSt, PResSt: PUnitState;
  TLpgSt, TNaphSt, TAvtSt, TDiesSt, TResSt: PUnitState;
  CrudeSp, PreSp, FurnSp, AduSp, CondSp, FlareSp: PUnitSpec;
  CrudeMd, PreMd, FurnMd, AduMd, CondMd, FlareMd: PUnitModifiers;

  EffAPI, EffSulfur, PreEff, TargetPreTemp, TargetFurnTemp: Double;
  CrudeFeedRate, FeedHealthScale, CrudeSupplyBBL, CrudeDrawnBBL: Double;
  CoolingEff, TargetCondTemp, Backpressure, TargetAduPress, ReliefExcessBar: Double;
  FlareTargetTonHr, TempDev, ApiNorm, TotalWeight: Double;
  W_LPG, W_Naph, W_Avt, W_Dies, W_Res: Double;
  F_LPG, F_Naph, F_Avt, F_Dies, F_Res: Double;
  YieldLossMult, QualityBase, ProdBBL: Double;
  TankIndices: array[0..4] of Integer;
  TIdx, I: Integer;

  procedure ApplyPumpDynamics(APumpIdx: Integer; var AStreamFlow: Double;
    AStreamTemp, AStreamPress: Double);
  var
    PSt: PUnitState;
    PSp: PUnitSpec;
    PMd: PUnitModifiers;
    Osc: Double;
  begin
    if not AUnits.IsValidIndex(APumpIdx) then
      Exit;
    PSt := AUnits.GetStatePtr(APumpIdx);
    PSp := AUnits.GetSpecPtr(APumpIdx);
    PMd := AUnits.GetModifierPtr(APumpIdx);

    if AIsESDActive or (not PSt^.IsRunning) or (PSt^.HealthPct <= 1.0) then
    begin
      AStreamFlow := 0.0;
      PSt^.CurrentFlowBPH := 0.0;
      PSt^.CurrentRPM := 0;
      PSt^.CurrentTempC := Approach(PSt^.CurrentTempC, AMBIENT_TEMP_C, 0.004, ASimDeltaSec);
      PSt^.CurrentPressureBar := Approach(PSt^.CurrentPressureBar, AMBIENT_PRESSURE_BAR, 0.02, ASimDeltaSec);
      Exit;
    end;

    // Low crude tank level induces suction cavitation on active transfer pumps
    if (CrudeSt <> nil) and (CrudeSt^.LevelPct < TANK_CAVITATION_LEVEL_PCT) and
       (not PSt^.BackupEngaged) then
      PSt^.IsCavitating := True;

    if PSt^.BackupEngaged then
      PSt^.CurrentRPM := PSp^.NominalRPM
    else
      PSt^.CurrentRPM := Round(PSp^.NominalRPM * PowerScale *
        (0.65 + 0.35 * (PSt^.HealthPct * 0.01)));

    // Flow throughput reduced by power starvation or cavitation vibration
    AStreamFlow := AStreamFlow * PowerScale;
    if PSt^.IsCavitating then
    begin
      Osc := Max(25.0, PMd^.FlowOscillationPct) * 0.01;
      AStreamFlow := AStreamFlow * (1.0 - (Osc * 0.5) + (Osc * 0.5 * OscFactor));
    end;

    AStreamFlow := EnsureRange(AStreamFlow, 0.0, PSp^.MaxFlowBPH);
    PSt^.CurrentFlowBPH := AStreamFlow;
    PSt^.CurrentTempC := Approach(PSt^.CurrentTempC, AStreamTemp, 0.015, ASimDeltaSec);
    PSt^.CurrentPressureBar := Approach(PSt^.CurrentPressureBar, AStreamPress + 0.3, 0.03, ASimDeltaSec);
  end;

  procedure ApplyValveDynamics(AValveIdx: Integer; var AStreamFlow: Double;
    AStreamTemp, AStreamPress: Double);
  var
    VSt: PUnitState;
    VSp: PUnitSpec;
    OpenFactor: Double;
  begin
    if not AUnits.IsValidIndex(AValveIdx) then
      Exit;
    VSt := AUnits.GetStatePtr(AValveIdx);
    VSp := AUnits.GetSpecPtr(AValveIdx);

    if AIsESDActive then
      OpenFactor := 0.0
    else
      // Valve opening modulates stream throughput smoothly around nominal 50%
      OpenFactor := EnsureRange(VSt^.ValveOpeningPct / 50.0, 0.0, 1.65);

    AStreamFlow := EnsureRange(AStreamFlow * OpenFactor, 0.0, VSp^.MaxFlowBPH);
    VSt^.CurrentFlowBPH := AStreamFlow;
    VSt^.CurrentTempC := Approach(VSt^.CurrentTempC, AStreamTemp, 0.015, ASimDeltaSec);
    VSt^.CurrentPressureBar := Approach(VSt^.CurrentPressureBar, AStreamPress, 0.03, ASimDeltaSec);
  end;

  procedure DepositToProductTank(ATankIdx: Integer; AProd: TProductType;
    AFlowDisplay, AStreamTemp, AQuality: Double; out ADeltaBBL: Double);
  var
    TSt: PUnitState;
    DesiredBBL, ActualBBL, TargetTankTemp: Double;
  begin
    ADeltaBBL := 0.0;
    if not AUnits.IsValidIndex(ATankIdx) then
      Exit;
    TSt := AUnits.GetStatePtr(ATankIdx);

    DesiredBBL := AFlowDisplay * FLOW_DISPLAY_TO_BBL_PER_HR * DeltaHrs;
    if DesiredBBL > 0.0 then
      ActualBBL := AUnits.AdjustTankVolume(ATankIdx, DesiredBBL)
    else
      ActualBBL := 0.0;

    ADeltaBBL := ActualBBL;
    AResult.ProducedBBL[AProd] := ActualBBL;
    AResult.ProductQualityPct[AProd] := AQuality;

    // Blend stored tank quality smoothly with incoming stream quality
    if ActualBBL > 0.0 then
      TSt^.QualityPct := Approach(TSt^.QualityPct, AQuality, 0.008, ASimDeltaSec);

    TargetTankTemp := AMBIENT_TEMP_C + (AStreamTemp - AMBIENT_TEMP_C) * 0.22;
    TSt^.CurrentTempC := Approach(TSt^.CurrentTempC, TargetTankTemp, 0.004, ASimDeltaSec);
    TSt^.CurrentFlowBPH := AFlowDisplay;
  end;

begin
  AResult := Default(TThermoStepResult);
  if (AUnits = nil) or (ASimDeltaSec <= 0.0) then
    Exit;

  Idx := AUnits.Indices;
  // Verify critical process chain units are loaded
  if (not AUnits.IsValidIndex(Idx.CrudeTank)) or
     (not AUnits.IsValidIndex(Idx.PreHeater)) or
     (not AUnits.IsValidIndex(Idx.Furnace)) or
     (not AUnits.IsValidIndex(Idx.ADUColumn)) or
     (not AUnits.IsValidIndex(Idx.Condenser)) or
     (not AUnits.IsValidIndex(Idx.FlareStack)) then
    Exit;

  DeltaHrs := ASimDeltaSec / SECONDS_PER_HOUR;
  FOscPhase := FOscPhase + (ASimDeltaSec * 0.22);
  if FOscPhase > 6283.18 then
    FOscPhase := FOscPhase - 6283.18;
  OscFactor := Sin(FOscPhase);

  // Dereference core unit records once for tight i386 register reuse
  CrudeSt := AUnits.GetStatePtr(Idx.CrudeTank);
  PreSt   := AUnits.GetStatePtr(Idx.PreHeater);
  FurnSt  := AUnits.GetStatePtr(Idx.Furnace);
  AduSt   := AUnits.GetStatePtr(Idx.ADUColumn);
  CondSt  := AUnits.GetStatePtr(Idx.Condenser);
  FlareSt := AUnits.GetStatePtr(Idx.FlareStack);

  CrudeSp := AUnits.GetSpecPtr(Idx.CrudeTank);
  PreSp   := AUnits.GetSpecPtr(Idx.PreHeater);
  FurnSp  := AUnits.GetSpecPtr(Idx.Furnace);
  AduSp   := AUnits.GetSpecPtr(Idx.ADUColumn);
  CondSp  := AUnits.GetSpecPtr(Idx.Condenser);
  FlareSp := AUnits.GetSpecPtr(Idx.FlareStack);

  CrudeMd := AUnits.GetModifierPtr(Idx.CrudeTank);
  PreMd   := AUnits.GetModifierPtr(Idx.PreHeater);
  FurnMd  := AUnits.GetModifierPtr(Idx.Furnace);
  AduMd   := AUnits.GetModifierPtr(Idx.ADUColumn);
  CondMd  := AUnits.GetModifierPtr(Idx.Condenser);
  FlareMd := AUnits.GetModifierPtr(Idx.FlareStack);

  // ===========================================================================
  // 1. ELECTRICAL GRID ADEQUACY CHECK
  // ===========================================================================
  AResult.IsPowerOverloaded := APowerLoadPct > 105.0;
  if AResult.IsPowerOverloaded then
    // Brownout reduces pump speed and condenser fan effectiveness
    PowerScale := EnsureRange(100.0 / APowerLoadPct, 0.25, 0.85)
  else
    PowerScale := 1.0;

  // ===========================================================================
  // 2. CRUDE OIL FEEDSTOCK (T-101) & FEED FLOW DETERMINATION
  // ===========================================================================
  EffAPI := EnsureRange(CrudeSp^.APIGravity + CrudeMd^.APIGravityDelta, 18.0, 48.0);
  EffSulfur := EnsureRange(CrudeSp^.SulfurWtPct + CrudeMd^.SulfurWtPctDelta, 0.10, 4.50);
  CrudeSt^.APIGravity := EffAPI;
  CrudeSt^.SulfurWtPct := EffSulfur;

  // Steady upstream crude pipeline refills T-101 up to 82% working level
  if (not AIsESDActive) and (CrudeSt^.LevelPct < 82.0) then
  begin
    CrudeSupplyBBL := INBOUND_CRUDE_SUPPLY_RATE * FLOW_DISPLAY_TO_BBL_PER_HR * DeltaHrs;
    AUnits.AdjustTankVolume(Idx.CrudeTank, CrudeSupplyBBL);
  end;

  if AIsESDActive or (not CrudeSt^.IsRunning) or (CrudeSt^.VolumeBBL <= 1.0) then
    CrudeFeedRate := 0.0
  else
  begin
    FeedHealthScale := 0.60 + 0.40 * (AduSt^.HealthPct * 0.01);
    CrudeFeedRate := NOMINAL_CRUDE_FEED_RATE * PowerScale * FeedHealthScale;

    // Throttle feed naturally if crude storage drops into cavitation zone
    if CrudeSt^.LevelPct < TANK_CAVITATION_LEVEL_PCT then
      CrudeFeedRate := CrudeFeedRate * Max(0.15, CrudeSt^.LevelPct / TANK_CAVITATION_LEVEL_PCT);
  end;

  // ===========================================================================
  // 3. PRODUCT TANK BACKPRESSURE EVALUATION
  // ===========================================================================
  Backpressure := 0.0;
  TankIndices[0] := Idx.TankLPG;
  TankIndices[1] := Idx.TankNaphtha;
  TankIndices[2] := Idx.TankAvtur;
  TankIndices[3] := Idx.TankDiesel;
  TankIndices[4] := Idx.TankResidue;

  for I := 0 to 4 do
  begin
    TIdx := TankIndices[I];
    if AUnits.IsValidIndex(TIdx) then
    begin
      if AUnits.GetStatePtr(TIdx)^.LevelPct >= TANK_OVERFILL_LIMIT_PCT then
        Backpressure := Backpressure + 0.45
      else if AUnits.GetStatePtr(TIdx)^.LevelPct >= 92.0 then
        Backpressure := Backpressure + 0.12;
    end;
  end;
  AResult.BackpressureBar := Backpressure;

  // High backpressure restricts intake flow into the column
  if Backpressure > 0.0 then
    CrudeFeedRate := CrudeFeedRate * EnsureRange(1.0 - (Backpressure * 0.25), 0.25, 1.0);

  // Consume crude oil from T-101
  if CrudeFeedRate > 0.0 then
  begin
    CrudeDrawnBBL := -AUnits.AdjustTankVolume(
      Idx.CrudeTank, -(CrudeFeedRate * FLOW_DISPLAY_TO_BBL_PER_HR * DeltaHrs));
    AResult.CrudeConsumedBBL := CrudeDrawnBBL;
  end;
  CrudeSt^.CurrentFlowBPH := CrudeFeedRate;
  CrudeSt^.CurrentTempC := Approach(CrudeSt^.CurrentTempC, CrudeSp^.NominalTempC, 0.005, ASimDeltaSec);

  // ===========================================================================
  // 4. PRE-HEATER HEAT EXCHANGER (E-101)
  // ===========================================================================
  PreEff := EnsureRange(PreSt^.ThermalEfficiency * PreMd^.ThermalEffMult, 0.20, 1.0);
  if (not AIsESDActive) and PreSt^.IsRunning and (CrudeFeedRate > 10.0) then
    TargetPreTemp := CrudeSt^.CurrentTempC + (140.0 * PreEff)
  else
    TargetPreTemp := AMBIENT_TEMP_C + 10.0;

  PreSt^.CurrentTempC := Approach(PreSt^.CurrentTempC, TargetPreTemp, 0.008, ASimDeltaSec);
  PreSt^.CurrentFlowBPH := CrudeFeedRate;
  PreSt^.CurrentPressureBar := Approach(
    PreSt^.CurrentPressureBar,
    AMBIENT_PRESSURE_BAR + (CrudeFeedRate / 15000.0) * 2.6,
    0.02, ASimDeltaSec);

  // ===========================================================================
  // 5. FIRED FURNACE (F-101) & FUEL CONSUMPTION
  // ===========================================================================
  if (not AIsESDActive) and FurnSt^.IsRunning and (CrudeFeedRate > 10.0) then
  begin
    TargetFurnTemp := FurnSt^.TargetTempC + FurnMd^.TempSpikeC;
    // Low flow through an active furnace causes overheating/coking risk
    if CrudeFeedRate < 5000.0 then
      TargetFurnTemp := TargetFurnTemp + ((5000.0 - CrudeFeedRate) / 5000.0) * 18.0;
    TargetFurnTemp := EnsureRange(TargetFurnTemp, AMBIENT_TEMP_C, FurnSp^.MaxTargetTempC + 35.0);

    // Fuel cost scales with thermal delta needed above Pre-Heater outlet
    AResult.FuelCostUSD := FurnSp^.FuelCostPerHrBase *
      Max(0.4, (TargetFurnTemp - PreSt^.CurrentTempC) / 180.0) *
      FurnMd^.FuelCostMult * DeltaHrs;
  end
  else
  begin
    TargetFurnTemp := AMBIENT_TEMP_C + 12.0;
    AResult.FuelCostUSD := 0.0;
  end;

  FurnSt^.CurrentTempC := Approach(FurnSt^.CurrentTempC, TargetFurnTemp, 0.010, ASimDeltaSec);
  FurnSt^.CurrentFlowBPH := CrudeFeedRate;
  FurnSt^.CurrentPressureBar := Approach(
    FurnSt^.CurrentPressureBar,
    Max(AMBIENT_PRESSURE_BAR, AduSt^.CurrentPressureBar + 0.7 + FurnMd^.PressureDropBar - FurnMd^.PressureLossBar),
    0.025, ASimDeltaSec);

  // ===========================================================================
  // 6. OVERHEAD CONDENSER (C-101) COOLING CAPACITY
  // ===========================================================================
  if CondSt^.IsRunning then
  begin
    CoolingEff := CondMd^.CoolingCapMult * PowerScale *
      (0.70 + 0.30 * (CondSt^.HealthPct * 0.01));
    // Engaging standby backup cooling pump largely restores lost cooling capacity
    if CondSt^.BackupEngaged then
      CoolingEff := Max(CoolingEff, 0.92 * PowerScale);
  end
  else
    CoolingEff := 0.18;

  CoolingEff := EnsureRange(CoolingEff, 0.15, 1.15);

  if AIsESDActive or (CrudeFeedRate <= 10.0) then
    TargetCondTemp := AMBIENT_TEMP_C + 12.0
  else
    TargetCondTemp := CondSp^.NominalTempC + ((1.0 - Min(1.0, CoolingEff)) * 62.0) +
      Max(0.0, (AduSt^.CurrentTempC - FURNACE_NOMINAL_TEMP_C) * 0.35);

  CondSt^.CurrentTempC := Approach(CondSt^.CurrentTempC, TargetCondTemp, 0.012, ASimDeltaSec);

  // ===========================================================================
  // 7. ATMOSPHERIC DISTILLATION UNIT (ADU-101) & PRESSURE RELIEF TO FLARE
  // ===========================================================================
  if (not AIsESDActive) and (CrudeFeedRate > 10.0) then
    AduSt^.CurrentTempC := Approach(AduSt^.CurrentTempC, FurnSt^.CurrentTempC, 0.008, ASimDeltaSec)
  else
    AduSt^.CurrentTempC := Approach(AduSt^.CurrentTempC, AMBIENT_TEMP_C + 15.0, 0.004, ASimDeltaSec);

  AduSt^.CurrentFlowBPH := CrudeFeedRate;
  AduSt^.TrayDiffBar := EnsureRange(
    AduSp^.TrayDiffBar * (CrudeFeedRate / NOMINAL_CRUDE_FEED_RATE) *
    (1.0 + Max(0.0, (AduSt^.CurrentPressureBar - ADU_NOMINAL_PRESSURE_BAR) * 0.3)),
    0.0, 0.65);

  // Calculate equilibrium column pressure
  if AIsESDActive then
  begin
    // Rapid emergency blowdown to ambient through flare stack
    TargetAduPress := AMBIENT_PRESSURE_BAR + 0.1;
    AduSt^.CurrentPressureBar := Approach(AduSt^.CurrentPressureBar, TargetAduPress, 0.045, ASimDeltaSec);
  end
  else
  begin
    TargetAduPress := AduSp^.NominalPressureBar +
      ((AduSt^.CurrentTempC - FURNACE_NOMINAL_TEMP_C) * 0.018) +
      ((1.0 - Min(1.0, CoolingEff)) * 1.45) +
      Backpressure -
      AduMd^.PressureLossBar;

    // Active cooling-loss event injects continuous pressure climb unless backup pump is engaged
    if (CondMd^.PressureRiseBarPerHr > 0.0) and (not CondSt^.BackupEngaged) then
      AduSt^.CurrentPressureBar := AduSt^.CurrentPressureBar +
        (CondMd^.PressureRiseBarPerHr * DeltaHrs);

    AduSt^.CurrentPressureBar := Approach(
      AduSt^.CurrentPressureBar,
      EnsureRange(TargetAduPress, AMBIENT_PRESSURE_BAR, ADU_RUPTURE_PRESSURE_BAR + 0.6),
      0.015, ASimDeltaSec);
  end;

  CondSt^.CurrentPressureBar := Approach(
    CondSt^.CurrentPressureBar,
    Max(AMBIENT_PRESSURE_BAR, AduSt^.CurrentPressureBar - 0.2),
    0.025, ASimDeltaSec);

  // Check catastrophic vessel rupture threshold
  AResult.IsOverpressureRupture :=
    (not AIsESDActive) and (AduSt^.CurrentPressureBar >= ADU_RUPTURE_PRESSURE_BAR);

  // Automatic Pressure Relief Valve (PRV) vents excess vapor to Flare Stack (FL-01)
  ReliefExcessBar := Max(0.0, AduSt^.CurrentPressureBar - 3.15);
  if AIsESDActive then
    FlareTargetTonHr := Max(FLARE_NOMINAL_TON_HR * 0.5,
      (AduSt^.CurrentPressureBar - AMBIENT_PRESSURE_BAR) * 5.2)
  else
  begin
    FlareTargetTonHr := FlareSp^.NominalBurnTonHr +
      (ReliefExcessBar * 4.8) +
      Max(0.0, (AduSt^.CurrentTempC - 365.0) * 0.12);
    FlareTargetTonHr := FlareTargetTonHr * CondMd^.FlareLoadMult * FlareMd^.FlareLoadMult;
  end;

  FlareTargetTonHr := EnsureRange(FlareTargetTonHr, 0.2, FlareSp^.MaxBurnTonHr);
  FlareSt^.FlareBurnTonHr := Approach(FlareSt^.FlareBurnTonHr, FlareTargetTonHr, 0.03, ASimDeltaSec);
  FlareSt^.CurrentFlowBPH := FlareSt^.FlareBurnTonHr * 100.0;
  FlareSt^.CurrentTempC := 380.0 + (FlareSt^.FlareBurnTonHr * 28.0);
  FlareSt^.CurrentPressureBar := AMBIENT_PRESSURE_BAR + 0.1 + (FlareSt^.FlareBurnTonHr * 0.04);

  // Active PRV venting provides partial relief damping against overpressure
  if (not AIsESDActive) and (ReliefExcessBar > 0.0) then
    AduSt^.CurrentPressureBar := Max(
      ADU_NOMINAL_PRESSURE_BAR,
      AduSt^.CurrentPressureBar - (ReliefExcessBar * 0.06 * DeltaHrs));

  AResult.FlareBurnTonHr := FlareSt^.FlareBurnTonHr;
  AResult.FlareGasBurnedTon := FlareSt^.FlareBurnTonHr * DeltaHrs;

  // ===========================================================================
  // 8. FRACTIONATION YIELD SPLITTING & DOWNSTREAM UNITS
  // ===========================================================================
  if (not AIsESDActive) and (CrudeFeedRate > 10.0) then
  begin
    // Shift cut weights according to Crude API gravity and ADU operating temp
    ApiNorm := (EffAPI - 34.5) * 0.008;  // Positive for lighter crude
    TempDev := (AduSt^.CurrentTempC - FURNACE_NOMINAL_TEMP_C) * 0.0022;

    W_LPG  := EnsureRange(0.140 + ApiNorm * 0.8 + TempDev * 0.6, 0.05, 0.28);
    W_Naph := EnsureRange(0.195 + ApiNorm * 1.0 + TempDev * 0.5, 0.08, 0.32);
    W_Avt  := EnsureRange(0.215 + ApiNorm * 0.3 + TempDev * 0.2, 0.10, 0.32);
    W_Dies := EnsureRange(0.260 - ApiNorm * 0.5 - TempDev * 0.3, 0.12, 0.38);
    W_Res  := EnsureRange(0.190 - ApiNorm * 1.6 - TempDev * 1.0, 0.08, 0.45);

    TotalWeight := W_LPG + W_Naph + W_Avt + W_Dies + W_Res;
    YieldLossMult := EnsureRange(
      1.0 - ((AduMd^.YieldLossPct + FurnMd^.YieldLossPct) * 0.01) -
      (Max(0.0, FlareSt^.FlareBurnTonHr - FlareSp^.NominalBurnTonHr) * 0.015),
      0.35, 1.0);

    F_LPG  := CrudeFeedRate * (W_LPG / TotalWeight) * YieldLossMult;
    F_Naph := CrudeFeedRate * (W_Naph / TotalWeight) * YieldLossMult;
    F_Avt  := CrudeFeedRate * (W_Avt / TotalWeight) * YieldLossMult;
    F_Dies := CrudeFeedRate * (W_Dies / TotalWeight) * YieldLossMult;
    F_Res  := CrudeFeedRate * (W_Res / TotalWeight) * YieldLossMult;
  end
  else
  begin
    F_LPG := 0.0;
    F_Naph := 0.0;
    F_Avt := 0.0;
    F_Dies := 0.0;
    F_Res := 0.0;
  end;

  CondSt^.CurrentFlowBPH := F_LPG + (FlareSt^.FlareBurnTonHr * 100.0);

  // Route each fraction through its valve/pump control element
  ApplyValveDynamics(Idx.ValveLPG,    F_LPG,  CUTPOINT_LPG_C,     CondSt^.CurrentPressureBar);
  ApplyPumpDynamics (Idx.PumpNaphtha, F_Naph, CUTPOINT_NAPHTHA_C, AduSt^.CurrentPressureBar);
  ApplyPumpDynamics (Idx.PumpReflux,  F_Avt,  CUTPOINT_AVTUR_C,   AduSt^.CurrentPressureBar);
  ApplyValveDynamics(Idx.ValveDiesel, F_Dies, CUTPOINT_DIESEL_C,  AduSt^.CurrentPressureBar);
  ApplyPumpDynamics (Idx.PumpResidue, F_Res,  CUTPOINT_RESIDUE_C, AduSt^.CurrentPressureBar + 0.4);

  // Calculate product quality & deposit into product storage tanks
  QualityBase := AduMd^.YieldLossPct;
  DepositToProductTank(Idx.TankLPG, ptLPG, F_LPG, CUTPOINT_LPG_C,
    CalcFractionQuality(AduSt^.CurrentTempC, 345.0, EffSulfur * 0.5, QualityBase), ProdBBL);
  DepositToProductTank(Idx.TankNaphtha, ptNaphtha, F_Naph, CUTPOINT_NAPHTHA_C,
    CalcFractionQuality(AduSt^.CurrentTempC, 345.0, EffSulfur * 0.7, QualityBase), ProdBBL);
  DepositToProductTank(Idx.TankAvtur, ptAvtur, F_Avt, CUTPOINT_AVTUR_C,
    CalcFractionQuality(AduSt^.CurrentTempC, 345.0, EffSulfur * 1.1, QualityBase), ProdBBL);
  DepositToProductTank(Idx.TankDiesel, ptDiesel, F_Dies, CUTPOINT_DIESEL_C,
    CalcFractionQuality(AduSt^.CurrentTempC, 345.0, EffSulfur * 1.0, QualityBase), ProdBBL);
  DepositToProductTank(Idx.TankResidue, ptResidue, F_Res, CUTPOINT_RESIDUE_C,
    CalcFractionQuality(AduSt^.CurrentTempC, 345.0, EffSulfur * 0.4, QualityBase), ProdBBL);

  AResult.TotalProductionBPD := F_LPG + F_Naph + F_Avt + F_Dies + F_Res;
  AResult.AverageQualityPct := (
    AResult.ProductQualityPct[ptLPG] +
    AResult.ProductQualityPct[ptNaphtha] +
    AResult.ProductQualityPct[ptAvtur] +
    AResult.ProductQualityPct[ptDiesel] +
    AResult.ProductQualityPct[ptResidue]
  ) * 0.2;

  // Store representative column quality for Inspector display
  AduSt^.QualityPct := AResult.AverageQualityPct;

  // ===========================================================================
  // 9. UPDATE VISUAL PIPE FLOW STATES
  // ===========================================================================
  UpdatePipeStates(AUnits, ALayout, APipeStates);
end;

end.

