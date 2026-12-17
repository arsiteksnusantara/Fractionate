unit uScenarioLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, jsonparser, uConstants, uTypes;

type
  TUnitSpecArray       = array of TUnitSpec;
  TContractDataArray   = array of TContractData;
  TRandomEventDefArray = array of TRandomEventDef;

  { Aggregated static scenario data loaded once at startup from JSON configs }
  TScenarioPack = record
    Units: TUnitSpecArray;
    Layout: TRefineryLayout;
    Contracts: TContractDataArray;
    RandomEvents: TRandomEventDefArray;
  end;

  { Efficient JSON configuration loader using FPC fpjson/jsonparser.
    Parses unit specifications, P&ID layout, MVP contracts, and random events,
    then pre-links string unit IDs to integer array indices for O(1) runtime access. }
  TScenarioLoader = class
  private
    FLastError: string;
    function LoadJSONRootObject(const AFilePath: string): TJSONObject;
    function ParseEffects(AObj: TJSONObject): TRandomEventEffects;
  public
    constructor Create;

    { Loads all four scenario JSON files from AConfigDir and resolves indices. }
    function LoadAll(const AConfigDir: string; out APack: TScenarioPack): Boolean;

    function LoadUnitsSpec(const AFilePath: string;
      out AUnits: TUnitSpecArray): Boolean;
    function LoadRefineryLayout(const AFilePath: string;
      out ALayout: TRefineryLayout): Boolean;
    function LoadContracts(const AFilePath: string;
      out AContracts: TContractDataArray): Boolean;
    function LoadRandomEvents(const AFilePath: string;
      out AEvents: TRandomEventDefArray): Boolean;

    { Pre-resolves Node.UnitIndex and Pipe.FromUnitIdx/ToUnitIdx against AUnits. }
    class procedure LinkLayoutIndices(const AUnits: TUnitSpecArray;
      var ALayout: TRefineryLayout);

    { Fast lookup helpers for static scenario arrays. }
    class function FindUnitSpecIndex(const AUnits: TUnitSpecArray;
      const AUnitID: TShortID): Integer;
    class function FindEventDefIndex(const AEvents: TRandomEventDefArray;
      const ACode: TShortCode): Integer;

    property LastError: string read FLastError;
  end;

implementation

{ TScenarioLoader }

constructor TScenarioLoader.Create;
begin
  inherited Create;
  FLastError := '';
end;

function TScenarioLoader.LoadJSONRootObject(const AFilePath: string): TJSONObject;
var
  FS: TFileStream;
  Data: TJSONData;
begin
  Result := nil;
  if not FileExists(AFilePath) then
  begin
    FLastError := 'Configuration file not found: ' + AFilePath;
    Exit;
  end;

  FS := nil;
  Data := nil;
  try
    FS := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyWrite);
    Data := GetJSON(FS);
    if (Data = nil) or (Data.JSONType <> jtObject) then
    begin
      FreeAndNil(Data);
      FLastError := 'Invalid JSON root object in: ' + AFilePath;
      Exit;
    end;
    Result := TJSONObject(Data);
  except
    on E: Exception do
    begin
      FreeAndNil(Data);
      FLastError := 'Failed to parse JSON "' + ExtractFileName(AFilePath) + '": ' + E.Message;
      Result := nil;
    end;
  end;
  FS.Free;
end;

