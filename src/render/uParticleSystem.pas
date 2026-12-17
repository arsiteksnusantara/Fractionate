unit uParticleSystem;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math,
  BGRABitmap, BGRABitmapTypes,
  uConstants, uTypes, uColorPalette, uStaticLayerCache;

type
  { Zero-allocation, dense-pool particle system for refinery visual effects:
    flare stack flames & soot smoke, furnace exhaust/sparks, condenser steam,
    and pressurized hydrocarbon vapor leaks. Optimized for 30 FPS Win32 i386. }
  TParticleSystem = class
  private
    FParticles: array[0..MAX_PARTICLES - 1] of TParticle;
    FActiveCount: Integer;
    FEmitAccum: array[0..MAX_UNITS - 1] of Single;
    FRngState: LongWord;

    function FastRand01: Single; inline;
    function FastRandRange(AMin, AMax: Single): Single; inline;
    procedure SpawnParticle(AKind: TParticleKind; AX, AY, AVX, AVY,
      AMaxLife, ASize: Single; AAlpha: Byte); inline;
    procedure EmitForNode(ANodeIdx: Integer; const ANode: TNodeLayout;
      const AState: TUnitState; ADt: Single; AIsESDActive: Boolean);
  public
    constructor Create;

    procedure Clear;

    { Advances particle kinematics, aging, and spawns new particles from active
      refinery emitters in virtual P&ID coordinates (1000x520). }
    procedure Update(ADeltaSec: Single; const ALayout: TRefineryLayout;
      const ASnapshot: TSimStateSnapshot; AIsPaused: Boolean);

    { Renders all active particles onto the compositing BGRABitmap. }
    procedure Render(ABmp: TBGRABitmap; const ATransform: TViewportTransform;
      AEnableAA: Boolean = True);

    property ActiveCount: Integer read FActiveCount;
  end;

implementation

const
  INV_UINT32_MAX = 1.0 / 4294967295.0;

{ TParticleSystem }

constructor TParticleSystem.Create;
begin
  inherited Create;
  FRngState := $243F6A88;
  Clear;
end;

procedure TParticleSystem.Clear;
begin
  FActiveCount := 0;
  FillChar(FParticles, SizeOf(FParticles), 0);
  FillChar(FEmitAccum, SizeOf(FEmitAccum), 0);
end;

function TParticleSystem.FastRand01: Single;
var
  X: LongWord;
begin
  // Inline Xorshift32 PRNG (avoids RTL Random overhead in 30 FPS loop)
  X := FRngState;
  X := X xor (X shl 13);
  X := X xor (X shr 17);
  X := X xor (X shl 5);
  FRngState := X;
  Result := X * INV_UINT32_MAX;
end;

function TParticleSystem.FastRandRange(AMin, AMax: Single): Single;
begin
  Result := AMin + (FastRand01 * (AMax - AMin));
end;

procedure TParticleSystem.SpawnParticle(AKind: TParticleKind; AX, AY, AVX, AVY,
  AMaxLife, ASize: Single; AAlpha: Byte);
var
  P: ^TParticle;
begin
  if FActiveCount >= MAX_PARTICLES then
    Exit;

  P := @FParticles[FActiveCount];
  P^.Active := True;
  P^.Kind := AKind;
  P^.X := AX;
  P^.Y := AY;
  P^.VX := AVX;
  P^.VY := AVY;
  P^.LifeSec := 0.0;
  P^.MaxLifeSec := Max(0.12, AMaxLife);
  P^.Size := ASize;
  P^.Alpha := AAlpha;
  Inc(FActiveCount);
end;

procedure TParticleSystem.EmitForNode(ANodeIdx: Integer;
  const ANode: TNodeLayout; const AState: TUnitState; ADt: Single;
  AIsESDActive: Boolean);
var
  EmitRate, Acc, CX, TopY, BurnNorm: Single;
  SpawnCount, K: Integer;
