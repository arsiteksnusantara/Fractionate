unit uFrameEventLog;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Math, Graphics, Controls, ExtCtrls, StdCtrls,
  uConstants, uTypes, uStateSnapshot, uColorPalette, uDpiHelper, uFrameHeader;

const
  EVENTLOG_BASE_WIDTH  = 380;
  EVENTLOG_BASE_HEIGHT = 178;
  LOG_ROW_BASE_HEIGHT  = 20;
  LOG_SCROLLBAR_WIDTH  = 10;

type
  TLogFilterMode = (lfmAll, lfmAlerts, lfmCritical);

  TLogEntryClickEvent = procedure(Sender: TObject;
    const AEntry: TEventLogEntry) of object;

  { Zero-allocation, dark-themed virtual scrolling SCADA log console control.
    Renders only visible rows via Win32 GDI with colored severity badges,
    custom dark scrollbar dragging, mouse-wheel scrolling, and auto-follow lock. }
  TScadaLogView = class(TCustomControl)
  private
    FEntries: array[0..MAX_EVENT_LOGS - 1] of TEventLogEntry;
    FHead: Integer;
    FCount: Integer;

    FFiltered: array[0..MAX_EVENT_LOGS - 1] of Integer;
    FFilteredCount: Integer;
    FFilterMode: TLogFilterMode;

    FTopIndex: Integer;
    FSelectedVisIdx: Integer;
    FRowHeight: Integer;
    FScrollBarW: Integer;
    FAutoScroll: Boolean;
    FDraggingThumb: Boolean;
    FDragOffsetY: Integer;

    FOnAutoScrollChanged: TNotifyEvent;
    FOnEntryClick: TLogEntryClickEvent;

    function MatchesFilter(ASeverity: TLogSeverity): Boolean; inline;
    function VisibleRowCount: Integer; inline;
    function MaxTopIndex: Integer; inline;
    function GetThumbRect(out ATrackTop, ATrackH, AThumbTop, AThumbH: Integer): Boolean;
    procedure ClampScroll; inline;
    procedure SetTopIndexClamped(ANewTop: Integer; AFromUser: Boolean);
    procedure RebuildFilteredIndex;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;

    procedure ClearEntries;
    procedure AppendBatch(const AItems: array of TEventLogEntry; ACount: Integer);
    procedure ReplaceAll(const AItems: array of TEventLogEntry; ACount: Integer);

    procedure SetFilterMode(AMode: TLogFilterMode);
    procedure SetAutoScroll(AEnabled: Boolean);
    procedure ScrollToBottom;
    procedure SetScaledMetrics(ARowHeight, AScrollBarW: Integer);

    property TotalCount: Integer read FCount;
    property FilteredCount: Integer read FFilteredCount;
    property FilterMode: TLogFilterMode read FFilterMode write SetFilterMode;
    property AutoScroll: Boolean read FAutoScroll write SetAutoScroll;
    property OnAutoScrollChanged: TNotifyEvent read FOnAutoScrollChanged write FOnAutoScrollChanged;
    property OnEntryClick: TLogEntryClickEvent read FOnEntryClick write FOnEntryClick;
  end;

  { Dockable SCADA Event Log & Alarm Console Frame.
    Incrementally polls TStateSnapshotStore using monotonic SequenceID checks
    with a preallocated staging buffer for zero runtime heap allocations. }
  TFrameEventLog = class(TPanel)
  private
    FDpi: TDpiContext;
    FSnapshotStore: TStateSnapshotStore;

    // Header bar controls
    FLblSection: TLabel;
    FLblCount: TLabel;
    FBtnAll: TScadaHeaderBtn;
    FBtnAlerts: TScadaHeaderBtn;
    FBtnCrit: TScadaHeaderBtn;
    FBtnAuto: TScadaHeaderBtn;
    FBtnClear: TScadaHeaderBtn;

    // Virtual scrolling log viewer
    FLogView: TScadaLogView;

    // Preallocated incremental polling buffer (zero heap allocations)
    FIncomingBuf: array[0..MAX_EVENT_LOGS - 1] of TEventLogEntry;
    FLastSeqID: LongWord;

    // Dirty cache for header counters
    FCachedShownCount: Integer;
    FCachedTotalCount: Integer;
    FCachedFilter: TLogFilterMode;

    FOnEntryClick: TLogEntryClickEvent;

    function CreateHeaderLabel(const ACaption: string; AFontSize: Integer;
      ABold: Boolean; AColor: TColor): TLabel;
    function CreateFilterButton(const ACaption, AHint: string; ATag: PtrInt;
      AAccent: TColor; AOnClick: TNotifyEvent): TScadaHeaderBtn;
    procedure BuildControls;
    procedure LayoutControls;
    procedure UpdateHeaderCounter;
    procedure SyncFilterButtons;

    procedure HandleFilterClick(Sender: TObject);
    procedure HandleAutoScrollClick(Sender: TObject);
    procedure HandleClearClick(Sender: TObject);
    procedure HandleViewAutoScrollChanged(Sender: TObject);
    procedure HandleViewEntryClick(Sender: TObject; const AEntry: TEventLogEntry);
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;

    { Binds the thread-safe state store and loads any existing log history. }
    procedure BindStore(AStore: TStateSnapshotStore);

    { Reloads full log history from the bound store (used on load game / reset). }
    procedure ReloadAllLogs;

    { Clears displayed entries and optionally clears the underlying store buffer. }
    procedure ClearDisplay(AClearStore: Boolean = False);

    { Polled from UI timer. Performs O(1) SequenceID check and copies only new
      entries when logs have been appended. }
    procedure UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot;
      AForce: Boolean = False);

    { Switches active severity filter. }
    procedure SetFilterMode(AMode: TLogFilterMode);

    { Applies DPI scaling safely via TDpiContext and re-layouts controls. }
    procedure ApplyDPI(ANewDPI: Integer = 0);

    property FilterMode: TLogFilterMode read FCachedFilter write SetFilterMode;
    property OnEntryClick: TLogEntryClickEvent read FOnEntryClick write FOnEntryClick;
  end;

