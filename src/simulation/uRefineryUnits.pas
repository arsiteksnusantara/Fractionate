unit uRefineryUnits;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, uConstants, uTypes, uScenarioLoader;

type
  PUnitSpec      = ^TUnitSpec;
  PUnitState     = ^TUnitState;
  PUnitModifiers = ^TUnitModifiers;

  { Per-tick transient modifiers aggregated from active random events.
    Reset to neutral values before each simulation tick so event effects
    remain stateless and cleanly removable. }
  TUnitModifiers = record
    ThermalEffMult: Double;
    FuelCostMult: Double;
    HealthDrainPerHr: Double;
    LockActuator: Boolean;
    CoolingCapMult: Double;
    PressureRiseBarPerHr: Double;
    FlareLoadMult: Double;
    APIGravityDelta: Double;
    SulfurWtPctDelta: Double;
    CorrosionRateMult: Double;
    TempSpikeC: Double;
    PressureDropBar: Double;
    FlowOscillationPct: Double;
    PressureLossBar: Double;
    HSEDrainPerHr: Double;
    YieldLossPct: Double;
    SensorTempOffsetC: Double;
    SensorPressureOffsetBar: Double;
    OutboundDispatchMult: Double;
    HasLeakEvent: Boolean;
    HasCavitationEvent: Boolean;
    HasSensorDriftEvent: Boolean;
  end;

  { Pre-resolved integer indices for O(1) access to core refinery units
    without string comparisons inside the Win32 fixed-timestep loop. }
  TRefineryUnitIndices = record
    CrudeTank: Integer;
    PreHeater: Integer;
    Furnace: Integer;
    ADUColumn: Integer;
    Condenser: Integer;
    FlareStack: Integer;
    ValveLPG: Integer;
    PumpNaphtha: Integer;
    PumpReflux: Integer;
    ValveDiesel: Integer;
    PumpResidue: Integer;
    TankLPG: Integer;
    TankNaphtha: Integer;
    TankAvtur: Integer;
    TankDiesel: Integer;
    TankResidue: Integer;
  end;

  { Data-oriented container managing static specifications, live states,
    maintenance timers, wear degradation, and command handling for all
    refinery units. Uses flat arrays for optimal i386 CPU cache locality. }
  TRefineryUnitManager = class
  private
    FUnitCount: Integer;
    FSpecs: array[0..MAX_UNITS - 1] of TUnitSpec;
    FStates: array[0..MAX_UNITS - 1] of TUnitState;
    FModifiers: array[0..MAX_UNITS - 1] of TUnitModifiers;
    FIndices: TRefineryUnitIndices;
    FNominalTotalPowerKW: Double;

    procedure ResolveCoreIndices;
    procedure ResetModifier(out AMod: TUnitModifiers); inline;
  public
    constructor Create;

    { Loads static unit specs and sets default operational states. }
    procedure InitializeFromSpecs(const ASpecs: TUnitSpecArray);

    { Overlays dynamic unit states from a loaded save/default snapshot. }
    procedure LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);

    { Copies current unit states into a simulation snapshot without heap allocs. }
    procedure WriteToSnapshot(var ASnapshot: TSimStateSnapshot);

    { Fast lookup helpers. }
    function FindUnitIndex(const AUnitID: TShortID): Integer;
    function GetProductTankIndex(AProduct: TProductType): Integer;
    function IsValidIndex(AIndex: Integer): Boolean; inline;

    function GetSpecPtr(AIndex: Integer): PUnitSpec; inline;
    function GetStatePtr(AIndex: Integer): PUnitState; inline;
    function GetModifierPtr(AIndex: Integer): PUnitModifiers; inline;

    { Per-tick modifier lifecycle (invoked by uEventManager & uSimEngine). }
    procedure ResetAllModifiers;
    procedure ApplyEventEffectsToUnit(AUnitIndex: Integer;
      const AEff: TRandomEventEffects; const AEventCode: TShortCode);
    procedure SyncModifierFlagsToStates;

    { Operator command handlers (invoked on Simulation Thread from CommandQueue). }
    function SetFurnaceTargetTemp(AIndex: Integer; ATargetTempC: Double;
      out AFeedback: string): Boolean;
    function SetValveOpening(AIndex: Integer; AOpeningPct: Double;
      out AFeedback: string): Boolean;
    function ToggleUnitPower(AIndex: Integer; ARunning: Boolean;
      out AFeedback: string): Boolean;
    function ToggleBackupPump(AIndex: Integer; AEngaged: Boolean;
      out AFeedback: string): Boolean;
    function StartMaintenance(AIndex: Integer; out ACostUSD: Double;
      out AFeedback: string): Boolean;
    function CalibrateSensor(AIndex: Integer; out AFeedback: string): Boolean;

    { Emergency Shutdown (ESD) unit transitions. }
    procedure ApplyESD;
    procedure ResetESD;

    { Tank inventory helper. Applies ADeltaBBL clamped to [0, CapacityBBL] and
      returns the actual volume change applied. }
    function AdjustTankVolume(AIndex: Integer; ADeltaBBL: Double): Double;

    { Advances maintenance countdowns, fouling, mechanical wear, and updates
      sensor display values. Bit I of ACompletedMask is set if unit I finished
      maintenance during this tick. }
    procedure StepMaintenanceAndWear(ASimDeltaSec: Double;
      out ACompletedMask: LongWord);

    { Calculates total electrical load vs available plant power capacity. }
    procedure CalculatePowerMetrics(APowerCapPct: Double;
      out ATotalDemandKW, AAvailableKW, ALoadPct: Double);

    { Evaluates per-unit alarm states and returns the highest global alarm. }
    function EvaluateUnitAlarms(AIsESDActive: Boolean): TAlarmLevel;

    property UnitCount: Integer read FUnitCount;
    property Indices: TRefineryUnitIndices read FIndices;
    property NominalTotalPowerKW: Double read FNominalTotalPowerKW;
  end;

