unit uCommandQueue;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, SyncObjs, uConstants, uTypes;

type
  { Fixed-size array alias for stack-allocated batch draining in simulation ticks }
  TSimCommandBatch = array[0..MAX_COMMAND_QUEUE - 1] of TSimCommand;

  { Thread-safe FIFO command queue (UI Thread -> Simulation Thread).
    Uses a fixed-capacity ring buffer with zero runtime heap allocations,
    Win32 TCriticalSection synchronization, slider coalescing, and batch draining. }
  TCommandQueue = class
  private
    FBuffer: TSimCommandBatch;
    FHead: Integer;
    FTail: Integer;
    FCount: Integer;
    FLock: TCriticalSection;
    function GetCount: Integer;
    function GetIsEmpty: Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear;

    { Enqueues a command. When ACoalesce is True, updates an existing queued
      command matching CmdType and target unit instead of appending a duplicate.
      Critical ESD commands are never dropped even if the queue is full. }
    function Enqueue(const ACmd: TSimCommand; ACoalesce: Boolean = False): Boolean;

    { Removes a single command from the queue. }
    function TryDequeue(out ACmd: TSimCommand): Boolean;

    { Extracts up to Length(ADest) pending commands in a single lock acquisition
      using fast contiguous memory copies (POD record). Returns count drained. }
    function DrainTo(var ADest: array of TSimCommand): Integer;

    // Convenience producers for UI controllers and frames
    function PostSetTimeScale(ATimeScale: Integer): Boolean;
    function PostSetFurnaceTemp(AUnitIndex: Integer; const AUnitID: TShortID;
      ATargetTempC: Double): Boolean;
    function PostSetValveOpening(AUnitIndex: Integer; const AUnitID: TShortID;
      AOpeningPct: Double): Boolean;
    function PostToggleUnitPower(AUnitIndex: Integer; const AUnitID: TShortID;
      ARunning: Boolean): Boolean;
    function PostToggleBackupPump(AUnitIndex: Integer; const AUnitID: TShortID;
      AEngaged: Boolean): Boolean;
    function PostDispatchMaintenance(AUnitIndex: Integer;
      const AUnitID: TShortID): Boolean;
    function PostCalibrateSensor(AUnitIndex: Integer;
      const AUnitID: TShortID): Boolean;
    function PostTriggerESD: Boolean;
    function PostResetESD: Boolean;

    property Count: Integer read GetCount;
    property IsEmpty: Boolean read GetIsEmpty;
  end;

implementation

{ TCommandQueue }

constructor TCommandQueue.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FHead := 0;
  FTail := 0;
  FCount := 0;
end;

destructor TCommandQueue.Destroy;
begin
  FLock.Acquire;
  try
    FCount := 0;
    FHead := 0;
    FTail := 0;
  finally
    FLock.Release;
  end;
  FreeAndNil(FLock);
  inherited Destroy;
end;

function TCommandQueue.GetCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FCount;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.GetIsEmpty: Boolean;
begin
  FLock.Acquire;
  try
    Result := FCount = 0;
  finally
    FLock.Release;
  end;
end;

procedure TCommandQueue.Clear;
begin
  FLock.Acquire;
  try
    FHead := 0;
    FTail := 0;
    FCount := 0;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.Enqueue(const ACmd: TSimCommand; ACoalesce: Boolean): Boolean;
var
  I, Idx: Integer;
begin
  if ACmd.CmdType = ctNone then
    Exit(False);

  FLock.Acquire;
  try
    // Coalesce high-frequency continuous inputs (sliders, time scale) in place
    if ACoalesce and (FCount > 0) then
    begin
      for I := 0 to FCount - 1 do
      begin
        Idx := FHead + I;
        if Idx >= MAX_COMMAND_QUEUE then
          Dec(Idx, MAX_COMMAND_QUEUE);

        if (FBuffer[Idx].CmdType = ACmd.CmdType) and
           (FBuffer[Idx].TargetUnitIndex = ACmd.TargetUnitIndex) and
           (FBuffer[Idx].TargetUnitID = ACmd.TargetUnitID) then
        begin
          FBuffer[Idx] := ACmd;
          Exit(True);
        end;
      end;
    end;

    // Guarantee Emergency Shutdown (ESD) is never lost on a full buffer
    if FCount >= MAX_COMMAND_QUEUE then
    begin
      if ACmd.CmdType = ctTriggerESD then
      begin
        Inc(FHead);
        if FHead >= MAX_COMMAND_QUEUE then
          FHead := 0;
        Dec(FCount);
      end
      else
        Exit(False);
    end;

    FBuffer[FTail] := ACmd;
    Inc(FTail);
    if FTail >= MAX_COMMAND_QUEUE then
      FTail := 0;
    Inc(FCount);

    Result := True;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.TryDequeue(out ACmd: TSimCommand): Boolean;
