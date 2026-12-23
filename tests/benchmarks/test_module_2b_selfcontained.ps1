# Benchmark for Module 2B: self-contained publish (spec 17.1; decision N-S1 = refuse, option C).
#
#   Group S  input = a folder: the self-contained linux-x64 publish of the Avalonia test app
#            (tests\dotnet8_avalonia\ListDemo). It carries the whole .NET 8 runtime (193 DLLs).
#     S0     precondition: the self-contained runtimeconfig.json has includedFrameworks, and the
#            framework-dependent one does not (the signal bs must use, and its control)
#     S1     bs.exe refuses the folder: exit 65, and the message says that a self-contained publish is not
#            supported and names framework-dependent publish as the fix (Chinese or English wording)
#     S2     --out is not created
#     S3     the input folder is unchanged: SHA256 of every file, before and after S1
#     S4     regression: a framework-dependent publish of the same app still passes the folder route (exit 0)
#
#   Not covered (no decision yet, spec 17.1): a single .dll taken from a self-contained folder.
#   Every bs run has a watchdog (-WatchdogSec). Before the feature exists, S1 pushes the whole runtime
#   through 1A, 2A and Obfuscar, so the watchdog is what lets a red run finish.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_module_2b_selfcontained.ps1 -ObfuscarDll <path>\GlobalTools.dll
#   (or set the environment variable BS_OBFUSCAR_DLL). For a quick red check add -WatchdogSec 240.
#
# Exit codes: 0 = all PASS | 1 = at least one FAIL | 2 = prerequisite missing (dotnet, Obfuscar, the test app,
#             or a publish failed) | 3 = bs.exe or a child tool is not built yet (nothing was run)

param([string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL, [int]$WatchdogSec = 1800)

$ErrorActionPreference = "Stop"
$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo      = (Resolve-Path (Join-Path $here "..\..")).Path
$dotnetDir = Join-Path $repo "src\dotnet"
$bsBuilt   = Join-Path $dotnetDir "module_2b\bs.exe"
$avSrc     = Join-Path $repo "tests\dotnet8_avalonia\ListDemo"
$utf8NoBom = New-Object Text.UTF8Encoding($false)
# Wording of the refusal: the Chinese words for "self-contained" and "framework-dependent", or the English ones.
$reSelf    = [regex]::Unescape('\u81ea\u5305\u542b') + '|self-contained'
$reFd      = [regex]::Unescape('\u6846\u67b6\u4f9d\u8d56') + '|framework-dependent'

# ---------- prerequisites ----------
if (-not $ObfuscarDll -or -not (Test-Path -LiteralPath $ObfuscarDll)) {
    Write-Host "[missing] Obfuscar GlobalTools.dll: pass -ObfuscarDll or set BS_OBFUSCAR_DLL" -ForegroundColor Red
    exit 2
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    Write-Host "[missing] dotnet SDK (8.0 or newer)" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $avSrc "ListDemo.csproj"))) {
    Write-Host "[missing] test app: $avSrc" -ForegroundColor Red
    exit 2
}
$childBuilt = @(
    (Join-Path $dotnetDir "module_1a\module_1a.exe"),
    (Join-Path $dotnetDir "module_1a\dnlib.dll"),
    (Join-Path $dotnetDir "module_1b\module_1b.exe"),
    (Join-Path $dotnetDir "module_1c\module_1c.exe"),
    (Join-Path $dotnetDir "module_2a\module_2a.exe")
)
$required = @($bsBuilt) + $childBuilt
$notBuilt = @($required | Where-Object { -not (Test-Path -LiteralPath $_) })
if ($notBuilt.Count -gt 0) {
    Write-Host "[not built] these files are missing, so nothing was run:" -ForegroundColor Yellow
    foreach ($m in $notBuilt) { Write-Host "  $m" -ForegroundColor Yellow }
    exit 3
}

$work = Join-Path $env:TEMP ("bs_2b_sc_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

# Flat tool folder: what --bin-dir points to (bs.exe and its children side by side).
$dist = Join-Path $work "dist"
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item -LiteralPath $bsBuilt -Destination $dist
foreach ($f in $childBuilt) { Copy-Item -LiteralPath $f -Destination $dist }
$bs = Join-Path $dist "bs.exe"

$results = New-Object System.Collections.ArrayList
function Check([string]$grp, [string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Group = $grp; Name = $name; Pass = $ok })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}  {3}" -f $tag, $grp, $name, $detail
}
function Get-Sha([string]$path) { return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
function Read-Json([string]$path) { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
function Get-Manifest([string]$dir) {
    # One line per file under $dir: relative path and SHA256, in path order.
    $root = (Resolve-Path -LiteralPath $dir).Path
    $rows = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName)) {
        $rows += ($f.FullName.Substring($root.Length) + " " + (Get-Sha $f.FullName))
    }
    return ($rows -join "`n")
}
function Quote-Arg([string]$a) {
    if ($a -eq "" -or $a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}
function Stop-Tree([int]$procId) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & taskkill /T /F /PID $procId 2>&1 | Out-Null
    $ErrorActionPreference = $prev
}
# Runs $exe under a watchdog. Code is -999 when the watchdog had to kill the process tree.
function Invoke-Bounded([string]$exe, [string[]]$argList, [int]$watchdogMs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($argList | ForEach-Object { Quote-Arg $_ }) -join " ")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # bs.exe writes its Chinese text in the system OEM code page (936 = GBK on this machine).
    # Read its output with that same code page. Without this, .NET reads the output with the
    # console code page of the calling shell (65001 in the failing run), and the Chinese words do not match.
    $psi.StandardOutputEncoding = [Text.Encoding]::GetEncoding(936)
    $psi.StandardErrorEncoding = [Text.Encoding]::GetEncoding(936)
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()
    $p.StandardInput.Close()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $killed = $false
    if (-not $p.WaitForExit($watchdogMs)) {
        $killed = $true
        Stop-Tree $p.Id
        [void]$p.WaitForExit(10000)
    }
    [void]$outTask.Wait(10000)
    [void]$errTask.Wait(10000)
    $text = ""
    if ($outTask.IsCompleted) { $text += $outTask.Result }
    if ($errTask.IsCompleted) { $text += $errTask.Result }
    $code = -999
    if (-not $killed) { $code = $p.ExitCode }
    return [pscustomobject]@{ Code = $code; Out = $text; Killed = $killed }
}

