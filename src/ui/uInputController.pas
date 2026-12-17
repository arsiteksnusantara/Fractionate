unit uInputController;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Controls, Forms, StdCtrls, LCLType,
  uConstants, uTypes, uCommandQueue, uSimThread, uAudioManager, uCanvasRenderer;

type
  TUnitSelectedEvent   = procedure(Sender: TObject; AUnitIndex: Integer;
    const AUnitID: TShortID) of object;
  TOverlayChangedEvent = procedure(Sender: TObject;
    ANewMode: TOverlayMode) of object;
  TESDProgressEvent    = procedure(Sender: TObject; AProgress: Single;
    AIsHolding: Boolean) of object;
  TActionRequestEvent  = procedure(Sender: TObject) of object;

  { Centralized UI input coordinator for keyboard shortcuts, P&ID canvas mouse
    hit-testing, unit selection cycling, and hold-to-confirm ESD safety guard.
    Decouples LCL event handling from fMain/frames and posts commands directly
    to TCommandQueue with immediate simulation thread wakeup. }
  TInputController = class
  private
    FCommandQueue: TCommandQueue;
    FSimThread: TSimThread;
    FRenderer: TCanvasRenderer;
    FAudio: TAudioManager;

    FSelectedUnitIdx: Integer;
    FSelectedUnitID: TShortID;
    FLastActiveTimeScale: Integer;
    FMaxTimeScale: Integer;

    // Hold-to-confirm Emergency Shutdown (ESD) safety state
    FESDConfirmHoldMs: QWord;
    FESDHolding: Boolean;
    FESDTriggeredInHold: Boolean;
    FESDHoldStartMs: QWord;
    FESDProgress: Single;

    // Decoupled UI callbacks
    FOnUnitSelected: TUnitSelectedEvent;
    FOnHoverChanged: TActionRequestEvent;
    FOnOverlayChanged: TOverlayChangedEvent;
    FOnESDProgress: TESDProgressEvent;
    FOnQuickSaveRequest: TActionRequestEvent;
    FOnQuickLoadRequest: TActionRequestEvent;
    FOnMuteToggled: TActionRequestEvent;

    function IsTextInputFocused: Boolean; inline;
    procedure WakeSimAndClick(APlayClick: Boolean = True); inline;
    procedure NotifyESDProgress; inline;
    procedure ApplyUnitSelection(AUnitIndex: Integer; const AUnitID: TShortID;
      APlaySound: Boolean);
  public
    constructor Create(ACommandQueue: TCommandQueue; ASimThread: TSimThread;
      ARenderer: TCanvasRenderer; AAudio: TAudioManager = nil);

    { Applies gameplay configuration values (max time scale, ESD hold duration). }
    procedure Configure(AMaxTimeScale, AESDConfirmHoldMs: Integer);

    { Resets transient selection and ESD hold state (e.g., on scenario reload). }
    procedure ResetState;

    // =========================================================================
    // P&ID CANVAS MOUSE INTERACTION HANDLERS
    // =========================================================================

    { Processes mouse movement over the P&ID canvas. Updates hover hit-test and
      returns the appropriate LCL cursor (crHandPoint over units, crDefault). }
    function HandleCanvasMouseMove(AX, AY: Integer): TCursor;

    { Processes mouse clicks on the P&ID canvas. Left-click selects a unit;
      right-click clears selection. Returns True if selection changed. }
    function HandleCanvasMouseDown(AButton: TMouseButton; AShift: TShiftState;
      AX, AY: Integer): Boolean;

    { Clears hover state when pointer leaves the P&ID canvas. }
    procedure HandleCanvasMouseLeave;

    // =========================================================================
    // GLOBAL KEYBOARD SHORTCUT DISPATCHER (Form KeyPreview = True)
    // =========================================================================

    { Handles global hotkeys. Sets AKey := 0 when consumed.
      Shortcuts:
        Space / 0    : Toggle Pause / Resume
        1 / 2 / 4    : Set Time Scale 1x / 2x / 4x
        N / T / P    : Normal / Thermal / Pressure Overlay
        Tab          : Cycle next unit (Shift+Tab: previous)
        Esc          : Cancel ESD hold or deselect active unit
        F5 / F9      : QuickSave / QuickLoad
        F3           : Toggle FPS / Render Perf Overlay
        M            : Toggle Audio Mute }
    function HandleKeyDown(var AKey: Word; AShift: TShiftState;
      const ASnapshot: TSimStateSnapshot): Boolean;

    // =========================================================================
    // HOLD-TO-CONFIRM EMERGENCY SHUTDOWN (ESD) GUARD
    // =========================================================================

    { Begins ESD confirmation countdown (wire to ESD button OnMouseDown). }
    procedure BeginESDHold(const ASnapshot: TSimStateSnapshot);

    { Cancels an incomplete ESD hold (wire to ESD button OnMouseUp/MouseLeave). }
    procedure CancelESDHold;

    { Polled on the 30 FPS render timer. Advances hold progress and fires
      PostTriggerESD once FESDConfirmHoldMs elapses. Returns True if triggered. }
    function UpdateESDHold(const ASnapshot: TSimStateSnapshot): Boolean;

    // =========================================================================
    // DIRECT OPERATOR COMMAND HELPERS (For Toolbar / Inspector Controls)
    // =========================================================================
    procedure RequestTimeScale(ATimeScale: Integer);
    procedure RequestTogglePause(const ASnapshot: TSimStateSnapshot);
    procedure RequestOverlayMode(AMode: TOverlayMode);
    procedure RequestResetESD;
    procedure RequestFurnaceTemp(AUnitIndex: Integer; const AUnitID: TShortID;
      ATargetTempC: Double);
    procedure RequestValveOpening(AUnitIndex: Integer; const AUnitID: TShortID;
      AOpeningPct: Double);
    procedure RequestToggleUnitPower(AUnitIndex: Integer;
      const AUnitID: TShortID; ARunning: Boolean);
    procedure RequestToggleBackupPump(AUnitIndex: Integer;
      const AUnitID: TShortID; AEngaged: Boolean);
    procedure RequestDispatchMaintenance(AUnitIndex: Integer;
      const AUnitID: TShortID);
    procedure RequestCalibrateSensor(AUnitIndex: Integer;
      const AUnitID: TShortID);

    { Programmatically selects a unit by index or clears selection (-1). }
    procedure SelectUnit(AUnitIndex: Integer; const ASnapshot: TSimStateSnapshot;
      APlaySound: Boolean = False);
    procedure CycleSelectedUnit(const ASnapshot: TSimStateSnapshot;
      AReverse: Boolean = False);

    property SelectedUnitIndex: Integer read FSelectedUnitIdx;
    property SelectedUnitID: TShortID read FSelectedUnitID;
    property IsESDHolding: Boolean read FESDHolding;
    property ESDHoldProgress: Single read FESDProgress;

    property OnUnitSelected: TUnitSelectedEvent read FOnUnitSelected write FOnUnitSelected;
    property OnHoverChanged: TActionRequestEvent read FOnHoverChanged write FOnHoverChanged;
    property OnOverlayChanged: TOverlayChangedEvent read FOnOverlayChanged write FOnOverlayChanged;
    property OnESDProgress: TESDProgressEvent read FOnESDProgress write FOnESDProgress;
    property OnQuickSaveRequest: TActionRequestEvent read FOnQuickSaveRequest write FOnQuickSaveRequest;
    property OnQuickLoadRequest: TActionRequestEvent read FOnQuickLoadRequest write FOnQuickLoadRequest;
    property OnMuteToggled: TActionRequestEvent read FOnMuteToggled write FOnMuteToggled;
  end;

