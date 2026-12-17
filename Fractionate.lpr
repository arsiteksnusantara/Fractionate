program Fractionate;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  {$IFDEF HASAMIGA}
  athreads,
  {$ENDIF}
  Interfaces, // LCL widgetset interface (Win32)
  Forms,
  // Core architecture units
  uTypes,
  uConstants,
  uRingBuffer,
  uCommandQueue,
  uStateSnapshot,
  uAppConfig,
  // Simulation engine units
  uSimThread,
  uSimEngine,
  uRefineryUnits,
  uThermodynamics,
  uEventManager,
  uEconomyHSE,
  // BGRABitmap rendering pipeline units
  uCanvasRenderer,
  uStaticLayerCache,
  uDynamicLayer,
  uParticleSystem,
  uOverlayLayer,
  uColorPalette,
  // Audio subsystem units
  bass,
  uAudioManager,
  // Persistence and scenario data units
  uDatabaseManager,
  uScenarioLoader,
  uSaveLoadManager,
  // User interface forms and frames
  uMainForm,
  uFrameHeader,
  uFrameInspector,
  uFrameTelemetry,
  uFrameEventLog,
  uInputController,
  uDpiHelper, UnitAbout;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title:='FRACTIONATE: Refinery Operations';
  Application.Scaled:=True;
  Application.Initialize;
  Application.CreateForm(TMainForm, MainForm);
  Application.CreateForm( TFormAbout, FormAbout) ;
  Application.Run;
end.

