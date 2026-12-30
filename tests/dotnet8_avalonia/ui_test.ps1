# UI test for ListDemo (Avalonia .NET 8: 10,000-item ListBox, data binding, button click).
# Other Avalonia test apps: -AppName (process name, window title, executable) and -ExpectedItems.
# Starts the app, clicks the button and scrolls the list with real mouse input,
# takes screenshots, and checks the app's own test log.
#
# Two modes:
#   Windows (default): starts ExePath directly. It brings the window to the front first. If that fails, or a
#                      click or wheel point is over another window, no input is sent and the run stops (exit 1).
#   Linux (-LinuxExe):  starts the same binary inside Ubuntu (WSL2) with wsl.exe. The app's
#                       window is shown through WSLg as a normal Windows window, so the same
#                       mouse input and screenshots apply. ExePath must be the Windows path
#                       of that same file, because the app writes its log next to it.
#                       The same focus and point checks apply as in Windows mode: no input is sent
#                       if ListDemo is not in front, or a click or wheel point is over another window.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File ui_test.ps1 -ExePath <path\ListDemo.exe> -OutDir <dir> -Label <name>
#   powershell -ExecutionPolicy Bypass -File ui_test.ps1 -ExePath <path\ListDemo> -LinuxExe /mnt/c/.../ListDemo -OutDir <dir> -Label <name>
# Exit codes: 0 = all checks PASS | 1 = at least one check FAIL | 2 = window never appeared
#
# Button position (ButtonX/ButtonY) is relative to the window's top-left corner in physical
# pixels. The defaults were measured at 125% display scaling; adjust them on other setups.

param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$LinuxExe = "",
    # Environment variables for the Linux process. The default turns on .NET invariant globalization,
    # because Ubuntu here has no ICU library (libicu). A real Linux deployment needs libicu installed
    # or this setting. Pass -LinuxEnv "" to test with ICU instead.
    [string]$LinuxEnv = "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1",
    [string]$Label = "run",
    [int]$ButtonX = 75,
    [int]$ButtonY = 60,
    [int]$Clicks = 3,
    [int]$WheelNotches = 5,
    # Pause between wheel notches. WSLg may merge notches sent too fast, so Linux runs use a longer pause.
    [int]$WheelDelayMs = 120,
    # Rounds of re-sending missing wheel notches (see the wheel section below).
    [int]$MaxWheelRetries = 2,
    [int]$ExpectedItems = 10000,
    # Process name (pkill -x), window title prefix (MainWindowTitle -like "<AppName>*") and executable name in Linux mode.
    # The default ListDemo keeps the behaviour of earlier runs.
    [string]$AppName = "ListDemo"
)

$ErrorActionPreference = "Stop"
# Any error that stops the script (for example a capture that keeps failing) must still stop the app.
# Without this, the failed P6 runs on 2026-12-22 left ListDemo running in WSL.
trap {
    if ($linuxMode) { & wsl.exe -d Ubuntu -- pkill -x $AppName | Out-Null }
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
    "SUMMARY: FAIL ($Label) - script error, app stopped: $($_.Exception.Message)"
    exit 1
}
Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Native {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, int dx, int dy, int dwData, IntPtr dwExtraInfo);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT pt);
    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    static uint ThreadOf(IntPtr hWnd) { uint pid; return GetWindowThreadProcessId(hWnd, out pid); }

    // The top-level window under a screen point (IntPtr.Zero if none).
    public static IntPtr RootWindowAt(int x, int y) {
        POINT p; p.X = x; p.Y = y;
        return GetAncestor(WindowFromPoint(p), 2);   // GA_ROOT = 2
    }

    // Makes hWnd the foreground window. Attaching to the foreground thread's input queue lets
    // SetForegroundWindow work when this process was not started by the foreground application.
    public static void ForceForeground(IntPtr hWnd) {
        IntPtr fg = GetForegroundWindow();
        uint fgThread = ThreadOf(fg);
        uint me = GetCurrentThreadId();
        bool attached = fgThread != 0 && fgThread != me && AttachThreadInput(me, fgThread, true);
        if (IsIconic(hWnd)) ShowWindow(hWnd, 9);   // SW_RESTORE, only for a minimized window
        BringWindowToTop(hWnd);
        SetForegroundWindow(hWnd);
        if (attached) AttachThreadInput(me, fgThread, false);
    }
}
"@

