# Builds the Linux package of the .NET 8 Avalonia test program.
# Spec: src\dotnet\linux_package\spec.md (sections 3.1 and 3.2). This script protects nothing itself.
#
#   1. publish the project for linux-x64, framework-dependent (--self-contained false), from a copy of the project folder
#   2. protect the publish output with bs.exe in directory mode (2B; Avalonia rule from 2A)
#   3. copy bs.exe's protected folder into the package folder
#   4. write INSTALL_LINUX.txt from INSTALL_LINUX.template.txt
#   5. verify the package (V1-V9 mirror P1-P9 of tests\benchmarks\test_linux_package.ps1) and write package-report.txt
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File build_linux_package.ps1 [-OutDir <dir>] [-WorkDir <dir>] [-ObfuscarDll <GlobalTools.dll>]
#                                      [-ProjectPath <csproj>] [-BinDir <dir>] [-AppName <name>] [-ProtectExclude "<patterns>"] [-CleanWork]
#   Defaults (relative to the repository root):
#     -OutDir       tests\dotnet8_avalonia\out\linux_package        must not exist, or must be an empty folder
#     -WorkDir      tests\dotnet8_avalonia\out\linux_package_work   made by this script; replaced on the next run
#     -ObfuscarDll  dist\obfuscar\GlobalTools.dll
#     -ProjectPath  tests\dotnet8_avalonia\ListDemo\ListDemo.csproj
#     -BinDir       dist                                            folder with bs.exe and its helpers
#     -AppName      ListDemo
#     -ProtectExclude  none. Patterns separated by ";" (for example "Avalonia*.dll"); each one is passed to bs.exe as --exclude.
#   The work folder is kept after a successful run (publish output and bs.exe output). -CleanWork deletes it.
#
# Exit codes: 0 = package built and verified
#   64 = a folder cannot be used: -OutDir is not empty, -WorkDir was not made by this script, or the two overlap
#   66 = prerequisite missing: dotnet, bs.exe, GlobalTools.dll, the project file, INSTALL_LINUX.template.txt
#   70 = dotnet publish failed (log: <WorkDir>\publish.log)
#   71 = bs.exe protect failed (its exit code is printed; log: <WorkDir>\bs.log)
#   72 = package verification failed (details: package-report.txt in -OutDir)
#   73 = unexpected error

param(
    [string]$OutDir = "",
    [string]$WorkDir = "",
    [string]$ObfuscarDll = "",
    [string]$ProjectPath = "",
    [string]$BinDir = "",
    [string]$AppName = "ListDemo",
    # Patterns separated by ";" (for example "Avalonia*.dll"); each one is passed to bs.exe as --exclude.
    # A string, not an array: powershell -File keeps only the first element of an array argument.
    [string]$ProtectExclude = "",
    [switch]$CleanWork
)

$ErrorActionPreference = "Stop"
trap {
    Write-Host ("[unexpected error] " + $_.Exception.Message) -ForegroundColor Red
    exit 73
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = (Resolve-Path (Join-Path $here "..\..\..")).Path
$utf8 = New-Object Text.UTF8Encoding($false)
$ci = [StringComparison]::OrdinalIgnoreCase
$marker = "work-marker.txt"
$requiredTokens = @(".NET 8", "libicu", "libice6", "libsm6", "libxi6", "libxext6", "libxrender1", "chmod +x")

function Get-AbsPath([string]$p) {
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p)
}

if (-not $OutDir)      { $OutDir = Join-Path $repo "tests\dotnet8_avalonia\out\linux_package" }
if (-not $WorkDir)     { $WorkDir = Join-Path $repo "tests\dotnet8_avalonia\out\linux_package_work" }
if (-not $ObfuscarDll) { $ObfuscarDll = Join-Path $repo "dist\obfuscar\GlobalTools.dll" }
if (-not $ProjectPath) { $ProjectPath = Join-Path $repo "tests\dotnet8_avalonia\ListDemo\ListDemo.csproj" }
if (-not $BinDir)      { $BinDir = Join-Path $repo "dist" }
$OutDir      = Get-AbsPath $OutDir
$WorkDir     = Get-AbsPath $WorkDir
$ObfuscarDll = Get-AbsPath $ObfuscarDll
$ProjectPath = Get-AbsPath $ProjectPath
$BinDir      = Get-AbsPath $BinDir
$bsExe    = Join-Path $BinDir "bs.exe"
$template = Join-Path $here "INSTALL_LINUX.template.txt"

# ---------- helpers ----------
$results = New-Object System.Collections.ArrayList

function Check([string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Name = $name; Pass = $ok; Detail = $detail })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}" -f $tag, $name, $detail
}

