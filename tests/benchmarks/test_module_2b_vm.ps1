# Benchmark for Module 2B: bs protect --vm (4A inside bs.exe) and bs vm-candidates.
# Written before the feature code (STEP 2). Contract: src\dotnet\module_2b\spec.md, section 18 (18.2 to 18.9).
#
#   Group V   bs protect --vm, end to end (spec 18.9, V1 to V12):
#             V1  no --vm: no vm-report.json, no BsVm.Runtime.dll, no steps.module_4a
#             V2  --vm file missing: exit 66, output not created
#             V3  .NET Framework input with --vm: exit 65, output not created
#             V4  directory input with --vm: exit 64, output not created
#             V5  whitelist selects an Avalonia type: exit 65, out\protected moved to out\work\obfuscar-only,
#                 steps.module_4a 65
#             V6  candidate list used as vm.json: exit 0; the protected program prints what the plain build prints;
#                 every selected method is rewritten; BsVm.Runtime.dll is there and deps.json names it
#             V7  module_4a never returns (stand-in module_4a.exe, BS_TOOL_TIMEOUT_MS=30000): exit 75,
#                 out\protected moved, the stand-in is gone afterwards
#             V8  out\work removed after success; kept with --keep-work (out\work\vm present)
#             V9  success report: exitCode 0, steps.module_4a 0, checks v1 and v2 PASS
#             V10 one valid rule plus one rule that matches no method: exit 65, out\protected moved
#             V11 two plain runs give the same vm-candidates.json (names are stable)
#             V12 review 1A cannot start (the step-1A call renames the 1A stand-in): exit 75, review text,
#                 out\protected not left, Obfuscar output moved to out\work\obfuscar-only
#             V13 review 1A exits -1, a real exit code (--vm): exit 3, out\protected moved
#   Group XV  a tool that cannot start: XV1 4A (--vm), XV2 vm-candidates 1A, XV3 vm-candidates 4A: exit 75
#   Group CV  bs vm-candidates (spec 18.8, CV1 to CV4):
#             CV1 exit 0; vm-candidates.json has schemaVersion "0.1" and a non-empty methods list
#             CV2 no Avalonia or CompiledAvaloniaXaml type; no '<' or '{' in any candidate name
#             CV3 every candidate is "eligible" in vm-candidates-report.json
#             CV4 --out not empty: exit 64 (existing file kept); input missing: 66; .NET Framework input: 65
#             CV5 nested types: vm-candidates lists NestedLib.Holder+Inner::Twice (exit 0); nothing under the Avalonia
#                 namespace (nested Avalonia.Fake.Shell/Hidden) is listed; 4A accepts the 1A spelling NestedLib.Holder/Inner
#                 (the last two must not create --out)
#             CV6 and CV7 (2026-12-30): in the protected ComplexDemo, the 7 rows with reason XAML and the CGEN rows are not listed
#                 (XAML: members of Avalonia's XAML compiler; CGEN: types marked CompilerGenerated; the reasons come from 4A)
#
# Every bs run has a watchdog: 60 s (V7: 180 s). A run still alive then is killed with its tree and its check fails.
# The work folder is printed at the start and kept at the end, as in test_module_2b.ps1.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_module_2b_vm.ps1 -ObfuscarDll <path>\GlobalTools.dll
#   (or set the environment variable BS_OBFUSCAR_DLL; default: <repo>\dist\obfuscar\GlobalTools.dll)
#
# Prerequisites (exit 2, nothing run): dotnet SDK, csc.exe (.NET Framework 4.x), the Obfuscar GlobalTools.dll,
#   the sample (module_2a_fixture\Sample), bs.exe and the 1A, 1B, 1C, 2A children (built by deploy.ps1 into
#   src\dotnet), and the 4A files built in src\dotnet\module_4a (dotnet build src\dotnet\module_4a\module_4a.csproj -c Release).
# Exit codes: 0 = all PASS | 1 = at least one FAIL | 2 = prerequisite missing | 3 = no FAIL but some NOT RUN
#             (no check in this script can be NOT RUN; 3 is kept for the convention of the other benchmarks)