implementation

{ TInputController }

constructor TInputController.Create(ACommandQueue: TCommandQueue;
  ASimThread: TSimThread; ARenderer: TCanvasRenderer; AAudio: TAudioManager);
begin
  inherited Create;
  FCommandQueue := ACommandQueue;
  FSimThread := ASimThread;
  FRenderer := ARenderer;
  FAudio := AAudio;

  FMaxTimeScale := TIME_SCALE_4X;
  FESDConfirmHoldMs := ESD_CONFIRM_HOLD_MS;
  ResetState;
end;

procedure TInputController.Configure(AMaxTimeScale, AESDConfirmHoldMs: Integer);
begin
  FMaxTimeScale := EnsureRange(AMaxTimeScale, 1, 8);
  FESDConfirmHoldMs := QWord(EnsureRange(AESDConfirmHoldMs, 250, 5000));
end;

procedure TInputController.ResetState;
begin
  FSelectedUnitIdx := -1;
  FSelectedUnitID := '';
  FLastActiveTimeScale := TIME_SCALE_1X;
  FESDHolding := False;
  FESDTriggeredInHold := False;
  FESDHoldStartMs := 0;
  FESDProgress := 0.0;

  if FRenderer <> nil then
  begin
    FRenderer.SelectUnitByIndex(-1);
    FRenderer.HoveredUnitIndex := -1;
  end;
