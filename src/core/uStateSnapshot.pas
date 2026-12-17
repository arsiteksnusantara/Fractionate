unit uStateSnapshot;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, SyncObjs, uConstants, uTypes, uRingBuffer;

type
  { Thread-safe shared state exchange hub between Simulation Thread (producer)
    and UI/Rendering Thread (consumer). Uses separate fine-grained Win32
    TCriticalSections for snapshot, telemetry, and event logs to minimize
    lock contention and prevent UI stalls. }
  TStateSnapshotStore = class
  private
    // Main simulation state snapshot (POD record)
    FSnapshotLock: TCriticalSection;
    FSnapshot: TSimStateSnapshot;
    FSnapshotVersion: LongWord;
    FHasSnapshot: Boolean;

    // Per-unit real-time telemetry circular buffers (for TAChart)
    FTelemetryLock: TCriticalSection;
    FTelemetryCapacity: Integer;
    FTelemetryBuffers: array[0..MAX_UNITS - 1] of TTelemetryRingBuffer;

    // Global event log circular buffer (for Event Log console)
    FLogLock: TCriticalSection;
    FLogBuffer: TEventLogRingBuffer;
    FLogSeqCounter: LongWord;

    function GetSnapshotVersion: LongWord;
    function GetLatestLogSeq: LongWord;
  public
    constructor Create(ATelemetryCapacity: Integer = DEFAULT_TELEMETRY_SAMPLES;
      ALogCapacity: Integer = MAX_EVENT_LOGS);
    destructor Destroy; override;

    { Resets snapshot, telemetry buffers, and event log history. }
    procedure ResetAll;

    // =========================================================================
    // SIMULATION SNAPSHOT EXCHANGE (Sim Thread -> UI / Render Thread)
    // =========================================================================

    { Publishes the latest simulation state snapshot atomically. }
    procedure PublishSnapshot(const ASnapshot: TSimStateSnapshot);

    { Copies the latest published snapshot into ADest. Returns False if no
      snapshot has been published yet. }
    function ReadSnapshot(out ADest: TSimStateSnapshot): Boolean;

    { Copies snapshot only when a newer version is available than ALastVersion.
      Updates ALastVersion on success and returns True. }
    function TryReadSnapshotIfChanged(var ALastVersion: LongWord;
      out ADest: TSimStateSnapshot): Boolean;

    // =========================================================================
    // REAL-TIME TELEMETRY RING BUFFERS (Per-Unit)
    // =========================================================================

    { Appends a single telemetry sample for a specific unit index. }
    procedure PushUnitTelemetry(AUnitIndex: Integer;
      const ASample: TTelemetrySample);

    { Captures and pushes telemetry samples for all active units in ASnapshot
      within a single lock acquisition. }
    procedure CaptureTelemetryFromSnapshot(const ASnapshot: TSimStateSnapshot);

    { Copies chronological telemetry samples for a unit into ADest.
      Returns the number of samples copied. }
    function CopyUnitTelemetry(AUnitIndex: Integer;
      var ADest: array of TTelemetrySample): Integer;

    procedure ClearTelemetry;

    // =========================================================================
    // EVENT LOG & ALARM CONSOLE RING BUFFER
    // =========================================================================

    { Appends a formatted event log entry and returns its monotonic SequenceID. }
    function AppendLog(ASimSecondsOfDay: Integer; ASeverity: TLogSeverity;
      const AMessage: string): LongWord;

    { Appends a pre-formatted event log entry (used when loading from SQLite). }
    function AppendLogEntry(const ASimTimeStr: TShortID;
      ASeverity: TLogSeverity; const AMessage: string): LongWord;

    { Copies all stored log entries in chronological order into ADest. }
    function CopyAllLogs(var ADest: array of TEventLogEntry): Integer;

    { Copies only log entries newer than ALastSeqID into ADest and updates
      ALastSeqID to the highest sequence ID copied. }
    function CopyLogsSince(var ALastSeqID: LongWord;
      var ADest: array of TEventLogEntry): Integer;

    procedure ClearLogs;

    property SnapshotVersion: LongWord read GetSnapshotVersion;
    property LatestLogSeq: LongWord read GetLatestLogSeq;
    property TelemetryCapacity: Integer read FTelemetryCapacity;
  end;

// =============================================================================
// SNAPSHOT UTILITY HELPERS
// =============================================================================
procedure InitEmptySnapshot(out ASnapshot: TSimStateSnapshot);
function FindUnitIndexInSnapshot(const ASnapshot: TSimStateSnapshot;
  const AUnitID: TShortID): Integer;

implementation