param([string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL)

$ErrorActionPreference = "Stop"
$here        = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo        = (Resolve-Path (Join-Path $here "..\..")).Path
$dotnetDir   = Join-Path $repo "src\dotnet"
$module4aDir = Join-Path $dotnetDir "module_4a"
$fixtureSrc  = Join-Path $here "module_2a_fixture\Sample"
$csc         = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$utf8NoBom   = New-Object System.Text.UTF8Encoding($false)
if (-not $ObfuscarDll) { $ObfuscarDll = Join-Path $repo "dist\obfuscar\GlobalTools.dll" }

# ---------- prerequisites (exit 2: nothing was run) ----------
if (-not (Test-Path -LiteralPath $ObfuscarDll)) {
    Write-Host "[missing] Obfuscar GlobalTools.dll: $ObfuscarDll (pass -ObfuscarDll or set BS_OBFUSCAR_DLL)" -ForegroundColor Red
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
if (-not (Test-Path -LiteralPath (Join-Path $fixtureSrc "Sample.csproj"))) {
    Write-Host "[missing] sample: $fixtureSrc" -ForegroundColor Red
    exit 2
}

$bsBuilt    = Join-Path $dotnetDir "module_2b\bs.exe"
$childBuilt = @(
    (Join-Path $dotnetDir "module_1a\module_1a.exe"),
    (Join-Path $dotnetDir "module_1a\dnlib.dll"),
    (Join-Path $dotnetDir "module_1b\module_1b.exe"),
    (Join-Path $dotnetDir "module_1c\module_1c.exe"),
    (Join-Path $dotnetDir "module_2a\module_2a.exe")
)
$vmNames  = @("module_4a.exe", "module_4a.dll", "module_4a.runtimeconfig.json", "module_4a.deps.json",
    "BsVm.Runtime.dll", "AsmResolver.dll", "AsmResolver.DotNet.dll", "AsmResolver.PE.dll", "AsmResolver.PE.File.dll")
$vmBuilt  = @($vmNames | ForEach-Object { Join-Path $module4aDir $_ })
$required = @($bsBuilt) + $childBuilt + $vmBuilt
$notBuilt = @($required | Where-Object { -not (Test-Path -LiteralPath $_) })
if ($notBuilt.Count -gt 0) {
    Write-Host "[not built] these files are missing, so nothing was run:" -ForegroundColor Red
    foreach ($m in $notBuilt) { Write-Host "  $m" -ForegroundColor Red }
    Write-Host "bs.exe and the children: deploy.ps1. The 4A files: dotnet build src\dotnet\module_4a\module_4a.csproj -c Release" -ForegroundColor Red
    exit 2
}

$work = Join-Path $env:TEMP ("bs_2bvm_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

# ---------- helpers ----------
$results = New-Object System.Collections.ArrayList
function Check([string]$grp, [string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Group = $grp; Name = $name; Pass = $ok; NotRun = $false })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}  {3}" -f $tag, $grp, $name, $detail
}
function NotRun([string]$grp, [string]$name, [string]$why) {
    [void]$results.Add([pscustomobject]@{ Group = $grp; Name = $name; Pass = $false; NotRun = $true })
    "NOT RUN  {0}  {1}  ({2})" -f $grp, $name, $why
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
# Runs $exe under a watchdog. Code is -999 when the watchdog killed the process tree.
function Invoke-Bounded([string]$exe, [string[]]$argList, [int]$watchdogMs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($argList | ForEach-Object { Quote-Arg $_ }) -join " ")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # bs.exe writes its messages in the OEM code page (936). Decode them the same way, so the Chinese text checks match (V12).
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
function Read-JsonFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
# steps.<name> of a bs-report.json object, or $null.
function Get-StepValue($rep, [string]$name) {
    if ($null -eq $rep -or $null -eq $rep.steps) { return $null }
    $prop = $rep.steps.PSObject.Properties[$name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}
# Status of the check with this id in a bs-report.json object, or $null.
function Get-CheckStatus($rep, [string]$id) {
    if ($null -eq $rep -or $null -eq $rep.checks) { return $null }
    $hit = @($rep.checks | Where-Object { $_.id -eq $id })
    if ($hit.Count -eq 0) { return $null }
    return [string]$hit[0].status
}
function Get-Norm([string]$s) {
    if ($null -eq $s) { return "" }
    return (($s -replace "`r`n", "`n") -replace "`r", "`n").Trim()
}
function New-FakeTfmDll([string]$name, [string]$tfm) {
    $src = Join-Path $fx ($name + ".cs")
    $dst = Join-Path $fx ($name + ".dll")
    $code = '[assembly: System.Runtime.Versioning.TargetFramework("' + $tfm + '")]' + "`r`n" + 'public static class ' + $name + ' { }' + "`r`n"
    [System.IO.File]::WriteAllText($src, $code, $utf8NoBom)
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

# ---------- fixtures ----------
$fx = Join-Path $work "fixtures"
New-Item -ItemType Directory -Force -Path $fx | Out-Null

# .NET 8 sample: the same fixture as module 2A group B and module 2B group E.
$sample8 = Join-Path $fx "sample8"
Copy-Item -LiteralPath $fixtureSrc -Destination $sample8 -Recurse
$sample8Out = Join-Path $fx "sample8_out"
$ErrorActionPreference = "Continue"
$buildLog = (& dotnet build (Join-Path $sample8 "Sample.csproj") -c Release -o $sample8Out --nologo 2>&1 | Out-String)
$buildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$dll8 = Join-Path $sample8Out "Sample.dll"
if ($buildCode -ne 0 -or -not (Test-Path -LiteralPath $dll8)) {
    Write-Host "[fixture build failed]" -ForegroundColor Red
    $buildLog
    exit 2
}
$plainRun = Invoke-Bounded "dotnet" @($dll8) 60000
if ($plainRun.Code -ne 0) {
    Write-Host ("[fixture run failed] plain Sample.dll exit code " + $plainRun.Code) -ForegroundColor Red
    $plainRun.Out
    exit 2
}

# Flat tool folder for --bin-dir: bs.exe, its children and the 4A files side by side.
$bin = Join-Path $work "bin"
New-Item -ItemType Directory -Force -Path $bin | Out-Null
Copy-Item -LiteralPath $bsBuilt -Destination $bin
foreach ($f in $childBuilt) { Copy-Item -LiteralPath $f -Destination $bin }
foreach ($f in $vmBuilt) { Copy-Item -LiteralPath $f -Destination $bin }
$bs = Join-Path $bin "bs.exe"

# Stand-in for module_4a.exe that never returns (V7). Its folder is a copy of $bin with the stand-in in place of module_4a.exe.
$fxTools = Join-Path $fx "tools"
New-Item -ItemType Directory -Force -Path $fxTools | Out-Null
$hangSrc = Join-Path $fxTools "hang4a.cs"
$hangExe = Join-Path $fxTools "hang4a.exe"
[System.IO.File]::WriteAllText($hangSrc, 'public static class Hang4A { public static void Main() { System.Threading.Thread.Sleep(System.Threading.Timeout.Infinite); } }' + "`r`n", $utf8NoBom)
$ErrorActionPreference = "Continue"
$hangBuild = (& $csc /nologo /target:exe ("/out:" + $hangExe) $hangSrc 2>&1 | Out-String)
$hangCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($hangCode -ne 0 -or -not (Test-Path -LiteralPath $hangExe)) {
    Write-Host "[csc failed] $hangBuild" -ForegroundColor Red
    exit 2
}
$binHang = Join-Path $work "bin_hang"
Copy-Item -LiteralPath $bin -Destination $binHang -Recurse
Copy-Item -LiteralPath $hangExe -Destination (Join-Path $binHang "module_4a.exe") -Force

# .NET Framework 4.7 library (V3, CV4): the 1A route reports .NET Framework.
$fxLib = New-FakeTfmDll "Fx47Lib" ".NETFramework,Version=v4.7"
# On the .NET Framework route bs protect wants an existing --confuser file; its content is never used there.
$confDummy = Join-Path $fx "ConfuserDummy.exe"
[System.IO.File]::WriteAllText($confDummy, "", $utf8NoBom)
# Directory input (V4): a copy of the sample's build folder.
$dirIn = Join-Path $work "dirin"
Copy-Item -LiteralPath $sample8Out -Destination $dirIn -Recurse

# Whitelists written by hand.
$vmDir = Join-Path $work "vmjson"
New-Item -ItemType Directory -Force -Path $vmDir | Out-Null
$avaloniaVm = Join-Path $vmDir "avalonia.json"
$missingVm  = Join-Path $vmDir "does-not-exist.json"
[System.IO.File]::WriteAllText($avaloniaVm, '{"schemaVersion":"0.1","methods":[{"type":"CompiledAvaloniaXaml.Sub.SkipProbeQux","method":"Run"}]}', $utf8NoBom)

$runs = Join-Path $work "runs"
New-Item -ItemType Directory -Force -Path $runs | Out-Null

# ---------- plain runs: V1 and V11 ----------
$plain1 = Join-Path $runs "plain1"
$plain2 = Join-Path $runs "plain2"
$rPlain1 = Invoke-Bounded $bs @("protect", $dll8, "--out", $plain1, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll) 60000
$rPlain2 = Invoke-Bounded $bs @("protect", $dll8, "--out", $plain2, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll) 60000
$repPlain1 = Read-JsonFile (Join-Path $plain1 "bs-report.json")
$v1Ok = ($rPlain1.Code -eq 0) -and (-not $rPlain1.Killed)
$v1Ok = $v1Ok -and (-not (Test-Path -LiteralPath (Join-Path $plain1 "vm-report.json")))
$v1Ok = $v1Ok -and (-not (Test-Path -LiteralPath (Join-Path $plain1 "protected\BsVm.Runtime.dll")))
$v1Ok = $v1Ok -and ($null -ne $repPlain1) -and ($null -eq (Get-StepValue $repPlain1 "module_4a"))
Check "V" "V1 no --vm: exit 0; no vm-report.json, no BsVm.Runtime.dll, no steps.module_4a" $v1Ok ("exit " + $rPlain1.Code)

# ---------- candidate lists: CV1 to CV3, and the second half of V11 ----------
$cand1 = Join-Path $runs "cand1"
$cand2 = Join-Path $runs "cand2"
$rCand1 = Invoke-Bounded $bs @("vm-candidates", (Join-Path $plain1 "protected\Sample.dll"), "--out", $cand1, "--bin-dir", $bin) 60000
$rCand2 = Invoke-Bounded $bs @("vm-candidates", (Join-Path $plain2 "protected\Sample.dll"), "--out", $cand2, "--bin-dir", $bin) 60000
$candFile1 = Join-Path $cand1 "vm-candidates.json"
$candFile2 = Join-Path $cand2 "vm-candidates.json"
$candRepFile1 = Join-Path $cand1 "vm-candidates-report.json"
$cand = Read-JsonFile $candFile1
$candList = @()
if ($null -ne $cand -and $null -ne $cand.methods) { $candList = @($cand.methods) }

$v11Ok = ($rPlain2.Code -eq 0) -and ($rCand1.Code -eq 0) -and ($rCand2.Code -eq 0)
$v11Ok = $v11Ok -and (Test-Path -LiteralPath $candFile1) -and (Test-Path -LiteralPath $candFile2)
if ($v11Ok) {
    $t1 = Get-Norm (Get-Content -LiteralPath $candFile1 -Raw -Encoding UTF8)
    $t2 = Get-Norm (Get-Content -LiteralPath $candFile2 -Raw -Encoding UTF8)
    $v11Ok = ($t1 -ne "") -and ($t1 -eq $t2)
}
Check "V" "V11 two plain runs give the same vm-candidates.json (names are stable)" $v11Ok ("exit " + $rPlain2.Code + " / " + $rCand1.Code + " / " + $rCand2.Code)

$cv1Ok = ($rCand1.Code -eq 0) -and ($null -ne $cand) -and ([string]$cand.schemaVersion -eq "0.1") -and ($candList.Count -gt 0)
Check "CV" "CV1 vm-candidates on the protected Sample.dll: exit 0; schemaVersion 0.1; non-empty methods list" $cv1Ok ("exit " + $rCand1.Code + ", candidates " + $candList.Count)

$badNames = @($candList | Where-Object { (([string]$_.type) -match '^(Avalonia|CompiledAvaloniaXaml)(\.|$)') -or (([string]$_.type) -match '[<{]') -or (([string]$_.method) -match '[<{]') })
$cv2Ok = ($candList.Count -gt 0) -and ($badNames.Count -eq 0)
Check "CV" "CV2 no Avalonia or CompiledAvaloniaXaml type; no '<' or '{' in any candidate name" $cv2Ok ("names rejected: " + $badNames.Count)

$candRep = Read-JsonFile $candRepFile1
$repRows = @()
if ($null -ne $candRep -and $null -ne $candRep.methods) { $repRows = @($candRep.methods) }
$notEligible = @()
foreach ($c in $candList) {
    $rows = @($repRows | Where-Object { (([string]$_.type) -ceq ([string]$c.type)) -and (([string]$_.method) -ceq ([string]$c.method)) })
    $allOk = ($rows.Count -gt 0) -and (@($rows | Where-Object { ([string]$_.status) -ne "eligible" }).Count -eq 0)
    if (-not $allOk) { $notEligible += ([string]$c.type + "::" + [string]$c.method) }
}
$cv3Ok = ($candList.Count -gt 0) -and ($null -ne $candRep) -and ($notEligible.Count -eq 0)
Check "CV" "CV3 every candidate is eligible in vm-candidates-report.json" $cv3Ok ("not eligible: " + $notEligible.Count)

# CV4: three refusals of vm-candidates.
$cand4 = Join-Path $runs "cand4_notempty"
New-Item -ItemType Directory -Force -Path $cand4 | Out-Null
[System.IO.File]::WriteAllText((Join-Path $cand4 "keep.txt"), "keep", $utf8NoBom)
$rC4a = Invoke-Bounded $bs @("vm-candidates", (Join-Path $plain1 "protected\Sample.dll"), "--out", $cand4, "--bin-dir", $bin) 60000
$c4aKept = Test-Path -LiteralPath (Join-Path $cand4 "keep.txt")
$cand5 = Join-Path $runs "cand5_missing_input"
$rC4b = Invoke-Bounded $bs @("vm-candidates", (Join-Path $work "no-such.dll"), "--out", $cand5, "--bin-dir", $bin) 60000
$cand6 = Join-Path $runs "cand6_netfx"
$rC4c = Invoke-Bounded $bs @("vm-candidates", $fxLib, "--out", $cand6, "--bin-dir", $bin) 60000
$cv4Ok = ($rC4a.Code -eq 64) -and $c4aKept
$cv4Ok = $cv4Ok -and ($rC4b.Code -eq 66) -and (-not (Test-Path -LiteralPath $cand5))
$cv4Ok = $cv4Ok -and ($rC4c.Code -eq 65) -and (-not (Test-Path -LiteralPath $cand6))
Check "CV" "CV4 --out not empty: 64 (file kept); input missing: 66; .NET Framework input: 65; the last two create no --out" $cv4Ok ("exit " + $rC4a.Code + " / " + $rC4b.Code + " / " + $rC4c.Code)

# CV5: nested types. A nested type is written in the 1A form (Outer/Inner) and 4A must accept it;
# a nested type under an Avalonia namespace must not be listed (1A gives nested types an empty namespace).
$nestSrc = Join-Path $fx "NestedLib.cs"
$nestDll = Join-Path $fx "NestedLib.dll"
$nestCode = '[assembly: System.Runtime.Versioning.TargetFramework(".NETCoreApp,Version=v8.0")]' + "`r`n" +
    'namespace NestedLib { public static class Holder { public class Inner { public static int Twice(int x) { return x * 2; } } } }' + "`r`n" +
    'namespace Avalonia.Fake { public static class Shell { public class Hidden { public static int Thrice(int x) { return x * 3; } } } }' + "`r`n"
[System.IO.File]::WriteAllText($nestSrc, $nestCode, $utf8NoBom)
$ErrorActionPreference = "Continue"
$nestBuild = (& $csc /nologo /target:library ("/out:" + $nestDll) $nestSrc 2>&1 | Out-String)
$nestBuildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($nestBuildCode -ne 0 -or -not (Test-Path -LiteralPath $nestDll)) {
    Write-Host "[csc failed] $nestBuild" -ForegroundColor Red
    exit 2
}
# 4A needs <name>.runtimeconfig.json next to the input; the fake library is never run, so the sample's file is enough.
Copy-Item -LiteralPath (Join-Path $sample8Out "Sample.runtimeconfig.json") -Destination (Join-Path $fx "NestedLib.runtimeconfig.json") -Force
$cand7 = Join-Path $runs "cand7_nested"
$rC5 = Invoke-Bounded $bs @("vm-candidates", $nestDll, "--out", $cand7, "--bin-dir", $bin) 60000
$nestCand = Read-JsonFile (Join-Path $cand7 "vm-candidates.json")
$nestList = @()
if ($null -ne $nestCand -and $null -ne $nestCand.methods) { $nestList = @($nestCand.methods) }
$hasInner = @($nestList | Where-Object { (([string]$_.type) -eq "NestedLib.Holder+Inner") -and (([string]$_.method) -eq "Twice") }).Count -eq 1
$avaloniaEntries = @($nestList | Where-Object { (([string]$_.type) -match 'Avalonia') }).Count
# 4A also accepts the 1A spelling (Outer/Inner) of a nested type: a --report-only run with that spelling must find the method.
$slashRules = Join-Path $fx "nested_slash_vm.json"
[System.IO.File]::WriteAllText($slashRules, '{"schemaVersion":"0.1","methods":[{"type":"NestedLib.Holder/Inner","method":"Twice"}]}' + "`r`n", $utf8NoBom)
$slashRep = Join-Path $runs "cand7_4a_slash_rep"
New-Item -ItemType Directory -Force -Path $slashRep | Out-Null
$rSlash = Invoke-Bounded (Join-Path $bin "module_4a.exe") @($nestDll, $slashRules, $slashRep, "--report-only") 60000
$slashRepObj = Read-JsonFile (Join-Path $slashRep "vm-report.json")
$slashRows = @()
if ($null -ne $slashRepObj -and $null -ne $slashRepObj.methods) { $slashRows = @($slashRepObj.methods) }
$slashEligible = @($slashRows | Where-Object { (([string]$_.type) -eq "NestedLib.Holder+Inner") -and (([string]$_.method) -eq "Twice") -and (([string]$_.status) -eq "eligible") }).Count -eq 1
$cv5Ok = ($rC5.Code -eq 0) -and $hasInner -and ($avaloniaEntries -eq 0) -and ($rSlash.Code -eq 0) -and $slashEligible
Check "CV" "CV5 nested types: vm-candidates lists NestedLib.Holder+Inner::Twice (exit 0), no Avalonia.Fake entry; 4A accepts NestedLib.Holder/Inner (report-only exit 0, row eligible)" $cv5Ok ("candidates " + $nestList.Count + ", Avalonia entries " + $avaloniaEntries + ", 4A slash exit " + $rSlash.Code + ", eligible row " + $slashEligible)

# ---------- CV6 and CV7: members with reason XAML (Avalonia's XAML compiler) and CGEN (CompilerGenerated types) ----------
# The candidate list is built from the protected DLL, where Obfuscar has renamed these members, so the check
# uses the 4A reasons, not the names (names compare with -ceq: Obfuscar renames A and a apart). Expected: 7 XAML rows (3 populate, 3 trampoline, 1 DynamicSetters member),
# at least one CGEN row, and no row with either reason listed in vm-candidates.json.
# Needs tests\dotnet8_complex\ComplexDemo built (run_test.ps1); otherwise NOT RUN.
$cdPlain6 = Join-Path $repo "tests\dotnet8_complex\ComplexDemo\bin\Release\net8.0\ComplexDemo.dll"
$cv6Protect = Join-Path $runs "cv6_protect"
$cv6Cand = Join-Path $runs "cv6_cand"
function Test-Listed($cands, $row) {
    foreach ($c in $cands) {
        if (([string]$c.type) -ceq ([string]$row.type) -and ([string]$c.method) -ceq ([string]$row.method)) { return $true }
    }
    return $false
}
if (-not (Test-Path -LiteralPath $cdPlain6)) {
    NotRun "CV" "CV6 XAML rows (7) are not listed in vm-candidates (protected ComplexDemo)" "ComplexDemo plain build missing (run tests\dotnet8_complex\run_test.ps1 first)"
    NotRun "CV" "CV7 CGEN rows exist and are not listed in vm-candidates (protected ComplexDemo)" "ComplexDemo plain build missing"
} else {
    $rCv6p = Invoke-Bounded $bs @("protect", $cdPlain6, "--out", $cv6Protect, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll) 900000
    $rCv6c = Invoke-Bounded $bs @("vm-candidates", (Join-Path $cv6Protect "protected\ComplexDemo.dll"), "--out", $cv6Cand, "--bin-dir", $bin) 120000
    $cv6Rep = Read-JsonFile (Join-Path $cv6Cand "vm-candidates-report.json")
    $cv6List = Read-JsonFile (Join-Path $cv6Cand "vm-candidates.json")
    $cv6Rows = @()
    if ($null -ne $cv6Rep -and $null -ne $cv6Rep.methods) { $cv6Rows = @($cv6Rep.methods) }
    $cv6Cands = @()
    if ($null -ne $cv6List -and $null -ne $cv6List.methods) { $cv6Cands = @($cv6List.methods) }
    $xamlRows = @($cv6Rows | Where-Object { ([string]$_.reason) -eq "XAML" })
    $cgenRows = @($cv6Rows | Where-Object { ([string]$_.reason) -eq "CGEN" })
    $xamlListed = @($xamlRows | Where-Object { Test-Listed $cv6Cands $_ }).Count
    $cgenListed = @($cgenRows | Where-Object { Test-Listed $cv6Cands $_ }).Count
    $cv6Ok = ($rCv6p.Code -eq 0) -and ($rCv6c.Code -eq 0) -and ($cv6Cands.Count -gt 0) -and ($xamlRows.Count -eq 7) -and ($xamlListed -eq 0)
    Check "CV" "CV6 protected ComplexDemo: 7 rows with reason XAML, none listed in vm-candidates.json" $cv6Ok ("protect exit " + $rCv6p.Code + ", candidates exit " + $rCv6c.Code + ", XAML rows " + $xamlRows.Count + ", listed " + $xamlListed + ", candidates " + $cv6Cands.Count)
    $cv7Ok = ($rCv6c.Code -eq 0) -and ($cgenRows.Count -ge 1) -and ($cgenListed -eq 0)
    Check "CV" "CV7 protected ComplexDemo: CGEN rows exist (renamed compiler-generated types) and none is listed" $cv7Ok ("CGEN rows " + $cgenRows.Count + ", listed " + $cgenListed)
}

# ---------- protect with --vm: V6, V8, V9 (success path) ----------
$vmFile = $candFile1
$out6 = Join-Path $runs "v6_vm"
$rV6 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out6, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $vmFile) 60000
$repV6 = Read-JsonFile (Join-Path $out6 "bs-report.json")
$vmRep6 = Read-JsonFile (Join-Path $out6 "vm-report.json")
$runVm6 = Invoke-Bounded "dotnet" @((Join-Path $out6 "protected\Sample.dll")) 60000
$sameStdout = ($runVm6.Code -eq 0) -and ((Get-Norm $runVm6.Out) -eq (Get-Norm $plainRun.Out))
$allRewritten = ($null -ne $vmRep6) -and ($null -ne $vmRep6.summary)
if ($allRewritten) {
    $allRewritten = ([int]$vmRep6.summary.selected -gt 0) -and ([int]$vmRep6.summary.rewritten -eq [int]$vmRep6.summary.selected)
    $allRewritten = $allRewritten -and (@($vmRep6.methods | Where-Object { ([string]$_.status) -ne "rewritten" }).Count -eq 0)
}
$runtimeHere = Test-Path -LiteralPath (Join-Path $out6 "protected\BsVm.Runtime.dll")
$depsText = ""
$depsFile6 = Join-Path $out6 "protected\Sample.deps.json"
if (Test-Path -LiteralPath $depsFile6) { $depsText = Get-Content -LiteralPath $depsFile6 -Raw -Encoding UTF8 }
$depsNames = ($depsText -match 'BsVm\.Runtime')
$v6Ok = ($rV6.Code -eq 0) -and $sameStdout -and $allRewritten -and $runtimeHere -and $depsNames
Check "V" "V6 candidate list -> --vm: exit 0; protected output prints what the plain build prints; all selected methods rewritten; BsVm.Runtime.dll present; deps.json names it" $v6Ok ("exit " + $rV6.Code + ", stdout same " + $sameStdout)

$v9Ok = ($null -ne $repV6) -and ($repV6.exitCode -eq 0) -and ((Get-StepValue $repV6 "module_4a") -eq 0)
$v9Ok = $v9Ok -and ((Get-CheckStatus $repV6 "v1") -eq "PASS") -and ((Get-CheckStatus $repV6 "v2") -eq "PASS")
Check "V" "V9 success report: exitCode 0; steps.module_4a 0; checks v1 and v2 PASS" $v9Ok ("exit " + $rV6.Code)

$out8 = Join-Path $runs "v8_keep_work"
$rV8 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out8, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $vmFile, "--keep-work") 60000
$v8Ok = ($rV6.Code -eq 0) -and (-not (Test-Path -LiteralPath (Join-Path $out6 "work")))
$v8Ok = $v8Ok -and ($rV8.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $out8 "work\vm"))
Check "V" "V8 success: out\work removed by default; kept with --keep-work (out\work\vm present)" $v8Ok ("exit " + $rV6.Code + " / " + $rV8.Code)

# ---------- protect with --vm: V10, V5 (failure paths: out\protected moved) ----------
$out10 = Join-Path $runs "v10_unmatched_rule"
$typoFile = Join-Path $vmDir "unmatched.json"
if ($candList.Count -gt 0) {
    $first = $candList[0]
    $typoObj = [pscustomobject]@{ schemaVersion = "0.1"; methods = @($first, [pscustomobject]@{ type = [string]$first.type; method = "NoSuchMethodXyz" }) }
    [System.IO.File]::WriteAllText($typoFile, ($typoObj | ConvertTo-Json -Depth 5), $utf8NoBom)
    $rV10 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out10, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $typoFile) 60000
    $v10Ok = ($rV10.Code -eq 65) -and (-not (Test-Path -LiteralPath (Join-Path $out10 "protected")))
    $v10Ok = $v10Ok -and (Test-Path -LiteralPath (Join-Path $out10 "work\obfuscar-only\Sample.dll"))
    Check "V" "V10 one valid rule plus one rule that matches no method: exit 65; out\protected moved to out\work\obfuscar-only" $v10Ok ("exit " + $rV10.Code)
}
else {
    Check "V" "V10 one valid rule plus one rule that matches no method: exit 65; out\protected moved to out\work\obfuscar-only" $false "no candidates, so the rule file could not be built"
}

