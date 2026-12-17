unit uEconomyHSE;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, uConstants, uTypes, uRefineryUnits, uThermodynamics,
  uScenarioLoader;

const
  // Realistic refining margin tuning (targets ~+$420/hr at nominal 12,450 BPD)
  VARIABLE_PROCESSING_COST_PER_BBL = 19.20;
  FIXED_PLANT_OVERHEAD_PER_HR      = 1300.0;
  CONTRACT_DISPATCH_RATE_BBL_HR    = 160.0;
  SPOT_DISPATCH_RATE_BBL_HR        = 190.0;
  SPOT_TARGET_LEVEL_PCT            = 55.0;
  MARKET_UPDATE_INTERVAL_SEC       = 604800; // 7 simulated days
  MAX_ECON_STEP_LOGS               = 4;

type
  { Compact fixed-capacity log item emitted by TEconomyHSEManager without heap allocs }
  TEconLogItem = record
    Severity: TLogSeverity;
    MessageText: TLogText;
  end;

  { Per-tick summary produced by TEconomyHSEManager for uSimEngine }
  TEconomyStepResult = record
    RevenueUSD: Double;
    ExpensesUSD: Double;
    NetDeltaUSD: Double;
    HSEDelta: Double;
    ContractCompleted: Boolean;
    ContractFailed: Boolean;
    AllContractsCompleted: Boolean;
    IsBankrupt: Boolean;
    IsHSEFailed: Boolean;
    LogCount: Integer;
    Logs: array[0..MAX_ECON_STEP_LOGS - 1] of TEconLogItem;
  end;

  { Manages refinery finances, market price dynamics, product dispatch,
    delivery contracts, HSE compliance scoring, and career KPI grading. }
  TEconomyHSEManager = class
  private
    FCashUSD: Double;
    FProfitPerHr: Double;
    FHSEScore: Double;
    FZeroIncidentSec: Int64;

    // Running averages for end-of-session KPI & high score computation
    FHSEAccumulator: Double;
    FHSESampleCount: Int64;
    FQualityAccumulator: Double;
    FQualitySampleCount: Int64;

    // Weekly spot market multipliers per product (0.85..1.20)
    FMarketMult: array[TProductType] of Double;
    FNextMarketUpdateSec: Int64;

    // Contract queue & active contract state
    FContractPool: TContractDataArray;
    FNextContractIdx: Integer;
    FActiveContract: TContractData;
    FHasActiveContract: Boolean;
    FContractsCompleted: Integer;
    FContractsFailed: Integer;

    procedure ResetMarketMultipliers;
    procedure UpdateMarketMultipliers(ATotalSimSeconds: Int64;
      var ARes: TEconomyStepResult);
    procedure PushLog(var ARes: TEconomyStepResult; ASeverity: TLogSeverity;
      const AMsg: string);
    procedure ActivateNextContract(var ARes: TEconomyStepResult);
    function GetEffectiveUnitPrice(AUnits: TRefineryUnitManager;
      ATankIdx: Integer; AProd: TProductType; AQualityPct: Double): Double;
  public
    constructor Create;

    { Initializes contract templates and resets financial/HSE state. }
    procedure Initialize(const AContracts: TContractDataArray);

    { Restores finances, HSE, and active contract from a loaded snapshot. }
    procedure LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);

    { Writes current financial, HSE, and contract metrics into ASnapshot. }
    procedure WriteToSnapshot(var ASnapshot: TSimStateSnapshot);

    { Immediate financial deductions triggered by operator actions. }
    function DeductCash(AAmountUSD: Double): Boolean;
    procedure ApplyESDPenalty;

    { Executes one deterministic economic, contract, and HSE simulation tick. }
    procedure StepEconomyHSE(AUnits: TRefineryUnitManager;
      const AThermo: TThermoStepResult;
      ASimDeltaSec: Double;
      ATotalSimSeconds: Int64;
      AIsESDActive: Boolean;
      out AResult: TEconomyStepResult);

    { Computes overall operational efficiency KPI (0..100) and rank tier label. }
    function ComputeEfficiencyScore: Double;
    function GetRankTier(ADaysSurvived: Integer): TShortCode;
    function GetAverageHSEScore: Double;
    function GetMarketMultiplier(AProduct: TProductType): Double; inline;

    property CashUSD: Double read FCashUSD;
    property ProfitPerHr: Double read FProfitPerHr;
    property HSEScore: Double read FHSEScore;
    property ActiveContract: TContractData read FActiveContract;
    property HasActiveContract: Boolean read FHasActiveContract;
    property ContractsCompleted: Integer read FContractsCompleted;
    property ContractsFailed: Integer read FContractsFailed;
  end;