implementation

{ TScadaLogView }

constructor TScadaLogView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque, csClickEvents];
  DoubleBuffered := True;
  ParentBackground := False;
  ParentColor := False;
  Color := CL_UI_BG_DARK;
  TabStop := False;

  FHead := 0;
  FCount := 0;
  FFilteredCount := 0;
  FFilterMode := lfmAll;
  FTopIndex := 0;
  FSelectedVisIdx := -1;
  FRowHeight := LOG_ROW_BASE_HEIGHT;
  FScrollBarW := LOG_SCROLLBAR_WIDTH;
  FAutoScroll := True;
  FDraggingThumb := False;
  FDragOffsetY := 0;

  Font.Name := 'Consolas';
  Font.Size := 8;
  Font.Color := CL_UI_TEXT_PRIMARY;

  FillChar(FEntries, SizeOf(FEntries), 0);
  FillChar(FFiltered, SizeOf(FFiltered), 0);
end;

function TScadaLogView.MatchesFilter(ASeverity: TLogSeverity): Boolean;
begin
  case FFilterMode of
    lfmAll:      Result := True;
    lfmAlerts:   Result := ASeverity in [lsAlert, lsCritical];
    lfmCritical: Result := ASeverity = lsCritical;
  end;
end;

function TScadaLogView.VisibleRowCount: Integer;
begin
  if FRowHeight <= 0 then
    Exit(1);
  Result := Max(1, (ClientHeight - 4) div FRowHeight);
end;

function TScadaLogView.MaxTopIndex: Integer;
begin
  Result := Max(0, FFilteredCount - VisibleRowCount);
end;

procedure TScadaLogView.ClampScroll;
var
  MaxTop: Integer;
begin
  MaxTop := MaxTopIndex;
  if FTopIndex > MaxTop then
    FTopIndex := MaxTop;
  if FTopIndex < 0 then
    FTopIndex := 0;
end;

procedure TScadaLogView.SetTopIndexClamped(ANewTop: Integer; AFromUser: Boolean);
var
  MaxTop, Clamped: Integer;
  NewAuto: Boolean;