implementation

{ TRefineryUnitManager }

constructor TRefineryUnitManager.Create;
begin
  inherited Create;
  FUnitCount := 0;
  FNominalTotalPowerKW := 1.0;
  FillChar(FSpecs, SizeOf(FSpecs), 0);
  FillChar(FStates, SizeOf(FStates), 0);
  ResolveCoreIndices;
  ResetAllModifiers;
end;

procedure TRefineryUnitManager.ResetModifier(out AMod: TUnitModifiers);
begin
  AMod := Default(TUnitModifiers);
  AMod.ThermalEffMult := 1.0;
  AMod.FuelCostMult := 1.0;
  AMod.CoolingCapMult := 1.0;
  AMod.FlareLoadMult := 1.0;
  AMod.CorrosionRateMult := 1.0;
  AMod.OutboundDispatchMult := 1.0;
end;

procedure TRefineryUnitManager.ResolveCoreIndices;
begin
  FIndices.CrudeTank   := FindUnitIndex(UNIT_ID_CRUDE_TANK);
  FIndices.PreHeater   := FindUnitIndex(UNIT_ID_PREHEATER);
  FIndices.Furnace     := FindUnitIndex(UNIT_ID_FURNACE);
  FIndices.ADUColumn   := FindUnitIndex(UNIT_ID_ADU_COLUMN);
  FIndices.Condenser   := FindUnitIndex(UNIT_ID_CONDENSER);
  FIndices.FlareStack  := FindUnitIndex(UNIT_ID_FLARE_STACK);
  FIndices.ValveLPG    := FindUnitIndex(UNIT_ID_VALVE_LPG);
  FIndices.PumpNaphtha := FindUnitIndex(UNIT_ID_PUMP_NAPHTHA);
  FIndices.PumpReflux  := FindUnitIndex(UNIT_ID_PUMP_REFLUX);
  FIndices.ValveDiesel := FindUnitIndex(UNIT_ID_VALVE_DIESEL);
  FIndices.PumpResidue := FindUnitIndex(UNIT_ID_PUMP_RESIDUE);
  FIndices.TankLPG     := FindUnitIndex(UNIT_ID_TANK_LPG);
  FIndices.TankNaphtha := FindUnitIndex(UNIT_ID_TANK_NAPHTHA);
  FIndices.TankAvtur   := FindUnitIndex(UNIT_ID_TANK_AVTUR);
  FIndices.TankDiesel  := FindUnitIndex(UNIT_ID_TANK_DIESEL);
  FIndices.TankResidue := FindUnitIndex(UNIT_ID_TANK_RESIDUE);
end;

procedure TRefineryUnitManager.InitializeFromSpecs(const ASpecs: TUnitSpecArray);
var
  I, Cnt: Integer;
