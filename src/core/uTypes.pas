unit uTypes;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uConstants;

const
  MAX_PIPE_POINTS   = 6;
  MAX_EVENT_TARGETS = 4;
  MAX_EVENT_CHAINS  = 4;

type
  // Fixed-length string aliases for zero-allocation, thread-safe Win32 snapshot copies
  TShortID     = string[16];
  TShortCode   = string[32];
  TShortName   = string[64];
  TLogText     = string[160];

  // ===========================================================================
  // CORE ENUMERATIONS
  // ===========================================================================
  TUnitType = (
    utUnknown,
    utStorageTank,
    utHeatExchanger,
    utFurnace,
    utDistillationColumn,
    utCondenser,
    utFlareStack,
    utControlValve,
    utPump
  );

  TUnitRole = (
    urUnknown,
    urFeedstock,
    urPreheat,
    urHeating,
    urSeparation,
    urCooling,
    urSafetyRelief,
    urFlowControl,
    urTransfer,
    urRefluxTransfer,
    urProduct
  );

  TProductType = (
    ptNone,
    ptCrudeOil,
    ptLPG,
    ptNaphtha,
    ptAvtur,
    ptDiesel,
    ptResidue,
    ptFlareGas
  );

  TAlarmLevel = (
    alNormal,
    alWarning,
    alCritical,
    alESD
  );

  TOverlayMode = (
    omNormal,
    omThermal,
    omPressure
  );

  TLogSeverity = (
    lsInfo,
    lsOk,
    lsAlert,
    lsCritical
  );

  TGameState = (
    gsRunning,
    gsPaused,
    gsESD,
    gsWon,
    gsLostExplosion,
    gsLostHSE,
    gsLostBankrupt
  );

  TContractStatus = (
    csActive,
    csCompleted,
    csFailed
  );

  TEventMitigation = (
    emNone,
    emDispatchMaintenance,
    emEngageBackupPump,
    emAdjustFurnaceTemp,
    emReduceTempDecoke,
    emLoadShedding,
    emCalibrateSensor,
    emReduceFeedRate
  );

  TCommandType = (
    ctNone,
    ctSetTimeScale,
    ctSetFurnaceTemp,
    ctSetValveOpening,
    ctToggleUnitPower,
    ctToggleBackupPump,
    ctDispatchMaintenance,
    ctCalibrateSensor,
    ctTriggerESD,
    ctResetESD
  );

  TSoundId = (
    sidAmbient,
    sidAlarmWarning,
    sidAlarmCritical,
    sidESD,
    sidCavitation,
    sidValveAdjust,
    sidUIClick
  );

  TParticleKind = (
    pkFlame,
    pkSteam,
    pkSmoke,
    pkSpark
  );

  // ===========================================================================
  // GEOMETRY & P&ID LAYOUT TYPES
  // ===========================================================================
  TPointF2D = record
    X: Single;
    Y: Single;
  end;

  TRectF2D = record
    X: Single;
    Y: Single;
    W: Single;
    H: Single;
  end;

  TNodeLayout = record
    UnitID: TShortID;
    UnitIndex: Integer;
    Bounds: TRectF2D;
    LabelOffsetY: Single;
  end;

  TPipeLayout = record
    PipeID: TShortID;
    FromUnitID: TShortID;
    ToUnitID: TShortID;
    FromUnitIdx: Integer;
    ToUnitIdx: Integer;
    Product: TProductType;
    PointCount: Integer;
    Points: array[0..MAX_PIPE_POINTS - 1] of TPointF2D;
  end;

  TRefineryLayout = record
    VirtualWidth: Integer;
    VirtualHeight: Integer;
    GridSize: Integer;
    NodeCount: Integer;
    Nodes: array[0..MAX_UNITS - 1] of TNodeLayout;
    PipeCount: Integer;
    Pipes: array[0..MAX_PIPES - 1] of TPipeLayout;
  end;

  // ===========================================================================
  // STATIC UNIT SPECIFICATION (Loaded from units_spec.json)
  // ===========================================================================
  TUnitSpec = record
    UnitID: TShortID;
    UnitName: TShortName;
    UnitType: TUnitType;
    UnitRole: TUnitRole;
    Product: TProductType;
    CapacityBBL: Double;
    InitialLevelPct: Double;
    MinTargetTempC: Double;
    NominalTempC: Double;
    MaxTargetTempC: Double;
    MaxTempC: Double;
    CokingThresholdC: Double;
    NominalPressureBar: Double;
    WarningPressureBar: Double;
    DesignPressureBar: Double;
    TrayDiffBar: Double;
    MaxFlowBPH: Double;
    APIGravity: Double;
    SulfurWtPct: Double;
    ThermalEfficiency: Double;
    FoulingRatePerHr: Double;
    FuelCostPerHrBase: Double;
    CoolingCapacityMW: Double;
    HasBackupPump: Boolean;
    NominalBurnTonHr: Double;
    HSEWarningTonHr: Double;
    MaxBurnTonHr: Double;
    CO2Factor: Double;
    InitialOpeningPct: Double;
    NominalRPM: Integer;
    BasePricePerBBL: Double;
    PowerKW: Double;
    MaintenanceCostUSD: Double;
  end;

  // ===========================================================================
  // DYNAMIC UNIT STATE & SNAPSHOT (Zero-Refcount Thread-Safe Record)
  // ===========================================================================
  TUnitState = record
    UnitID: TShortID;
    UnitName: TShortName;
    UnitType: TUnitType;
    Product: TProductType;
    HealthPct: Double;
    CurrentTempC: Double;
    DisplayTempC: Double;       // Differs from CurrentTempC during Sensor Drift
    TargetTempC: Double;
    CurrentPressureBar: Double;
    DisplayPressureBar: Double; // Differs from CurrentPressureBar during Sensor Drift
    TrayDiffBar: Double;
    CurrentFlowBPH: Double;
    LevelPct: Double;
    VolumeBBL: Double;
    ValveOpeningPct: Double;
    CurrentRPM: Integer;
    FlareBurnTonHr: Double;
    ThermalEfficiency: Double;
    APIGravity: Double;
    SulfurWtPct: Double;
    QualityPct: Double;
    IsRunning: Boolean;
    BackupEngaged: Boolean;
    IsMaintenance: Boolean;
    MaintenanceRemSec: Integer;
    IsActuatorLocked: Boolean;
    IsSensorDrifting: Boolean;
    IsCavitating: Boolean;
    IsLeaking: Boolean;
    AlarmLevel: TAlarmLevel;
  end;

  TPipeFlowState = record
    PipeIndex: Integer;
    Product: TProductType;
    FlowBPH: Double;
    TempC: Double;
    PressureBar: Double;
    VelocityNorm: Single;       // Normalized 0.0..1.0 for flow animation speed
    IsLeaking: Boolean;
  end;

  // ===========================================================================
  // TELEMETRY, CONTRACTS, EVENTS & LOGS
  // ===========================================================================
  TTelemetrySample = record
    SimTimeSec: Int64;
    TempC: Single;
    PressureBar: Single;
    FlowBPH: Single;
  end;

  TContractData = record
    ContractID: Integer;
    Code: TShortCode;
    ClientName: TShortName;
    Product: TProductType;
    SourceTankID: TShortID;
    TargetBBL: Double;
    DeliveredBBL: Double;
    RemainingSec: Integer;
    RewardUSD: Double;
    PenaltyUSD: Double;
    MinQualityPct: Double;
    MinHSEScore: Double;
    Status: TContractStatus;
  end;

  TRandomEventEffects = record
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
    MaxPowerCapPct: Double;
    SensorTempOffsetC: Double;
    SensorPressureOffsetBar: Double;
    OutboundDispatchMult: Double;
  end;

  TRandomEventDef = record
    EventID: Integer;
    Code: TShortCode;
    Name: TShortName;
    Severity: TLogSeverity;
    TargetCount: Integer;
    TargetUnits: array[0..MAX_EVENT_TARGETS - 1] of TShortID;
    BaseProbPerHr: Double;
    HealthTriggerBelowPct: Double;
    DurationHoursMin: Double;
    DurationHoursMax: Double;
    ChainCount: Integer;
    CanChainTo: array[0..MAX_EVENT_CHAINS - 1] of TShortCode;
    LogMessage: TLogText;
    Effects: TRandomEventEffects;
    Mitigation: TEventMitigation;
  end;

  TActiveEvent = record
    Active: Boolean;
    EventDefIndex: Integer;
    EventCode: TShortCode;
    TargetUnitIndex: Integer;   // -1 for GLOBAL events
    TargetUnitID: TShortID;
    Severity: TLogSeverity;
    RemainingSec: Integer;
    ElapsedSec: Integer;
  end;

  TEventLogEntry = record
    SequenceID: LongWord;
    SimTimeStr: TShortID;       // Format 'HH:MM:SS'
    Severity: TLogSeverity;
    MessageText: TLogText;
  end;

  // ===========================================================================
  // THREAD-SAFE COMMAND & FULL SIMULATION SNAPSHOT
  // ===========================================================================
  TSimCommand = record
    CmdType: TCommandType;
    TargetUnitIndex: Integer;
    TargetUnitID: TShortID;
    FloatValue: Double;
    IntValue: Integer;
    BoolValue: Boolean;
  end;

  TSimStateSnapshot = record
    TickCount: Int64;
    SimDay: Integer;
    SimSecondsOfDay: Integer;   // 0..86399
    TotalSimSeconds: Int64;
    TimeScale: Integer;
    GameState: TGameState;
    GlobalAlarm: TAlarmLevel;
    IsESDActive: Boolean;
    CashUSD: Double;
    ProfitPerHr: Double;
    HSEScore: Double;
    TotalProductionBPD: Double;
    PowerCapPct: Double;
    PowerLoadPct: Double;
    ActiveContract: TContractData;
    HasActiveContract: Boolean;
    UnitCount: Integer;
    Units: array[0..MAX_UNITS - 1] of TUnitState;
    PipeCount: Integer;
    Pipes: array[0..MAX_PIPES - 1] of TPipeFlowState;
    ActiveEventCount: Integer;
    ActiveEvents: array[0..MAX_ACTIVE_EVENTS - 1] of TActiveEvent;
    LatestLogSeq: LongWord;
  end;

  // ===========================================================================
  // VISUAL PARTICLES & APPLICATION CONFIGURATION
  // ===========================================================================
  TParticle = record
    Active: Boolean;
    Kind: TParticleKind;
    X: Single;
    Y: Single;
    VX: Single;
    VY: Single;
    LifeSec: Single;
    MaxLifeSec: Single;
    Size: Single;
    Alpha: Byte;
  end;

  TAppSettings = record
    // Display
    WindowWidth: Integer;
    WindowHeight: Integer;
    StartMaximized: Boolean;
    TargetRenderFPS: Integer;
    TelemetryRefreshFPS: Integer;
    UIThrottleIntervalMs: Integer;
    EnableAntiAliasing: Boolean;
    DefaultOverlayMode: TOverlayMode;
    // Simulation
    FixedTimestepMs: Integer;
    DefaultTimeScale: Integer;
    MaxTimeScale: Integer;
    AutoPauseOnCritical: Boolean;
    EnableEventChaining: Boolean;
    // Audio
    AudioEnabled: Boolean;
    SampleRate: Integer;
    MasterVolume: Single;
    AmbientVolume: Single;
    SFXVolume: Single;
    AlarmVolume: Single;
    // Gameplay
    Difficulty: TShortCode;
    EnableRandomEvents: Boolean;
    TelemetryBufferSize: Integer;
    ESDConfirmHoldMs: Integer;
    AutoSaveIntervalMin: Integer;
    // Paths (resolved full paths at runtime)
    BaseDir: string;
    DatabaseFile: string;
    AudioDir: string;
    ConfigDir: string;
  end;

