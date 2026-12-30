# Benchmark for the Linux package (spec: src\dotnet\linux_package\spec.md; decisions L1-L4 confirmed 2026-12-22).
# Written before the feature code (STEP 2 of CLAUDE.md). Until src\dotnet\linux_package\build_linux_package.ps1
# exists, B0 and every P check FAIL (no package is produced) and P6 is NOT RUN.
# Files are written to a temp folder. The UI screenshots go to tests\dotnet8_avalonia\out\linux_package_ui (only with -RunUi).
#
#   Group B0  the builder runs and exits 0 (spec 3.1).
#   Group P   checks on the package and on the builder's work folder (spec 6):
#     P1  the app (-AppName) is an ELF file
#     P2  no Windows native library: no runtimes\win* file and no PE file without a CLI header
#     P3  libSkiaSharp.so is present, there is at least one .so, and every .so is ELF
#     P4  bs.exe report checks n1, n2, n4-n8 are PASS (the same list as group DV in test_module_2b_dir.ps1);
#         <AppName>.dll differs from the publish folder
#     P5  every file bs.exe did not protect (report "included") is byte-identical to the publish folder (n7);
#         no .pdb in the package
#     P6  WSL2 UI test (ui_test.ps1 -LinuxExe): the plain publish and the package each exit 0.
#         Moves the mouse: NOT RUN without -RunUi.
#     P7  framework-dependent (L1): no System.Private.CoreLib.dll and no libcoreclr.so in the package
#     P8  INSTALL_LINUX.txt names .NET 8, libicu, the five X11 libraries and chmod +x (L2, L3)
#     P9  <AppName>.runtimeconfig.json does not turn on System.Globalization.Invariant (L3)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_linux_package.ps1 [-ObfuscarDll <path>\GlobalTools.dll] [-SyslibsDir <dir>] [-RunUi] [-KeepWork]
#                                      [-ProjectPath <csproj>] [-AppName <name>] [-ProtectExclude "<patterns>"] [-ExpectedItems <n>]
#                                      [-ButtonX <px>] [-ButtonY <px>] [-UiOutDir <dir>]
#   (or set BS_OBFUSCAR_DLL; default -ObfuscarDll: dist\obfuscar\GlobalTools.dll;
#    default -SyslibsDir: tests\dotnet8_avalonia\out\linux\syslibs;
#    defaults = the ListDemo test app: -ProjectPath tests\dotnet8_avalonia\ListDemo\ListDemo.csproj, -AppName ListDemo,
#    -ExpectedItems 10000, -ButtonX 95, -ButtonY 87, -UiOutDir tests\dotnet8_avalonia\out\linux_package_ui;
#    -ProtectExclude has no default. Another app passes its own values, e.g. an Avalonia app:
#    -ProjectPath <folder>\MyApp.csproj -AppName MyApp -ProtectExclude "Avalonia*.dll" -ExpectedItems 1000)
#
# Exit codes: 0 = all PASS, no NOT RUN | 1 = at least one FAIL | 2 = prerequisite missing
#             3 = dist\bs.exe missing (nothing was run) | 4 = no FAIL, but NOT RUN items

param(
    [string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL,
    [string]$SyslibsDir = "",
    [switch]$RunUi,
    [switch]$KeepWork,
    # Defaults = the ListDemo test app. Another Avalonia app passes its own values (see the usage above).
    [string]$ProjectPath = "",
    [string]$AppName = "ListDemo",
    # Patterns separated by ";", passed to bs.exe as --exclude (via build_linux_package.ps1). Empty = none.
    [string]$ProtectExclude = "",
    # P6 only: the expected item count, and the click point (physical pixels from the window's top-left, ui_test.ps1).
    [int]$ExpectedItems = 10000,
    [int]$ButtonX = 95,
    [int]$ButtonY = 87,
    # Screenshots of the P6 UI runs. Empty = tests\dotnet8_avalonia\out\linux_package_ui.
    [string]$UiOutDir = ""
)

$ErrorActionPreference = "Stop"
$here    = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo    = (Resolve-Path (Join-Path $here "..\..")).Path
$dist    = Join-Path $repo "dist"
$bsExe   = Join-Path $dist "bs.exe"
$builder = Join-Path $repo "src\dotnet\linux_package\build_linux_package.ps1"
if (-not $ProjectPath) { $ProjectPath = Join-Path $repo "tests\dotnet8_avalonia\ListDemo\ListDemo.csproj" }
$ProjectPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ProjectPath)
$avProj = $ProjectPath
$uiTest  = Join-Path $repo "tests\dotnet8_avalonia\ui_test.ps1"
$uiOut   = Join-Path $repo "tests\dotnet8_avalonia\out\linux_package_ui"
if ($UiOutDir) { $uiOut = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($UiOutDir) }
if (-not $ObfuscarDll) { $ObfuscarDll = Join-Path $dist "obfuscar\GlobalTools.dll" }
if (-not $SyslibsDir)  { $SyslibsDir  = Join-Path $repo "tests\dotnet8_avalonia\out\linux\syslibs" }