begin
  if (ANodeIdx < 0) or (ANodeIdx >= MAX_UNITS) then
    Exit;

  CX := ANode.Bounds.X + (ANode.Bounds.W * 0.5);
  TopY := ANode.Bounds.Y;
  EmitRate := 0.0;

  // 1. Flare Stack: continuous flame embers & dark smoke above HSE threshold
  if AState.UnitType = utFlareStack then
  begin
    if AState.FlareBurnTonHr > 0.15 then
    begin
      BurnNorm := EnsureRange(AState.FlareBurnTonHr / 10.0, 0.1, 1.5);
      EmitRate := 10.0 + (BurnNorm * 24.0);
      Acc := FEmitAccum[ANodeIdx] + (EmitRate * ADt);
      SpawnCount := Trunc(Acc);
      FEmitAccum[ANodeIdx] := Acc - SpawnCount;

      if SpawnCount > 4 then
        SpawnCount := 4;

      for K := 1 to SpawnCount do
      begin
        if (AState.FlareBurnTonHr >= FLARE_HSE_WARNING_TON_HR) and (FastRand01 < 0.42) then
          // Dense black/grey soot plume on heavy flaring
          SpawnParticle(
            pkSmoke,
            CX + FastRandRange(-3.5, 3.5),
            TopY - FastRandRange(4.0, 12.0),
            FastRandRange(8.0, 20.0),
            FastRandRange(-28.0, -16.0),
            FastRandRange(0.9, 1.8),
            FastRandRange(3.2, 5.5 + BurnNorm * 2.5),
            165)
        else
          // Rising incandescent flare flame puffs
          SpawnParticle(
            pkFlame,
            CX + FastRandRange(-2.5, 2.5),
            TopY + (ANode.Bounds.H * 0.03),
            FastRandRange(-4.0, 7.0),
            FastRandRange(-36.0, -20.0) * (0.7 + BurnNorm * 0.5),
            FastRandRange(0.28, 0.62),
            FastRandRange(2.4, 4.4 + BurnNorm * 2.0),
            235);
      end;
    end;
    Exit;
  end;

  // 2. Furnace: flue exhaust smoke & overheating coking sparks
  if AState.UnitType = utFurnace then
  begin
    if AState.IsRunning and (AState.CurrentTempC > 120.0) then
    begin
      if AState.CurrentTempC >= FURNACE_COKING_TEMP_C then
        EmitRate := 14.0
      else
        EmitRate := 5.5;

      Acc := FEmitAccum[ANodeIdx] + (EmitRate * ADt);
      SpawnCount := Trunc(Acc);
      FEmitAccum[ANodeIdx] := Acc - SpawnCount;

      if SpawnCount > 3 then
        SpawnCount := 3;

      for K := 1 to SpawnCount do
      begin
        if (AState.CurrentTempC >= FURNACE_COKING_TEMP_C) and (FastRand01 < 0.35) then
          SpawnParticle(
            pkSpark,
            CX + FastRandRange(-6.0, 6.0),
            TopY + 2.0,
            FastRandRange(-16.0, 16.0),
            FastRandRange(-44.0, -24.0),
            FastRandRange(0.25, 0.55),
            FastRandRange(1.4, 2.2),
            255)
        else
          SpawnParticle(
            pkSmoke,
            CX + FastRandRange(-3.0, 3.0),
            TopY - 1.0,
            FastRandRange(5.0, 14.0),
            FastRandRange(-22.0, -13.0),
            FastRandRange(0.85, 1.55),
            FastRandRange(2.8, 4.8),
            125);
      end;
    end;
    Exit;
  end;

  // 3. Overhead Condenser: cooling steam wisps (heavier when running hot or ESD)
  if AState.UnitType = utCondenser then
  begin
    if (AState.IsRunning and (AState.CurrentTempC > 58.0)) or AIsESDActive then
    begin
      if AState.CurrentTempC > 85.0 then
        EmitRate := 13.0
      else
        EmitRate := 5.0;

      Acc := FEmitAccum[ANodeIdx] + (EmitRate * ADt);
      SpawnCount := Trunc(Acc);
      FEmitAccum[ANodeIdx] := Acc - SpawnCount;

      if SpawnCount > 3 then
        SpawnCount := 3;

      for K := 1 to SpawnCount do
        SpawnParticle(
          pkSteam,
          ANode.Bounds.X + FastRandRange(ANode.Bounds.W * 0.2, ANode.Bounds.W * 0.8),
          TopY + 2.0,
          FastRandRange(-4.0, 9.0),
          FastRandRange(-20.0, -11.0),
          FastRandRange(0.75, 1.45),
          FastRandRange(3.0, 5.2),
          140);
    end;
    Exit;
  end;

  // 4. Active Hydrocarbon Vapor Leaks on any unit (ADU-101, F-101, etc.)
  if AState.IsLeaking then
  begin
    EmitRate := 18.0;
    Acc := FEmitAccum[ANodeIdx] + (EmitRate * ADt);
    SpawnCount := Trunc(Acc);
    FEmitAccum[ANodeIdx] := Acc - SpawnCount;

    if SpawnCount > 4 then
      SpawnCount := 4;

    for K := 1 to SpawnCount do
      SpawnParticle(
        pkSteam,
        CX + FastRandRange(-ANode.Bounds.W * 0.35, ANode.Bounds.W * 0.35),
        TopY + FastRandRange(ANode.Bounds.H * 0.15, ANode.Bounds.H * 0.65),
        FastRandRange(14.0, 36.0),
        FastRandRange(-24.0, -6.0),
        FastRandRange(0.55, 1.10),
        FastRandRange(2.8, 5.4),
        195);
    Exit;
  end;

  // 5. Mechanical Fault / Pump Cavitation Sparks
  if AState.IsCavitating or ((AState.AlarmLevel = alCritical) and (AState.HealthPct <= 30.0)) then
  begin
    EmitRate := 8.0;
    Acc := FEmitAccum[ANodeIdx] + (EmitRate * ADt);
    SpawnCount := Trunc(Acc);
    FEmitAccum[ANodeIdx] := Acc - SpawnCount;

    if SpawnCount > 2 then
      SpawnCount := 2;

    for K := 1 to SpawnCount do
      SpawnParticle(
        pkSpark,
        CX + FastRandRange(-4.0, 4.0),
        TopY + (ANode.Bounds.H * 0.5) + FastRandRange(-4.0, 4.0),
        FastRandRange(-28.0, 28.0),
        FastRandRange(-34.0, -8.0),
        FastRandRange(0.22, 0.45),
        FastRandRange(1.2, 2.0),
        255);
  end;
