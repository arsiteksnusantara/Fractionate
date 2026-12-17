unit uSimEngine;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Math,
  uConstants, uTypes, uCommandQueue, uStateSnapshot, uScenarioLoader,
  uRefineryUnits, uThermodynamics, uEconomyHSE, uEventManager;

const
  TELEMETRY_SAMPLE_INTERVAL_SEC = 60.0;  // 1 sample per simulated minute (240 = 4h)
  STARTUP_GRACE_SIM_SEC         = 900.0; // 15 simulated minutes grace period on new shift
  CAVITATION_AUDIO_COOLDOWN_MS  = 3000;  // Prevent per-tick cavitation SFX spam
  SETPOINT_LOG_COOLDOWN_MS      = 1200;  // Coalesce rapid slider drag log entries

type
  { Deterministic fixed-timestep refinery process simulation orchestrator.
    Executes on the background simulation thread, drains operator commands,
    advances events, thermodynamics, unit wear, and economy/HSE, and publishes
    zero-allocation state snapshots to TStateSnapshotStore. }
  TSimEngine = class
  private
    FCommandQueue: TCommandQueue;
    FSnapshotStore: TStateSnapshotStore;
    FStateLock: TCriticalSection;

    FScenario: TScenarioPack;
    FSettings: TAppSettings;

    // Core simulation subsystems
    FUnitManager: TRefineryUnitManager;
    FThermoSolver: TThermodynamicsSolver;
    FEconomyHSE: TEconomyHSEManager;
    FEventManager: TEventManager;

    // Master simulation clock & status
    FTickCount: Int64;
    FSimDay: Integer;
    FSimSecondsOfDay: Integer;
    FTotalSimSeconds: Int64;
    FSimSecFrac: Double;
    FGraceRemainingSec: Double;
    FTimeScale: Integer;
    FGameState: TGameState;
    FGlobalAlarm: TAlarmLevel;
    FPrevGlobalAlarm: TAlarmLevel;
    FIsESDActive: Boolean;
    FTotalProductionBPD: Double;
    FPowerLoadPct: Double;

    // Preallocated working buffers (zero heap allocation inside StepTick)
    FPipeStates: array[0..MAX_PIPES - 1] of TPipeFlowState;
    FPipeCount: Integer;
    FWorkSnapshot: TSimStateSnapshot;
    FCmdBatch: TSimCommandBatch;

    FTelemetryAccumSec: Double;
    FAutoSaveAccumSec: Double;
    FLastCavitationAudioMs: QWord;
    FLastSetpointLogMs: QWord;
    FLastSetpointLogUnit: Integer;
    FPendingAutoSave: LongInt;   // Atomic flag (0/1)
    FPendingSoundMask: LongWord; // Atomic bitmask indexed by Ord(TSoundId)

    function ResolveCommandUnitIndex(const ACmd: TSimCommand): Integer;
    procedure QueueSound(ASound: TSoundId); inline;
    procedure EmitLog(ASeverity: TLogSeverity; const AMsg: string); inline;
    procedure EmitSetpointLog(AUnitIdx: Integer; const AMsg: string);
    procedure InitPipesFromLayout;
    procedure ExecuteCommand(const ACmd: TSimCommand);
    procedure ProcessCommands;
    procedure CheckCavitationAudio;
    procedure BuildAndPublishSnapshot(ACaptureTelemetry: Boolean);
  public
    constructor Create(ACommandQueue: TCommandQueue;
      ASnapshotStore: TStateSnapshotStore);
    destructor Destroy; override;

    { Initializes a fresh simulation from scenario JSON definitions and settings. }
    procedure InitializeNewGame(const AScenario: TScenarioPack;
      const ASettings: TAppSettings);

    { Restores simulation state from a loaded snapshot (SQLite save or DEFAULT_MVP). }
    procedure LoadFromSnapshot(const AScenario: TScenarioPack;
      const ASettings: TAppSettings; const ASnapshot: TSimStateSnapshot);

    { Advances the simulation by one fixed timestep (called by TSimThread). }
    procedure StepTick;

    { Thread-safe copy of the latest engine snapshot for background persistence. }
    procedure CopyCurrentSnapshot(out ADest: TSimStateSnapshot);

    { Lock-free atomic consumers for UI/Audio/AutoSave integration. }
    function ConsumePendingAutoSave: Boolean;
    function ConsumePendingSoundMask: LongWord;

    { Computes final career/session KPI summary for end-of-game & high scores. }
    procedure GetSessionKPI(out ADaysSurvived: Integer;
      out AFinalCash, AAvgHSE, AEfficiency: Double; out ARankTier: TShortCode);

    property UnitManager: TRefineryUnitManager read FUnitManager;
    property EconomyHSE: TEconomyHSEManager read FEconomyHSE;
    property EventManager: TEventManager read FEventManager;
    property GameState: TGameState read FGameState;
    property TimeScale: Integer read FTimeScale;
    property GlobalAlarm: TAlarmLevel read FGlobalAlarm;
    property IsESDActive: Boolean read FIsESDActive;
    property TickCount: Int64 read FTickCount;
  end;

