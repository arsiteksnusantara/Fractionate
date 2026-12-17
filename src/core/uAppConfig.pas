unit uAppConfig;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, IniFiles, Math, uConstants, uTypes;

type
  { Manages loading, validating, resolving paths, and persisting settings.ini.
    Uses invariant dot-decimal formatting to guarantee locale independence on
    Win32 systems with comma-decimal regional settings. }
  TAppConfigManager = class
  private
    FSettings: TAppSettings;
    FIniFilePath: string;
    FRawDatabaseFile: string;
    FRawAudioDir: string;
    FRawConfigDir: string;
    FInvariantFmt: TFormatSettings;

    function IsAbsolutePathWin32(const APath: string): Boolean; inline;
    function ResolvePath(const APath: string): string;
    function ReadSingleInv(AIni: TIniFile; const ASection, AKey: string;
      ADefault, AMin, AMax: Single): Single;
    procedure WriteSingleInv(AIni: TIniFile; const ASection, AKey: string;
      AValue: Single);
    procedure ResolveAllPaths;
  public
    constructor Create(const ABaseDir: string = '');
    destructor Destroy; override;

    { Populates FSettings with safe built-in defaults from uConstants. }
    procedure LoadDefaults;

    { Loads settings from settings.ini. If the file does not exist, keeps
      defaults and creates a fresh settings.ini on disk. }
    function LoadFromFile(const AIniPath: string = ''): Boolean;

    { Persists current settings back to settings.ini using buffered I/O. }
    function SaveToFile(const AIniPath: string = ''): Boolean;

    { Helper resolvers for asset files relative to configured directories. }
    function GetConfigFilePath(const AFileName: string): string; inline;
    function GetAudioFilePath(const AFileName: string): string; inline;

    property Settings: TAppSettings read FSettings write FSettings;
    property IniFilePath: string read FIniFilePath;
  end;

implementation

{ TAppConfigManager }

constructor TAppConfigManager.Create(const ABaseDir: string);
begin
  inherited Create;

  // Invariant format ensures '.' is always used for INI floating-point values
  FInvariantFmt := DefaultFormatSettings;
  FInvariantFmt.DecimalSeparator := '.';
  FInvariantFmt.ThousandSeparator := ',';

  if ABaseDir <> '' then
    FSettings.BaseDir := IncludeTrailingPathDelimiter(ABaseDir)
  else
    FSettings.BaseDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));

  FIniFilePath := FSettings.BaseDir + FILE_SETTINGS_INI;
  LoadDefaults;
end;

destructor TAppConfigManager.Destroy;
begin
  inherited Destroy;
end;

function TAppConfigManager.IsAbsolutePathWin32(const APath: string): Boolean;
var
  Len: Integer;
