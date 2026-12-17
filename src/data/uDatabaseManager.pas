unit uDatabaseManager;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, DB, SQLDB, SQLite3Conn, sqlite3dyn,
  uConstants, uTypes;

type
  { Leaderboard / end-of-career score record stored in high_scores table }
  THighScoreEntry = record
    ID: Integer;
    OperatorName: TShortName;
    DaysSurvived: Integer;
    FinalCashUSD: Double;
    AvgHSEScore: Double;
    EfficiencyScore: Double;
    RankTier: TShortCode;
    RecordedAt: TShortCode;
  end;

  THighScoreArray = array of THighScoreEntry;

  { Centralized thread-safe SQLite3 connection and schema manager.
    Explicitly binds the local Win32 (i386) sqlite3.dll next to Fractionate.exe,
    manages transactions, initializes tables/seed data, and provides pooled
    query helpers for persistence units. }
  TDatabaseManager = class
  private
    FConn: TSQLite3Connection;
    FTrans: TSQLTransaction;
    FLock: TCriticalSection;
    FDatabasePath: string;
    FLibraryPath: string;
    FIsConnected: Boolean;
    FLastError: string;

    procedure ApplyConnectionPragmas;
    procedure EnsureSchema;
    procedure EnsureDefaultSeed;
    function QueryScalarInt(const ASQL: string; ADefault: Integer = 0): Integer;
  public
    constructor Create(const ADatabasePath: string; const ABaseDir: string = '');
    destructor Destroy; override;

    { Opens (or creates) the SQLite3 database, applies pragmas, ensures schema
      and default MVP seed data exist. Returns True on success. }
    function Connect: Boolean;
    procedure Disconnect;

    { Thread synchronization primitives for multi-statement transactions. }
    procedure AcquireLock; inline;
    procedure ReleaseLock; inline;

    { Explicit transaction control (caller should hold lock or run on main thread). }
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;

    { Creates a ready-to-use TSQLQuery bound to the active connection/transaction.
      Caller is responsible for freeing the returned TSQLQuery. }
    function CreateQuery: TSQLQuery;

    { Executes a non-returning DDL/DML statement inside the current or implicit transaction. }
    function ExecuteDirect(const ASQL: string): Boolean;

    { High-score persistence helpers. }
    function InsertHighScore(const AEntry: THighScoreEntry): Boolean;
    function GetTopHighScores(ALimit: Integer = 10): THighScoreArray;

    { Slot maintenance helpers. }
    function GetSaveSlotID(const ASlotName: string): Integer;
    function DeleteSaveSlot(const ASlotName: string): Boolean;

    property Connection: TSQLite3Connection read FConn;
    property Transaction: TSQLTransaction read FTrans;
    property DatabasePath: string read FDatabasePath;
    property IsConnected: Boolean read FIsConnected;
    property LastError: string read FLastError;
  end;

implementation

{ TDatabaseManager }

constructor TDatabaseManager.Create(const ADatabasePath: string;
  const ABaseDir: string);
var
  ExeDir: string;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FIsConnected := False;
  FLastError := '';

  if ABaseDir <> '' then
    ExeDir := IncludeTrailingPathDelimiter(ABaseDir)
  else
    ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));

  // Prefer the bundled Win32 sqlite3.dll in bin\ over any system-wide DLL
  FLibraryPath := ExeDir + 'sqlite3.dll';
  FDatabasePath := ADatabasePath;

  FConn := TSQLite3Connection.Create(nil);
  FTrans := TSQLTransaction.Create(nil);
  FTrans.Database := FConn;
  FConn.Transaction := FTrans;
end;

destructor TDatabaseManager.Destroy;
begin
  Disconnect;
  FreeAndNil(FTrans);
  FreeAndNil(FConn);
  FreeAndNil(FLock);
  inherited Destroy;
end;

procedure TDatabaseManager.AcquireLock;
begin
  FLock.Acquire;
end;

procedure TDatabaseManager.ReleaseLock;
begin
  FLock.Release;
end;

procedure TDatabaseManager.ApplyConnectionPragmas;
begin
  // Enable foreign key cascades and fast crash-safe writes on Win32
  try
    FConn.ExecuteDirect('PRAGMA foreign_keys = ON;');
    FConn.ExecuteDirect('PRAGMA synchronous = NORMAL;');
    FConn.ExecuteDirect('PRAGMA temp_store = MEMORY;');
    FConn.ExecuteDirect('PRAGMA busy_timeout = 3000;');
  except
    // Non-fatal if an older SQLite build ignores optional tuning pragmas
  end;

  // WAL mode must be set outside an explicit transaction block
  try
    if FTrans.Active then
      FTrans.Commit;
    FConn.ExecuteDirect('PRAGMA journal_mode = WAL;');
  except
    // Fallback silently to default DELETE journal mode if WAL cannot be enabled
  end;