implementation

{ TSimEngine }

constructor TSimEngine.Create(ACommandQueue: TCommandQueue;
  ASnapshotStore: TStateSnapshotStore);
begin
  inherited Create;
  FCommandQueue := ACommandQueue;
  FSnapshotStore := ASnapshotStore;
  FStateLock := TCriticalSection.Create;

  FUnitManager := TRefineryUnitManager.Create;
  FThermoSolver := TThermodynamicsSolver.Create;
  FEconomyHSE := TEconomyHSEManager.Create;
  FEventManager := TEventManager.Create;

  FTickCount := 0;
  FSimDay := 1;
  FSimSecondsOfDay := 0;
  FTotalSimSeconds := 0;
  FSimSecFrac := 0.0;
  FGraceRemainingSec := 0.0;
  FTimeScale := TIME_SCALE_1X;
  FGameState := gsPaused;
  FGlobalAlarm := alNormal;
  FPrevGlobalAlarm := alNormal;
  FIsESDActive := False;
  FTotalProductionBPD := 0.0;
  FPowerLoadPct := 0.0;
  FPipeCount := 0;
  FTelemetryAccumSec := 0.0;
  FAutoSaveAccumSec := 0.0;
  FLastCavitationAudioMs := 0;
  FLastSetpointLogMs := 0;
  FLastSetpointLogUnit := -1;
  FPendingAutoSave := 0;
  FPendingSoundMask := 0;

  InitEmptySnapshot(FWorkSnapshot);
  FillChar(FPipeStates, SizeOf(FPipeStates), 0);
end;

destructor TSimEngine.Destroy;
begin
  FreeAndNil(FEventManager);
  FreeAndNil(FEconomyHSE);
  FreeAndNil(FThermoSolver);
  FreeAndNil(FUnitManager);
  FreeAndNil(FStateLock);
  inherited Destroy;
end;

procedure TSimEngine.QueueSound(ASound: TSoundId);
var
  BitMask, OldVal, NewVal: LongWord;
begin
  BitMask := LongWord(1) shl Ord(ASound);
  repeat
    OldVal := FPendingSoundMask;
    NewVal := OldVal or BitMask;
  until InterLockedCompareExchange(LongInt(FPendingSoundMask), LongInt(NewVal), LongInt(OldVal)) = LongInt(OldVal);
end;

procedure TSimEngine.EmitLog(ASeverity: TLogSeverity; const AMsg: string);
begin
  if FSnapshotStore <> nil then
    FSnapshotStore.AppendLog(FSimSecondsOfDay, ASeverity, AMsg);
end;

procedure TSimEngine.EmitSetpointLog(AUnitIdx: Integer; const AMsg: string);
var
  NowMs: QWord;
