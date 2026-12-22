# Benchmark for Module 2B, folder input (bs protect <folder>; spec section 16).
# Written before the feature code (STEP 2 of CLAUDE.md). Until the feature is built, the checks that
# depend on it FAIL. This script does not change anything under src\.
#
#   Group DR  refusals that need no protection (spec 16.6): 64, 65, 66, 73; --out is not created.
#   Group DA  .NET 8 route on one folder: two .NET 8 DLLs, one .NET Framework DLL (decision D1), one native
#             DLL (a real Windows DLL: valid PE, no CLI header), a config file and a subfolder.
#             Exit 0; report checks n1-n9 (16.5). Byte checks n4, n5, n7, n8 are made here, not taken from the report.
#             The protected Sample.dll prints what the plain build prints.
#   Group DX  --exclude: a file-name glob, case-insensitive (16.2). The excluded DLL stays byte-identical.
#   Group DB  DLLs that 1A cannot read (decision D2, criterion 4): a corrupt managed DLL, and a file named .dll
#             that is not a PE at all. Both expected: exit 70, no --out (1A exits 65 for both since D4, 2026-12-21).
#   Group DK  --keep-work keeps out\work after a successful run (decision 2).
#   Decisions 2 and 3 (2026-12-21): out\work is removed after success (DA, DV) and kept after a failure (DF);
#             no .pdb in out\protected (DA, DV, DK); n7 and n8 ignore .pdb files.
#   Group DS  single-file input in a folder with other managed DLLs: a WARN with the count (decision D3).
#   Group DF  --obfuscar that is not an assembly: exit 75 (criterion 5).
#   Group DV  the Avalonia test app (tests\dotnet8_avalonia\ListDemo), Release publish, as a folder:
#             exit 0 and checks n1-n8 (criterion 1, protection part). With -RunUi, the UI test (ui_test.ps1,
#             the same test as run_test.ps1) runs on the plain publish and on the folder that bs.exe protected.
#             The UI test moves the mouse, so without -RunUi it is reported as NOT RUN.
#   INFO      total run times of the folder runs, for choosing the timeout (criterion 8). Not PASS or FAIL.
#   Criterion 6 (single-file groups R, E, F still pass) is test_module_2b.ps1, run separately.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_module_2b_dir.ps1 -ObfuscarDll <path>\GlobalTools.dll [-SkipAvalonia] [-KeepWork] [-RunUi]
#   (or set the environment variable BS_OBFUSCAR_DLL)
#
# Exit codes: 0 = all PASS, no NOT RUN | 1 = at least one FAIL | 2 = prerequisite missing
#             3 = bs.exe or a child tool is not built (nothing was run) | 4 = no FAIL, but NOT RUN items