$out5 = Join-Path $runs "v5_avalonia_rule"
$rV5 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out5, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $avaloniaVm) 60000
$repV5 = Read-JsonFile (Join-Path $out5 "bs-report.json")
$v5Ok = ($rV5.Code -eq 65) -and (-not (Test-Path -LiteralPath (Join-Path $out5 "protected")))
$v5Ok = $v5Ok -and (Test-Path -LiteralPath (Join-Path $out5 "work\obfuscar-only\Sample.dll"))
$v5Ok = $v5Ok -and ($null -ne $repV5) -and ((Get-StepValue $repV5 "module_4a") -eq 65)
Check "V" "V5 whitelist selects an Avalonia type: exit 65; out\protected moved to out\work\obfuscar-only; steps.module_4a 65" $v5Ok ("exit " + $rV5.Code)

# ---------- protect with --vm: V2, V3, V4 (refusals before anything is created) ----------
$out2 = Join-Path $runs "v2_vm_missing"
$rV2 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out2, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $missingVm) 60000
Check "V" "V2 --vm file does not exist: exit 66; output not created" (($rV2.Code -eq 66) -and (-not (Test-Path -LiteralPath $out2))) ("exit " + $rV2.Code)

$out3 = Join-Path $runs "v3_netfx_with_vm"
$rV3 = Invoke-Bounded $bs @("protect", $fxLib, "--out", $out3, "--bin-dir", $bin, "--confuser", $confDummy, "--obfuscar", $ObfuscarDll, "--vm", $avaloniaVm) 60000
Check "V" ".NET Framework input with --vm: exit 65; output not created" (($rV3.Code -eq 65) -and (-not (Test-Path -LiteralPath $out3))) ("exit " + $rV3.Code)