begin
  if AMsg = '' then
    Exit;

  NowMs := GetTickCount64;
  if (AUnitIdx <> FLastSetpointLogUnit) or
     (NowMs < FLastSetpointLogMs) or
     ((NowMs - FLastSetpointLogMs) >= SETPOINT_LOG_COOLDOWN_MS) then
  begin
    FLastSetpointLogMs := NowMs;
    FLastSetpointLogUnit := AUnitIdx;
    EmitLog(lsInfo, AMsg);
  end;
end;

procedure TSimEngine.InitPipesFromLayout;
var
  I: Integer;
begin
  FPipeCount := FScenario.Layout.PipeCount;
  if FPipeCount > MAX_PIPES then
    FPipeCount := MAX_PIPES;

  FillChar(FPipeStates, SizeOf(FPipeStates), 0);
  for I := 0 to FPipeCount - 1 do
  begin
    FPipeStates[I].PipeIndex := I;
    FPipeStates[I].Product := FScenario.Layout.Pipes[I].Product;
  end;
end;

function TSimEngine.ResolveCommandUnitIndex(const ACmd: TSimCommand): Integer;
begin
  if FUnitManager.IsValidIndex(ACmd.TargetUnitIndex) and
     ((ACmd.TargetUnitID = '') or
      (FUnitManager.GetStatePtr(ACmd.TargetUnitIndex)^.UnitID = ACmd.TargetUnitID)) then
    Exit(ACmd.TargetUnitIndex);

  if ACmd.TargetUnitID <> '' then
    Result := FUnitManager.FindUnitIndex(ACmd.TargetUnitID)
  else
    Result := -1;
end;

procedure TSimEngine.InitializeNewGame(const AScenario: TScenarioPack;
  const ASettings: TAppSettings);
begin
  FStateLock.Acquire;
  try
    FScenario := AScenario;
    FSettings := ASettings;

    if FCommandQueue <> nil then
      FCommandQueue.Clear;
    if FSnapshotStore <> nil then
      FSnapshotStore.ResetAll;

    FUnitManager.InitializeFromSpecs(FScenario.Units);
    FThermoSolver.Reset;
    FEconomyHSE.Initialize(FScenario.Contracts);
    FEventManager.Initialize(
      FScenario.RandomEvents,
      FSettings.EnableRandomEvents,
      FSettings.EnableEventChaining,
      FSettings.Difficulty);

    InitPipesFromLayout;

    FTickCount := 0;
    FSimDay := 1;
    FSimSecondsOfDay := 28800; // Start shift at 08:00:00
    FTotalSimSeconds := FSimSecondsOfDay;
    FSimSecFrac := 0.0;
    FGraceRemainingSec := STARTUP_GRACE_SIM_SEC;
    FTimeScale := EnsureRange(FSettings.DefaultTimeScale, TIME_SCALE_PAUSED, FSettings.MaxTimeScale);
    FIsESDActive := False;

    if FTimeScale = TIME_SCALE_PAUSED then
      FGameState := gsPaused
    else
      FGameState := gsRunning;

    FGlobalAlarm := alNormal;
    FPrevGlobalAlarm := alNormal;
    FTotalProductionBPD := 0.0;
    FPowerLoadPct := 0.0;
    FTelemetryAccumSec := 0.0;
    FAutoSaveAccumSec := 0.0;
    FLastCavitationAudioMs := 0;
    FLastSetpointLogMs := 0;
    FLastSetpointLogUnit := -1;
    InterLockedExchange(FPendingAutoSave, 0);
    InterLockedExchange(LongInt(FPendingSoundMask), 0);

    EmitLog(lsInfo, 'Refinery shift initialized. All units online and nominal.');
  finally
    FStateLock.Release;
  end;

  BuildAndPublishSnapshot(True);
end;

procedure TSimEngine.LoadFromSnapshot(const AScenario: TScenarioPack;
  const ASettings: TAppSettings; const ASnapshot: TSimStateSnapshot);
var
  I, Cnt: Integer;