function TScenarioLoader.ParseEffects(AObj: TJSONObject): TRandomEventEffects;
begin
  // Initialize multipliers to neutral 1.0 and additive deltas to 0.0
  Result := Default(TRandomEventEffects);
  Result.ThermalEffMult := 1.0;
  Result.FuelCostMult := 1.0;
  Result.CoolingCapMult := 1.0;
  Result.FlareLoadMult := 1.0;
  Result.CorrosionRateMult := 1.0;
  Result.MaxPowerCapPct := 100.0;
  Result.OutboundDispatchMult := 1.0;

  if AObj = nil then
    Exit;

  Result.ThermalEffMult := AObj.Get('thermal_efficiency_mult', 1.0);
  Result.FuelCostMult := AObj.Get('fuel_cost_mult', 1.0);
  Result.HealthDrainPerHr := AObj.Get('health_drain_per_hr', 0.0);
  Result.LockActuator := AObj.Get('lock_actuator', False);
  Result.CoolingCapMult := AObj.Get('cooling_capacity_mult', 1.0);
  Result.PressureRiseBarPerHr := AObj.Get('pressure_rise_bar_per_hr', 0.0);
  Result.FlareLoadMult := AObj.Get('flare_load_mult', 1.0);
  Result.APIGravityDelta := AObj.Get('api_gravity_delta', 0.0);
  Result.SulfurWtPctDelta := AObj.Get('sulfur_wt_pct_delta', 0.0);
  Result.CorrosionRateMult := AObj.Get('corrosion_rate_mult', 1.0);
  Result.TempSpikeC := AObj.Get('temp_spike_c', 0.0);
  Result.PressureDropBar := AObj.Get('pressure_drop_bar', 0.0);
  Result.FlowOscillationPct := AObj.Get('flow_oscillation_pct', 0.0);
  Result.PressureLossBar := AObj.Get('pressure_loss_bar', 0.0);
  Result.HSEDrainPerHr := AObj.Get('hse_drain_per_hr', 0.0);
  Result.YieldLossPct := AObj.Get('yield_loss_pct', 0.0);
  Result.MaxPowerCapPct := AObj.Get('max_power_cap_pct', 100.0);
  Result.SensorTempOffsetC := AObj.Get('sensor_temp_offset_c', 0.0);
  Result.SensorPressureOffsetBar := AObj.Get('sensor_pressure_offset_bar', 0.0);
  Result.OutboundDispatchMult := AObj.Get('outbound_dispatch_mult', 1.0);
end;

function TScenarioLoader.LoadAll(const AConfigDir: string;
  out APack: TScenarioPack): Boolean;
var
  Dir: string;
begin
  APack := Default(TScenarioPack);
  FLastError := '';
  Dir := IncludeTrailingPathDelimiter(AConfigDir);

  if not LoadUnitsSpec(Dir + ExtractFileName(FILE_UNITS_SPEC), APack.Units) then
    Exit(False);

  if not LoadRefineryLayout(Dir + ExtractFileName(FILE_REFINERY_LAYOUT), APack.Layout) then
    Exit(False);

  if not LoadContracts(Dir + ExtractFileName(FILE_CONTRACTS_MVP), APack.Contracts) then
    Exit(False);

  if not LoadRandomEvents(Dir + ExtractFileName(FILE_RANDOM_EVENTS), APack.RandomEvents) then
    Exit(False);

  LinkLayoutIndices(APack.Units, APack.Layout);
  Result := True;
end;

function TScenarioLoader.LoadUnitsSpec(const AFilePath: string;
  out AUnits: TUnitSpecArray): Boolean;
var
  Root, ItemObj: TJSONObject;
  Arr: TJSONArray;
  I, OutIdx, Limit: Integer;
  Spec: TUnitSpec;