implementation

{ TEconomyHSEManager }

constructor TEconomyHSEManager.Create;
begin
  inherited Create;
  FContractPool := nil;
  FCashUSD := INITIAL_CASH_USD;
  FProfitPerHr := 0.0;
  FHSEScore := HSE_SCORE_MAX;
  FZeroIncidentSec := 0;
  FHSEAccumulator := HSE_SCORE_MAX;
  FHSESampleCount := 1;
  FQualityAccumulator := 98.0;
  FQualitySampleCount := 1;
  FNextContractIdx := 0;
  FActiveContract := Default(TContractData);
  FHasActiveContract := False;
  FContractsCompleted := 0;
  FContractsFailed := 0;
  FNextMarketUpdateSec := MARKET_UPDATE_INTERVAL_SEC;
  ResetMarketMultipliers;
end;

procedure TEconomyHSEManager.ResetMarketMultipliers;
var
  P: TProductType;
begin
  for P := Low(TProductType) to High(TProductType) do
    FMarketMult[P] := 1.0;
end;

procedure TEconomyHSEManager.PushLog(var ARes: TEconomyStepResult;
  ASeverity: TLogSeverity; const AMsg: string);
begin
  if ARes.LogCount >= MAX_ECON_STEP_LOGS then
    Exit;
  ARes.Logs[ARes.LogCount].Severity := ASeverity;
  ARes.Logs[ARes.LogCount].MessageText := Copy(AMsg, 1, High(TLogText));
  Inc(ARes.LogCount);
end;

procedure TEconomyHSEManager.Initialize(const AContracts: TContractDataArray);
var
  I: Integer;
begin
  SetLength(FContractPool, Length(AContracts));
  for I := 0 to High(AContracts) do
    FContractPool[I] := AContracts[I];

  FCashUSD := INITIAL_CASH_USD;
  FProfitPerHr := 420.0;
  FHSEScore := HSE_SCORE_MAX;
  FZeroIncidentSec := 0;
  FHSEAccumulator := HSE_SCORE_MAX;
  FHSESampleCount := 1;
  FQualityAccumulator := 98.0;
  FQualitySampleCount := 1;
  FContractsCompleted := 0;
  FContractsFailed := 0;
  FNextMarketUpdateSec := MARKET_UPDATE_INTERVAL_SEC;
  ResetMarketMultipliers;

  if Length(FContractPool) > 0 then
  begin
    FActiveContract := FContractPool[0];
    FActiveContract.Status := csActive;
    FHasActiveContract := True;
    FNextContractIdx := 1;
  end
  else
  begin
    FActiveContract := Default(TContractData);
    FHasActiveContract := False;
    FNextContractIdx := 0;
  end;
end;

procedure TEconomyHSEManager.LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);
var
  I: Integer;
begin
  FCashUSD := ASnapshot.CashUSD;
  FProfitPerHr := ASnapshot.ProfitPerHr;
  FHSEScore := EnsureRange(ASnapshot.HSEScore, 0.0, HSE_SCORE_MAX);
  FZeroIncidentSec := 0;
  FHSEAccumulator := FHSEScore;
  FHSESampleCount := 1;
  FQualityAccumulator := 98.0;
  FQualitySampleCount := 1;
  FNextMarketUpdateSec :=
    ((ASnapshot.TotalSimSeconds div MARKET_UPDATE_INTERVAL_SEC) + 1) *
    MARKET_UPDATE_INTERVAL_SEC;

  FHasActiveContract := ASnapshot.HasActiveContract;
  if FHasActiveContract then
  begin
    FActiveContract := ASnapshot.ActiveContract;
    FNextContractIdx := 0;
    // Advance queue pointer past the currently loaded contract template
    for I := 0 to High(FContractPool) do
    begin
      if FContractPool[I].ContractID = FActiveContract.ContractID then
      begin
        FNextContractIdx := I + 1;
        Break;
      end;
    end;
  end
  else
  begin
    FActiveContract := Default(TContractData);
    FNextContractIdx := 0;
  end;
end;