begin
  FStateLock.Acquire;
  try
    FScenario := AScenario;
    FSettings := ASettings;

    if FCommandQueue <> nil then
      FCommandQueue.Clear;
    if FSnapshotStore <> nil then
      FSnapshotStore.ClearTelemetry;

    FUnitManager.InitializeFromSpecs(FScenario.Units);
    FUnitManager.LoadFromSnapshot(ASnapshot);

    FThermoSolver.Reset;

    FEconomyHSE.Initialize(FScenario.Contracts);
    FEconomyHSE.LoadFromSnapshot(ASnapshot);

    FEventManager.Initialize(
      FScenario.RandomEvents,
      FSettings.EnableRandomEvents,
      FSettings.EnableEventChaining,
      FSettings.Difficulty);
    FEventManager.LoadFromSnapshot(ASnapshot);

    InitPipesFromLayout;
    if ASnapshot.PipeCount > 0 then
    begin
      Cnt := Min(FPipeCount, ASnapshot.PipeCount);
      for I := 0 to Cnt - 1 do
      begin
        FPipeStates[I] := ASnapshot.Pipes[I];
        FPipeStates[I].PipeIndex := I;
        FPipeStates[I].Product := FScenario.Layout.Pipes[I].Product;
      end;
    end;

    FTickCount := ASnapshot.TickCount;
    FSimDay := Max(1, ASnapshot.SimDay);
    FSimSecondsOfDay := EnsureRange(ASnapshot.SimSecondsOfDay, 0, SECONDS_PER_DAY - 1);
    FTotalSimSeconds := Int64(FSimDay - 1) * SECONDS_PER_DAY + FSimSecondsOfDay;
    FSimSecFrac := 0.0;
    FGraceRemainingSec := 0.0;
    FTimeScale := EnsureRange(ASnapshot.TimeScale, TIME_SCALE_PAUSED, FSettings.MaxTimeScale);
    FIsESDActive := ASnapshot.IsESDActive;
    FGlobalAlarm := ASnapshot.GlobalAlarm;
    FPrevGlobalAlarm := FGlobalAlarm;
    FTotalProductionBPD := ASnapshot.TotalProductionBPD;
    FPowerLoadPct := ASnapshot.PowerLoadPct;

    if FIsESDActive then
      FGameState := gsESD
    else if FTimeScale = TIME_SCALE_PAUSED then
      FGameState := gsPaused
    else
      FGameState := gsRunning;

    FTelemetryAccumSec := 0.0;
    FAutoSaveAccumSec := 0.0;
    FLastCavitationAudioMs := 0;
    FLastSetpointLogMs := 0;
    FLastSetpointLogUnit := -1;
    InterLockedExchange(FPendingAutoSave, 0);
    InterLockedExchange(LongInt(FPendingSoundMask), 0);
  finally
    FStateLock.Release;
  end;

  BuildAndPublishSnapshot(True);
end;

procedure TSimEngine.ExecuteCommand(const ACmd: TSimCommand);
var
  UnitIdx, NewScale: Integer;
  CostUSD: Double;
  Feedback, MitFeedback: string;
  IsGameEnded: Boolean;
  AduIdx: Integer;
