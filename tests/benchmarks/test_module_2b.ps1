# Benchmark for Module 2B (bs.exe, unified CLI). Written before the feature code (STEP 2).
#
#   Group R  argument checks, routing and refusals. Nothing is protected in this group.
#            R5 uses a real Windows DLL (65); R5b is a damaged file (70, decision D2).
#   Group E  .NET 8 route end to end: 1A -> 2A -> Obfuscar -> checks. Needs dotnet and Obfuscar.
#            E11: out\work is removed after success (decision 2). E12: a failed run keeps out\work\obfuscar.log.
#            E13: no .pdb in out\protected (decision 3).
#   Group F  .NET Framework route: a full run with ConfuserEx2 1.6.0 (F2), a ConfuserEx2 failure mapped
#            to 75 (F3), and the pass-through of 1C's refusal (F1). ConfuserEx2 comes from -ConfuserCli
#            (default tools\ConfuserEx-1.6.0\Confuser.CLI.exe); if it is missing, F2 and F3 print NOT RUN.
#   Group T  timeouts and process-tree kill (spec 17.2; N-T1 to N-T3). BS_TOOL_TIMEOUT_MS = 3000 ms for this group.
#            T1 Obfuscar hangs -> 75 in time, log says timeout; T2 grandchild gone; T3 1A hangs (routing call) -> 75;
#            T3b 1A hangs (.NET 8 step call) -> 75; T4 2A hangs -> 75; T5 nothing published, out\work kept;
#            T6 missing --obfuscar still 66; T7 the single-file review 1A hangs -> 75, out\protected removed (N-T4); T8 taskkill hangs, KillTree stays bounded (N-KT); T9 taskkill fails at once, Kill() fallback (N-KT); T10 1C hangs -> 75 (N-T2 for 1C); T11 single-file review 1A cannot start (the step-1A call renames the stand-in) -> 75 (N-T4 rule).
#            Every bs run in T has a 60 s watchdog (a red run ends quickly).
#   Group TD directory-mode timeouts (spec 17.2): a hang at each external call of the directory route (16.4).
#            TD1 routing 2A hangs; TD2 the 1A that the routing 2A starts hangs (tree kill reaches it);
#            TD3 step 6, 1A on the work copy hangs; TD4 step 7, 2A on the work copy hangs; TD5 Obfuscar hangs (step 8);
#            TD6 step 10, the review 1A hangs (real Obfuscar): out\protected removed (N-T4). Same 3 s timeout and 60 s watchdog as group T.
#            TD7 step 10, the review 1A cannot start (the step-7 nested 1A call renames the stand-in): exit 75, out\protected removed (N-T4 rule).
#   Group X  a tool that cannot start maps to 75 (N-T6): X1 routing 1A; X2 step 1A; X3 single-file 2A; X4 Obfuscar (dotnet
#            not on PATH); X5 .NET Framework route, 1C; X6 review 1A exits -1 (a real exit code): exit 3; X7 directory
#            listing 2A; X8 step 6 1A; X9 step 7 2A; X10 directory Obfuscar; X11 directory step-10 review 1A exits -1:
#            exit 3; X12 analyze 1A; X13 review 1A exits int.MinValue+1: exit 3; X14 analyze 1A exits int.MinValue:
#            exit 70; X15 1C exits int.MinValue+1: exit 70 (N-SENT).
#   Group W  another DLL's check of a single-file run (D3) times out: a WARN, exit 0 (N-W1). W1; W2 the other DLL's 1A exits int.MinValue+1: exit 0, no cannot-check WARN (N-SENT).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_module_2b.ps1 -ObfuscarDll <path>\tools\net8.0\any\GlobalTools.dll
#   (or set the environment variable BS_OBFUSCAR_DLL)
#
# Exit codes: 0 = all PASS | 1 = at least one FAIL | 2 = prerequisite missing (dotnet, Obfuscar, csc, sample)
#             3 = bs.exe or a child tool (1A, 1B, 1C, 2A) is not built yet (nothing was run)