begin
  MaxTop := MaxTopIndex;
  Clamped := EnsureRange(ANewTop, 0, MaxTop);
  if Clamped <> FTopIndex then
  begin
    FTopIndex := Clamped;
    Invalidate;
  end;

  if AFromUser then
  begin
    NewAuto := (FTopIndex >= MaxTop);
    if NewAuto <> FAutoScroll then
    begin
      FAutoScroll := NewAuto;
      if Assigned(FOnAutoScrollChanged) then
        FOnAutoScrollChanged(Self);
    end;
  end;
end;

function TScadaLogView.GetThumbRect(out ATrackTop, ATrackH, AThumbTop,
  AThumbH: Integer): Boolean;
var
  VisRows, MaxTop: Integer;
begin
  ATrackTop := 2;
  ATrackH := Max(0, ClientHeight - 4);
  VisRows := VisibleRowCount;
  MaxTop := FFilteredCount - VisRows;

  if (MaxTop <= 0) or (ATrackH < 16) then
  begin
    AThumbTop := ATrackTop;
    AThumbH := ATrackH;
    Exit(False);
  end;

  AThumbH := EnsureRange(
    Round((VisRows / FFilteredCount) * ATrackH),
    18, ATrackH);
  AThumbTop := ATrackTop + Round((FTopIndex / MaxTop) * (ATrackH - AThumbH));
  Result := True;
end;

procedure TScadaLogView.RebuildFilteredIndex;
var
  I, PhysIdx, OutCnt: Integer;
begin
  OutCnt := 0;
  for I := 0 to FCount - 1 do
  begin
    PhysIdx := FHead + I;
    if PhysIdx >= MAX_EVENT_LOGS then
      Dec(PhysIdx, MAX_EVENT_LOGS);

    if MatchesFilter(FEntries[PhysIdx].Severity) then
    begin
      FFiltered[OutCnt] := PhysIdx;
      Inc(OutCnt);
    end;
  end;

  FFilteredCount := OutCnt;
  if FSelectedVisIdx >= FFilteredCount then
    FSelectedVisIdx := -1;

  if FAutoScroll then
    FTopIndex := MaxTopIndex
  else
    ClampScroll;
end;

procedure TScadaLogView.ClearEntries;
begin
  FHead := 0;
  FCount := 0;
  FFilteredCount := 0;
  FTopIndex := 0;
  FSelectedVisIdx := -1;
  Invalidate;
end;

procedure TScadaLogView.AppendBatch(const AItems: array of TEventLogEntry;
  ACount: Integer);
var
  I, Lim, WriteIdx: Integer;
begin
  Lim := Min(ACount, Length(AItems));
  if Lim <= 0 then
    Exit;

  for I := 0 to Lim - 1 do
  begin
    if FCount < MAX_EVENT_LOGS then
    begin
      WriteIdx := FHead + FCount;
      if WriteIdx >= MAX_EVENT_LOGS then
        Dec(WriteIdx, MAX_EVENT_LOGS);
      FEntries[WriteIdx] := AItems[I];
      Inc(FCount);
    end
    else
    begin
      // Overwrite oldest slot in circular buffer
      FEntries[FHead] := AItems[I];
      Inc(FHead);
      if FHead >= MAX_EVENT_LOGS then
        FHead := 0;
    end;
  end;

  RebuildFilteredIndex;
  Invalidate;
end;

procedure TScadaLogView.ReplaceAll(const AItems: array of TEventLogEntry;
  ACount: Integer);
var
  Lim, StartSrc: Integer;
begin
  FHead := 0;
  FCount := 0;
  FSelectedVisIdx := -1;

  Lim := Min(ACount, Length(AItems));
  if Lim > 0 then
  begin
    if Lim > MAX_EVENT_LOGS then
    begin
      StartSrc := Lim - MAX_EVENT_LOGS;
      Lim := MAX_EVENT_LOGS;
    end
    else
      StartSrc := 0;

    Move(AItems[StartSrc], FEntries[0], Lim * SizeOf(TEventLogEntry));
    FCount := Lim;
  end;

  RebuildFilteredIndex;
  Invalidate;
