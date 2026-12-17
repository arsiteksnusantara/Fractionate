unit uDpiHelper;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ENDIF}
  Classes, SysUtils, Types, Math, Graphics, Controls, Forms, ExtCtrls;

const
  DESIGN_DPI        = 96;
  MIN_SUPPORTED_DPI = 72;
  MAX_SUPPORTED_DPI = 480;

type
  { Lightweight zero-allocation DPI state tracker for Forms and Frames.
    Tracks the currently applied DPI so repeated calls to ApplyTo never
    double-scale controls or overwrite TControl.Tag values. }
  TDpiContext = record
  private
    FCurrentDPI: Integer;
    FScaleFactor: Single;
  public
    procedure Init(ABaseDPI: Integer = DESIGN_DPI);
    function UpdateForControl(AControl: TControl): Boolean;
    function ApplyTo(ARoot: TWinControl; ANewDPI: Integer = 0;
      AScaleFonts: Boolean = True): Boolean;
    function S(AValue: Integer): Integer; inline;
    function SF(AValue: Single): Single; inline;
    property CurrentDPI: Integer read FCurrentDPI;
    property ScaleFactor: Single read FScaleFactor;
  end;

// =============================================================================
// FAST INLINE DPI SCALING PRIMITIVES
// =============================================================================
function ScaleDPI(AValue, ATargetDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): Integer; inline;
function UnscaleDPI(AScaledValue, ACurrentDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): Integer; inline;
function ScaleSingleDPI(AValue: Single; ATargetDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): Single; inline;
function GetDPIScaleFactor(ATargetDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): Single; inline;
function ScaleSizeDPI(const ASize: TSize; ATargetDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): TSize; inline;
function ScaleRectDPI(const ARect: TRect; ATargetDPI: Integer;
  ABaseDPI: Integer = DESIGN_DPI): TRect; inline;

// =============================================================================
// SYSTEM, WINDOW & CONTROL DPI QUERIES
// =============================================================================
function GetSystemDPI: Integer;
function GetWindowHandleDPI(AWnd: PtrUInt): Integer;
function GetControlDPI(AControl: TControl): Integer;

// =============================================================================
// LCL CONTROL & FONT HIERARCHY SCALING
// =============================================================================
procedure ScaleFontDPI(AFont: TFont; AToDPI: Integer;
  AFromDPI: Integer = DESIGN_DPI);
procedure ScaleControlTree(ARoot: TWinControl; AToDPI: Integer;
  AFromDPI: Integer = DESIGN_DPI; AScaleFonts: Boolean = True);

implementation

type
  // Zero-overhead accessor for protected TControl.ParentFont
  TControlAccess = class(TControl);

{$IFDEF MSWINDOWS}
  TGetDpiForSystemFunc = function: UINT; stdcall;
  TGetDpiForWindowFunc = function(hwnd: HWND): UINT; stdcall;

var
  GGetDpiForSystem: TGetDpiForSystemFunc = nil;
  GGetDpiForWindow: TGetDpiForWindowFunc = nil;
  GDpiProcsLoaded: Boolean = False;

procedure EnsureWin32DpiProcs;
var
  User32Mod: HMODULE;
begin
  if GDpiProcsLoaded then
    Exit;
  GDpiProcsLoaded := True;
  User32Mod := GetModuleHandle('user32.dll');
  if User32Mod <> 0 then
  begin
    Pointer(GGetDpiForSystem) := GetProcAddress(User32Mod, 'GetDpiForSystem');
    Pointer(GGetDpiForWindow) := GetProcAddress(User32Mod, 'GetDpiForWindow');
  end;
end;
{$ENDIF}

function ClampDPI(ADPI: Integer): Integer; inline;
begin
  if ADPI <= 0 then
    Result := DESIGN_DPI
  else if ADPI < MIN_SUPPORTED_DPI then
    Result := MIN_SUPPORTED_DPI
  else if ADPI > MAX_SUPPORTED_DPI then
    Result := MAX_SUPPORTED_DPI
  else
    Result := ADPI;
end;