[void][Native]::SetProcessDPIAware()

# The window in front before the test starts. Focus goes back to it at the end (Windows mode).
$origFg = [Native]::GetForegroundWindow()

$linuxMode = [bool]$LinuxExe
$exeDir  = Split-Path -Parent $ExePath
$logPath = Join-Path $exeDir "app_test.log"
$shotDir = Join-Path $OutDir "shots_$Label"
New-Item -ItemType Directory -Force -Path $shotDir | Out-Null
if (Test-Path $logPath) { Remove-Item $logPath -Force }

$results = @()
function Check([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results += [pscustomobject]@{ Test = $name; Pass = $ok; Detail = $detail }
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}" -f $tag, $name, $detail
}

function Save-WindowShot([IntPtr]$hwnd, [string]$file) {
    $r = New-Object Native+RECT
    [void][Native]::GetWindowRect($hwnd, [ref]$r)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size $w, $h))
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

# Hash of the window body only (inner 80% of the capture, sampled every 6 px).
# The capture rectangle also contains whatever is behind the window, so whole-file hashes would
# change when a background window changes; this region is what the app itself draws.
function Get-RegionHash([string]$file) {
    $img = [System.Drawing.Bitmap]::FromFile($file)
    try {
        $x0 = [int]($img.Width * 0.10); $x1 = [int]($img.Width * 0.90)
        $y0 = [int]($img.Height * 0.10); $y1 = [int]($img.Height * 0.90)
        $sb = New-Object System.Text.StringBuilder
        for ($y = $y0; $y -lt $y1; $y += 6) {
            for ($x = $x0; $x -lt $x1; $x += 6) { [void]$sb.Append($img.GetPixel($x, $y).ToArgb()).Append(",") }
        }
        $sha = [Security.Cryptography.SHA256]::Create()
        return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($sb.ToString())))).Replace("-", "")
    } finally { $img.Dispose() }
}

# Launch
$proc = $null
if ($linuxMode) {
    # --cd and env avoid shell quoting, so the paths and variables reach the process intact.
    $linuxDir = $LinuxExe.Substring(0, $LinuxExe.LastIndexOf("/"))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "wsl.exe"
    $psi.Arguments = "-d Ubuntu --cd $linuxDir -- env $LinuxEnv ./$AppName"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
} else {
    $proc = Start-Process -FilePath $ExePath -WorkingDirectory $exeDir -PassThru
}

function Stop-App {
    if ($linuxMode) { & wsl.exe -d Ubuntu -- pkill -x $AppName | Out-Null }
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
}

# Give focus back to the window that was in front before the test (both modes).
function Restore-Focus {
    if ($origFg -ne [IntPtr]::Zero) { [Native]::ForceForeground($origFg) }
}

# Wait for the main window
$hwnd = [IntPtr]::Zero
for ($i = 0; $i -lt 60 -and $hwnd -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 500
    if ($linuxMode) {
        # WSLg adds the distro name to the window title ("ListDemo (Ubuntu)"), so match by prefix.
        $w = Get-Process | Where-Object { $_.MainWindowTitle -like "$AppName*" } | Select-Object -First 1
        if ($w) { $hwnd = $w.MainWindowHandle }
    } else {
        $proc.Refresh()
        if ($proc.HasExited) { break }
        $hwnd = $proc.MainWindowHandle
    }
}
if ($hwnd -eq [IntPtr]::Zero) {
    Check "window appears" $false "no window titled $AppName"
    Stop-App
    "SUMMARY: FAIL ($Label) - window never appeared"
    exit 2
}
if ($linuxMode) { $titleInfo = "title: $AppName (WSLg)" } else { $titleInfo = "title: $($proc.MainWindowTitle)" }
Check "window appears" $true $titleInfo