end;

function TDatabaseManager.QueryScalarInt(const ASQL: string;
  ADefault: Integer): Integer;
var
  Q: TSQLQuery;
begin
  Result := ADefault;
  Q := CreateQuery;
  try
    Q.SQL.Text := ASQL;
    Q.Open;
    if (not Q.EOF) and (not Q.Fields[0].IsNull) then
      Result := Q.Fields[0].AsInteger;
  finally
    Q.Free;
  end;
end;

procedure TDatabaseManager.EnsureSchema;
begin
  BeginTransaction;
  try
    // 1. save_slots
    FConn.ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS save_slots (' +
      '  id                   INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  slot_name            TEXT    NOT NULL UNIQUE,' +
      '  sim_day              INTEGER NOT NULL DEFAULT 1,' +
      '  sim_seconds          INTEGER NOT NULL DEFAULT 0,' +
      '  time_scale           INTEGER NOT NULL DEFAULT 1,' +
      '  cash_usd             REAL    NOT NULL DEFAULT 1000000.0,' +
      '  profit_per_hr        REAL    NOT NULL DEFAULT 0.0,' +
      '  hse_score            REAL    NOT NULL DEFAULT 100.0,' +
      '  total_production_bpd REAL    NOT NULL DEFAULT 0.0,' +
      '  alarm_level          INTEGER NOT NULL DEFAULT 0,' +
      '  is_esd_active        INTEGER NOT NULL DEFAULT 0,' +
      '  difficulty           TEXT    NOT NULL DEFAULT ''Normal'',' +
      '  created_at           TEXT    NOT NULL DEFAULT (datetime(''now'')),' +
      '  updated_at           TEXT    NOT NULL DEFAULT (datetime(''now''))' +
      ');'
    );

    // 2. unit_states
    FConn.ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS unit_states (' +
      '  id                INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  save_slot_id      INTEGER NOT NULL,' +
      '  unit_id           TEXT    NOT NULL,' +
      '  health_pct        REAL    NOT NULL DEFAULT 100.0,' +
      '  current_temp_c    REAL    NOT NULL DEFAULT 25.0,' +
      '  target_temp_c     REAL    NOT NULL DEFAULT 25.0,' +
      '  current_pressure  REAL    NOT NULL DEFAULT 1.0,' +
      '  current_flow_bph  REAL    NOT NULL DEFAULT 0.0,' +
      '  level_pct         REAL    NOT NULL DEFAULT 0.0,' +
      '  valve_opening_pct REAL    NOT NULL DEFAULT 50.0,' +
      '  is_running        INTEGER NOT NULL DEFAULT 1,' +
      '  backup_engaged    INTEGER NOT NULL DEFAULT 0,' +
      '  is_maintenance    INTEGER NOT NULL DEFAULT 0,' +
      '  FOREIGN KEY (save_slot_id) REFERENCES save_slots(id) ON DELETE CASCADE,' +
      '  UNIQUE (save_slot_id, unit_id)' +
      ');'
    );

    // 3. active_contracts
    FConn.ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS active_contracts (' +
      '  id                INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  save_slot_id      INTEGER NOT NULL,' +
      '  contract_id       INTEGER NOT NULL,' +
      '  contract_code     TEXT    NOT NULL,' +
      '  product           TEXT    NOT NULL,' +
      '  source_tank_id    TEXT    NOT NULL,' +
      '  target_bbl        REAL    NOT NULL,' +
      '  delivered_bbl     REAL    NOT NULL DEFAULT 0.0,' +
      '  remaining_seconds INTEGER NOT NULL,' +
      '  status            TEXT    NOT NULL DEFAULT ''ACTIVE'',' +
      '  FOREIGN KEY (save_slot_id) REFERENCES save_slots(id) ON DELETE CASCADE' +
      ');'
    );

    // 4. event_logs
    FConn.ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS event_logs (' +
      '  id           INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  save_slot_id INTEGER NOT NULL,' +
      '  sim_time_str TEXT    NOT NULL,' +
      '  severity     TEXT    NOT NULL,' +
      '  message      TEXT    NOT NULL,' +
      '  created_at   TEXT    NOT NULL DEFAULT (datetime(''now'')),' +
      '  FOREIGN KEY (save_slot_id) REFERENCES save_slots(id) ON DELETE CASCADE' +
      ');'
    );

    // 5. high_scores
    FConn.ExecuteDirect(
      'CREATE TABLE IF NOT EXISTS high_scores (' +
      '  id               INTEGER PRIMARY KEY AUTOINCREMENT,' +
      '  operator_name    TEXT    NOT NULL,' +
      '  days_survived    INTEGER NOT NULL,' +
      '  final_cash_usd   REAL    NOT NULL,' +
      '  avg_hse_score    REAL    NOT NULL,' +
      '  efficiency_score REAL    NOT NULL,' +
      '  rank_tier        TEXT    NOT NULL,' +
      '  recorded_at      TEXT    NOT NULL DEFAULT (datetime(''now''))' +
      ');'
    );

    // Lookup indexes
    FConn.ExecuteDirect(
      'CREATE INDEX IF NOT EXISTS idx_unit_states_slot ON unit_states(save_slot_id);'
    );
    FConn.ExecuteDirect(
      'CREATE INDEX IF NOT EXISTS idx_contracts_slot ON active_contracts(save_slot_id, status);'
    );
    FConn.ExecuteDirect(
      'CREATE INDEX IF NOT EXISTS idx_event_logs_slot ON event_logs(save_slot_id, id DESC);'
    );

    CommitTransaction;
  except
    RollbackTransaction;
    raise;
  end;
