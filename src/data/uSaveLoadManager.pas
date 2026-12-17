unit uSaveLoadManager;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DB, SQLDB, Math,
  uConstants, uTypes, uStateSnapshot, uDatabaseManager, uScenarioLoader;

const
  SLOT_NAME_DEFAULT_MVP = 'DEFAULT_MVP';
  SLOT_NAME_QUICKSAVE   = 'QUICKSAVE';
  SLOT_NAME_AUTOSAVE    = 'AUTOSAVE';
  MAX_PERSISTED_LOGS    = 64;

type
  { Metadata summary for displaying available save slots in Load/Save dialogs }
  TSaveSlotInfo = record
    SlotID: Integer;
    SlotName: TShortName;
    SimDay: Integer;
    SimSeconds: Integer;
    CashUSD: Double;
    HSEScore: Double;
    Difficulty: TShortCode;
    UpdatedAt: TShortCode;
  end;

  TSaveSlotInfoArray = array of TSaveSlotInfo;

  { Handles transactional saving and loading of full refinery simulation state
    to and from SQLite3 via TDatabaseManager. Reuses prepared queries inside a
    single transaction to keep Win32 disk I/O latency minimal. }
  TSaveLoadManager = class
  private
    FDb: TDatabaseManager;
    FLastError: string;

    function ContractStatusToStr(AStatus: TContractStatus): string; inline;
    function StrToContractStatus(const S: string): TContractStatus; inline;
    procedure InitSnapshotFromScenario(const AScenario: TScenarioPack;
      out ASnapshot: TSimStateSnapshot);
    function QuerySlotIDLocked(const ASlotName: string): Integer;
  public
    constructor Create(ADbManager: TDatabaseManager);
    destructor Destroy; override;

    { Saves simulation state, unit states, active contract, and recent event logs
      atomically into the specified save slot name. }
    function SaveGame(const ASlotName: string;
      const ASnapshot: TSimStateSnapshot;
      const ADifficulty: TShortCode;
      AStore: TStateSnapshotStore = nil): Boolean;

    { Loads a saved game slot into ASnapshot, hydrating static specifications
      from AScenario and optionally restoring event logs into AStore. }
    function LoadGame(const ASlotName: string;
      const AScenario: TScenarioPack;
      out ASnapshot: TSimStateSnapshot;
      AStore: TStateSnapshotStore = nil): Boolean;

    { Convenience wrappers for standard slots. }
    function QuickSave(const ASnapshot: TSimStateSnapshot;
      const ADifficulty: TShortCode;
      AStore: TStateSnapshotStore = nil): Boolean;
    function QuickLoad(const AScenario: TScenarioPack;
      out ASnapshot: TSimStateSnapshot;
      AStore: TStateSnapshotStore = nil): Boolean;
    function LoadDefaultMVP(const AScenario: TScenarioPack;
      out ASnapshot: TSimStateSnapshot;
      AStore: TStateSnapshotStore = nil): Boolean;

    { Slot discovery utilities. }
    function ListSaveSlots: TSaveSlotInfoArray;
    function SlotExists(const ASlotName: string): Boolean;

    property LastError: string read FLastError;
  end;

implementation

{ TSaveLoadManager }

constructor TSaveLoadManager.Create(ADbManager: TDatabaseManager);
begin
  inherited Create;
  FDb := ADbManager;
  FLastError := '';
end;

destructor TSaveLoadManager.Destroy;
begin
  inherited Destroy;
end;

function TSaveLoadManager.ContractStatusToStr(AStatus: TContractStatus): string;
begin
  case AStatus of
    csActive:    Result := 'ACTIVE';
    csCompleted: Result := 'COMPLETED';
    csFailed:    Result := 'FAILED';
  end;
end;

function TSaveLoadManager.StrToContractStatus(const S: string): TContractStatus;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'COMPLETED' then Result := csCompleted
  else if U = 'FAILED' then Result := csFailed
  else Result := csActive;
end;

procedure TSaveLoadManager.InitSnapshotFromScenario(
  const AScenario: TScenarioPack; out ASnapshot: TSimStateSnapshot);
var
  I, UnitCnt, PipeCnt: Integer;
  Spec: TUnitSpec;