begin
  Cnt := Length(ASpecs);
  if Cnt > MAX_UNITS then
    Cnt := MAX_UNITS;

  FUnitCount := Cnt;
  FNominalTotalPowerKW := 0.0;

  for I := 0 to FUnitCount - 1 do
  begin
    FSpecs[I] := ASpecs[I];
    FNominalTotalPowerKW := FNominalTotalPowerKW + FSpecs[I].PowerKW;

    FStates[I] := Default(TUnitState);
    FStates[I].UnitID := FSpecs[I].UnitID;
    FStates[I].UnitName := FSpecs[I].UnitName;
    FStates[I].UnitType := FSpecs[I].UnitType;
    FStates[I].Product := FSpecs[I].Product;
    FStates[I].HealthPct := 100.0;
    FStates[I].CurrentTempC := FSpecs[I].NominalTempC;
    FStates[I].DisplayTempC := FSpecs[I].NominalTempC;
    FStates[I].TargetTempC := FSpecs[I].NominalTempC;
    FStates[I].CurrentPressureBar := FSpecs[I].NominalPressureBar;
    FStates[I].DisplayPressureBar := FSpecs[I].NominalPressureBar;
    FStates[I].TrayDiffBar := FSpecs[I].TrayDiffBar;
    FStates[I].CurrentFlowBPH := 0.0;
    FStates[I].LevelPct := FSpecs[I].InitialLevelPct;
    FStates[I].VolumeBBL := (FSpecs[I].InitialLevelPct * 0.01) * FSpecs[I].CapacityBBL;
    FStates[I].ValveOpeningPct := FSpecs[I].InitialOpeningPct;
    FStates[I].CurrentRPM := FSpecs[I].NominalRPM;
    FStates[I].FlareBurnTonHr := FSpecs[I].NominalBurnTonHr;
    FStates[I].ThermalEfficiency := FSpecs[I].ThermalEfficiency;
    FStates[I].APIGravity := FSpecs[I].APIGravity;
    FStates[I].SulfurWtPct := FSpecs[I].SulfurWtPct;
    FStates[I].QualityPct := 98.0;
    FStates[I].IsRunning := True;
    FStates[I].BackupEngaged := False;
    FStates[I].IsMaintenance := False;
    FStates[I].MaintenanceRemSec := 0;
    FStates[I].AlarmLevel := alNormal;
  end;

  if FNominalTotalPowerKW < 1.0 then
    FNominalTotalPowerKW := 1.0;

  ResolveCoreIndices;
  ResetAllModifiers;
end;

procedure TRefineryUnitManager.LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);
var
  I, LocalIdx: Integer;
begin
  for I := 0 to ASnapshot.UnitCount - 1 do
  begin
    LocalIdx := FindUnitIndex(ASnapshot.Units[I].UnitID);
    if LocalIdx >= 0 then
    begin
      FStates[LocalIdx] := ASnapshot.Units[I];
      // Preserve static identity fields from specs
      FStates[LocalIdx].UnitName := FSpecs[LocalIdx].UnitName;
      FStates[LocalIdx].UnitType := FSpecs[LocalIdx].UnitType;
      FStates[LocalIdx].Product := FSpecs[LocalIdx].Product;

      if FSpecs[LocalIdx].CapacityBBL > 0.0 then
      begin
        FStates[LocalIdx].LevelPct := EnsureRange(FStates[LocalIdx].LevelPct, 0.0, 100.0);
        FStates[LocalIdx].VolumeBBL :=
          (FStates[LocalIdx].LevelPct * 0.01) * FSpecs[LocalIdx].CapacityBBL;
      end;
    end;
  end;
end;

procedure TRefineryUnitManager.WriteToSnapshot(var ASnapshot: TSimStateSnapshot);
begin
  ASnapshot.UnitCount := FUnitCount;
  if FUnitCount > 0 then
    Move(FStates[0], ASnapshot.Units[0], FUnitCount * SizeOf(TUnitState));
end;

function TRefineryUnitManager.FindUnitIndex(const AUnitID: TShortID): Integer;
var
  I: Integer;
begin
  for I := 0 to FUnitCount - 1 do
    if FStates[I].UnitID = AUnitID then
      Exit(I);
  Result := -1;
end;

function TRefineryUnitManager.GetProductTankIndex(AProduct: TProductType): Integer;
begin
  case AProduct of
    ptCrudeOil: Result := FIndices.CrudeTank;
    ptLPG:      Result := FIndices.TankLPG;
    ptNaphtha:  Result := FIndices.TankNaphtha;
    ptAvtur:    Result := FIndices.TankAvtur;
    ptDiesel:   Result := FIndices.TankDiesel;
    ptResidue:  Result := FIndices.TankResidue;
  else
    Result := -1;
  end;