// =============================================================================
// FAST ENUM CONVERSION HELPERS
// =============================================================================
function StrToUnitType(const S: string): TUnitType;
function StrToUnitRole(const S: string): TUnitRole;
function StrToProductType(const S: string): TProductType;
function ProductTypeToStr(P: TProductType): string;
function StrToLogSeverity(const S: string): TLogSeverity;
function LogSeverityToTag(S: TLogSeverity): string;
function StrToEventMitigation(const S: string): TEventMitigation;
function FormatSimClock(SecondsOfDay: Integer): TShortID;

implementation

function StrToUnitType(const S: string): TUnitType;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'STORAGE_TANK' then Result := utStorageTank
  else if U = 'HEAT_EXCHANGER' then Result := utHeatExchanger
  else if U = 'FURNACE' then Result := utFurnace
  else if U = 'DISTILLATION_COLUMN' then Result := utDistillationColumn
  else if U = 'CONDENSER' then Result := utCondenser
  else if U = 'FLARE_STACK' then Result := utFlareStack
  else if U = 'CONTROL_VALVE' then Result := utControlValve
  else if U = 'PUMP' then Result := utPump
  else Result := utUnknown;
end;

function StrToUnitRole(const S: string): TUnitRole;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'FEEDSTOCK' then Result := urFeedstock
  else if U = 'PREHEAT' then Result := urPreheat
  else if U = 'HEATING' then Result := urHeating
  else if U = 'SEPARATION' then Result := urSeparation
  else if U = 'COOLING' then Result := urCooling
  else if U = 'SAFETY_RELIEF' then Result := urSafetyRelief
  else if U = 'FLOW_CONTROL' then Result := urFlowControl
  else if U = 'TRANSFER' then Result := urTransfer
  else if U = 'REFLUX_TRANSFER' then Result := urRefluxTransfer
  else if U = 'PRODUCT' then Result := urProduct
  else Result := urUnknown;