begin
  InitEmptySnapshot(ASnapshot);

  // Hydrate all units from static JSON specifications first
  UnitCnt := Length(AScenario.Units);
  if UnitCnt > MAX_UNITS then
    UnitCnt := MAX_UNITS;
  ASnapshot.UnitCount := UnitCnt;

  for I := 0 to UnitCnt - 1 do
  begin
    Spec := AScenario.Units[I];
    ASnapshot.Units[I] := Default(TUnitState);
    ASnapshot.Units[I].UnitID := Spec.UnitID;
    ASnapshot.Units[I].UnitName := Spec.UnitName;
    ASnapshot.Units[I].UnitType := Spec.UnitType;
    ASnapshot.Units[I].Product := Spec.Product;
    ASnapshot.Units[I].HealthPct := 100.0;
    ASnapshot.Units[I].CurrentTempC := Spec.NominalTempC;
    ASnapshot.Units[I].DisplayTempC := Spec.NominalTempC;
    ASnapshot.Units[I].TargetTempC := Spec.NominalTempC;
    ASnapshot.Units[I].CurrentPressureBar := Spec.NominalPressureBar;
    ASnapshot.Units[I].DisplayPressureBar := Spec.NominalPressureBar;
    ASnapshot.Units[I].TrayDiffBar := Spec.TrayDiffBar;
    ASnapshot.Units[I].LevelPct := Spec.InitialLevelPct;
    ASnapshot.Units[I].VolumeBBL := (Spec.InitialLevelPct * 0.01) * Spec.CapacityBBL;
    ASnapshot.Units[I].ValveOpeningPct := Spec.InitialOpeningPct;
    ASnapshot.Units[I].CurrentRPM := Spec.NominalRPM;
    ASnapshot.Units[I].FlareBurnTonHr := Spec.NominalBurnTonHr;
    ASnapshot.Units[I].ThermalEfficiency := Spec.ThermalEfficiency;
    ASnapshot.Units[I].APIGravity := Spec.APIGravity;
    ASnapshot.Units[I].SulfurWtPct := Spec.SulfurWtPct;
    ASnapshot.Units[I].QualityPct := 98.0;
    ASnapshot.Units[I].IsRunning := True;
    ASnapshot.Units[I].AlarmLevel := alNormal;
  end;

  // Initialize pipe flow states to match layout pipe count
  PipeCnt := AScenario.Layout.PipeCount;
  if PipeCnt > MAX_PIPES then
    PipeCnt := MAX_PIPES;
  ASnapshot.PipeCount := PipeCnt;

  for I := 0 to PipeCnt - 1 do
  begin
    ASnapshot.Pipes[I] := Default(TPipeFlowState);
    ASnapshot.Pipes[I].PipeIndex := I;
    ASnapshot.Pipes[I].Product := AScenario.Layout.Pipes[I].Product;
  end;
end;

function TSaveLoadManager.QuerySlotIDLocked(const ASlotName: string): Integer;
var
  Q: TSQLQuery;
begin
  Result := -1;
  Q := FDb.CreateQuery;
  try
    Q.SQL.Text := 'SELECT id FROM save_slots WHERE slot_name = :name LIMIT 1;';
    Q.ParamByName('name').AsString := ASlotName;
    Q.Open;
    if not Q.EOF then
      Result := Q.Fields[0].AsInteger;
  finally
    Q.Free;
  end;
end;

function TSaveLoadManager.SaveGame(const ASlotName: string;
  const ASnapshot: TSimStateSnapshot; const ADifficulty: TShortCode;
  AStore: TStateSnapshotStore): Boolean;
var
  SlotID, I, LogCount, StartIdx: Integer;
  Q: TSQLQuery;
  Logs: array[0..MAX_EVENT_LOGS - 1] of TEventLogEntry;
  CleanSlot: string;