procedure TEconomyHSEManager.WriteToSnapshot(var ASnapshot: TSimStateSnapshot);
begin
  ASnapshot.CashUSD := FCashUSD;
  ASnapshot.ProfitPerHr := FProfitPerHr;
  ASnapshot.HSEScore := FHSEScore;
  ASnapshot.HasActiveContract := FHasActiveContract;
  ASnapshot.ActiveContract := FActiveContract;
end;

function TEconomyHSEManager.DeductCash(AAmountUSD: Double): Boolean;
begin
  if AAmountUSD <= 0.0 then
    Exit(True);
  FCashUSD := FCashUSD - AAmountUSD;
  Result := FCashUSD > BANKRUPTCY_LIMIT_USD;
end;

procedure TEconomyHSEManager.ApplyESDPenalty;
begin
  FCashUSD := FCashUSD - ESD_RESTART_PENALTY_USD;
end;

procedure TEconomyHSEManager.UpdateMarketMultipliers(ATotalSimSeconds: Int64;
  var ARes: TEconomyStepResult);
const
  MarketProducts: array[0..4] of TProductType = (
    ptLPG, ptNaphtha, ptAvtur, ptDiesel, ptResidue
  );
var
  I: Integer;
  P, BestProd: TProductType;
  Delta, BestMult: Double;
begin
  if ATotalSimSeconds < FNextMarketUpdateSec then
    Exit;

  FNextMarketUpdateSec := ATotalSimSeconds + MARKET_UPDATE_INTERVAL_SEC;
  BestProd := ptDiesel;
  BestMult := 0.0;

  for I := 0 to High(MarketProducts) do
  begin
    P := MarketProducts[I];
    // Mean-reverting random fluctuation within 0.85x..1.20x
    Delta := (Random - 0.48) * 0.18;
    FMarketMult[P] := EnsureRange(FMarketMult[P] + Delta, 0.85, 1.20);
    if FMarketMult[P] > BestMult then
    begin
      BestMult := FMarketMult[P];
      BestProd := P;
    end;
  end;

  PushLog(ARes, lsInfo, Format(
    'Weekly market update: %s demand strong (%.0f%% index).',
    [ProductTypeToStr(BestProd), BestMult * 100.0]));
end;

procedure TEconomyHSEManager.ActivateNextContract(var ARes: TEconomyStepResult);
begin
  if (Length(FContractPool) > 0) and (FNextContractIdx <= High(FContractPool)) then
  begin
    FActiveContract := FContractPool[FNextContractIdx];
    FActiveContract.DeliveredBBL := 0.0;
    FActiveContract.Status := csActive;
    FHasActiveContract := True;
    Inc(FNextContractIdx);

    PushLog(ARes, lsInfo, Format(
      'New contract %s assigned: %.0n bbl %s (%s).',
      [string(FActiveContract.Code), FActiveContract.TargetBBL,
       ProductTypeToStr(FActiveContract.Product), string(FActiveContract.ClientName)]));
  end
  else
  begin
    FHasActiveContract := False;
    FActiveContract.Status := csCompleted;
    ARes.AllContractsCompleted := True;
  end;
end;

function TEconomyHSEManager.GetEffectiveUnitPrice(AUnits: TRefineryUnitManager;
  ATankIdx: Integer; AProd: TProductType; AQualityPct: Double): Double;
var
  BasePrice: Double;
begin
  BasePrice := 60.0;
  if AUnits.IsValidIndex(ATankIdx) then
    BasePrice := AUnits.GetSpecPtr(ATankIdx)^.BasePricePerBBL;

  Result := BasePrice * FMarketMult[AProd];

  // Off-spec fuel sells at steep refinery slop/re-blend discount
  if AQualityPct < 90.0 then
    Result := Result * OFFSPEC_DISCOUNT_MULT
  else if AQualityPct < 94.0 then
    Result := Result * 0.82;
end;

procedure TEconomyHSEManager.StepEconomyHSE(AUnits: TRefineryUnitManager;
  const AThermo: TThermoStepResult; ASimDeltaSec: Double;
  ATotalSimSeconds: Int64; AIsESDActive: Boolean;
  out AResult: TEconomyStepResult);
const
  SellProducts: array[0..4] of TProductType = (
    ptLPG, ptNaphtha, ptAvtur, ptDiesel, ptResidue
  );