end;

procedure TDatabaseManager.EnsureDefaultSeed;
begin
  // Seed only if DEFAULT_MVP slot does not yet exist
  if QueryScalarInt('SELECT COUNT(*) FROM save_slots WHERE slot_name = ''DEFAULT_MVP'';', 0) > 0 then
    Exit;

  BeginTransaction;
  try
    FConn.ExecuteDirect(
      'INSERT OR IGNORE INTO save_slots (' +
      '  id, slot_name, sim_day, sim_seconds, time_scale,' +
      '  cash_usd, profit_per_hr, hse_score, total_production_bpd,' +
      '  alarm_level, is_esd_active, difficulty' +
      ') VALUES (' +
      '  1, ''DEFAULT_MVP'', 12, 31335, 1,' +
      '  1425800.0, 420.0, 96.0, 12450.0,' +
      '  0, 0, ''Normal''' +
      ');'
    );

    FConn.ExecuteDirect(
      'INSERT OR IGNORE INTO unit_states (' +
      '  save_slot_id, unit_id, health_pct, current_temp_c, target_temp_c,' +
      '  current_pressure, current_flow_bph, level_pct, valve_opening_pct,' +
      '  is_running, backup_engaged' +
      ') VALUES ' +
      '(1, ''T-101'',   98.0,  42.0,  42.0, 1.0, 12450.0, 72.0, 100.0, 1, 0),' +
      '(1, ''E-101'',   95.0, 165.0, 165.0, 3.2, 12450.0,  0.0, 100.0, 1, 0),' +
      '(1, ''F-101'',   94.0, 345.0, 345.0, 3.5, 12450.0,  0.0, 100.0, 1, 0),' +
      '(1, ''ADU-101'', 94.0, 345.2, 345.0, 2.8, 12450.0,  0.0, 100.0, 1, 0),' +
      '(1, ''C-101'',   97.0,  65.0,  65.0, 2.6,  1850.0,  0.0, 100.0, 1, 0),' +
      '(1, ''FL-01'',   99.0, 450.0, 450.0, 1.1,   120.0,  0.0,  15.0, 1, 0),' +
      '(1, ''V-101'',   96.0,  65.0,  65.0, 2.5,  1730.0,  0.0,  55.0, 1, 0),' +
      '(1, ''P-101A'',  93.0, 110.0, 110.0, 3.1,  2400.0,  0.0, 100.0, 1, 0),' +
      '(1, ''P-102'',   95.0, 180.0, 180.0, 3.0,  2650.0,  0.0, 100.0, 1, 0),' +
      '(1, ''V-103'',   92.0, 260.0, 260.0, 2.9,  3200.0,  0.0,  42.0, 1, 0),' +
      '(1, ''P-103'',   91.0, 340.0, 340.0, 3.4,  2350.0,  0.0, 100.0, 1, 0),' +
      '(1, ''T-201'',   99.0,  45.0,  45.0, 4.2,     0.0, 38.0, 100.0, 1, 0),' +
      '(1, ''T-202'',   99.0,  55.0,  55.0, 1.0,     0.0, 52.0, 100.0, 1, 0),' +
      '(1, ''T-203'',   98.0,  60.0,  60.0, 1.0,     0.0, 71.0, 100.0, 1, 0),' +
      '(1, ''T-204'',   98.0,  65.0,  65.0, 1.0,     0.0, 82.0, 100.0, 1, 0),' +
      '(1, ''T-205'',   97.0,  95.0,  95.0, 1.0,     0.0, 44.0, 100.0, 1, 0);'
    );

    FConn.ExecuteDirect(
      'INSERT OR IGNORE INTO active_contracts (' +
      '  id, save_slot_id, contract_id, contract_code, product,' +
      '  source_tank_id, target_bbl, delivered_bbl, remaining_seconds, status' +
      ') VALUES (' +
      '  1, 1, 104, ''CNT-104'', ''DIESEL'',' +
      '  ''T-204'', 5000.0, 4210.0, 51480, ''ACTIVE''' +
      ');'
    );

    FConn.ExecuteDirect(
      'INSERT OR IGNORE INTO event_logs (id, save_slot_id, sim_time_str, severity, message) VALUES ' +
      '(1, 1, ''08:41:20'', ''INFO'',  ''Feed pump P-101A engaged at 3,200 RPM''),' +
      '(2, 1, ''08:41:48'', ''ALERT'', ''T-204 Diesel Level > 80% - Approaching Target''),' +
      '(3, 1, ''08:42:02'', ''INFO'',  ''Furnace F-101 fuel gas regulated to 345°C''),' +
      '(4, 1, ''08:42:12'', ''OK'',    ''Contract #104 delivery batch 1 complete'');'
    );

    CommitTransaction;
  except
    RollbackTransaction;
    raise;
  end;