procedure InitEmptySnapshot(out ASnapshot: TSimStateSnapshot);
begin
  ASnapshot := Default(TSimStateSnapshot);
  ASnapshot.SimDay := 1;
  ASnapshot.TimeScale := TIME_SCALE_1X;
  ASnapshot.GameState := gsPaused;
  ASnapshot.GlobalAlarm := alNormal;
  ASnapshot.CashUSD := INITIAL_CASH_USD;
  ASnapshot.HSEScore := HSE_SCORE_MAX;
  ASnapshot.PowerCapPct := 100.0;
end;

function FindUnitIndexInSnapshot(const ASnapshot: TSimStateSnapshot;
  const AUnitID: TShortID): Integer;
var
  I: Integer;
begin
  for I := 0 to ASnapshot.UnitCount - 1 do
    if ASnapshot.Units[I].UnitID = AUnitID then
      Exit(I);
  Result := -1;
end;

{ TStateSnapshotStore }

constructor TStateSnapshotStore.Create(ATelemetryCapacity: Integer;
  ALogCapacity: Integer);
var
  I: Integer;
begin
  inherited Create;

  if ATelemetryCapacity < 16 then
    ATelemetryCapacity := DEFAULT_TELEMETRY_SAMPLES;
  if ALogCapacity < 16 then
    ALogCapacity := MAX_EVENT_LOGS;

  FTelemetryCapacity := ATelemetryCapacity;

  FSnapshotLock := TCriticalSection.Create;
  FTelemetryLock := TCriticalSection.Create;
  FLogLock := TCriticalSection.Create;

  InitEmptySnapshot(FSnapshot);
  FSnapshotVersion := 0;
  FHasSnapshot := False;

  for I := 0 to MAX_UNITS - 1 do
    FTelemetryBuffers[I] := TTelemetryRingBuffer.Create(FTelemetryCapacity);

  FLogBuffer := TEventLogRingBuffer.Create(ALogCapacity);
  FLogSeqCounter := 0;
end;

destructor TStateSnapshotStore.Destroy;
var
  I: Integer;
begin
  FLogLock.Acquire;
  try
    FreeAndNil(FLogBuffer);
  finally
    FLogLock.Release;
  end;

  FTelemetryLock.Acquire;
  try
    for I := 0 to MAX_UNITS - 1 do
      FreeAndNil(FTelemetryBuffers[I]);
  finally
    FTelemetryLock.Release;
  end;

  FreeAndNil(FLogLock);
  FreeAndNil(FTelemetryLock);
  FreeAndNil(FSnapshotLock);
  inherited Destroy;
end;

function TStateSnapshotStore.GetSnapshotVersion: LongWord;
begin
  FSnapshotLock.Acquire;
  try
    Result := FSnapshotVersion;
  finally
    FSnapshotLock.Release;
  end;
end;

function TStateSnapshotStore.GetLatestLogSeq: LongWord;
begin
  FLogLock.Acquire;
  try
    Result := FLogSeqCounter;
  finally
    FLogLock.Release;
  end;
end;

procedure TStateSnapshotStore.ResetAll;
begin
  FSnapshotLock.Acquire;
  try
    InitEmptySnapshot(FSnapshot);
    Inc(FSnapshotVersion);
    FHasSnapshot := False;
  finally
    FSnapshotLock.Release;
  end;

  ClearTelemetry;
  ClearLogs;
end;

procedure TStateSnapshotStore.PublishSnapshot(const ASnapshot: TSimStateSnapshot);
begin
  FSnapshotLock.Acquire;
  try
    FSnapshot := ASnapshot;
    FSnapshot.LatestLogSeq := FLogSeqCounter;
    Inc(FSnapshotVersion);
    FHasSnapshot := True;
  finally
    FSnapshotLock.Release;
  end;
end;

function TStateSnapshotStore.ReadSnapshot(out ADest: TSimStateSnapshot): Boolean;
begin
  FSnapshotLock.Acquire;
  try
    if not FHasSnapshot then
    begin
      InitEmptySnapshot(ADest);
      Exit(False);
    end;
    ADest := FSnapshot;
    Result := True;
  finally
    FSnapshotLock.Release;
  end;
end;

function TStateSnapshotStore.TryReadSnapshotIfChanged(
  var ALastVersion: LongWord; out ADest: TSimStateSnapshot): Boolean;
begin
  FSnapshotLock.Acquire;
  try
    if (not FHasSnapshot) or (FSnapshotVersion = ALastVersion) then
      Exit(False);

    ADest := FSnapshot;
    ALastVersion := FSnapshotVersion;
    Result := True;
  finally
    FSnapshotLock.Release;
  end;
end;

procedure TStateSnapshotStore.PushUnitTelemetry(AUnitIndex: Integer;
  const ASample: TTelemetrySample);