end;

function TInputController.IsTextInputFocused: Boolean;
var
  ActiveCtrl: TWinControl;
begin
  ActiveCtrl := Screen.ActiveControl;
  Result := (ActiveCtrl <> nil) and
            ((ActiveCtrl is TCustomEdit) or (ActiveCtrl is TCustomComboBox));
end;

procedure TInputController.WakeSimAndClick(APlayClick: Boolean);
begin
  if FSimThread <> nil then
    FSimThread.WakeUp;
  if APlayClick and (FAudio <> nil) then
    FAudio.PlaySound(sidUIClick);
end;

procedure TInputController.NotifyESDProgress;
begin
  if Assigned(FOnESDProgress) then
    FOnESDProgress(Self, FESDProgress, FESDHolding);
end;

procedure TInputController.ApplyUnitSelection(AUnitIndex: Integer;
  const AUnitID: TShortID; APlaySound: Boolean);
var
  Changed: Boolean;
begin
  Changed := (AUnitIndex <> FSelectedUnitIdx) or (AUnitID <> FSelectedUnitID);
  FSelectedUnitIdx := AUnitIndex;
  FSelectedUnitID := AUnitID;

  if FRenderer <> nil then
    FRenderer.SelectUnitByIndex(AUnitIndex);

  if APlaySound and (FAudio <> nil) then
    FAudio.PlaySound(sidUIClick);

  if Changed and Assigned(FOnUnitSelected) then
    FOnUnitSelected(Self, FSelectedUnitIdx, FSelectedUnitID);
end;

function TInputController.HandleCanvasMouseMove(AX, AY: Integer): TCursor;
begin
  if FRenderer = nil then
    Exit(crDefault);

  if FRenderer.UpdateHoverFromMouse(AX, AY) then
  begin
    if Assigned(FOnHoverChanged) then
      FOnHoverChanged(Self);
  end;

  if FRenderer.HoveredUnitIndex >= 0 then
    Result := crHandPoint
  else
    Result := crDefault;
end;

function TInputController.HandleCanvasMouseDown(AButton: TMouseButton;
  AShift: TShiftState; AX, AY: Integer): Boolean;
var
  HitIdx: Integer;
  HitID: TShortID;
begin
  Result := False;
  if FRenderer = nil then
    Exit(False);

  if AButton = mbRight then
  begin
    if FSelectedUnitIdx >= 0 then
    begin
      ApplyUnitSelection(-1, '', True);
      Exit(True);
    end;
    Exit(False);
  end;

  if AButton <> mbLeft then
    Exit(False);

  HitIdx := FRenderer.HitTestUnit(AX, AY, HitID);
  if HitIdx >= 0 then
  begin
    Result := HitIdx <> FSelectedUnitIdx;
    ApplyUnitSelection(HitIdx, HitID, True);
  end
  else if (not (ssShift in AShift)) and (FSelectedUnitIdx >= 0) then
  begin
    ApplyUnitSelection(-1, '', False);
    Result := True;
  end;
end;

procedure TInputController.HandleCanvasMouseLeave;
begin
  if (FRenderer <> nil) and (FRenderer.HoveredUnitIndex >= 0) then
  begin
    FRenderer.HoveredUnitIndex := -1;
    if Assigned(FOnHoverChanged) then
      FOnHoverChanged(Self);
  end;
end;

function TInputController.HandleKeyDown(var AKey: Word; AShift: TShiftState;
  const ASnapshot: TSimStateSnapshot): Boolean;
var
  NoMods: Boolean;