end;

function TDatabaseManager.Connect: Boolean;
var
  DirPath: string;
begin
  Result := False;
  FLock.Acquire;
  try
    if FIsConnected and FConn.Connected then
      Exit(True);

    FLastError := '';
    try
      // Ensure target data directory exists before SQLite creates the .db file
      DirPath := ExtractFileDir(FDatabasePath);
      if (DirPath <> '') and (not DirectoryExists(DirPath)) then
        ForceDirectories(DirPath);

      // Point dynamic SQLite loader to local Win32 sqlite3.dll if present
      if FileExists(FLibraryPath) then
        SQLiteDefaultLibrary := FLibraryPath;

      FConn.DatabaseName := FDatabasePath;
      FConn.Open;
      FIsConnected := FConn.Connected;

      if FIsConnected then
      begin
        ApplyConnectionPragmas;
        EnsureSchema;
        EnsureDefaultSeed;
        Result := True;
      end;
    except
      on E: Exception do
      begin
        FLastError := 'Database connection failed: ' + E.Message;
        FIsConnected := False;
        try
          if FConn.Connected then
            FConn.Close(True);
        except
          // Ignore secondary cleanup error
        end;
      end;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TDatabaseManager.Disconnect;
begin
  FLock.Acquire;
  try
    if FTrans.Active then
    begin
      try
        FTrans.Commit;
      except
        FTrans.Rollback;
      end;
    end;

    if FConn.Connected then
      FConn.Close;

    FIsConnected := False;
  finally
    FLock.Release;
  end;
end;

procedure TDatabaseManager.BeginTransaction;
begin
  if not FTrans.Active then
    FTrans.StartTransaction;
end;

procedure TDatabaseManager.CommitTransaction;
begin
  if FTrans.Active then
    FTrans.Commit;
end;

procedure TDatabaseManager.RollbackTransaction;
begin
  if FTrans.Active then
    FTrans.Rollback;
end;

function TDatabaseManager.CreateQuery: TSQLQuery;
begin
  Result := TSQLQuery.Create(nil);
  Result.Database := FConn;
  Result.Transaction := FTrans;
  Result.PacketRecords := -1; // Fetch all rows in one pass for small desktop datasets
end;

function TDatabaseManager.ExecuteDirect(const ASQL: string): Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FIsConnected then
      Exit(False);
    try
      FConn.ExecuteDirect(ASQL);
      Result := True;
    except
      on E: Exception do
        FLastError := 'SQL execution error: ' + E.Message;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.InsertHighScore(const AEntry: THighScoreEntry): Boolean;
