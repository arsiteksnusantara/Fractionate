unit uAudioManager;

{$mode objfpc}{$H+}

interface

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ENDIF}
  SysUtils, Math, bass, uConstants, uTypes;

type
  { Low-latency Win32 audio manager built on BASS 2.4 (bass.dll).
    Preloads short SFX/alarms as memory samples (HSAMPLE) for zero-disk-I/O
    polyphonic playback, streams looping refinery ambience (HSTREAM) with
    smooth attribute sliding, and applies per-sound cooldown throttling. }
  TAudioManager = class
  private
    FInitialized: Boolean;
    FEnabled: Boolean;
    FMuted: Boolean;
    FSampleRate: Integer;
    FAudioDir: string;

    FMasterVolume: Single;
    FAmbientVolume: Single;
    FSFXVolume: Single;
    FAlarmVolume: Single;

    FAmbientStream: HSTREAM;
    FSamples: array[TSoundId] of HSAMPLE;
    FLastPlayMs: array[TSoundId] of QWord;
    FCooldownMs: array[TSoundId] of QWord;

    FAlarmLoopChan: HCHANNEL;
    FCurrentAlarmLevel: TAlarmLevel;
    FLastError: string;

    procedure InitDefaultCooldowns;
    function GetSoundFileName(ASound: TSoundId): string;
    function GetCategoryVolume(ASound: TSoundId): Single; inline;
    function EffectiveVolume(ACategoryVol: Single): Single; inline;
    function LoadSampleFile(const AFullPath: string; AMaxVoices: DWORD;
      ALoop: Boolean): HSAMPLE;
    function LoadStreamFile(const AFullPath: string; ALoop: Boolean): HSTREAM;
    procedure PreloadAssets;
    procedure UnloadAssets;
    procedure ApplyLiveChannelVolumes;
  public
    constructor Create;
    destructor Destroy; override;

    { Initializes BASS device and preloads WAV assets from ASettings.AudioDir.
      Degrades gracefully without raising exceptions if audio device or files
      are unavailable. }
    function Initialize(const ASettings: TAppSettings;
      AWindowHandle: PtrUInt = 0): Boolean;

    { Releases all BASS handles and frees the BASS engine. }
    procedure Shutdown;

    { Updates audio enablement and volume levels at runtime. }
    procedure ApplySettings(const ASettings: TAppSettings);

    { Ambient refinery hum loop control. }
    procedure StartAmbient;
    procedure StopAmbient;
    procedure PauseAmbient(APaused: Boolean);

    { Plays a preloaded sound effect respecting per-sound anti-spam cooldowns. }
    procedure PlaySound(ASound: TSoundId; AForce: Boolean = False);

    { Processes the atomic bitmask produced by TSimEngine.ConsumePendingSoundMask. }
    procedure ProcessSoundMask(AMask: LongWord);

    { Synchronizes continuous alarm audio & ambient ducking with global alarm state. }
    procedure UpdateAlarmState(AAlarmLevel: TAlarmLevel;
      AIsPaused: Boolean = False);
    procedure StopAllAlarms;

    { Real-time mixer controls. }
    procedure SetMuted(AMuted: Boolean);
    procedure SetMasterVolume(AVol: Single);
    procedure SetAmbientVolume(AVol: Single);
    procedure SetSFXVolume(AVol: Single);
    procedure SetAlarmVolume(AVol: Single);

    property Initialized: Boolean read FInitialized;
    property Enabled: Boolean read FEnabled;
    property Muted: Boolean read FMuted write SetMuted;
    property MasterVolume: Single read FMasterVolume write SetMasterVolume;
    property AmbientVolume: Single read FAmbientVolume write SetAmbientVolume;
    property SFXVolume: Single read FSFXVolume write SetSFXVolume;
    property AlarmVolume: Single read FAlarmVolume write SetAlarmVolume;
    property LastError: string read FLastError;
  end;

implementation

{ TAudioManager }