begin
  Result := False;
  if IsTextInputFocused then
    Exit(False);

  NoMods := (AShift * [ssCtrl, ssAlt]) = [];

  case AKey of
    VK_SPACE:
      if NoMods then
      begin
        RequestTogglePause(ASnapshot);
        AKey := 0;
        Exit(True);
      end;

    VK_0, VK_NUMPAD0:
      if NoMods then
      begin
        RequestTimeScale(TIME_SCALE_PAUSED);
        AKey := 0;
        Exit(True);
      end;

    VK_1, VK_NUMPAD1:
      if NoMods then
      begin
        RequestTimeScale(TIME_SCALE_1X);
        AKey := 0;
        Exit(True);
      end;

    VK_2, VK_NUMPAD2:
      if NoMods then
      begin
        RequestTimeScale(2);
        AKey := 0;
        Exit(True);
      end;

    VK_4, VK_NUMPAD4:
      if NoMods then
      begin
        RequestTimeScale(TIME_SCALE_4X);
        AKey := 0;
        Exit(True);
      end;

    VK_N:
      if NoMods then
      begin
        RequestOverlayMode(omNormal);
        AKey := 0;
        Exit(True);
      end;

    VK_T:
      if NoMods then
      begin
        if (FRenderer <> nil) and (FRenderer.OverlayMode = omThermal) then
          RequestOverlayMode(omNormal)
        else
          RequestOverlayMode(omThermal);
        AKey := 0;
        Exit(True);
      end;

    VK_P:
      if NoMods then
      begin
        if (FRenderer <> nil) and (FRenderer.OverlayMode = omPressure) then
          RequestOverlayMode(omNormal)
        else
          RequestOverlayMode(omPressure);
        AKey := 0;
        Exit(True);
      end;

    VK_TAB:
      if NoMods then
      begin
        CycleSelectedUnit(ASnapshot, ssShift in AShift);
        AKey := 0;
        Exit(True);
      end;

    VK_ESCAPE:
      begin
        if FESDHolding then
        begin
          CancelESDHold;
          AKey := 0;
          Exit(True);
        end;
        if FSelectedUnitIdx >= 0 then
        begin
          ApplyUnitSelection(-1, '', True);
          AKey := 0;
          Exit(True);
        end;
      end;

    VK_F5:
      if NoMods then
      begin
        if FAudio <> nil then
          FAudio.PlaySound(sidUIClick);
        if Assigned(FOnQuickSaveRequest) then
          FOnQuickSaveRequest(Self);
        AKey := 0;
        Exit(True);
      end;

    VK_F9:
      if NoMods then
      begin
        if FAudio <> nil then
          FAudio.PlaySound(sidUIClick);
        if Assigned(FOnQuickLoadRequest) then
          FOnQuickLoadRequest(Self);
        AKey := 0;
        Exit(True);
      end;

    VK_F3:
      if NoMods and (FRenderer <> nil) then
      begin
        FRenderer.ShowPerfOverlay := not FRenderer.ShowPerfOverlay;
        if FAudio <> nil then
          FAudio.PlaySound(sidUIClick);
        AKey := 0;
        Exit(True);
      end;

    VK_M:
      if NoMods and (FAudio <> nil) then
      begin
        FAudio.Muted := not FAudio.Muted;
        if not FAudio.Muted then
          FAudio.PlaySound(sidUIClick);
        if Assigned(FOnMuteToggled) then
          FOnMuteToggled(Self);
        AKey := 0;
        Exit(True);
      end;
  end;
end;

procedure TInputController.BeginESDHold(const ASnapshot: TSimStateSnapshot);
begin
  if ASnapshot.IsESDActive or
     (ASnapshot.GameState in [gsWon, gsLostExplosion, gsLostHSE, gsLostBankrupt]) then
    Exit;

  FESDHolding := True;
  FESDTriggeredInHold := False;
  FESDHoldStartMs := GetTickCount64;
  FESDProgress := 0.0;
  if FAudio <> nil then
    FAudio.PlaySound(sidUIClick);
  NotifyESDProgress;
end;

procedure TInputController.CancelESDHold;
begin
  if not FESDHolding then
    Exit;

  FESDHolding := False;
  FESDTriggeredInHold := False;
  FESDProgress := 0.0;
  NotifyESDProgress;
end;

function TInputController.UpdateESDHold(const ASnapshot: TSimStateSnapshot): Boolean;
var
  NowMs, ElapsedMs: QWord;
begin
  Result := False;
  if not FESDHolding then
    Exit(False);

  if ASnapshot.IsESDActive or FESDTriggeredInHold then
  begin
    CancelESDHold;
    Exit(False);
  end;

  NowMs := GetTickCount64;
  if NowMs >= FESDHoldStartMs then
    ElapsedMs := NowMs - FESDHoldStartMs
  else
    ElapsedMs := 0;

  if FESDConfirmHoldMs > 0 then
    FESDProgress := EnsureRange(ElapsedMs / FESDConfirmHoldMs, 0.0, 1.0)
  else
    FESDProgress := 1.0;

  NotifyESDProgress;

  if ElapsedMs >= FESDConfirmHoldMs then
  begin
    FESDTriggeredInHold := True;
    FESDHolding := False;
    FESDProgress := 0.0;

    if FCommandQueue <> nil then
      FCommandQueue.PostTriggerESD;
    WakeSimAndClick(False);
    NotifyESDProgress;
    Result := True;
  end;