begin
  AUnits := nil;
  Root := LoadJSONRootObject(AFilePath);
  if Root = nil then
    Exit(False);

  try
    Arr := TJSONArray(Root.Find('units', jtArray));
    if Arr = nil then
    begin
      FLastError := 'Missing "units" array in ' + ExtractFileName(AFilePath);
      Exit(False);
    end;

    Limit := Arr.Count;
    if Limit > MAX_UNITS then
      Limit := MAX_UNITS;

    SetLength(AUnits, Limit);
    OutIdx := 0;

    for I := 0 to Limit - 1 do
    begin
      if Arr.Items[I].JSONType <> jtObject then
        Continue;
      ItemObj := TJSONObject(Arr.Items[I]);

      Spec := Default(TUnitSpec);
      Spec.UnitID := Copy(ItemObj.Get('id', ''), 1, High(TShortID));
      Spec.UnitName := Copy(ItemObj.Get('name', ''), 1, High(TShortName));
      Spec.UnitType := StrToUnitType(ItemObj.Get('type', ''));
      Spec.UnitRole := StrToUnitRole(ItemObj.Get('role', ''));
      Spec.Product := StrToProductType(ItemObj.Get('product', ''));

      Spec.CapacityBBL := ItemObj.Get('capacity_bbl', 0.0);
      Spec.InitialLevelPct := ItemObj.Get('initial_level_pct', 0.0);
      Spec.MinTargetTempC := ItemObj.Get('min_target_temp_c', AMBIENT_TEMP_C);
      Spec.NominalTempC := ItemObj.Get('nominal_temp_c', AMBIENT_TEMP_C);
      Spec.MaxTargetTempC := ItemObj.Get('max_target_temp_c', Spec.NominalTempC);
      Spec.MaxTempC := ItemObj.Get('max_temp_c', Spec.MaxTargetTempC + 50.0);
      Spec.CokingThresholdC := ItemObj.Get('coking_threshold_c', FURNACE_COKING_TEMP_C);

      Spec.NominalPressureBar := ItemObj.Get('nominal_pressure_bar', AMBIENT_PRESSURE_BAR);
      Spec.WarningPressureBar := ItemObj.Get('warning_pressure_bar', Spec.NominalPressureBar * 1.3);
      Spec.DesignPressureBar := ItemObj.Get('design_pressure_bar', AMBIENT_PRESSURE_BAR * 2.0);
      Spec.TrayDiffBar := ItemObj.Get('tray_diff_bar', 0.0);
      Spec.MaxFlowBPH := ItemObj.Get('max_flow_bph', 0.0);

      Spec.APIGravity := ItemObj.Get('api_gravity', 34.5);
      Spec.SulfurWtPct := ItemObj.Get('sulfur_wt_pct', 0.65);
      Spec.ThermalEfficiency := ItemObj.Get('thermal_efficiency', 1.0);
      Spec.FoulingRatePerHr := ItemObj.Get('fouling_rate_per_hr', 0.0);
      Spec.FuelCostPerHrBase := ItemObj.Get('fuel_cost_per_hr_base', 0.0);

      Spec.CoolingCapacityMW := ItemObj.Get('cooling_capacity_mw', 0.0);
      Spec.HasBackupPump := ItemObj.Get('has_backup_pump', False);
      Spec.NominalBurnTonHr := ItemObj.Get('nominal_burn_ton_hr', FLARE_NOMINAL_TON_HR);
      Spec.HSEWarningTonHr := ItemObj.Get('hse_warning_ton_hr', FLARE_HSE_WARNING_TON_HR);
      Spec.MaxBurnTonHr := ItemObj.Get('max_burn_ton_hr', FLARE_MAX_TON_HR);
      Spec.CO2Factor := ItemObj.Get('co2_factor', 2.75);

      Spec.InitialOpeningPct := ItemObj.Get('initial_opening_pct', 100.0);
      Spec.NominalRPM := ItemObj.Get('nominal_rpm', 0);
      Spec.BasePricePerBBL := ItemObj.Get('base_price_per_bbl', 0.0);
      Spec.PowerKW := ItemObj.Get('power_kw', 0.0);
      Spec.MaintenanceCostUSD := ItemObj.Get('maintenance_cost', 5000.0);

      AUnits[OutIdx] := Spec;
      Inc(OutIdx);
    end;

    SetLength(AUnits, OutIdx);
    Result := OutIdx > 0;
    if not Result then
      FLastError := 'No valid unit definitions found in ' + ExtractFileName(AFilePath);
  finally
    Root.Free;
  end;
end;