end;

procedure TScadaLogView.SetFilterMode(AMode: TLogFilterMode);
begin
  if FFilterMode = AMode then
    Exit;
  FFilterMode := AMode;
  FSelectedVisIdx := -1;
  RebuildFilteredIndex;
  Invalidate;
end;

procedure TScadaLogView.SetAutoScroll(AEnabled: Boolean);
begin
  if FAutoScroll = AEnabled then
    Exit;
  FAutoScroll := AEnabled;
  if FAutoScroll then
    ScrollToBottom;
  if Assigned(FOnAutoScrollChanged) then
    FOnAutoScrollChanged(Self);
end;

procedure TScadaLogView.ScrollToBottom;
begin
  FTopIndex := MaxTopIndex;
  Invalidate;
end;

procedure TScadaLogView.SetScaledMetrics(ARowHeight, AScrollBarW: Integer);
begin
  FRowHeight := Max(14, ARowHeight);
  FScrollBarW := Max(8, AScrollBarW);
  if FAutoScroll then
    FTopIndex := MaxTopIndex
  else
    ClampScroll;
  Invalidate;
end;

procedure TScadaLogView.Resize;
begin
  inherited Resize;
  if FAutoScroll then
    FTopIndex := MaxTopIndex
  else
    ClampScroll;
end;

procedure TScadaLogView.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
var
  TrackTop, TrackH, ThumbTop, ThumbH, MaxTop, ClickVisIdx: Integer;
  HasSB: Boolean;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then
    Exit;

  HasSB := GetThumbRect(TrackTop, TrackH, ThumbTop, ThumbH);
  if HasSB and (X >= ClientWidth - FScrollBarW - 2) then
  begin
    if (Y >= ThumbTop) and (Y <= ThumbTop + ThumbH) then
    begin
      FDraggingThumb := True;
      FDragOffsetY := Y - ThumbTop;
    end
    else
    begin
      MaxTop := MaxTopIndex;
      if (TrackH > ThumbH) and (MaxTop > 0) then
        SetTopIndexClamped(
          Round(((Y - TrackTop - (ThumbH div 2)) / (TrackH - ThumbH)) * MaxTop),
          True);
    end;
    Exit;
  end;

  // Row selection hit-test
  if FRowHeight > 0 then
  begin
    ClickVisIdx := FTopIndex + ((Y - 2) div FRowHeight);
    if (ClickVisIdx >= 0) and (ClickVisIdx < FFilteredCount) then
    begin
      if FSelectedVisIdx <> ClickVisIdx then
      begin
        FSelectedVisIdx := ClickVisIdx;
        Invalidate;
      end;
      if Assigned(FOnEntryClick) then
        FOnEntryClick(Self, FEntries[FFiltered[ClickVisIdx]]);
    end;
  end;
end;

procedure TScadaLogView.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  TrackTop, TrackH, ThumbTop, ThumbH, MaxTop, NewThumbTop: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  if not FDraggingThumb then
    Exit;

  if GetThumbRect(TrackTop, TrackH, ThumbTop, ThumbH) then
  begin
    MaxTop := MaxTopIndex;
    if (TrackH > ThumbH) and (MaxTop > 0) then
    begin
      NewThumbTop := EnsureRange(Y - FDragOffsetY, TrackTop, TrackTop + TrackH - ThumbH);
      SetTopIndexClamped(
        Round(((NewThumbTop - TrackTop) / (TrackH - ThumbH)) * MaxTop),
        True);
    end;
  end;
end;