end;

function TRefineryUnitManager.IsValidIndex(AIndex: Integer): Boolean;
begin
  Result := (AIndex >= 0) and (AIndex < FUnitCount);
end;

function TRefineryUnitManager.GetSpecPtr(AIndex: Integer): PUnitSpec;
begin
  Result := @FSpecs[AIndex];
end;

function TRefineryUnitManager.GetStatePtr(AIndex: Integer): PUnitState;
begin
  Result := @FStates[AIndex];
end;

function TRefineryUnitManager.GetModifierPtr(AIndex: Integer): PUnitModifiers;
begin
  Result := @FModifiers[AIndex];
end;

procedure TRefineryUnitManager.ResetAllModifiers;
var
  I: Integer;
begin
  for I := 0 to MAX_UNITS - 1 do
    ResetModifier(FModifiers[I]);
end;

procedure TRefineryUnitManager.ApplyEventEffectsToUnit(AUnitIndex: Integer;
  const AEff: TRandomEventEffects; const AEventCode: TShortCode);
var
  M: PUnitModifiers;
begin
  if not IsValidIndex(AUnitIndex) then
    Exit;

  M := @FModifiers[AUnitIndex];
  M^.ThermalEffMult := M^.ThermalEffMult * AEff.ThermalEffMult;
  M^.FuelCostMult := M^.FuelCostMult * AEff.FuelCostMult;
  M^.HealthDrainPerHr := M^.HealthDrainPerHr + AEff.HealthDrainPerHr;
  if AEff.LockActuator then
    M^.LockActuator := True;
  M^.CoolingCapMult := M^.CoolingCapMult * AEff.CoolingCapMult;
  M^.PressureRiseBarPerHr := M^.PressureRiseBarPerHr + AEff.PressureRiseBarPerHr;
  M^.FlareLoadMult := M^.FlareLoadMult * AEff.FlareLoadMult;
  M^.APIGravityDelta := M^.APIGravityDelta + AEff.APIGravityDelta;
  M^.SulfurWtPctDelta := M^.SulfurWtPctDelta + AEff.SulfurWtPctDelta;
  M^.CorrosionRateMult := M^.CorrosionRateMult * AEff.CorrosionRateMult;
  M^.TempSpikeC := M^.TempSpikeC + AEff.TempSpikeC;
  M^.PressureDropBar := M^.PressureDropBar + AEff.PressureDropBar;
  M^.FlowOscillationPct := Max(M^.FlowOscillationPct, AEff.FlowOscillationPct);
  M^.PressureLossBar := M^.PressureLossBar + AEff.PressureLossBar;
  M^.HSEDrainPerHr := M^.HSEDrainPerHr + AEff.HSEDrainPerHr;
  M^.YieldLossPct := Min(85.0, M^.YieldLossPct + AEff.YieldLossPct);
  M^.SensorTempOffsetC := M^.SensorTempOffsetC + AEff.SensorTempOffsetC;
  M^.SensorPressureOffsetBar := M^.SensorPressureOffsetBar + AEff.SensorPressureOffsetBar;
  M^.OutboundDispatchMult := M^.OutboundDispatchMult * AEff.OutboundDispatchMult;

  if AEventCode = 'EVT_PIPE_LEAK' then
    M^.HasLeakEvent := True
  else if AEventCode = 'EVT_PUMP_CAVITATION' then
    M^.HasCavitationEvent := True
  else if AEventCode = 'EVT_SENSOR_DRIFT' then
    M^.HasSensorDriftEvent := True;
end;

procedure TRefineryUnitManager.SyncModifierFlagsToStates;
var
  I: Integer;
begin
  for I := 0 to FUnitCount - 1 do
  begin
    FStates[I].IsActuatorLocked := FModifiers[I].LockActuator;
    FStates[I].IsLeaking := FModifiers[I].HasLeakEvent;
    FStates[I].IsSensorDrifting := FModifiers[I].HasSensorDriftEvent;
    // Cavitation flag can be set by either an active event or low tank suction level
    if FModifiers[I].HasCavitationEvent and (not FStates[I].BackupEngaged) then
      FStates[I].IsCavitating := True
    else if not FModifiers[I].HasCavitationEvent then
      FStates[I].IsCavitating := False;
  end;
end;

