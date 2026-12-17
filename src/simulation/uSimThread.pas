unit uSimThread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Math, uConstants, uSimEngine;

const
  MAX_CATCHUP_STEPS = 4;   // Caps catch-up ticks after OS sleep/stall
  PAUSED_POLL_MS    = 50;  // Idle wait interval while thread execution is paused

type
  { Dedicated Win32 background simulation worker thread.
    Drives TSimEngine.StepTick on a deterministic fixed-timestep accumulator
    using monotonic GetTickCount64 timing and TEvent waiting for zero busy-wait
    CPU usage and instantaneous wake/shutdown response. }
  TSimThread = class(TThread)
  private
    FEngine: TSimEngine;
    FFixedTimestepMs: LongInt;
    FPaused: LongInt;
    FWakeRequested: LongInt;
    FLastTickMs: LongInt;
    FStarted: Boolean;
    FStopped: Boolean;
    FWakeEvent: TEvent;
    FStepLock: TCriticalSection;
    FLastError: string;

    function GetFixedTimestepMs: Integer; inline;
    function GetIsThreadPaused: Boolean; inline;
    function GetLastTickMs: Integer; inline;
    function GetLastError: string;
    procedure ExecuteSingleStep;
  protected
    procedure Execute; override;
  public
    constructor Create(AEngine: TSimEngine;
      AFixedTimestepMs: Integer = DEFAULT_FIXED_TIMESTEP_MS;
      AStartSuspended: Boolean = False);
    destructor Destroy; override;

    { Starts the background worker thread if created suspended. }
    procedure StartSimulation;

    { Signals termination, wakes the wait event immediately, and joins thread. }
    procedure StopAndWait;

    { Suspends/resumes the thread tick loop (for full scenario reload/reset). }
    procedure PauseThread;
    procedure ResumeThread;

    { Wakes the thread immediately to process queued commands with minimal lag. }
    procedure WakeUp; inline;

    { Acquires/releases the step execution lock so the main thread can safely
      call FEngine.InitializeNewGame or LoadFromSnapshot while thread is alive. }
    procedure LockStep; inline;
    procedure UnlockStep; inline;

    { Updates the fixed timestep interval (clamped to 20..500 ms). }
    procedure SetFixedTimestepMs(AMs: Integer);

    property FixedTimestepMs: Integer read GetFixedTimestepMs write SetFixedTimestepMs;
    property IsThreadPaused: Boolean read GetIsThreadPaused;
    property LastTickMs: Integer read GetLastTickMs;
    property LastError: string read GetLastError;
  end;

implementation

{ TSimThread }

constructor TSimThread.Create(AEngine: TSimEngine; AFixedTimestepMs: Integer;
  AStartSuspended: Boolean);
begin
  // Always create suspended first so all fields are initialized before Execute runs
  inherited Create(True);
  FreeOnTerminate := False;

  FEngine := AEngine;
  FFixedTimestepMs := EnsureRange(AFixedTimestepMs, 20, 500);
  FPaused := 0;
  FWakeRequested := 0;
  FLastTickMs := 0;
  FStarted := False;
  FStopped := False;
  FLastError := '';

  // Auto-reset kernel event for sub-millisecond wakeup and zero busy spinning
  FWakeEvent := TEvent.Create(nil, False, False, '');
  FStepLock := TCriticalSection.Create;

  if not AStartSuspended then
    StartSimulation;
end;

destructor TSimThread.Destroy;
begin
  StopAndWait;
  FreeAndNil(FWakeEvent);
  FreeAndNil(FStepLock);
  inherited Destroy;
end;

function TSimThread.GetFixedTimestepMs: Integer;
begin
  Result := InterLockedExchangeAdd(FFixedTimestepMs, 0);
end;

function TSimThread.GetIsThreadPaused: Boolean;
begin
  Result := InterLockedExchangeAdd(FPaused, 0) <> 0;
end;

function TSimThread.GetLastTickMs: Integer;
begin
  Result := InterLockedExchangeAdd(FLastTickMs, 0);
end;

function TSimThread.GetLastError: string;
begin
  FStepLock.Acquire;
  try
    Result := FLastError;
  finally
    FStepLock.Release;
  end;
end;