begin
  if (AUnitIndex < 0) or (AUnitIndex >= MAX_UNITS) then
    Exit;

  FTelemetryLock.Acquire;
  try
    FTelemetryBuffers[AUnitIndex].Push(ASample);
  finally
    FTelemetryLock.Release;
  end;
end;

procedure TStateSnapshotStore.CaptureTelemetryFromSnapshot(
  const ASnapshot: TSimStateSnapshot);
var
  I, Count: Integer;
  Sample: TTelemetrySample;
begin
  Count := ASnapshot.UnitCount;
  if Count <= 0 then
    Exit;
  if Count > MAX_UNITS then
    Count := MAX_UNITS;

  Sample.SimTimeSec := ASnapshot.TotalSimSeconds;

  FTelemetryLock.Acquire;
  try
    for I := 0 to Count - 1 do
    begin
      // Record sensor-displayed readings so Sensor Drift appears on charts too
      Sample.TempC := ASnapshot.Units[I].DisplayTempC;
      Sample.PressureBar := ASnapshot.Units[I].DisplayPressureBar;
      Sample.FlowBPH := ASnapshot.Units[I].CurrentFlowBPH;
      FTelemetryBuffers[I].Push(Sample);
    end;
  finally
    FTelemetryLock.Release;
  end;
end;

function TStateSnapshotStore.CopyUnitTelemetry(AUnitIndex: Integer;
  var ADest: array of TTelemetrySample): Integer;
begin
  if (AUnitIndex < 0) or (AUnitIndex >= MAX_UNITS) or (Length(ADest) = 0) then
    Exit(0);

  FTelemetryLock.Acquire;
  try
    Result := FTelemetryBuffers[AUnitIndex].CopyLinearTo(ADest);
  finally
    FTelemetryLock.Release;
  end;
end;

procedure TStateSnapshotStore.ClearTelemetry;
var
  I: Integer;
begin
  FTelemetryLock.Acquire;
  try
    for I := 0 to MAX_UNITS - 1 do
      FTelemetryBuffers[I].Clear;
  finally
    FTelemetryLock.Release;
  end;
end;

function TStateSnapshotStore.AppendLog(ASimSecondsOfDay: Integer;
  ASeverity: TLogSeverity; const AMessage: string): LongWord;
begin
  Result := AppendLogEntry(FormatSimClock(ASimSecondsOfDay), ASeverity, AMessage);
end;

function TStateSnapshotStore.AppendLogEntry(const ASimTimeStr: TShortID;
  ASeverity: TLogSeverity; const AMessage: string): LongWord;
var
  Entry: TEventLogEntry;
begin
  FLogLock.Acquire;
  try
    Inc(FLogSeqCounter);
    Entry.SequenceID := FLogSeqCounter;
    Entry.SimTimeStr := ASimTimeStr;
    Entry.Severity := ASeverity;
    Entry.MessageText := Copy(AMessage, 1, High(TLogText));
    FLogBuffer.Push(Entry);
    Result := FLogSeqCounter;
  finally
    FLogLock.Release;
  end;
end;

function TStateSnapshotStore.CopyAllLogs(
  var ADest: array of TEventLogEntry): Integer;
begin
  if Length(ADest) = 0 then
    Exit(0);

  FLogLock.Acquire;
  try
    Result := FLogBuffer.CopyLinearTo(ADest);
  finally
    FLogLock.Release;
  end;
end;

function TStateSnapshotStore.CopyLogsSince(var ALastSeqID: LongWord;
  var ADest: array of TEventLogEntry): Integer;
var
  I, TotalCount, OutIdx, MaxOut: Integer;
  Item: TEventLogEntry;
  MaxSeq: LongWord;
begin
  MaxOut := Length(ADest);
  if MaxOut = 0 then
    Exit(0);

  OutIdx := 0;
  MaxSeq := ALastSeqID;

  FLogLock.Acquire;
  try
    // Fast exit when no new logs have been appended
    if FLogSeqCounter = ALastSeqID then
      Exit(0);

    TotalCount := FLogBuffer.Count;
    for I := 0 to TotalCount - 1 do
    begin
      Item := FLogBuffer[I];
      if Item.SequenceID > ALastSeqID then
      begin
        ADest[OutIdx] := Item;
        MaxSeq := Item.SequenceID;
        Inc(OutIdx);
        if OutIdx >= MaxOut then
          Break;
      end;
    end;
  finally
    FLogLock.Release;
  end;

  ALastSeqID := MaxSeq;
  Result := OutIdx;
end;

procedure TStateSnapshotStore.ClearLogs;
begin
  FLogLock.Acquire;
  try
    FLogBuffer.Clear;
    FLogSeqCounter := 0;
  finally
    FLogLock.Release;
  end;
end;

end.