procedure TScadaLogView.MouseUp(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button = mbLeft then
    FDraggingThumb := False;
end;

function TScadaLogView.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
var
  StepRows: Integer;
begin
  if WheelDelta > 0 then
    StepRows := -3
  else if WheelDelta < 0 then
    StepRows := 3
  else
    StepRows := 0;

  if StepRows <> 0 then
    SetTopIndexClamped(FTopIndex + StepRows, True);

  Result := True;
end;

procedure TScadaLogView.Paint;
var
  R, RowRect, MsgRect: TRect;
  HasSB: Boolean;
  TrackTop, TrackH, ThumbTop, ThumbH: Integer;
  ContentR, VisRows, LastIdx, VisIdx, RowY, TextY: Integer;
  TimeW, TagW, TagX, MsgX, BadgePadY: Integer;
  Entry: TEventLogEntry;
  RowBg, SevCol, BadgeBg, MsgCol: TColor;
  TagStr: string;
  TextStyle: TTextStyle;
begin
  R := ClientRect;
  if (R.Right <= 4) or (R.Bottom <= 4) then
    Exit;

  // Base dark console background
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := CL_UI_BG_DARK;
  Canvas.FillRect(R);

  HasSB := GetThumbRect(TrackTop, TrackH, ThumbTop, ThumbH);
  if HasSB then
    ContentR := R.Right - FScrollBarW - 3
  else
    ContentR := R.Right - 2;

  Canvas.Font.Assign(Font);
  TextStyle := Canvas.TextStyle;
  TextStyle.SingleLine := True;
  TextStyle.Clipping := True;
  TextStyle.Wordbreak := False;
  TextStyle.EndEllipsis := True;
  TextStyle.Opaque := False;
  TextStyle.Layout := tlCenter;

  if FFilteredCount = 0 then
  begin
    Canvas.Font.Color := CL_UI_TEXT_DIM;
    Canvas.Font.Style := [];
    Canvas.Brush.Style := bsClear;
    Canvas.TextOut(10, 8, 'No event entries matching current filter.');
  end
  else
  begin
    VisRows := VisibleRowCount + 1;
    LastIdx := Min(FFilteredCount - 1, FTopIndex + VisRows - 1);

    TimeW := Canvas.TextWidth('00:00:00') + 10;
    TagW  := Canvas.TextWidth('CRIT') + 12;
    TagX  := 6 + TimeW;
    MsgX  := TagX + TagW + 8;
    BadgePadY := Max(2, (FRowHeight - 14) div 2);

    RowY := 2;
    for VisIdx := FTopIndex to LastIdx do
    begin
      if RowY >= R.Bottom - 2 then
        Break;

      Entry := FEntries[FFiltered[VisIdx]];
      RowRect := Rect(2, RowY, ContentR, Min(R.Bottom - 2, RowY + FRowHeight));

      // Row background zebra / severity / selection highlight
      if VisIdx = FSelectedVisIdx then
        RowBg := $003C2E24
      else if Entry.Severity = lsCritical then
        RowBg := $001B1630
      else if (VisIdx and 1) = 1 then
        RowBg := $001E1610
      else
        RowBg := CL_UI_BG_DARK;

      Canvas.Brush.Style := bsSolid;
      Canvas.Brush.Color := RowBg;
      Canvas.FillRect(RowRect);

      SevCol := GetLogSeverityColorLCL(Entry.Severity);
      case Entry.Severity of
        lsOk:       BadgeBg := $001C3618;
        lsAlert:    BadgeBg := $00142C40;
        lsCritical: BadgeBg := $0020204C;
      else
        BadgeBg := CL_UI_CARD_BG;
      end;

      // 1. Timestamp
      Canvas.Font.Style := [];
      Canvas.Font.Color := CL_UI_TEXT_DIM;
      Canvas.Brush.Style := bsClear;
      TextY := RowY + ((FRowHeight - Canvas.TextHeight('0')) div 2);
      Canvas.TextOut(6, TextY, string(Entry.SimTimeStr));

      // 2. Severity tag badge
      Canvas.Brush.Style := bsSolid;
      Canvas.Brush.Color := BadgeBg;
      Canvas.FillRect(Rect(TagX, RowY + BadgePadY, TagX + TagW, RowY + FRowHeight - BadgePadY));

      TagStr := LogSeverityToTag(Entry.Severity);
      if Entry.Severity = lsCritical then
        TagStr := 'CRIT';

      Canvas.Font.Style := [fsBold];
      Canvas.Font.Color := SevCol;
      Canvas.Brush.Style := bsClear;
      Canvas.TextOut(
        TagX + ((TagW - Canvas.TextWidth(TagStr)) div 2),
        TextY,
        TagStr);

      // 3. Log message (clipped cleanly to available console width)
      if Entry.Severity = lsCritical then
        MsgCol := $00C2C2FF
      else if Entry.Severity = lsAlert then
        MsgCol := $0094D4FF
      else if Entry.Severity = lsOk then
        MsgCol := $00C6F4C8
      else
        MsgCol := CL_UI_TEXT_PRIMARY;

      Canvas.Font.Style := [];
      Canvas.Font.Color := MsgCol;
      MsgRect := Rect(MsgX, RowY, ContentR - 4, RowY + FRowHeight);
      if MsgRect.Right > MsgRect.Left then
        Canvas.TextRect(MsgRect, MsgRect.Left, RowY, string(Entry.MessageText), TextStyle);

      Inc(RowY, FRowHeight);
    end;
  end;

  // Custom dark scrollbar track & thumb
  if HasSB then
  begin
    Canvas.Brush.Style := bsSolid;
    Canvas.Brush.Color := CL_UI_INPUT_BG;
    Canvas.FillRect(Rect(R.Right - FScrollBarW - 2, TrackTop, R.Right - 2, TrackTop + TrackH));

    if FDraggingThumb then
      Canvas.Brush.Color := CL_UI_ACCENT_CYAN
    else
      Canvas.Brush.Color := CL_UI_BORDER_BRIGHT;
    Canvas.FillRect(Rect(R.Right - FScrollBarW - 1, ThumbTop, R.Right - 3, ThumbTop + ThumbH));
  end;

  // Crisp 1px inset frame border
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Brush.Style := bsClear;
  Canvas.Rectangle(0, 0, R.Right, R.Bottom);
end;

{ TFrameEventLog }

constructor TFrameEventLog.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FDpi.Init(DESIGN_DPI);
  FSnapshotStore := nil;
  FLastSeqID := 0;

  FCachedShownCount := -1;
  FCachedTotalCount := -1;
  FCachedFilter := lfmAll;

  Align := alRight;
  Width := EVENTLOG_BASE_WIDTH;
  Height := EVENTLOG_BASE_HEIGHT;
  Constraints.MinWidth := 240;
  Constraints.MinHeight := 110;
  BevelOuter := bvNone;
  BevelInner := bvNone;
  Caption := '';
  Color := CL_UI_PANEL_BG;
  DoubleBuffered := True;
  ParentBackground := False;
  ParentColor := False;

  BuildControls;
  SyncFilterButtons;
  LayoutControls;
end;

function TFrameEventLog.CreateHeaderLabel(const ACaption: string;
  AFontSize: Integer; ABold: Boolean; AColor: TColor): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.AutoSize := False;
  Result.Transparent := True;
  Result.Caption := ACaption;
  Result.Font.Name := 'Segoe UI';
  Result.Font.Size := AFontSize;
  if ABold then
    Result.Font.Style := [fsBold]
  else
    Result.Font.Style := [];
  Result.Font.Color := AColor;
end;

function TFrameEventLog.CreateFilterButton(const ACaption, AHint: string;
  ATag: PtrInt; AAccent: TColor; AOnClick: TNotifyEvent): TScadaHeaderBtn;
begin
  Result := TScadaHeaderBtn.Create(Self);
  Result.Parent := Self;
  Result.Caption := ACaption;
  Result.Hint := AHint;
  Result.ShowHint := True;
  Result.Tag := ATag;
  Result.AccentColor := AAccent;
  Result.OnClick := AOnClick;
end;

procedure TFrameEventLog.BuildControls;
begin
  DisableAutoSizing;
  try
    FLblSection := CreateHeaderLabel('EVENT LOG', 7, True, CL_UI_TEXT_DIM);
    FLblCount   := CreateHeaderLabel('0', 7, True, CL_UI_TEXT_SECONDARY);

    FBtnAll    := CreateFilterButton('ALL', 'Show all log entries', Ord(lfmAll), CL_UI_ACCENT_CYAN, @HandleFilterClick);
    FBtnAlerts := CreateFilterButton('ALRT', 'Show warnings & critical alarms only', Ord(lfmAlerts), CL_UI_STATUS_WARNING, @HandleFilterClick);
    FBtnCrit   := CreateFilterButton('CRIT', 'Show critical incidents only', Ord(lfmCritical), CL_UI_STATUS_CRIT, @HandleFilterClick);

    FBtnAuto   := CreateFilterButton('AUTO', 'Lock scroll to latest event', 0, CL_UI_STATUS_NORMAL, @HandleAutoScrollClick);
    FBtnAuto.Active := True;

    FBtnClear  := CreateFilterButton('CLR', 'Clear console display', 0, CL_UI_TEXT_SECONDARY, @HandleClearClick);

    FLogView := TScadaLogView.Create(Self);
    FLogView.Parent := Self;
    FLogView.OnAutoScrollChanged := @HandleViewAutoScrollChanged;
    FLogView.OnEntryClick := @HandleViewEntryClick;
  finally
    EnableAutoSizing;
  end;
end;

procedure TFrameEventLog.LayoutControls;
var
  PadX, TopH, BtnH, BtnY, Gap, RightX, LeftX, BtnW: Integer;
begin
 if (ClientWidth <= 20) or (ClientHeight <= 36) or (FLogView = nil) then
    Exit;

  PadX := FDpi.S(8);
  TopH := FDpi.S(28);
  BtnH := FDpi.S(20);
  BtnY := (TopH - BtnH) div 2 + FDpi.S(2);
  Gap  := FDpi.S(4);

  // Right-aligned filter & utility controls
  RightX := ClientWidth - PadX;

  BtnW := FDpi.S(34);
  Dec(RightX, BtnW);
  FBtnClear.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(42);
  Dec(RightX, BtnW);
  FBtnAuto.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, FDpi.S(8));

  BtnW := FDpi.S(38);
  Dec(RightX, BtnW);
  FBtnCrit.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(40);
  Dec(RightX, BtnW);
  FBtnAlerts.SetBounds(RightX, BtnY, BtnW, BtnH);
  Dec(RightX, Gap);

  BtnW := FDpi.S(34);
  Dec(RightX, BtnW);
  FBtnAll.SetBounds(RightX, BtnY, BtnW, BtnH);

  // Left-aligned section header & entry count badge
  LeftX := PadX;
  FLblSection.SetBounds(LeftX, BtnY + FDpi.S(3), FDpi.S(64), FDpi.S(14));
  Inc(LeftX, FDpi.S(66));

  FLblCount.Visible := (RightX - LeftX) >= FDpi.S(32);
  if FLblCount.Visible then
    FLblCount.SetBounds(LeftX, BtnY + FDpi.S(3), RightX - LeftX - Gap, FDpi.S(14));

  // Virtual log list fills remaining area cleanly
  FLogView.SetBounds(
    FDpi.S(6),
    TopH + FDpi.S(2),
    ClientWidth - FDpi.S(12),
    Max(36, ClientHeight - TopH - FDpi.S(8)));