begin
  Result := False;
  FLastError := '';

  CleanSlot := Trim(ASlotName);
  if CleanSlot = '' then
  begin
    FLastError := 'Save slot name cannot be empty.';
    Exit(False);
  end;

  if (FDb = nil) or (not FDb.IsConnected) then
  begin
    FLastError := 'Database is not connected.';
    Exit(False);
  end;

  // Copy recent logs before acquiring the database lock to avoid nested locks
  LogCount := 0;
  if AStore <> nil then
    LogCount := AStore.CopyAllLogs(Logs);

  FDb.AcquireLock;
  try
    Q := FDb.CreateQuery;
    try
      FDb.BeginTransaction;
      try
        SlotID := QuerySlotIDLocked(CleanSlot);

        // 1. Upsert save_slots master record
        if SlotID > 0 then
        begin
          Q.SQL.Text :=
            'UPDATE save_slots SET ' +
            '  sim_day = :day, sim_seconds = :sec, time_scale = :scale,' +
            '  cash_usd = :cash, profit_per_hr = :profit, hse_score = :hse,' +
            '  total_production_bpd = :prod, alarm_level = :alarm,' +
            '  is_esd_active = :esd, difficulty = :diff,' +
            '  updated_at = datetime(''now'') ' +
            'WHERE id = :id;';
          Q.ParamByName('id').AsInteger := SlotID;
        end
        else
        begin
          Q.SQL.Text :=
            'INSERT INTO save_slots (' +
            '  slot_name, sim_day, sim_seconds, time_scale,' +
            '  cash_usd, profit_per_hr, hse_score, total_production_bpd,' +
            '  alarm_level, is_esd_active, difficulty' +
            ') VALUES (' +
            '  :name, :day, :sec, :scale,' +
            '  :cash, :profit, :hse, :prod,' +
            '  :alarm, :esd, :diff' +
            ');';
          Q.ParamByName('name').AsString := CleanSlot;
        end;

        Q.ParamByName('day').AsInteger := ASnapshot.SimDay;
        Q.ParamByName('sec').AsInteger := ASnapshot.SimSecondsOfDay;
        Q.ParamByName('scale').AsInteger := ASnapshot.TimeScale;
        Q.ParamByName('cash').AsFloat := ASnapshot.CashUSD;
        Q.ParamByName('profit').AsFloat := ASnapshot.ProfitPerHr;
        Q.ParamByName('hse').AsFloat := ASnapshot.HSEScore;
        Q.ParamByName('prod').AsFloat := ASnapshot.TotalProductionBPD;
        Q.ParamByName('alarm').AsInteger := Ord(ASnapshot.GlobalAlarm);
        Q.ParamByName('esd').AsInteger := Ord(ASnapshot.IsESDActive);
        Q.ParamByName('diff').AsString := string(ADifficulty);
        Q.ExecSQL;

        if SlotID <= 0 then
        begin
          Q.SQL.Text := 'SELECT last_insert_rowid();';
          Q.Open;
          SlotID := Q.Fields[0].AsInteger;
          Q.Close;
        end;

        // 2. Replace unit_states in a single prepared statement loop
        Q.SQL.Text := 'DELETE FROM unit_states WHERE save_slot_id = :sid;';
        Q.ParamByName('sid').AsInteger := SlotID;
        Q.ExecSQL;

        Q.SQL.Text :=
          'INSERT INTO unit_states (' +
          '  save_slot_id, unit_id, health_pct, current_temp_c, target_temp_c,' +
          '  current_pressure, current_flow_bph, level_pct, valve_opening_pct,' +
          '  is_running, backup_engaged, is_maintenance' +
          ') VALUES (' +
          '  :sid, :uid, :hp, :ctemp, :ttemp,' +
          '  :press, :flow, :lvl, :valve,' +
          '  :run, :bkp, :maint' +
          ');';
        Q.Prepare;

        for I := 0 to ASnapshot.UnitCount - 1 do
        begin
          Q.ParamByName('sid').AsInteger := SlotID;
          Q.ParamByName('uid').AsString := string(ASnapshot.Units[I].UnitID);
          Q.ParamByName('hp').AsFloat := ASnapshot.Units[I].HealthPct;
          Q.ParamByName('ctemp').AsFloat := ASnapshot.Units[I].CurrentTempC;
          Q.ParamByName('ttemp').AsFloat := ASnapshot.Units[I].TargetTempC;
          Q.ParamByName('press').AsFloat := ASnapshot.Units[I].CurrentPressureBar;
          Q.ParamByName('flow').AsFloat := ASnapshot.Units[I].CurrentFlowBPH;
          Q.ParamByName('lvl').AsFloat := ASnapshot.Units[I].LevelPct;
          Q.ParamByName('valve').AsFloat := ASnapshot.Units[I].ValveOpeningPct;
          Q.ParamByName('run').AsInteger := Ord(ASnapshot.Units[I].IsRunning);
          Q.ParamByName('bkp').AsInteger := Ord(ASnapshot.Units[I].BackupEngaged);
          Q.ParamByName('maint').AsInteger := Ord(ASnapshot.Units[I].IsMaintenance);
          Q.ExecSQL;
        end;
        Q.UnPrepare;

        // 3. Replace active_contracts for this slot
        Q.SQL.Text := 'DELETE FROM active_contracts WHERE save_slot_id = :sid;';
        Q.ParamByName('sid').AsInteger := SlotID;
        Q.ExecSQL;

        if ASnapshot.HasActiveContract then
        begin
          Q.SQL.Text :=
            'INSERT INTO active_contracts (' +
            '  save_slot_id, contract_id, contract_code, product,' +
            '  source_tank_id, target_bbl, delivered_bbl, remaining_seconds, status' +
            ') VALUES (' +
            '  :sid, :cid, :code, :prod,' +
            '  :tank, :target, :deliv, :rem, :stat' +
            ');';
          Q.ParamByName('sid').AsInteger := SlotID;
          Q.ParamByName('cid').AsInteger := ASnapshot.ActiveContract.ContractID;
          Q.ParamByName('code').AsString := string(ASnapshot.ActiveContract.Code);
          Q.ParamByName('prod').AsString := ProductTypeToStr(ASnapshot.ActiveContract.Product);
          Q.ParamByName('tank').AsString := string(ASnapshot.ActiveContract.SourceTankID);
          Q.ParamByName('target').AsFloat := ASnapshot.ActiveContract.TargetBBL;
          Q.ParamByName('deliv').AsFloat := ASnapshot.ActiveContract.DeliveredBBL;
          Q.ParamByName('rem').AsInteger := ASnapshot.ActiveContract.RemainingSec;
          Q.ParamByName('stat').AsString := ContractStatusToStr(ASnapshot.ActiveContract.Status);
          Q.ExecSQL;
        end;

        // 4. Replace persisted event_logs (capped to most recent MAX_PERSISTED_LOGS)
        if AStore <> nil then
        begin
          Q.SQL.Text := 'DELETE FROM event_logs WHERE save_slot_id = :sid;';
          Q.ParamByName('sid').AsInteger := SlotID;
          Q.ExecSQL;

          if LogCount > 0 then
          begin
            StartIdx := 0;
            if LogCount > MAX_PERSISTED_LOGS then
              StartIdx := LogCount - MAX_PERSISTED_LOGS;

            Q.SQL.Text :=
              'INSERT INTO event_logs (save_slot_id, sim_time_str, severity, message) ' +
              'VALUES (:sid, :tm, :sev, :msg);';
            Q.Prepare;

            for I := StartIdx to LogCount - 1 do
            begin
              Q.ParamByName('sid').AsInteger := SlotID;
              Q.ParamByName('tm').AsString := string(Logs[I].SimTimeStr);
              Q.ParamByName('sev').AsString := LogSeverityToTag(Logs[I].Severity);
              Q.ParamByName('msg').AsString := string(Logs[I].MessageText);
              Q.ExecSQL;
            end;
            Q.UnPrepare;
          end;
        end;

        FDb.CommitTransaction;
        Result := True;
      except
        on E: Exception do
        begin
          FDb.RollbackTransaction;
          FLastError := 'SaveGame failed: ' + E.Message;
        end;
      end;
    finally
      Q.Free;
    end;
  finally
    FDb.ReleaseLock;
  end;