constructor TAudioManager.Create;
begin
  inherited Create;
  FInitialized := False;
  FEnabled := True;
  FMuted := False;
  FSampleRate := DEFAULT_AUDIO_SAMPLE_RATE;
  FAudioDir := '';

  FMasterVolume := DEFAULT_MASTER_VOLUME;
  FAmbientVolume := DEFAULT_AMBIENT_VOLUME;
  FSFXVolume := DEFAULT_SFX_VOLUME;
  FAlarmVolume := DEFAULT_ALARM_VOLUME;

  FAmbientStream := 0;
  FAlarmLoopChan := 0;
  FCurrentAlarmLevel := alNormal;
  FLastError := '';

  FillChar(FSamples, SizeOf(FSamples), 0);
  FillChar(FLastPlayMs, SizeOf(FLastPlayMs), 0);
  InitDefaultCooldowns;
end;

destructor TAudioManager.Destroy;
begin
  Shutdown;
  inherited Destroy;
end;

procedure TAudioManager.InitDefaultCooldowns;
begin
  FCooldownMs[sidAmbient]       := 0;
  FCooldownMs[sidAlarmWarning]  := 2200;
  FCooldownMs[sidAlarmCritical] := 1400;
  FCooldownMs[sidESD]           := 1000;
  FCooldownMs[sidCavitation]    := 1800;
  FCooldownMs[sidValveAdjust]   := 120;
  FCooldownMs[sidUIClick]       := 45;
end;

function TAudioManager.GetSoundFileName(ASound: TSoundId): string;
begin
  case ASound of
    sidAmbient:       Result := SFX_AMBIENT_REFINERY;
    sidAlarmWarning:  Result := SFX_ALARM_WARNING;
    sidAlarmCritical: Result := SFX_ALARM_CRITICAL;
    sidESD:           Result := SFX_ESD_SHUTDOWN;
    sidCavitation:    Result := SFX_PUMP_CAVITATION;
    sidValveAdjust:   Result := SFX_VALVE_ADJUST;
    sidUIClick:       Result := SFX_UI_CLICK;
  end;
end;

function TAudioManager.GetCategoryVolume(ASound: TSoundId): Single;
begin
  case ASound of
    sidAmbient:
      Result := FAmbientVolume;
    sidAlarmWarning, sidAlarmCritical, sidESD:
      Result := FAlarmVolume;
  else
    Result := FSFXVolume;
  end;
end;

function TAudioManager.EffectiveVolume(ACategoryVol: Single): Single;
begin
  if FMuted or (not FEnabled) then
    Exit(0.0);
  Result := EnsureRange(FMasterVolume * ACategoryVol, 0.0, 1.0);
end;

function TAudioManager.LoadSampleFile(const AFullPath: string;
  AMaxVoices: DWORD; ALoop: Boolean): HSAMPLE;
var
  Flags: DWORD;
  {$IFDEF MSWINDOWS}
  WidePath: UnicodeString;
  {$ELSE}
  AnsiPath: AnsiString;
  {$ENDIF}
begin
  Result := 0;
  if not FileExists(AFullPath) then
    Exit(0);

  Flags := BASS_SAMPLE_OVER_POS;
  if ALoop then
    Flags := Flags or BASS_SAMPLE_LOOP;

  {$IFDEF MSWINDOWS}
  WidePath := UnicodeString(AFullPath);
  Result := BASS_SampleLoad(False, PWideChar(WidePath), 0, 0, AMaxVoices,
    Flags or BASS_UNICODE);
  {$ELSE}
  AnsiPath := AnsiString(AFullPath);
  Result := BASS_SampleLoad(False, PAnsiChar(AnsiPath), 0, 0, AMaxVoices, Flags);
  {$ENDIF}
end;

function TAudioManager.LoadStreamFile(const AFullPath: string;
  ALoop: Boolean): HSTREAM;
var
  Flags: DWORD;
  {$IFDEF MSWINDOWS}
  WidePath: UnicodeString;
  {$ELSE}
  AnsiPath: AnsiString;
  {$ENDIF}
begin
  Result := 0;
  if not FileExists(AFullPath) then
    Exit(0);

  Flags := 0;
  if ALoop then
    Flags := Flags or BASS_SAMPLE_LOOP;

  {$IFDEF MSWINDOWS}
  WidePath := UnicodeString(AFullPath);
  Result := BASS_StreamCreateFile(False, PWideChar(WidePath), 0, 0,
    Flags or BASS_UNICODE);
  {$ELSE}
  AnsiPath := AnsiString(AFullPath);
  Result := BASS_StreamCreateFile(False, PAnsiChar(AnsiPath), 0, 0, Flags);
  {$ENDIF}