function Invoke-Tool([string]$exe, [string[]]$argList) {
    $ErrorActionPreference = "Continue"
    $out = (& $exe @argList 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = $out }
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

function Get-ElfFormat([string]$path) {
    $h = Read-Head $path 20
    if ($h.Count -lt 20) { return "ELF (header too short)" }
    if ($h.Bytes[4] -eq 2) { $bits = "64-bit" } else { $bits = "32-bit" }
    $mach = [BitConverter]::ToUInt16($h.Bytes, 18)
    if ($mach -eq 0x3E) { $arch = "x86-64" } elseif ($mach -eq 0xB7) { $arch = "AArch64" } else { $arch = ("machine 0x{0:X}" -f $mach) }
    return ("ELF " + $bits + ", " + $arch)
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

function Read-Json([string]$path) {
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-ReportStatus($rep, [string]$id) {
    if ($null -eq $rep) { return "(no report)" }
    $c = @($rep.checks | Where-Object { $_.id -eq $id })
    if ($c.Count -eq 0) { return "(missing)" }
    return [string]$c[0].status
}

function Get-NativeSourceMap([string]$depsPath) {
    # file name -> "Package/Version" for the native assets listed in the deps file (empty map if there is no file)
    $map = @{}
    if (-not (Test-Path -LiteralPath $depsPath -PathType Leaf)) { return $map }
    $deps = Read-Json $depsPath
    foreach ($t in $deps.targets.PSObject.Properties) {
        foreach ($lib in $t.Value.PSObject.Properties) {
            $nat = $lib.Value.native
            if ($null -eq $nat) { continue }
            foreach ($n in $nat.PSObject.Properties) { $map[(Split-Path -Leaf $n.Name)] = $lib.Name }
        }
    }
    return $map
}

function Write-Report {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("BinaryShield - Linux package report")
    [void]$lines.Add("app: " + $AppName + " (linux-x64, framework-dependent)")
    [void]$lines.Add("created: " + (Get-Date -Format "yyyy-MM-dd HH:mm"))
    [void]$lines.Add("bs.exe exit code: " + $bs.Code)
    [void]$lines.Add("")
    [void]$lines.Add("verification:")
    foreach ($r in $results) {
        if ($r.Pass) { $tag = "PASS" } else { $tag = "FAIL" }
        [void]$lines.Add("  " + $tag + "  " + $r.Name + "  " + $r.Detail)
    }
    [void]$lines.Add("")
    [void]$lines.Add("ELF files in the package (format and source):")
    $srcMap = Get-NativeSourceMap (Join-Path $pubDir ($AppName + ".deps.json"))
    foreach ($f in @(Get-ChildItem -LiteralPath $OutDir -Recurse -File)) {
        if (-not (Test-Elf $f.FullName)) { continue }
        if ($srcMap.ContainsKey($f.Name)) {
            $src = "NuGet native asset of " + $srcMap[$f.Name]
        } else {
            $src = "SDK output (not listed as a native asset in " + $AppName + ".deps.json)"
        }
        [void]$lines.Add("  " + $f.Name + ": " + (Get-ElfFormat $f.FullName) + "; source: " + $src)
    }
    [void]$lines.Add("")
    [void]$lines.Add("bs-report.json is kept in the work folder; it is not part of the package.")
    [IO.File]::WriteAllText((Join-Path $OutDir "package-report.txt"), (($lines -join "`n") + "`n"), $utf8)
}

# ---------- prerequisites ----------
Write-Host "=== prerequisites ==="
$missing = @()
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { $missing += "dotnet SDK 8 or newer (not on PATH)" }
foreach ($need in @($bsExe, $ObfuscarDll, $ProjectPath, $template)) {
    if (-not (Test-Path -LiteralPath $need -PathType Leaf)) { $missing += $need }
}
if ($missing.Count -gt 0) {
    foreach ($m in $missing) { Write-Host ("[missing] " + $m) -ForegroundColor Red }
    exit 66
}

# ---------- folders ----------
if (Test-Path -LiteralPath $OutDir) {
    $outIsDir = Test-Path -LiteralPath $OutDir -PathType Container
    if ((-not $outIsDir) -or (@(Get-ChildItem -LiteralPath $OutDir -Force).Count -gt 0)) {
        Write-Host ("[refused] -OutDir exists and is not an empty folder: " + $OutDir + " (delete it or choose another -OutDir)") -ForegroundColor Red
        exit 64
    }
}
if (($WorkDir -eq $OutDir) -or $WorkDir.StartsWith($OutDir + "\", $ci) -or $OutDir.StartsWith($WorkDir + "\", $ci)) {
    Write-Host "[refused] -OutDir and -WorkDir must not be the same folder or inside each other" -ForegroundColor Red
    exit 64
}
if (Test-Path -LiteralPath $WorkDir) {
    $wdIsDir = Test-Path -LiteralPath $WorkDir -PathType Container
    $ours = $wdIsDir -and (Test-Path -LiteralPath (Join-Path $WorkDir $marker) -PathType Leaf)
    $empty = $wdIsDir -and (@(Get-ChildItem -LiteralPath $WorkDir -Force).Count -eq 0)
    if (-not ($ours -or $empty)) {
        Write-Host ("[refused] -WorkDir exists and was not made by this script: " + $WorkDir) -ForegroundColor Red
        exit 64
    }
    Remove-Item -LiteralPath $WorkDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
[IO.File]::WriteAllText((Join-Path $WorkDir $marker), "Work folder of build_linux_package.ps1. Safe to delete.`n", $utf8)
$pubDir = Join-Path $WorkDir "publish"
$bsOut  = Join-Path $WorkDir "bs"

# ---------- 1. publish ----------
Write-Host ("=== 1. publish " + $AppName + " for linux-x64, framework-dependent ===")
$srcCopy = Join-Path $WorkDir "src"
$projDir = Split-Path -Parent $ProjectPath
New-Item -ItemType Directory -Force -Path $srcCopy | Out-Null
Get-ChildItem -LiteralPath $projDir -Force | Where-Object { $_.Name -notin @("bin", "obj") } | Copy-Item -Destination $srcCopy -Recurse -Force
$projCopy = Join-Path $srcCopy (Split-Path -Leaf $ProjectPath)
$pub = Invoke-Tool "dotnet" @("publish", $projCopy, "-c", "Release", "-r", "linux-x64", "--self-contained", "false", "-o", $pubDir, "--nologo")
Set-Content -LiteralPath (Join-Path $WorkDir "publish.log") -Value $pub.Out -Encoding UTF8
$pubOk = ($pub.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $pubDir $AppName) -PathType Leaf) -and (Test-Path -LiteralPath (Join-Path $pubDir ($AppName + ".dll")) -PathType Leaf)
if (-not $pubOk) {
    Write-Host ("[publish failed] dotnet exit " + $pub.Code + "; log: " + (Join-Path $WorkDir "publish.log")) -ForegroundColor Red
    exit 70
}
Write-Host ("publish ok: " + $pubDir)

# ---------- 2. protect ----------
Write-Host "=== 2. protect the publish output with bs.exe (directory mode) ==="
$bsArgs = @("protect", $pubDir, "--out", $bsOut, "--obfuscar", $ObfuscarDll, "--bin-dir", $BinDir)
if ($ProtectExclude) {
    foreach ($pat in @($ProtectExclude -split ";")) {
        if ($pat.Trim()) { $bsArgs += @("--exclude", $pat.Trim()) }
    }
}
$bs = Invoke-Tool $bsExe $bsArgs
Set-Content -LiteralPath (Join-Path $WorkDir "bs.log") -Value $bs.Out -Encoding UTF8
$protDir = Join-Path $bsOut "protected"
if (($bs.Code -ne 0) -or (-not (Test-Path -LiteralPath $protDir -PathType Container))) {
    Write-Host ("[bs.exe failed] exit " + $bs.Code + "; log: " + (Join-Path $WorkDir "bs.log")) -ForegroundColor Red
    exit 71
}

# ---------- 3. copy into the package folder ----------
Write-Host "=== 3. copy the protected files into the package folder ==="
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Get-ChildItem -LiteralPath $protDir -Force | Copy-Item -Destination $OutDir -Recurse -Force

# ---------- 4. install note ----------
Write-Host "=== 4. write INSTALL_LINUX.txt ==="
$noteText = [IO.File]::ReadAllText($template, [Text.Encoding]::UTF8).Replace("{APP}", $AppName)
[IO.File]::WriteAllText((Join-Path $OutDir "INSTALL_LINUX.txt"), $noteText, $utf8)

# ---------- 5. verify ----------
Write-Host "=== 5. verify the package ==="
$pkgFiles = @(Get-ChildItem -LiteralPath $OutDir -Recurse -File)

$mainExe = Join-Path $OutDir $AppName
Check ("V1 " + $AppName + " is an ELF file") ((Test-Path -LiteralPath $mainExe -PathType Leaf) -and (Test-Elf $mainExe)) ""

$winRt = @($pkgFiles | Where-Object { $_.FullName.Substring($OutDir.Length) -match '[\\/]runtimes[\\/]win' } | ForEach-Object { $_.Name })
$nativePe = @()
foreach ($f in $pkgFiles) {
    $k = Get-PeKind $f.FullName
    if (($k -eq 'native') -or ($k -eq 'unknown')) { $nativePe += $f.Name }
}
Check "V2 no Windows native library (runtimes\win*, or PE without CLI header)" (($winRt.Count -eq 0) -and ($nativePe.Count -eq 0)) ("runtimes\win*: " + ($winRt -join ", ") + "; native PE: " + ($nativePe -join ", "))

$sos = @($pkgFiles | Where-Object { $_.Name -match '\.so(\.|$)' })
$badSo = @($sos | Where-Object { -not (Test-Elf $_.FullName) } | ForEach-Object { $_.Name })
$hasSkia = (@($sos | Where-Object { $_.Name -eq "libSkiaSharp.so" }).Count -gt 0)
Check "V3 libSkiaSharp.so present, at least one .so, every .so is ELF" ($hasSkia -and ($sos.Count -gt 0) -and ($badSo.Count -eq 0)) ("so files: " + $sos.Count + "; not ELF: " + ($badSo -join ", "))

$rtFound = @($pkgFiles | Where-Object { $_.Name -in @("System.Private.CoreLib.dll", "libcoreclr.so") } | ForEach-Object { $_.Name })
Check "V4 framework-dependent: no runtime assemblies in the package (L1)" ($rtFound.Count -eq 0) ("found: " + ($rtFound -join ", "))

$rcPath = Join-Path $OutDir ($AppName + ".runtimeconfig.json")
$v5ok = $false
$v5detail = "missing " + $AppName + ".runtimeconfig.json"
if (Test-Path -LiteralPath $rcPath -PathType Leaf) {
    try {
        $rc = Read-Json $rcPath
        $inv = $rc.runtimeOptions.configProperties.'System.Globalization.Invariant'
        $v5ok = ($inv -ne $true)
        $v5detail = "System.Globalization.Invariant = " + $inv
    } catch {
        $v5detail = "cannot parse " + $AppName + ".runtimeconfig.json"
    }
}
Check "V5 runtimeconfig does not turn on invariant globalization (L3)" $v5ok $v5detail

$pdbs = @($pkgFiles | Where-Object { $_.Extension -eq ".pdb" } | ForEach-Object { $_.Name })
Check "V6 no .pdb file in the package (decision 3)" ($pdbs.Count -eq 0) ("found: " + ($pdbs -join ", "))

$noteAll = [IO.File]::ReadAllText((Join-Path $OutDir "INSTALL_LINUX.txt"), [Text.Encoding]::UTF8)
$noteMissing = @($requiredTokens | Where-Object { $noteAll.IndexOf($_, $ci) -lt 0 })
Check "V7 INSTALL_LINUX.txt names .NET 8, libicu, the five X11 libraries and chmod +x (L2, L3)" ($noteMissing.Count -eq 0) ("missing: " + ($noteMissing -join ", "))

$rep = $null
$repPath = Join-Path $bsOut "bs-report.json"
if (Test-Path -LiteralPath $repPath -PathType Leaf) {
    try { $rep = Read-Json $repPath } catch { $rep = $null }
}
$badN = @()
foreach ($id in @("n1", "n2", "n4", "n5", "n6", "n7", "n8")) {
    if ((Get-ReportStatus $rep $id) -ne "PASS") { $badN += $id }
}
$mainChanged = Test-DiffFile (Join-Path $OutDir ($AppName + ".dll")) (Join-Path $pubDir ($AppName + ".dll"))
Check "V8 bs.exe report checks n1, n2, n4-n8 are PASS, and the main DLL is protected" (($badN.Count -eq 0) -and $mainChanged) ("not PASS: " + ($badN -join ", ") + "; main DLL changed: " + $mainChanged)

$incl = @()
if (($null -ne $rep) -and ($null -ne $rep.included)) { $incl = @($rep.included | ForEach-Object { [string]$_ }) }
$notSame = @()
foreach ($f in @(Get-ChildItem -LiteralPath $pubDir -Recurse -File | Where-Object { $_.Extension -ne ".pdb" })) {
    $relPath = $f.FullName.Substring($pubDir.Length).TrimStart('\')
    if (($incl -contains $relPath) -or ($incl -contains $f.Name)) { continue }
    if (-not (Test-SameFile $f.FullName (Join-Path $OutDir $relPath))) { $notSame += $relPath }
}
Check "V9 files bs.exe did not protect are byte-identical to the publish output (n7)" ($notSame.Count -eq 0) ("differ or missing: " + (@($notSame | Select-Object -First 5) -join "; "))

# ---------- report and exit ----------
$failed = @($results | Where-Object { -not $_.Pass })
Write-Report
if ($failed.Count -gt 0) {
    Write-Host ("[verification failed] " + $failed.Count + " check(s) failed; see " + (Join-Path $OutDir "package-report.txt")) -ForegroundColor Red
    exit 72
}
Write-Host "=== all checks passed ==="
if ($CleanWork) {
    Remove-Item -LiteralPath $WorkDir -Recurse -Force
    Write-Host "work folder removed (-CleanWork)"
} else {
    Write-Host ("work folder kept (publish and bs.exe output): " + $WorkDir)
}
Write-Host ("package: " + $OutDir)
exit 0