begin
  FLock.Acquire;
  try
    if FCount = 0 then
    begin
      ACmd := Default(TSimCommand);
      Exit(False);
    end;

    ACmd := FBuffer[FHead];
    Inc(FHead);
    if FHead >= MAX_COMMAND_QUEUE then
      FHead := 0;
    Dec(FCount);

    if FCount = 0 then
    begin
      FHead := 0;
      FTail := 0;
    end;

    Result := True;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.DrainTo(var ADest: array of TSimCommand): Integer;
var
  CopyCount, FirstChunk, SecondChunk: Integer;
begin
  if Length(ADest) = 0 then
    Exit(0);

  FLock.Acquire;
  try
    if FCount = 0 then
      Exit(0);

    CopyCount := FCount;
    if Length(ADest) < CopyCount then
      CopyCount := Length(ADest);

    // TSimCommand is a pure POD record; copy contiguous segments via Move
    FirstChunk := MAX_COMMAND_QUEUE - FHead;
    if FirstChunk > CopyCount then
      FirstChunk := CopyCount;

    Move(FBuffer[FHead], ADest[0], FirstChunk * SizeOf(TSimCommand));

    SecondChunk := CopyCount - FirstChunk;
    if SecondChunk > 0 then
      Move(FBuffer[0], ADest[FirstChunk], SecondChunk * SizeOf(TSimCommand));

    Inc(FHead, CopyCount);
    if FHead >= MAX_COMMAND_QUEUE then
      Dec(FHead, MAX_COMMAND_QUEUE);
    Dec(FCount, CopyCount);

    // Reset indices to 0 when empty to maximize contiguous writes on next tick
    if FCount = 0 then
    begin
      FHead := 0;
      FTail := 0;
    end;

    Result := CopyCount;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.PostSetTimeScale(ATimeScale: Integer): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctSetTimeScale;
  Cmd.TargetUnitIndex := -1;
  Cmd.IntValue := ATimeScale;
  Result := Enqueue(Cmd, True);
end;

function TCommandQueue.PostSetFurnaceTemp(AUnitIndex: Integer;
  const AUnitID: TShortID; ATargetTempC: Double): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctSetFurnaceTemp;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Cmd.FloatValue := ATargetTempC;
  Result := Enqueue(Cmd, True);
end;

function TCommandQueue.PostSetValveOpening(AUnitIndex: Integer;
  const AUnitID: TShortID; AOpeningPct: Double): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctSetValveOpening;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Cmd.FloatValue := AOpeningPct;
  Result := Enqueue(Cmd, True);
end;

function TCommandQueue.PostToggleUnitPower(AUnitIndex: Integer;
  const AUnitID: TShortID; ARunning: Boolean): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctToggleUnitPower;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Cmd.BoolValue := ARunning;
  Result := Enqueue(Cmd, False);
end;

function TCommandQueue.PostToggleBackupPump(AUnitIndex: Integer;
  const AUnitID: TShortID; AEngaged: Boolean): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctToggleBackupPump;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Cmd.BoolValue := AEngaged;
  Result := Enqueue(Cmd, False);
end;

function TCommandQueue.PostDispatchMaintenance(AUnitIndex: Integer;
  const AUnitID: TShortID): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctDispatchMaintenance;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Result := Enqueue(Cmd, False);
end;

function TCommandQueue.PostCalibrateSensor(AUnitIndex: Integer;
  const AUnitID: TShortID): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctCalibrateSensor;
  Cmd.TargetUnitIndex := AUnitIndex;
  Cmd.TargetUnitID := AUnitID;
  Result := Enqueue(Cmd, False);
end;

function TCommandQueue.PostTriggerESD: Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctTriggerESD;
  Cmd.TargetUnitIndex := -1;
  Result := Enqueue(Cmd, False);
end;

function TCommandQueue.PostResetESD: Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd := Default(TSimCommand);
  Cmd.CmdType := ctResetESD;
  Cmd.TargetUnitIndex := -1;
  Result := Enqueue(Cmd, False);
end;

end.