end;

procedure TAudioManager.PreloadAssets;
var
  S: TSoundId;
  FullPath: string;
  MaxVoices: DWORD;
begin
  UnloadAssets;

  // Ambient refinery background loop is streamed to keep memory footprint low
  FullPath := FAudioDir + GetSoundFileName(sidAmbient);
  FAmbientStream := LoadStreamFile(FullPath, True);

  // Short alerts and interaction SFX are decoded into RAM for instant playback
  for S := Low(TSoundId) to High(TSoundId) do
  begin
    if S = sidAmbient then
      Continue;

    FullPath := FAudioDir + GetSoundFileName(S);
    if S in [sidUIClick, sidValveAdjust] then
      MaxVoices := 4
    else
      MaxVoices := 2;

    FSamples[S] := LoadSampleFile(FullPath, MaxVoices, False);
  end;
end;

procedure TAudioManager.UnloadAssets;
var
  S: TSoundId;
begin
  StopAllAlarms;

  if FAmbientStream <> 0 then
  begin
    BASS_StreamFree(FAmbientStream);
    FAmbientStream := 0;
  end;

  for S := Low(TSoundId) to High(TSoundId) do
  begin
    if FSamples[S] <> 0 then
    begin
      BASS_SampleFree(FSamples[S]);
      FSamples[S] := 0;
    end;
  end;
end;

procedure TAudioManager.ApplyLiveChannelVolumes;
var
  AmbVol, AlarmVol: Single;
begin
  if not FInitialized then
    Exit;

  AmbVol := EffectiveVolume(FAmbientVolume);
  // Duck ambient bed slightly while critical or ESD alarms are sounding
  if FCurrentAlarmLevel >= alCritical then
    AmbVol := AmbVol * 0.55;

  if FAmbientStream <> 0 then
    BASS_ChannelSlideAttribute(FAmbientStream, BASS_ATTRIB_VOL, AmbVol, 180);

  if (FAlarmLoopChan <> 0) and
     (BASS_ChannelIsActive(FAlarmLoopChan) <> BASS_ACTIVE_STOPPED) then
  begin
    AlarmVol := EffectiveVolume(FAlarmVolume);
    BASS_ChannelSetAttribute(FAlarmLoopChan, BASS_ATTRIB_VOL, AlarmVol);
  end;
end;

function TAudioManager.Initialize(const ASettings: TAppSettings;
  AWindowHandle: PtrUInt): Boolean;
var
  InitOk: BOOL;
begin
  Shutdown;

  FEnabled := ASettings.AudioEnabled;
  FSampleRate := EnsureRange(ASettings.SampleRate, 22050, 96000);
  FMasterVolume := EnsureRange(ASettings.MasterVolume, 0.0, 1.0);
  FAmbientVolume := EnsureRange(ASettings.AmbientVolume, 0.0, 1.0);
  FSFXVolume := EnsureRange(ASettings.SFXVolume, 0.0, 1.0);
  FAlarmVolume := EnsureRange(ASettings.AlarmVolume, 0.0, 1.0);
  FAudioDir := IncludeTrailingPathDelimiter(ASettings.AudioDir);
  FLastError := '';

  if not FEnabled then
    Exit(False);

  try
    // Confirm bass.dll ABI matches BASS 2.4 headers
    if (BASS_GetVersion shr 16) <> BASSVERSION then
    begin
      FLastError := 'Incompatible bass.dll version (expected 2.4).';
      Exit(False);
    end;

    {$IFDEF MSWINDOWS}
    InitOk := BASS_Init(-1, DWORD(FSampleRate), 0, HWND(AWindowHandle), nil);
    {$ELSE}
    InitOk := BASS_Init(-1, DWORD(FSampleRate), 0, Pointer(AWindowHandle), nil);
    {$ENDIF}

    if not InitOk then
    begin
      FLastError := Format('BASS_Init failed (code %d).', [BASS_ErrorGetCode]);
      Exit(False);
    end;

    // Tune buffer length for snappy desktop UI response without underruns
    BASS_SetConfig(BASS_CONFIG_BUFFER, 200);
    BASS_SetConfig(BASS_CONFIG_UPDATEPERIOD, 25);

    FInitialized := True;
    PreloadAssets;
    ApplyLiveChannelVolumes;
    Result := True;
  except
    on E: Exception do
    begin
      FLastError := 'Audio initialization exception: ' + E.Message;
      FInitialized := False;
      Result := False;
    end;
  end;
