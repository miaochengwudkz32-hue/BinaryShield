# Benchmark for Module 2A, directory input (spec section 14 of src\dotnet\module_2a\spec.md).
# Written before the feature code (STEP 2). Until the directory mode exists, groups D and E fail.
#
#   Group G0  sanity of the fixtures, checked with the real Module 1A (the other groups depend on them).
#   Group D   module_2a.exe with a directory: obf.xml content, skip reasons, exit codes, edge cases.
#   Group X   review fixes: --exclude runs before module_1a; a module_1a failure skips that DLL with a reason.
#   Group E   end to end: directory -> obf.xml -> Obfuscar -> protected program prints the same output.
#   Group R   regression: the existing test_module_2a.ps1 (manifest mode) still passes.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File test_module_2a_dir.ps1 [-ObfuscarDll <path>\GlobalTools.dll]
#   Default Obfuscar: dist\obfuscar\GlobalTools.dll (or the environment variable BS_OBFUSCAR_DLL).
#
# Tools used: dotnet SDK (fixtures), gcc (native fixture), csc.exe from .NET Framework 4.x (fixtures and stub),
#             dist\module_1a.exe + dist\dnlib.dll (real Module 1A), src\dotnet\module_2a\module_2a.exe (under test).
#
# Exit codes: 0 = all PASS | 1 = at least one FAIL | 2 = prerequisite missing or a fixture did not build
#             3 = src\dotnet\module_2a\module_2a.exe does not exist

param([string]$ObfuscarDll = $env:BS_OBFUSCAR_DLL)

$ErrorActionPreference = "Stop"
$here           = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo           = (Resolve-Path (Join-Path $here "..\..")).Path
$fxSrc          = Join-Path $here "module_2a_dir_fixture"
$dist           = Join-Path $repo "dist"
$module2a       = Join-Path $repo "src\dotnet\module_2a\module_2a.exe"
$module1a       = Join-Path $dist "module_1a.exe"
$dnlib          = Join-Path $dist "dnlib.dll"
$csc            = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$rxPattern      = '^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z'
$expectedOutput = (@("A-TAG-9001|42", "7", "fake-marker", "done") -join "`n")

# ---------- prerequisites ----------
if (-not $ObfuscarDll) { $ObfuscarDll = Join-Path $dist "obfuscar\GlobalTools.dll" }
$missing = @()
foreach ($p in @($ObfuscarDll, $module1a, $dnlib, $csc)) { if (-not (Test-Path -LiteralPath $p)) { $missing += $p } }
foreach ($t in @("dotnet", "gcc")) { if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { $missing += $t } }
if ($missing.Count -gt 0) { "[missing] " + ($missing -join ", "); exit 2 }
if (-not (Test-Path -LiteralPath $module2a)) {
    "[not built] src\dotnet\module_2a\module_2a.exe does not exist: nothing to test"
    exit 3
}

$work = Join-Path $env:TEMP ("bs_2a_dir_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
"work folder: $work"

$results = New-Object System.Collections.ArrayList
function Check([string]$group, [string]$name, [bool]$ok, [string]$detail = "") {
    [void]$results.Add([pscustomobject]@{ Group = $group; Name = $name; Pass = $ok })
    if ($ok) { $tag = "PASS" } else { $tag = "FAIL" }
    "{0}  {1}  {2}  {3}" -f $tag, $group, $name, $detail
}

function Invoke-Native([string]$exe, [string[]]$argList) {
    $ErrorActionPreference = "Continue"
    $out = (& $exe @argList 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = $out }
}

function Invoke-2A([string]$bin, [string[]]$argList) {
    return (Invoke-Native (Join-Path $bin "module_2a.exe") $argList)
}

function Invoke-App([string]$dll) {
    $ErrorActionPreference = "Continue"
    $out = (& dotnet $dll 2>$null | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    return [pscustomobject]@{ Code = $code; Out = ($out.Trim() -replace "`r`n", "`n") }
}

# ---------- build the fixtures ----------
$src = Join-Path $work "src"
Copy-Item -LiteralPath $fxSrc -Destination $src -Recurse

$appOut     = Join-Path $work "app_out"
$netstdOut  = Join-Path $work "netstd_out"
$netfxOut   = Join-Path $work "netfx_out"
$nativeOut  = Join-Path $work "native_out"
$stubOut    = Join-Path $work "stub_out"
foreach ($d in @($netfxOut, $nativeOut, $stubOut)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

$b1 = Invoke-Native "dotnet" @("build", (Join-Path $src "app\App.csproj"), "-c", "Release", "-o", $appOut, "--nologo")
$b2 = Invoke-Native "dotnet" @("build", (Join-Path $src "lib_netstd\NetStd.csproj"), "-c", "Release", "-o", $netstdOut, "--nologo")
$b3 = Invoke-Native $csc @("/nologo", "/target:library", ("/out:" + (Join-Path $netfxOut "NetFx.dll")), (Join-Path $src "lib_netfx\NetFx.cs"))
$b4 = Invoke-Native "gcc" @("-shared", "-o", (Join-Path $nativeOut "Native.dll"), (Join-Path $src "native\native.c"))
$b5 = Invoke-Native $csc @("/nologo", "/target:exe", ("/out:" + (Join-Path $stubOut "Stub1A.exe")), (Join-Path $src "stub1a\Stub1A.cs"))
foreach ($pair in @(@("App", $b1), @("NetStd", $b2), @("NetFx", $b3), @("Native", $b4), @("Stub1A", $b5))) {
    if ($pair[1].Code -ne 0) {
        "[fixture build failed] " + $pair[0] + " (exit " + $pair[1].Code + ")"
        $pair[1].Out
        exit 2
    }
}
$stubExe = Join-Path $stubOut "Stub1A.exe"

# ---------- directories and tool bins ----------
$dirs = Join-Path $work "dirs"
$std = Join-Path $dirs "std"
New-Item -ItemType Directory -Force -Path (Join-Path $std "sub") | Out-Null
foreach ($n in @("A.dll", "B.dll", "C.dll", "AvaloniaFake.dll")) { Copy-Item -LiteralPath (Join-Path $appOut $n) -Destination $std }
Copy-Item -LiteralPath (Join-Path $netfxOut "NetFx.dll") -Destination $std
Copy-Item -LiteralPath (Join-Path $netstdOut "NetStd.dll") -Destination $std
Copy-Item -LiteralPath (Join-Path $nativeOut "Native.dll") -Destination $std
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $std "sub\D.dll")

$mismatch = Join-Path $dirs "mismatch"
New-Item -ItemType Directory -Force -Path $mismatch | Out-Null
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $mismatch "Mismatch.dll")

$broken = Join-Path $dirs "broken"
New-Item -ItemType Directory -Force -Path $broken | Out-Null
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $broken "Broken.dll")