end;

function StrToProductType(const S: string): TProductType;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'CRUDE_OIL' then Result := ptCrudeOil
  else if U = 'LPG' then Result := ptLPG
  else if U = 'NAPHTHA' then Result := ptNaphtha
  else if U = 'AVTUR' then Result := ptAvtur
  else if U = 'DIESEL' then Result := ptDiesel
  else if U = 'RESIDUE' then Result := ptResidue
  else if U = 'FLARE_GAS' then Result := ptFlareGas
  else Result := ptNone;
end;

function ProductTypeToStr(P: TProductType): string;
begin
  case P of
    ptCrudeOil: Result := 'CRUDE_OIL';
    ptLPG:      Result := 'LPG';
    ptNaphtha:  Result := 'NAPHTHA';
    ptAvtur:    Result := 'AVTUR';
    ptDiesel:   Result := 'DIESEL';
    ptResidue:  Result := 'RESIDUE';
    ptFlareGas: Result := 'FLARE_GAS';
  else
    Result := 'NONE';
  end;
end;

function StrToLogSeverity(const S: string): TLogSeverity;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if (U = 'OK') then Result := lsOk
  else if (U = 'ALERT') or (U = 'WARNING') then Result := lsAlert
  else if (U = 'CRITICAL') then Result := lsCritical
  else Result := lsInfo;