var
  DeltaHrs, Revenue, Expenses, CrudeAndVarCost, OverheadCost: Double;
  SpotRate, DesiredSellBBL, SoldBBL, UnitPrice, QualityVal: Double;
  ContractTankIdx, TankIdx, I: Integer;
  TSt: PUnitState;
  TMd: PUnitModifiers;
  DispatchMult, DeliverNeed, DesiredDeliver, DeliveredNow, Payout: Double;
  HSEDrainPerHr, HSEDelta, InstantProfitPerHr, SmoothAlpha: Double;
  HasHSEViolation: Boolean;
  Idx: TRefineryUnitIndices;
  P: TProductType;
begin
  AResult := Default(TEconomyStepResult);
  if (AUnits = nil) or (ASimDeltaSec <= 0.0) then
    Exit;

  DeltaHrs := ASimDeltaSec / SECONDS_PER_HOUR;
  Idx := AUnits.Indices;

  // ===========================================================================
  // 1. WEEKLY MARKET PRICE UPDATES
  // ===========================================================================
  UpdateMarketMultipliers(ATotalSimSeconds, AResult);

  // ===========================================================================
  // 2. OPERATING EXPENSES (Crude Oil + Processing Utilities + Fuel + Overhead)
  // ===========================================================================
  CrudeAndVarCost := AThermo.CrudeConsumedBBL *
    (CRUDE_OIL_COST_PER_BBL + VARIABLE_PROCESSING_COST_PER_BBL);
  OverheadCost := FIXED_PLANT_OVERHEAD_PER_HR * DeltaHrs;
  Expenses := CrudeAndVarCost + AThermo.FuelCostUSD + OverheadCost;
  Revenue := 0.0;

  // ===========================================================================
  // 3. ACTIVE CONTRACT DELIVERY & LIFECYCLE
  // ===========================================================================
  ContractTankIdx := -1;
  if FHasActiveContract and (FActiveContract.Status = csActive) then
  begin
    Dec(FActiveContract.RemainingSec, Round(ASimDeltaSec));
    ContractTankIdx := AUnits.FindUnitIndex(FActiveContract.SourceTankID);

    if (not AIsESDActive) and AUnits.IsValidIndex(ContractTankIdx) then
    begin
      TSt := AUnits.GetStatePtr(ContractTankIdx);
      TMd := AUnits.GetModifierPtr(ContractTankIdx);
      DispatchMult := EnsureRange(TMd^.OutboundDispatchMult, 0.0, 1.5);

      // Dispatch contract batches while tank holds inventory & meets quality floor
      if (DispatchMult > 0.0) and (TSt^.LevelPct > 15.0) and
         (TSt^.QualityPct >= FActiveContract.MinQualityPct - 2.5) then
      begin
        DeliverNeed := Max(0.0, FActiveContract.TargetBBL - FActiveContract.DeliveredBBL);
        DesiredDeliver := Min(DeliverNeed,
          CONTRACT_DISPATCH_RATE_BBL_HR * DispatchMult * DeltaHrs);

        if DesiredDeliver > 0.0 then
        begin
          DeliveredNow := -AUnits.AdjustTankVolume(ContractTankIdx, -DesiredDeliver);
          if DeliveredNow > 0.0 then
          begin
            FActiveContract.DeliveredBBL := FActiveContract.DeliveredBBL + DeliveredNow;
            // Ongoing batch settlement covers base refining cash flow before final bonus
            UnitPrice := GetEffectiveUnitPrice(
              AUnits, ContractTankIdx, FActiveContract.Product, TSt^.QualityPct);
            Revenue := Revenue + (DeliveredNow * UnitPrice * 0.85);
          end;
        end;
      end;
    end;

    // Check contract completion or deadline expiration
    if FActiveContract.DeliveredBBL >= FActiveContract.TargetBBL - 0.01 then
    begin
      FActiveContract.DeliveredBBL := FActiveContract.TargetBBL;
      FActiveContract.Status := csCompleted;
      Inc(FContractsCompleted);
      AResult.ContractCompleted := True;

      // Award contract completion bonus (25% deduction if HSE below spec)
      if FHSEScore >= FActiveContract.MinHSEScore then
      begin
        Payout := FActiveContract.RewardUSD * 0.25;
        PushLog(AResult, lsOk, Format(
          'Contract %s fulfilled! Bonus +$%.0n credited.',
          [string(FActiveContract.Code), Payout]));
      end
      else
      begin
        Payout := FActiveContract.RewardUSD * 0.15;
        PushLog(AResult, lsAlert, Format(
          'Contract %s fulfilled with HSE deduction (+$%.0n).',
          [string(FActiveContract.Code), Payout]));
      end;

      FCashUSD := FCashUSD + Payout;
      ActivateNextContract(AResult);
    end
    else if FActiveContract.RemainingSec <= 0 then
    begin
      FActiveContract.RemainingSec := 0;
      FActiveContract.Status := csFailed;
      Inc(FContractsFailed);
      AResult.ContractFailed := True;

      FCashUSD := FCashUSD - FActiveContract.PenaltyUSD;
      PushLog(AResult, lsCritical, Format(
        'Contract %s expired! Late penalty -$%.0n applied.',
        [string(FActiveContract.Code), FActiveContract.PenaltyUSD]));

      ActivateNextContract(AResult);
    end;
  end;

  // ===========================================================================
  // 4. CONTINUOUS SPOT MARKET DISPATCH FROM PRODUCT STORAGE TANKS
  // ===========================================================================
  if not AIsESDActive then
  begin
    for I := 0 to High(SellProducts) do
    begin
      P := SellProducts[I];
      TankIdx := AUnits.GetProductTankIndex(P);
      if not AUnits.IsValidIndex(TankIdx) then
        Continue;

      TSt := AUnits.GetStatePtr(TankIdx);
      TMd := AUnits.GetModifierPtr(TankIdx);
      DispatchMult := EnsureRange(TMd^.OutboundDispatchMult, 0.0, 1.5);
      if DispatchMult <= 0.0 then
        Continue;

      // Hold buffer for active contract tank unless approaching high level (>82%)
      if (TankIdx = ContractTankIdx) and (TSt^.LevelPct < 82.0) then
        Continue;

      // Sell inventory steadily above target working buffer to prevent tank lockup
      if TSt^.LevelPct > SPOT_TARGET_LEVEL_PCT then
      begin
        SpotRate := SPOT_DISPATCH_RATE_BBL_HR * DispatchMult *
          EnsureRange((TSt^.LevelPct - SPOT_TARGET_LEVEL_PCT) / 25.0, 0.35, 1.45);
        DesiredSellBBL := SpotRate * DeltaHrs;
        SoldBBL := -AUnits.AdjustTankVolume(TankIdx, -DesiredSellBBL);
        if SoldBBL > 0.0 then
        begin
          QualityVal := TSt^.QualityPct;
          UnitPrice := GetEffectiveUnitPrice(AUnits, TankIdx, P, QualityVal);
          Revenue := Revenue + (SoldBBL * UnitPrice);
        end;
      end;
    end;
  end;

  // Apply net tick cash flow and compute exponentially smoothed Profit/hr
  AResult.RevenueUSD := Revenue;
  AResult.ExpensesUSD := Expenses;
  AResult.NetDeltaUSD := Revenue - Expenses;
  FCashUSD := FCashUSD + AResult.NetDeltaUSD;

  if DeltaHrs > 0.0 then
  begin
    InstantProfitPerHr := AResult.NetDeltaUSD / DeltaHrs;
    SmoothAlpha := EnsureRange(ASimDeltaSec * 0.008, 0.02, 0.35);
    FProfitPerHr := FProfitPerHr + (InstantProfitPerHr - FProfitPerHr) * SmoothAlpha;
  end;

  // ===========================================================================
  // 5. HEALTH, SAFETY & ENVIRONMENT (HSE) SCORING
  // ===========================================================================
  HSEDrainPerHr := 0.0;
  HasHSEViolation := False;

  // Flare stack excessive hydrocarbon burn penalty
  if AThermo.FlareBurnTonHr > FLARE_HSE_WARNING_TON_HR then
  begin
    HasHSEViolation := True;
    HSEDrainPerHr := HSEDrainPerHr +
      ((AThermo.FlareBurnTonHr - FLARE_HSE_WARNING_TON_HR) * 0.85);
  end;

  // Column overpressure hazard penalty
  if AUnits.IsValidIndex(Idx.ADUColumn) then
  begin
    if AUnits.GetStatePtr(Idx.ADUColumn)^.CurrentPressureBar >= ADU_CRITICAL_PRESSURE_BAR then
    begin
      HasHSEViolation := True;
      HSEDrainPerHr := HSEDrainPerHr + 5.5;
    end
    else if AUnits.GetStatePtr(Idx.ADUColumn)^.CurrentPressureBar >= ADU_WARNING_PRESSURE_BAR then
    begin
      HasHSEViolation := True;
      HSEDrainPerHr := HSEDrainPerHr + 1.5;
    end;
  end;

  // Sum per-unit leaks, active event HSE drains, and tank overfill violations
  for I := 0 to AUnits.UnitCount - 1 do
  begin
    TSt := AUnits.GetStatePtr(I);
    TMd := AUnits.GetModifierPtr(I);

    if TMd^.HSEDrainPerHr > 0.0 then
    begin
      HasHSEViolation := True;
      HSEDrainPerHr := HSEDrainPerHr + TMd^.HSEDrainPerHr;
    end;

    if (TSt^.UnitType = utStorageTank) and (TSt^.Product <> ptCrudeOil) and
       (TSt^.LevelPct >= TANK_OVERFILL_LIMIT_PCT) then
    begin
      HasHSEViolation := True;
      HSEDrainPerHr := HSEDrainPerHr + 2.0;
    end;
  end;

  if HasHSEViolation then
  begin
    FZeroIncidentSec := 0;
    HSEDelta := -(HSEDrainPerHr * DeltaHrs);
  end
  else
  begin
    Inc(FZeroIncidentSec, Round(ASimDeltaSec));
    if (not AIsESDActive) and (FHSEScore < HSE_SCORE_MAX) then
      HSEDelta := HSE_RECOVERY_PER_HR * DeltaHrs
    else
      HSEDelta := 0.0;
  end;

  FHSEScore := EnsureRange(FHSEScore + HSEDelta, 0.0, HSE_SCORE_MAX);
  AResult.HSEDelta := HSEDelta;

  // Accumulate running session KPI averages
  FHSEAccumulator := FHSEAccumulator + FHSEScore;
  Inc(FHSESampleCount);
  if AThermo.AverageQualityPct > 0.0 then
  begin
    FQualityAccumulator := FQualityAccumulator + AThermo.AverageQualityPct;
    Inc(FQualitySampleCount);
  end;

  // ===========================================================================
  // 6. FINANCIAL & HSE FAILURE EVALUATION
  // ===========================================================================
  AResult.IsBankrupt := FCashUSD <= BANKRUPTCY_LIMIT_USD;
  AResult.IsHSEFailed := FHSEScore <= 0.0;