begin
  IsGameEnded := FGameState in [gsWon, gsLostExplosion, gsLostHSE, gsLostBankrupt];

  case ACmd.CmdType of
    ctSetTimeScale:
      begin
        if IsGameEnded then
          Exit;
        NewScale := EnsureRange(ACmd.IntValue, TIME_SCALE_PAUSED, FSettings.MaxTimeScale);
        if NewScale <> FTimeScale then
        begin
          FTimeScale := NewScale;
          if FIsESDActive then
            FGameState := gsESD
          else if FTimeScale = TIME_SCALE_PAUSED then
            FGameState := gsPaused
          else
            FGameState := gsRunning;
        end;
      end;

    ctSetFurnaceTemp:
      begin
        if IsGameEnded then
          Exit;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.SetFurnaceTargetTemp(UnitIdx, ACmd.FloatValue, Feedback) then
        begin
          EmitSetpointLog(UnitIdx, Feedback);
          QueueSound(sidValveAdjust);
        end
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctSetValveOpening:
      begin
        if IsGameEnded then
          Exit;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.SetValveOpening(UnitIdx, ACmd.FloatValue, Feedback) then
        begin
          EmitSetpointLog(UnitIdx, Feedback);
          QueueSound(sidValveAdjust);
        end
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctToggleUnitPower:
      begin
        if IsGameEnded then
          Exit;
        if FIsESDActive and ACmd.BoolValue then
        begin
          EmitLog(lsAlert, 'Cannot start unit while Emergency Shutdown (ESD) is active.');
          Exit;
        end;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.ToggleUnitPower(UnitIdx, ACmd.BoolValue, Feedback) then
          EmitLog(lsInfo, Feedback)
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctToggleBackupPump:
      begin
        if IsGameEnded then
          Exit;
        if FIsESDActive and ACmd.BoolValue then
        begin
          EmitLog(lsAlert, 'Cannot engage backup pump during Emergency Shutdown (ESD).');
          Exit;
        end;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.ToggleBackupPump(UnitIdx, ACmd.BoolValue, Feedback) then
        begin
          EmitLog(lsInfo, Feedback);
          if ACmd.BoolValue and
             FEventManager.ResolveByBackupPump(UnitIdx, MitFeedback) then
            EmitLog(lsOk, MitFeedback);
        end
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctDispatchMaintenance:
      begin
        if IsGameEnded then
          Exit;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.StartMaintenance(UnitIdx, CostUSD, Feedback) then
        begin
          FEconomyHSE.DeductCash(CostUSD);
          EmitLog(lsInfo, Feedback);
          if FEventManager.ResolveByUnitMaintenance(UnitIdx, MitFeedback) then
            EmitLog(lsOk, MitFeedback);
        end
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctCalibrateSensor:
      begin
        if IsGameEnded then
          Exit;
        UnitIdx := ResolveCommandUnitIndex(ACmd);
        if FUnitManager.CalibrateSensor(UnitIdx, Feedback) then
        begin
          EmitLog(lsInfo, Feedback);
          if FEventManager.ResolveBySensorCalibration(UnitIdx, MitFeedback) then
            EmitLog(lsOk, MitFeedback);
        end
        else if Feedback <> '' then
          EmitLog(lsAlert, Feedback);
      end;

    ctTriggerESD:
      begin
        if IsGameEnded or FIsESDActive then
          Exit;
        FIsESDActive := True;
        FGameState := gsESD;
        // Drop to 1x speed so the operator can safely monitor depressurization
        FTimeScale := TIME_SCALE_1X;
        FUnitManager.ApplyESD;
        QueueSound(sidESD);
        EmitLog(lsCritical,
          'EMERGENCY SHUTDOWN (ESD) ACTIVATED! Feed & furnace tripped; flare blowdown active.');
      end;

    ctResetESD:
      begin
        if IsGameEnded or (not FIsESDActive) then
          Exit;

        // Require column pressure below warning level before allowing restart
        AduIdx := FUnitManager.Indices.ADUColumn;
        if FUnitManager.IsValidIndex(AduIdx) and
           (FUnitManager.GetStatePtr(AduIdx)^.CurrentPressureBar > ADU_WARNING_PRESSURE_BAR) then
        begin
          EmitLog(lsAlert, Format(
            'ESD Reset blocked: ADU-101 pressure (%.2f bar) must drop below %.1f bar.',
            [FUnitManager.GetStatePtr(AduIdx)^.CurrentPressureBar, ADU_WARNING_PRESSURE_BAR]));
          Exit;
        end;

        FIsESDActive := False;
        FGameState := gsRunning;
        if FTimeScale = TIME_SCALE_PAUSED then
          FTimeScale := TIME_SCALE_1X;
        FUnitManager.ResetESD;
        FEconomyHSE.ApplyESDPenalty;
        EmitLog(lsOk, Format(
          'ESD cleared. Refinery restart initiated (restart fee -$%.0n).',
          [ESD_RESTART_PENALTY_USD]));
      end;
  else
    ;
  end;
