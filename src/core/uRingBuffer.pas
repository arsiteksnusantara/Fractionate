unit uRingBuffer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, SyncObjs, uTypes, uConstants;

type
  { High-performance fixed-capacity circular buffer optimized for Win32 (i386).
    Avoids integer modulo operations in hot paths and performs zero runtime
    heap allocations after construction. }
  generic TRingBuffer<T> = class
  private
    FItems: array of T;
    FCapacity: Integer;
    FHead: Integer;      // Index of the oldest valid element
    FWritePos: Integer;  // Index where the next element will be written
    FCount: Integer;     // Current number of stored elements
    function GetItem(AIndex: Integer): T; inline;
    function GetIsFull: Boolean; inline;
  public
    constructor Create(ACapacity: Integer);
    destructor Destroy; override;

    procedure Clear;
    procedure Push(const AItem: T); inline;
    function TryGetLatest(out AItem: T): Boolean; inline;
    function TryGetOldest(out AItem: T): Boolean; inline;

    { Copies elements in chronological order (oldest -> newest) into ADest.
      If ADest is smaller than Count, copies the most recent Length(ADest) items.
      Returns the actual number of elements copied. }
    function CopyLinearTo(var ADest: array of T): Integer;

    property Capacity: Integer read FCapacity;
    property Count: Integer read FCount;
    property IsFull: Boolean read GetIsFull;
    property Items[AIndex: Integer]: T read GetItem; default;
  end;

  { Thread-safe circular buffer wrapper using Win32 TCriticalSection.
    Designed for producer (Simulation Thread) -> consumer (UI/TAChart Thread)
    snapshot transfers with minimal lock contention. }
  generic TSyncRingBuffer<T> = class
  private
    type
      TInnerBuffer = specialize TRingBuffer<T>;
  private
    FBuffer: TInnerBuffer;
    FLock: TCriticalSection;
    function GetCapacity: Integer;
    function GetCount: Integer;
  public
    constructor Create(ACapacity: Integer);
    destructor Destroy; override;

    procedure Clear;
    procedure Push(const AItem: T);
    function TryGetLatest(out AItem: T): Boolean;
    function CopyLinearTo(var ADest: array of T): Integer;

    property Capacity: Integer read GetCapacity;
    property Count: Integer read GetCount;
  end;

  // Concrete specializations used across simulation, telemetry, and event log
  TTelemetrySampleArray = array of TTelemetrySample;
  TEventLogEntryArray   = array of TEventLogEntry;

  TTelemetryRingBuffer     = specialize TRingBuffer<TTelemetrySample>;
  TSyncTelemetryRingBuffer = specialize TSyncRingBuffer<TTelemetrySample>;

  TEventLogRingBuffer      = specialize TRingBuffer<TEventLogEntry>;
  TSyncEventLogRingBuffer  = specialize TSyncRingBuffer<TEventLogEntry>;

implementation

{ TRingBuffer<T> }

constructor TRingBuffer.Create(ACapacity: Integer);
begin
  inherited Create;
  if ACapacity < 1 then
    ACapacity := 1;
  FCapacity := ACapacity;
  SetLength(FItems, FCapacity);
  FHead := 0;
  FWritePos := 0;
  FCount := 0;
end;

destructor TRingBuffer.Destroy;
begin
  FItems := nil;
  inherited Destroy;
end;

function TRingBuffer.GetIsFull: Boolean;
begin
  Result := FCount = FCapacity;
end;

function TRingBuffer.GetItem(AIndex: Integer): T;
var
  PhysIdx: Integer;
begin
  if (AIndex < 0) or (AIndex >= FCount) then
    raise ERangeError.CreateFmt('RingBuffer index out of bounds: %d (Count: %d)', [AIndex, FCount]);

  // Avoid expensive i386 division/modulo via branch subtraction
  PhysIdx := FHead + AIndex;
  if PhysIdx >= FCapacity then
    Dec(PhysIdx, FCapacity);

  Result := FItems[PhysIdx];
end;

procedure TRingBuffer.Clear;
var
  I: Integer;