end;

function TEconomyHSEManager.GetAverageHSEScore: Double;
begin
  if FHSESampleCount > 0 then
    Result := FHSEAccumulator / FHSESampleCount
  else
    Result := FHSEScore;
end;

function TEconomyHSEManager.GetMarketMultiplier(AProduct: TProductType): Double;
begin
  Result := FMarketMult[AProduct];
end;

function TEconomyHSEManager.ComputeEfficiencyScore: Double;
var
  AvgHSE, AvgQual, CashScore, ContractBonus: Double;
begin
  AvgHSE := GetAverageHSEScore;
  if FQualitySampleCount > 0 then
    AvgQual := FQualityAccumulator / FQualitySampleCount
  else
    AvgQual := 95.0;

  // Normalize cash growth relative to initial $1.42M capital
  CashScore := EnsureRange((FCashUSD / INITIAL_CASH_USD) * 65.0, 0.0, 100.0);
  ContractBonus := EnsureRange((FContractsCompleted * 5.0) - (FContractsFailed * 8.0), -20.0, 20.0);

  Result := EnsureRange(
    (AvgHSE * 0.40) + (AvgQual * 0.35) + (CashScore * 0.25) + ContractBonus,
    0.0, 100.0);
end;

function TEconomyHSEManager.GetRankTier(ADaysSurvived: Integer): TShortCode;
var
  Score: Double;
begin
  Score := ComputeEfficiencyScore;
  if (Score >= 90.0) and (FHSEScore >= HSE_SCORE_OPTIMAL) and (ADaysSurvived >= 15) then
    Result := 'TIER-1 ZERO INCIDENT'
  else if Score >= 80.0 then
    Result := 'CHIEF PROCESS ENG'
  else if Score >= 65.0 then
    Result := 'SENIOR OPERATOR'
  else if Score >= 50.0 then
    Result := 'PLANT SUPERVISOR'
  else
    Result := 'PROBATIONARY';
end;

end.