$out4 = Join-Path $runs "v4_directory_with_vm"
$rV4 = Invoke-Bounded $bs @("protect", $dirIn, "--out", $out4, "--bin-dir", $bin, "--obfuscar", $ObfuscarDll, "--vm", $avaloniaVm) 60000
Check "V" "V4 directory input with --vm: exit 64; output not created" (($rV4.Code -eq 64) -and (-not (Test-Path -LiteralPath $out4))) ("exit " + $rV4.Code)

# ---------- V7: module_4a never returns ----------
$out7 = Join-Path $runs "v7_4a_timeout"
$v7Start = Get-Date
$env:BS_TOOL_TIMEOUT_MS = "30000"
try {
    $rV7 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out7, "--bin-dir", $binHang, "--obfuscar", $ObfuscarDll, "--vm", $vmFile) 180000
}
finally {
    Remove-Item Env:BS_TOOL_TIMEOUT_MS -ErrorAction SilentlyContinue
}
# The stand-in runs as module_4a.exe (copied from hang4a.exe), so it is found by its name and by a path under this run's work folder.
function Get-StandIn([datetime]$since) {
    return @(Get-Process -Name "module_4a" -ErrorAction SilentlyContinue | Where-Object {
        ($_.StartTime -ge $since) -and ($null -ne $_.Path) -and ($_.Path -like ("*" + (Split-Path -Leaf $work) + "*")) })
}
$stubGone = $false
$sw = [System.Diagnostics.Stopwatch]::StartNew()
while ($true) {
    $alive = Get-StandIn $v7Start
    if ($alive.Count -eq 0) { $stubGone = $true; break }
    if ($sw.ElapsedMilliseconds -gt 5000) { break }
    Start-Sleep -Milliseconds 200
}
foreach ($a in (Get-StandIn $v7Start)) {
    Stop-Process -Id $a.Id -Force -ErrorAction SilentlyContinue
}
$repV7 = Read-JsonFile (Join-Path $out7 "bs-report.json")
$v7Ok = (-not $rV7.Killed) -and ($rV7.Code -eq 75) -and (-not (Test-Path -LiteralPath (Join-Path $out7 "protected")))
$v7Ok = $v7Ok -and (Test-Path -LiteralPath (Join-Path $out7 "work\obfuscar-only\Sample.dll"))
$v7Ok = $v7Ok -and ($null -ne $repV7) -and ($repV7.exitCode -eq 75) -and $stubGone
Check "V" "V7 module_4a never returns (BS_TOOL_TIMEOUT_MS=30000): exit 75; out\protected moved; the stand-in is gone" $v7Ok ("exit " + $rV7.Code + ", killed by watchdog " + $rV7.Killed)

