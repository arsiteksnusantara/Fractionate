unit uEventManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, uConstants, uTypes, uScenarioLoader, uRefineryUnits;

const
  MAX_EVENT_STEP_LOGS     = 6;
  EVENT_MIN_COOLDOWN_SEC  = 1800.0; // Minimum 30 sim minutes between random triggers
  EVENT_CHAIN_RATE_PER_HR = 0.14;   // Hourly probability to escalate unmitigated events

type
  { Compact fixed-size log record emitted by TEventManager without heap allocs }
  TEventStepLog = record
    Severity: TLogSeverity;
    MessageText: TLogText;
  end;

  { Per-tick summary produced by TEventManager for uSimEngine }
  TEventStepResult = record
    NewEventTriggered: Boolean;
    NewCriticalEvent: Boolean;
    EventResolved: Boolean;
    GlobalPowerCapPct: Double;
    LogCount: Integer;
    Logs: array[0..MAX_EVENT_STEP_LOGS - 1] of TEventStepLog;
  end;

  { Manages probabilistic random plant incidents, cascading event chaining,
    operator mitigation resolution, and per-tick unit modifier application.
    Uses dense fixed-capacity arrays for zero-allocation Win32 tick loops. }
  TEventManager = class
  private
    FEventDefs: TRandomEventDefArray;
    FActiveEvents: array[0..MAX_ACTIVE_EVENTS - 1] of TActiveEvent;
    FActiveCount: Integer;
    FEnableRandomEvents: Boolean;
    FEnableChaining: Boolean;
    FDifficultyMult: Double;
    FCooldownSec: Double;
    FGlobalPowerCapPct: Double;

    procedure PushLog(var ARes: TEventStepResult; ASeverity: TLogSeverity;
      const AMsg: string); inline;
    procedure RemoveActiveAt(AIndex: Integer); inline;
    function IsEventActive(AEventDefIdx, ATargetUnitIdx: Integer): Boolean;
    function PickTargetUnit(const ADef: TRandomEventDef;
      AUnits: TRefineryUnitManager; ACheckHealth: Boolean;
      out AUnitIdx: Integer; out AUnitID: TShortID): Boolean;
    function SpawnEvent(AEventDefIdx, ATargetUnitIdx: Integer;
      const ATargetUnitID: TShortID; var ARes: TEventStepResult;
      AIsChained: Boolean): Boolean;
    function IsEventMitigatedPassively(const AEvt: TActiveEvent;
      const ADef: TRandomEventDef; AUnits: TRefineryUnitManager): Boolean;
    procedure ApplyAllActiveModifiers(AUnits: TRefineryUnitManager);
  public
    constructor Create;

    { Configures event definitions and gameplay difficulty scaling. }
    procedure Initialize(const AEvents: TRandomEventDefArray;
      AEnableRandomEvents, AEnableChaining: Boolean;
      const ADifficulty: TShortCode);

    procedure Reset;

    { Snapshot serialization (Simulation Thread only). }
    procedure LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);
    procedure WriteToSnapshot(var ASnapshot: TSimStateSnapshot);

    { Executes one deterministic event lifecycle step: updates timers, checks
      chaining/resolution, rolls for new incidents, and applies unit modifiers. }
    procedure StepEvents(AUnits: TRefineryUnitManager;
      ASimDeltaSec: Double; AIsESDActive: Boolean;
      out AResult: TEventStepResult);

    { Explicit mitigation callbacks invoked by uSimEngine on operator actions. }
    function ResolveByUnitMaintenance(AUnitIndex: Integer;
      out AFeedback: string): Boolean;
    function ResolveByBackupPump(AUnitIndex: Integer;
      out AFeedback: string): Boolean;
    function ResolveBySensorCalibration(AUnitIndex: Integer;
      out AFeedback: string): Boolean;

    { Forces a specific event by code (for scenario scripting or diagnostics). }
    function TriggerEventByCode(const ACode: TShortCode;
      AUnits: TRefineryUnitManager; out ARes: TEventStepResult): Boolean;

    function HasActiveCriticalEvent: Boolean;

    property ActiveCount: Integer read FActiveCount;
    property GlobalPowerCapPct: Double read FGlobalPowerCapPct;
    property EnableRandomEvents: Boolean read FEnableRandomEvents write FEnableRandomEvents;
    property EnableChaining: Boolean read FEnableChaining write FEnableChaining;
  end;