end;

function TSaveLoadManager.LoadGame(const ASlotName: string;
  const AScenario: TScenarioPack; out ASnapshot: TSimStateSnapshot;
  AStore: TStateSnapshotStore): Boolean;
var
  SlotID, UnitIdx, SpecIdx, AlarmInt, I: Integer;
  Q: TSQLQuery;
  UnitID: TShortID;
  RestoredLogs: array of TEventLogEntry;
  LogCnt: Integer;
begin
  Result := False;
  FLastError := '';
  InitSnapshotFromScenario(AScenario, ASnapshot);
  RestoredLogs := nil;
  LogCnt := 0;

  if (FDb = nil) or (not FDb.IsConnected) then
  begin
    FLastError := 'Database is not connected.';
    Exit(False);
  end;

  FDb.AcquireLock;
  try
    Q := FDb.CreateQuery;
    try
      // 1. Load save_slots header
      Q.SQL.Text :=
        'SELECT id, sim_day, sim_seconds, time_scale,' +
        '       cash_usd, profit_per_hr, hse_score, total_production_bpd,' +
        '       alarm_level, is_esd_active ' +
        'FROM save_slots ' +
        'WHERE slot_name = :name LIMIT 1;';
      Q.ParamByName('name').AsString := Trim(ASlotName);
      Q.Open;

      if Q.EOF then
      begin
        FLastError := 'Save slot not found: ' + ASlotName;
        Exit(False);
      end;

      SlotID := Q.FieldByName('id').AsInteger;
      ASnapshot.SimDay := Max(1, Q.FieldByName('sim_day').AsInteger);
      ASnapshot.SimSecondsOfDay :=
        EnsureRange(Q.FieldByName('sim_seconds').AsInteger, 0, SECONDS_PER_DAY - 1);
      ASnapshot.TotalSimSeconds :=
        Int64(ASnapshot.SimDay - 1) * SECONDS_PER_DAY + ASnapshot.SimSecondsOfDay;
      ASnapshot.TimeScale :=
        EnsureRange(Q.FieldByName('time_scale').AsInteger, TIME_SCALE_PAUSED, TIME_SCALE_4X);
      ASnapshot.CashUSD := Q.FieldByName('cash_usd').AsFloat;
      ASnapshot.ProfitPerHr := Q.FieldByName('profit_per_hr').AsFloat;
      ASnapshot.HSEScore := EnsureRange(Q.FieldByName('hse_score').AsFloat, 0.0, HSE_SCORE_MAX);
      ASnapshot.TotalProductionBPD := Q.FieldByName('total_production_bpd').AsFloat;

      AlarmInt := EnsureRange(
        Q.FieldByName('alarm_level').AsInteger,
        Ord(Low(TAlarmLevel)), Ord(High(TAlarmLevel)));
      ASnapshot.GlobalAlarm := TAlarmLevel(AlarmInt);
      ASnapshot.IsESDActive := Q.FieldByName('is_esd_active').AsInteger <> 0;

      if ASnapshot.IsESDActive then
        ASnapshot.GameState := gsESD
      else if ASnapshot.TimeScale = TIME_SCALE_PAUSED then
        ASnapshot.GameState := gsPaused
      else
        ASnapshot.GameState := gsRunning;

      Q.Close;

      // 2. Load unit_states and overlay onto hydrated scenario units
      Q.SQL.Text :=
        'SELECT unit_id, health_pct, current_temp_c, target_temp_c,' +
        '       current_pressure, current_flow_bph, level_pct, valve_opening_pct,' +
        '       is_running, backup_engaged, is_maintenance ' +
        'FROM unit_states ' +
        'WHERE save_slot_id = :sid;';
      Q.ParamByName('sid').AsInteger := SlotID;
      Q.Open;

      while not Q.EOF do
      begin
        UnitID := Copy(Q.FieldByName('unit_id').AsString, 1, High(TShortID));
        UnitIdx := FindUnitIndexInSnapshot(ASnapshot, UnitID);
        if UnitIdx >= 0 then
        begin
          ASnapshot.Units[UnitIdx].HealthPct :=
            EnsureRange(Q.FieldByName('health_pct').AsFloat, 0.0, 100.0);
          ASnapshot.Units[UnitIdx].CurrentTempC := Q.FieldByName('current_temp_c').AsFloat;
          ASnapshot.Units[UnitIdx].DisplayTempC := ASnapshot.Units[UnitIdx].CurrentTempC;
          ASnapshot.Units[UnitIdx].TargetTempC := Q.FieldByName('target_temp_c').AsFloat;
          ASnapshot.Units[UnitIdx].CurrentPressureBar := Q.FieldByName('current_pressure').AsFloat;
          ASnapshot.Units[UnitIdx].DisplayPressureBar := ASnapshot.Units[UnitIdx].CurrentPressureBar;
          ASnapshot.Units[UnitIdx].CurrentFlowBPH := Q.FieldByName('current_flow_bph').AsFloat;
          ASnapshot.Units[UnitIdx].LevelPct :=
            EnsureRange(Q.FieldByName('level_pct').AsFloat, 0.0, 100.0);
          ASnapshot.Units[UnitIdx].ValveOpeningPct :=
            EnsureRange(Q.FieldByName('valve_opening_pct').AsFloat, 0.0, 100.0);
          ASnapshot.Units[UnitIdx].IsRunning := Q.FieldByName('is_running').AsInteger <> 0;
          ASnapshot.Units[UnitIdx].BackupEngaged := Q.FieldByName('backup_engaged').AsInteger <> 0;
          ASnapshot.Units[UnitIdx].IsMaintenance := Q.FieldByName('is_maintenance').AsInteger <> 0;

          if ASnapshot.Units[UnitIdx].IsMaintenance then
            ASnapshot.Units[UnitIdx].MaintenanceRemSec := MAINTENANCE_DURATION_SEC div 2;

          // Synchronize derived storage volume and pump RPM with static spec
          SpecIdx := TScenarioLoader.FindUnitSpecIndex(AScenario.Units, UnitID);
          if SpecIdx >= 0 then
          begin
            if AScenario.Units[SpecIdx].CapacityBBL > 0.0 then
              ASnapshot.Units[UnitIdx].VolumeBBL :=
                (ASnapshot.Units[UnitIdx].LevelPct * 0.01) * AScenario.Units[SpecIdx].CapacityBBL;

            if ASnapshot.Units[UnitIdx].IsRunning then
              ASnapshot.Units[UnitIdx].CurrentRPM := AScenario.Units[SpecIdx].NominalRPM
            else
              ASnapshot.Units[UnitIdx].CurrentRPM := 0;
          end;
        end;
        Q.Next;
      end;
      Q.Close;

      // 3. Load active contract and enrich financial fields from contracts_mvp.json
      Q.SQL.Text :=
        'SELECT contract_id, contract_code, product, source_tank_id,' +
        '       target_bbl, delivered_bbl, remaining_seconds, status ' +
        'FROM active_contracts ' +
        'WHERE save_slot_id = :sid AND status = ''ACTIVE'' ' +
        'ORDER BY id ASC LIMIT 1;';
      Q.ParamByName('sid').AsInteger := SlotID;
      Q.Open;

      if not Q.EOF then
      begin
        ASnapshot.HasActiveContract := True;
        ASnapshot.ActiveContract := Default(TContractData);
        ASnapshot.ActiveContract.ContractID := Q.FieldByName('contract_id').AsInteger;
        ASnapshot.ActiveContract.Code :=
          Copy(Q.FieldByName('contract_code').AsString, 1, High(TShortCode));
        ASnapshot.ActiveContract.Product :=
          StrToProductType(Q.FieldByName('product').AsString);
        ASnapshot.ActiveContract.SourceTankID :=
          Copy(Q.FieldByName('source_tank_id').AsString, 1, High(TShortID));
        ASnapshot.ActiveContract.TargetBBL := Q.FieldByName('target_bbl').AsFloat;
        ASnapshot.ActiveContract.DeliveredBBL := Q.FieldByName('delivered_bbl').AsFloat;
        ASnapshot.ActiveContract.RemainingSec := Q.FieldByName('remaining_seconds').AsInteger;
        ASnapshot.ActiveContract.Status :=
          StrToContractStatus(Q.FieldByName('status').AsString);

        // Hydrate reward/penalty/quality metadata from static contract template
        for I := 0 to High(AScenario.Contracts) do
        begin
          if AScenario.Contracts[I].ContractID = ASnapshot.ActiveContract.ContractID then
          begin
            ASnapshot.ActiveContract.ClientName := AScenario.Contracts[I].ClientName;
            ASnapshot.ActiveContract.RewardUSD := AScenario.Contracts[I].RewardUSD;
            ASnapshot.ActiveContract.PenaltyUSD := AScenario.Contracts[I].PenaltyUSD;
            ASnapshot.ActiveContract.MinQualityPct := AScenario.Contracts[I].MinQualityPct;
            ASnapshot.ActiveContract.MinHSEScore := AScenario.Contracts[I].MinHSEScore;
            Break;
          end;
        end;
      end
      else
        ASnapshot.HasActiveContract := False;
      Q.Close;

      // 4. Read persisted event_logs into temporary buffer while holding DB lock
      if AStore <> nil then
      begin
        Q.SQL.Text :=
          'SELECT sim_time_str, severity, message ' +
          'FROM event_logs ' +
          'WHERE save_slot_id = :sid ' +
          'ORDER BY id ASC;';
        Q.ParamByName('sid').AsInteger := SlotID;
        Q.Open;

        SetLength(RestoredLogs, Q.RecordCount);
        LogCnt := 0;
        while not Q.EOF do
        begin
          if LogCnt >= Length(RestoredLogs) then
            SetLength(RestoredLogs, LogCnt + 16);
          RestoredLogs[LogCnt].SimTimeStr :=
            Copy(Q.FieldByName('sim_time_str').AsString, 1, High(TShortID));
          RestoredLogs[LogCnt].Severity :=
            StrToLogSeverity(Q.FieldByName('severity').AsString);
          RestoredLogs[LogCnt].MessageText :=
            Copy(Q.FieldByName('message').AsString, 1, High(TLogText));
          Inc(LogCnt);
          Q.Next;
        end;
        Q.Close;
      end;

      Result := True;
    except
      on E: Exception do
      begin
        FLastError := 'LoadGame failed: ' + E.Message;
        Result := False;
      end;
    end;
    Q.Free;
  finally
    FDb.ReleaseLock;
  end;

  // Populate AStore outside DB lock to preserve strict lock ordering
  if Result and (AStore <> nil) then
  begin
    AStore.ClearLogs;
    AStore.ClearTelemetry;
    for I := 0 to LogCnt - 1 do
      AStore.AppendLogEntry(
        RestoredLogs[I].SimTimeStr,
        RestoredLogs[I].Severity,
        string(RestoredLogs[I].MessageText));
    ASnapshot.LatestLogSeq := AStore.LatestLogSeq;
  end;