function TRefineryUnitManager.SetFurnaceTargetTemp(AIndex: Integer;
  ATargetTempC: Double; out AFeedback: string): Boolean;
var
  Clamped: Double;
begin
  Result := False;
  AFeedback := '';

  // Allow targeting Furnace directly or redirecting when ADU-101 is inspected
  if (not IsValidIndex(AIndex)) or (FSpecs[AIndex].UnitType <> utFurnace) then
  begin
    if IsValidIndex(FIndices.Furnace) then
      AIndex := FIndices.Furnace
    else
      Exit(False);
  end;

  if FStates[AIndex].IsMaintenance then
  begin
    AFeedback := string(FStates[AIndex].UnitID) + ' is offline for maintenance.';
    Exit(False);
  end;

  Clamped := EnsureRange(ATargetTempC,
    FSpecs[AIndex].MinTargetTempC, FSpecs[AIndex].MaxTargetTempC);
  FStates[AIndex].TargetTempC := Clamped;
  AFeedback := Format('Furnace %s fuel gas regulated to %.0f°C',
    [string(FStates[AIndex].UnitID), Clamped]);
  Result := True;
end;

function TRefineryUnitManager.SetValveOpening(AIndex: Integer;
  AOpeningPct: Double; out AFeedback: string): Boolean;
var
  Clamped: Double;
begin
  Result := False;
  AFeedback := '';

  if not IsValidIndex(AIndex) then
    Exit(False);

  if FStates[AIndex].IsActuatorLocked then
  begin
    AFeedback := Format('%s actuator jammed! Dispatch maintenance to unlock.',
      [string(FStates[AIndex].UnitID)]);
    Exit(False);
  end;

  Clamped := EnsureRange(AOpeningPct, 0.0, 100.0);
  FStates[AIndex].ValveOpeningPct := Clamped;
  AFeedback := Format('Valve %s opening adjusted to %.0f%%',
    [string(FStates[AIndex].UnitID), Clamped]);
  Result := True;
end;

function TRefineryUnitManager.ToggleUnitPower(AIndex: Integer;
  ARunning: Boolean; out AFeedback: string): Boolean;
begin
  Result := False;
  AFeedback := '';

  if not IsValidIndex(AIndex) then
    Exit(False);

  if ARunning and FStates[AIndex].IsMaintenance then
  begin
    AFeedback := Format('Cannot start %s while maintenance is in progress.',
      [string(FStates[AIndex].UnitID)]);
    Exit(False);
  end;

  if ARunning and (FStates[AIndex].HealthPct <= 1.0) then
  begin
    AFeedback := Format('%s mechanically failed (0%% health). Maintenance required.',
      [string(FStates[AIndex].UnitID)]);
    Exit(False);
  end;

  FStates[AIndex].IsRunning := ARunning;
  if FSpecs[AIndex].UnitType = utPump then
  begin
    if ARunning then
      FStates[AIndex].CurrentRPM := FSpecs[AIndex].NominalRPM
    else
      FStates[AIndex].CurrentRPM := 0;
  end;

  if ARunning then
    AFeedback := Format('%s %s started.',
      [string(FStates[AIndex].UnitID), string(FStates[AIndex].UnitName)])
  else
    AFeedback := Format('%s %s shut down.',
      [string(FStates[AIndex].UnitID), string(FStates[AIndex].UnitName)]);
  Result := True;
end;

function TRefineryUnitManager.ToggleBackupPump(AIndex: Integer;
  AEngaged: Boolean; out AFeedback: string): Boolean;
begin
  Result := False;
  AFeedback := '';

  if not IsValidIndex(AIndex) then
    Exit(False);

  if not FSpecs[AIndex].HasBackupPump then
  begin
    AFeedback := Format('%s has no standby backup unit.', [string(FStates[AIndex].UnitID)]);
    Exit(False);
  end;

  FStates[AIndex].BackupEngaged := AEngaged;
  if AEngaged then
  begin
    FStates[AIndex].IsRunning := True;
    FStates[AIndex].IsCavitating := False;
    if FSpecs[AIndex].NominalRPM > 0 then
      FStates[AIndex].CurrentRPM := FSpecs[AIndex].NominalRPM;
    AFeedback := Format('%s standby backup pump ENGAGED.', [string(FStates[AIndex].UnitID)]);
  end
  else
    AFeedback := Format('%s standby backup pump disengaged.', [string(FStates[AIndex].UnitID)]);

  Result := True;
end;