param([string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL, [switch]$SkipAvalonia, [switch]$KeepWork, [switch]$RunUi)

$ErrorActionPreference = "Stop"
$here       = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo       = (Resolve-Path (Join-Path $here "..\..")).Path
$dotnetDir  = Join-Path $repo "src\dotnet"
$bsBuilt    = Join-Path $dotnetDir "module_2b\bs.exe"
$fixtureSrc = Join-Path $here "module_2a_fixture\Sample"
$avProj     = Join-Path $repo "tests\dotnet8_avalonia\ListDemo\ListDemo.csproj"
$csc        = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$nativeSrc  = "C:\Windows\System32\kernel32.dll"
$utf8NoBom  = New-Object Text.UTF8Encoding($false)

# ---------- prerequisites ----------
if (-not $ObfuscarDll -or -not (Test-Path -LiteralPath $ObfuscarDll)) {
    Write-Host "[missing] Obfuscar GlobalTools.dll: pass -ObfuscarDll or set BS_OBFUSCAR_DLL" -ForegroundColor Red
    exit 2
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    Write-Host "[missing] dotnet SDK (8.0 or newer)" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $csc)) {
    Write-Host "[missing] csc.exe (.NET Framework 4.x)" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $fixtureSrc)) {
    Write-Host "[missing] fixture: $fixtureSrc" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path -LiteralPath $nativeSrc)) {
    Write-Host "[missing] native DLL for the test: $nativeSrc" -ForegroundColor Red
    exit 2
}
if (-not $SkipAvalonia -and -not (Test-Path -LiteralPath $avProj)) {
    Write-Host "[missing] Avalonia test app: $avProj (or use -SkipAvalonia)" -ForegroundColor Red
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

# ---------- helpers ----------
$work = Join-Path $env:TEMP ("bs_2b_dir_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

$results = New-Object System.Collections.ArrayList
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
function Info([string]$grp, [string]$text) {
    "INFO  {0}  {1}" -f $grp, $text
}
function Invoke-Tool([string]$exe, [string[]]$argList) {
    $ErrorActionPreference = "Continue"
    $out = (& $exe @argList 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = $out }
}
function Get-ShaSafe([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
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
function Read-Json([string]$path) { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
function Read-ReportOrNull([string]$outDir) {
    $p = Join-Path $outDir "bs-report.json"
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return (Read-Json $p) } catch { return $null }
}
function Get-ReportStatus($rep, [string]$id) {
    if ($null -eq $rep) { return "(no report)" }
    $c = @($rep.checks | Where-Object { $_.id -eq $id })
    if ($c.Count -eq 0) { return "(missing)" }
    return [string]$c[0].status
}
function Get-ReportReason($rep, [string]$file) {
    if ($null -eq $rep) { return "" }
    $s = @($rep.skipped | Where-Object { $_.file -eq $file })
    if ($s.Count -eq 0) { return "" }
    return [string]$s[0].reason
}
function Get-Inventory([string]$root) {
    $map = @{}
    if (-not (Test-Path -LiteralPath $root)) { return $map }
    foreach ($f in (Get-ChildItem -LiteralPath $root -Recurse -File)) {
        $rel = $f.FullName.Substring($root.TrimEnd('\').Length + 1)
        $map[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
    }
    return $map
}
function Test-SameInventory($a, $b) {
    if ($a.Count -ne $b.Count) { return $false }
    foreach ($k in $a.Keys) {
        if (-not $b.ContainsKey($k)) { return $false }
        if ($b[$k] -ne $a[$k]) { return $false }
    }
    return $true
}
# Every file of the input that is not in $included must exist in $protDir with the same bytes.
function Get-UnprotectedDifferences([string]$inputDir, [string]$protDir, [string[]]$included) {
    $bad = New-Object System.Collections.ArrayList
    $inv = Get-Inventory $inputDir
    foreach ($rel in $inv.Keys) {
        if ($included -contains $rel) { continue }
        if ($rel -like '*.pdb') { continue }   # decision 3: .pdb files are not in the output; checked separately
        $p = Join-Path $protDir $rel
        if (-not (Test-Path -LiteralPath $p)) { [void]$bad.Add("missing $rel"); continue }
        if ((Get-ShaSafe $p) -ne $inv[$rel]) { [void]$bad.Add("changed $rel") }
    }
    return @($bad)
}
function Test-WarnWithNumber([string]$text, [int]$n) {
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match 'WARN' -and $line -match ('\b' + $n + '\b')) { return $true }
    }
    return $false
}
function New-TextFile([string]$path, [string]$text) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    [IO.File]::WriteAllText($path, $text, $utf8NoBom)
}
function New-FakeTfmDll([string]$name, [string]$tfm) {
    $src = Join-Path $fx ($name + ".cs")
    $dst = Join-Path $fx ($name + ".dll")
    $code = '[assembly: System.Runtime.Versioning.TargetFramework("' + $tfm + '")]' + "`r`n" + 'public static class ' + $name + ' { }'
    [IO.File]::WriteAllText($src, $code, $utf8NoBom)
    $ErrorActionPreference = "Continue"
    $cscOut = (& $csc /nologo /target:library ("/out:" + $dst) $src 2>&1 | Out-String)
    $cscCode = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    if ($cscCode -ne 0 -or -not (Test-Path -LiteralPath $dst)) {
        Write-Host "[csc failed] $cscOut" -ForegroundColor Red
        exit 2
    }
    return $dst
}
# A managed DLL whose metadata signature ("BSJB") is overwritten: the CLI header is still there.
function New-CorruptManagedDll([string]$src, [string]$dst) {
    $bytes = [IO.File]::ReadAllBytes($src)
    $idx = -1
    for ($i = 0; $i -lt $bytes.Length - 3; $i++) {
        if ($bytes[$i] -eq 0x42 -and $bytes[$i+1] -eq 0x53 -and $bytes[$i+2] -eq 0x4A -and $bytes[$i+3] -eq 0x42) { $idx = $i; break }
    }
    if ($idx -lt 0) {
        Write-Host "[fixture] no metadata signature found in $src" -ForegroundColor Red
        exit 2
    }
    for ($k = 0; $k -lt 4; $k++) { $bytes[$idx + $k] = 0 }
    [IO.File]::WriteAllBytes($dst, $bytes)
}

# ---------- setup integrity (diagnostic) ----------
# Before each group: if a tool or the native fixture is missing, record a FAIL with the label of the
# group where it was seen, copy it back from its source, and carry on so the other groups still run.
$toolFileNames = @("bs.exe", "module_1a.exe", "dnlib.dll", "module_1b.exe", "module_1c.exe", "module_2a.exe")
function Check-Setup([string]$label) {
    $missingTools = @($toolFileNames | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dist $_)) })
    $nativeMissing = ($null -ne $native) -and (-not (Test-Path -LiteralPath $native))
    if ($missingTools.Count -eq 0 -and -not $nativeMissing) {
        Info "SETUP" "tool folder and native fixture intact before $label"
        return
    }
    $what = @()
    if ($missingTools.Count -gt 0) { $what += ("tools " + ($missingTools -join ", ")) }
    if ($nativeMissing) { $what += "fixtures\native.dll" }
    Check "SETUP" "tool folder and native fixture intact before $label" $false ("missing: " + ($what -join "; ") + " (copied back from source)")
    foreach ($src in (@($bsBuilt) + $childBuilt)) {
        if ($missingTools -contains (Split-Path -Leaf $src)) { Copy-Item -LiteralPath $src -Destination $dist }
    }
    if ($nativeMissing) { Copy-Item -LiteralPath $nativeSrc -Destination $native }
}

# ---------- tool folder: what --bin-dir points to ----------
$dist = Join-Path $work "dist"
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item -LiteralPath $bsBuilt -Destination $dist
foreach ($f in $childBuilt) { Copy-Item -LiteralPath $f -Destination $dist }
Check-Setup "tool copies"
$bs = Join-Path $dist "bs.exe"
$distNoA = Join-Path $work "dist_without_2a"
Copy-Item -LiteralPath $dist -Destination $distNoA -Recurse
Remove-Item -LiteralPath (Join-Path $distNoA "module_2a.exe")
$distNoDnlib = Join-Path $work "dist_without_dnlib"
Copy-Item -LiteralPath $dist -Destination $distNoDnlib -Recurse
Remove-Item -LiteralPath (Join-Path $distNoDnlib "dnlib.dll")

# ---------- fixtures ----------
$fx = Join-Path $work "fixtures"
New-Item -ItemType Directory -Force -Path $fx | Out-Null

# .NET 8 console sample (same fixture as module 2A group B).
$sample8 = Join-Path $fx "sample8"
Copy-Item $fixtureSrc $sample8 -Recurse
$sample8Out = Join-Path $fx "sample8_out"
$ErrorActionPreference = "Continue"
$buildLog = (& dotnet build (Join-Path $sample8 "Sample.csproj") -c Release -o $sample8Out --nologo 2>&1 | Out-String)
$buildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$dll8 = Join-Path $sample8Out "Sample.dll"
if ($buildCode -ne 0 -or -not (Test-Path -LiteralPath $dll8)) {
    Write-Host "[fixture build failed] Sample" -ForegroundColor Red
    $buildLog
    exit 2
}
$ErrorActionPreference = "Continue"
$plainRun = (& dotnet $dll8 2>&1 | Out-String)
$ErrorActionPreference = "Stop"

# A second .NET 8 library, so that one folder holds two protected DLLs.
$lib8Src = Join-Path $fx "lib8"
$lib8Proj = @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <OutputType>Library</OutputType>
  </PropertyGroup>
</Project>
'@
New-TextFile (Join-Path $lib8Src "Lib8.csproj") $lib8Proj
New-TextFile (Join-Path $lib8Src "Lib8.cs") 'public static class Lib8 { public static string Name() { return "lib8"; } }'
$lib8Out = Join-Path $fx "lib8_out"
$ErrorActionPreference = "Continue"
$lib8Log = (& dotnet build (Join-Path $lib8Src "Lib8.csproj") -c Release -o $lib8Out --nologo 2>&1 | Out-String)
$lib8Code = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$dll8b = Join-Path $lib8Out "Lib8.dll"
if ($lib8Code -ne 0 -or -not (Test-Path -LiteralPath $dll8b)) {
    Write-Host "[fixture build failed] Lib8" -ForegroundColor Red
    $lib8Log
    exit 2
}

# .NET Framework 4.7 managed assembly (decision D1).
$fx47 = New-FakeTfmDll "Fx47" ".NETFramework,Version=v4.7"

# Native DLL: a real Windows DLL (valid PE, no CLI header). 1A reports it as isManaged=false.
$native = Join-Path $fx "native.dll"
Copy-Item -LiteralPath $nativeSrc -Destination $native

# Stub Obfuscar: not an assembly, so "dotnet GlobalTools.dll" fails.
$stubObf = Join-Path $fx "stub\GlobalTools.dll"
New-TextFile $stubObf "this is not an assembly"

# Sample.pdb is the real debug symbol file from the build. Decision 3: it must not reach out\protected.
if (-not (Test-Path -LiteralPath (Join-Path $sample8Out "Sample.pdb"))) {
    Write-Host "[fixture] the build did not produce Sample.pdb" -ForegroundColor Red
    exit 2
}
function New-SampleFolder([string]$dir) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    foreach ($n in @("Sample.dll", "Sample.pdb", "Sample.runtimeconfig.json", "Sample.deps.json")) {
        Copy-Item -LiteralPath (Join-Path $sample8Out $n) -Destination $dir
    }
}