begin
  Len := Length(APath);
  if Len = 0 then
    Exit(False);

  // Matches drive root (C:\...) or UNC network paths (\\server\...)
  Result := ((Len >= 2) and (APath[2] = ':')) or
            ((Len >= 2) and (APath[1] = '\') and (APath[2] = '\'));
end;

function TAppConfigManager.ResolvePath(const APath: string): string;
var
  CleanPath: string;
begin
  CleanPath := Trim(APath);
  if CleanPath = '' then
    Exit(FSettings.BaseDir);

  if IsAbsolutePathWin32(CleanPath) then
    Result := ExpandFileName(CleanPath)
  else
    Result := ExpandFileName(FSettings.BaseDir + CleanPath);
end;

function TAppConfigManager.ReadSingleInv(AIni: TIniFile;
  const ASection, AKey: string; ADefault, AMin, AMax: Single): Single;
var
  RawStr: string;
  Parsed: Single;
begin
  RawStr := Trim(AIni.ReadString(ASection, AKey, ''));
  if (RawStr <> '') and TryStrToFloat(RawStr, Parsed, FInvariantFmt) then
    Result := EnsureRange(Parsed, AMin, AMax)
  else
    Result := EnsureRange(ADefault, AMin, AMax);
end;

procedure TAppConfigManager.WriteSingleInv(AIni: TIniFile;
  const ASection, AKey: string; AValue: Single);
begin
  AIni.WriteString(ASection, AKey,
    FloatToStrF(AValue, ffFixed, 4, 2, FInvariantFmt));
end;

procedure TAppConfigManager.ResolveAllPaths;
begin
  FSettings.DatabaseFile := ResolvePath(FRawDatabaseFile);
  FSettings.AudioDir := IncludeTrailingPathDelimiter(ResolvePath(FRawAudioDir));
  FSettings.ConfigDir := IncludeTrailingPathDelimiter(ResolvePath(FRawConfigDir));
end;

procedure TAppConfigManager.LoadDefaults;
var
  SavedBaseDir: string;
begin
  SavedBaseDir := FSettings.BaseDir;
  FSettings := Default(TAppSettings);
  FSettings.BaseDir := SavedBaseDir;

  // Display defaults
  FSettings.WindowWidth := 1366;
  FSettings.WindowHeight := 768;
  FSettings.StartMaximized := True;
  FSettings.TargetRenderFPS := DEFAULT_RENDER_FPS;
  FSettings.TelemetryRefreshFPS := DEFAULT_TELEMETRY_FPS;
  FSettings.UIThrottleIntervalMs := DEFAULT_UI_THROTTLE_MS;
  FSettings.EnableAntiAliasing := True;
  FSettings.DefaultOverlayMode := omNormal;

  // Simulation defaults
  FSettings.FixedTimestepMs := DEFAULT_FIXED_TIMESTEP_MS;
  FSettings.DefaultTimeScale := TIME_SCALE_1X;
  FSettings.MaxTimeScale := TIME_SCALE_4X;
  FSettings.AutoPauseOnCritical := False;
  FSettings.EnableEventChaining := True;

  // Audio defaults
  FSettings.AudioEnabled := True;
  FSettings.SampleRate := DEFAULT_AUDIO_SAMPLE_RATE;
  FSettings.MasterVolume := DEFAULT_MASTER_VOLUME;
  FSettings.AmbientVolume := DEFAULT_AMBIENT_VOLUME;
  FSettings.SFXVolume := DEFAULT_SFX_VOLUME;
  FSettings.AlarmVolume := DEFAULT_ALARM_VOLUME;

  // Gameplay defaults
  FSettings.Difficulty := 'Normal';
  FSettings.EnableRandomEvents := True;
  FSettings.TelemetryBufferSize := DEFAULT_TELEMETRY_SAMPLES;
  FSettings.ESDConfirmHoldMs := ESD_CONFIRM_HOLD_MS;
  FSettings.AutoSaveIntervalMin := 10;

  // Default relative paths (kept portable for saving back to INI)
  FRawDatabaseFile := FILE_DATABASE;
  FRawAudioDir := PATH_AUDIO_DIR;
  FRawConfigDir := PATH_CONFIG_DIR;

  ResolveAllPaths;
end;

function TAppConfigManager.LoadFromFile(const AIniPath: string): Boolean;
var
  TargetPath: string;
  Ini: TIniFile;
  OverlayInt: Integer;
begin
  if AIniPath <> '' then
    TargetPath := AIniPath
  else
    TargetPath := FIniFilePath;

  FIniFilePath := TargetPath;
  LoadDefaults;

  if not FileExists(TargetPath) then
  begin
    // Auto-generate default settings.ini if missing
    SaveToFile(TargetPath);
    Exit(False);
  end;

  Ini := TIniFile.Create(TargetPath);
  try
    // [Display]
    FSettings.WindowWidth := EnsureRange(
      Ini.ReadInteger('Display', 'WindowWidth', FSettings.WindowWidth), 800, 7680);
    FSettings.WindowHeight := EnsureRange(
      Ini.ReadInteger('Display', 'WindowHeight', FSettings.WindowHeight), 600, 4320);
    FSettings.StartMaximized := Ini.ReadInteger('Display', 'StartMaximized', 1) <> 0;
    FSettings.TargetRenderFPS := EnsureRange(
      Ini.ReadInteger('Display', 'TargetRenderFPS', FSettings.TargetRenderFPS), 15, 120);
    FSettings.TelemetryRefreshFPS := EnsureRange(
      Ini.ReadInteger('Display', 'TelemetryRefreshFPS', FSettings.TelemetryRefreshFPS), 1, 30);
    FSettings.UIThrottleIntervalMs := EnsureRange(
      Ini.ReadInteger('Display', 'UIThrottleIntervalMs', FSettings.UIThrottleIntervalMs), 50, 1000);
    FSettings.EnableAntiAliasing := Ini.ReadInteger('Display', 'EnableAntiAliasing', 1) <> 0;

    OverlayInt := EnsureRange(
      Ini.ReadInteger('Display', 'DefaultOverlayMode', Ord(omNormal)),
      Ord(Low(TOverlayMode)), Ord(High(TOverlayMode)));
    FSettings.DefaultOverlayMode := TOverlayMode(OverlayInt);

    // [Simulation]
    FSettings.FixedTimestepMs := EnsureRange(
      Ini.ReadInteger('Simulation', 'FixedTimestepMs', FSettings.FixedTimestepMs), 20, 500);
    FSettings.MaxTimeScale := EnsureRange(
      Ini.ReadInteger('Simulation', 'MaxTimeScale', FSettings.MaxTimeScale), 1, 8);
    FSettings.DefaultTimeScale := EnsureRange(
      Ini.ReadInteger('Simulation', 'DefaultTimeScale', FSettings.DefaultTimeScale),
      TIME_SCALE_PAUSED, FSettings.MaxTimeScale);
    FSettings.AutoPauseOnCritical :=
      Ini.ReadInteger('Simulation', 'AutoPauseOnCritical', 0) <> 0;
    FSettings.EnableEventChaining :=
      Ini.ReadInteger('Simulation', 'EnableEventChaining', 1) <> 0;

    // [Audio]
    FSettings.AudioEnabled := Ini.ReadInteger('Audio', 'AudioEnabled', 1) <> 0;
    FSettings.SampleRate := EnsureRange(
      Ini.ReadInteger('Audio', 'SampleRate', FSettings.SampleRate), 22050, 96000);
    FSettings.MasterVolume := ReadSingleInv(
      Ini, 'Audio', 'MasterVolume', FSettings.MasterVolume, 0.0, 1.0);
    FSettings.AmbientVolume := ReadSingleInv(
      Ini, 'Audio', 'AmbientVolume', FSettings.AmbientVolume, 0.0, 1.0);
    FSettings.SFXVolume := ReadSingleInv(
      Ini, 'Audio', 'SFXVolume', FSettings.SFXVolume, 0.0, 1.0);
    FSettings.AlarmVolume := ReadSingleInv(
      Ini, 'Audio', 'AlarmVolume', FSettings.AlarmVolume, 0.0, 1.0);

    // [Gameplay]
    FSettings.Difficulty := Copy(
      Trim(Ini.ReadString('Gameplay', 'Difficulty', string(FSettings.Difficulty))),
      1, High(TShortCode));
    if FSettings.Difficulty = '' then
      FSettings.Difficulty := 'Normal';

    FSettings.EnableRandomEvents :=
      Ini.ReadInteger('Gameplay', 'EnableRandomEvents', 1) <> 0;
    FSettings.TelemetryBufferSize := EnsureRange(
      Ini.ReadInteger('Gameplay', 'TelemetryBufferSize', FSettings.TelemetryBufferSize), 32, 2048);
    FSettings.ESDConfirmHoldMs := EnsureRange(
      Ini.ReadInteger('Gameplay', 'ESDConfirmHoldMs', FSettings.ESDConfirmHoldMs), 250, 5000);
    FSettings.AutoSaveIntervalMin := EnsureRange(
      Ini.ReadInteger('Gameplay', 'AutoSaveIntervalMin', FSettings.AutoSaveIntervalMin), 0, 120);

    // [Paths]
    FRawDatabaseFile := Trim(Ini.ReadString('Paths', 'DatabaseFile', FRawDatabaseFile));
    FRawAudioDir := Trim(Ini.ReadString('Paths', 'AudioDir', FRawAudioDir));
    FRawConfigDir := Trim(Ini.ReadString('Paths', 'ConfigDir', FRawConfigDir));

    ResolveAllPaths;
    Result := True;
  finally
    Ini.Free;
  end;
end;

function TAppConfigManager.SaveToFile(const AIniPath: string): Boolean;
var
  TargetPath, DirPath: string;
  Ini: TIniFile;
begin
  if AIniPath <> '' then
    TargetPath := AIniPath
  else
    TargetPath := FIniFilePath;

  DirPath := ExtractFileDir(TargetPath);
  if (DirPath <> '') and (not DirectoryExists(DirPath)) then
    ForceDirectories(DirPath);

  Result := False;
  Ini := TIniFile.Create(TargetPath);
  try
    Ini.CacheUpdates := True;

    // [Display]
    Ini.WriteInteger('Display', 'WindowWidth', FSettings.WindowWidth);
    Ini.WriteInteger('Display', 'WindowHeight', FSettings.WindowHeight);
    Ini.WriteInteger('Display', 'StartMaximized', Ord(FSettings.StartMaximized));
    Ini.WriteInteger('Display', 'TargetRenderFPS', FSettings.TargetRenderFPS);
    Ini.WriteInteger('Display', 'TelemetryRefreshFPS', FSettings.TelemetryRefreshFPS);
    Ini.WriteInteger('Display', 'UIThrottleIntervalMs', FSettings.UIThrottleIntervalMs);
    Ini.WriteInteger('Display', 'EnableAntiAliasing', Ord(FSettings.EnableAntiAliasing));
    Ini.WriteInteger('Display', 'DefaultOverlayMode', Ord(FSettings.DefaultOverlayMode));

    // [Simulation]
    Ini.WriteInteger('Simulation', 'FixedTimestepMs', FSettings.FixedTimestepMs);
    Ini.WriteInteger('Simulation', 'DefaultTimeScale', FSettings.DefaultTimeScale);
    Ini.WriteInteger('Simulation', 'MaxTimeScale', FSettings.MaxTimeScale);
    Ini.WriteInteger('Simulation', 'AutoPauseOnCritical', Ord(FSettings.AutoPauseOnCritical));
    Ini.WriteInteger('Simulation', 'EnableEventChaining', Ord(FSettings.EnableEventChaining));

    // [Audio]
    Ini.WriteInteger('Audio', 'AudioEnabled', Ord(FSettings.AudioEnabled));
    Ini.WriteInteger('Audio', 'SampleRate', FSettings.SampleRate);
    WriteSingleInv(Ini, 'Audio', 'MasterVolume', FSettings.MasterVolume);
    WriteSingleInv(Ini, 'Audio', 'AmbientVolume', FSettings.AmbientVolume);
    WriteSingleInv(Ini, 'Audio', 'SFXVolume', FSettings.SFXVolume);
    WriteSingleInv(Ini, 'Audio', 'AlarmVolume', FSettings.AlarmVolume);

    // [Gameplay]
    Ini.WriteString('Gameplay', 'Difficulty', string(FSettings.Difficulty));
    Ini.WriteInteger('Gameplay', 'EnableRandomEvents', Ord(FSettings.EnableRandomEvents));
    Ini.WriteInteger('Gameplay', 'TelemetryBufferSize', FSettings.TelemetryBufferSize);
    Ini.WriteInteger('Gameplay', 'ESDConfirmHoldMs', FSettings.ESDConfirmHoldMs);
    Ini.WriteInteger('Gameplay', 'AutoSaveIntervalMin', FSettings.AutoSaveIntervalMin);

    // [Paths]
    Ini.WriteString('Paths', 'DatabaseFile', FRawDatabaseFile);
    Ini.WriteString('Paths', 'AudioDir', FRawAudioDir);
    Ini.WriteString('Paths', 'ConfigDir', FRawConfigDir);

    Ini.UpdateFile;
    Result := True;
  finally
    Ini.Free;
  end;
end;

function TAppConfigManager.GetConfigFilePath(const AFileName: string): string;
begin
  Result := FSettings.ConfigDir + AFileName;
end;

function TAppConfigManager.GetAudioFilePath(const AFileName: string): string;
begin
  Result := FSettings.AudioDir + AFileName;
end;

end.

