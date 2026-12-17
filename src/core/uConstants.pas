unit uConstants;

{$mode objfpc}{$H+}

interface

const
  // ===========================================================================
  // APPLICATION METADATA
  // ===========================================================================
  APP_TITLE            = 'FRACTIONATE: Refinery Operations';
  APP_SHORT_TITLE      = 'FRACTIONATE:';
  APP_SUBTITLE         = 'REFINERY OPERATIONS | V1.0.4';
  APP_VERSION          = '1.0.4';

  // ===========================================================================
  // RELATIVE ASSET PATHS (Resolved against ExtractFilePath(ParamStr(0)))
  // ===========================================================================
  PATH_CONFIG_DIR      = 'asset\config\';
  PATH_DATA_DIR        = 'asset\data\';
  PATH_AUDIO_DIR       = 'asset\audio\';

  FILE_SETTINGS_INI    = 'asset\config\settings.ini';
  FILE_UNITS_SPEC      = 'asset\config\units_spec.json';
  FILE_REFINERY_LAYOUT = 'asset\config\refinery_layout.json';
  FILE_CONTRACTS_MVP   = 'asset\config\contracts_mvp.json';
  FILE_RANDOM_EVENTS   = 'asset\config\random_events.json';
  FILE_DATABASE        = 'asset\data\fractionate.db';

  // Audio asset filenames
  SFX_AMBIENT_REFINERY = 'ambient_refinery.mp3';
  SFX_ALARM_WARNING    = 'alarm_warning.mp3';
  SFX_ALARM_CRITICAL   = 'alarm_critical.mp3';
  SFX_ESD_SHUTDOWN     = 'esd_shutdown.mp3';
  SFX_PUMP_CAVITATION  = 'pump_cavitation.mp3';
  SFX_VALVE_ADJUST     = 'valve_adjust.mp3';
  SFX_UI_CLICK         = 'ui_click.mp3';

  // ===========================================================================
  // SIMULATION TIMING & BUFFER CAPACITY (Optimized for Win32 Fixed Memory)
  // ===========================================================================
  DEFAULT_FIXED_TIMESTEP_MS = 100;    // 10 simulation ticks per real second
  SIM_SECONDS_PER_TICK_1X   = 6;      // 1 real second = 1 sim minute at 1x speed
  SECONDS_PER_HOUR          = 3600;
  SECONDS_PER_DAY           = 86400;

  TIME_SCALE_PAUSED         = 0;
  TIME_SCALE_1X             = 1;
  TIME_SCALE_2X             = 2;
  TIME_SCALE_4X             = 4;

  MAX_UNITS                 = 32;     // Upper bound for fixed-size snapshot arrays
  MAX_PIPES                 = 32;
  MAX_ACTIVE_EVENTS         = 16;
  MAX_PARTICLES             = 160;
  MAX_COMMAND_QUEUE         = 128;
  MAX_EVENT_LOGS            = 200;
  DEFAULT_TELEMETRY_SAMPLES = 240;    // Ring buffer length for TAChart

  // ===========================================================================
  // RENDERING & UI THROTTLING CONSTANTS
  // ===========================================================================
  VIRTUAL_CANVAS_WIDTH      = 1000;
  VIRTUAL_CANVAS_HEIGHT     = 520;
  CANVAS_GRID_SIZE          = 20;

  DEFAULT_RENDER_FPS        = 30;
  DEFAULT_TELEMETRY_FPS     = 5;
  DEFAULT_UI_THROTTLE_MS    = 150;    // Balanced ~6.6 Hz LCL readout responsiveness
  UI_INPUT_DEBOUNCE_MS      = 200;
  ESD_CONFIRM_HOLD_MS       = 1500;

  // ===========================================================================
  // STANDARD REFINERY UNIT IDENTIFIERS
  // ===========================================================================
  UNIT_ID_CRUDE_TANK        = 'T-101';
  UNIT_ID_PREHEATER         = 'E-101';
  UNIT_ID_FURNACE           = 'F-101';
  UNIT_ID_ADU_COLUMN        = 'ADU-101';
  UNIT_ID_CONDENSER         = 'C-101';
  UNIT_ID_FLARE_STACK       = 'FL-01';
  UNIT_ID_VALVE_LPG         = 'V-101';
  UNIT_ID_PUMP_NAPHTHA      = 'P-101A';
  UNIT_ID_PUMP_REFLUX       = 'P-102';
  UNIT_ID_VALVE_DIESEL      = 'V-103';
  UNIT_ID_PUMP_RESIDUE      = 'P-103';
  UNIT_ID_TANK_LPG          = 'T-201';
  UNIT_ID_TANK_NAPHTHA      = 'T-202';
  UNIT_ID_TANK_AVTUR        = 'T-203';
  UNIT_ID_TANK_DIESEL       = 'T-204';
  UNIT_ID_TANK_RESIDUE      = 'T-205';

  // ===========================================================================
  // THERMODYNAMICS & PROCESS SAFETY THRESHOLDS
  // ===========================================================================
  AMBIENT_TEMP_C            = 28.0;
  AMBIENT_PRESSURE_BAR      = 1.0;

  // Atmospheric Distillation Unit (ADU-101) fraction cut points (Celsius)
  CUTPOINT_LPG_C            = 65.0;
  CUTPOINT_NAPHTHA_C        = 110.0;
  CUTPOINT_AVTUR_C          = 180.0;
  CUTPOINT_DIESEL_C         = 260.0;
  CUTPOINT_RESIDUE_C        = 340.0;

  // Furnace operating envelope (Celsius)
  FURNACE_MIN_TEMP_C        = 280.0;
  FURNACE_NOMINAL_TEMP_C    = 345.0;
  FURNACE_COKING_TEMP_C     = 385.0;
  FURNACE_MAX_TEMP_C        = 410.0;

  // Column pressure limits (Bar) — widened Critical->Rupture margin for ESD reaction
  ADU_NOMINAL_PRESSURE_BAR  = 2.8;
  ADU_WARNING_PRESSURE_BAR  = 3.5;
  ADU_CRITICAL_PRESSURE_BAR = 4.1;
  ADU_RUPTURE_PRESSURE_BAR  = 4.8;

  // Tank & pump operational limits (%)
  TANK_CAVITATION_LEVEL_PCT = 10.0;
  TANK_HIGH_WARNING_PCT     = 80.0;
  TANK_OVERFILL_LIMIT_PCT   = 98.0;
  UNIT_HEALTH_WARNING_PCT   = 60.0;
  UNIT_HEALTH_CRITICAL_PCT  = 30.0;

  // Flare stack thresholds (Ton/hr)
  FLARE_NOMINAL_TON_HR      = 1.2;
  FLARE_HSE_WARNING_TON_HR  = 3.0;
  FLARE_MAX_TON_HR          = 15.0;

  // ===========================================================================
  // ECONOMY, MAINTENANCE & HSE CONSTANTS
  // ===========================================================================
  INITIAL_CASH_USD          = 750000.0;
  BANKRUPTCY_LIMIT_USD      = -250000.0;
  CRUDE_OIL_COST_PER_BBL    = 58.0;
  OFFSPEC_DISCOUNT_MULT     = 0.45;
  ESD_RESTART_PENALTY_USD   = 85000.0;
  MAINTENANCE_DURATION_SEC  = 5400;   // 1.5 simulated hours per dispatch

  HSE_SCORE_MAX             = 100.0;
  HSE_SCORE_OPTIMAL         = 90.0;
  HSE_SCORE_WARNING         = 70.0;
  HSE_SCORE_CRITICAL        = 35.0;
  HSE_RECOVERY_PER_HR       = 0.50;   // Zero-incident streak recovery rate

  // ===========================================================================
  // AUDIO DEFAULTS
  // ===========================================================================
  DEFAULT_AUDIO_SAMPLE_RATE = 44100;
  DEFAULT_MASTER_VOLUME     = 0.85;
  DEFAULT_AMBIENT_VOLUME    = 0.45;
  DEFAULT_SFX_VOLUME        = 0.75;
  DEFAULT_ALARM_VOLUME      = 0.75;

implementation

end.