# ---------- V12: review 1A cannot start (--vm route; spec 18.9) ----------
# The 1A stand-in renames itself after the step-1A call (its arguments contain "manifest.json"), so the review call
# (manifest-vm.json) cannot start: a real start failure, exit 75. The stand-in source is the same as in test_module_2b.ps1.
$sabCs = @'
using System;
using System.Diagnostics;
using System.IO;

public static class Program
{
    public static int Main(string[] args)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string self = Path.GetFileNameWithoutExtension(System.Reflection.Assembly.GetEntryAssembly().Location);
        string marker = Environment.GetEnvironmentVariable("BS_PROXY_MARKER") ?? "";
        bool hit = marker.Length > 0 && string.Join(" ", args).IndexOf(marker, StringComparison.OrdinalIgnoreCase) >= 0;
        if (hit && string.Equals(Environment.GetEnvironmentVariable("BS_PROXY_MODE"), "exit-1")) return -1;
        string line = "";
        foreach (string a in args) { line += "\"" + a + "\" "; }
        int code;
        ProcessStartInfo real = new ProcessStartInfo(Path.Combine(dir, self + "_real.exe"), line.Trim());
        real.UseShellExecute = false;
        using (Process p = Process.Start(real))
        {
            p.WaitForExit();
            code = p.ExitCode;
        }
        if (hit)
        {
            string target = Environment.GetEnvironmentVariable("BS_PROXY_SABOTAGE");
            if (string.IsNullOrEmpty(target)) target = self + ".exe";
            string from = Path.Combine(dir, target);
            string to = from + ".gone";
            if (File.Exists(to)) File.Delete(to);
            File.Move(from, to);
        }
        return code;
    }
}