function TRefineryUnitManager.StartMaintenance(AIndex: Integer;
  out ACostUSD: Double; out AFeedback: string): Boolean;
begin
  Result := False;
  ACostUSD := 0.0;
  AFeedback := '';

  if not IsValidIndex(AIndex) then
    Exit(False);

  if FStates[AIndex].IsMaintenance then
  begin
    AFeedback := Format('Maintenance crew already active on %s.',
      [string(FStates[AIndex].UnitID)]);
    Exit(False);
  end;

  ACostUSD := FSpecs[AIndex].MaintenanceCostUSD;
  FStates[AIndex].IsMaintenance := True;
  FStates[AIndex].MaintenanceRemSec := MAINTENANCE_DURATION_SEC;

  // Non-storage process units go offline unless protected by a standby backup pump
  if (FSpecs[AIndex].UnitType in [utPump, utFurnace, utHeatExchanger]) and
     (not FStates[AIndex].BackupEngaged) then
  begin
    FStates[AIndex].IsRunning := False;
    FStates[AIndex].CurrentRPM := 0;
  end;

  AFeedback := Format('Maintenance team dispatched to %s ($%.0n, ~2h).',
    [string(FStates[AIndex].UnitID), ACostUSD]);
  Result := True;
end;

function TRefineryUnitManager.CalibrateSensor(AIndex: Integer;
  out AFeedback: string): Boolean;
begin
  Result := False;
  AFeedback := '';

  if not IsValidIndex(AIndex) then
    Exit(False);

  FStates[AIndex].IsSensorDrifting := False;
  FStates[AIndex].DisplayTempC := FStates[AIndex].CurrentTempC;
  FStates[AIndex].DisplayPressureBar := FStates[AIndex].CurrentPressureBar;
  FModifiers[AIndex].HasSensorDriftEvent := False;
  FModifiers[AIndex].SensorTempOffsetC := 0.0;
  FModifiers[AIndex].SensorPressureOffsetBar := 0.0;

  AFeedback := Format('Instrumentation sensors on %s recalibrated.',
    [string(FStates[AIndex].UnitID)]);
  Result := True;
end;

procedure TRefineryUnitManager.ApplyESD;
var
  I: Integer;
begin
  for I := 0 to FUnitCount - 1 do
  begin
    case FSpecs[I].UnitType of
      utFurnace:
        begin
          FStates[I].IsRunning := False;
          FStates[I].TargetTempC := FSpecs[I].MinTargetTempC;
        end;
      utPump:
        begin
          FStates[I].IsRunning := False;
          FStates[I].BackupEngaged := False;
          FStates[I].CurrentRPM := 0;
        end;
      utControlValve:
        begin
          FStates[I].ValveOpeningPct := 0.0;
        end;
      utFlareStack:
        begin
          // Blowdown relief valve opens wide to safely vent column pressure
          FStates[I].IsRunning := True;
          FStates[I].ValveOpeningPct := 100.0;
        end;
      utCondenser:
        begin
          // Keep condenser cooling online during emergency depressurization
          FStates[I].IsRunning := True;
        end;
    else
      ;
    end;
  end;
end;

procedure TRefineryUnitManager.ResetESD;
var
  I: Integer;
begin
  for I := 0 to FUnitCount - 1 do
  begin
    if FStates[I].IsMaintenance or (FStates[I].HealthPct <= 1.0) then
      Continue;

    case FSpecs[I].UnitType of
      utFurnace:
        begin
          FStates[I].IsRunning := True;
          FStates[I].TargetTempC := FSpecs[I].NominalTempC;
        end;
      utPump:
        begin
          FStates[I].IsRunning := True;
          FStates[I].CurrentRPM := FSpecs[I].NominalRPM;
        end;
      utControlValve:
        begin
          FStates[I].ValveOpeningPct := FSpecs[I].InitialOpeningPct;
        end;
      utFlareStack:
        begin
          FStates[I].ValveOpeningPct := 15.0;
        end;
    else
      FStates[I].IsRunning := True;
    end;
  end;
end;

function TRefineryUnitManager.AdjustTankVolume(AIndex: Integer;
  ADeltaBBL: Double): Double;
var
  Cap, OldVol, NewVol: Double;
begin
  Result := 0.0;
  if not IsValidIndex(AIndex) then
    Exit;

  Cap := FSpecs[AIndex].CapacityBBL;
  if Cap <= 0.0 then
    Exit;

  OldVol := FStates[AIndex].VolumeBBL;
  NewVol := EnsureRange(OldVol + ADeltaBBL, 0.0, Cap);
  FStates[AIndex].VolumeBBL := NewVol;
  FStates[AIndex].LevelPct := (NewVol / Cap) * 100.0;
  Result := NewVol - OldVol;