end;

function LogSeverityToTag(S: TLogSeverity): string;
begin
  case S of
    lsInfo:     Result := 'INFO';
    lsOk:       Result := 'OK';
    lsAlert:    Result := 'ALERT';
    lsCritical: Result := 'CRITICAL';
  end;
end;

function StrToEventMitigation(const S: string): TEventMitigation;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'DISPATCH_MAINTENANCE' then Result := emDispatchMaintenance
  else if U = 'ENGAGE_BACKUP_PUMP' then Result := emEngageBackupPump
  else if U = 'ADJUST_FURNACE_TEMP' then Result := emAdjustFurnaceTemp
  else if U = 'REDUCE_TEMP_AND_DECOKE' then Result := emReduceTempDecoke
  else if U = 'LOAD_SHEDDING' then Result := emLoadShedding
  else if U = 'CALIBRATE_SENSOR' then Result := emCalibrateSensor
  else if U = 'REDUCE_FEED_RATE' then Result := emReduceFeedRate
  else Result := emNone;
end;

function FormatSimClock(SecondsOfDay: Integer): TShortID;
var
  Sec, H, M, S: Integer;
begin
  Sec := SecondsOfDay mod SECONDS_PER_DAY;
  if Sec < 0 then
    Inc(Sec, SECONDS_PER_DAY);
  H := Sec div 3600;
  M := (Sec mod 3600) div 60;
  S := Sec mod 60;
  Result := Format('%.2d:%.2d:%.2d', [H, M, S]);
end;

end.