function ScaleDPI(AValue, ATargetDPI: Integer; ABaseDPI: Integer): Integer;
begin
  if (AValue = 0) or (ATargetDPI = ABaseDPI) or (ABaseDPI <= 0) then
    Exit(AValue);

  if AValue > 0 then
    Result := Integer((Int64(AValue) * ATargetDPI + (ABaseDPI shr 1)) div ABaseDPI)
  else
    Result := -Integer((Int64(-AValue) * ATargetDPI + (ABaseDPI shr 1)) div ABaseDPI);
end;

function UnscaleDPI(AScaledValue, ACurrentDPI: Integer; ABaseDPI: Integer): Integer;
begin
  Result := ScaleDPI(AScaledValue, ABaseDPI, ACurrentDPI);
end;

function ScaleSingleDPI(AValue: Single; ATargetDPI: Integer;
  ABaseDPI: Integer): Single;
begin
  if (ATargetDPI = ABaseDPI) or (ABaseDPI <= 0) then
    Exit(AValue);
  Result := AValue * (ATargetDPI / ABaseDPI);
end;

function GetDPIScaleFactor(ATargetDPI: Integer; ABaseDPI: Integer): Single;
begin
  if ABaseDPI <= 0 then
    Exit(1.0);
  Result := ATargetDPI / ABaseDPI;
end;

function ScaleSizeDPI(const ASize: TSize; ATargetDPI: Integer;
  ABaseDPI: Integer): TSize;
begin
  Result.cx := ScaleDPI(ASize.cx, ATargetDPI, ABaseDPI);
  Result.cy := ScaleDPI(ASize.cy, ATargetDPI, ABaseDPI);
end;

function ScaleRectDPI(const ARect: TRect; ATargetDPI: Integer;
  ABaseDPI: Integer): TRect;
begin
  Result.Left := ScaleDPI(ARect.Left, ATargetDPI, ABaseDPI);
  Result.Top := ScaleDPI(ARect.Top, ATargetDPI, ABaseDPI);
  Result.Right := ScaleDPI(ARect.Right, ATargetDPI, ABaseDPI);
  Result.Bottom := ScaleDPI(ARect.Bottom, ATargetDPI, ABaseDPI);
end;

function GetSystemDPI: Integer;
{$IFDEF MSWINDOWS}
var
  DC: HDC;
  RawDPI: Integer;
{$ENDIF}
begin
  {$IFDEF MSWINDOWS}
  EnsureWin32DpiProcs;
  if Assigned(GGetDpiForSystem) then
  begin
    RawDPI := Integer(GGetDpiForSystem());
    if RawDPI > 0 then
      Exit(ClampDPI(RawDPI));
  end;

  DC := GetDC(0);
  if DC <> 0 then
  try
    RawDPI := GetDeviceCaps(DC, LOGPIXELSX);
    if RawDPI > 0 then
      Exit(ClampDPI(RawDPI));
  finally
    ReleaseDC(0, DC);
  end;
  {$ENDIF}

  if (Screen <> nil) and (Screen.PixelsPerInch > 0) then
    Result := ClampDPI(Screen.PixelsPerInch)
  else
    Result := DESIGN_DPI;
end;

function GetWindowHandleDPI(AWnd: PtrUInt): Integer;
{$IFDEF MSWINDOWS}
var
  RawDPI: Integer;
{$ENDIF}
begin
  {$IFDEF MSWINDOWS}
  if AWnd <> 0 then
  begin
    EnsureWin32DpiProcs;
    if Assigned(GGetDpiForWindow) then
    begin
      RawDPI := Integer(GGetDpiForWindow(HWND(AWnd)));
      if RawDPI > 0 then
        Exit(ClampDPI(RawDPI));
    end;
  end;
  {$ENDIF}
  Result := GetSystemDPI;
end;

function GetControlDPI(AControl: TControl): Integer;
var
  ParentForm: TCustomForm;
begin
  if AControl = nil then
    Exit(GetSystemDPI);

  ParentForm := GetParentForm(AControl);
  if ParentForm <> nil then
  begin
    if ParentForm.HandleAllocated then
      Exit(GetWindowHandleDPI(ParentForm.Handle));
    if ParentForm.PixelsPerInch > 0 then
      Exit(ClampDPI(ParentForm.PixelsPerInch));
  end;

  if (AControl is TWinControl) and TWinControl(AControl).HandleAllocated then
    Exit(GetWindowHandleDPI(TWinControl(AControl).Handle));

  Result := GetSystemDPI;