end;

procedure TAudioManager.Shutdown;
begin
  if not FInitialized then
    Exit;

  UnloadAssets;
  BASS_Free;
  FInitialized := False;
  FCurrentAlarmLevel := alNormal;
end;

procedure TAudioManager.ApplySettings(const ASettings: TAppSettings);
begin
  FEnabled := ASettings.AudioEnabled;
  FMasterVolume := EnsureRange(ASettings.MasterVolume, 0.0, 1.0);
  FAmbientVolume := EnsureRange(ASettings.AmbientVolume, 0.0, 1.0);
  FSFXVolume := EnsureRange(ASettings.SFXVolume, 0.0, 1.0);
  FAlarmVolume := EnsureRange(ASettings.AlarmVolume, 0.0, 1.0);

  if not FEnabled then
  begin
    StopAllAlarms;
    PauseAmbient(True);
  end
  else
  begin
    ApplyLiveChannelVolumes;
    PauseAmbient(False);
  end;
end;

procedure TAudioManager.StartAmbient;
var
  State: DWORD;
begin
  if (not FInitialized) or (not FEnabled) or (FAmbientStream = 0) then
    Exit;

  State := BASS_ChannelIsActive(FAmbientStream);
  if State = BASS_ACTIVE_PLAYING then
    Exit;

  BASS_ChannelSetAttribute(FAmbientStream, BASS_ATTRIB_VOL, 0.0);
  if BASS_ChannelPlay(FAmbientStream, False) then
    BASS_ChannelSlideAttribute(FAmbientStream, BASS_ATTRIB_VOL,
      EffectiveVolume(FAmbientVolume), 600);
end;

procedure TAudioManager.StopAmbient;
begin
  if (not FInitialized) or (FAmbientStream = 0) then
    Exit;
  BASS_ChannelStop(FAmbientStream);
end;

procedure TAudioManager.PauseAmbient(APaused: Boolean);
var
  State: DWORD;
begin
  if (not FInitialized) or (FAmbientStream = 0) then
    Exit;

  State := BASS_ChannelIsActive(FAmbientStream);
  if APaused then
  begin
    if State = BASS_ACTIVE_PLAYING then
      BASS_ChannelPause(FAmbientStream);
  end
  else if FEnabled and (State = BASS_ACTIVE_PAUSED) then
  begin
    BASS_ChannelPlay(FAmbientStream, False);
    ApplyLiveChannelVolumes;
  end;
end;

procedure TAudioManager.PlaySound(ASound: TSoundId; AForce: Boolean);
var
  NowMs: QWord;
  Chan: HCHANNEL;
  Vol: Single;
begin
  if (not FInitialized) or (not FEnabled) or FMuted then
    Exit;

  if ASound = sidAmbient then
  begin
    StartAmbient;
    Exit;
  end;

  if FSamples[ASound] = 0 then
    Exit;

  NowMs := GetTickCount64;
  if (not AForce) and (FCooldownMs[ASound] > 0) and
     (NowMs >= FLastPlayMs[ASound]) and
     ((NowMs - FLastPlayMs[ASound]) < FCooldownMs[ASound]) then
    Exit;

  Vol := EffectiveVolume(GetCategoryVolume(ASound));
  if Vol <= 0.001 then
    Exit;

  Chan := BASS_SampleGetChannel(FSamples[ASound], False);
  if Chan <> 0 then
  begin
    BASS_ChannelSetAttribute(Chan, BASS_ATTRIB_VOL, Vol);
    if BASS_ChannelPlay(Chan, True) then
      FLastPlayMs[ASound] := NowMs;
  end;