end;

procedure TParticleSystem.Update(ADeltaSec: Single;
  const ALayout: TRefineryLayout; const ASnapshot: TSimStateSnapshot;
  AIsPaused: Boolean);
var
  Dt, SpeedMult: Single;
  I, UnitIdx: Integer;
  P: ^TParticle;
begin
  if AIsPaused or (ASnapshot.TimeScale <= TIME_SCALE_PAUSED) then
    Exit;

  Dt := EnsureRange(ADeltaSec, 0.0, 0.1);
  if Dt <= 0.0001 then
    Exit;

  case ASnapshot.TimeScale of
    1: SpeedMult := 1.0;
    2: SpeedMult := 1.30;
    3: SpeedMult := 1.55;
  else
    SpeedMult := 1.80;
  end;
  Dt := Dt * SpeedMult;

  // 1. Integrate existing particles with O(1) swap-remove on expiration
  I := FActiveCount - 1;
  while I >= 0 do
  begin
    P := @FParticles[I];
    P^.LifeSec := P^.LifeSec + Dt;

    if P^.LifeSec >= P^.MaxLifeSec then
    begin
      Dec(FActiveCount);
      if I < FActiveCount then
        FParticles[I] := FParticles[FActiveCount];
      FParticles[FActiveCount].Active := False;
      Dec(I);
      Continue;
    end;

    P^.X := P^.X + (P^.VX * Dt);
    P^.Y := P^.Y + (P^.VY * Dt);

    case P^.Kind of
      pkFlame:
        begin
          P^.VX := P^.VX + (FastRandRange(-10.0, 12.0) * Dt);
          P^.Size := Max(0.8, P^.Size - (2.4 * Dt));
        end;
      pkSteam:
        begin
          P^.VX := P^.VX * (1.0 - (0.65 * Dt)) + (6.0 * Dt);
          P^.Size := P^.Size + (3.8 * Dt);
        end;
      pkSmoke:
        begin
          P^.VX := P^.VX + (4.5 * Dt); // Gentle prevailing refinery breeze
          P^.Size := P^.Size + (4.5 * Dt);
        end;
      pkSpark:
        begin
          P^.VY := P^.VY + (72.0 * Dt); // Gravity arc
        end;
    end;

    Dec(I);
  end;

  // 2. Spawn new particles from live unit emitters
  for I := 0 to ALayout.NodeCount - 1 do
  begin
    UnitIdx := ALayout.Nodes[I].UnitIndex;
    if (UnitIdx < 0) or (UnitIdx >= ASnapshot.UnitCount) then
      Continue;

    EmitForNode(I, ALayout.Nodes[I], ASnapshot.Units[UnitIdx],
      Dt, ASnapshot.IsESDActive);
  end;