$nonet8 = Join-Path $dirs "nonet8"
New-Item -ItemType Directory -Force -Path $nonet8 | Out-Null
Copy-Item -LiteralPath (Join-Path $netfxOut "NetFx.dll") -Destination $nonet8
Copy-Item -LiteralPath (Join-Path $netstdOut "NetStd.dll") -Destination $nonet8
Copy-Item -LiteralPath (Join-Path $nativeOut "Native.dll") -Destination $nonet8

$empty = Join-Path $dirs "empty"
New-Item -ItemType Directory -Force -Path $empty | Out-Null

$bins = Join-Path $work "bins"
$binReal = Join-Path $bins "real"
$binStub = Join-Path $bins "stub"
$bin1aMissing = Join-Path $bins "no1a"
foreach ($bd in @($binReal, $binStub, $bin1aMissing)) {
    New-Item -ItemType Directory -Force -Path $bd | Out-Null
    Copy-Item -LiteralPath $module2a -Destination $bd
    Copy-Item -LiteralPath $dnlib -Destination $bd
}
Copy-Item -LiteralPath $module1a -Destination $binReal
Copy-Item -LiteralPath $stubExe -Destination (Join-Path $binStub "module_1a.exe")

# ---------- helpers ----------
function Test-Xml([string]$path) {
    try { $d = New-Object System.Xml.XmlDocument; $d.Load($path); return $true } catch { return $false }
}
function Get-Doc([string]$path) {
    $d = New-Object System.Xml.XmlDocument
    $d.Load($path)
    return $d
}
function Get-XmlDocSafe([string]$path) {
    if ((Test-Path -LiteralPath $path -PathType Leaf) -and (Test-Xml $path)) { return (Get-Doc $path) }
    return $null
}
function Get-VarValue($doc, [string]$name) {
    foreach ($v in @($doc.SelectNodes("//Var"))) {
        if ($v.GetAttribute("name") -ceq $name) { return $v.GetAttribute("value") }
    }
    return $null
}
function Get-ModuleNames($doc) {
    return @($doc.SelectNodes("//Module") | ForEach-Object { [IO.Path]::GetFileName($_.GetAttribute("file")) })
}
function Test-ModuleRules($doc) {
    $mods = @($doc.SelectNodes("//Module"))
    if ($mods.Count -eq 0) { return $false }
    foreach ($m in $mods) {
        $sk = @($m.SelectNodes("SkipNamespace"))
        if ($sk.Count -ne 1) { return $false }
        if ($sk[0].GetAttribute("rx") -cne $rxPattern) { return $false }
        if ($sk[0].HasAttribute("name")) { return $false }
    }
    return $true
}
function Get-Cfg([string]$name) {
    $dir = Join-Path (Join-Path $work "D") $name
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return (Join-Path $dir "obf.xml")
}
function Get-Manifest([string]$dll, [string]$outDir) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $o = Join-Path $outDir ((Split-Path -Leaf $dll) + ".json")
    $r = Invoke-Native $module1a @($dll, $o)
    if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $o)) { return $null }
    return (Get-Content -LiteralPath $o -Raw | ConvertFrom-Json)
}
function Invoke-Obfuscar([string]$cfg, [string]$logPath) {
    $ErrorActionPreference = "Continue"
    $out = (& dotnet $ObfuscarDll $cfg 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    [IO.File]::WriteAllText($logPath, $out, (New-Object Text.UTF8Encoding($false)))
    return $code
}

# Byte-level search used on the assemblies (ISO-8859-1 maps each byte to one char).
$latin1 = [Text.Encoding]::GetEncoding(28591)
function Test-Contains([string]$haystack, [string]$text, [bool]$utf16) {
    if ($utf16) { $pattern = $latin1.GetString([Text.Encoding]::Unicode.GetBytes($text)) }
    else        { $pattern = $latin1.GetString([Text.Encoding]::ASCII.GetBytes($text)) }
    return ($haystack.IndexOf($pattern, [StringComparison]::Ordinal) -ge 0)
}
function Get-Haystack([string]$path) {
    return $latin1.GetString([IO.File]::ReadAllBytes($path))
}
function Get-Sha([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

# =====================================================================
# Group G0: the fixtures, judged by the real Module 1A
# =====================================================================
$g0 = Join-Path $work "G0"
$fixtureOk = @("App.dll", "A.dll", "B.dll", "C.dll", "AvaloniaFake.dll") | Where-Object { -not (Test-Path -LiteralPath (Join-Path $appOut $_)) }
Check "G0" "G0a fixture build: App.dll and its libraries A, B, C, AvaloniaFake exist" (@($fixtureOk).Count -eq 0) "missing: $(@($fixtureOk) -join ', ')"

foreach ($n in @("A.dll", "B.dll", "C.dll", "AvaloniaFake.dll")) {
    $mf = Get-Manifest (Join-Path $appOut $n) $g0
    $okN = ($null -ne $mf) -and ($mf.input.isManaged -eq $true) -and ($mf.input.targetFramework -ceq ".NETCoreApp,Version=v8.0")
    Check "G0" "G0b real 1A: $n is managed .NET 8" $okN $(if ($null -ne $mf) { "tfm=" + $mf.input.targetFramework } else { "1A failed" })
}
$mfNetStd = Get-Manifest (Join-Path $netstdOut "NetStd.dll") $g0
Check "G0" "G0c real 1A: NetStd.dll is managed and not .NET 8" (($null -ne $mfNetStd) -and ($mfNetStd.input.isManaged -eq $true) -and ($mfNetStd.input.targetFramework -cnotmatch "v8")) $(if ($null -ne $mfNetStd) { "tfm=" + $mfNetStd.input.targetFramework } else { "1A failed" })
$mfNetFx = Get-Manifest (Join-Path $netfxOut "NetFx.dll") $g0
Check "G0" "G0d real 1A: NetFx.dll is managed and not .NET 8" (($null -ne $mfNetFx) -and ($mfNetFx.input.isManaged -eq $true) -and ($mfNetFx.input.targetFramework -cnotmatch "v8")) $(if ($null -ne $mfNetFx) { "tfm=" + $mfNetFx.input.targetFramework } else { "1A failed" })
$mfNative = Get-Manifest (Join-Path $nativeOut "Native.dll") $g0
Check "G0" "G0e real 1A: Native.dll is not managed" (($null -ne $mfNative) -and ($mfNative.input.isManaged -eq $false)) $(if ($null -ne $mfNative) { "isManaged=" + $mfNative.input.isManaged } else { "1A failed" })
$mfFake = Get-Manifest (Join-Path $appOut "AvaloniaFake.dll") $g0
$fakeTypes = @()
if ($null -ne $mfFake) { $fakeTypes = @($mfFake.assemblies[0].modules[0].types) }
$fakeNsTypes = @($fakeTypes | Where-Object { $_.namespace -ne "" })
$fakeGlobal = @($fakeTypes | Where-Object { $_.namespace -eq "" })
Check "G0" "G0f real 1A: every namespaced type of AvaloniaFake.dll is skip:true, and the global <Module> is not skipped" (($fakeNsTypes.Count -gt 0) -and (@($fakeNsTypes | Where-Object { $_.skip -ne $true }).Count -eq 0) -and ($fakeGlobal.Count -eq 1) -and ($fakeGlobal[0].skip -ne $true)) "types=$($fakeTypes.Count) namespaced=$($fakeNsTypes.Count) global=$($fakeGlobal.Count)"
$mfA = Get-Manifest (Join-Path $appOut "A.dll") $g0
$aTypes = @()
if ($null -ne $mfA) { $aTypes = @($mfA.assemblies[0].modules[0].types) }
Check "G0" "G0g real 1A: A.dll has types that are not skipped" (@($aTypes | Where-Object { $_.skip -ne $true }).Count -gt 0) "types=$($aTypes.Count)"
$g0stub = Join-Path $g0 "stub_mismatch.json"
$rStub = Invoke-Native (Join-Path $binStub "module_1a.exe") @((Join-Path $mismatch "Mismatch.dll"), $g0stub)
Check "G0" "G0h stub 1A writes a manifest for Mismatch.dll (test harness works)" (($rStub.Code -eq 0) -and (Test-Path -LiteralPath $g0stub)) "exit $($rStub.Code)"

# =====================================================================
# Group D: module_2a.exe with a directory
# =====================================================================
$expectStd = @("A.dll", "AvaloniaFake.dll", "B.dll", "C.dll")

# D1: default run on the mixed directory
$cfg1 = Get-Cfg "d1"
$r1 = Invoke-2A $binReal @($std, $cfg1)
$doc1 = Get-XmlDocSafe $cfg1
Check "D" "D1a directory input, default options: exit 0 and well-formed XML" (($r1.Code -eq 0) -and ($null -ne $doc1)) "exit $($r1.Code)"
if ($null -ne $doc1) {
    $n1 = Get-ModuleNames $doc1
    Check "D" "D1b modules are exactly A.dll, AvaloniaFake.dll, B.dll, C.dll (ordinal order)" (($n1 -join ",") -ceq ($expectStd -join ",")) ("got: " + ($n1 -join ","))
    Check "D" "D1c every Module has exactly one SkipNamespace rx = planned regex, no name attribute" (Test-ModuleRules $doc1)
    $inp = Get-VarValue $doc1 "InPath"
    $outp = Get-VarValue $doc1 "OutPath"
    $okPaths = ($inp -ieq $std) -and ($outp -ieq (Join-Path (Split-Path -Parent $cfg1) "protected"))
    Check "D" "D1d InPath = input directory; OutPath = <config dir>\protected (absolute)" $okPaths "InPath=$inp OutPath=$outp"
    $modFiles = @($doc1.SelectNodes("//Module") | ForEach-Object { $_.GetAttribute("file") })
    $badFiles = @($modFiles | Where-Object { (-not [IO.Path]::IsPathRooted($_)) -or (-not (Test-Path -LiteralPath $_ -PathType Leaf)) })
    Check "D" "D1e every Module file is an absolute path to an existing file" (($modFiles.Count -gt 0) -and ($badFiles.Count -eq 0))
    Check "D" "D1f KeepPublicApi and HidePrivateApi present and true" ((Get-VarValue $doc1 "KeepPublicApi") -eq "true" -and (Get-VarValue $doc1 "HidePrivateApi") -eq "true")
    Check "D" "D1g the sub-folder DLL sub\D.dll is not included" (-not ($n1 -contains "D.dll"))
    Check "D" "D1h stdout ends with 'included 4, skipped 3'" ($r1.Out -match 'included 4, skipped 3')
    $avMods = @($doc1.SelectNodes("//Module") | Where-Object { [IO.Path]::GetFileName($_.GetAttribute("file")) -ceq "AvaloniaFake.dll" })
    $okAv = ($avMods.Count -eq 1) -and ($avMods[0].SelectNodes("SkipNamespace").Count -eq 1) -and ($avMods[0].SelectNodes("SkipNamespace")[0].GetAttribute("rx") -ceq $rxPattern)
    Check "D" "D8 Avalonia-namespace module is included and carries the same rx" $okAv
} else {
    foreach ($n in @("D1b", "D1c", "D1d", "D1e", "D1f", "D1g", "D1h", "D8")) { Check "D" "$n skipped: D1a failed" $false }
}

# D2: skip reasons on stdout
Check "D" "D2a skipped native DLL is listed with the reason 'native'" ($r1.Out -match '(?im)Native\.dll.*native')
Check "D" "D2b .NET Framework and .NETStandard DLLs are listed as 'not .NET 8'" (($r1.Out -match '(?im)NetFx\.dll.*not \.NET 8') -and ($r1.Out -match '(?im)NetStd\.dll.*not \.NET 8'))
$missingIncluded = @($expectStd | Where-Object { $r1.Out -notmatch [regex]::Escape($_) })
Check "D" "D2c included DLLs are listed on stdout" ($missingIncluded.Count -eq 0) "missing: $($missingIncluded -join ', ')"
Check "D" "D2d the sub-folder is not mentioned (no recursion)" ($r1.Out -cnotmatch 'D\.dll')

# D3: --exclude (case-insensitive file name, wildcards)
$cfg3 = Get-Cfg "d3"
$r3 = Invoke-2A $binReal @($std, $cfg3, "--exclude", "b.DLL", "--exclude", "*fake*")
$doc3 = Get-XmlDocSafe $cfg3
$n3 = @()
if ($null -ne $doc3) { $n3 = Get-ModuleNames $doc3 }
Check "D" "D3a --exclude (case-insensitive name, wildcards): only A.dll and C.dll remain, exit 0" (($r3.Code -eq 0) -and (($n3 -join ",") -ceq "A.dll,C.dll")) "exit $($r3.Code) modules: $($n3 -join ',')"

# D4: uncovered skip namespace from one module (decision D, per module)
$cfg4 = Get-Cfg "d4"
$r4 = Invoke-2A $binStub @($mismatch, $cfg4)
Check "D" "D4a skip:true namespace not covered by the rx: exit 65" ($r4.Code -eq 65) "exit $($r4.Code)"
Check "D" "D4b no config written" (-not (Test-Path -LiteralPath $cfg4))

# D5: nothing to include
$cfg5a = Get-Cfg "d5a"
$r5a = Invoke-2A $binReal @($nonet8, $cfg5a)
Check "D" "D5a no .NET 8 DLL (only native, .NETStandard, .NET Framework): exit 65, no config" (($r5a.Code -eq 65) -and (-not (Test-Path -LiteralPath $cfg5a))) "exit $($r5a.Code)"
$cfg5b = Get-Cfg "d5b"
$r5b = Invoke-2A $binReal @($empty, $cfg5b)
Check "D" "D5b directory without any DLL: exit 65, no config" (($r5b.Code -eq 65) -and (-not (Test-Path -LiteralPath $cfg5b))) "exit $($r5b.Code)"

# D6: missing input, missing module_1a.exe
$cfg6a = Get-Cfg "d6a"
$r6a = Invoke-2A $binReal @((Join-Path $dirs "does-not-exist"), $cfg6a)
Check "D" "D6a input path missing: exit 66, no config" (($r6a.Code -eq 66) -and (-not (Test-Path -LiteralPath $cfg6a))) "exit $($r6a.Code)"
$cfg6b = Get-Cfg "d6b"
$r6b = Invoke-2A $bin1aMissing @($std, $cfg6b)
Check "D" "D6b module_1a.exe not next to module_2a.exe: exit 66, no config" (($r6b.Code -eq 66) -and (-not (Test-Path -LiteralPath $cfg6b))) "exit $($r6b.Code)"

# D7: module_1a exits non-zero on the only DLL: the DLL is skipped with the reason, nothing is included -> 65 (spec 14.4 step 2)
$cfg7 = Get-Cfg "d7"
$r7 = Invoke-2A $binStub @($broken, $cfg7)
Check "D" "D7 module_1a fails on the only DLL: listed as skipped with the reason, exit 75, no config written" (($r7.Code -eq 75) -and (-not (Test-Path -LiteralPath $cfg7)) -and ($r7.Out -match 'Broken\.dll: module_1a')) "exit $($r7.Code)"

# D9: config path equals an included DLL
$std9 = Join-Path $dirs "std9"
Copy-Item -LiteralPath $std -Destination $std9 -Recurse
$hashBefore9 = Get-Sha (Join-Path $std9 "A.dll")
$r9 = Invoke-2A $binReal @($std9, (Join-Path $std9 "A.dll"))
$hashAfter9 = Get-Sha (Join-Path $std9 "A.dll")
Check "D" "D9a config path equals an included DLL: exit 64" ($r9.Code -eq 64) "exit $($r9.Code)"
Check "D" "D9b that DLL is unchanged" ($hashBefore9 -ceq $hashAfter9)

# D10: same input twice gives byte-identical output (same config path both times)
$cfg10 = Get-Cfg "d10"
$r10a = Invoke-2A $binReal @($std, $cfg10)
$hash10a = ""
if (Test-Path -LiteralPath $cfg10) { $hash10a = Get-Sha $cfg10 }
$r10b = Invoke-2A $binReal @($std, $cfg10)
$hash10b = ""
if (Test-Path -LiteralPath $cfg10) { $hash10b = Get-Sha $cfg10 }
Check "D" "D10 same directory twice: exit 0 both times and byte-identical obf.xml" (($r10a.Code -eq 0) -and ($r10b.Code -eq 0) -and ($hash10a -ne "") -and ($hash10a -ceq $hash10b))

# D11: path with spaces, Chinese characters and '&'
$special = Join-Path $dirs ("in dir " + [char]0x4E2D + [char]0x6587 + " & x")
Copy-Item -LiteralPath $std -Destination $special -Recurse
$cfg11 = Get-Cfg "d11"
$r11 = Invoke-2A $binReal @($special, $cfg11)
$doc11 = Get-XmlDocSafe $cfg11
$ok11 = $false
if ($null -ne $doc11) { $ok11 = (($r11.Code -eq 0) -and ((Get-VarValue $doc11 "InPath") -ieq $special) -and ((Get-ModuleNames $doc11).Count -eq 4)) }
Check "D" "D11 path with spaces, Chinese characters and '&': exit 0, InPath restored exactly" $ok11 "exit $($r11.Code)"

# D12: --exclude matches nothing
$cfg12 = Get-Cfg "d12"
$r12 = Invoke-2A $binReal @($std, $cfg12, "--exclude", "nothing-*.dll")
$doc12 = Get-XmlDocSafe $cfg12
$ok12 = $false
if ($null -ne $doc12) { $ok12 = (($r12.Code -eq 0) -and ($r12.Out -match 'WARNING') -and ((Get-ModuleNames $doc12).Count -eq 4)) }
Check "D" "D12 --exclude matches nothing: WARNING, exit 0, all four included" $ok12 "exit $($r12.Code)"

# D13: usage errors
$r13a = Invoke-2A $binReal @()
Check "D" "D13a no arguments: exit 64" ($r13a.Code -eq 64) "exit $($r13a.Code)"
$cfg13 = Get-Cfg "d13"
$r13b = Invoke-2A $binReal @($std, $cfg13, "--exclude")
Check "D" "D13b --exclude without a pattern: exit 64, no config" (($r13b.Code -eq 64) -and (-not (Test-Path -LiteralPath $cfg13))) "exit $($r13b.Code)"

# D15: input directory inside <config dir>\protected
$d15 = Join-Path $work "D\d15"
$inProt = Join-Path $d15 "protected\in"
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $inProt) | Out-Null
Copy-Item -LiteralPath $std -Destination $inProt -Recurse
$cfg15 = Join-Path $d15 "obf.xml"
$r15 = Invoke-2A $binReal @($inProt, $cfg15)
Check "D" "D15 input directory inside <config dir>\protected: exit 64, no config" (($r15.Code -eq 64) -and (-not (Test-Path -LiteralPath $cfg15))) "exit $($r15.Code)"

# =====================================================================
# Group X: review fixes (2026-12-20)
#   X1  --exclude is applied before module_1a runs (an excluded DLL is never given to 1A)
#   X2  a non-zero module_1a exit skips that DLL with the reason; the batch continues; exit 75; obf.xml still written
#   X3  module_1a failed and nothing is included -> 75 (no config); X4  nothing included, no failure -> 65
#   X5  module_1a exits 0 but writes no manifest -> still 70 (a broken tool is not skipped)
# The stub (stub1a\Stub1A.cs) fails on Crash.dll, runs the real 1A on every other file, and logs each call.
# =====================================================================
$binMix = Join-Path $bins "mix"
New-Item -ItemType Directory -Force -Path $binMix | Out-Null
Copy-Item -LiteralPath $module2a -Destination $binMix
Copy-Item -LiteralPath $dnlib -Destination $binMix
Copy-Item -LiteralPath $stubExe -Destination (Join-Path $binMix "module_1a.exe")
Copy-Item -LiteralPath $module1a -Destination (Join-Path $binMix "module_1a_real.exe")

$xMix = Join-Path $dirs "xmix"
New-Item -ItemType Directory -Force -Path $xMix | Out-Null
foreach ($n in @("A.dll", "B.dll", "AvaloniaFake.dll")) { Copy-Item -LiteralPath (Join-Path $appOut $n) -Destination $xMix }
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $xMix "Crash.dll")

$xCrash = Join-Path $dirs "xcrash"
New-Item -ItemType Directory -Force -Path $xCrash | Out-Null
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $xCrash "Crash.dll")