# ---------- prerequisites ----------
if (-not (Test-Path -LiteralPath $ObfuscarDll)) {
    Write-Host "[missing] Obfuscar GlobalTools.dll: $ObfuscarDll (pass -ObfuscarDll or set BS_OBFUSCAR_DLL)" -ForegroundColor Red
    exit 2
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    Write-Host "[missing] dotnet SDK (8.0 or newer)" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $avProj)) {
    Write-Host "[missing] test app: $avProj" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $bsExe)) {
    Write-Host "[not built] $bsExe is missing (run deploy.ps1); nothing was run" -ForegroundColor Yellow
    exit 3
}

# ---------- work folder and names ----------
$work   = Join-Path $env:TEMP ("bs_linux_pkg_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$pkg    = Join-Path $work "package"
$bwork  = Join-Path $work "builder"
$pubDir = Join-Path $bwork "publish"
$bsOut  = Join-Path $bwork "bs"
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

$Names = [ordered]@{
    P1 = "$AppName is an ELF file (7F 45 4C 46)"
    P2 = "no Windows native library: no runtimes\win* file, no PE file without a CLI header"
    P3 = "libSkiaSharp.so present, at least one .so, every .so is ELF"
    P4 = "bs.exe report checks n1, n2, n4-n8 = PASS; $AppName.dll differs from the publish folder"
    P5 = "files bs.exe did not protect are byte-identical to the publish folder (n7); no .pdb in the package"
    P6 = "WSL2 UI test: publish and package both exit 0 (ui_test.ps1 -LinuxExe)"
    P7 = "framework-dependent (L1): no System.Private.CoreLib.dll and no libcoreclr.so"
    P8 = "INSTALL_LINUX.txt names .NET 8, libicu, the five X11 libraries and chmod +x"
    P9 = "$AppName.runtimeconfig.json does not turn on System.Globalization.Invariant (L3)"
}
$pkgNote = "no package folder: the builder did not produce it"

# ---------- helpers ----------
$results    = New-Object System.Collections.ArrayList
$notRunList = New-Object System.Collections.ArrayList
function Check([string]$grp, [string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Group = $grp; Name = $name; Pass = $ok })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}  {3}" -f $tag, $grp, $name, $detail
}
function NotRun([string]$grp, [string]$name, [string]$why) {
    [void]$notRunList.Add("$grp $name")
    "NOT RUN  {0}  {1}  ({2})" -f $grp, $name, $why
}
function Invoke-Tool([string]$exe, [string[]]$argList) {
    $ErrorActionPreference = "Continue"
    $out = (& $exe @argList 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = $out }
}
function Get-ShaSafe([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}
function Test-SameFile([string]$a, [string]$b) {
    $ha = Get-ShaSafe $a
    $hb = Get-ShaSafe $b
    return (($null -ne $ha) -and ($ha -eq $hb))
}
function Test-DiffFile([string]$a, [string]$b) {
    $ha = Get-ShaSafe $a
    $hb = Get-ShaSafe $b
    return (($null -ne $ha) -and ($null -ne $hb) -and ($ha -ne $hb))
}
function Read-Head([string]$path, [int]$count) {
    $fs = [IO.File]::OpenRead($path)
    try {
        $buf = New-Object byte[] $count
        $n = $fs.Read($buf, 0, $count)
    } finally {
        $fs.Close()
    }
    return [pscustomobject]@{ Bytes = $buf; Count = $n }
}
function Test-Elf([string]$path) {
    $h = Read-Head $path 4
    return (($h.Count -eq 4) -and ($h.Bytes[0] -eq 0x7F) -and ($h.Bytes[1] -eq 0x45) -and ($h.Bytes[2] -eq 0x4C) -and ($h.Bytes[3] -eq 0x46))
}
function Get-PeKind([string]$path) {
    # 'managed' = PE file with a CLI header; 'native' = PE file without one;
    # 'unknown' = starts with MZ but the headers cannot be read; $null = not a PE file
    $h = Read-Head $path 4096
    $b = $h.Bytes
    $n = $h.Count
    if (($n -lt 64) -or ($b[0] -ne 0x4D) -or ($b[1] -ne 0x5A)) { return $null }
    $e = [BitConverter]::ToInt32($b, 0x3C)
    if (($e -lt 0) -or (($e + 256) -gt $n)) { return 'unknown' }
    if (($b[$e] -ne 0x50) -or ($b[$e + 1] -ne 0x45) -or ($b[$e + 2] -ne 0) -or ($b[$e + 3] -ne 0)) { return $null }
    $magic = [BitConverter]::ToUInt16($b, $e + 24)
    if ($magic -eq 0x10B) { $dd = $e + 24 + 96 } elseif ($magic -eq 0x20B) { $dd = $e + 24 + 112 } else { return 'unknown' }
    # data directory 14 = CLI header (COM descriptor); RVA 0 means no CLI header
    $cliRva = [BitConverter]::ToUInt32($b, $dd + 14 * 8)
    if ($cliRva -ne 0) { return 'managed' }
    return 'native'
}
function Read-ReportOrNull([string]$outDir) {
    $rp = Join-Path $outDir "bs-report.json"
    if (-not (Test-Path -LiteralPath $rp)) { return $null }
    try { return (Get-Content -LiteralPath $rp -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Get-ReportStatus($rep, [string]$id) {
    if ($null -eq $rep) { return "(no report)" }
    $c = @($rep.checks | Where-Object { $_.id -eq $id })
    if ($c.Count -eq 0) { return "(missing)" }
    return [string]$c[0].status
}
function To-WslPath([string]$winPath) {
    $full = [IO.Path]::GetFullPath($winPath)
    $drive = $full.Substring(0, 1).ToLower()
    $rest = $full.Substring(2) -replace "\\", "/"
    return "/mnt/$drive$rest"
}
function Det([string]$text) {
    if ($havePkg) { return $text }
    return $pkgNote
}

# ---------- group B0: the builder ----------
if (-not (Test-Path -LiteralPath $builder)) {
    Check "B0" "builder runs and exits 0 (spec 3.1)" $false "missing: $builder"
} else {
    $bArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $builder, "-OutDir", $pkg, "-WorkDir", $bwork, "-ObfuscarDll", $ObfuscarDll, "-ProjectPath", $ProjectPath, "-AppName", $AppName)
    if ($ProtectExclude) { $bArgs += @("-ProtectExclude", $ProtectExclude) }
    $bo = Invoke-Tool "powershell" $bArgs
    Check "B0" "builder runs and exits 0 (spec 3.1)" ($bo.Code -eq 0) "exit=$($bo.Code)"
    if ($bo.Code -ne 0) {
        "      builder output (last 30 lines):"
        foreach ($line in @($bo.Out -split "`n" | Select-Object -Last 30)) { "      | " + $line.TrimEnd() }
    }
}

# ---------- group P ----------
$havePkg = Test-Path -LiteralPath $pkg
$rep = Read-ReportOrNull $bsOut
$incl = @()
if (($null -ne $rep) -and ($null -ne $rep.included)) { $incl = @($rep.included | ForEach-Object { [string]$_ }) }
$pkgAll = @()
if ($havePkg) { $pkgAll = @(Get-ChildItem -LiteralPath $pkg -Recurse -File) }

# P1: main program is ELF
$main = Join-Path $pkg $AppName
$p1ok = $havePkg -and (Test-Path -LiteralPath $main -PathType Leaf) -and (Test-Elf $main)
Check "P1" $Names.P1 $p1ok (Det "")

# P2: no Windows native library
$winRt = @(); $nativeFiles = @(); $unknownPe = @()
if ($havePkg) {
    $winRt = @($pkgAll | Where-Object { $_.FullName -match '[\\/]runtimes[\\/]win' } | ForEach-Object { $_.FullName.Substring($pkg.TrimEnd('\').Length + 1) })
    foreach ($f in $pkgAll) {
        $k = Get-PeKind $f.FullName
        if ($k -eq 'native') { $nativeFiles += $f.Name } elseif ($k -eq 'unknown') { $unknownPe += $f.Name }
    }
}
$p2ok = $havePkg -and ($winRt.Count -eq 0) -and ($nativeFiles.Count -eq 0) -and ($unknownPe.Count -eq 0)
Check "P2" $Names.P2 $p2ok (Det ("runtimes\win* files: " + $winRt.Count + "; native PE: " + ($nativeFiles -join ", ") + "; unreadable PE: " + ($unknownPe -join ", ")))

# P3: .so files
$sos = @(); $badSo = @(); $skia = $false
if ($havePkg) {
    $sos = @($pkgAll | Where-Object { $_.Name -match '\.so(\.|$)' })
    $badSo = @($sos | Where-Object { -not (Test-Elf $_.FullName) } | ForEach-Object { $_.Name })
    $skia = (@($sos | Where-Object { $_.Name -eq 'libSkiaSharp.so' }).Count -gt 0)
}
$p3ok = $havePkg -and ($sos.Count -gt 0) -and ($badSo.Count -eq 0) -and $skia
Check "P3" $Names.P3 $p3ok (Det ("so files: " + $sos.Count + "; not ELF: " + ($badSo -join ", ") + "; libSkiaSharp.so present: " + $skia))

# P4: bs.exe report (same list as group DV in test_module_2b_dir.ps1) and the protected main DLL
foreach ($id in @("n1", "n2", "n4", "n5", "n6", "n7", "n8")) {
    $st = Get-ReportStatus $rep $id
    Check "P4" ("bs.exe report " + $id + " = PASS") ($st -eq "PASS") "status=$st"
}
$p4dll = Test-DiffFile (Join-Path $pkg ($AppName + ".dll")) (Join-Path $pubDir ($AppName + ".dll"))
Check "P4" ($AppName + ".dll bytes differ from the publish folder (protected)") $p4dll (Det "")

# P5: files bs.exe did not protect are byte-identical to the publish folder; no .pdb in the package
$p5diff = @(); $pdbInPkg = @()
if ($havePkg -and (Test-Path -LiteralPath $pubDir)) {
    foreach ($f in @(Get-ChildItem -LiteralPath $pubDir -Recurse -File | Where-Object { $_.Extension -ne ".pdb" })) {
        $rel = $f.FullName.Substring($pubDir.TrimEnd('\').Length + 1)
        if (($incl -contains $rel) -or ($incl -contains $f.Name)) { continue }
        if (-not (Test-SameFile $f.FullName (Join-Path $pkg $rel))) { $p5diff += $rel }
    }
    $pdbInPkg = @($pkgAll | Where-Object { $_.Extension -eq ".pdb" })
}
$p5ok = $havePkg -and (Test-Path -LiteralPath $pubDir) -and ($p5diff.Count -eq 0) -and ($pdbInPkg.Count -eq 0)
Check "P5" $Names.P5 $p5ok (Det ("not protected and not identical: " + (@($p5diff | Select-Object -First 5) -join "; ") + "; .pdb in package: " + $pdbInPkg.Count))

# P6: WSL2 UI test (moves the mouse)
if (-not $RunUi) {
    NotRun "P6" $Names.P6 "moves the mouse; run with -RunUi after the user's OK"
} elseif (-not $havePkg) {
    Check "P6" $Names.P6 $false $pkgNote
} elseif (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    NotRun "P6" $Names.P6 "wsl.exe not found (WSL2 is needed)"
} elseif (-not (Test-Path -LiteralPath $SyslibsDir)) {
    NotRun "P6" $Names.P6 "X11 libraries not found at $SyslibsDir (see run_linux_test.ps1 step 3)"
} else {
    New-Item -ItemType Directory -Force -Path $uiOut | Out-Null
    $syslibsWsl = To-WslPath $SyslibsDir
    $linuxEnv = "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 LD_LIBRARY_PATH=$syslibsWsl/usr/lib/x86_64-linux-gnu"
    $common = @("-LinuxEnv", $linuxEnv, "-ButtonX", "$ButtonX", "-ButtonY", "$ButtonY", "-WheelDelayMs", "600", "-OutDir", $uiOut, "-AppName", $AppName, "-ExpectedItems", "$ExpectedItems")
    $ErrorActionPreference = "Continue"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $uiTest -ExePath (Join-Path $pubDir $AppName) -LinuxExe ((To-WslPath $pubDir) + "/" + $AppName) -Label linux_plain @common
    $plainCode = $LASTEXITCODE
    & powershell -NoProfile -ExecutionPolicy Bypass -File $uiTest -ExePath (Join-Path $pkg $AppName) -LinuxExe ((To-WslPath $pkg) + "/" + $AppName) -Label linux_package @common
    $pkgCode = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    Check "P6" $Names.P6 (($plainCode -eq 0) -and ($pkgCode -eq 0)) "plain exit=$plainCode; package exit=$pkgCode; screenshots: $uiOut"
}

# P7: framework-dependent
$rtFiles = @()
if ($havePkg) { $rtFiles = @($pkgAll | Where-Object { $_.Name -in @("System.Private.CoreLib.dll", "libcoreclr.so") } | ForEach-Object { $_.Name }) }
$p7ok = $havePkg -and ($rtFiles.Count -eq 0)
Check "P7" $Names.P7 $p7ok (Det ("runtime files found: " + ($rtFiles -join ", ")))

# P8: install note
$tokens = @(".NET 8", "libicu", "libice6", "libsm6", "libxi6", "libxext6", "libxrender1", "chmod +x")
$note = Join-Path $pkg "INSTALL_LINUX.txt"
$missingTok = $tokens
if ($havePkg -and (Test-Path -LiteralPath $note -PathType Leaf)) {
    $txt = [string](Get-Content -LiteralPath $note -Raw -Encoding UTF8)
    $missingTok = @($tokens | Where-Object { $txt.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 })
}
$p8ok = $havePkg -and ($missingTok.Count -eq 0)
Check "P8" $Names.P8 $p8ok (Det ("missing from INSTALL_LINUX.txt: " + ($missingTok -join ", ")))

# P9: runtimeconfig does not turn on invariant globalization
$rcPath = Join-Path $pkg ($AppName + ".runtimeconfig.json")
$p9ok = $false
$p9detail = "no " + $AppName + ".runtimeconfig.json"
if ($havePkg -and (Test-Path -LiteralPath $rcPath -PathType Leaf)) {
    try {
        $rc = Get-Content -LiteralPath $rcPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $inv = $rc.runtimeOptions.configProperties.'System.Globalization.Invariant'
        $p9ok = ($inv -ne $true)
        $p9detail = "System.Globalization.Invariant = $inv"
    } catch {
        $p9detail = "cannot parse " + $AppName + ".runtimeconfig.json"
    }
}
Check "P9" $Names.P9 ($havePkg -and $p9ok) (Det $p9detail)

# ---------- summary ----------
$failList = @($results | Where-Object { -not $_.Pass } | ForEach-Object { $_.Group + " " + $_.Name })
"checks: " + $results.Count + ", FAIL: " + $failList.Count + ", NOT RUN: " + $notRunList.Count
foreach ($x in $failList) { "  FAILED  $x" }
if ($failList.Count -gt 0) { "SUMMARY: FAIL" } elseif ($notRunList.Count -gt 0) { "SUMMARY: NOT RUN (no FAIL): " + ($notRunList -join "; ") } else { "SUMMARY: PASS - all checks" }
if ($KeepWork) { "work folder kept: $work" } else { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
if ($failList.Count -gt 0) { exit 1 }
if ($notRunList.Count -gt 0) { exit 4 }
exit 0