# The main folder: two .NET 8 DLLs, one .NET Framework DLL, one native DLL, a config file and a subfolder.
$dirA = Join-Path $work "dirA"
New-SampleFolder $dirA
Copy-Item -LiteralPath $dll8b -Destination $dirA
Copy-Item -LiteralPath $fx47 -Destination $dirA
Copy-Item -LiteralPath $native -Destination $dirA
New-TextFile (Join-Path $dirA "Sample.dll.config") "<configuration />"
New-TextFile (Join-Path $dirA "assets\logo.txt") "logo"

# ---------- DR: refusals that need no protection (16.6) ----------
Check-Setup "DR"
$o = Join-Path $work "dr_o1"
$x = Invoke-Tool $bs @("protect", (Join-Path $work "no_such_folder"), "--out", $o, "--bin-dir", $dist, "--obfuscar", $stubObf)
Check "DR" "missing input folder: exit 66, --out not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$drEmpty = Join-Path $work "dr_empty"
New-Item -ItemType Directory -Force -Path $drEmpty | Out-Null
$o = Join-Path $work "dr_o2"
$x = Invoke-Tool $bs @("protect", $drEmpty, "--out", $o, "--bin-dir", $dist, "--obfuscar", $stubObf)
Check "DR" "folder with no top-level DLL: exit 65, --out not created" (($x.Code -eq 65) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$drNoNet8 = Join-Path $work "dr_no_net8"
New-Item -ItemType Directory -Force -Path $drNoNet8 | Out-Null
Copy-Item -LiteralPath $fx47 -Destination $drNoNet8
Copy-Item -LiteralPath $native -Destination $drNoNet8
$o = Join-Path $work "dr_o3"
$x = Invoke-Tool $bs @("protect", $drNoNet8, "--out", $o, "--bin-dir", $dist, "--obfuscar", $stubObf)
Check "DR" "no .NET 8 DLL to protect: exit 65, --out not created (16.3)" (($x.Code -eq 65) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$o = Join-Path $work "dr_o4"
New-TextFile (Join-Path $o "keep.txt") "keep"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $dist, "--obfuscar", $stubObf)
$keepOk = ((Test-Path -LiteralPath (Join-Path $o "keep.txt")) -and ((Get-Content -LiteralPath (Join-Path $o "keep.txt") -Raw) -eq "keep"))
Check "DR" "--out not empty: exit 64, existing file untouched, no protected folder" (($x.Code -eq 64) -and $keepOk -and (-not (Test-Path -LiteralPath (Join-Path $o "protected")))) "exit=$($x.Code)"

$dirO = Join-Path $work "dirO"
New-SampleFolder $dirO
$o = Join-Path $dirO "out"                 # --out inside the input folder: overlap
$x = Invoke-Tool $bs @("protect", $dirO, "--out", $o, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "DR" "--out inside the input folder: exit 64, --out not created (16.6)" (($x.Code -eq 64) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$blocker = Join-Path $work "dr_blocker.txt"
New-TextFile $blocker "x"
$o = Join-Path $blocker "sub"              # parent is a file, so --out cannot be created
$x = Invoke-Tool $bs @("protect", $dirO, "--out", $o, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "DR" "--out cannot be created (parent is a file): exit 73 (16.6)" ($x.Code -eq 73) "exit=$($x.Code)"

$o = Join-Path $work "dr_o5"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $dist)
Check "DR" "no --obfuscar: exit 64, --out not created" (($x.Code -eq 64) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$o = Join-Path $work "dr_o6"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $dist, "--obfuscar", (Join-Path $work "no_such_obf.dll"))
Check "DR" "--obfuscar file missing: exit 66, --out not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$o = Join-Path $work "dr_o7"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $dist, "--obfuscar", $stubObf, "--exclude")
Check "DR" "--exclude without a value: exit 64" ($x.Code -eq 64) "exit=$($x.Code)"

$o = Join-Path $work "dr_o8"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $distNoA, "--obfuscar", $stubObf)
Check "DR" "--bin-dir without module_2a.exe: exit 66, --out not created (16.4 step 1)" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

$o = Join-Path $work "dr_o9"
$x = Invoke-Tool $bs @("protect", $dirA, "--out", $o, "--bin-dir", $distNoDnlib, "--obfuscar", $stubObf)
Check "DR" "--bin-dir without dnlib.dll: exit 66, --out not created (16.4 step 1)" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit=$($x.Code)"

# ---------- DA: .NET 8 route on one folder (criteria 1 and 7; decision D1) ----------
Check-Setup "DA"
$outA = Join-Path $work "outA"
$protA = Join-Path $outA "protected"
$dirAInv0 = Get-Inventory $dirA
$t0 = Get-Date
$xa = Invoke-Tool $bs @("protect", $dirA, "--out", $outA, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
$secA = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
$repA = Read-ReportOrNull $outA
Check "DA" "exit 0" ($xa.Code -eq 0) "exit=$($xa.Code)"
Check "DA" "out\protected exists and bs-report.json is valid JSON (criterion 7)" ((Test-Path -LiteralPath $protA) -and ($null -ne $repA)) ""
$n1 = Get-ReportStatus $repA "n1"
$n2 = Get-ReportStatus $repA "n2"
$n6 = Get-ReportStatus $repA "n6"
$n9 = Get-ReportStatus $repA "n9"
Check "DA" "report n1, n2, n6 = PASS (16.5)" (($n1 -eq "PASS") -and ($n2 -eq "PASS") -and ($n6 -eq "PASS")) "n1=$n1 n2=$n2 n6=$n6"
Check "DA" "report n9 = WARN: the .NET Framework DLL is not protected (16.5)" ($n9 -eq "WARN") "n9=$n9"
$stepsOk = (($repA.steps.module_2a -eq 0) -and ($repA.steps.obfuscar -eq 0))
Check "DA" "report steps: module_2a = 0 and obfuscar = 0 (16.7)" $stepsOk ""
Check "DA" "input folder unchanged by the run (n4)" (Test-SameInventory $dirAInv0 (Get-Inventory $dirA)) ""
Check "DA" "Sample.dll and Lib8.dll bytes differ from the input (n5)" ((Test-DiffFile (Join-Path $protA "Sample.dll") (Join-Path $dirA "Sample.dll")) -and (Test-DiffFile (Join-Path $protA "Lib8.dll") (Join-Path $dirA "Lib8.dll"))) ""
$badA = @(Get-UnprotectedDifferences $dirA $protA @("Sample.dll", "Lib8.dll"))
Check "DA" "files that are not protected are byte-identical in out\protected (n7)" ($badA.Count -eq 0) ("differences: " + ($badA -join "; "))
$inputNames = @((Get-Inventory $dirA).Keys | Where-Object { $_ -notlike '*.pdb' } | Sort-Object)
$protNames = @((Get-Inventory $protA).Keys | Sort-Object)
Check "DA" "out\protected has the same file list as the input, without .pdb files (n8)" (($inputNames -join "`n") -eq ($protNames -join "`n")) ""
$pdbsA = @(Get-ChildItem -LiteralPath $protA -Recurse -File -Filter *.pdb -ErrorAction SilentlyContinue)
Check "DA" "no .pdb file in out\protected (decision 3)" (($xa.Code -eq 0) -and ($pdbsA.Count -eq 0)) ("found " + $pdbsA.Count)
Check "DA" "out\work removed after a successful run (decision 2)" (($xa.Code -eq 0) -and (-not (Test-Path -LiteralPath (Join-Path $outA "work")))) ""
$inc = @()
if ($null -ne $repA -and $null -ne $repA.included) { $inc = @($repA.included | ForEach-Object { [string]$_ } | Sort-Object) }
Check "DA" "report included = Lib8.dll, Sample.dll (criterion 7)" (($inc -join ",") -eq "Lib8.dll,Sample.dll") "included=$($inc -join ',')"
$skipNames = @($repA.skipped | ForEach-Object { [string]$_.file } | Sort-Object)
Check "DA" "report skipped = Fx47.dll and native.dll (criterion 7)" (($skipNames -join ",") -eq "Fx47.dll,native.dll") "skipped=$($skipNames -join ',')"
$rFx = Get-ReportReason $repA "Fx47.dll"
Check "DA" "Fx47.dll reason says it is not .NET 8 (16.3, D1)" ($rFx -match '(?i)not \.NET 8|NETFramework') "reason=$rFx"
$rNat = Get-ReportReason $repA "native.dll"
Check "DA" "native.dll reason is native/unmanaged (16.7)" ($rNat -match '(?i)native|unmanaged') "reason=$rNat"
$warnFx = @($xa.Out -split "`r?`n" | Where-Object { ($_ -match 'WARN') -and ($_ -match 'Fx47') })
Check "DA" "console prints a WARN that names Fx47.dll (D1)" ($warnFx.Count -gt 0) ""
Check "DA" "report route=net8, mode=directory, exitCode=0 (16.7)" (($repA.route -eq "net8") -and ($repA.mode -eq "directory") -and ($repA.exitCode -eq 0)) "route=$($repA.route) mode=$($repA.mode) exitCode=$($repA.exitCode)"
$runP = Invoke-Tool "dotnet" @((Join-Path $protA "Sample.dll"))
Check "DA" "protected Sample.dll prints what the plain build prints (criterion 1, console part)" (($runP.Code -eq 0) -and ($runP.Out.Trim() -eq $plainRun.Trim())) "exit=$($runP.Code)"
Info "DA" "total folder run time, all steps: $secA s for $($inc.Count) protected DLL(s) (criterion 8; not a PASS or FAIL)"

# ---------- DX: --exclude (16.2) ----------
Check-Setup "DX"
$outX = Join-Path $work "outX"
$protX = Join-Path $outX "protected"
$xx = Invoke-Tool $bs @("protect", $dirA, "--out", $outX, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll, "--exclude", "LIB8*.DLL")
$repX = Read-ReportOrNull $outX
Check "DX" "--exclude 'LIB8*.DLL' (glob, case-insensitive): exit 0" ($xx.Code -eq 0) "exit=$($xx.Code)"
Check "DX" "excluded Lib8.dll is byte-identical in out\protected (n7)" (Test-SameFile (Join-Path $protX "Lib8.dll") (Join-Path $dirA "Lib8.dll")) ""
Check "DX" "Sample.dll is still protected" (Test-DiffFile (Join-Path $protX "Sample.dll") (Join-Path $dirA "Sample.dll")) ""
$rLib = Get-ReportReason $repX "Lib8.dll"
Check "DX" "report: Lib8.dll skipped with reason 'excluded by --exclude' (16.7)" ($rLib -match '(?i)exclud') "reason=$rLib"

# ---------- DK: --keep-work keeps out\work after a successful run (decision 2) ----------
Check-Setup "DK"
$outK = Join-Path $work "outK"
$xk = Invoke-Tool $bs @("protect", $dirA, "--out", $outK, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll, "--keep-work")
Check "DK" "--keep-work: exit 0" ($xk.Code -eq 0) "exit=$($xk.Code)"
Check "DK" "--keep-work: out\work\obf.xml, out\work\in and out\work\protected\Sample.dll are kept" ((Test-Path -LiteralPath (Join-Path $outK "work\obf.xml")) -and (Test-Path -LiteralPath (Join-Path $outK "work\in")) -and (Test-Path -LiteralPath (Join-Path $outK "work\protected\Sample.dll"))) ""
$pdbsK = @(Get-ChildItem -LiteralPath (Join-Path $outK "protected") -Recurse -File -Filter *.pdb -ErrorAction SilentlyContinue)
Check "DK" "--keep-work: still no .pdb in out\protected (decision 3)" (($xk.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $outK "protected\Sample.dll")) -and ($pdbsK.Count -eq 0)) ("found " + $pdbsK.Count)

# ---------- DB: DLLs that 1A cannot read (decision D2, criterion 4) ----------
Check-Setup "DB"
# D2 says "corrupt or unparseable DLL -> exit 70, no out\protected". Both cases below are expected to give 70.
# 2026-12-21 probe: 1A returned exit 0 for both (isManaged=false), so 2A skipped them as native/unmanaged.
# These checks are therefore expected to FAIL until the classifier is fixed (decision D4, spec 16.9).
$dirB1 = Join-Path $work "dirB1"          # managed header present, metadata signature overwritten
New-SampleFolder $dirB1
New-CorruptManagedDll $dll8 (Join-Path $dirB1 "Corrupt.dll")
$outB1 = Join-Path $work "outB1"
$xb1 = Invoke-Tool $bs @("protect", $dirB1, "--out", $outB1, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "DB" "corrupt managed DLL (metadata signature overwritten): exit 70 (D2)" ($xb1.Code -eq 70) "exit=$($xb1.Code)"
Check "DB" "corrupt managed DLL: no --out created (D2, criterion 4)" (-not (Test-Path -LiteralPath $outB1)) ""

$dirB2 = Join-Path $work "dirB2"          # a file named .dll that is not a PE at all
New-SampleFolder $dirB2
New-TextFile (Join-Path $dirB2 "Broken.dll") "this is not an assembly"
$outB2 = Join-Path $work "outB2"
$xb2 = Invoke-Tool $bs @("protect", $dirB2, "--out", $outB2, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "DB" "not-a-PE .dll: exit 70 (D2: unparseable)" ($xb2.Code -eq 70) "exit=$($xb2.Code)"
Check "DB" "not-a-PE .dll: no --out created (D2, criterion 4)" (-not (Test-Path -LiteralPath $outB2)) ""

# ---------- DS: single-file input in a folder with other managed DLLs (decision D3) ----------
Check-Setup "DS"
$dirS = Join-Path $work "dirS"
New-SampleFolder $dirS
Copy-Item -LiteralPath $dll8b -Destination $dirS
Copy-Item -LiteralPath $fx47 -Destination $dirS
Copy-Item -LiteralPath $native -Destination $dirS
$outS = Join-Path $work "outS"
$xs = Invoke-Tool $bs @("protect", (Join-Path $dirS "Sample.dll"), "--out", $outS, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "DS" "single-file input: exit 0 (otherwise unchanged, D3)" ($xs.Code -eq 0) "exit=$($xs.Code)"
Check "DS" "console prints a WARN with the number of other managed DLLs, 2 (D3)" (Test-WarnWithNumber $xs.Out 2) ""
Check "DS" "single-file output is out\protected\Sample.dll (same layout as group E)" (Test-Path -LiteralPath (Join-Path $outS "protected\Sample.dll")) ""

# ---------- DF: Obfuscar cannot run (criterion 5) ----------
Check-Setup "DF"
$outF = Join-Path $work "outF"
$xf = Invoke-Tool $bs @("protect", $dirA, "--out", $outF, "--bin-dir", $dist, "--obfuscar", $stubObf)
Check "DF" "--obfuscar is not an assembly: exit 75 (criterion 5)" ($xf.Code -eq 75) "exit=$($xf.Code)"
Check "DF" "failure keeps out\work\obfuscar.log (decision 2)" (Test-Path -LiteralPath (Join-Path $outF "work\obfuscar.log")) ""

# ---------- DV: the Avalonia test app as a folder (criterion 1, protection part) ----------
Check-Setup "DV"
if ($SkipAvalonia) {
    NotRun "DV" "Avalonia publish folder" "skipped by -SkipAvalonia"
} else {
    $avSrc = Join-Path $work "ListDemo_src"
    New-Item -ItemType Directory -Force -Path $avSrc | Out-Null
    Get-ChildItem -LiteralPath (Split-Path -Parent $avProj) -Force | Where-Object { $_.Name -notin @("bin", "obj") } | Copy-Item -Destination $avSrc -Recurse -Force
    $avPub = Join-Path $work "ListDemo_pub"
    $ErrorActionPreference = "Continue"
    $pubLog = (& dotnet publish (Join-Path $avSrc "ListDemo.csproj") -c Release -o $avPub --nologo 2>&1 | Out-String)
    $pubCode = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    if ($pubCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $avPub "ListDemo.dll"))) {
        NotRun "DV" "Avalonia publish folder" "publish failed, exit $pubCode; nothing checked"
        $pubLog
    } else {
        $avOut = Join-Path $work "avalonia_out"
        $protV = Join-Path $avOut "protected"
        $t1 = Get-Date
        $xv = Invoke-Tool $bs @("protect", $avPub, "--out", $avOut, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
        $secV = [math]::Round(((Get-Date) - $t1).TotalSeconds, 1)
        $repV = Read-ReportOrNull $avOut
        Check "DV" "Avalonia publish folder: exit 0 (criterion 1)" ($xv.Code -eq 0) "exit=$($xv.Code)"
        foreach ($id in @("n1", "n2", "n4", "n5", "n6", "n7", "n8")) {
            $st = Get-ReportStatus $repV $id
            Check "DV" "report $id = PASS (16.5)" ($st -eq "PASS") "status=$st"
        }
        $incV = @()
        if ($null -ne $repV -and $null -ne $repV.included) { $incV = @($repV.included | ForEach-Object { [string]$_ }) }
        $badV = @(Get-UnprotectedDifferences $avPub $protV $incV)
        Check "DV" "files that are not protected are byte-identical, native libraries included (n7)" ($badV.Count -eq 0) ("differences: " + (@($badV | Select-Object -First 5) -join "; "))
        Check "DV" "ListDemo.dll bytes differ from the input (n5)" (Test-DiffFile (Join-Path $protV "ListDemo.dll") (Join-Path $avPub "ListDemo.dll")) ""
        Check "DV" "publish folder has ListDemo.pdb (input for the decision-3 check)" (Test-Path -LiteralPath (Join-Path $avPub "ListDemo.pdb")) ""
        $pdbsV = @(Get-ChildItem -LiteralPath $protV -Recurse -File -Filter *.pdb -ErrorAction SilentlyContinue)
        Check "DV" "no .pdb file in out\protected (decision 3)" (($xv.Code -eq 0) -and (Test-Path -LiteralPath $protV) -and ($pdbsV.Count -eq 0)) ("found " + $pdbsV.Count)
        Check "DV" "out\work removed after a successful run (decision 2)" (($xv.Code -eq 0) -and (-not (Test-Path -LiteralPath (Join-Path $avOut "work")))) ""
        if ($RunUi) {
            # The same UI test as run_test.ps1 (ui_test.ps1), on two folders from this group: the plain publish,
            # then the folder bs.exe protected with the shipped rule (regex, from 2A), not run_test.ps1's wildcard rule.
            $uiTest = Join-Path $repo "tests\dotnet8_avalonia\ui_test.ps1"
            $uiOut  = Join-Path $repo "tests\dotnet8_avalonia\out\bs_dir_ui"
            $ErrorActionPreference = "Continue"
            & powershell -NoProfile -ExecutionPolicy Bypass -File $uiTest -ExePath (Join-Path $avPub "ListDemo.exe") -OutDir $uiOut -Label plain
            $uiPlainCode = $LASTEXITCODE
            & powershell -NoProfile -ExecutionPolicy Bypass -File $uiTest -ExePath (Join-Path $protV "ListDemo.exe") -OutDir $uiOut -Label protected
            $uiProtCode = $LASTEXITCODE
            $ErrorActionPreference = "Stop"
            Check "DV" "UI run, plain publish (ui_test.ps1): exit 0" ($uiPlainCode -eq 0) "exit=$uiPlainCode"
            Check "DV" "UI run, bs.exe-protected folder (ui_test.ps1): exit 0 (criterion 1, runtime part)" ($uiProtCode -eq 0) "exit=$uiProtCode"
            Info "DV" "UI screenshots and app logs: $uiOut"
        } else {
            NotRun "DV" "UI run (criterion 1, runtime part)" "moves the mouse; run with -RunUi after the user's OK"
        }
        Info "DV" "Avalonia folder total run time, all steps: $secV s for $($incV.Count) protected DLL(s) (criterion 8; not a PASS or FAIL)"
    }
}

"NOTE  criterion 6 (single-file groups R, E, F still pass) is not run here: run test_module_2b.ps1"

# ---------- summary ----------
Check-Setup "summary"
$fails = @($results | Where-Object { -not $_.Pass }).Count
foreach ($g in @("DR", "DA", "DX", "DK", "DB", "DS", "DF", "DV")) {
    $items = @($results | Where-Object { $_.Group -eq $g })
    if ($items.Count -eq 0) { continue }
    $p = @($items | Where-Object { $_.Pass }).Count
    "{0}: {1}/{2} PASS" -f $g, $p, $items.Count
}
if ($KeepWork) {
    "work folder kept: $work"
} else {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fails -gt 0) {
    Write-Output "SUMMARY: FAIL - $fails check(s) failed; NOT RUN: $($notRunList.Count)"
    exit 1
}
if ($notRunList.Count -gt 0) {
    Write-Output ("SUMMARY: NO FAIL - NOT RUN: " + ($notRunList -join ", "))
    exit 4
}
Write-Output "SUMMARY: PASS - all checks"
exit 0