function TScenarioLoader.LoadRefineryLayout(const AFilePath: string;
  out ALayout: TRefineryLayout): Boolean;
var
  Root, CanvasObj, ItemObj: TJSONObject;
  NodesArr, PipesArr, PtsArr, PairArr: TJSONArray;
  I, J, PtLimit: Integer;
  NodeRec: TNodeLayout;
  PipeRec: TPipeLayout;
begin
  ALayout := Default(TRefineryLayout);
  ALayout.VirtualWidth := VIRTUAL_CANVAS_WIDTH;
  ALayout.VirtualHeight := VIRTUAL_CANVAS_HEIGHT;
  ALayout.GridSize := CANVAS_GRID_SIZE;

  Root := LoadJSONRootObject(AFilePath);
  if Root = nil then
    Exit(False);

  try
    CanvasObj := TJSONObject(Root.Find('canvas', jtObject));
    if CanvasObj <> nil then
    begin
      ALayout.VirtualWidth := CanvasObj.Get('virtual_width', VIRTUAL_CANVAS_WIDTH);
      ALayout.VirtualHeight := CanvasObj.Get('virtual_height', VIRTUAL_CANVAS_HEIGHT);
      ALayout.GridSize := CanvasObj.Get('grid_size', CANVAS_GRID_SIZE);
    end;

    // Parse P&ID visual nodes
    NodesArr := TJSONArray(Root.Find('nodes', jtArray));
    if NodesArr <> nil then
    begin
      for I := 0 to NodesArr.Count - 1 do
      begin
        if ALayout.NodeCount >= MAX_UNITS then
          Break;
        if NodesArr.Items[I].JSONType <> jtObject then
          Continue;

        ItemObj := TJSONObject(NodesArr.Items[I]);
        NodeRec := Default(TNodeLayout);
        NodeRec.UnitID := Copy(ItemObj.Get('id', ''), 1, High(TShortID));
        NodeRec.UnitIndex := -1;
        NodeRec.Bounds.X := ItemObj.Get('x', 0.0);
        NodeRec.Bounds.Y := ItemObj.Get('y', 0.0);
        NodeRec.Bounds.W := ItemObj.Get('w', 40.0);
        NodeRec.Bounds.H := ItemObj.Get('h', 40.0);
        NodeRec.LabelOffsetY := ItemObj.Get('label_offset_y', 12.0);

        ALayout.Nodes[ALayout.NodeCount] := NodeRec;
        Inc(ALayout.NodeCount);
      end;
    end;

    // Parse connecting process pipes and polyline vertices
    PipesArr := TJSONArray(Root.Find('pipes', jtArray));
    if PipesArr <> nil then
    begin
      for I := 0 to PipesArr.Count - 1 do
      begin
        if ALayout.PipeCount >= MAX_PIPES then
          Break;
        if PipesArr.Items[I].JSONType <> jtObject then
          Continue;

        ItemObj := TJSONObject(PipesArr.Items[I]);
        PipeRec := Default(TPipeLayout);
        PipeRec.PipeID := Copy(ItemObj.Get('id', ''), 1, High(TShortID));
        PipeRec.FromUnitID := Copy(ItemObj.Get('from_unit', ''), 1, High(TShortID));
        PipeRec.ToUnitID := Copy(ItemObj.Get('to_unit', ''), 1, High(TShortID));
        PipeRec.FromUnitIdx := -1;
        PipeRec.ToUnitIdx := -1;
        PipeRec.Product := StrToProductType(ItemObj.Get('product', ''));

        PtsArr := TJSONArray(ItemObj.Find('points', jtArray));
        if PtsArr <> nil then
        begin
          PtLimit := PtsArr.Count;
          if PtLimit > MAX_PIPE_POINTS then
            PtLimit := MAX_PIPE_POINTS;

          for J := 0 to PtLimit - 1 do
          begin
            if PtsArr.Items[J].JSONType <> jtArray then
              Continue;
            PairArr := TJSONArray(PtsArr.Items[J]);
            if PairArr.Count >= 2 then
            begin
              PipeRec.Points[PipeRec.PointCount].X := PairArr.Items[0].AsFloat;
              PipeRec.Points[PipeRec.PointCount].Y := PairArr.Items[1].AsFloat;
              Inc(PipeRec.PointCount);
            end;
          end;
        end;

        ALayout.Pipes[ALayout.PipeCount] := PipeRec;
        Inc(ALayout.PipeCount);
      end;
    end;

    Result := ALayout.NodeCount > 0;
    if not Result then
      FLastError := 'No layout nodes found in ' + ExtractFileName(AFilePath);
  finally
    Root.Free;
  end;