end;

function TSaveLoadManager.QuickSave(const ASnapshot: TSimStateSnapshot;
  const ADifficulty: TShortCode; AStore: TStateSnapshotStore): Boolean;
begin
  Result := SaveGame(SLOT_NAME_QUICKSAVE, ASnapshot, ADifficulty, AStore);
end;

function TSaveLoadManager.QuickLoad(const AScenario: TScenarioPack;
  out ASnapshot: TSimStateSnapshot; AStore: TStateSnapshotStore): Boolean;
begin
  Result := LoadGame(SLOT_NAME_QUICKSAVE, AScenario, ASnapshot, AStore);
end;

function TSaveLoadManager.LoadDefaultMVP(const AScenario: TScenarioPack;
  out ASnapshot: TSimStateSnapshot; AStore: TStateSnapshotStore): Boolean;
begin
  Result := LoadGame(SLOT_NAME_DEFAULT_MVP, AScenario, ASnapshot, AStore);
end;

function TSaveLoadManager.ListSaveSlots: TSaveSlotInfoArray;
var
  Q: TSQLQuery;
  Idx: Integer;
begin
  Result := nil;
  FLastError := '';

  if (FDb = nil) or (not FDb.IsConnected) then
    Exit;

  FDb.AcquireLock;
  try
    Q := FDb.CreateQuery;
    try
      Q.SQL.Text :=
        'SELECT id, slot_name, sim_day, sim_seconds,' +
        '       cash_usd, hse_score, difficulty, updated_at ' +
        'FROM save_slots ' +
        'ORDER BY updated_at DESC, id DESC;';
      Q.Open;

      SetLength(Result, Q.RecordCount);
      Idx := 0;
      while not Q.EOF do
      begin
        if Idx >= Length(Result) then
          SetLength(Result, Idx + 8);
        Result[Idx].SlotID := Q.FieldByName('id').AsInteger;
        Result[Idx].SlotName := Copy(Q.FieldByName('slot_name').AsString, 1, High(TShortName));
        Result[Idx].SimDay := Q.FieldByName('sim_day').AsInteger;
        Result[Idx].SimSeconds := Q.FieldByName('sim_seconds').AsInteger;
        Result[Idx].CashUSD := Q.FieldByName('cash_usd').AsFloat;
        Result[Idx].HSEScore := Q.FieldByName('hse_score').AsFloat;
        Result[Idx].Difficulty := Copy(Q.FieldByName('difficulty').AsString, 1, High(TShortCode));
        Result[Idx].UpdatedAt := Copy(Q.FieldByName('updated_at').AsString, 1, High(TShortCode));
        Inc(Idx);
        Q.Next;
      end;
      SetLength(Result, Idx);
    except
      on E: Exception do
      begin
        FLastError := 'ListSaveSlots failed: ' + E.Message;
        Result := nil;
      end;
    end;
    Q.Free;
  finally
    FDb.ReleaseLock;
  end;
end;

function TSaveLoadManager.SlotExists(const ASlotName: string): Boolean;
begin
  Result := (FDb <> nil) and (FDb.GetSaveSlotID(Trim(ASlotName)) > 0);
end;

end.