param([string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL, [string]$ConfuserCli = $env:BS_CONFUSER_CLI)

$ErrorActionPreference = "Stop"
$here       = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo       = (Resolve-Path (Join-Path $here "..\..")).Path
$dotnetDir  = Join-Path $repo "src\dotnet"
$bsBuilt    = Join-Path $dotnetDir "module_2b\bs.exe"
$fixtureSrc = Join-Path $here "module_2a_fixture\Sample"
$fxRepoSample = Join-Path $repo "tests\test_files\sample.dll"   # built by csc without TargetFrameworkAttribute (see R17)
$csc        = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$skipRegex  = '^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z'
$utf8NoBom  = New-Object Text.UTF8Encoding($false)
if (-not $ConfuserCli) { $ConfuserCli = Join-Path $repo "tools\ConfuserEx-1.6.0\Confuser.CLI.exe" }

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
if (-not (Test-Path -LiteralPath $fxRepoSample)) {
    Write-Host "[missing] sample: $fxRepoSample" -ForegroundColor Red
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

$work = Join-Path $env:TEMP ("bs_2b_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

$results = New-Object System.Collections.ArrayList
function Check([string]$grp, [string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Group = $grp; Name = $name; Pass = $ok })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}  {3}" -f $tag, $grp, $name, $detail
}
function NotRun([string]$grp, [string]$name, [string]$why) {
    "NOT RUN  {0}  {1}  ({2})" -f $grp, $name, $why
}
function Invoke-Tool([string]$exe, [string[]]$argList) {
    $ErrorActionPreference = "Continue"
    $out = (& $exe @argList 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = $out }
}
function Get-Sha([string]$path) { return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
function Read-Json([string]$path) { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) }

# Flat tool folder: this is what --bin-dir should point to (bs.exe and its children side by side).
$dist = Join-Path $work "dist"
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item -LiteralPath $bsBuilt -Destination $dist
foreach ($f in $childBuilt) { Copy-Item -LiteralPath $f -Destination $dist }
$bs = Join-Path $dist "bs.exe"

# ---------- fixtures ----------
$fx = Join-Path $work "fixtures"
New-Item -ItemType Directory -Force -Path $fx | Out-Null

# .NET 8 sample: the same fixture as module 2A group B.
$sample8 = Join-Path $fx "sample8"
Copy-Item $fixtureSrc $sample8 -Recurse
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
$ErrorActionPreference = "Continue"
$plainRun = (& dotnet $dll8 2>&1 | Out-String)
$ErrorActionPreference = "Stop"

# Tiny assemblies that carry a TargetFrameworkAttribute for another framework.
# They need no SDK packages, so they build offline.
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
$fake6   = New-FakeTfmDll "Fake6" ".NETCoreApp,Version=v6.0"
$fake9   = New-FakeTfmDll "Fake9" ".NETCoreApp,Version=v9.0"
$fakeStd = New-FakeTfmDll "FakeStd" ".NETStandard,Version=v2.0"
# A .NET Framework 4.7 assembly that carries the attribute, as a VS build does. This is the FX fixture.
$fxSample = New-FakeTfmDll "Fx47" ".NETFramework,Version=v4.7"

# F2 fixture: a .NET Framework 4.7 console app that prints one line. The protected build must print the same line.
$fxAppSrc = Join-Path $fx "Fx47App.cs"
[IO.File]::WriteAllText($fxAppSrc, '[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.7")]' + "`r`n" + 'public static class Program { public static void Main() { System.Console.WriteLine("hello from fx47"); } }', $utf8NoBom)
$fxApp = Join-Path $fx "Fx47App.exe"
$ErrorActionPreference = "Continue"
$appBuild = (& $csc /nologo /target:exe ("/out:" + $fxApp) $fxAppSrc 2>&1 | Out-String)
$appBuildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($appBuildCode -ne 0 -or -not (Test-Path -LiteralPath $fxApp)) { Write-Host "[csc failed] $appBuild" -ForegroundColor Red; exit 2 }

# F3 fixture: RefApp.exe references Helper.dll. The benchmark copies only RefApp.exe to its input folder,
# so ConfuserEx2 cannot resolve the reference and fails.
$helperSrc = Join-Path $fx "Helper.cs"
[IO.File]::WriteAllText($helperSrc, 'public static class Helper { public static string Name() { return "helper"; } }', $utf8NoBom)
$helperDll = Join-Path $fx "Helper.dll"
$refSrc = Join-Path $fx "RefApp.cs"
[IO.File]::WriteAllText($refSrc, '[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.7")]' + "`r`n" + 'public static class Program { public static void Main() { System.Console.WriteLine(Helper.Name()); } }', $utf8NoBom)
$refExe = Join-Path $fx "RefApp.exe"
$ErrorActionPreference = "Continue"
$libBuild = (& $csc /nologo /target:library ("/out:" + $helperDll) $helperSrc 2>&1 | Out-String)
$libBuildCode = $LASTEXITCODE
$refBuild = (& $csc /nologo /target:exe ("/reference:" + $helperDll) ("/out:" + $refExe) $refSrc 2>&1 | Out-String)
$refBuildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($libBuildCode -ne 0 -or $refBuildCode -ne 0 -or -not (Test-Path -LiteralPath $refExe)) { Write-Host "[csc failed] $libBuild $refBuild" -ForegroundColor Red; exit 2 }

# Not a .NET program: an MZ header followed by zeros, with no CLI metadata.
$native = Join-Path $fx "native.dll"
$nativeBytes = New-Object byte[] 1024
$nativeBytes[0] = 0x4D
$nativeBytes[1] = 0x5A
[IO.File]::WriteAllBytes($native, $nativeBytes)

# A real Windows DLL (valid PE, no CLI header). 1A reports isManaged=false, so 2B refuses it with 65 (R5).
$kernelSrc = "C:\Windows\System32\kernel32.dll"
if (-not (Test-Path -LiteralPath $kernelSrc)) { Write-Host "[missing] $kernelSrc" -ForegroundColor Red; exit 2 }
$nativePe = Join-Path $fx "kernel32.dll"
Copy-Item -LiteralPath $kernelSrc -Destination $nativePe

# Stand-ins for a broken Obfuscar (not an assembly, so dotnet exits non-zero) and a broken ConfuserEx2.
$stubDir = Join-Path $fx "stub"
New-Item -ItemType Directory -Force -Path $stubDir | Out-Null
$stubObf = Join-Path $stubDir "GlobalTools.dll"
[IO.File]::WriteAllText($stubObf, "this is not an assembly", $utf8NoBom)
$fakeConfDir = Join-Path $fx "fakeconf"
New-Item -ItemType Directory -Force -Path $fakeConfDir | Out-Null
$fakeConf = Join-Path $fakeConfDir "Confuser.CLI.exe"
[IO.File]::WriteAllText($fakeConf, "not confuser", $utf8NoBom)   # no Confuser.Core.dll next to it

$missingConf = Join-Path $fx "nope\Confuser.CLI.exe"
$missingObf  = Join-Path $fx "nope\GlobalTools.dll"

# A bin folder that lacks most of the children.
$partial = Join-Path $work "partial"
New-Item -ItemType Directory -Force -Path $partial | Out-Null
Copy-Item -LiteralPath (Join-Path $dotnetDir "module_1a\module_1a.exe") -Destination $partial
Copy-Item -LiteralPath (Join-Path $dotnetDir "module_1a\dnlib.dll") -Destination $partial

# bs.exe alone in its own folder: tests the default --bin-dir (the exe's own folder).
$solo = Join-Path $work "solo"
New-Item -ItemType Directory -Force -Path $solo | Out-Null
Copy-Item -LiteralPath $bsBuilt -Destination $solo
$soloBs = Join-Path $solo "bs.exe"

$rRoot = Join-Path $work "R"
New-Item -ItemType Directory -Force -Path $rRoot | Out-Null

# ---------- Group R: arguments, routing, refusals ----------

$rj = Join-Path $rRoot "r1.json"
$x = Invoke-Tool $bs @("analyze", $fxSample, $rj)
$r1ok = ($x.Code -eq 0) -and (Test-Path -LiteralPath $rj) -and ((Get-Content -LiteralPath $rj -Raw) -match 'NETFramework,Version=v4')
Check "R" "R1 analyze forwards to module_1a: exit 0, JSON has the .NET Framework target" $r1ok "exit $($x.Code)"

$x = Invoke-Tool $bs @("analyze", (Join-Path $rRoot "missing.dll"))
Check "R" "R2 analyze with a missing input: exit 66" ($x.Code -eq 66) "exit $($x.Code)"

$x = Invoke-Tool $bs @()
Check "R" "R3 no arguments: exit 64" ($x.Code -eq 64) "exit $($x.Code)"

$x = Invoke-Tool $bs @("frobnicate")
Check "R" "R4 unknown command: exit 64" ($x.Code -eq 64) "exit $($x.Code)"

$o = Join-Path $rRoot "r5_out"
$x = Invoke-Tool $bs @("protect", $nativePe, "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf)
Check "R" "R5 non-managed PE (kernel32.dll copy, isManaged false): exit 65, output not created" (($x.Code -eq 65) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

# R5b (decision D2): a damaged file (MZ and zeros). 1A exits 65 (isManaged null); 2B maps a 1A failure to 70.
$o = Join-Path $rRoot "r5b_out"
$x = Invoke-Tool $bs @("protect", $native, "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf)
Check "R" "R5b damaged file (MZ and zeros): exit 70, output not created (D2)" (($x.Code -eq 70) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$cases = @(
    @{ id = "R6"; dll = $fake6;   tfm = "NETCoreApp,Version=v6.0" },
    @{ id = "R7"; dll = $fake9;   tfm = "NETCoreApp,Version=v9.0" },
    @{ id = "R8"; dll = $fakeStd; tfm = "NETStandard,Version=v2.0" }
)
foreach ($c in $cases) {
    $o = Join-Path $rRoot ($c.id + "_out")
    $x = Invoke-Tool $bs @("protect", $c.dll, "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf, "--obfuscar", $stubObf)
    $ok = ($x.Code -eq 65) -and ($x.Out -match [regex]::Escape($c.tfm)) -and (-not (Test-Path -LiteralPath $o))
    Check "R" ($c.id + " unsupported target " + $c.tfm + ": exit 65, names the framework, output not created") $ok "exit $($x.Code)"
}

$o = Join-Path $rRoot "r9_out"
New-Item -ItemType Directory -Force -Path $o | Out-Null
[IO.File]::WriteAllText((Join-Path $o "keep.txt"), "x", $utf8NoBom)
$x = Invoke-Tool $bs @("protect", $fxSample, "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf)
$keepOk = (Test-Path -LiteralPath (Join-Path $o "keep.txt")) -and (-not (Test-Path -LiteralPath (Join-Path $o "protected")))
Check "R" "R9 --out is not empty: exit 64, existing file untouched" (($x.Code -eq 64) -and $keepOk) "exit $($x.Code)"

$ov = Join-Path $rRoot "r10in"
New-Item -ItemType Directory -Force -Path $ov | Out-Null
Copy-Item -LiteralPath $fxSample -Destination (Join-Path $ov "sample.dll")
$o = Join-Path $ov "out"
$x = Invoke-Tool $bs @("protect", (Join-Path $ov "sample.dll"), "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf)
Check "R" "R10 --out inside the input folder: exit 64, output not created" (($x.Code -eq 64) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r11_out"
$x = Invoke-Tool $bs @("protect", $fxSample, "--out", $o, "--bin-dir", $dist)
Check "R" "R11 .NET Framework route without --confuser: exit 64, output not created" (($x.Code -eq 64) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r12_out"
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $o, "--bin-dir", $dist)
Check "R" ".NET 8 route without --obfuscar: exit 64, output not created" (($x.Code -eq 64) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r13_out"
$x = Invoke-Tool $bs @("protect", $fxSample, "--out", $o, "--bin-dir", $dist, "--confuser", $missingConf)
Check "R" "R13 --confuser file does not exist: exit 66, output not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r14_out"
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $o, "--bin-dir", $dist, "--obfuscar", $missingObf)
Check "R" "R14 --obfuscar file does not exist: exit 66, output not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r15_out"
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $o, "--bin-dir", $partial, "--obfuscar", $stubObf)
Check "R" "R15 --bin-dir lacks module_1b/1c/2a: exit 66, output not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

$o = Join-Path $rRoot "r16_out"
$x = Invoke-Tool $soloBs @("protect", $fxSample, "--out", $o, "--confuser", $fakeConf)
Check "R" "R16 default --bin-dir (bs.exe folder) lacks the children: exit 66, output not created" (($x.Code -eq 66) -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

# Added after the first run: tests\test_files\sample.dll has no TargetFrameworkAttribute. 1A then reports the
# runtime version (v4.0.30319), which is not a target framework, so 2B refuses it (missing field -> 65).
$o = Join-Path $rRoot "r17_out"
$x = Invoke-Tool $bs @("protect", $fxRepoSample, "--out", $o, "--bin-dir", $dist, "--confuser", $fakeConf)
Check "R" "R17 assembly without TargetFrameworkAttribute (1A reports v4.0.30319): exit 65, output not created" (($x.Code -eq 65) -and ($x.Out -match 'v4\.0\.30319') -and (-not (Test-Path -LiteralPath $o))) "exit $($x.Code)"

# R18: analyze without an output file prints the JSON to the terminal (spec 12 listed this path as untested)
$x = Invoke-Tool $bs @("analyze", $fxSample)
$r18ok = ($x.Code -eq 0) -and ($x.Out -match '"targetFramework"\s*:\s*"\.NETFramework,Version=v4')
if ($r18ok) { try { $null = $x.Out | ConvertFrom-Json } catch { $r18ok = $false } }
Check "R" "R18 analyze without an output file: exit 0, stdout is JSON with the .NET Framework target" $r18ok "exit $($x.Code)"

# ---------- Group E: .NET 8 route end to end ----------

$eRoot = Join-Path $work "E"
New-Item -ItemType Directory -Force -Path $eRoot | Out-Null
$e1Out = Join-Path $eRoot "out"
$hashBefore = Get-Sha $dll8
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $e1Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll, "--keep-work")
$hashAfter = Get-Sha $dll8
Check "E" "E1 .NET 8 route with --keep-work: exit 0" ($x.Code -eq 0) "exit $($x.Code)"

$protDll = Join-Path $e1Out "protected\Sample.dll"
Check "E" "E2 out\protected\Sample.dll exists" (Test-Path -LiteralPath $protDll)

$ErrorActionPreference = "Continue"
$protRun = (& dotnet $protDll 2>&1 | Out-String)
$ErrorActionPreference = "Stop"
Check "E" "E3 protected program prints the same output as the plain build" ($protRun.Trim() -ceq $plainRun.Trim())

$mpPath = Join-Path $e1Out "work\manifest-protected.json"
$mpOk = $false
if (Test-Path -LiteralPath $mpPath) {
    $mp = Read-Json $mpPath
    $typesP = @()
    foreach ($a in @($mp.assemblies)) { foreach ($m in @($a.modules)) { $typesP += @($m.types) } }
    $probeKept    = @($typesP | Where-Object { $_.namespace -eq 'Avalonia.Controls' -and $_.name -eq 'SkipProbeFoo' }).Count -eq 1
    $probeRenamed = @($typesP | Where-Object { $_.namespace -eq 'AvaloniaApp47' -and $_.name -eq 'RenameProbeBar' }).Count -eq 0
    $mpOk = $probeKept -and $probeRenamed
}
Check "E" "E4 protected manifest: Avalonia.Controls.SkipProbeFoo keeps its name; AvaloniaApp47.RenameProbeBar is renamed" $mpOk

Check "E" "E5 input DLL unchanged (SHA256 before and after)" ($hashBefore -eq $hashAfter)

$rep = Join-Path $e1Out "bs-report.json"
$repOk = $false
if (Test-Path -LiteralPath $rep) {
    $rj2 = Read-Json $rep
    $ids = @($rj2.checks | ForEach-Object { $_.id })
    $noFail = @($rj2.checks | Where-Object { $_.status -eq 'FAIL' }).Count -eq 0
    $allIds = @($ids | Where-Object { $_ -in @('n1', 'n2', 'n3', 'n4', 'n5', 'n6') }).Count -eq 6
    $repOk = ($rj2.route -eq 'net8') -and ($rj2.exitCode -eq 0) -and $noFail -and $allIds
}
Check "E" "E6 bs-report.json: route net8, exitCode 0, checks n1-n6 present, none FAIL" $repOk

$cfgPath = Join-Path $e1Out "work\obf.xml"
$cfgOk = $false
if (Test-Path -LiteralPath $cfgPath) {
    $cx = New-Object System.Xml.XmlDocument
    $cx.Load($cfgPath)
    $sk = @($cx.SelectNodes("//SkipNamespace"))
    $cfgOk = ($sk.Count -eq 1) -and ($sk[0].GetAttribute("rx") -ceq $skipRegex)
}
Check "E" "E7 work\obf.xml has one SkipNamespace rx rule (module 2A rule)" $cfgOk

Check "E" "E8 work\ kept by --keep-work (E1), including work\in and Obfuscar's raw output (N4, decision 2)"((Test-Path -LiteralPath (Join-Path $e1Out "work\in")) -and (Test-Path -LiteralPath (Join-Path $e1Out "work\protected")))

$runtimeOk = (Test-Path -LiteralPath (Join-Path $e1Out "protected\Sample.runtimeconfig.json")) -and (Test-Path -LiteralPath (Join-Path $e1Out "protected\Sample.deps.json"))
Check "E" "E9 out\protected has Sample.runtimeconfig.json and Sample.deps.json (needed to run with dotnet)" $runtimeOk

$e10Out = Join-Path $eRoot "out_fail"
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $e10Out, "--bin-dir", $dist, "--obfuscar", $stubObf)
$rep10Ok = $false
$rep10 = Join-Path $e10Out "bs-report.json"
if (Test-Path -LiteralPath $rep10) { $rep10Ok = ((Read-Json $rep10).exitCode -eq 75) }
Check "E" "E10 Obfuscar cannot run: exit 75, bs-report.json says 75" (($x.Code -eq 75) -and $rep10Ok) "exit $($x.Code)"

# E11 (decision 2): without --keep-work, out\work is removed after a successful run; out\protected stays.
$e11Out = Join-Path $eRoot "out_default"
$x = Invoke-Tool $bs @("protect", $dll8, "--out", $e11Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll)
Check "E" "E11 default run (no --keep-work): exit 0, out\work removed, out\protected kept (decision 2)" (($x.Code -eq 0) -and (-not (Test-Path -LiteralPath (Join-Path $e11Out "work"))) -and (Test-Path -LiteralPath (Join-Path $e11Out "protected\Sample.dll"))) "exit $($x.Code)"

# E12 (decision 2): a failed run keeps out\work, so obfuscar.log can be read (E10 is the failed run).
Check "E" "E12 failed run keeps out\work\obfuscar.log (decision 2)" (Test-Path -LiteralPath (Join-Path $e10Out "work\obfuscar.log")) ""

# E13 (decision 3): the original .pdb is not copied to out\protected. The build puts Sample.pdb next to Sample.dll.
$pdbE1 = @(Get-ChildItem -LiteralPath (Join-Path $e1Out "protected") -Recurse -File -Filter *.pdb -ErrorAction SilentlyContinue)
$e13Pre = (Test-Path -LiteralPath (Join-Path $sample8Out "Sample.pdb")) -and (Test-Path -LiteralPath (Join-Path $e1Out "protected\Sample.dll"))
Check "E" "E13 out\protected has Sample.dll and no .pdb file (decision 3; needs Sample.pdb in the build)" ($e13Pre -and ($pdbE1.Count -eq 0)) ("found " + $pdbE1.Count + " .pdb")

# ---------- Group F: .NET Framework route, pass-through only ----------

$fo = Join-Path $rRoot "f1_out"
$x = Invoke-Tool $bs @("protect", $fxSample, "--out", $fo, "--bin-dir", $dist, "--confuser", $fakeConf)
Check "F" "F1 .NET Framework route, ConfuserEx2 without Confuser.Core.dll: exit 2 from 1C, output not created" (($x.Code -eq 2) -and (-not (Test-Path -LiteralPath $fo))) "exit $($x.Code)"

$fRoot = Join-Path $work "F"
New-Item -ItemType Directory -Force -Path $fRoot | Out-Null

if (Test-Path -LiteralPath $ConfuserCli) {
    # F2: full .NET Framework run with the real ConfuserEx2 1.6.0.
    $f2Out = Join-Path $fRoot "f2_out"
    $sha2Before = Get-Sha $fxApp
    $x = Invoke-Tool $bs @("protect", $fxApp, "--out", $f2Out, "--bin-dir", $dist, "--confuser", $ConfuserCli)
    $sha2After = Get-Sha $fxApp
    Check "F" "F2 .NET Framework route, full run: exit 0" ($x.Code -eq 0) "exit $($x.Code)"

    $f2Prot = Join-Path $f2Out "protected\Fx47App.exe"
    $plainFx = (& $fxApp 2>&1 | Out-String)
    $protFx = ""
    if (Test-Path -LiteralPath $f2Prot) { $protFx = (& $f2Prot 2>&1 | Out-String) }
    Check "F" "F2 protected program prints the same output as the plain build" ((Test-Path -LiteralPath $f2Prot) -and ($protFx.Trim() -ceq $plainFx.Trim()))

    $f2Rep = Join-Path $f2Out "bs-report.json"
    $f2RepOk = $false
    if (Test-Path -LiteralPath $f2Rep) {
        $r2j = Read-Json $f2Rep
        $f2RepOk = ($r2j.route -eq 'netfx') -and ($r2j.exitCode -eq 0)
    }
    Check "F" "F2 bs-report.json: route netfx, exitCode 0" $f2RepOk
    Check "F" "F2 out\work removed after success (decision 2)" (($x.Code -eq 0) -and (-not (Test-Path -LiteralPath (Join-Path $f2Out "work")))) ""
    Check "F" "F2 input EXE unchanged (SHA256 before and after)" ($sha2Before -eq $sha2After)

    # F3: the helper reference is missing from the input folder, so ConfuserEx2 fails.
    # 1A and 1B succeed; 1C returns 70 because its ConfuserEx2 step failed; 2B must map that to 75.
    $f3In = Join-Path $fRoot "f3_in"
    New-Item -ItemType Directory -Force -Path $f3In | Out-Null
    Copy-Item -LiteralPath $refExe -Destination $f3In
    $f3Out = Join-Path $fRoot "f3_out"
    $x = Invoke-Tool $bs @("protect", (Join-Path $f3In "RefApp.exe"), "--out", $f3Out, "--bin-dir", $dist, "--confuser", $ConfuserCli)

    $c1cRep = Join-Path $f3Out "report.json"
    $c1cOk = $false
    if (Test-Path -LiteralPath $c1cRep) {
        $c1 = Read-Json $c1cRep
        $c1cOk = ($c1.steps.module_1a.exit -eq 0) -and ($c1.steps.module_1b.exit -eq 0) -and ($c1.steps.confuser.exit -ne 0)
    }
    Check "F" "F3 precondition: 1C report shows 1A and 1B ok and the ConfuserEx2 step failed" $c1cOk
    Check "F" "F3 .NET Framework route, ConfuserEx2 step fails: exit 75" ($x.Code -eq 75) "exit $($x.Code)"

    $f3Rep = Join-Path $f3Out "bs-report.json"
    $f3RepOk = $false
    if (Test-Path -LiteralPath $f3Rep) { $f3RepOk = ((Read-Json $f3Rep).exitCode -eq 75) }
    Check "F" "F3 bs-report.json says 75" $f3RepOk
    Check "F" "F3 failed run keeps out\work (decision 2)" (Test-Path -LiteralPath (Join-Path $f3Out "work")) ""
} else {
    NotRun "F" "F2 .NET Framework route, full run: exit 0 and protected output" ("ConfuserEx2 not found at " + $ConfuserCli)
    NotRun "F" "F3 .NET Framework route: ConfuserEx2 failure maps to 75" ("ConfuserEx2 not found at " + $ConfuserCli)
}

# ---------- Group T: timeouts and process-tree kill (spec 17.2; N-T1 to N-T3) ----------
# Fakes, built here in $fx:
#   hang.exe   (.NET Framework) stands in for a stuck tool. It starts a grandchild (ping, which runs for 10 minutes)
#              and waits forever. It writes three lines to BS_FAKE_PIDFILE: its PID, its start time (FileTime, UTC)
#              and the grandchild's PID.
#   proxy.exe  stands in for module_1a.exe. The routing call runs the real 1A (module_1a_real.exe, same folder).
#              The second call, the .NET 8 route's 1A step, has "manifest" in its arguments and hangs like hang.exe.
#              Group TD sets BS_PROXY_MARKER to another text (default "manifest"). The same proxy also stands in for
#              module_2a.exe; it runs module_2a_real.exe then.
#              BS_PROXY_MODE=exit-1 makes a marker call exit at once with -1 (a review 1A that cannot start: T11, TD7).
#   GlobalTools.dll (.NET 8) stands in for Obfuscar. bs runs it as "dotnet GlobalTools.dll <obf.xml>"; it hangs.
# BS_TOOL_TIMEOUT_MS is 3000 ms for this group only (N-T1). Unset, bs keeps its 10-minute timeout.
# Every bs run here has a watchdog ($tWatchdogMs): if bs.exe is still alive after that, the benchmark kills its
# tree and the check fails. Without the feature the timeout is ignored, so the watchdog is what ends a red run.
$hangCs = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

public static class Program
{
    public static int Main(string[] args)
    {
        long started = DateTime.UtcNow.ToFileTimeUtc();
        ProcessStartInfo psi = new ProcessStartInfo("ping", "-n 600 127.0.0.1");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        Process child = Process.Start(psi);
        string file = Environment.GetEnvironmentVariable("BS_FAKE_PIDFILE");
        if (!string.IsNullOrEmpty(file))
        {
            File.WriteAllText(file, Process.GetCurrentProcess().Id + "\r\n" + started + "\r\n" + child.Id + "\r\n");
        }
        Thread.Sleep(Timeout.Infinite);
        return 0;
    }
}
'@
$proxyCs = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

public static class Program
{
    public static int Main(string[] args)
    {
        string marker = Environment.GetEnvironmentVariable("BS_PROXY_MARKER");
        if (string.IsNullOrEmpty(marker)) marker = "manifest";
        string joined = string.Join(" ", args);
        if (joined.IndexOf(marker, StringComparison.OrdinalIgnoreCase) < 0)
        {
            string self = Path.GetFileNameWithoutExtension(System.Reflection.Assembly.GetEntryAssembly().Location);
            string line = "";
            foreach (string a in args) { line += "\"" + a + "\" "; }
            ProcessStartInfo real = new ProcessStartInfo(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, self + "_real.exe"), line.Trim());
            real.UseShellExecute = false;
            using (Process p = Process.Start(real))
            {
                p.WaitForExit();
                return p.ExitCode;
            }
        }
        if (string.Equals(Environment.GetEnvironmentVariable("BS_PROXY_MODE"), "exit-1")) return -1;
        long started = DateTime.UtcNow.ToFileTimeUtc();
        ProcessStartInfo psi = new ProcessStartInfo("ping", "-n 600 127.0.0.1");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        Process child = Process.Start(psi);
        string file = Environment.GetEnvironmentVariable("BS_FAKE_PIDFILE");
        if (!string.IsNullOrEmpty(file))
        {
            File.WriteAllText(file, Process.GetCurrentProcess().Id + "\r\n" + started + "\r\n" + child.Id + "\r\n");
        }
        Thread.Sleep(Timeout.Infinite);
        return 0;
    }
}
'@
$fakeObfProj = @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0</TargetFramework>
    <AssemblyName>GlobalTools</AssemblyName>
    <ImplicitUsings>disable</ImplicitUsings>
    <Nullable>disable</Nullable>
  </PropertyGroup>
</Project>
'@
$fxHang = Join-Path $fx "hang"
New-Item -ItemType Directory -Force -Path $fxHang | Out-Null
$hangSrc = Join-Path $fxHang "hang.cs"
$proxySrc = Join-Path $fxHang "proxy.cs"
[IO.File]::WriteAllText($hangSrc, $hangCs, $utf8NoBom)
[IO.File]::WriteAllText($proxySrc, $proxyCs, $utf8NoBom)
$hangExe = Join-Path $fxHang "hang.exe"
$proxyExe = Join-Path $fxHang "proxy.exe"
$ErrorActionPreference = "Continue"
$hangBuild = (& $csc /nologo /target:exe ("/out:" + $hangExe) $hangSrc 2>&1 | Out-String)
$hangCode = $LASTEXITCODE
$proxyBuild = (& $csc /nologo /target:exe ("/out:" + $proxyExe) $proxySrc 2>&1 | Out-String)
$proxyCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($hangCode -ne 0 -or $proxyCode -ne 0 -or -not (Test-Path -LiteralPath $proxyExe)) {
    Write-Host "[csc failed] $hangBuild $proxyBuild" -ForegroundColor Red
    exit 2
}
$tkCs = @'
using System;
using System.IO;
using System.Diagnostics;
using System.Threading;

public static class Program
{
    // Stands in for taskkill. It logs its PID and its arguments. By default it then never exits (T8).
    // With BS_FAKE_TASKKILL_MODE=fail it exits at once with 1 (T9).
    public static int Main(string[] args)
    {
        string log = Environment.GetEnvironmentVariable("BS_FAKE_TASKKILL_LOG");
        if (!string.IsNullOrEmpty(log))
        {
            File.WriteAllText(log, Process.GetCurrentProcess().Id + "\r\n" + string.Join(" ", args) + "\r\n");
        }
        if (string.Equals(Environment.GetEnvironmentVariable("BS_FAKE_TASKKILL_MODE"), "fail")) return 1;
        Thread.Sleep(Timeout.Infinite);
        return 0;
    }
}
'@
$tkDir = Join-Path $fx "taskkill"
New-Item -ItemType Directory -Force -Path $tkDir | Out-Null
$tkSrc = Join-Path $tkDir "taskkill.cs"
$tkExe = Join-Path $tkDir "taskkill.exe"
[IO.File]::WriteAllText($tkSrc, $tkCs, $utf8NoBom)
$ErrorActionPreference = "Continue"
$tkBuild = (& $csc /nologo /target:exe ("/out:" + $tkExe) $tkSrc 2>&1 | Out-String)
$tkCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($tkCode -ne 0 -or -not (Test-Path -LiteralPath $tkExe)) {
    Write-Host "[csc failed] $tkBuild" -ForegroundColor Red
    exit 2
}
$fxObf = Join-Path $fx "fakeobf"
New-Item -ItemType Directory -Force -Path $fxObf | Out-Null
[IO.File]::WriteAllText((Join-Path $fxObf "FakeObf.csproj"), $fakeObfProj, $utf8NoBom)
[IO.File]::WriteAllText((Join-Path $fxObf "Program.cs"), $hangCs, $utf8NoBom)
$fakeObfOut = Join-Path $fx "fakeobf_out"
$ErrorActionPreference = "Continue"
$obfBuild = (& dotnet build (Join-Path $fxObf "FakeObf.csproj") -c Release -o $fakeObfOut --nologo 2>&1 | Out-String)
$obfBuildCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$fakeObfDll = Join-Path $fakeObfOut "GlobalTools.dll"
if ($obfBuildCode -ne 0 -or -not (Test-Path -LiteralPath $fakeObfDll)) {
    Write-Host "[fixture build failed] fake Obfuscar" -ForegroundColor Red
    $obfBuild
    exit 2
}

# Sab stand-in (N-T6; used by T11, TD7 and group X). It runs the real tool, $name_real.exe in the same folder, with the
# same arguments. When the arguments contain BS_PROXY_MARKER, it renames BS_PROXY_SABOTAGE (default: itself) to <file>.gone
# after the real run, so the next start of that file fails: a real start failure. A call that also contains BS_PROXY_UNLESS
# does not rename (TD7 uses it to skip the step-6 call). With BS_PROXY_MODE=exit-1 a marker call
# returns -1 at once instead (a real exit code -1, which is not a start failure). BS_PROXY_MODE=exit-minint and
# exit-minint1 return int.MinValue and int.MinValue + 1 at once (real exit codes that equal the old sentinel values, N-SENT).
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
        string mode = Environment.GetEnvironmentVariable("BS_PROXY_MODE") ?? "";
        if (hit && mode == "exit-1") return -1;
        if (hit && mode == "exit-minint") return int.MinValue;        // 0x80000000, a real exit code (N-SENT)
        if (hit && mode == "exit-minint1") return int.MinValue + 1;   // 0x80000001, a real exit code (N-SENT)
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
        string unless = Environment.GetEnvironmentVariable("BS_PROXY_UNLESS") ?? "";
        bool skip = unless.Length > 0 && string.Join(" ", args).IndexOf(unless, StringComparison.OrdinalIgnoreCase) >= 0;
        if (hit && !skip)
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
$sabDir = Join-Path $fx "sab"
New-Item -ItemType Directory -Force -Path $sabDir | Out-Null
$sabSrc = Join-Path $sabDir "sab.cs"
$sabExe = Join-Path $sabDir "sab.exe"
[IO.File]::WriteAllText($sabSrc, $sabCs, $utf8NoBom)
$ErrorActionPreference = "Continue"
$sabBuild = (& $csc /nologo /target:exe ("/out:" + $sabExe) $sabSrc 2>&1 | Out-String)
$sabCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($sabCode -ne 0 -or -not (Test-Path -LiteralPath $sabExe)) {
    Write-Host "[csc failed] $sabBuild" -ForegroundColor Red
    exit 2
}
# Fresh tool folders for one case, each a copy of $dist. New-SabBin puts the stand-in in place of $name.exe;
# New-BadBin replaces $file with a text file, which cannot be started.
function New-SabBin([string]$tag, [string]$name) {
    $b = Join-Path $work ("sab_" + $tag)
    Copy-Item -LiteralPath $dist -Destination $b -Recurse
    Copy-Item -LiteralPath (Join-Path $b ($name + ".exe")) -Destination (Join-Path $b ($name + "_real.exe")) -Force
    Copy-Item -LiteralPath $sabExe -Destination (Join-Path $b ($name + ".exe")) -Force
    return $b
}
function New-BadBin([string]$tag, [string]$file) {
    $b = Join-Path $work ("bad_" + $tag)
    Copy-Item -LiteralPath $dist -Destination $b -Recurse
    Set-Content -LiteralPath (Join-Path $b $file) -Value "not a program" -Encoding ASCII
    return $b
}

# Copies of the flat tool folder, each with one child replaced.
$tRoot     = Join-Path $work "T"
New-Item -ItemType Directory -Force -Path $tRoot | Out-Null
$bin1a     = Join-Path $tRoot "bin_1a"        # module_1a.exe = hang.exe (the routing call hangs)
$bin1aStep = Join-Path $tRoot "bin_1a_step"   # module_1a.exe = proxy.exe; the real 1A is kept as module_1a_real.exe
$bin2a     = Join-Path $tRoot "bin_2a"        # module_2a.exe = hang.exe
Copy-Item -LiteralPath $dist -Destination $bin1a -Recurse
Copy-Item -LiteralPath $dist -Destination $bin1aStep -Recurse
Copy-Item -LiteralPath $dist -Destination $bin2a -Recurse
Copy-Item -LiteralPath $hangExe -Destination (Join-Path $bin1a "module_1a.exe") -Force
Copy-Item -LiteralPath (Join-Path $dist "module_1a.exe") -Destination (Join-Path $bin1aStep "module_1a_real.exe") -Force
Copy-Item -LiteralPath $proxyExe -Destination (Join-Path $bin1aStep "module_1a.exe") -Force
Copy-Item -LiteralPath $hangExe -Destination (Join-Path $bin2a "module_2a.exe") -Force
$bin2aStep = Join-Path $tRoot "bin_2a_step"   # module_2a.exe = proxy.exe; the real 2A is kept as module_2a_real.exe
Copy-Item -LiteralPath $dist -Destination $bin2aStep -Recurse
Copy-Item -LiteralPath (Join-Path $dist "module_2a.exe") -Destination (Join-Path $bin2aStep "module_2a_real.exe") -Force
Copy-Item -LiteralPath $proxyExe -Destination (Join-Path $bin2aStep "module_2a.exe") -Force

$tTimeoutMs  = 3000
$tLimitSec   = $tTimeoutMs / 1000 + 11     # timeout + 10 s (KillTree and DrainAsyncOutput, 5 s each) + 1 s start-up
$tWatchdogMs = 60000
$timeoutPat  = '(' + [regex]::Unescape('\u8d85\u65f6') + '|\\u8d85\\u65f6|timeout|timed out)'   # the Chinese word for timeout, as text or as a JSON escape
$tGrand      = New-Object System.Collections.ArrayList   # grandchild PIDs; any still alive at the end are stopped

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
# Used by T8 once bs.exe has exited. The grandchild (ping) that hang.exe started keeps bs's output pipes open, because
# bs could not kill it (its taskkill hung). Stop it by PID, but only while that PID is still a PING process.
function Stop-FakeGrandchild([string]$pidFile) {
    $f = Get-FakeInfo $pidFile
    if ($f -and (Test-PingAlive $f.Grand)) { Stop-Process -Id $f.Grand -Force -ErrorAction SilentlyContinue }
}
# Runs $exe under a watchdog. Code is -999 when the watchdog had to kill the process tree.
# $afterExit (optional) runs once bs.exe has exited, before its output is read. EndUtc is the time of the exit.
function Invoke-Bounded([string]$exe, [string[]]$argList, [int]$watchdogMs, [scriptblock]$afterExit = $null) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($argList | ForEach-Object { Quote-Arg $_ }) -join " ")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # bs.exe writes its Chinese text in the system OEM code page (936 = GBK on this machine), whatever the code page
    # of the calling console is (from the PowerShell tool it is 65001). Read it as 936, as test_module_2b_selfcontained.ps1 does.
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
    $exitUtc = [DateTime]::UtcNow
    if ($afterExit) { & $afterExit }
    [void]$outTask.Wait(10000)
    [void]$errTask.Wait(10000)
    $text = ""
    if ($outTask.IsCompleted) { $text += $outTask.Result }
    if ($errTask.IsCompleted) { $text += $errTask.Result }
    $code = -999
    if (-not $killed) { $code = $p.ExitCode }
    return [pscustomobject]@{ Code = $code; Out = $text; Killed = $killed; EndUtc = $exitUtc }
}
function Get-FakeInfo([string]$file) {
    # The hang fake's three lines (PID, start time, grandchild PID); $null if the fake never started.
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $lines = @(Get-Content -LiteralPath $file -Encoding ASCII)
    if ($lines.Count -lt 3) { return $null }
    return [pscustomobject]@{ Pid = [int]$lines[0]; Start = [DateTime]::FromFileTimeUtc([long]$lines[1]); Grand = [int]$lines[2] }
}
function Get-HangResult($r, [string]$pidFile) {
    # Seconds from the fake's start to bs.exe's exit (-1 if the fake never started), and what the fake wrote.
    $f = Get-FakeInfo $pidFile
    $since = -1.0
    if ($f) { $since = ($r.EndUtc - $f.Start).TotalSeconds; [void]$tGrand.Add($f.Grand) }
    return [pscustomobject]@{ Fake = $f; Since = $since }
}
function Test-PingAlive([int]$procId) {
    $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
    return [bool]($proc -and ($proc.ProcessName -eq "PING"))
}
function Wait-PingGone([int]$procId, [int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Test-PingAlive $procId) -and ($sw.ElapsedMilliseconds -lt $ms)) { Start-Sleep -Milliseconds 100 }
    return (-not (Test-PingAlive $procId))
}

function Stop-OurFakeTaskkill([string]$logFile, [string]$exePath) {
    # Stops the T8 fake taskkill by the PID in its log, only if that PID still runs exePath (never another program).
    if (-not (Test-Path -LiteralPath $logFile)) { return }
    $lines = @(Get-Content -LiteralPath $logFile -Encoding ASCII)
    if ($lines.Count -lt 1) { return }
    $proc = Get-Process -Id ([int]$lines[0]) -ErrorAction SilentlyContinue
    if ($proc -and ($proc.Path -eq $exePath)) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
$env:BS_TOOL_TIMEOUT_MS = [string]$tTimeoutMs
try {
    # T1: Obfuscar hangs. bs must end with 75 within the limit, and its log must say that the step timed out.
    $t1Pid = Join-Path $tRoot "t1.pid"
    $t1Out = Join-Path $tRoot "t1_out"
    $env:BS_FAKE_PIDFILE = $t1Pid
    $r1 = Invoke-Bounded $bs @("protect", $dll8, "--out", $t1Out, "--bin-dir", $dist, "--obfuscar", $fakeObfDll) $tWatchdogMs
    $h1 = Get-HangResult $r1 $t1Pid
    $t1Text = [string]$r1.Out
    foreach ($tf in @((Join-Path $t1Out "bs-report.json"), (Join-Path $t1Out "work\obfuscar.log"))) {
        if (Test-Path -LiteralPath $tf) { $t1Text += "`n" + (Get-Content -LiteralPath $tf -Raw -Encoding UTF8) }
    }
    $t1Ok = ($null -ne $h1.Fake) -and (-not $r1.Killed) -and ($r1.Code -eq 75) -and ($h1.Since -le $tLimitSec) -and ($t1Text -match $timeoutPat)
    Check "T" "T1 Obfuscar hangs: exit 75, within the time limit, log says timeout (N-T1, N-T2)" $t1Ok ("exit " + $r1.Code + ", " + [math]::Round($h1.Since, 1) + " s after the fake started, limit " + $tLimitSec + " s")

    # T2: the grandchild that the Obfuscar stand-in started must be gone once bs.exe has exited.
    $t2Ok = (-not $r1.Killed) -and ($null -ne $h1.Fake) -and (Wait-PingGone $h1.Fake.Grand 5000)
    Check "T" "T2 after T1: the grandchild (ping) is gone, so the whole process tree was stopped" $t2Ok ""

    # T3: module_1a hangs on the routing call, the first thing bs runs.
    $t3Pid = Join-Path $tRoot "t3.pid"
    $t3Out = Join-Path $tRoot "t3_out"
    $env:BS_FAKE_PIDFILE = $t3Pid
    $r3 = Invoke-Bounded $bs @("protect", $dll8, "--out", $t3Out, "--bin-dir", $bin1a, "--obfuscar", $fakeObfDll) $tWatchdogMs
    $h3 = Get-HangResult $r3 $t3Pid
    $t3Ok = ($null -ne $h3.Fake) -and (-not $r3.Killed) -and ($r3.Code -eq 75) -and ($h3.Since -le $tLimitSec) -and (Wait-PingGone $h3.Fake.Grand 5000)
    Check "T" "T3 module_1a hangs (routing call): exit 75, within the time limit, grandchild gone (N-T2)" $t3Ok ("exit " + $r3.Code + ", " + [math]::Round($h3.Since, 1) + " s after the fake started")

    # T3b: module_1a hangs on the .NET 8 route's 1A step. The proxy runs the real 1A for the routing call first.
    $t3bPid = Join-Path $tRoot "t3b.pid"
    $t3bOut = Join-Path $tRoot "t3b_out"
    $env:BS_FAKE_PIDFILE = $t3bPid
    $r3b = Invoke-Bounded $bs @("protect", $dll8, "--out", $t3bOut, "--bin-dir", $bin1aStep, "--obfuscar", $fakeObfDll) $tWatchdogMs
    $h3b = Get-HangResult $r3b $t3bPid
    $t3bOk = ($null -ne $h3b.Fake) -and (-not $r3b.Killed) -and ($r3b.Code -eq 75) -and ($h3b.Since -le $tLimitSec) -and (Wait-PingGone $h3b.Fake.Grand 5000)
    Check "T" "T3b module_1a hangs (.NET 8 step call): exit 75, within the time limit, grandchild gone (N-T2)" $t3bOk ("exit " + $r3b.Code + ", " + [math]::Round($h3b.Since, 1) + " s after the fake started")

    # T4: module_2a hangs (1A has already run for real).
    $t4Pid = Join-Path $tRoot "t4.pid"
    $t4Out = Join-Path $tRoot "t4_out"
    $env:BS_FAKE_PIDFILE = $t4Pid
    $r4 = Invoke-Bounded $bs @("protect", $dll8, "--out", $t4Out, "--bin-dir", $bin2a, "--obfuscar", $fakeObfDll) $tWatchdogMs
    $h4 = Get-HangResult $r4 $t4Pid
    $t4Ok = ($null -ne $h4.Fake) -and (-not $r4.Killed) -and ($r4.Code -eq 75) -and ($h4.Since -le $tLimitSec) -and (Wait-PingGone $h4.Fake.Grand 5000)
    Check "T" "T4 module_2a hangs: exit 75, within the time limit, grandchild gone (N-T2)" $t4Ok ("exit " + $r4.Code + ", " + [math]::Round($h4.Since, 1) + " s after the fake started")

    # T5: after the hangs nothing is published. out\work is kept for diagnosis (16.13) where the run reached the
    # work copy. T3 stops in the routing call, before any out folder or work copy exists, so T3 is checked for
    # "no protected DLL" only.
    $t5Ok = (-not $r1.Killed) -and (-not $r3.Killed) -and (-not $r3b.Killed) -and (-not $r4.Killed)
    foreach ($o in @($t1Out, $t3Out, $t3bOut, $t4Out)) {
        $t5Ok = $t5Ok -and (-not (Test-Path -LiteralPath (Join-Path $o "protected\Sample.dll")))
    }
    foreach ($o in @($t1Out, $t3bOut, $t4Out)) {
        $t5Ok = $t5Ok -and (Test-Path -LiteralPath (Join-Path $o "work"))
    }
    $t5Ok = $t5Ok -and (Test-Path -LiteralPath (Join-Path $t1Out "work\obf.xml"))
    Check "T" "T5 after the hangs: no protected DLL in any out folder; out\work kept where the run got that far (16.13); T1 kept obf.xml" $t5Ok ""

    # T6: regression. A missing --obfuscar file is still refused with 66 while the timeout variable is set.
    $t6Out = Join-Path $tRoot "t6_out"
    $x6 = Invoke-Tool $bs @("protect", $dll8, "--out", $t6Out, "--bin-dir", $dist, "--obfuscar", $missingObf)
    Check "T" "T6 --obfuscar file missing: exit 66, output not created (regression)" (($x6.Code -eq 66) -and (-not (Test-Path -LiteralPath $t6Out))) "exit $($x6.Code)"

    # T7: the single-file route's review (the 1A run on the protected program) hangs after the real Obfuscar and the
    # copy into out\protected. The proxy hangs only on "manifest-protected"; the earlier 1A calls pass through.
    # N-T4: the review did not finish, so out\protected is removed. out\work is kept, and the Obfuscar output stays in work\protected.
    $t7Pid = Join-Path $tRoot "t7.pid"
    $t7Out = Join-Path $tRoot "t7_out"
    $t7Rev = [regex]::Unescape('\u590d\u6838\u65f6')   # the review message of this step (same text as $tdRev, defined later)
    $env:BS_FAKE_PIDFILE = $t7Pid
    $env:BS_PROXY_MARKER = "manifest-protected"
    $r7 = Invoke-Bounded $bs @("protect", $dll8, "--out", $t7Out, "--bin-dir", $bin1aStep, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    $h7 = Get-HangResult $r7 $t7Pid
    $t7Ok = ($null -ne $h7.Fake) -and (-not $r7.Killed) -and ($r7.Code -eq 75) -and ($h7.Since -le $tLimitSec) -and ($r7.Out -match $t7Rev) -and (Wait-PingGone $h7.Fake.Grand 5000) -and (-not (Test-Path -LiteralPath (Join-Path $t7Out "protected"))) -and (Test-Path -LiteralPath (Join-Path $t7Out "work\protected\Sample.dll"))
    $t7State = $(if (Test-Path -LiteralPath (Join-Path $t7Out "protected")) { "present" } else { "removed" })
    Check "T" "T7 single-file review 1A hangs: exit 75, within the time limit, grandchild gone, out\protected removed, out\work kept (N-T4)" $t7Ok ("exit " + $r7.Code + ", " + [math]::Round($h7.Since, 1) + " s after the fake started; out\protected " + $t7State)

    # T8: taskkill itself hangs inside KillTree (N-KT). bin_kt is a copy of the flat folder, with the T7 proxy as
    # module_1a.exe and a fake taskkill.exe next to bs.exe; bs.exe runs from bin_kt, so the fake is found first.
    # The fake writes its PID and its arguments to a log and never exits. The review 1A hangs, as in T7.
    # Expected: bs does not wait for the fake's output; it ends with 75 within the time limit; the proxy (the direct
    # child of bs) is gone; out\protected is removed (N-T4). This test stops the fake itself, and only if its path matches.
    # The fake also keeps bs's output pipes open (it inherits them), so it is stopped right after bs.exe exits (afterExit),
    # before the output is read. Without that, the output reads wait 10 s each and come back empty (2026-12-23 run).
    $binKt = Join-Path $tRoot "bin_kt"
    Copy-Item -LiteralPath $dist -Destination $binKt -Recurse
    Copy-Item -LiteralPath (Join-Path $dist "module_1a.exe") -Destination (Join-Path $binKt "module_1a_real.exe") -Force
    Copy-Item -LiteralPath $proxyExe -Destination (Join-Path $binKt "module_1a.exe") -Force
    Copy-Item -LiteralPath $tkExe -Destination (Join-Path $binKt "taskkill.exe") -Force
    $t8Pid = Join-Path $tRoot "t8.pid"
    $t8Log = Join-Path $tRoot "t8_taskkill.txt"
    $t8Out = Join-Path $tRoot "t8_out"
    $env:BS_FAKE_PIDFILE = $t8Pid
    $env:BS_PROXY_MARKER = "manifest-protected"
    $env:BS_FAKE_TASKKILL_LOG = $t8Log
    $r8 = Invoke-Bounded (Join-Path $binKt "bs.exe") @("protect", $dll8, "--out", $t8Out, "--bin-dir", $binKt, "--obfuscar", $ObfuscarDll) $tWatchdogMs { Stop-FakeGrandchild $t8Pid; Stop-OurFakeTaskkill $t8Log (Join-Path $binKt "taskkill.exe") }
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_TASKKILL_LOG -ErrorAction SilentlyContinue
    $h8 = Get-HangResult $r8 $t8Pid
    $tkLines = @()
    if (Test-Path -LiteralPath $t8Log) { $tkLines = @(Get-Content -LiteralPath $t8Log -Encoding ASCII) }
    $tkCalled = ($null -ne $h8.Fake) -and ($tkLines.Count -ge 2) -and ($tkLines[1] -eq ("/T /F /PID " + $h8.Fake.Pid))
    $t8Ok = $tkCalled -and (-not $r8.Killed) -and ($r8.Code -eq 75) -and ($h8.Since -le $tLimitSec) -and ($r8.Out -match $t7Rev) -and (-not [bool](Get-Process -Id $h8.Fake.Pid -ErrorAction SilentlyContinue)) -and (-not (Test-Path -LiteralPath (Join-Path $t8Out "protected"))) -and (Test-Path -LiteralPath (Join-Path $t8Out "work\protected\Sample.dll"))
    Stop-OurFakeTaskkill $t8Log (Join-Path $binKt "taskkill.exe")
    Check "T" "T8 taskkill hangs in KillTree: exit 75 within the time limit, taskkill called on the proxy, proxy gone, out\protected removed (N-KT)" $t8Ok ("exit " + $r8.Code + ", watchdog killed: " + $r8.Killed + ", " + [math]::Round($h8.Since, 1) + " s after the fake started; taskkill called: " + $tkCalled + "; output " + $r8.Out.Length + " chars")

    # T9: taskkill fails at once (BS_FAKE_TASKKILL_MODE=fail: the fake logs its arguments and exits with 1). KillTree then
    # calls Kill() on the review 1A proxy, the direct child of bs. Kill() ends only that process, so the ping grandchild
    # keeps running and keeps bs's output pipes open (a known limit, spec 17.2). The INFO line records whether it was still
    # alive when bs.exe exited; then the test stops it, as in T8. The proxy never exits by itself, so the "proxy gone"
    # check depends on the Kill() fallback. Expected: exit 75 within the time limit, proxy gone, out\protected removed (N-T4).
    $t9Pid = Join-Path $tRoot "t9.pid"
    $t9Log = Join-Path $tRoot "t9_taskkill.txt"
    $t9Out = Join-Path $tRoot "t9_out"
    $env:BS_FAKE_PIDFILE = $t9Pid
    $env:BS_PROXY_MARKER = "manifest-protected"
    $env:BS_FAKE_TASKKILL_LOG = $t9Log
    $env:BS_FAKE_TASKKILL_MODE = "fail"
    $script:t9GrandAlive = $false
    $r9 = Invoke-Bounded (Join-Path $binKt "bs.exe") @("protect", $dll8, "--out", $t9Out, "--bin-dir", $binKt, "--obfuscar", $ObfuscarDll) $tWatchdogMs {
        $f9 = Get-FakeInfo $t9Pid
        if ($f9) { $script:t9GrandAlive = Test-PingAlive $f9.Grand }
        Stop-FakeGrandchild $t9Pid
    }
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_TASKKILL_LOG -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_TASKKILL_MODE -ErrorAction SilentlyContinue
    $h9 = Get-HangResult $r9 $t9Pid
    $tk9Lines = @()
    if (Test-Path -LiteralPath $t9Log) { $tk9Lines = @(Get-Content -LiteralPath $t9Log -Encoding ASCII) }
    $tk9Called = ($null -ne $h9.Fake) -and ($tk9Lines.Count -ge 2) -and ($tk9Lines[1] -eq ("/T /F /PID " + $h9.Fake.Pid))
    $t9Ok = $tk9Called -and (-not $r9.Killed) -and ($r9.Code -eq 75) -and ($h9.Since -le $tLimitSec) -and ($r9.Out -match $t7Rev) -and (-not [bool](Get-Process -Id $h9.Fake.Pid -ErrorAction SilentlyContinue)) -and (-not (Test-Path -LiteralPath (Join-Path $t9Out "protected"))) -and (Test-Path -LiteralPath (Join-Path $t9Out "work\protected\Sample.dll"))
    Check "T" "T9 taskkill fails at once: KillTree falls back to Kill() on the proxy; exit 75 within the time limit, proxy gone, out\protected removed (N-KT)" $t9Ok ("exit " + $r9.Code + ", watchdog killed: " + $r9.Killed + ", " + [math]::Round($h9.Since, 1) + " s after the fake started; taskkill called: " + $tk9Called + "; output " + $r9.Out.Length + " chars")
    Write-Output ("INFO  T  T9 ping grandchild still alive when bs.exe exited (Kill() ends only the direct child): " + $(if ($script:t9GrandAlive) { "yes" } else { "no" }))

    # T10: .NET Framework route, 1C hangs (N-T2 extended to 1C; decision 2026-12-23). The 1C proxy hangs on "--confuser",
    # which only the 1C call has. bin_1c is a fresh copy of dist (no fake taskkill next to bs.exe). --confuser points at an
    # existing file; bs only checks that it exists, and 1C hangs before ConfuserEx2 runs. Expected: exit 75 within the time
    # limit, timeout text, grandchild gone, no out\protected (the unfinished 1C output is not published).
    $bin1c = Join-Path $tRoot "bin_1c"
    Copy-Item -LiteralPath $dist -Destination $bin1c -Recurse
    Copy-Item -LiteralPath (Join-Path $dist "module_1c.exe") -Destination (Join-Path $bin1c "module_1c_real.exe") -Force
    Copy-Item -LiteralPath $proxyExe -Destination (Join-Path $bin1c "module_1c.exe") -Force
    $t10Pid = Join-Path $tRoot "t10.pid"
    $t10Out = Join-Path $tRoot "t10_out"
    $env:BS_FAKE_PIDFILE = $t10Pid
    $env:BS_PROXY_MARKER = "--confuser"
    $r10 = Invoke-Bounded $bs @("protect", $fxSample, "--out", $t10Out, "--bin-dir", $bin1c, "--confuser", $fxApp) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    $h10 = Get-HangResult $r10 $t10Pid
    $t10Ok = ($null -ne $h10.Fake) -and (-not $r10.Killed) -and ($r10.Code -eq 75) -and ($h10.Since -le $tLimitSec) -and ($r10.Out -match $timeoutPat) -and (Wait-PingGone $h10.Fake.Grand 5000) -and (-not (Test-Path -LiteralPath (Join-Path $t10Out "protected")))
    Check "T" "T10 .NET Framework route, 1C hangs: exit 75, within the time limit, timeout text, grandchild gone, no out\protected (N-T2 for 1C)" $t10Ok ("exit " + $r10.Code + ", watchdog killed: " + $r10.Killed + ", " + [math]::Round($h10.Since, 1) + " s after the fake started")

    # T11: single-file .NET 8 route, the review 1A cannot start (N-T5, N-T6). The 1A stand-in renames itself after the
    # step-1A call (its arguments contain "manifest.json"), so the review call cannot start: a real start failure (75).
    # Expected: exit 75, review text, out\protected removed, out\work\protected\Sample.dll kept (N-T4 rule).
    $binT11 = New-SabBin "t11" "module_1a"
    $t11Out = Join-Path $tRoot "t11_out"
    $env:BS_PROXY_MARKER = "manifest.json"
    $r11 = Invoke-Bounded $bs @("protect", $dll8, "--out", $t11Out, "--bin-dir", $binT11, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    $t11Ok = (-not $r11.Killed) -and ($r11.Code -eq 75) -and ($r11.Out -match $t7Rev) -and (-not (Test-Path -LiteralPath (Join-Path $t11Out "protected"))) -and (Test-Path -LiteralPath (Join-Path $t11Out "work\protected\Sample.dll"))
    $t11State = $(if (Test-Path -LiteralPath (Join-Path $t11Out "protected")) { "present" } else { "removed" })
    Check "T" "T11 single-file review 1A cannot start (the step-1A call renamed the stand-in): exit 75, review text, out\protected removed, out\work kept (N-T4 rule)" $t11Ok ("exit " + $r11.Code + ", watchdog killed: " + $r11.Killed + "; out\protected " + $t11State)

    # ---------- Group TD: timeouts in directory mode (spec 17.2; steps of 16.4) ----------
    # Each case hangs one external call of the directory route. The input is a folder holding the .NET 8 sample.
    $tdIn = Join-Path $tRoot "td_in"
    New-Item -ItemType Directory -Force -Path $tdIn | Out-Null
    Copy-Item -Path (Join-Path $sample8Out "Sample.*") -Destination $tdIn -Force
    # Chinese message fragments as \u escapes (this file has no BOM; keep the code ASCII-only):
    # $tdAt2A = "2A" + full-width parentheses around "work copy"; $tdAt1A = "work copy"; $tdRev = "review" (the step-10 message).
    $tdAt2A = [regex]::Unescape('2A\uff08\u5de5\u4f5c\u526f\u672c\uff09')
    $tdAt1A = [regex]::Unescape('\u5de5\u4f5c\u526f\u672c')
    $tdRev  = [regex]::Unescape('\u590d\u6838\u65f6')
    function Invoke-HangCase([string]$tag, [string]$binDir, [string]$obfDll, [string]$marker) {
        # bs runs on $tdIn; the fake writes its pid file to $tRoot\<tag>.pid. $marker goes to BS_PROXY_MARKER when set.
        $pidFile = Join-Path $tRoot ($tag + ".pid")
        $outD = Join-Path $tRoot ($tag + "_out")
        $env:BS_FAKE_PIDFILE = $pidFile
        if ($marker) { $env:BS_PROXY_MARKER = $marker } else { Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue }
        $r = Invoke-Bounded $bs @("protect", $tdIn, "--out", $outD, "--bin-dir", $binDir, "--obfuscar", $obfDll) $tWatchdogMs
        Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
        $h = Get-HangResult $r $pidFile
        return [pscustomobject]@{ R = $r; H = $h; Dir = $outD }
    }
    function Test-HangTimeout($c, [string]$pat) {
        return ($null -ne $c.H.Fake) -and (-not $c.R.Killed) -and ($c.R.Code -eq 75) -and ($c.H.Since -le $tLimitSec) -and ($c.R.Out -match $pat) -and (Wait-PingGone $c.H.Fake.Grand 5000)
    }
    function Get-HangText($c) { return ("exit " + $c.R.Code + ", " + [math]::Round($c.H.Since, 1) + " s after the fake started") }

    # TD1: the routing call (2A on the input folder) hangs. Nothing is created under --out (16.4 step 3).
    $c = Invoke-HangCase "td1" $bin2a $fakeObfDll ""
    $ok = (Test-HangTimeout $c $timeoutPat) -and (-not (Test-Path -LiteralPath $c.Dir))
    Check "TD" "TD1 routing 2A hangs: exit 75, within the time limit, timeout text, grandchild gone, --out not created" $ok (Get-HangText $c)

    # TD2: the routing 2A runs, and the 1A that it starts hangs. The tree kill has to reach that grandchild of bs.exe.
    $c = Invoke-HangCase "td2" $bin1a $fakeObfDll ""
    $ok = (Test-HangTimeout $c $timeoutPat) -and (-not (Test-Path -LiteralPath $c.Dir))
    Check "TD" "TD2 1A started by the routing 2A hangs: exit 75, within the time limit, grandchild gone, --out not created" $ok (Get-HangText $c)

    # TD3: step 6, 1A on the work copy hangs. The proxy passes the routing 1A calls through and hangs on "manifests-in".
    $c = Invoke-HangCase "td3" $bin1aStep $fakeObfDll "manifests-in"
    $ok = (Test-HangTimeout $c $timeoutPat) -and ($c.R.Out -match $tdAt1A) -and (Test-Path -LiteralPath (Join-Path $c.Dir "work")) -and (-not (Test-Path -LiteralPath (Join-Path $c.Dir "protected\Sample.dll")))
    Check "TD" "TD3 step 6, 1A on the work copy hangs: exit 75, timeout text names the work copy, out\work kept, no protected DLL" $ok (Get-HangText $c)

    # TD4: step 7, 2A on the work copy hangs. The proxy for module_2a passes the routing call through and hangs on "\work\".
    $c = Invoke-HangCase "td4" $bin2aStep $fakeObfDll '\work\'
    $ok = (Test-HangTimeout $c $timeoutPat) -and ($c.R.Out -match $tdAt2A) -and (Test-Path -LiteralPath (Join-Path $c.Dir "work")) -and (-not (Test-Path -LiteralPath (Join-Path $c.Dir "protected\Sample.dll")))
    Check "TD" "TD4 step 7, 2A on the work copy hangs: exit 75, timeout text names the work copy, out\work kept, no protected DLL" $ok (Get-HangText $c)

    # TD5: step 8, Obfuscar hangs (fake). out\work is kept and no protected DLL is written.
    $c = Invoke-HangCase "td5" $dist $fakeObfDll ""
    $ok = (Test-HangTimeout $c $timeoutPat) -and (Test-Path -LiteralPath (Join-Path $c.Dir "work")) -and (-not (Test-Path -LiteralPath (Join-Path $c.Dir "protected\Sample.dll")))
    Check "TD" "TD5 step 8, Obfuscar hangs: exit 75, within the time limit, timeout text, out\work kept, no protected DLL" $ok (Get-HangText $c)

    # TD6: step 10, the review 1A hangs after the real Obfuscar has run. The proxy hangs on "manifests-out".
    # out\protected was written at step 9. N-T4: the review did not finish, so out\protected is removed;
    # work\protected keeps the Obfuscar output.
    $c = Invoke-HangCase "td6" $bin1aStep $ObfuscarDll "manifests-out"
    $ok = (Test-HangTimeout $c $timeoutPat) -and ($c.R.Out -match $tdRev) -and (Test-Path -LiteralPath (Join-Path $c.Dir "work")) -and (-not (Test-Path -LiteralPath (Join-Path $c.Dir "protected"))) -and (Test-Path -LiteralPath (Join-Path $c.Dir "work\protected\Sample.dll"))
    $td6State = $(if (Test-Path -LiteralPath (Join-Path $c.Dir "protected")) { "present" } else { "removed" })
    Check "TD" "TD6 step 10, review 1A hangs (real Obfuscar): exit 75, timeout text names the review, out\protected removed, out\work kept (N-T4)" $ok ((Get-HangText $c) + "; out\protected " + $td6State)
    # TD7: step 10, the review 1A cannot start (N-T6). The 1A stand-in renames itself after the nested 1A call that 2A makes in
    # step 7 (marker: the work copy path; BS_PROXY_UNLESS skips the step-6 call, which has the same path), so the step-10 call
    # cannot start. Output expectations as TD6: out\protected removed, out\work kept (N-T4 rule).
    $binTd7 = New-SabBin "td7" "module_1a"
    $td7Out = Join-Path $tRoot "td7_out"
    $env:BS_PROXY_MARKER = "work\in\Sample.dll"
    $env:BS_PROXY_UNLESS = "manifests-in"
    $r7d = Invoke-Bounded $bs @("protect", $tdIn, "--out", $td7Out, "--bin-dir", $binTd7, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_UNLESS -ErrorAction SilentlyContinue
    $td7Ok = (-not $r7d.Killed) -and ($r7d.Code -eq 75) -and ($r7d.Out -match $tdRev) -and (Test-Path -LiteralPath (Join-Path $td7Out "work")) -and (-not (Test-Path -LiteralPath (Join-Path $td7Out "protected"))) -and (Test-Path -LiteralPath (Join-Path $td7Out "work\protected\Sample.dll"))
    $td7State = $(if (Test-Path -LiteralPath (Join-Path $td7Out "protected")) { "present" } else { "removed" })
    Check "TD" "TD7 step 10, review 1A cannot start (the step-7 nested 1A call renamed the stand-in): exit 75, review text, out\protected removed, out\work kept (N-T4 rule)" $td7Ok ("exit " + $r7d.Code + ", watchdog killed: " + $r7d.Killed + "; out\protected " + $td7State)

    # ---------- Group X: a tool that cannot start (N-T6, 2026-12-24) ----------
    # A child that cannot start maps to 75, as a timeout does. A non-zero exit keeps its old mapping.
    $xCant = [regex]::Unescape('\u65e0\u6cd5\u542f\u52a8')
    $xRoot = Join-Path $tRoot "X"
    $xDirIn = Join-Path $xRoot "dirIn"       # directory input; the 1A call of the listing has "dirIn\Sample.dll" in its arguments
    New-Item -ItemType Directory -Force -Path $xDirIn | Out-Null
    Copy-Item -Path (Join-Path $sample8Out "Sample.*") -Destination $xDirIn -Force

    # X1: routing 1A cannot start: exit 75, the text says so, --out is not created.
    $x1Out = Join-Path $xRoot "x1_out"
    $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x1Out, "--bin-dir", (New-BadBin "x1" "module_1a.exe"), "--obfuscar", $ObfuscarDll) $tWatchdogMs
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('1A.*' + $xCant)) -and (-not (Test-Path -LiteralPath $x1Out))
    Check "X" "X1 routing 1A cannot start: exit 75, start-failure text, --out not created (N-T6)" $ok ("exit " + $r.Code)

    # X2: step 1A cannot start: the routing 1A (arguments contain "route.json") runs and then renames itself.
    $x2Bin = New-SabBin "x2" "module_1a"
    $x2Out = Join-Path $xRoot "x2_out"
    $env:BS_PROXY_MARKER = "route.json"
    $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x2Out, "--bin-dir", $x2Bin, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('1A.*' + $xCant)) -and ($r.Out -match $tdAt1A) -and (-not (Test-Path -LiteralPath (Join-Path $x2Out "protected")))
    Check "X" "X2 step 1A cannot start (the routing 1A renamed the stand-in): exit 75, text names the work copy, no protected output (N-T6)" $ok ("exit " + $r.Code)

    # X3: single-file 2A cannot start: exit 75.
    $x3Out = Join-Path $xRoot "x3_out"
    $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x3Out, "--bin-dir", (New-BadBin "x3" "module_2a.exe"), "--obfuscar", $ObfuscarDll) $tWatchdogMs
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('2A.*' + $xCant)) -and (-not (Test-Path -LiteralPath (Join-Path $x3Out "protected")))
    Check "X" "X3 single-file 2A cannot start: exit 75, start-failure text, no protected output (N-T6)" $ok ("exit " + $r.Code)

    # X4: Obfuscar cannot start: "dotnet" is not on PATH for this run (the only way to make Process.Start fail here).
    $x4Out = Join-Path $xRoot "x4_out"
    $savedPath = $env:PATH
    $env:PATH = "C:\Windows\System32"
    try { $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x4Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll) $tWatchdogMs }
    finally { $env:PATH = $savedPath }
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('Obfuscar.*' + $xCant))
    Check "X" "X4 Obfuscar cannot start (dotnet not found): exit 75, text names Obfuscar (N-T6)" $ok ("exit " + $r.Code)

    # X5: .NET Framework route, 1C cannot start: exit 75, no protected output.
    $x5Out = Join-Path $xRoot "x5_out"
    $r = Invoke-Bounded $bs @("protect", $fxSample, "--out", $x5Out, "--bin-dir", (New-BadBin "x5" "module_1c.exe"), "--confuser", $fakeConf) $tWatchdogMs
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('1C.*' + $xCant)) -and (-not (Test-Path -LiteralPath (Join-Path $x5Out "protected")))
    Check "X" ".NET Framework route, 1C cannot start: exit 75, start-failure text (N-T6)" $ok ("exit " + $r.Code)

    # X6: single-file review, the 1A returns -1 (a real exit code: BS_PROXY_MODE=exit-1, not a start failure). The review
    # FAILs and the output stays: exit 3, as before N-T6.
    $x6Out = Join-Path $xRoot "x6_out"
    $env:BS_PROXY_MARKER = "manifest-protected"
    $env:BS_PROXY_MODE = "exit-1"
    $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x6Out, "--bin-dir", $bin1aStep, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 3) -and (Test-Path -LiteralPath (Join-Path $x6Out "protected\Sample.dll"))
    Check "X" "X6 single-file review: 1A exits -1 (a real exit code): exit 3 (review FAIL), protected output kept (N-T6)" $ok ("exit " + $r.Code)

    # X7: directory input, the listing 2A cannot start: exit 75, --out is not created.
    $x7Out = Join-Path $xRoot "x7_out"
    $r = Invoke-Bounded $bs @("protect", $xDirIn, "--out", $x7Out, "--bin-dir", (New-BadBin "x7" "module_2a.exe"), "--obfuscar", $ObfuscarDll) $tWatchdogMs
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('2A.*' + $xCant)) -and (-not (Test-Path -LiteralPath $x7Out))
    Check "X" "X7 directory input, listing 2A cannot start: exit 75, start-failure text, --out not created (N-T6)" $ok ("exit " + $r.Code)

    # X8: directory input, step 6 (1A on the work copy) cannot start: the listing's 1A call (path contains "dirIn\Sample.dll")
    # runs and then renames the 1A stand-in, so the step-6 start fails.
    $x8Bin = New-SabBin "x8" "module_1a"
    $x8Out = Join-Path $xRoot "x8_out"
    $env:BS_PROXY_MARKER = "dirIn\Sample.dll"
    $r = Invoke-Bounded $bs @("protect", $xDirIn, "--out", $x8Out, "--bin-dir", $x8Bin, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('1A.*' + $xCant)) -and ($r.Out -match $tdAt1A) -and (-not (Test-Path -LiteralPath (Join-Path $x8Out "protected")))
    Check "X" "X8 directory input, step 6 (1A on the work copy) cannot start: exit 75, start-failure text (N-T6)" $ok ("exit " + $r.Code)

    # X9: directory input, step 7 (2A on the work copy) cannot start: the listing's 1A call renames module_2a.exe.
    $x9Bin = New-SabBin "x9" "module_1a"
    $x9Out = Join-Path $xRoot "x9_out"
    $env:BS_PROXY_MARKER = "dirIn\Sample.dll"
    $env:BS_PROXY_SABOTAGE = "module_2a.exe"
    $r = Invoke-Bounded $bs @("protect", $xDirIn, "--out", $x9Out, "--bin-dir", $x9Bin, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_SABOTAGE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('2A.*' + $xCant)) -and ($r.Out -match $tdAt2A) -and (-not (Test-Path -LiteralPath (Join-Path $x9Out "protected")))
    Check "X" "X9 directory input, step 7 (2A on the work copy) cannot start: exit 75, start-failure text (N-T6)" $ok ("exit " + $r.Code)

    # X10: directory input, Obfuscar cannot start (dotnet not on PATH): exit 75, the text names Obfuscar.
    $x10Out = Join-Path $xRoot "x10_out"
    $savedPath = $env:PATH
    $env:PATH = "C:\Windows\System32"
    try { $r = Invoke-Bounded $bs @("protect", $xDirIn, "--out", $x10Out, "--bin-dir", $dist, "--obfuscar", $ObfuscarDll) $tWatchdogMs }
    finally { $env:PATH = $savedPath }
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('Obfuscar.*' + $xCant))
    Check "X" "X10 directory input, Obfuscar cannot start (dotnet not found): exit 75, text names Obfuscar (N-T6)" $ok ("exit " + $r.Code)

    # X11: directory input, the step-10 review 1A exits -1 (a real exit code): the review FAILs, exit 3, output kept.
    $x11Out = Join-Path $xRoot "x11_out"
    $env:BS_PROXY_MARKER = "manifests-out"
    $env:BS_PROXY_MODE = "exit-1"
    $r = Invoke-Bounded $bs @("protect", $xDirIn, "--out", $x11Out, "--bin-dir", $bin1aStep, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 3) -and (Test-Path -LiteralPath (Join-Path $x11Out "protected\Sample.dll"))
    Check "X" "X11 directory input, step-10 review 1A exits -1 (a real exit code): exit 3 (review FAIL), protected output kept (N-T6)" $ok ("exit " + $r.Code)

    # X12: analyze, 1A cannot start: exit 75 (analyze forwards 1A's exit code; a start failure is 75, as a timeout is).
    $x12Bin = New-BadBin "x12" "module_1a.exe"
    $r = Invoke-Bounded (Join-Path $x12Bin "bs.exe") @("analyze", $dll8, (Join-Path $xRoot "x12.json")) $tWatchdogMs
    $ok = (-not $r.Killed) -and ($r.Code -eq 75) -and ($r.Out -match ('1A.*' + $xCant))
    Check "X" "X12 analyze, 1A cannot start: exit 75, start-failure text (N-T6)" $ok ("exit " + $r.Code)

    # X13: single-file review, the 1A exits with int.MinValue + 1 (0x80000001, a real exit code). It FAILs like a real -1
    # (X6): exit 3, output kept. Before the sentinels moved out of the int range, this value was read as a timeout (exit 75).
    $x13Out = Join-Path $xRoot "x13_out"
    # The sab stand-in, not proxy.exe: proxy.exe only knows exit-1 and would hang on this mode (test fix, 2026-12-24).
    $x13Bin = New-SabBin "x13" "module_1a"
    $env:BS_PROXY_MARKER = "manifest-protected"
    $env:BS_PROXY_MODE = "exit-minint1"
    $r = Invoke-Bounded $bs @("protect", $dll8, "--out", $x13Out, "--bin-dir", $x13Bin, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 3) -and (Test-Path -LiteralPath (Join-Path $x13Out "protected\Sample.dll"))
    Check "X" "X13 single-file review: 1A exits int.MinValue+1 (0x80000001, a real exit code): exit 3, output kept (N-SENT)" $ok ("exit " + $r.Code)

    # X14: analyze, the 1A exits with int.MinValue (0x80000000, a real exit code). The analysis treats a negative exit code
    # as an internal failure, so the result is 70, as for a real -1. Before the fix this value was read as a start failure (75).
    $x14Bin = New-SabBin "x14" "module_1a"
    $env:BS_PROXY_MARKER = "Sample.dll"
    $env:BS_PROXY_MODE = "exit-minint"
    $r = Invoke-Bounded (Join-Path $x14Bin "bs.exe") @("analyze", $dll8, (Join-Path $xRoot "x14.json")) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 70)
    Check "X" "X14 analyze: 1A exits int.MinValue (0x80000000, a real exit code): exit 70, as for a real -1 (N-SENT)" $ok ("exit " + $r.Code)

    # X15: .NET Framework route, the 1C exits with int.MinValue + 1 (a real exit code). It is not a timeout, so the
    # mapping gives 70, as for a real -1. The marker "x15_out" appears only in the arguments of the 1C call.
    $x15Bin = New-SabBin "x15" "module_1c"
    $x15Out = Join-Path $xRoot "x15_out"
    $env:BS_PROXY_MARKER = "x15_out"
    $env:BS_PROXY_MODE = "exit-minint1"
    $r = Invoke-Bounded $bs @("protect", $fxSample, "--out", $x15Out, "--bin-dir", $x15Bin, "--confuser", $fakeConf) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 70) -and ($r.Out -match '1C')
    Check "X" "X15 .NET Framework route: 1C exits int.MinValue+1 (a real exit code): exit 70, as for a real -1 (N-SENT)" $ok ("exit " + $r.Code)

    # ---------- Group W: the other-DLL check of a single-file run (N-W1, 2026-12-24) ----------
    # W1: another .dll in the folder is checked only for a WARN (D3). Its 1A call hangs (marker "other_" is in the arguments
    # of that check only), so the check times out. The run itself still succeeds: exit 0, the WARN names the file.
    $wIn = Join-Path $xRoot "warnIn"
    New-Item -ItemType Directory -Force -Path $wIn | Out-Null
    Copy-Item -Path (Join-Path $sample8Out "Sample.*") -Destination $wIn -Force
    Set-Content -LiteralPath (Join-Path $wIn "Extra.dll") -Value "not a program" -Encoding ASCII
    $w1Out = Join-Path $xRoot "w1_out"
    $w1Pid = Join-Path $xRoot "w1.pid"
    $env:BS_FAKE_PIDFILE = $w1Pid
    $env:BS_PROXY_MARKER = "other_"
    $r = Invoke-Bounded $bs @("protect", (Join-Path $wIn "Sample.dll"), "--out", $w1Out, "--bin-dir", $bin1aStep, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_PIDFILE -ErrorAction SilentlyContinue
    $h = Get-HangResult $r $w1Pid
    $w1Warn = [regex]::Unescape('\u65e0\u6cd5\u68c0\u67e5') + '.*Extra\.dll'
    $ok = (-not $r.Killed) -and ($r.Code -eq 0) -and ($r.Out -match $w1Warn) -and (Test-Path -LiteralPath (Join-Path $w1Out "protected\Sample.dll")) -and ($null -ne $h.Fake) -and (Wait-PingGone $h.Fake.Grand 5000)
    Check "W" "W1 the other DLL's 1A check times out: exit 0, WARN names Extra.dll, protected output written, grandchild gone (N-W1)" $ok ("exit " + $r.Code + ", " + [math]::Round($h.Since, 1) + " s after the fake started")

    # W2: the same check, but the other DLL's 1A exits with int.MinValue + 1 (a real exit code). That is not a timeout or a
    # start failure, so no "cannot check" WARN is written for it. Before the fix this value was read as a timeout.
    $w2Out = Join-Path $xRoot "w2_out"
    $w2NoCheck = [regex]::Unescape('\u65e0\u6cd5\u68c0\u67e5')
    $w2Bin = New-SabBin "w2" "module_1a"   # the sab stand-in, not proxy.exe (see X13)
    $env:BS_PROXY_MARKER = "other_"
    $env:BS_PROXY_MODE = "exit-minint1"
    $r = Invoke-Bounded $bs @("protect", (Join-Path $wIn "Sample.dll"), "--out", $w2Out, "--bin-dir", $w2Bin, "--obfuscar", $ObfuscarDll) $tWatchdogMs
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    $ok = (-not $r.Killed) -and ($r.Code -eq 0) -and ($r.Out -notmatch $w2NoCheck) -and (Test-Path -LiteralPath (Join-Path $w2Out "protected\Sample.dll"))
    Check "W" "W2 the other DLL's 1A exits int.MinValue+1 (a real exit code): exit 0, no cannot-check WARN (N-SENT)" $ok ("exit " + $r.Code)
}
finally {
    Remove-Item Env:BS_TOOL_TIMEOUT_MS -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_PIDFILE -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MARKER -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_TASKKILL_LOG -ErrorAction SilentlyContinue
    Remove-Item Env:BS_FAKE_TASKKILL_MODE -ErrorAction SilentlyContinue
    Remove-Item Env:BS_PROXY_MODE -ErrorAction SilentlyContinue
    Stop-OurFakeTaskkill (Join-Path $tRoot "t8_taskkill.txt") (Join-Path $tRoot "bin_kt\taskkill.exe")
    foreach ($gp in $tGrand) { if (Test-PingAlive $gp) { Stop-Process -Id $gp -Force -ErrorAction SilentlyContinue } }
}

# ---------- summary ----------
Write-Output ""
Write-Output "---"
foreach ($g in @("R", "E", "F", "T", "TD", "X", "W")) {
    $items = @($results | Where-Object { $_.Group -eq $g })
    $p = @($items | Where-Object { $_.Pass }).Count
    Write-Output ("group {0}: {1} of {2} PASS" -f $g, $p, $items.Count)
}
$fails = @($results | Where-Object { -not $_.Pass }).Count
if ($fails -eq 0) {
    Write-Output "SUMMARY: PASS - all checks"
    exit 0
}
Write-Output "SUMMARY: FAIL - $fails check(s)"
exit 1