end;

procedure ScaleFontDPI(AFont: TFont; AToDPI: Integer; AFromDPI: Integer);
begin
  if (AFont = nil) or (AToDPI = AFromDPI) or (AFromDPI <= 0) then
    Exit;

  if AFont.Height <> 0 then
    AFont.Height := ScaleDPI(AFont.Height, AToDPI, AFromDPI)
  else if AFont.Size > 0 then
    AFont.Size := Max(6, ScaleDPI(AFont.Size, AToDPI, AFromDPI));
end;

procedure ScaleSingleControl(AControl: TControl; AToDPI, AFromDPI: Integer;
  AScaleFonts, AIsRootForm: Boolean);
var
  NewL, NewT, NewW, NewH: Integer;
begin
  if AControl = nil then
    Exit;

  // Scale size constraints first so SetBounds respects scaled limits
  with AControl.Constraints do
  begin
    if MinWidth > 0 then
      MinWidth := ScaleDPI(MinWidth, AToDPI, AFromDPI);
    if MaxWidth > 0 then
      MaxWidth := ScaleDPI(MaxWidth, AToDPI, AFromDPI);
    if MinHeight > 0 then
      MinHeight := ScaleDPI(MinHeight, AToDPI, AFromDPI);
    if MaxHeight > 0 then
      MaxHeight := ScaleDPI(MaxHeight, AToDPI, AFromDPI);
  end;

  // Scale LCL BorderSpacing
  with AControl.BorderSpacing do
  begin
    if Left <> 0 then
      Left := ScaleDPI(Left, AToDPI, AFromDPI);
    if Top <> 0 then
      Top := ScaleDPI(Top, AToDPI, AFromDPI);
    if Right <> 0 then
      Right := ScaleDPI(Right, AToDPI, AFromDPI);
    if Bottom <> 0 then
      Bottom := ScaleDPI(Bottom, AToDPI, AFromDPI);
    if Around <> 0 then
      Around := ScaleDPI(Around, AToDPI, AFromDPI);
    if InnerBorder <> 0 then
      InnerBorder := ScaleDPI(InnerBorder, AToDPI, AFromDPI);
  end;

  // Scale geometry according to alignment rules
  if AIsRootForm then
  begin
    NewW := ScaleDPI(AControl.Width, AToDPI, AFromDPI);
    NewH := ScaleDPI(AControl.Height, AToDPI, AFromDPI);
    AControl.SetBounds(AControl.Left, AControl.Top, NewW, NewH);
  end
  else
  begin
    case AControl.Align of
      alNone:
        begin
          NewL := ScaleDPI(AControl.Left, AToDPI, AFromDPI);
          NewT := ScaleDPI(AControl.Top, AToDPI, AFromDPI);
          NewW := ScaleDPI(AControl.Width, AToDPI, AFromDPI);
          NewH := ScaleDPI(AControl.Height, AToDPI, AFromDPI);
          AControl.SetBounds(NewL, NewT, NewW, NewH);
        end;
      alTop, alBottom:
        AControl.Height := ScaleDPI(AControl.Height, AToDPI, AFromDPI);
      alLeft, alRight:
        AControl.Width := ScaleDPI(AControl.Width, AToDPI, AFromDPI);
    else
      ;
    end;
  end;

  if AControl is TCustomSplitter then
    TCustomSplitter(AControl).MinSize :=
      ScaleDPI(TCustomSplitter(AControl).MinSize, AToDPI, AFromDPI);

  // Scale explicit non-inherited fonts only to prevent compounding
  if AScaleFonts and (not TControlAccess(AControl).ParentFont) then
    ScaleFontDPI(AControl.Font, AToDPI, AFromDPI);
end;

procedure ScaleControlRecursive(AControl: TControl; AToDPI, AFromDPI: Integer;
  AScaleFonts, AIsRootForm: Boolean);
var
  WinCtrl: TWinControl;
  I: Integer;