implementation

{ TEventManager }

constructor TEventManager.Create;
begin
  inherited Create;
  FEventDefs := nil;
  FActiveCount := 0;
  FEnableRandomEvents := True;
  FEnableChaining := True;
  FDifficultyMult := 1.0;
  FCooldownSec := EVENT_MIN_COOLDOWN_SEC;
  FGlobalPowerCapPct := 100.0;
  FillChar(FActiveEvents, SizeOf(FActiveEvents), 0);
end;

procedure TEventManager.Initialize(const AEvents: TRandomEventDefArray;
  AEnableRandomEvents, AEnableChaining: Boolean; const ADifficulty: TShortCode);
var
  I: Integer;
  DiffUp: string;
begin
  SetLength(FEventDefs, Length(AEvents));
  for I := 0 to High(AEvents) do
    FEventDefs[I] := AEvents[I];

  FEnableRandomEvents := AEnableRandomEvents;
  FEnableChaining := AEnableChaining;

  DiffUp := UpperCase(Trim(string(ADifficulty)));
  if DiffUp = 'EASY' then
    FDifficultyMult := 0.60
  else if DiffUp = 'HARD' then
    FDifficultyMult := 1.45
  else
    FDifficultyMult := 1.0;

  Reset;
end;

procedure TEventManager.Reset;
begin
  FActiveCount := 0;
  FCooldownSec := EVENT_MIN_COOLDOWN_SEC;
  FGlobalPowerCapPct := 100.0;
  FillChar(FActiveEvents, SizeOf(FActiveEvents), 0);
end;

procedure TEventManager.PushLog(var ARes: TEventStepResult;
  ASeverity: TLogSeverity; const AMsg: string);
begin
  if ARes.LogCount >= MAX_EVENT_STEP_LOGS then
    Exit;
  ARes.Logs[ARes.LogCount].Severity := ASeverity;
  ARes.Logs[ARes.LogCount].MessageText := Copy(AMsg, 1, High(TLogText));
  Inc(ARes.LogCount);
end;

procedure TEventManager.RemoveActiveAt(AIndex: Integer);
begin
  if (AIndex < 0) or (AIndex >= FActiveCount) then
    Exit;

  Dec(FActiveCount);
  if AIndex < FActiveCount then
    FActiveEvents[AIndex] := FActiveEvents[FActiveCount];
  FActiveEvents[FActiveCount] := Default(TActiveEvent);
end;

function TEventManager.IsEventActive(AEventDefIdx,
  ATargetUnitIdx: Integer): Boolean;
var
  I: Integer;
begin
  for I := 0 to FActiveCount - 1 do
  begin
    if (FActiveEvents[I].EventDefIndex = AEventDefIdx) and
       (FActiveEvents[I].TargetUnitIndex = ATargetUnitIdx) then
      Exit(True);
  end;
  Result := False;
end;

function TEventManager.PickTargetUnit(const ADef: TRandomEventDef;
  AUnits: TRefineryUnitManager; ACheckHealth: Boolean; out AUnitIdx: Integer;
  out AUnitID: TShortID): Boolean;
var
  CandidatesIdx: array[0..MAX_EVENT_TARGETS - 1] of Integer;
  CandidatesID: array[0..MAX_EVENT_TARGETS - 1] of TShortID;
  CandCount, I, UIdx, Chosen: Integer;
  TgtID: TShortID;
  St: PUnitState;