$xNoMani = Join-Path $dirs "xnomani"
New-Item -ItemType Directory -Force -Path $xNoMani | Out-Null
Copy-Item -LiteralPath (Join-Path $appOut "C.dll") -Destination (Join-Path $xNoMani "NoManifest.dll")

$stubLog = Join-Path $work "stub_calls.log"
function Get-StubCalls {
    if (Test-Path -LiteralPath $stubLog) { return @(Get-Content -LiteralPath $stubLog) }
    return @()
}
function Start-StubLog {
    if (Test-Path -LiteralPath $stubLog) { Remove-Item -LiteralPath $stubLog -Force }
    $env:BS_STUB_LOG = $stubLog
}

# X1: --exclude before module_1a
$cfgX1 = Get-Cfg "x1"
Start-StubLog
$rX1 = Invoke-2A $binMix @($xMix, $cfgX1, "--exclude", "crash.dll")
$callsX1 = Get-StubCalls
$docX1 = Get-XmlDocSafe $cfgX1
$nX1 = @()
if ($null -ne $docX1) { $nX1 = Get-ModuleNames $docX1 }
Check "X" "X1a --exclude Crash.dll: exit 0, modules are A.dll, AvaloniaFake.dll, B.dll" (($rX1.Code -eq 0) -and (($nX1 -join ",") -ceq "A.dll,AvaloniaFake.dll,B.dll")) "exit $($rX1.Code) modules: $($nX1 -join ',')"
Check "X" "X1b module_1a was never run on the excluded Crash.dll" (-not ($callsX1 -contains "Crash.dll")) "calls: $($callsX1 -join ',')"
Check "X" "X1c module_1a ran once on each included DLL" ((@($callsX1).Count -eq 3) -and ($callsX1 -contains "A.dll") -and ($callsX1 -contains "AvaloniaFake.dll") -and ($callsX1 -contains "B.dll")) "calls: $($callsX1 -join ',')"
Check "X" "X1d stdout lists Crash.dll as 'excluded by --exclude', not as a module_1a failure" (($rX1.Out -match 'Crash\.dll: excluded by --exclude') -and ($rX1.Out -notmatch 'Crash\.dll: module_1a')) "exit $($rX1.Code)"