end;

procedure TParticleSystem.Render(ABmp: TBGRABitmap;
  const ATransform: TViewportTransform; AEnableAA: Boolean);
var
  I, IX, IY, IR: Integer;
  P: ^TParticle;
  LifeNorm, InvLife, SX, SY, Rad, TailX, TailY: Single;
  Col: TBGRAPixel;
  FadeAlpha: Byte;
begin
  if (ABmp = nil) or (FActiveCount <= 0) then
    Exit;

  for I := 0 to FActiveCount - 1 do
  begin
    P := @FParticles[I];
    if not P^.Active then
      Continue;

    LifeNorm := EnsureRange(P^.LifeSec / P^.MaxLifeSec, 0.0, 1.0);
    InvLife := 1.0 - LifeNorm;
    FadeAlpha := Byte(Round(P^.Alpha * InvLife));
    if FadeAlpha < 4 then
      Continue;

    SX := VToSX(ATransform, P^.X);
    SY := VToSY(ATransform, P^.Y);
    Rad := Max(1.0, P^.Size * ATransform.Scale);

    case P^.Kind of
      pkFlame:
        begin
          Col := LerpBGRA(PAL_FLAME_CORE, PAL_FLAME_OUTER, LifeNorm);
          Col.alpha := FadeAlpha;
        end;
      pkSteam:
        Col := WithAlpha(PAL_STEAM, FadeAlpha);
      pkSmoke:
        Col := WithAlpha(PAL_SMOKE, FadeAlpha);
      pkSpark:
        Col := WithAlpha(PAL_SPARK, FadeAlpha);
    end;

    if P^.Kind = pkSpark then
    begin
      TailX := SX - (P^.VX * 0.045 * ATransform.Scale);
      TailY := SY - (P^.VY * 0.045 * ATransform.Scale);
      if AEnableAA then
        ABmp.DrawLineAntialias(TailX, TailY, SX, SY, Col, Max(1.0, Rad * 0.75))
      else
        ABmp.DrawLine(Round(TailX), Round(TailY), Round(SX), Round(SY), Col, True);
    end
    else
    begin
      if AEnableAA then
        ABmp.FillEllipseAntialias(SX, SY, Rad, Rad, Col)
      else
      begin
        IX := Round(SX);
        IY := Round(SY);
        IR := Max(1, Round(Rad));
        ABmp.FillRect(IX - IR, IY - IR, IX + IR, IY + IR, Col, dmDrawWithTransparency);
      end;
    end;
  end;
end;

end.