begin
  Result := False;
  AUnitIdx := -1;
  AUnitID := '';
  CandCount := 0;

  for I := 0 to ADef.TargetCount - 1 do
  begin
    TgtID := ADef.TargetUnits[I];
    if UpperCase(string(TgtID)) = 'GLOBAL' then
    begin
      CandidatesIdx[CandCount] := -1;
      CandidatesID[CandCount] := 'GLOBAL';
      Inc(CandCount);
      Continue;
    end;

    UIdx := AUnits.FindUnitIndex(TgtID);
    if not AUnits.IsValidIndex(UIdx) then
      Continue;

    St := AUnits.GetStatePtr(UIdx);
    // Do not trigger new equipment faults on units currently undergoing maintenance
    if St^.IsMaintenance then
      Continue;

    if ACheckHealth and (ADef.HealthTriggerBelowPct < 100.0) and
       (St^.HealthPct > ADef.HealthTriggerBelowPct) then
      Continue;

    CandidatesIdx[CandCount] := UIdx;
    CandidatesID[CandCount] := TgtID;
    Inc(CandCount);
  end;

  if CandCount = 0 then
    Exit(False);

  Chosen := Random(CandCount);
  AUnitIdx := CandidatesIdx[Chosen];
  AUnitID := CandidatesID[Chosen];
  Result := True;
end;

function TEventManager.SpawnEvent(AEventDefIdx, ATargetUnitIdx: Integer;
  const ATargetUnitID: TShortID; var ARes: TEventStepResult;
  AIsChained: Boolean): Boolean;
var
  Def: TRandomEventDef;
  DurHours: Double;
  Evt: TActiveEvent;
  Msg: string;
begin
  Result := False;
  if (AEventDefIdx < 0) or (AEventDefIdx > High(FEventDefs)) then
    Exit(False);
  if FActiveCount >= MAX_ACTIVE_EVENTS then
    Exit(False);
  if IsEventActive(AEventDefIdx, ATargetUnitIdx) then
    Exit(False);

  Def := FEventDefs[AEventDefIdx];
  DurHours := Def.DurationHoursMin +
    Random * Max(0.0, Def.DurationHoursMax - Def.DurationHoursMin);

  Evt := Default(TActiveEvent);
  Evt.Active := True;
  Evt.EventDefIndex := AEventDefIdx;
  Evt.EventCode := Def.Code;
  Evt.TargetUnitIndex := ATargetUnitIdx;
  Evt.TargetUnitID := ATargetUnitID;
  Evt.Severity := Def.Severity;
  Evt.RemainingSec := Max(600, Round(DurHours * SECONDS_PER_HOUR));
  Evt.ElapsedSec := 0;

  FActiveEvents[FActiveCount] := Evt;
  Inc(FActiveCount);

  ARes.NewEventTriggered := True;
  if Def.Severity = lsCritical then
    ARes.NewCriticalEvent := True;

  Msg := string(Def.LogMessage);
  if (ATargetUnitIdx >= 0) and (Pos(string(ATargetUnitID), Msg) = 0) then
    Msg := Format('%s (%s)', [Msg, string(ATargetUnitID)]);
  if AIsChained then
    Msg := '[CASCADE] ' + Msg;

  PushLog(ARes, Def.Severity, Msg);
  Result := True;
end;

function TEventManager.IsEventMitigatedPassively(const AEvt: TActiveEvent;
  const ADef: TRandomEventDef; AUnits: TRefineryUnitManager): Boolean;
var
  St: PUnitState;
  Sp: PUnitSpec;
begin
  Result := False;
  if not AUnits.IsValidIndex(AEvt.TargetUnitIndex) then
    Exit(False);

  St := AUnits.GetStatePtr(AEvt.TargetUnitIndex);
  Sp := AUnits.GetSpecPtr(AEvt.TargetUnitIndex);

  case ADef.Mitigation of
    emEngageBackupPump:
      Result := St^.BackupEngaged;
    emReduceTempDecoke:
      Result := (Sp^.UnitType = utFurnace) and
                (St^.TargetTempC <= Sp^.CokingThresholdC - 55.0);
    emCalibrateSensor:
      Result := not St^.IsSensorDrifting;
  else
    Result := False;
  end;