procedure TSimThread.StartSimulation;
begin
  if FStarted or FStopped then
    Exit;
  FStarted := True;
  Start;
end;

procedure TSimThread.StopAndWait;
begin
  if FStopped then
    Exit;

  Terminate;
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;

  if FStarted then
    WaitFor;

  FStopped := True;
end;

procedure TSimThread.PauseThread;
begin
  InterLockedExchange(FPaused, 1);
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
end;

procedure TSimThread.ResumeThread;
begin
  InterLockedExchange(FPaused, 0);
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
end;

procedure TSimThread.WakeUp;
begin
  InterLockedExchange(FWakeRequested, 1);
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
end;

procedure TSimThread.LockStep;
begin
  FStepLock.Acquire;
end;

procedure TSimThread.UnlockStep;
begin
  FStepLock.Release;
end;

procedure TSimThread.SetFixedTimestepMs(AMs: Integer);
begin
  InterLockedExchange(FFixedTimestepMs, EnsureRange(AMs, 20, 500));
  if FWakeEvent <> nil then
    FWakeEvent.SetEvent;
end;

procedure TSimThread.ExecuteSingleStep;
var
  TickStartMs, TickEndMs, TickDurMs: QWord;
begin
  if FEngine = nil then
    Exit;

  TickStartMs := GetTickCount64;
  FStepLock.Acquire;
  try
    if not Terminated then
      FEngine.StepTick;
  except
    on E: Exception do
      FLastError := E.Message;
  end;
  FStepLock.Release;

  TickEndMs := GetTickCount64;
  if TickEndMs >= TickStartMs then
    TickDurMs := TickEndMs - TickStartMs
  else
    TickDurMs := 0;
  InterLockedExchange(FLastTickMs, LongInt(TickDurMs));
end;

procedure TSimThread.Execute;
var
  LastMs, NowMs, ElapsedMs, StepMs, MaxAccumMs, AccumMs, WaitMs: QWord;
  StepsDone: Integer;
  UrgentWake: Boolean;
begin
  LastMs := GetTickCount64;
  AccumMs := 0;

  while not Terminated do
  begin
    if InterLockedExchangeAdd(FPaused, 0) <> 0 then
    begin
      FWakeEvent.WaitFor(PAUSED_POLL_MS);
      LastMs := GetTickCount64;
      AccumMs := 0;
      Continue;
    end;

    StepMs := QWord(EnsureRange(InterLockedExchangeAdd(FFixedTimestepMs, 0), 20, 500));

    NowMs := GetTickCount64;
    if NowMs >= LastMs then
      ElapsedMs := NowMs - LastMs
    else
      ElapsedMs := StepMs;
    LastMs := NowMs;

    // Accumulate elapsed real time and clamp to prevent spiral-of-death stalls
    MaxAccumMs := StepMs * MAX_CATCHUP_STEPS;
    Inc(AccumMs, ElapsedMs);
    if AccumMs > MaxAccumMs then
      AccumMs := MaxAccumMs;

    UrgentWake := InterLockedExchange(FWakeRequested, 0) <> 0;

    if AccumMs >= StepMs then
    begin
      StepsDone := 0;
      while (AccumMs >= StepMs) and (not Terminated) and
            (InterLockedExchangeAdd(FPaused, 0) = 0) and
            (StepsDone < MAX_CATCHUP_STEPS) do
      begin
        Dec(AccumMs, StepMs);
        Inc(StepsDone);
        ExecuteSingleStep;
      end;
    end
    else if UrgentWake and (FEngine <> nil) and
            (FEngine.TimeScale = TIME_SCALE_PAUSED) then
    begin
      // Process operator commands immediately while paused without drifting sim clock
      ExecuteSingleStep;
    end;

    if Terminated then
      Break;

    // Account for time spent inside ExecuteSingleStep before sleeping
    NowMs := GetTickCount64;
    if NowMs > LastMs then
    begin
      Inc(AccumMs, NowMs - LastMs);
      LastMs := NowMs;
    end;

    if AccumMs < StepMs then
    begin
      WaitMs := StepMs - AccumMs;
      if WaitMs > 0 then
        FWakeEvent.WaitFor(Cardinal(WaitMs));
    end;
  end;
end;

end.