end;

function TScenarioLoader.LoadContracts(const AFilePath: string;
  out AContracts: TContractDataArray): Boolean;
var
  Root, ItemObj: TJSONObject;
  Arr: TJSONArray;
  I, OutIdx: Integer;
  C: TContractData;
begin
  AContracts := nil;
  Root := LoadJSONRootObject(AFilePath);
  if Root = nil then
    Exit(False);

  try
    Arr := TJSONArray(Root.Find('contracts', jtArray));
    if Arr = nil then
    begin
      FLastError := 'Missing "contracts" array in ' + ExtractFileName(AFilePath);
      Exit(False);
    end;

    SetLength(AContracts, Arr.Count);
    OutIdx := 0;

    for I := 0 to Arr.Count - 1 do
    begin
      if Arr.Items[I].JSONType <> jtObject then
        Continue;
      ItemObj := TJSONObject(Arr.Items[I]);

      C := Default(TContractData);
      C.ContractID := ItemObj.Get('id', 0);
      C.Code := Copy(ItemObj.Get('code', ''), 1, High(TShortCode));
      C.ClientName := Copy(ItemObj.Get('client', ''), 1, High(TShortName));
      C.Product := StrToProductType(ItemObj.Get('product', ''));
      C.SourceTankID := Copy(ItemObj.Get('source_tank_id', ''), 1, High(TShortID));
      C.TargetBBL := ItemObj.Get('target_bbl', 1000.0);
      C.DeliveredBBL := ItemObj.Get('initial_delivered_bbl', 0.0);
      C.RemainingSec := Round(ItemObj.Get('duration_hours', 24.0) * SECONDS_PER_HOUR);
      C.RewardUSD := ItemObj.Get('reward_usd', 100000.0);
      C.PenaltyUSD := ItemObj.Get('penalty_usd', 25000.0);
      C.MinQualityPct := ItemObj.Get('min_quality_pct', 95.0);
      C.MinHSEScore := ItemObj.Get('min_hse_score', 80.0);
      C.Status := csActive;

      AContracts[OutIdx] := C;
      Inc(OutIdx);
    end;

    SetLength(AContracts, OutIdx);
    Result := OutIdx > 0;
    if not Result then
      FLastError := 'No valid contracts found in ' + ExtractFileName(AFilePath);
  finally
    Root.Free;
  end;
end;

function TScenarioLoader.LoadRandomEvents(const AFilePath: string;
  out AEvents: TRandomEventDefArray): Boolean;
var
  Root, ItemObj, EffObj: TJSONObject;
  Arr, SubArr: TJSONArray;
  I, J, OutIdx: Integer;
  Evt: TRandomEventDef;