begin
  // Release references only when T contains managed types (compile-time check)
  if IsManagedType(T) then
  begin
    for I := 0 to FCapacity - 1 do
      FItems[I] := Default(T);
  end;
  FHead := 0;
  FWritePos := 0;
  FCount := 0;
end;

procedure TRingBuffer.Push(const AItem: T);
begin
  FItems[FWritePos] := AItem;
  Inc(FWritePos);
  if FWritePos >= FCapacity then
    FWritePos := 0;

  if FCount < FCapacity then
    Inc(FCount)
  else
    FHead := FWritePos; // Overwrote oldest item; advance head
end;

function TRingBuffer.TryGetLatest(out AItem: T): Boolean;
var
  LastIdx: Integer;
begin
  if FCount = 0 then
  begin
    AItem := Default(T);
    Exit(False);
  end;

  LastIdx := FWritePos - 1;
  if LastIdx < 0 then
    LastIdx := FCapacity - 1;

  AItem := FItems[LastIdx];
  Result := True;
end;

function TRingBuffer.TryGetOldest(out AItem: T): Boolean;
begin
  if FCount = 0 then
  begin
    AItem := Default(T);
    Exit(False);
  end;

  AItem := FItems[FHead];
  Result := True;
end;

function TRingBuffer.CopyLinearTo(var ADest: array of T): Integer;
var
  CopyCount, StartOffset, StartIdx: Integer;
  FirstChunk, SecondChunk, I: Integer;
begin
  if (FCount = 0) or (Length(ADest) = 0) then
    Exit(0);

  CopyCount := FCount;
  if Length(ADest) < CopyCount then
    CopyCount := Length(ADest);

  // If destination is smaller than FCount, copy the newest CopyCount samples
  StartOffset := FCount - CopyCount;
  StartIdx := FHead + StartOffset;
  if StartIdx >= FCapacity then
    Dec(StartIdx, FCapacity);

  if not IsManagedType(T) then
  begin
    // Fast contiguous block copy (max 2 Move calls) for POD records
    FirstChunk := FCapacity - StartIdx;
    if FirstChunk > CopyCount then
      FirstChunk := CopyCount;

    Move(FItems[StartIdx], ADest[0], FirstChunk * SizeOf(T));

    SecondChunk := CopyCount - FirstChunk;
    if SecondChunk > 0 then
      Move(FItems[0], ADest[FirstChunk], SecondChunk * SizeOf(T));
  end
  else
  begin
    // Reference-safe element copy for managed types
    for I := 0 to CopyCount - 1 do
    begin
      ADest[I] := FItems[StartIdx];
      Inc(StartIdx);
      if StartIdx >= FCapacity then
        StartIdx := 0;
    end;
  end;

  Result := CopyCount;
end;

{ TSyncRingBuffer<T> }

constructor TSyncRingBuffer.Create(ACapacity: Integer);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FBuffer := TInnerBuffer.Create(ACapacity);
end;

destructor TSyncRingBuffer.Destroy;
begin
  FLock.Acquire;
  try
    FreeAndNil(FBuffer);
  finally
    FLock.Release;
  end;
  FreeAndNil(FLock);
  inherited Destroy;
end;

function TSyncRingBuffer.GetCapacity: Integer;
begin
  Result := FBuffer.Capacity; // Immutable after creation; lock-free read
end;

function TSyncRingBuffer.GetCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FBuffer.Count;
  finally
    FLock.Release;
  end;
end;

procedure TSyncRingBuffer.Clear;
begin
  FLock.Acquire;
  try
    FBuffer.Clear;
  finally
    FLock.Release;
  end;
end;

procedure TSyncRingBuffer.Push(const AItem: T);
begin
  FLock.Acquire;
  try
    FBuffer.Push(AItem);
  finally
    FLock.Release;
  end;
end;

function TSyncRingBuffer.TryGetLatest(out AItem: T): Boolean;
begin
  FLock.Acquire;
  try
    Result := FBuffer.TryGetLatest(AItem);
  finally
    FLock.Release;
  end;
end;

function TSyncRingBuffer.CopyLinearTo(var ADest: array of T): Integer;
begin
  FLock.Acquire;
  try
    Result := FBuffer.CopyLinearTo(ADest);
  finally
    FLock.Release;
  end;
end;

end.