end;

procedure TFrameEventLog.Paint;
begin
  inherited Paint;
  // Crisp SCADA top and left dividers
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := CL_UI_BORDER;
  Canvas.Line(0, 0, ClientWidth, 0);
  Canvas.Line(0, 0, 0, ClientHeight);
end;

procedure TFrameEventLog.Resize;
begin
  inherited Resize;
  LayoutControls;
end;

procedure TFrameEventLog.UpdateHeaderCounter;
var
  ShownCnt, TotCnt: Integer;
begin
  ShownCnt := FLogView.FilteredCount;
  TotCnt := FLogView.TotalCount;

  if (ShownCnt = FCachedShownCount) and (TotCnt = FCachedTotalCount) then
    Exit;

  FCachedShownCount := ShownCnt;
  FCachedTotalCount := TotCnt;

  if FLogView.FilterMode = lfmAll then
    FLblCount.Caption := Format('(%d)', [TotCnt])
  else
    FLblCount.Caption := Format('(%d/%d)', [ShownCnt, TotCnt]);
end;

procedure TFrameEventLog.SyncFilterButtons;
begin
  FBtnAll.Active    := FLogView.FilterMode = lfmAll;
  FBtnAlerts.Active := FLogView.FilterMode = lfmAlerts;
  FBtnCrit.Active   := FLogView.FilterMode = lfmCritical;
  FBtnAuto.Active   := FLogView.AutoScroll;