end;

procedure TSimEngine.ProcessCommands;
var
  CmdCount, I: Integer;
begin
  if FCommandQueue = nil then
    Exit;

  CmdCount := FCommandQueue.DrainTo(FCmdBatch);
  for I := 0 to CmdCount - 1 do
    ExecuteCommand(FCmdBatch[I]);
end;

procedure TSimEngine.CheckCavitationAudio;
var
  I: Integer;
  NowMs: QWord;
  AnyCavitating: Boolean;
begin
  AnyCavitating := False;
  for I := 0 to FUnitManager.UnitCount - 1 do
  begin
    if FUnitManager.GetStatePtr(I)^.IsCavitating then
    begin
      AnyCavitating := True;
      Break;
    end;
  end;

  if not AnyCavitating then
    Exit;

  NowMs := GetTickCount64;
  if (FLastCavitationAudioMs = 0) or
     (NowMs < FLastCavitationAudioMs) or
     ((NowMs - FLastCavitationAudioMs) >= CAVITATION_AUDIO_COOLDOWN_MS) then
  begin
    FLastCavitationAudioMs := NowMs;
    QueueSound(sidCavitation);
  end;
end;

procedure TSimEngine.BuildAndPublishSnapshot(ACaptureTelemetry: Boolean);
begin
  FStateLock.Acquire;
  try
    FWorkSnapshot.TickCount := FTickCount;
    FWorkSnapshot.SimDay := FSimDay;
    FWorkSnapshot.SimSecondsOfDay := FSimSecondsOfDay;
    FWorkSnapshot.TotalSimSeconds := FTotalSimSeconds;
    FWorkSnapshot.TimeScale := FTimeScale;
    FWorkSnapshot.GameState := FGameState;
    FWorkSnapshot.GlobalAlarm := FGlobalAlarm;
    FWorkSnapshot.IsESDActive := FIsESDActive;
    FWorkSnapshot.TotalProductionBPD := FTotalProductionBPD;
    FWorkSnapshot.PowerLoadPct := FPowerLoadPct;

    FUnitManager.WriteToSnapshot(FWorkSnapshot);
    FEconomyHSE.WriteToSnapshot(FWorkSnapshot);
    FEventManager.WriteToSnapshot(FWorkSnapshot);

    FWorkSnapshot.PipeCount := FPipeCount;
    if FPipeCount > 0 then
      Move(FPipeStates[0], FWorkSnapshot.Pipes[0], FPipeCount * SizeOf(TPipeFlowState));

    if FSnapshotStore <> nil then
    begin
      if ACaptureTelemetry then
        FSnapshotStore.CaptureTelemetryFromSnapshot(FWorkSnapshot);
      FSnapshotStore.PublishSnapshot(FWorkSnapshot);
    end;
  finally
    FStateLock.Release;
  end;
end;

procedure TSimEngine.StepTick;
var
  RealDeltaSec, SimDeltaSec, DemandKW, AvailKW, LoadPct: Double;
  DeltaSecInt, I: Integer;
  EventRes: TEventStepResult;
  ThermoRes: TThermoStepResult;
  EconRes: TEconomyStepResult;
  MaintMask: LongWord;
  CaptureTelemetry: Boolean;