end;

procedure TEventManager.ApplyAllActiveModifiers(AUnits: TRefineryUnitManager);
var
  I, DefIdx: Integer;
  Eff: TRandomEventEffects;
begin
  AUnits.ResetAllModifiers;
  FGlobalPowerCapPct := 100.0;

  for I := 0 to FActiveCount - 1 do
  begin
    if not FActiveEvents[I].Active then
      Continue;
    DefIdx := FActiveEvents[I].EventDefIndex;
    if (DefIdx < 0) or (DefIdx > High(FEventDefs)) then
      Continue;

    Eff := FEventDefs[DefIdx].Effects;

    if FActiveEvents[I].TargetUnitIndex < 0 then
    begin
      // Global refinery constraint (e.g. external grid power dip)
      if Eff.MaxPowerCapPct < FGlobalPowerCapPct then
        FGlobalPowerCapPct := Eff.MaxPowerCapPct;
    end
    else
      AUnits.ApplyEventEffectsToUnit(
        FActiveEvents[I].TargetUnitIndex, Eff, FActiveEvents[I].EventCode);
  end;

  AUnits.SyncModifierFlagsToStates;
end;

procedure TEventManager.LoadFromSnapshot(const ASnapshot: TSimStateSnapshot);
var
  I, Cnt: Integer;
begin
  Reset;
  Cnt := ASnapshot.ActiveEventCount;
  if Cnt > MAX_ACTIVE_EVENTS then
    Cnt := MAX_ACTIVE_EVENTS;

  for I := 0 to Cnt - 1 do
  begin
    if not ASnapshot.ActiveEvents[I].Active then
      Continue;
    FActiveEvents[FActiveCount] := ASnapshot.ActiveEvents[I];
    // Re-link EventDefIndex safely against currently loaded random_events.json
    FActiveEvents[FActiveCount].EventDefIndex :=
      TScenarioLoader.FindEventDefIndex(FEventDefs, FActiveEvents[FActiveCount].EventCode);
    if FActiveEvents[FActiveCount].EventDefIndex >= 0 then
      Inc(FActiveCount);
  end;

  FGlobalPowerCapPct := EnsureRange(ASnapshot.PowerCapPct, 25.0, 100.0);
end;

procedure TEventManager.WriteToSnapshot(var ASnapshot: TSimStateSnapshot);
begin
  ASnapshot.ActiveEventCount := FActiveCount;
  ASnapshot.PowerCapPct := FGlobalPowerCapPct;
  if FActiveCount > 0 then
    Move(FActiveEvents[0], ASnapshot.ActiveEvents[0], FActiveCount * SizeOf(TActiveEvent));
end;

procedure TEventManager.StepEvents(AUnits: TRefineryUnitManager;
  ASimDeltaSec: Double; AIsESDActive: Boolean; out AResult: TEventStepResult);
var
  I, DefIdx, ChainDefIdx, TargetIdx, DeltaInt: Integer;
  DeltaHrs, StepProb, HealthFactor: Double;
  TargetID: TShortID;
  Def: TRandomEventDef;
  ChainCode: TShortCode;
  PassiveMit: Boolean;