# X2: module_1a crashes (non-zero exit) on one DLL; the batch continues
$cfgX2 = Get-Cfg "x2"
Start-StubLog
$rX2 = Invoke-2A $binMix @($xMix, $cfgX2)
$callsX2 = Get-StubCalls
$docX2 = Get-XmlDocSafe $cfgX2
$nX2 = @()
if ($null -ne $docX2) { $nX2 = Get-ModuleNames $docX2 }
Check "X" "X2a module_1a exits -532462766 on Crash.dll: exit 75, modules are A.dll, AvaloniaFake.dll, B.dll" (($rX2.Code -eq 75) -and (($nX2 -join ",") -ceq "A.dll,AvaloniaFake.dll,B.dll")) "exit $($rX2.Code) modules: $($nX2 -join ',')"
Check "X" "X2b Crash.dll is listed as skipped with the module_1a exit code" ($rX2.Out -match 'Crash\.dll: module_1a .*-532462766') "exit $($rX2.Code)"
Check "X" "X2c module_1a was run on Crash.dll (it was not excluded)" ($callsX2 -contains "Crash.dll") "calls: $($callsX2 -join ',')"
Check "X" "X2d stdout ends with 'included 3, skipped 1'" ($rX2.Out -match 'included 3, skipped 1')
Check "X" "X2e a WARNING names the unprotected Crash.dll" ($rX2.Out -match 'WARNING.*Crash\.dll')
Check "X" "X2f obf.xml is still written although a DLL failed in module_1a" (Test-Path -LiteralPath $cfgX2) "exists: $(Test-Path -LiteralPath $cfgX2)"