# ---------- publishes ----------
# Built from a copy of the project, so the publish does not write into the repo's bin and obj folders.
$src = Join-Path $work "ListDemo_src"
New-Item -ItemType Directory -Force -Path $src | Out-Null
Get-ChildItem -LiteralPath $avSrc -Force | Where-Object { $_.Name -notin @("bin", "obj") } | Copy-Item -Destination $src -Recurse -Force
$avProj = Join-Path $src "ListDemo.csproj"

$scOut = Join-Path $work "pub_selfcontained"
$ErrorActionPreference = "Continue"
$scLog = (& dotnet publish $avProj -c Release -r linux-x64 --self-contained true -o $scOut --nologo 2>&1 | Out-String)
$scCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($scCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $scOut "ListDemo.dll"))) {
    Write-Host "[publish failed] self-contained linux-x64 (exit $scCode):" -ForegroundColor Red
    $scLog
    exit 2
}

$fdOut = Join-Path $work "pub_frameworkdep"
$ErrorActionPreference = "Continue"
$fdLog = (& dotnet publish $avProj -c Release -o $fdOut --nologo 2>&1 | Out-String)
$fdCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($fdCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $fdOut "ListDemo.dll"))) {
    Write-Host "[publish failed] framework-dependent (exit $fdCode):" -ForegroundColor Red
    $fdLog
    exit 2
}
$scDlls = @(Get-ChildItem -LiteralPath $scOut -Filter *.dll).Count

# ---------- S0: precondition ----------
$scRc = Join-Path $scOut "ListDemo.runtimeconfig.json"
$fdRc = Join-Path $fdOut "ListDemo.runtimeconfig.json"
$s0Ok = $false
if ((Test-Path -LiteralPath $scRc) -and (Test-Path -LiteralPath $fdRc)) {
    $s0Ok = ($null -ne (Read-Json $scRc).runtimeOptions.includedFrameworks) -and ($null -eq (Read-Json $fdRc).runtimeOptions.includedFrameworks)
}
Check "S" "S0 precondition: self-contained runtimeconfig.json has includedFrameworks; framework-dependent one does not" $s0Ok ("self-contained folder has $scDlls DLLs")

# ---------- S1 to S3: the self-contained folder is refused ----------
$s1Out = Join-Path $work "s1_out"
$manBefore = Get-Manifest $scOut
$r1 = Invoke-Bounded $bs @("protect", $scOut, "--out", $s1Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll) ($WatchdogSec * 1000)
$manAfter = Get-Manifest $scOut
$wd1 = ""
if ($r1.Killed) { $wd1 = " (watchdog: bs.exe still running after $WatchdogSec s)" }
$msgOk = ($r1.Out -match $reSelf) -and ($r1.Out -match $reFd)
Check "S" "S1 self-contained folder: exit 65; message says self-contained is not supported and names framework-dependent publish" ((-not $r1.Killed) -and ($r1.Code -eq 65) -and $msgOk) ("exit " + $r1.Code + $wd1)
Check "S" "S2 --out not created" (-not (Test-Path -LiteralPath $s1Out)) ""
Check "S" "S3 input folder unchanged (SHA256 of every file before and after S1)" ($manBefore -ceq $manAfter) ""

# ---------- S4: regression ----------
$s4Out = Join-Path $work "s4_out"
$r4 = Invoke-Bounded $bs @("protect", $fdOut, "--out", $s4Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll) ($WatchdogSec * 1000)
$wd4 = ""
if ($r4.Killed) { $wd4 = " (watchdog: bs.exe still running after $WatchdogSec s)" }
$s4Ok = (-not $r4.Killed) -and ($r4.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $s4Out "protected\ListDemo.dll"))
Check "S" "S4 regression: framework-dependent publish of the same app: exit 0, protected\ListDemo.dll written" $s4Ok ("exit " + $r4.Code + $wd4)

# ---------- summary ----------
Write-Output ""
Write-Output "---"
$items = @($results | Where-Object { $_.Group -eq "S" })
$p = @($items | Where-Object { $_.Pass }).Count
Write-Output ("group S: {0} of {1} PASS" -f $p, $items.Count)
$fails = @($results | Where-Object { -not $_.Pass }).Count
if ($fails -eq 0) {
    Write-Output "SUMMARY: PASS - all checks"
    exit 0
}
Write-Output "SUMMARY: FAIL - $fails check(s)"
exit 1