var
  Q: TSQLQuery;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FIsConnected then
      Exit(False);

    Q := CreateQuery;
    try
      BeginTransaction;
      try
        Q.SQL.Text :=
          'INSERT INTO high_scores (' +
          '  operator_name, days_survived, final_cash_usd,' +
          '  avg_hse_score, efficiency_score, rank_tier' +
          ') VALUES (' +
          '  :op_name, :days, :cash, :hse, :eff, :tier' +
          ');';
        Q.ParamByName('op_name').AsString := string(AEntry.OperatorName);
        Q.ParamByName('days').AsInteger := AEntry.DaysSurvived;
        Q.ParamByName('cash').AsFloat := AEntry.FinalCashUSD;
        Q.ParamByName('hse').AsFloat := AEntry.AvgHSEScore;
        Q.ParamByName('eff').AsFloat := AEntry.EfficiencyScore;
        Q.ParamByName('tier').AsString := string(AEntry.RankTier);
        Q.ExecSQL;

        CommitTransaction;
        Result := True;
      except
        on E: Exception do
        begin
          RollbackTransaction;
          FLastError := 'InsertHighScore failed: ' + E.Message;
        end;
      end;
    finally
      Q.Free;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetTopHighScores(ALimit: Integer): THighScoreArray;
var
  Q: TSQLQuery;
  Idx: Integer;
begin
  Result := nil;
  if ALimit < 1 then
    ALimit := 10;

  FLock.Acquire;
  try
    if not FIsConnected then
      Exit;

    Q := CreateQuery;
    try
      Q.SQL.Text :=
        'SELECT id, operator_name, days_survived, final_cash_usd,' +
        '       avg_hse_score, efficiency_score, rank_tier, recorded_at ' +
        'FROM high_scores ' +
        'ORDER BY efficiency_score DESC, final_cash_usd DESC ' +
        'LIMIT :lim;';
      Q.ParamByName('lim').AsInteger := ALimit;
      Q.Open;

      SetLength(Result, Q.RecordCount);
      Idx := 0;
      while not Q.EOF do
      begin
        if Idx >= Length(Result) then
          SetLength(Result, Idx + 8);
        Result[Idx].ID := Q.FieldByName('id').AsInteger;
        Result[Idx].OperatorName := Copy(Q.FieldByName('operator_name').AsString, 1, High(TShortName));
        Result[Idx].DaysSurvived := Q.FieldByName('days_survived').AsInteger;
        Result[Idx].FinalCashUSD := Q.FieldByName('final_cash_usd').AsFloat;
        Result[Idx].AvgHSEScore := Q.FieldByName('avg_hse_score').AsFloat;
        Result[Idx].EfficiencyScore := Q.FieldByName('efficiency_score').AsFloat;
        Result[Idx].RankTier := Copy(Q.FieldByName('rank_tier').AsString, 1, High(TShortCode));
        Result[Idx].RecordedAt := Copy(Q.FieldByName('recorded_at').AsString, 1, High(TShortCode));
        Inc(Idx);
        Q.Next;
      end;
      SetLength(Result, Idx);
    except
      on E: Exception do
      begin
        FLastError := 'GetTopHighScores failed: ' + E.Message;
        Result := nil;
      end;
    end;
    Q.Free;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetSaveSlotID(const ASlotName: string): Integer;
var
  Q: TSQLQuery;
begin
  Result := -1;
  FLock.Acquire;
  try
    if not FIsConnected then
      Exit(-1);

    Q := CreateQuery;
    try
      Q.SQL.Text := 'SELECT id FROM save_slots WHERE slot_name = :name LIMIT 1;';
      Q.ParamByName('name').AsString := ASlotName;
      Q.Open;
      if not Q.EOF then
        Result := Q.Fields[0].AsInteger;
    finally
      Q.Free;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.DeleteSaveSlot(const ASlotName: string): Boolean;
var
  Q: TSQLQuery;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FIsConnected then
      Exit(False);

    Q := CreateQuery;
    try
      BeginTransaction;
      try
        Q.SQL.Text := 'DELETE FROM save_slots WHERE slot_name = :name;';
        Q.ParamByName('name').AsString := ASlotName;
        Q.ExecSQL;
        CommitTransaction;
        Result := True;
      except
        on E: Exception do
        begin
          RollbackTransaction;
          FLastError := 'DeleteSaveSlot failed: ' + E.Message;
        end;
      end;
    finally
      Q.Free;
    end;
  finally
    FLock.Release;
  end;
end;

end.