begin
  // 1. Always process operator commands immediately (even while paused)
  ProcessCommands;

  CaptureTelemetry := False;

  // 2. Advance physics/economy only when simulation is actively running
  if (FGameState in [gsRunning, gsESD]) and (FTimeScale > TIME_SCALE_PAUSED) then
  begin
    Inc(FTickCount);
    RealDeltaSec := FSettings.FixedTimestepMs * 0.001;
    SimDeltaSec := SIM_SECONDS_PER_TICK_1X * FTimeScale *
      (FSettings.FixedTimestepMs / DEFAULT_FIXED_TIMESTEP_MS);

    // Drift-free simulation clock accumulation
    FSimSecFrac := FSimSecFrac + SimDeltaSec;
    DeltaSecInt := Trunc(FSimSecFrac);
    if DeltaSecInt > 0 then
    begin
      FSimSecFrac := FSimSecFrac - DeltaSecInt;
      Inc(FTotalSimSeconds, DeltaSecInt);
      Inc(FSimSecondsOfDay, DeltaSecInt);
      if FSimSecondsOfDay >= SECONDS_PER_DAY then
      begin
        Dec(FSimSecondsOfDay, SECONDS_PER_DAY);
        Inc(FSimDay);
        EmitLog(lsInfo, Format(
          'Shift Day %d started. Cash: $%.0n | HSE Score: %.0f%%',
          [FSimDay, FEconomyHSE.CashUSD, FEconomyHSE.HSEScore]));
      end;
    end;

    // 3. Step random events & cascading incidents (after new-shift grace period)
    if FGraceRemainingSec > 0.0 then
    begin
      FGraceRemainingSec := Max(0.0, FGraceRemainingSec - SimDeltaSec);
    end
    else
    begin
      FEventManager.StepEvents(FUnitManager, SimDeltaSec, FIsESDActive, EventRes);
      for I := 0 to EventRes.LogCount - 1 do
        EmitLog(EventRes.Logs[I].Severity, string(EventRes.Logs[I].MessageText));

      if EventRes.NewCriticalEvent then
      begin
        QueueSound(sidAlarmCritical);
        if FSettings.AutoPauseOnCritical and (not FIsESDActive) then
        begin
          FTimeScale := TIME_SCALE_PAUSED;
          FGameState := gsPaused;
          EmitLog(lsAlert, 'Simulation auto-paused due to critical incident.');
        end;
      end
      else if EventRes.NewEventTriggered then
        QueueSound(sidAlarmWarning);
    end;

    // 4. Compute electrical demand vs available grid/generator capacity
    FUnitManager.CalculatePowerMetrics(
      FEventManager.GlobalPowerCapPct, DemandKW, AvailKW, LoadPct);
    FPowerLoadPct := LoadPct;

    // 5. Solve refinery heat transfer, distillation, pressure, and mass balance
    FThermoSolver.StepProcess(
      FUnitManager, FScenario.Layout, SimDeltaSec,
      FIsESDActive, FPowerLoadPct, FPipeStates, ThermoRes);
    FTotalProductionBPD := ThermoRes.TotalProductionBPD;

    // 6. Step maintenance timers, fouling, and mechanical wear
    FUnitManager.StepMaintenanceAndWear(SimDeltaSec, MaintMask);
    if MaintMask <> 0 then
    begin
      for I := 0 to Min(31, FUnitManager.UnitCount - 1) do
      begin
        if (MaintMask and (LongWord(1) shl I)) <> 0 then
          EmitLog(lsOk, Format('Maintenance complete on %s (%s). Health restored to 100%%.',
            [string(FUnitManager.GetStatePtr(I)^.UnitID),
             string(FUnitManager.GetStatePtr(I)^.UnitName)]));
      end;
    end;

    // 7. Step finances, contracts, spot market dispatch, and HSE scoring
    FEconomyHSE.StepEconomyHSE(
      FUnitManager, ThermoRes, SimDeltaSec,
      FTotalSimSeconds, FIsESDActive, EconRes);
    for I := 0 to EconRes.LogCount - 1 do
      EmitLog(EconRes.Logs[I].Severity, string(EconRes.Logs[I].MessageText));

    // 8. Evaluate unit & global alarm thresholds and trigger audio alerts
    FGlobalAlarm := FUnitManager.EvaluateUnitAlarms(FIsESDActive);
    if (FGlobalAlarm > FPrevGlobalAlarm) and (not FIsESDActive) then
    begin
      if FGlobalAlarm = alCritical then
      begin
        QueueSound(sidAlarmCritical);
        if FSettings.AutoPauseOnCritical and (FGameState = gsRunning) then
        begin
          FTimeScale := TIME_SCALE_PAUSED;
          FGameState := gsPaused;
          EmitLog(lsAlert, 'Simulation auto-paused due to critical process alarm.');
        end;
      end
      else if FGlobalAlarm = alWarning then
        QueueSound(sidAlarmWarning);
    end;
    FPrevGlobalAlarm := FGlobalAlarm;
    CheckCavitationAudio;

    // 9. Check terminal failure and victory conditions
    if ThermoRes.IsOverpressureRupture then
    begin
      FGameState := gsLostExplosion;
      FTimeScale := TIME_SCALE_PAUSED;
      FGlobalAlarm := alCritical;
      QueueSound(sidAlarmCritical);
      EmitLog(lsCritical,
        'CATASTROPHIC FAILURE: ADU-101 overpressure vessel rupture! Refinery shut down.');
    end
    else if EconRes.IsBankrupt then
    begin
      FGameState := gsLostBankrupt;
      FTimeScale := TIME_SCALE_PAUSED;
      QueueSound(sidAlarmCritical);
      EmitLog(lsCritical,
        'INSOLVENCY: Refinery cash reserves fell below -$250,000 credit limit.');
    end
    else if EconRes.IsHSEFailed then
    begin
      FGameState := gsLostHSE;
      FTimeScale := TIME_SCALE_PAUSED;
      QueueSound(sidAlarmCritical);
      EmitLog(lsCritical,
        'REGULATORY SHUTDOWN: HSE compliance score dropped to 0%. License revoked.');
    end
    else if EconRes.AllContractsCompleted then
    begin
      FGameState := gsWon;
      FTimeScale := TIME_SCALE_PAUSED;
      EmitLog(lsOk,
        'CAMPAIGN COMPLETE: All refinery supply contracts fulfilled with distinction!');
    end;

    // 10. Check telemetry sampling (sim time) & periodic autosave (real time)
    FTelemetryAccumSec := FTelemetryAccumSec + SimDeltaSec;
    if FTelemetryAccumSec >= TELEMETRY_SAMPLE_INTERVAL_SEC then
    begin
      FTelemetryAccumSec := FTelemetryAccumSec - TELEMETRY_SAMPLE_INTERVAL_SEC;
      CaptureTelemetry := True;
    end;

    if FSettings.AutoSaveIntervalMin > 0 then
    begin
      FAutoSaveAccumSec := FAutoSaveAccumSec + RealDeltaSec;
      if FAutoSaveAccumSec >= (FSettings.AutoSaveIntervalMin * 60.0) then
      begin
        FAutoSaveAccumSec := 0.0;
        InterLockedExchange(FPendingAutoSave, 1);
      end;
    end;
  end;

  // 11. Publish latest snapshot atomically to UI/Render thread
  BuildAndPublishSnapshot(CaptureTelemetry);
end;

procedure TSimEngine.CopyCurrentSnapshot(out ADest: TSimStateSnapshot);
begin
  FStateLock.Acquire;
  try
    ADest := FWorkSnapshot;
  finally
    FStateLock.Release;
  end;
end;

function TSimEngine.ConsumePendingAutoSave: Boolean;
begin
  Result := InterLockedExchange(FPendingAutoSave, 0) <> 0;
end;

function TSimEngine.ConsumePendingSoundMask: LongWord;
begin
  Result := LongWord(InterLockedExchange(LongInt(FPendingSoundMask), 0));
end;

procedure TSimEngine.GetSessionKPI(out ADaysSurvived: Integer;
  out AFinalCash, AAvgHSE, AEfficiency: Double; out ARankTier: TShortCode);
begin
  FStateLock.Acquire;
  try
    ADaysSurvived := FSimDay;
    AFinalCash := FEconomyHSE.CashUSD;
    AAvgHSE := FEconomyHSE.GetAverageHSEScore;
    AEfficiency := FEconomyHSE.ComputeEfficiencyScore;
    ARankTier := FEconomyHSE.GetRankTier(FSimDay);
  finally
    FStateLock.Release;
  end;
end;

end.