# Wait until the window content stops changing (three identical screenshots in a row, 500 ms apart).
# A fixed sleep was not enough on a cold start: the 10,000-item list was still being laid out.
function Wait-ScreenStable([IntPtr]$hwnd) {
    $prev = ""; $same = 0; $tmp = Join-Path $env:TEMP "bs_stable_probe.png"
    for ($t = 1; $t -le 40; $t++) {
        Start-Sleep -Milliseconds 500
        Save-WindowShot $hwnd $tmp
        $h = Get-RegionHash $tmp
        if ($h -eq $prev) { $same++ } else { $same = 0 }
        $prev = $h
        if ($same -ge 3) { return $t }
    }
    return -1
}
$settleTicks = Wait-ScreenStable $hwnd
Check "UI rendered and stable before input" ($settleTicks -gt 0) "stable after $settleTicks x 500 ms"

# Both modes: mouse input goes to the window in front, so ListDemo must be in front before any input.
# (Linux mode used a plain SetForegroundWindow until 2026-12-22; it did not bring the WSLg window to the front.)
[Native]::ForceForeground($hwnd)
Start-Sleep -Milliseconds 300
$r = New-Object Native+RECT
[void][Native]::GetWindowRect($hwnd, [ref]$r)
$front = ([Native]::GetForegroundWindow() -eq $hwnd)
Check "$AppName is in front before input" $front "if not, no mouse input was sent (the screen may be locked)"
if (-not $front) {
    Stop-App
    Restore-Focus
    "SUMMARY: FAIL ($Label) - $AppName could not be brought to the front; no mouse input was sent"
    exit 1
}
$shotStart = Join-Path $shotDir "01_start.png"
Save-WindowShot $hwnd $shotStart

# Button clicks with real mouse input. In both modes a click is sent only if its point is over ListDemo.
$cx = $r.Left + $ButtonX
$cy = $r.Top + $ButtonY
if ([Native]::RootWindowAt($cx, $cy) -ne $hwnd) {
    Check "click point is over $AppName" $false "point=($cx,$cy) is over another window; no click was sent"
    Stop-App
    Restore-Focus
    "SUMMARY: FAIL ($Label) - the click point is over another window; no input was sent"
    exit 1
}
[void][Native]::SetCursorPos($cx, $cy)
Start-Sleep -Milliseconds 200
for ($c = 0; $c -lt $Clicks; $c++) {
    [Native]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [Native]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
}
Start-Sleep -Milliseconds 500
$shotClicks = Join-Path $shotDir "02_after_clicks.png"
Save-WindowShot $hwnd $shotClicks

# Wheel scroll over the middle of the window (the list fills the lower part)
$lx = $r.Left + [int](($r.Right - $r.Left) / 2)
$ly = $r.Top + [int](($r.Bottom - $r.Top) * 0.6)
if ([Native]::RootWindowAt($lx, $ly) -ne $hwnd) {
    Check "wheel point is over $AppName" $false "point=($lx,$ly) is over another window; no wheel input was sent"
    Stop-App
    Restore-Focus
    "SUMMARY: FAIL ($Label) - the wheel point is over another window; no input was sent"
    exit 1
}
[void][Native]::SetCursorPos($lx, $ly)
Start-Sleep -Milliseconds 200
# Settle: a small move inside the list, then wait, so the window has the pointer before the first notch
[void][Native]::SetCursorPos($lx + 2, $ly + 2)
Start-Sleep -Milliseconds 500