end;

procedure TFrameEventLog.HandleFilterClick(Sender: TObject);
begin
  if Sender is TComponent then
    SetFilterMode(TLogFilterMode(EnsureRange(
      TComponent(Sender).Tag,
      Ord(Low(TLogFilterMode)),
      Ord(High(TLogFilterMode)))));
end;

procedure TFrameEventLog.HandleAutoScrollClick(Sender: TObject);
begin
  FLogView.AutoScroll := not FLogView.AutoScroll;
  SyncFilterButtons;
end;

procedure TFrameEventLog.HandleClearClick(Sender: TObject);
begin
  ClearDisplay(False);
end;

procedure TFrameEventLog.HandleViewAutoScrollChanged(Sender: TObject);
begin
  FBtnAuto.Active := FLogView.AutoScroll;
end;

procedure TFrameEventLog.HandleViewEntryClick(Sender: TObject;
  const AEntry: TEventLogEntry);
begin
  if Assigned(FOnEntryClick) then
    FOnEntryClick(Self, AEntry);
end;

procedure TFrameEventLog.BindStore(AStore: TStateSnapshotStore);
begin
  FSnapshotStore := AStore;
  ReloadAllLogs;
end;

procedure TFrameEventLog.ReloadAllLogs;
var
  Cnt: Integer;