'@
$sabSrc = Join-Path $fxTools "sab.cs"
$sabExe = Join-Path $fxTools "sab.exe"
[System.IO.File]::WriteAllText($sabSrc, $sabCs, $utf8NoBom)
$ErrorActionPreference = "Continue"
$sabBuild = (& $csc /nologo /target:exe ("/out:" + $sabExe) $sabSrc 2>&1 | Out-String)
$sabCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($sabCode -ne 0 -or -not (Test-Path -LiteralPath $sabExe)) {
    Write-Host "[csc failed] $sabBuild" -ForegroundColor Red
    exit 2
}
# A stand-in tool folder: a copy of $bin whose module_1a.exe is the stand-in; the real 1A is kept as module_1a_real.exe.
function New-SabBin1A([string]$tag) {
    $b = Join-Path $work $tag
    Copy-Item -LiteralPath $bin -Destination $b -Recurse
    Copy-Item -LiteralPath (Join-Path $b "module_1a.exe") -Destination (Join-Path $b "module_1a_real.exe") -Force
    Copy-Item -LiteralPath $sabExe -Destination (Join-Path $b "module_1a.exe") -Force
    return $b
}
$binRev = New-SabBin1A "bin_rev1a"
$out12 = Join-Path $runs "v12_review_1a_start"
$env:BS_PROXY_MARKER = "manifest.json"
try {
    $rV12 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out12, "--bin-dir", $binRev, "--obfuscar", $ObfuscarDll, "--vm", $vmFile) 180000
}
finally {
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
}
$v12Rev = [regex]::Unescape('\u590d\u6838\u65f6 1A \u65e0\u6cd5\u542f\u52a8')   # the review message (prefix): review 1A cannot start
$v12Ok = (-not $rV12.Killed) -and ($rV12.Code -eq 75) -and ($rV12.Out -match $v12Rev)
$v12Ok = $v12Ok -and (-not (Test-Path -LiteralPath (Join-Path $out12 "protected")))
$v12Ok = $v12Ok -and (Test-Path -LiteralPath (Join-Path $out12 "work\obfuscar-only\Sample.dll"))
Check "V" "V12 review 1A cannot start (--vm): exit 75, review text, out\protected not left, Obfuscar output in work\obfuscar-only" $v12Ok ("exit " + $rV12.Code + ", killed by watchdog " + $rV12.Killed)