end;

procedure TRefineryUnitManager.StepMaintenanceAndWear(ASimDeltaSec: Double;
  out ACompletedMask: LongWord);
var
  I: Integer;
  DeltaHrs, WearPerHr, SulfurFactor, CorrosionMult: Double;
  St: PUnitState;
  Sp: PUnitSpec;
  Md: PUnitModifiers;
begin
  ACompletedMask := 0;
  if ASimDeltaSec <= 0.0 then
    Exit;

  DeltaHrs := ASimDeltaSec / SECONDS_PER_HOUR;

  // Read crude oil sulfur factor to scale piping/column corrosion wear
  SulfurFactor := 1.0;
  CorrosionMult := 1.0;
  if IsValidIndex(FIndices.CrudeTank) then
  begin
    SulfurFactor := 1.0 + Max(0.0, (FStates[FIndices.CrudeTank].SulfurWtPct - 0.65) * 0.8);
    CorrosionMult := FModifiers[FIndices.CrudeTank].CorrosionRateMult;
  end;

  for I := 0 to FUnitCount - 1 do
  begin
    St := @FStates[I];
    Sp := @FSpecs[I];
    Md := @FModifiers[I];

    // 1. Advance active maintenance timer
    if St^.IsMaintenance then
    begin
      Dec(St^.MaintenanceRemSec, Round(ASimDeltaSec));
      if St^.MaintenanceRemSec <= 0 then
      begin
        St^.MaintenanceRemSec := 0;
        St^.IsMaintenance := False;
        St^.HealthPct := 100.0;
        St^.ThermalEfficiency := Sp^.ThermalEfficiency;
        St^.IsActuatorLocked := False;
        St^.IsLeaking := False;
        St^.IsCavitating := False;
        St^.IsRunning := True;
        if Sp^.UnitType = utPump then
          St^.CurrentRPM := Sp^.NominalRPM;

        if I < 32 then
          ACompletedMask := ACompletedMask or (LongWord(1) shl I);
      end;
    end
    else
    begin
      // 2. Mechanical & process wear while operating
      WearPerHr := 0.0;
      if St^.IsRunning then
        WearPerHr := 0.06 * SulfurFactor * CorrosionMult;

      // Extra wear under over-temperature, coking, or over-pressure stress
      if (Sp^.UnitType = utFurnace) and (St^.CurrentTempC > Sp^.CokingThresholdC) then
        WearPerHr := WearPerHr + 1.8 * ((St^.CurrentTempC - Sp^.CokingThresholdC) / 10.0);

      if (Sp^.DesignPressureBar > 0.0) and
         (St^.CurrentPressureBar > Sp^.DesignPressureBar * 0.85) then
        WearPerHr := WearPerHr + 2.2;

      if St^.IsCavitating then
        WearPerHr := WearPerHr + 5.0;

      // Add explicit health drain from active random events
      WearPerHr := WearPerHr + Md^.HealthDrainPerHr;

      if WearPerHr > 0.0 then
      begin
        St^.HealthPct := Max(0.0, St^.HealthPct - (WearPerHr * DeltaHrs));
        if (St^.HealthPct <= 0.0) and (Sp^.UnitType in [utPump, utFurnace]) then
        begin
          St^.IsRunning := False;
          St^.CurrentRPM := 0;
        end;
      end;

      // 3. Gradual heat exchanger fouling
      if (Sp^.UnitType = utHeatExchanger) and St^.IsRunning and (Sp^.FoulingRatePerHr > 0.0) then
        St^.ThermalEfficiency := Max(0.40,
          St^.ThermalEfficiency - (Sp^.FoulingRatePerHr * DeltaHrs * SulfurFactor));
    end;

    // 4. Update displayed instrumentation readings (applies Sensor Drift offsets)
    if St^.IsSensorDrifting then
    begin
      St^.DisplayTempC := St^.CurrentTempC + Md^.SensorTempOffsetC;
      St^.DisplayPressureBar := Max(0.0, St^.CurrentPressureBar + Md^.SensorPressureOffsetBar);
    end
    else
    begin
      St^.DisplayTempC := St^.CurrentTempC;
      St^.DisplayPressureBar := St^.CurrentPressureBar;
    end;
  end;
