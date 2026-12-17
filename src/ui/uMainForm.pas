unit uMainForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, Dialogs,
  ExtCtrls, StdCtrls, LCLType, Menus,
  uConstants, uTypes, uAppConfig, uCommandQueue, uStateSnapshot,
  uDatabaseManager, uScenarioLoader, uSaveLoadManager,
  uSimEngine, uSimThread, uAudioManager,  UnitAbout,
  uColorPalette, uCanvasRenderer, uDpiHelper, uInputController,
  uFrameHeader, uFrameInspector, uFrameTelemetry, uFrameEventLog;

const
  UI_REFRESH_MS = 100; // Fallback 10 Hz LCL inspector/header refresh throttle

type
  { Zero-flicker opaque P&ID canvas viewport for Win32 i386.
    Suppresses WM_ERASEBKGND and delegates painting directly to
    TCanvasRenderer.PresentToCanvas (single opaque BGRABitmap DIB blit). }
  TScadaViewport = class(TCustomControl)
  private
    FRenderer: TCanvasRenderer;
    FController: TInputController;
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseLeave; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Bind(ARenderer: TCanvasRenderer; AController: TInputController);
  end;

  { Primary SCADA application window orchestrating the simulation worker thread,
    30 FPS 4-layer BGRABitmap P&ID renderer, BASS 2.4 audio engine, SQLite
    persistence, and modular dark-themed SCADA dock frames. }

  { TMainForm }

  TMainForm = class(TForm)
    MainMenu1: TMainMenu;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    mnAbout: TMenuItem;
    mnHelp: TMenuItem;
    mnTerminate: TMenuItem;
    Separator1: TMenuItem;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormDestroy(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure mnAboutClick( Sender: TObject) ;
  private
    FDpi: TDpiContext;
    FSettings: TAppSettings;
    FScenario: TScenarioPack;

    // Core infrastructure & persistence
    FAppConfig: TAppConfigManager;
    FCommandQueue: TCommandQueue;
    FSnapshotStore: TStateSnapshotStore;
    FDatabase: TDatabaseManager;
    FSaveLoad: TSaveLoadManager;

    // Simulation, audio & rendering subsystems
    FSimEngine: TSimEngine;
    FSimThread: TSimThread;
    FAudio: TAudioManager;
    FRenderer: TCanvasRenderer;
    FInputCtrl: TInputController;

    // Modular SCADA UI layout
    FHeader: TFrameHeader;
    FInspector: TFrameInspector;
    FSplitRight: TSplitter;
    FWorkArea: TPanel;
    FBottomDock: TPanel;
    FSplitHorizontal: TSplitter;
    FTelemetry: TFrameTelemetry;
    FSplitBottom: TSplitter;
    FEventLog: TFrameEventLog;
    FViewport: TScadaViewport;

    // Render loop & preallocated zero-heap snapshot buffer
    FRenderTimer: TTimer;
    FLastFrameMs: QWord;
    FLastUIRefreshMs: QWord;
    FUIThrottleMs: QWord;
    FForceUIRefresh: Boolean;
    FBootstrapped: Boolean;
    FShuttingDown: Boolean;
    FLastSnapshot: TSimStateSnapshot;
    FSaveScratchSnap: TSimStateSnapshot;
    FLastEndStateHandled: TGameState;

    procedure BuildLayout;
    procedure ConfigureSplitter(ASplitter: TSplitter);
    procedure BootstrapSubsystems;
    procedure ApplyAllDPI(ANewDPI: Integer = 0);
    procedure ConfigureRenderTimer;
    procedure StartNewShift;
    procedure LoadInitialOrDefaultState;
    procedure ApplyLoadedSnapshot(const ASnapshot: TSimStateSnapshot;
      const ALogMsg: string);

    procedure PerformQuickSave;
    procedure PerformQuickLoad;
    procedure PerformAutoSave;
    procedure HandleTerminalGameState(AState: TGameState);

    procedure OnRenderTimerTick(Sender: TObject);
    procedure HandleUnitSelected(Sender: TObject; AUnitIndex: Integer;
      const AUnitID: TShortID);
    procedure HandleHoverChanged(Sender: TObject);
    procedure HandleOverlayChanged(Sender: TObject; ANewMode: TOverlayMode);
    procedure HandleESDProgress(Sender: TObject; AProgress: Single;
      AIsHolding: Boolean);
    procedure HandleQuickSaveClick(Sender: TObject);
    procedure HandleQuickLoadClick(Sender: TObject);
    procedure HandleMuteToggle(Sender: TObject);
    procedure HandleSettingsClick(Sender: TObject);
    procedure HandleEventLogEntryClick(Sender: TObject;
      const AEntry: TEventLogEntry);
  public
    property Settings: TAppSettings read FSettings;
  end;

var
  MainForm: TMainForm;

implementation

{$R *.lfm}

{ TScadaViewport }

constructor TScadaViewport.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  // BGRABitmap already maintains the offscreen backbuffer; disable LCL double-buffer
  ControlStyle := ControlStyle + [csOpaque, csClickEvents];
  DoubleBuffered := False;
  ParentBackground := False;
  ParentColor := False;
  Color := CL_UI_BG_DARK;
  TabStop := False;
  FRenderer := nil;
  FController := nil;
end;

procedure TScadaViewport.Bind(ARenderer: TCanvasRenderer;
  AController: TInputController);
begin
  FRenderer := ARenderer;
  FController := AController;
end;

procedure TScadaViewport.EraseBackground(DC: HDC);
begin
  // Deliberate no-op: PresentToCanvas overwrites every pixel opaquely
end;

procedure TScadaViewport.Paint;
begin
  if (FRenderer <> nil) and FRenderer.HasRenderedFrame then
    FRenderer.PresentToCanvas(Canvas, 0, 0)
  else
  begin
    Canvas.Brush.Style := bsSolid;
    Canvas.Brush.Color := CL_UI_BG_DARK;
    Canvas.FillRect(ClientRect);
  end;
end;

procedure TScadaViewport.Resize;
begin
  inherited Resize;
  if (FRenderer <> nil) and (ClientWidth > 0) and (ClientHeight > 0) then
    FRenderer.Resize(ClientWidth, ClientHeight);
end;

procedure TScadaViewport.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  NewCursor: TCursor;
begin
  inherited MouseMove(Shift, X, Y);
  if FController <> nil then
  begin
    NewCursor := FController.HandleCanvasMouseMove(X, Y);
    if Cursor <> NewCursor then
      Cursor := NewCursor;
  end;
end;

procedure TScadaViewport.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if FController <> nil then
    FController.HandleCanvasMouseDown(Button, Shift, X, Y);
end;

procedure TScadaViewport.MouseLeave;
begin
  inherited MouseLeave;
  if FController <> nil then
    FController.HandleCanvasMouseLeave;
  if Cursor <> crDefault then
    Cursor := crDefault;
end;

{ TMainForm }

procedure TMainForm.FormCreate(Sender: TObject);
begin
  FDpi.Init(DESIGN_DPI);
  FBootstrapped := False;
  FShuttingDown := False;
  FForceUIRefresh := True;
  FLastFrameMs := GetTickCount64;
  FLastUIRefreshMs := 0;
  FUIThrottleMs := UI_REFRESH_MS;
  FLastEndStateHandled := gsRunning;
  InitEmptySnapshot(FLastSnapshot);
  InitEmptySnapshot(FSaveScratchSnap);

  Caption := APP_TITLE + ' — Refinery Control SCADA';
  Color := CL_UI_BG_DARK;
  KeyPreview := True;
  DoubleBuffered := True;
  Constraints.MinWidth := 1024;
  Constraints.MinHeight := 640;

  BuildLayout;
  BootstrapSubsystems;
end;

procedure TMainForm.ConfigureSplitter(ASplitter: TSplitter);
begin
  ASplitter.Color := CL_UI_BORDER;
  ASplitter.ResizeStyle := rsUpdate;
  ASplitter.Beveled := False;
end;

procedure TMainForm.BuildLayout;
begin
  DisableAutoSizing;
  try
    // 1. Top Command & KPI Header Bar
    FHeader := TFrameHeader.Create(Self);
    FHeader.Parent := Self;
    FHeader.Align := alTop;
    FHeader.OnSaveClick := @HandleQuickSaveClick;
    FHeader.OnLoadClick := @HandleQuickLoadClick;
    FHeader.OnMuteClick := @HandleMuteToggle;
    FHeader.OnSettingsClick := @HandleSettingsClick;

    // 2. Right-Docked Unit Inspector & Controls
    FInspector := TFrameInspector.Create(Self);
    FInspector.Parent := Self;
    FInspector.Align := alRight;

    FSplitRight := TSplitter.Create(Self);
    FSplitRight.Parent := Self;
    FSplitRight.Align := alRight;
    FSplitRight.Width := 4;
    FSplitRight.MinSize := 250;
    ConfigureSplitter(FSplitRight);

    // 3. Central Work Area (P&ID Canvas + Bottom Telemetry & Event Log Dock)
    FWorkArea := TPanel.Create(Self);
    FWorkArea.Parent := Self;
    FWorkArea.Align := alClient;
    FWorkArea.BevelOuter := bvNone;
    FWorkArea.BevelInner := bvNone;
    FWorkArea.Caption := '';
    FWorkArea.Color := CL_UI_BG_DARK;
    FWorkArea.ParentBackground := False;
    FWorkArea.ParentColor := False;

    // Bottom Dock Container
    FBottomDock := TPanel.Create(Self);
    FBottomDock.Parent := FWorkArea;
    FBottomDock.Align := alBottom;
    FBottomDock.Height := TELEMETRY_BASE_HEIGHT;
    FBottomDock.Constraints.MinHeight := 128;
    FBottomDock.BevelOuter := bvNone;
    FBottomDock.BevelInner := bvNone;
    FBottomDock.Caption := '';
    FBottomDock.Color := CL_UI_PANEL_BG;
    FBottomDock.ParentBackground := False;
    FBottomDock.ParentColor := False;

    // Event Log docked right inside Bottom Dock
    FEventLog := TFrameEventLog.Create(Self);
    FEventLog.Parent := FBottomDock;
    FEventLog.Align := alRight;
    FEventLog.OnEntryClick := @HandleEventLogEntryClick;

    FSplitBottom := TSplitter.Create(Self);
    FSplitBottom.Parent := FBottomDock;
    FSplitBottom.Align := alRight;
    FSplitBottom.Width := 4;
    FSplitBottom.MinSize := 240;
    ConfigureSplitter(FSplitBottom);

    // TAChart Telemetry fills left side of Bottom Dock
    FTelemetry := TFrameTelemetry.Create(Self);
    FTelemetry.Parent := FBottomDock;
    FTelemetry.Align := alClient;

    // Horizontal splitter separating P&ID viewport and Bottom Dock
    FSplitHorizontal := TSplitter.Create(Self);
    FSplitHorizontal.Parent := FWorkArea;
    FSplitHorizontal.Align := alBottom;
    FSplitHorizontal.Height := 4;
    FSplitHorizontal.MinSize := 128;
    ConfigureSplitter(FSplitHorizontal);

    // Zero-flicker BGRABitmap P&ID Viewport fills remaining center canvas
    FViewport := TScadaViewport.Create(Self);
    FViewport.Parent := FWorkArea;
    FViewport.Align := alClient;

    // Master 30 FPS UI/Render timer (started once bootstrapped)
    FRenderTimer := TTimer.Create(Self);
    FRenderTimer.Enabled := False;
    FRenderTimer.Interval := 33;
    FRenderTimer.OnTimer := @OnRenderTimerTick;
  finally
    EnableAutoSizing;
  end;
end;

procedure TMainForm.BootstrapSubsystems;
var
  Loader: TScenarioLoader;
begin
  // 1. Load persistent application settings
  FAppConfig := TAppConfigManager.Create;
  FAppConfig.LoadFromFile;
  FSettings := FAppConfig.Settings;
  FUIThrottleMs := QWord(EnsureRange(FSettings.UIThrottleIntervalMs, 50, 1000));

  // Restore preferred window geometry safely within screen bounds
  if (FSettings.WindowWidth >= Constraints.MinWidth) and
     (FSettings.WindowHeight >= Constraints.MinHeight) then
  begin
    Width := Min(FSettings.WindowWidth, Screen.WorkAreaWidth);
    Height := Min(FSettings.WindowHeight, Screen.WorkAreaHeight);
  end;
  if FSettings.StartMaximized then
    WindowState := wsMaximized;

  // 2. Load JSON refinery scenario definitions (units, layout, contracts, events)
  Loader := TScenarioLoader.Create;
  try
    if not Loader.LoadAll(FSettings.ConfigDir, FScenario) then
      MessageDlg(APP_TITLE,
        'Warning: Failed to load scenario data (' + Loader.LastError + '). Using fallback defaults.',
        mtWarning, [mbOK], 0);
  finally
    Loader.Free;
  end;

  // 3. Initialize core lock-free/thread-safe data channels & SQLite database
  FCommandQueue := TCommandQueue.Create;
  FSnapshotStore := TStateSnapshotStore.Create(FSettings.TelemetryBufferSize);

  FDatabase := TDatabaseManager.Create(FSettings.DatabaseFile, FSettings.BaseDir);
  FDatabase.Connect;

  FSaveLoad := TSaveLoadManager.Create(FDatabase);

  // 4. Create simulation engine & background fixed-timestep worker thread
  FSimEngine := TSimEngine.Create(FCommandQueue, FSnapshotStore);
  FSimThread := TSimThread.Create(FSimEngine, FSettings.FixedTimestepMs, True);

  // 5. Initialize BASS 2.4 audio engine (graceful fallback if no audio device)
  FAudio := TAudioManager.Create;
  FAudio.Initialize(FSettings, Handle);

  // 6. Initialize 4-layer BGRABitmap P&ID renderer
  FRenderer := TCanvasRenderer.Create;
  FRenderer.SetScenarioData(FScenario);
  FRenderer.SetAntiAliasing(FSettings.EnableAntiAliasing);
  FRenderer.SetOverlayMode(FSettings.DefaultOverlayMode);

  // 7. Wire centralized input controller
  FInputCtrl := TInputController.Create(FCommandQueue, FSimThread, FRenderer, FAudio);
  FInputCtrl.Configure(FSettings.MaxTimeScale, FSettings.ESDConfirmHoldMs);
  FInputCtrl.OnUnitSelected := @HandleUnitSelected;
  FInputCtrl.OnHoverChanged := @HandleHoverChanged;
  FInputCtrl.OnOverlayChanged := @HandleOverlayChanged;
  FInputCtrl.OnESDProgress := @HandleESDProgress;
  FInputCtrl.OnQuickSaveRequest := @HandleQuickSaveClick;
  FInputCtrl.OnQuickLoadRequest := @HandleQuickLoadClick;
  FInputCtrl.OnMuteToggled := @HandleMuteToggle;

  // 8. Bind UI frames & viewport
  FViewport.Bind(FRenderer, FInputCtrl);
  FHeader.BindController(FInputCtrl);
  FHeader.SetOverlayMode(FSettings.DefaultOverlayMode);
  FHeader.SetMuted(FAudio.Muted);

  FInspector.BindController(FInputCtrl);
  FInspector.SetUnitSpecs(FScenario.Units);

  FTelemetry.BindStore(FSnapshotStore, FSettings.TelemetryRefreshFPS);
  FEventLog.BindStore(FSnapshotStore);

  // 9. Initialize simulation state and launch background worker thread
  LoadInitialOrDefaultState;
  ConfigureRenderTimer;
  FSimThread.StartSimulation;
  FAudio.StartAmbient;

  FBootstrapped := True;
end;

procedure TMainForm.ApplyAllDPI(ANewDPI: Integer);
var
  TargetDPI: Integer;
begin
  if ANewDPI > 0 then
    TargetDPI := ANewDPI
  else
    TargetDPI := GetControlDPI(Self);

  FDpi.UpdateForControl(Self);
  FHeader.ApplyDPI(TargetDPI);
  FInspector.ApplyDPI(TargetDPI);
  FTelemetry.ApplyDPI(TargetDPI);
  FEventLog.ApplyDPI(TargetDPI);
  FBottomDock.Height := ScaleDPI(TELEMETRY_BASE_HEIGHT, TargetDPI);
end;

procedure TMainForm.ConfigureRenderTimer;
var
  TargetFPS: Integer;
begin
  TargetFPS := EnsureRange(FSettings.TargetRenderFPS, 15, 60);
  FRenderTimer.Interval := Max(16, Round(1000.0 / TargetFPS));
end;

procedure TMainForm.StartNewShift;
begin
  FSimThread.LockStep;
  try
    FSimEngine.InitializeNewGame(FScenario, FSettings);
  finally
    FSimThread.UnlockStep;
  end;

  FLastEndStateHandled := gsRunning;
  FInputCtrl.ResetState;
  FRenderer.ResetVisuals;
  FInspector.SelectUnit(-1);
  FTelemetry.SelectUnit(-1);
  FTelemetry.ClearChart;
  FEventLog.ReloadAllLogs;
  FForceUIRefresh := True;
end;

procedure TMainForm.LoadInitialOrDefaultState;
var
  LoadedSnap: TSimStateSnapshot;
begin
  // Resume latest autosave if present; otherwise start a fresh shift
  if (FSaveLoad <> nil) and FSaveLoad.SlotExists(SLOT_NAME_AUTOSAVE) and
     FSaveLoad.LoadGame(SLOT_NAME_AUTOSAVE, FScenario, LoadedSnap, FSnapshotStore) then
  begin
    ApplyLoadedSnapshot(LoadedSnap, 'Resumed latest autosave session.');
    Exit;
  end;

  StartNewShift;
end;

procedure TMainForm.ApplyLoadedSnapshot(const ASnapshot: TSimStateSnapshot;
  const ALogMsg: string);
begin
  FSimThread.LockStep;
  try
    FSimEngine.LoadFromSnapshot(FScenario, FSettings, ASnapshot);
    if ALogMsg <> '' then
      FSnapshotStore.AppendLog(ASnapshot.SimSecondsOfDay, lsOk, ALogMsg);
  finally
    FSimThread.UnlockStep;
  end;

  FLastEndStateHandled := gsRunning;
  FInputCtrl.ResetState;
  FRenderer.ResetVisuals;
  FInspector.SelectUnit(-1);
  FTelemetry.SelectUnit(-1);
  FTelemetry.ClearChart;
  FEventLog.ReloadAllLogs;
  FForceUIRefresh := True;
end;

procedure TMainForm.FormShow(Sender: TObject);
begin
  if not FBootstrapped then
    Exit;

  ApplyAllDPI;
  if (FViewport.ClientWidth > 0) and (FViewport.ClientHeight > 0) then
    FRenderer.Resize(FViewport.ClientWidth, FViewport.ClientHeight);

  FLastFrameMs := GetTickCount64;
  FRenderTimer.Enabled := True;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
  FShuttingDown := True;
  if FRenderTimer <> nil then
    FRenderTimer.Enabled := False;

  // Persist current window dimensions & audio settings cleanly before closing
  if FAppConfig <> nil then
  begin
    FSettings.StartMaximized := WindowState = wsMaximized;
    if WindowState = wsNormal then
    begin
      FSettings.WindowWidth := Width;
      FSettings.WindowHeight := Height;
    end;
    FAppConfig.Settings := FSettings;
    FAppConfig.SaveToFile;
  end;

  // Perform final graceful autosave if shift is still active
  if (FSimEngine <> nil) and (FSaveLoad <> nil) and
     (FSimEngine.GameState in [gsRunning, gsPaused, gsESD]) then
    PerformAutoSave;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  FShuttingDown := True;
  if FRenderTimer <> nil then
    FRenderTimer.Enabled := False;

  // Terminate worker thread cleanly before releasing shared engine/store memory
  if FSimThread <> nil then
    FSimThread.StopAndWait;

  if FAudio <> nil then
    FAudio.Shutdown;

  FreeAndNil(FInputCtrl);
  FreeAndNil(FRenderer);
  FreeAndNil(FAudio);
  FreeAndNil(FSimThread);
  FreeAndNil(FSimEngine);
  FreeAndNil(FSaveLoad);

  if FDatabase <> nil then
    FDatabase.Disconnect;
  FreeAndNil(FDatabase);

  FreeAndNil(FCommandQueue);
  FreeAndNil(FSnapshotStore);
  FreeAndNil(FAppConfig);
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if FShuttingDown or (FInputCtrl = nil) then
    Exit;

  if FInputCtrl.HandleKeyDown(Key, Shift, FLastSnapshot) then
    FForceUIRefresh := True;
end;

procedure TMainForm.mnAboutClick( Sender: TObject) ;
begin

  FormAbout.ShowModal;

end;

procedure TMainForm.PerformQuickSave;
begin
  if (FSimEngine = nil) or (FSaveLoad = nil) then
    Exit;

  FSimEngine.CopyCurrentSnapshot(FSaveScratchSnap);
  if FSaveLoad.QuickSave(FSaveScratchSnap, FSettings.Difficulty, FSnapshotStore) then
    FSnapshotStore.AppendLog(FSaveScratchSnap.SimSecondsOfDay, lsOk,
      Format('Session saved to QuickSave slot (Day %d).', [FSaveScratchSnap.SimDay]))
  else
    FSnapshotStore.AppendLog(FSaveScratchSnap.SimSecondsOfDay, lsAlert,
      'QuickSave failed: ' + FSaveLoad.LastError);

  FForceUIRefresh := True;
end;

procedure TMainForm.PerformQuickLoad;
begin
  if (FSimEngine = nil) or (FSaveLoad = nil) then
    Exit;

  if FSaveLoad.QuickLoad(FScenario, FSaveScratchSnap, FSnapshotStore) then
    ApplyLoadedSnapshot(FSaveScratchSnap,
      Format('Loaded QuickSave slot (Day %d, %s).',
        [FSaveScratchSnap.SimDay, string(FormatSimClock(FSaveScratchSnap.SimSecondsOfDay))]))
  else
    FSnapshotStore.AppendLog(FLastSnapshot.SimSecondsOfDay, lsAlert,
      'QuickLoad unavailable: ' + FSaveLoad.LastError);
end;

procedure TMainForm.PerformAutoSave;
begin
  if (FSimEngine = nil) or (FSaveLoad = nil) then
    Exit;

  FSimEngine.CopyCurrentSnapshot(FSaveScratchSnap);
  if FSaveLoad.SaveGame(SLOT_NAME_AUTOSAVE, FSaveScratchSnap,
       FSettings.Difficulty, FSnapshotStore) then
    FSnapshotStore.AppendLog(FSaveScratchSnap.SimSecondsOfDay, lsInfo,
      Format('AutoSave completed (Day %d).', [FSaveScratchSnap.SimDay]));
end;

procedure TMainForm.HandleTerminalGameState(AState: TGameState);
var
  Days: Integer;
  FinalCash, AvgHSE, Eff: Double;
  RankTier: TShortCode;
  ScoreEntry: THighScoreEntry;
  Title, Summary: string;
  DlgRes: TModalResult;
begin
  if FAudio <> nil then
    FAudio.StopAllAlarms;

  FSimEngine.GetSessionKPI(Days, FinalCash, AvgHSE, Eff, RankTier);
  if FDatabase <> nil then
  begin
    ScoreEntry := Default(THighScoreEntry);
    ScoreEntry.OperatorName := 'Operator';
    ScoreEntry.DaysSurvived := Days;
    ScoreEntry.FinalCashUSD := FinalCash;
    ScoreEntry.AvgHSEScore := AvgHSE;
    ScoreEntry.EfficiencyScore := Eff;
    ScoreEntry.RankTier := RankTier;
    FDatabase.InsertHighScore(ScoreEntry);
  end;

  case AState of
    gsWon:
      Title := 'CAMPAIGN COMPLETE — ALL CONTRACTS FULFILLED';
    gsLostExplosion:
      Title := 'CATASTROPHIC FAILURE — ADU-101 VESSEL RUPTURE';
    gsLostHSE:
      Title := 'REGULATORY SHUTDOWN — HSE LICENSE REVOKED';
    gsLostBankrupt:
      Title := 'INSOLVENCY — CREDIT LIMIT EXCEEDED';
  else
    Exit;
  end;

  Summary := Format(
    '%s' + LineEnding + LineEnding +
    'Days Survived : %d' + LineEnding +
    'Final Cash    : $%.0n' + LineEnding +
    'Average HSE   : %.1f%%' + LineEnding +
    'Efficiency    : %.1f%%' + LineEnding +
    'Operator Rank : %s' + LineEnding + LineEnding +
    'Start a new refinery shift now?',
    [Title, Days, FinalCash, AvgHSE, Eff, string(RankTier)]);

  DlgRes := MessageDlg(APP_TITLE, Summary, mtInformation, [mbYes, mbNo], 0);
  if DlgRes = mrYes then
    StartNewShift;
end;

procedure TMainForm.OnRenderTimerTick(Sender: TObject);
var
  NowMs: QWord;
  DeltaSec: Single;
  SoundMask: LongWord;
  NeedUIRefresh, IsSimPaused: Boolean;
begin
  if FShuttingDown or (not FBootstrapped) then
    Exit;

  NowMs := GetTickCount64;
  if NowMs >= FLastFrameMs then
    DeltaSec := EnsureRange((NowMs - FLastFrameMs) * 0.001, 0.001, 0.1)
  else
    DeltaSec := 0.033;
  FLastFrameMs := NowMs;

  // 1. Copy latest published snapshot into preallocated member buffer (zero alloc)
  FSnapshotStore.ReadSnapshot(FLastSnapshot);

  // 2. Advance hold-to-confirm ESD safety guard
  if FInputCtrl.UpdateESDHold(FLastSnapshot) then
    FForceUIRefresh := True;

  // 3. Synchronize audio SFX/alarms and handle background autosave trigger
  SoundMask := FSimEngine.ConsumePendingSoundMask;
  if SoundMask <> 0 then
    FAudio.ProcessSoundMask(SoundMask);

  IsSimPaused := (FLastSnapshot.TimeScale <= TIME_SCALE_PAUSED) or
                 (not (FLastSnapshot.GameState in [gsRunning, gsESD]));
  FAudio.UpdateAlarmState(FLastSnapshot.GlobalAlarm, IsSimPaused);

  if FSimEngine.ConsumePendingAutoSave then
    PerformAutoSave;

  // 4. Composite all 4 BGRABitmap P&ID layers at 30 FPS and trigger opaque paint
  if (FViewport.ClientWidth > 0) and (FViewport.ClientHeight > 0) then
  begin
    FRenderer.RenderFrame(
      FViewport.ClientWidth, FViewport.ClientHeight, DeltaSec, FLastSnapshot);
    FViewport.Invalidate;
  end;

  // 5. Refresh docked LCL SCADA frames at configured UI throttle rate
  NeedUIRefresh := FForceUIRefresh or
                   (NowMs < FLastUIRefreshMs) or
                   ((NowMs - FLastUIRefreshMs) >= FUIThrottleMs);

  if NeedUIRefresh then
  begin
    FForceUIRefresh := False;
    FLastUIRefreshMs := NowMs;

    FHeader.UpdateFromSnapshot(FLastSnapshot);
    FInspector.UpdateFromSnapshot(FLastSnapshot);
    FTelemetry.UpdateFromSnapshot(FLastSnapshot, False);
    FEventLog.UpdateFromSnapshot(FLastSnapshot, False);
  end;

  // 6. Trigger session KPI summary once when entering a terminal game state
  if (FLastSnapshot.GameState in [gsWon, gsLostExplosion, gsLostHSE, gsLostBankrupt]) and
     (FLastSnapshot.GameState <> FLastEndStateHandled) then
  begin
    FLastEndStateHandled := FLastSnapshot.GameState;
    HandleTerminalGameState(FLastSnapshot.GameState);
  end;
end;

procedure TMainForm.HandleUnitSelected(Sender: TObject; AUnitIndex: Integer;
  const AUnitID: TShortID);
begin
  FInspector.SelectUnit(AUnitIndex);
  FTelemetry.SelectUnit(AUnitIndex);
  FTelemetry.UpdateFromSnapshot(FLastSnapshot, True);
  FForceUIRefresh := True;
end;

procedure TMainForm.HandleHoverChanged(Sender: TObject);
begin
  // Viewport refreshes on next 30 FPS tick; no extra LCL work needed
end;

procedure TMainForm.HandleOverlayChanged(Sender: TObject;
  ANewMode: TOverlayMode);
begin
  FHeader.SetOverlayMode(ANewMode);
  FForceUIRefresh := True;
end;

procedure TMainForm.HandleESDProgress(Sender: TObject; AProgress: Single;
  AIsHolding: Boolean);
begin
  FHeader.SetESDProgress(AProgress, AIsHolding);
end;

procedure TMainForm.HandleQuickSaveClick(Sender: TObject);
begin
  PerformQuickSave;
end;

procedure TMainForm.HandleQuickLoadClick(Sender: TObject);
begin
  PerformQuickLoad;
end;

procedure TMainForm.HandleMuteToggle(Sender: TObject);
begin
  if FAudio = nil then
    Exit;

  // When triggered from header button (not keyboard M which already toggled)
  if Sender = FHeader then
  begin
    FAudio.Muted := not FAudio.Muted;
    if not FAudio.Muted then
      FAudio.PlaySound(sidUIClick);
  end;
  FHeader.SetMuted(FAudio.Muted);
end;

procedure TMainForm.HandleSettingsClick(Sender: TObject);
var
  Msg: string;
  Res: TModalResult;
begin
  Msg := Format(
    'SCADA Runtime Options:' + LineEnding +
    '  Anti-Aliasing     : %s' + LineEnding +
    '  Random Incidents  : %s' + LineEnding +
    '  Perf HUD (F3)     : %s' + LineEnding +
    '  Render Target     : %d FPS' + LineEnding + LineEnding +
    'Click [Yes] to toggle Anti-Aliasing, [No] to toggle Perf HUD, or [Cancel] to close.',
    [BoolToStr(FSettings.EnableAntiAliasing, 'ON', 'OFF'),
     BoolToStr(FSettings.EnableRandomEvents, 'ON', 'OFF'),
     BoolToStr(FRenderer.ShowPerfOverlay, 'ON', 'OFF'),
     FSettings.TargetRenderFPS]);

  Res := MessageDlg(APP_TITLE + ' — Settings', Msg, mtConfirmation,
    [mbYes, mbNo, mbCancel], 0);

  if Res = mrYes then
  begin
    FSettings.EnableAntiAliasing := not FSettings.EnableAntiAliasing;
    FRenderer.SetAntiAliasing(FSettings.EnableAntiAliasing);
    FAppConfig.Settings := FSettings;
    FAppConfig.SaveToFile;
  end
  else if Res = mrNo then
    FRenderer.ShowPerfOverlay := not FRenderer.ShowPerfOverlay;
end;

procedure TMainForm.HandleEventLogEntryClick(Sender: TObject;
  const AEntry: TEventLogEntry);
var
  I: Integer;
  MsgUpper: string;
begin
  // Auto-select any unit mentioned in the clicked log entry for fast troubleshooting
  MsgUpper := UpperCase(string(AEntry.MessageText));
  for I := 0 to FLastSnapshot.UnitCount - 1 do
  begin
    if (FLastSnapshot.Units[I].UnitID <> '') and
       (Pos(UpperCase(string(FLastSnapshot.Units[I].UnitID)), MsgUpper) > 0) then
    begin
      FInputCtrl.SelectUnit(I, FLastSnapshot, True);
      Exit;
    end;
  end;
end;

end.