# ---------- V13: review 1A exits -1, a real exit code (--vm route) ----------
$binRev13 = New-SabBin1A "bin_rev1a_exit1"
$out13 = Join-Path $runs "v13_review_1a_exit_minus1"
$env:BS_PROXY_MARKER = "manifest-vm.json"
$env:BS_PROXY_MODE = "exit-1"
try {
    $rV13 = Invoke-Bounded $bs @("protect", $dll8, "--out", $out13, "--bin-dir", $binRev13, "--obfuscar", $ObfuscarDll, "--vm", $vmFile) 180000
}
finally {
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
}
$v13Ok = (-not $rV13.Killed) -and ($rV13.Code -eq 3) -and (-not (Test-Path -LiteralPath (Join-Path $out13 "protected"))) -and (Test-Path -LiteralPath (Join-Path $out13 "work\obfuscar-only\Sample.dll"))
Check "V" "V13 review 1A exits -1 (a real exit code, --vm): exit 3 (review FAIL), out\protected moved to work\obfuscar-only" $v13Ok ("exit " + $rV13.Code + ", killed by watchdog " + $rV13.Killed)

# ---------- XV1 to XV3: a tool that cannot start (--vm route and vm-candidates) ----------
$xvCant = [regex]::Unescape('\u65e0\u6cd5\u542f\u52a8')
# XV1: the 4A step cannot start: exit 75; out\protected moved to work\obfuscar-only.
$binXv1 = Join-Path $work "bad_4a"
Copy-Item -LiteralPath $bin -Destination $binXv1 -Recurse
Set-Content -LiteralPath (Join-Path $binXv1 "module_4a.exe") -Value "not a program" -Encoding ASCII
$outXv1 = Join-Path $runs "xv1_4a_start"
$rXv1 = Invoke-Bounded $bs @("protect", $dll8, "--out", $outXv1, "--bin-dir", $binXv1, "--obfuscar", $ObfuscarDll, "--vm", $vmFile) 60000
$xv1Ok = (-not $rXv1.Killed) -and ($rXv1.Code -eq 75) -and ($rXv1.Out -match ('4A.*' + $xvCant)) -and (-not (Test-Path -LiteralPath (Join-Path $outXv1 "protected"))) -and (Test-Path -LiteralPath (Join-Path $outXv1 "work\obfuscar-only\Sample.dll"))
Check "XV" "XV1 4A cannot start (--vm): exit 75, start-failure text, out\protected moved to work\obfuscar-only" $xv1Ok ("exit " + $rXv1.Code + ", killed by watchdog " + $rXv1.Killed)