# X3: module_1a fails on the only DLL -> nothing included
$cfgX3 = Get-Cfg "x3"
Start-StubLog
$rX3 = Invoke-2A $binMix @($xCrash, $cfgX3)
Check "X" "X3 module_1a fails on the only DLL: exit 75, no config (nothing included), reason listed" (($rX3.Code -eq 75) -and (-not (Test-Path -LiteralPath $cfgX3)) -and ($rX3.Out -match 'Crash\.dll: module_1a')) "exit $($rX3.Code)"

# X4: the crashing DLL is excluded -> module_1a never runs -> nothing included
$cfgX4 = Get-Cfg "x4"
Start-StubLog
$rX4 = Invoke-2A $binMix @($xCrash, $cfgX4, "--exclude", "Crash.dll")
$callsX4 = Get-StubCalls
Check "X" "X4 excluded crashing DLL: module_1a never runs, nothing included -> exit 65, no config" (($rX4.Code -eq 65) -and (-not (Test-Path -LiteralPath $cfgX4)) -and (@($callsX4).Count -eq 0)) "exit $($rX4.Code) calls: $($callsX4 -join ',')"

# X5: module_1a exits 0 but writes no manifest -> 70, not skipped
$cfgX5 = Get-Cfg "x5"
Start-StubLog
$rX5 = Invoke-2A $binMix @($xNoMani, $cfgX5)
Check "X" "X5 module_1a exits 0 without a manifest: exit 70, no config" (($rX5.Code -eq 70) -and (-not (Test-Path -LiteralPath $cfgX5))) "exit $($rX5.Code)"
$env:BS_STUB_LOG = $null