begin
  AResult := Default(TEventStepResult);
  AResult.GlobalPowerCapPct := 100.0;

  if (AUnits = nil) or (ASimDeltaSec <= 0.0) then
    Exit;

  DeltaHrs := ASimDeltaSec / SECONDS_PER_HOUR;
  DeltaInt := Round(ASimDeltaSec);

  if FCooldownSec > 0.0 then
    FCooldownSec := Max(0.0, FCooldownSec - ASimDeltaSec);

  // ===========================================================================
  // 1. ADVANCE ACTIVE EVENT TIMERS, CHAINING & EXPIRATION
  // ===========================================================================
  I := FActiveCount - 1;
  while I >= 0 do
  begin
    DefIdx := FActiveEvents[I].EventDefIndex;
    if (DefIdx < 0) or (DefIdx > High(FEventDefs)) then
    begin
      RemoveActiveAt(I);
      Dec(I);
      Continue;
    end;

    Def := FEventDefs[DefIdx];
    PassiveMit := IsEventMitigatedPassively(FActiveEvents[I], Def, AUnits);

    Inc(FActiveEvents[I].ElapsedSec, DeltaInt);
    // Passive mitigation (e.g., lowered furnace temp for decoking) clears incident faster
    if PassiveMit then
      Dec(FActiveEvents[I].RemainingSec, DeltaInt * 3)
    else
      Dec(FActiveEvents[I].RemainingSec, DeltaInt);

    // Evaluate cascading event chaining for unmitigated long-running incidents
    if FEnableChaining and (not AIsESDActive) and (not PassiveMit) and
       (Def.ChainCount > 0) and (FActiveEvents[I].ElapsedSec >= 3600) and
       (FActiveCount < MAX_ACTIVE_EVENTS) then
    begin
      if Random < (EVENT_CHAIN_RATE_PER_HR * DeltaHrs * FDifficultyMult) then
      begin
        ChainCode := Def.CanChainTo[Random(Def.ChainCount)];
        ChainDefIdx := TScenarioLoader.FindEventDefIndex(FEventDefs, ChainCode);
        if (ChainDefIdx >= 0) and
           PickTargetUnit(FEventDefs[ChainDefIdx], AUnits, False, TargetIdx, TargetID) then
          SpawnEvent(ChainDefIdx, TargetIdx, TargetID, AResult, True);
      end;
    end;

    // Resolve expired incident
    if FActiveEvents[I].RemainingSec <= 0 then
    begin
      AResult.EventResolved := True;
      PushLog(AResult, lsOk, Format('%s on %s cleared.',
        [string(Def.Name), string(FActiveEvents[I].TargetUnitID)]));
      RemoveActiveAt(I);
    end;

    Dec(I);
  end;

  // ===========================================================================
  // 2. PROBABILISTIC RANDOM EVENT GENERATION
  // ===========================================================================
  if FEnableRandomEvents and (not AIsESDActive) and
     (FCooldownSec <= 0.0) and (FActiveCount < MAX_ACTIVE_EVENTS) and
     (Length(FEventDefs) > 0) then
  begin
    for DefIdx := 0 to High(FEventDefs) do
    begin
      Def := FEventDefs[DefIdx];
      if Def.BaseProbPerHr <= 0.0 then
        Continue;

      if not PickTargetUnit(Def, AUnits, True, TargetIdx, TargetID) then
        Continue;
      if IsEventActive(DefIdx, TargetIdx) then
        Continue;

      // Degraded unit health increases probability of mechanical/process incidents
      HealthFactor := 1.0;
      if AUnits.IsValidIndex(TargetIdx) then
        HealthFactor := 1.0 + Max(0.0, (85.0 - AUnits.GetStatePtr(TargetIdx)^.HealthPct) * 0.025);

      StepProb := Def.BaseProbPerHr * DeltaHrs * FDifficultyMult * HealthFactor;
      if Random < StepProb then
      begin
        if SpawnEvent(DefIdx, TargetIdx, TargetID, AResult, False) then
        begin
          // Space out random events so operators can diagnose and respond
          FCooldownSec := EVENT_MIN_COOLDOWN_SEC + Random(1800);
          Break;
        end;
      end;
    end;
  end;

  // ===========================================================================
  // 3. APPLY ACTIVE MODIFIERS TO REFINERY UNITS
  // ===========================================================================
  ApplyAllActiveModifiers(AUnits);
  AResult.GlobalPowerCapPct := FGlobalPowerCapPct;
end;

function TEventManager.ResolveByUnitMaintenance(AUnitIndex: Integer;
  out AFeedback: string): Boolean;