# XV2: vm-candidates, 1A cannot start: exit 75.
$binXv2 = Join-Path $work "bad_1a_cand"
Copy-Item -LiteralPath $bin -Destination $binXv2 -Recurse
Set-Content -LiteralPath (Join-Path $binXv2 "module_1a.exe") -Value "not a program" -Encoding ASCII
$rXv2 = Invoke-Bounded $bs @("vm-candidates", $dll8, "--out", (Join-Path $runs "xv2_cand"), "--bin-dir", $binXv2) 60000
$xv2Ok = (-not $rXv2.Killed) -and ($rXv2.Code -eq 75) -and ($rXv2.Out -match ('1A.*' + $xvCant))
Check "XV" "XV2 vm-candidates, 1A cannot start: exit 75, start-failure text" $xv2Ok ("exit " + $rXv2.Code)

# XV3: vm-candidates, the 4A check cannot start: the 1A stand-in (marker "manifest.json") renames module_4a.exe after its call.
$binXv3 = New-SabBin1A "bin_xv3_4a"
$env:BS_PROXY_MARKER = "manifest.json"
$env:BS_PROXY_SABOTAGE = "module_4a.exe"
try {
    $rXv3 = Invoke-Bounded $bs @("vm-candidates", $dll8, "--out", (Join-Path $runs "xv3_cand"), "--bin-dir", $binXv3) 60000
}
finally {
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_SABOTAGE -ErrorAction SilentlyContinue
}
$xv3Ok = (-not $rXv3.Killed) -and ($rXv3.Code -eq 75) -and ($rXv3.Out -match ('4A.*' + $xvCant))
Check "XV" "XV3 vm-candidates, 4A cannot start (the 1A stand-in renamed module_4a.exe): exit 75, start-failure text" $xv3Ok ("exit " + $rXv3.Code)

# ---------- summary ----------
Write-Output ""
Write-Output "---"
Write-Output ("work folder: " + $work)
foreach ($g in @("V", "CV", "XV")) {
    $items = @($results | Where-Object { $_.Group -eq $g })
    $p = @($items | Where-Object { $_.Pass }).Count
    Write-Output ("group {0}: {1} of {2} PASS" -f $g, $p, $items.Count)
}
$fails = @($results | Where-Object { (-not $_.Pass) -and (-not $_.NotRun) }).Count
$notRunCount = @($results | Where-Object { $_.NotRun }).Count
if ($fails -gt 0) {
    Write-Output "SUMMARY: FAIL - $fails check(s)"
    exit 1
}
if ($notRunCount -gt 0) {
    Write-Output "SUMMARY: NOT RUN - $notRunCount check(s), no FAIL"
    exit 3
}
Write-Output "SUMMARY: PASS - all checks"
exit 0