end;

procedure TRefineryUnitManager.CalculatePowerMetrics(APowerCapPct: Double;
  out ATotalDemandKW, AAvailableKW, ALoadPct: Double);
var
  I: Integer;
begin
  ATotalDemandKW := 0.0;
  for I := 0 to FUnitCount - 1 do
  begin
    if FStates[I].IsRunning then
    begin
      ATotalDemandKW := ATotalDemandKW + FSpecs[I].PowerKW;
      if FStates[I].BackupEngaged then
        ATotalDemandKW := ATotalDemandKW + (FSpecs[I].PowerKW * 0.35);
    end;
  end;

  AAvailableKW := FNominalTotalPowerKW * EnsureRange(APowerCapPct * 0.01, 0.1, 1.5);
  if AAvailableKW > 0.0 then
    ALoadPct := (ATotalDemandKW / AAvailableKW) * 100.0
  else
    ALoadPct := 100.0;
end;

function TRefineryUnitManager.EvaluateUnitAlarms(AIsESDActive: Boolean): TAlarmLevel;
var
  I: Integer;
  UnitAlarm, Highest: TAlarmLevel;
  St: PUnitState;
  Sp: PUnitSpec;
begin
  if AIsESDActive then
  begin
    for I := 0 to FUnitCount - 1 do
      FStates[I].AlarmLevel := alESD;
    Exit(alESD);
  end;

  Highest := alNormal;

  for I := 0 to FUnitCount - 1 do
  begin
    St := @FStates[I];
    Sp := @FSpecs[I];
    UnitAlarm := alNormal;

    // Health-based alerts
    if St^.HealthPct <= UNIT_HEALTH_CRITICAL_PCT then
      UnitAlarm := alCritical
    else if St^.HealthPct <= UNIT_HEALTH_WARNING_PCT then
      UnitAlarm := alWarning;

    // Active hazard alerts
    if St^.IsLeaking then
      UnitAlarm := alCritical
    else if (St^.IsCavitating or St^.IsActuatorLocked) and (UnitAlarm < alWarning) then
      UnitAlarm := alWarning;

    // Unit-type specific process threshold checks
    case Sp^.UnitType of
      utDistillationColumn:
        begin
          if St^.CurrentPressureBar >= ADU_CRITICAL_PRESSURE_BAR then
            UnitAlarm := alCritical
          else if (St^.CurrentPressureBar >= ADU_WARNING_PRESSURE_BAR) and
                  (UnitAlarm < alWarning) then
            UnitAlarm := alWarning;
        end;

      utFurnace:
        begin
          if St^.CurrentTempC >= Sp^.MaxTargetTempC - 8.0 then
            UnitAlarm := alCritical
          else if (St^.CurrentTempC >= Sp^.CokingThresholdC) and
                  (UnitAlarm < alWarning) then
            UnitAlarm := alWarning;
        end;

      utCondenser:
        begin
          if St^.CurrentTempC >= Sp^.MaxTempC - 10.0 then
            UnitAlarm := alCritical
          else if (St^.CurrentTempC >= Sp^.NominalTempC + 20.0) and
                  (UnitAlarm < alWarning) then
            UnitAlarm := alWarning;
        end;

      utFlareStack:
        begin
          if St^.FlareBurnTonHr >= Sp^.MaxBurnTonHr * 0.75 then
            UnitAlarm := alCritical
          else if (St^.FlareBurnTonHr >= FLARE_HSE_WARNING_TON_HR) and
                  (UnitAlarm < alWarning) then
            UnitAlarm := alWarning;
        end;

      utStorageTank:
        begin
          if Sp^.UnitRole = urFeedstock then
          begin
            if St^.LevelPct <= 5.0 then
              UnitAlarm := alCritical
            else if (St^.LevelPct <= TANK_CAVITATION_LEVEL_PCT) and
                    (UnitAlarm < alWarning) then
              UnitAlarm := alWarning;
          end
          else
          begin
            if St^.LevelPct >= TANK_OVERFILL_LIMIT_PCT then
              UnitAlarm := alCritical
            else if (St^.LevelPct >= TANK_HIGH_WARNING_PCT) and
                    (UnitAlarm < alWarning) then
              UnitAlarm := alWarning;
          end;
        end;
    else
      ;
    end;

    St^.AlarmLevel := UnitAlarm;
    if UnitAlarm > Highest then
      Highest := UnitAlarm;
  end;

  Result := Highest;
end;

end.