begin
  AEvents := nil;
  Root := LoadJSONRootObject(AFilePath);
  if Root = nil then
    Exit(False);

  try
    Arr := TJSONArray(Root.Find('events', jtArray));
    if Arr = nil then
    begin
      FLastError := 'Missing "events" array in ' + ExtractFileName(AFilePath);
      Exit(False);
    end;

    SetLength(AEvents, Arr.Count);
    OutIdx := 0;

    for I := 0 to Arr.Count - 1 do
    begin
      if Arr.Items[I].JSONType <> jtObject then
        Continue;
      ItemObj := TJSONObject(Arr.Items[I]);

      Evt := Default(TRandomEventDef);
      Evt.EventID := ItemObj.Get('id', 0);
      Evt.Code := Copy(ItemObj.Get('code', ''), 1, High(TShortCode));
      Evt.Name := Copy(ItemObj.Get('name', ''), 1, High(TShortName));
      Evt.Severity := StrToLogSeverity(ItemObj.Get('severity', 'WARNING'));
      Evt.BaseProbPerHr := ItemObj.Get('base_probability_per_hr', 0.01);
      Evt.HealthTriggerBelowPct := ItemObj.Get('health_trigger_below_pct', 100.0);
      Evt.DurationHoursMin := ItemObj.Get('duration_hours_min', 1.0);
      Evt.DurationHoursMax := ItemObj.Get('duration_hours_max', 4.0);
      Evt.LogMessage := Copy(ItemObj.Get('log_message', ''), 1, High(TLogText));
      Evt.Mitigation := StrToEventMitigation(ItemObj.Get('mitigation_action', ''));

      // Target unit IDs
      SubArr := TJSONArray(ItemObj.Find('target_units', jtArray));
      if SubArr <> nil then
      begin
        for J := 0 to SubArr.Count - 1 do
        begin
          if Evt.TargetCount >= MAX_EVENT_TARGETS then
            Break;
          Evt.TargetUnits[Evt.TargetCount] :=
            Copy(SubArr.Items[J].AsString, 1, High(TShortID));
          Inc(Evt.TargetCount);
        end;
      end;

      // Chained follow-up event codes
      SubArr := TJSONArray(ItemObj.Find('can_chain_to', jtArray));
      if SubArr <> nil then
      begin
        for J := 0 to SubArr.Count - 1 do
        begin
          if Evt.ChainCount >= MAX_EVENT_CHAINS then
            Break;
          Evt.CanChainTo[Evt.ChainCount] :=
            Copy(SubArr.Items[J].AsString, 1, High(TShortCode));
          Inc(Evt.ChainCount);
        end;
      end;

      EffObj := TJSONObject(ItemObj.Find('effects', jtObject));
      Evt.Effects := ParseEffects(EffObj);

      AEvents[OutIdx] := Evt;
      Inc(OutIdx);
    end;

    SetLength(AEvents, OutIdx);
    Result := OutIdx > 0;
    if not Result then
      FLastError := 'No valid random events found in ' + ExtractFileName(AFilePath);
  finally
    Root.Free;
  end;
end;

class procedure TScenarioLoader.LinkLayoutIndices(const AUnits: TUnitSpecArray;
  var ALayout: TRefineryLayout);
var
  I: Integer;
begin
  for I := 0 to ALayout.NodeCount - 1 do
    ALayout.Nodes[I].UnitIndex := FindUnitSpecIndex(AUnits, ALayout.Nodes[I].UnitID);

  for I := 0 to ALayout.PipeCount - 1 do
  begin
    ALayout.Pipes[I].FromUnitIdx := FindUnitSpecIndex(AUnits, ALayout.Pipes[I].FromUnitID);
    ALayout.Pipes[I].ToUnitIdx := FindUnitSpecIndex(AUnits, ALayout.Pipes[I].ToUnitID);
  end;
end;

class function TScenarioLoader.FindUnitSpecIndex(const AUnits: TUnitSpecArray;
  const AUnitID: TShortID): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AUnits) do
    if AUnits[I].UnitID = AUnitID then
      Exit(I);
  Result := -1;
end;

class function TScenarioLoader.FindEventDefIndex(
  const AEvents: TRandomEventDefArray; const ACode: TShortCode): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AEvents) do
    if AEvents[I].Code = ACode then
      Exit(I);
  Result := -1;
end;

end.