var
  I, ResolvedCount: Integer;
  UnitID: TShortID;
begin
  Result := False;
  AFeedback := '';
  ResolvedCount := 0;
  UnitID := '';

  I := FActiveCount - 1;
  while I >= 0 do
  begin
    if FActiveEvents[I].TargetUnitIndex = AUnitIndex then
    begin
      UnitID := FActiveEvents[I].TargetUnitID;
      RemoveActiveAt(I);
      Inc(ResolvedCount);
    end;
    Dec(I);
  end;

  if ResolvedCount > 0 then
  begin
    AFeedback := Format('Maintenance cleared %d active fault(s) on %s.',
      [ResolvedCount, string(UnitID)]);
    Result := True;
  end;
end;

function TEventManager.ResolveByBackupPump(AUnitIndex: Integer;
  out AFeedback: string): Boolean;
var
  I, DefIdx: Integer;
  UnitID: TShortID;
begin
  Result := False;
  AFeedback := '';
  UnitID := '';

  I := FActiveCount - 1;
  while I >= 0 do
  begin
    DefIdx := FActiveEvents[I].EventDefIndex;
    if (FActiveEvents[I].TargetUnitIndex = AUnitIndex) and
       (DefIdx >= 0) and (DefIdx <= High(FEventDefs)) and
       (FEventDefs[DefIdx].Mitigation = emEngageBackupPump) then
    begin
      UnitID := FActiveEvents[I].TargetUnitID;
      RemoveActiveAt(I);
      Result := True;
    end;
    Dec(I);
  end;

  if Result then
    AFeedback := Format('Backup pump stabilized fault condition on %s.', [string(UnitID)]);
end;

function TEventManager.ResolveBySensorCalibration(AUnitIndex: Integer;
  out AFeedback: string): Boolean;
var
  I, DefIdx: Integer;
  UnitID: TShortID;
begin
  Result := False;
  AFeedback := '';
  UnitID := '';

  I := FActiveCount - 1;
  while I >= 0 do
  begin
    DefIdx := FActiveEvents[I].EventDefIndex;
    if (FActiveEvents[I].TargetUnitIndex = AUnitIndex) and
       (DefIdx >= 0) and (DefIdx <= High(FEventDefs)) and
       (FEventDefs[DefIdx].Mitigation = emCalibrateSensor) then
    begin
      UnitID := FActiveEvents[I].TargetUnitID;
      RemoveActiveAt(I);
      Result := True;
    end;
    Dec(I);
  end;

  if Result then
    AFeedback := Format('Sensor drift fault resolved on %s.', [string(UnitID)]);
end;

function TEventManager.TriggerEventByCode(const ACode: TShortCode;
  AUnits: TRefineryUnitManager; out ARes: TEventStepResult): Boolean;
var
  DefIdx, TargetIdx: Integer;
  TargetID: TShortID;
begin
  ARes := Default(TEventStepResult);
  ARes.GlobalPowerCapPct := FGlobalPowerCapPct;
  Result := False;

  if AUnits = nil then
    Exit(False);

  DefIdx := TScenarioLoader.FindEventDefIndex(FEventDefs, ACode);
  if DefIdx < 0 then
    Exit(False);

  if not PickTargetUnit(FEventDefs[DefIdx], AUnits, False, TargetIdx, TargetID) then
    Exit(False);

  Result := SpawnEvent(DefIdx, TargetIdx, TargetID, ARes, False);
  if Result then
  begin
    ApplyAllActiveModifiers(AUnits);
    ARes.GlobalPowerCapPct := FGlobalPowerCapPct;
  end;
end;

function TEventManager.HasActiveCriticalEvent: Boolean;
var
  I: Integer;
begin
  for I := 0 to FActiveCount - 1 do
    if FActiveEvents[I].Active and (FActiveEvents[I].Severity = lsCritical) then
      Exit(True);
  Result := False;
end;

end.