# Count the app's own "wheel delta" lines (the app logs one per wheel event it receives).
function Get-WheelCount {
    if (-not (Test-Path $logPath)) { return 0 }
    return @(Select-String -Path $logPath -Pattern "wheel delta" -SimpleMatch).Count
}
$wheelBefore = Get-WheelCount
for ($n = 0; $n -lt $WheelNotches; $n++) {
    [Native]::mouse_event(0x0800, 0, 0, -120, [IntPtr]::Zero)
    Start-Sleep -Milliseconds $WheelDelayMs
}
# WSLg sometimes drops a notch (see the known-issue note in run_linux_test.ps1). Re-send only the missing notches,
# up to $MaxWheelRetries rounds, and report how many rounds were needed. A failure after all rounds still FAILs.
Start-Sleep -Milliseconds 1500
$wheelRetries = 0
$delivered = (Get-WheelCount) - $wheelBefore
while ($delivered -lt $WheelNotches -and $wheelRetries -lt $MaxWheelRetries) {
    $wheelRetries++
    $missing = $WheelNotches - $delivered
    [void][Native]::SetCursorPos($lx + 2, $ly + 2)
    Start-Sleep -Milliseconds 300
    for ($n = 0; $n -lt $missing; $n++) {
        [Native]::mouse_event(0x0800, 0, 0, -120, [IntPtr]::Zero)
        Start-Sleep -Milliseconds $WheelDelayMs
    }
    Start-Sleep -Milliseconds 1500
    $delivered = (Get-WheelCount) - $wheelBefore
}
Start-Sleep -Milliseconds 800
$shotScroll = Join-Path $shotDir "03_after_scroll.png"
Save-WindowShot $hwnd $shotScroll

if ($linuxMode) {
    Check "app still running after input" ([Native]::IsWindow($hwnd)) "window still open"
} else {
    $proc.Refresh()
    Check "app still running after input" (-not $proc.HasExited)
}
Stop-App
Restore-Focus

# Checks against the app's own log
$log = @()
if (Test-Path $logPath) { $log = @(Get-Content $logPath -Encoding UTF8) }

$openedLine = @($log | Where-Object { $_ -match "window opened; items=(\d+)" })
$items = -1
if ($openedLine.Count -gt 0) { $items = [int]([regex]::Match($openedLine[-1], "items=(\d+)").Groups[1].Value) }
Check "list bound to $ExpectedItems items" ($items -eq $ExpectedItems) "items=$items"

$clickLines = @($log | Where-Object { $_ -match "button click #\d+" })
Check "button click handled $Clicks times" ($clickLines.Count -eq $Clicks) "logged clicks=$($clickLines.Count)"

$wheelLines = @($log | Where-Object { $_ -match "wheel delta" })
Check "wheel input reached the list $WheelNotches times" ($wheelLines.Count -eq $WheelNotches) "logged wheel events=$($wheelLines.Count), resend rounds=$wheelRetries"

$offsets = @($log | Where-Object { $_ -match "scroll offset.y=" } | ForEach-Object {
    [double]([regex]::Match($_, "offset.y=([-\d\.,]+)").Groups[1].Value -replace ",", ".")
})
$lastOffset = 0.0
if ($offsets.Count -gt 0) { $lastOffset = $offsets[-1] }
Check "list scrolled (offset increased)" ($lastOffset -gt 0) "last offset.y=$lastOffset"

# Screenshot checks: the window content must change after clicks and after scrolling
$h1 = Get-RegionHash $shotStart
$h2 = Get-RegionHash $shotClicks
$h3 = Get-RegionHash $shotScroll
Check "screen changed after clicks" ($h1 -ne $h2) "shots: $shotDir"
Check "screen changed after scroll" ($h2 -ne $h3) "shots: $shotDir"

$fail = @($results | Where-Object { -not $_.Pass }).Count
$pass = $results.Count - $fail
if ($fail -eq 0) { $verdict = "PASS" } else { $verdict = "FAIL" }
"SUMMARY: $verdict ($Label) - $pass passed, $fail failed"
if ($fail -eq 0) { exit 0 } else { exit 1 }