# =====================================================================
# Group E: end to end (directory -> obf.xml -> Obfuscar -> protected program)
# =====================================================================
$eRoot = Join-Path $work "E"
New-Item -ItemType Directory -Force -Path $eRoot | Out-Null
$cfgE = Join-Path $eRoot "obf.xml"
$eProt = Join-Path $eRoot "protected"
$rE = Invoke-2A $binReal @($appOut, $cfgE)
$docE = Get-XmlDocSafe $cfgE
$expectE = @("A.dll", "App.dll", "AvaloniaFake.dll", "B.dll", "C.dll")
$nE = @()
if ($null -ne $docE) { $nE = Get-ModuleNames $docE }
Check "E" "E1a app output as the directory: exit 0" ($rE.Code -eq 0) "exit $($rE.Code)"
Check "E" "E1b modules are A.dll, App.dll, AvaloniaFake.dll, B.dll, C.dll" (($nE -join ",") -ceq ($expectE -join ",")) "got: $($nE -join ',')"

if (($rE.Code -eq 0) -and ($null -ne $docE)) {
    $codeE = Invoke-Obfuscar $cfgE (Join-Path $eRoot "obf.log")
    Check "E" "E2 Obfuscar accepts the generated config (exit 0)" ($codeE -eq 0) "exit $codeE"
    if ($codeE -eq 0) {
        $plainA = Join-Path $appOut "A.dll"
        $protA = Join-Path $eProt "A.dll"
        Check "E" "E3 protected A.dll exists and differs from the plain A.dll" ((Test-Path -LiteralPath $protA) -and ((Get-Sha $plainA) -cne (Get-Sha $protA)))

        $plainRun = Invoke-App (Join-Path $appOut "App.dll")
        Check "E" "E4a control: plain app prints the expected output (exit 0)" (($plainRun.Code -eq 0) -and ($plainRun.Out -ceq $expectedOutput)) "exit $($plainRun.Code)"

        $runDir = Join-Path $eRoot "run"
        New-Item -ItemType Directory -Force -Path $runDir | Out-Null
        Copy-Item -Path (Join-Path $appOut "*") -Destination $runDir -Recurse -Force
        foreach ($n in @("A.dll", "App.dll", "B.dll", "C.dll", "AvaloniaFake.dll")) {
            if (Test-Path -LiteralPath (Join-Path $eProt $n)) { Copy-Item -LiteralPath (Join-Path $eProt $n) -Destination $runDir -Force }
        }
        $protRun = Invoke-App (Join-Path $runDir "App.dll")
        Check "E" "E4b protected app prints the same output (exit 0)" (($protRun.Code -eq 0) -and ($protRun.Out -ceq $expectedOutput)) "exit $($protRun.Code) got: $($protRun.Out -replace "`n", ' | ')"

        if (Test-Path -LiteralPath $protA) {
            $hPlainA = Get-Haystack $plainA
            $hProtA = Get-Haystack $protA
            Check "E" "E5a renamed internal type SecretKeeperA is gone from protected A.dll (control: present in plain)" ((Test-Contains $hPlainA "SecretKeeperA" $false) -and (-not (Test-Contains $hProtA "SecretKeeperA" $false)))
            Check "E" "E5b literal A-TAG-9001 is hidden in protected A.dll (control: visible in plain)" ((Test-Contains $hPlainA "A-TAG-9001" $true) -and (-not (Test-Contains $hProtA "A-TAG-9001" $true)))
        } else {
            Check "E" "E5a skipped: E3 failed" $false
            Check "E" "E5b skipped: E3 failed" $false
        }
        $protFake = Join-Path $eProt "AvaloniaFake.dll"
        if (Test-Path -LiteralPath $protFake) {
            $hFake = Get-Haystack $protFake
            Check "E" "E6 Avalonia namespace is skipped: AvaloniaFakeSecret keeps its name in protected AvaloniaFake.dll" (Test-Contains $hFake "AvaloniaFakeSecret" $false)
        } else {
            Check "E" "E6 skipped: AvaloniaFake.dll not protected" $false
        }
    } else {
        foreach ($n in @("E3", "E4a", "E4b", "E5a", "E5b", "E6")) { Check "E" "$n skipped: E2 failed" $false }
    }
} else {
    foreach ($n in @("E2", "E3", "E4a", "E4b", "E5a", "E5b", "E6")) { Check "E" "$n skipped: E1 failed" $false }
}

# =====================================================================
# Group R: regression, the manifest mode benchmark still passes
# =====================================================================
$existing = Join-Path $here "test_module_2a.ps1"
$ErrorActionPreference = "Continue"
$rOut = (& powershell -ExecutionPolicy Bypass -File $existing -ObfuscarDll $ObfuscarDll 2>&1 | Out-String)
$rCode = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$rSummary = (($rOut -split "`n") | Where-Object { $_ -match '^(group |SUMMARY)' }) -join " ; "
Check "R" "R1 existing test_module_2a.ps1 (manifest mode) still passes: exit 0" ($rCode -eq 0) "exit $rCode; $rSummary"

# ---------- summary ----------
$fails = @($results | Where-Object { -not $_.Pass }).Count
"---"
foreach ($g in @("G0", "D", "X", "E", "R")) {
    $rows = @($results | Where-Object { $_.Group -eq $g })
    if ($rows.Count -gt 0) {
        $p = @($rows | Where-Object { $_.Pass }).Count
        "group ${g}: $p of $($rows.Count) PASS"
    }
}
"work folder kept for inspection: $work"
if ($fails -gt 0) { "SUMMARY: FAIL - $fails check(s) failed"; exit 1 }
"SUMMARY: PASS - all checks"
exit 0