end;

procedure TAudioManager.ProcessSoundMask(AMask: LongWord);
var
  S: TSoundId;
begin
  if (AMask = 0) or (not FInitialized) or (not FEnabled) or FMuted then
    Exit;

  // Iterate only over set bits in the sound mask
  for S := Low(TSoundId) to High(TSoundId) do
  begin
    if (AMask and (LongWord(1) shl Ord(S))) <> 0 then
      PlaySound(S, False);
  end;
end;

procedure TAudioManager.UpdateAlarmState(AAlarmLevel: TAlarmLevel;
  AIsPaused: Boolean);
var
  TargetSample: HSAMPLE;
  Vol: Single;
begin
  if not FInitialized then
    Exit;

  if AIsPaused or (not FEnabled) or FMuted then
  begin
    if FAlarmLoopChan <> 0 then
    begin
      BASS_ChannelStop(FAlarmLoopChan);
      FAlarmLoopChan := 0;
    end;
    PauseAmbient(AIsPaused or (not FEnabled));
    FCurrentAlarmLevel := alNormal;
    Exit;
  end;

  if (FAmbientStream <> 0) and
     (BASS_ChannelIsActive(FAmbientStream) = BASS_ACTIVE_PAUSED) then
    PauseAmbient(False);

  if AAlarmLevel = FCurrentAlarmLevel then
    Exit;

  // Stop any active continuous alarm channel before switching severity
  if FAlarmLoopChan <> 0 then
  begin
    BASS_ChannelStop(FAlarmLoopChan);
    FAlarmLoopChan := 0;
  end;

  FCurrentAlarmLevel := AAlarmLevel;
  ApplyLiveChannelVolumes;

  // Maintain repeating siren only while Critical alarm is active
  if AAlarmLevel = alCritical then
  begin
    TargetSample := FSamples[sidAlarmCritical];
    if TargetSample <> 0 then
    begin
      Vol := EffectiveVolume(FAlarmVolume);
      FAlarmLoopChan := BASS_SampleGetChannel(TargetSample, False);
      if FAlarmLoopChan <> 0 then
      begin
        BASS_ChannelFlags(FAlarmLoopChan, BASS_SAMPLE_LOOP, BASS_SAMPLE_LOOP);
        BASS_ChannelSetAttribute(FAlarmLoopChan, BASS_ATTRIB_VOL, Vol);
        BASS_ChannelPlay(FAlarmLoopChan, True);
      end;
    end;
  end;
end;

procedure TAudioManager.StopAllAlarms;
begin
  if not FInitialized then
    Exit;

  if FAlarmLoopChan <> 0 then
  begin
    BASS_ChannelStop(FAlarmLoopChan);
    FAlarmLoopChan := 0;
  end;

  if FSamples[sidAlarmWarning] <> 0 then
    BASS_SampleStop(FSamples[sidAlarmWarning]);
  if FSamples[sidAlarmCritical] <> 0 then
    BASS_SampleStop(FSamples[sidAlarmCritical]);

  FCurrentAlarmLevel := alNormal;
  ApplyLiveChannelVolumes;
end;

procedure TAudioManager.SetMuted(AMuted: Boolean);
begin
  if FMuted = AMuted then
    Exit;
  FMuted := AMuted;
  if FMuted then
    StopAllAlarms;
  ApplyLiveChannelVolumes;
end;

procedure TAudioManager.SetMasterVolume(AVol: Single);
begin
  FMasterVolume := EnsureRange(AVol, 0.0, 1.0);
  ApplyLiveChannelVolumes;
end;

procedure TAudioManager.SetAmbientVolume(AVol: Single);
begin
  FAmbientVolume := EnsureRange(AVol, 0.0, 1.0);
  ApplyLiveChannelVolumes;
end;

procedure TAudioManager.SetSFXVolume(AVol: Single);
begin
  FSFXVolume := EnsureRange(AVol, 0.0, 1.0);
end;

procedure TAudioManager.SetAlarmVolume(AVol: Single);
begin
  FAlarmVolume := EnsureRange(AVol, 0.0, 1.0);
  ApplyLiveChannelVolumes;
end;

end.