begin
  FLastSeqID := 0;
  if FSnapshotStore = nil then
  begin
    FLogView.ClearEntries;
    UpdateHeaderCounter;
    Exit;
  end;

  Cnt := FSnapshotStore.CopyAllLogs(FIncomingBuf);
  if Cnt > 0 then
    FLastSeqID := FIncomingBuf[Cnt - 1].SequenceID;

  FLogView.ReplaceAll(FIncomingBuf, Cnt);
  UpdateHeaderCounter;
end;

procedure TFrameEventLog.ClearDisplay(AClearStore: Boolean);
begin
  FLogView.ClearEntries;
  if AClearStore and (FSnapshotStore <> nil) then
  begin
    FSnapshotStore.ClearLogs;
    FLastSeqID := 0;
  end;
  UpdateHeaderCounter;
end;

procedure TFrameEventLog.UpdateFromSnapshot(const ASnapshot: TSimStateSnapshot;
  AForce: Boolean);
var
  StoreLatest: LongWord;
  AddedCount: Integer;
begin
  if FSnapshotStore = nil then
    Exit;

  StoreLatest := ASnapshot.LatestLogSeq;

  // Detect store reset or loaded save slot (sequence ID decreased)
  if StoreLatest < FLastSeqID then
  begin
    ReloadAllLogs;
    Exit;
  end;

  // Fast O(1) exit when no new logs have been emitted
  if (not AForce) and (StoreLatest = FLastSeqID) then
    Exit;

  AddedCount := FSnapshotStore.CopyLogsSince(FLastSeqID, FIncomingBuf);
  if AddedCount > 0 then
  begin
    FLogView.AppendBatch(FIncomingBuf, AddedCount);
    UpdateHeaderCounter;
  end;
end;

procedure TFrameEventLog.SetFilterMode(AMode: TLogFilterMode);
begin
  FCachedFilter := AMode;
  FLogView.SetFilterMode(AMode);
  SyncFilterButtons;
  UpdateHeaderCounter;
end;

procedure TFrameEventLog.ApplyDPI(ANewDPI: Integer);
begin
  if FDpi.ApplyTo(Self, ANewDPI, True) then
  begin
    Width := FDpi.S(EVENTLOG_BASE_WIDTH);
    Height := FDpi.S(EVENTLOG_BASE_HEIGHT);
  end;
  FLogView.SetScaledMetrics(FDpi.S(LOG_ROW_BASE_HEIGHT), FDpi.S(LOG_SCROLLBAR_WIDTH));
  LayoutControls;
end;

end.