end;

procedure TInputController.RequestTimeScale(ATimeScale: Integer);
var
  Clamped: Integer;
begin
  Clamped := EnsureRange(ATimeScale, TIME_SCALE_PAUSED, FMaxTimeScale);
  if Clamped > TIME_SCALE_PAUSED then
    FLastActiveTimeScale := Clamped;

  if FCommandQueue <> nil then
    FCommandQueue.PostSetTimeScale(Clamped);
  WakeSimAndClick(True);
end;

procedure TInputController.RequestTogglePause(const ASnapshot: TSimStateSnapshot);
begin
  if ASnapshot.TimeScale > TIME_SCALE_PAUSED then
  begin
    FLastActiveTimeScale := ASnapshot.TimeScale;
    RequestTimeScale(TIME_SCALE_PAUSED);
  end
  else
    RequestTimeScale(Max(TIME_SCALE_1X, FLastActiveTimeScale));
end;

procedure TInputController.RequestOverlayMode(AMode: TOverlayMode);
begin
  if FRenderer = nil then
    Exit;

  if FRenderer.OverlayMode = AMode then
    Exit;

  FRenderer.SetOverlayMode(AMode);
  if FAudio <> nil then
    FAudio.PlaySound(sidUIClick);

  if Assigned(FOnOverlayChanged) then
    FOnOverlayChanged(Self, AMode);
end;

procedure TInputController.RequestResetESD;
begin
  CancelESDHold;
  if FCommandQueue <> nil then
    FCommandQueue.PostResetESD;
  WakeSimAndClick(True);
end;

procedure TInputController.RequestFurnaceTemp(AUnitIndex: Integer;
  const AUnitID: TShortID; ATargetTempC: Double);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostSetFurnaceTemp(AUnitIndex, AUnitID, ATargetTempC);
  WakeSimAndClick(False);
end;

procedure TInputController.RequestValveOpening(AUnitIndex: Integer;
  const AUnitID: TShortID; AOpeningPct: Double);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostSetValveOpening(AUnitIndex, AUnitID, AOpeningPct);
  WakeSimAndClick(False);
end;

procedure TInputController.RequestToggleUnitPower(AUnitIndex: Integer;
  const AUnitID: TShortID; ARunning: Boolean);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostToggleUnitPower(AUnitIndex, AUnitID, ARunning);
  WakeSimAndClick(True);
end;

procedure TInputController.RequestToggleBackupPump(AUnitIndex: Integer;
  const AUnitID: TShortID; AEngaged: Boolean);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostToggleBackupPump(AUnitIndex, AUnitID, AEngaged);
  WakeSimAndClick(True);
end;

procedure TInputController.RequestDispatchMaintenance(AUnitIndex: Integer;
  const AUnitID: TShortID);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostDispatchMaintenance(AUnitIndex, AUnitID);
  WakeSimAndClick(True);
end;

procedure TInputController.RequestCalibrateSensor(AUnitIndex: Integer;
  const AUnitID: TShortID);
begin
  if FCommandQueue <> nil then
    FCommandQueue.PostCalibrateSensor(AUnitIndex, AUnitID);
  WakeSimAndClick(True);
end;

procedure TInputController.SelectUnit(AUnitIndex: Integer;
  const ASnapshot: TSimStateSnapshot; APlaySound: Boolean);
begin
  if (AUnitIndex < 0) or (AUnitIndex >= ASnapshot.UnitCount) then
    ApplyUnitSelection(-1, '', APlaySound)
  else
    ApplyUnitSelection(AUnitIndex, ASnapshot.Units[AUnitIndex].UnitID, APlaySound);
end;

procedure TInputController.CycleSelectedUnit(const ASnapshot: TSimStateSnapshot;
  AReverse: Boolean);
var
  NextIdx: Integer;
begin
  if ASnapshot.UnitCount <= 0 then
    Exit;

  if FSelectedUnitIdx < 0 then
  begin
    if AReverse then
      NextIdx := ASnapshot.UnitCount - 1
    else
      NextIdx := 0;
  end
  else if AReverse then
  begin
    NextIdx := FSelectedUnitIdx - 1;
    if NextIdx < 0 then
      NextIdx := ASnapshot.UnitCount - 1;
  end
  else
  begin
    NextIdx := FSelectedUnitIdx + 1;
    if NextIdx >= ASnapshot.UnitCount then
      NextIdx := 0;
  end;

  SelectUnit(NextIdx, ASnapshot, True);
end;

end.