begin
  ScaleSingleControl(AControl, AToDPI, AFromDPI, AScaleFonts, AIsRootForm);

  if AControl is TWinControl then
  begin
    WinCtrl := TWinControl(AControl);
    with WinCtrl.ChildSizing do
    begin
      if LeftRightSpacing <> 0 then
        LeftRightSpacing := ScaleDPI(LeftRightSpacing, AToDPI, AFromDPI);
      if TopBottomSpacing <> 0 then
        TopBottomSpacing := ScaleDPI(TopBottomSpacing, AToDPI, AFromDPI);
      if HorizontalSpacing <> 0 then
        HorizontalSpacing := ScaleDPI(HorizontalSpacing, AToDPI, AFromDPI);
      if VerticalSpacing <> 0 then
        VerticalSpacing := ScaleDPI(VerticalSpacing, AToDPI, AFromDPI);
    end;

    for I := 0 to WinCtrl.ControlCount - 1 do
      ScaleControlRecursive(WinCtrl.Controls[I], AToDPI, AFromDPI,
        AScaleFonts, False);
  end;
end;

procedure ScaleControlTree(ARoot: TWinControl; AToDPI: Integer;
  AFromDPI: Integer; AScaleFonts: Boolean);
var
  TargetDPI, SourceDPI: Integer;
  FormRoot: TCustomForm;
  WorkArea: TRect;
begin
  if ARoot = nil then
    Exit;

  TargetDPI := ClampDPI(AToDPI);
  SourceDPI := ClampDPI(AFromDPI);
  if TargetDPI = SourceDPI then
    Exit;

  ARoot.DisableAutoSizing;
  try
    ScaleControlRecursive(
      ARoot, TargetDPI, SourceDPI, AScaleFonts, ARoot is TCustomForm);

    if ARoot is TCustomForm then
    begin
      FormRoot := TCustomForm(ARoot);
      FormRoot.PixelsPerInch := TargetDPI;

      // Keep scaled top-level windows within the active monitor work area
      if (FormRoot.WindowState = wsNormal) and (FormRoot.Monitor <> nil) then
      begin
        WorkArea := FormRoot.Monitor.WorkareaRect;
        if FormRoot.Width > (WorkArea.Right - WorkArea.Left) then
          FormRoot.Width := WorkArea.Right - WorkArea.Left;
        if FormRoot.Height > (WorkArea.Bottom - WorkArea.Top) then
          FormRoot.Height := WorkArea.Bottom - WorkArea.Top;
      end;
    end;
  finally
    ARoot.EnableAutoSizing;
  end;
end;

{ TDpiContext }

procedure TDpiContext.Init(ABaseDPI: Integer);
begin
  FCurrentDPI := ClampDPI(ABaseDPI);
  FScaleFactor := FCurrentDPI / DESIGN_DPI;
end;

function TDpiContext.UpdateForControl(AControl: TControl): Boolean;
var
  NewDPI: Integer;
begin
  if FCurrentDPI <= 0 then
    Init(DESIGN_DPI);

  NewDPI := GetControlDPI(AControl);
  Result := NewDPI <> FCurrentDPI;
  FCurrentDPI := NewDPI;
  FScaleFactor := FCurrentDPI / DESIGN_DPI;
end;

function TDpiContext.ApplyTo(ARoot: TWinControl; ANewDPI: Integer;
  AScaleFonts: Boolean): Boolean;
var
  TargetDPI: Integer;
begin
  if FCurrentDPI <= 0 then
    Init(DESIGN_DPI);

  if ANewDPI > 0 then
    TargetDPI := ClampDPI(ANewDPI)
  else
    TargetDPI := GetControlDPI(ARoot);

  if (ARoot = nil) or (TargetDPI = FCurrentDPI) then
    Exit(False);

  ScaleControlTree(ARoot, TargetDPI, FCurrentDPI, AScaleFonts);
  FCurrentDPI := TargetDPI;
  FScaleFactor := FCurrentDPI / DESIGN_DPI;
  Result := True;
end;

function TDpiContext.S(AValue: Integer): Integer;
begin
  if FCurrentDPI <= 0 then
    Exit(AValue);
  Result := ScaleDPI(AValue, FCurrentDPI, DESIGN_DPI);
end;

function TDpiContext.SF(AValue: Single): Single;
begin
  if FScaleFactor <= 0.0 then
    Exit(AValue);
  Result := AValue * FScaleFactor;
end;

{$IFDEF MSWINDOWS}
initialization
  EnsureWin32DpiProcs;
{$ENDIF}

end.
