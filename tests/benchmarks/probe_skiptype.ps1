# Probe: effect of Obfuscar SkipType on the System.Text.Json (STJ) round trips of the ctor_param_check B program.
# INFO only. This script prints what each variant gives and never judges it (no PASS/FAIL).
# Spec: src\dotnet\ctor_param_check\spec.md, section 15.15.
# Tool code is not used or changed: the config is made by module_2a (as bs.exe does), then SkipType elements are added by hand.
#
# Usage:  powershell -ExecutionPolicy Bypass -File tests\benchmarks\probe_skiptype.ps1 [-KeepWork]
# Exit:   0 = probe ran | 1 = publish or 2A failed | 2 = missing test source, dist\obfuscar\GlobalTools.dll, module_2a.exe or dnlib.dll
#
# Variants (all protected with the same Obfuscar 3 run; only the SkipType elements differ):
#   control              the config from module_2a (Avalonia rule only, no SkipType), same as bs.exe
#   name-only            SkipType name=<full name> for every type that is not effectively public (nested types as Namespace.Outer/Nested)
#   flags4               name-only + skipFields, skipMethods, skipProperties, skipEvents = true
#   skipMethods          name-only + skipMethods = true
#   skipProperties       name-only + skipProperties = true
#   flags4+baseShort     flags4 + the short name of every nested base class (for example SI, NBaseI)
#   flags4+baseShort+family+public
#                        flags4+baseShort + long and short names of protected (family) nested types + CtorCheck.Fixture.AnnotatedInternal

param([switch]$KeepWork)

$ErrorActionPreference = 'Stop'
$here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$root   = (Resolve-Path (Join-Path $here '..\..')).Path
$fixSrc = Join-Path $root 'tests\test_files\ctor_param_check'
$dist   = Join-Path $root 'dist'
$obf    = Join-Path $dist 'obfuscar\GlobalTools.dll'
$m2a    = Join-Path $dist 'module_2a.exe'
$dnl    = Join-Path $dist 'dnlib.dll'
$work   = Join-Path ([IO.Path]::GetTempPath()) ('bs_skiptype_' + [guid]::NewGuid().ToString('N').Substring(0, 8))

foreach ($need in @($fixSrc, $obf, $m2a, $dnl)) {
    if (-not (Test-Path -LiteralPath $need)) {
        Write-Host ('[missing] ' + $need) -ForegroundColor Red
        exit 2
    }
}

function Invoke-Exe([string]$exe, [string[]]$exeArgs, [string]$workDir, [int]$timeoutMs = 300000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($exeArgs | ForEach-Object { '"' + $_ + '"' })) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    if ($workDir) { $psi.WorkingDirectory = $workDir }
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch { }
        return [pscustomobject]@{ Code = -999; Out = ''; Err = 'timeout' }
    }
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result }
}

Add-Type -Path $dnl

# Effectively public: the type and every type around it is public, nested public, family, or family-or-assembly
# (the same rule as IsObfPublic in ctor_param_check).
function Test-EffPublic($t) {
    $cur = $t
    while ($null -ne $cur) {
        $vis = ([int]$cur.Attributes) -band 7
        if ($null -ne $cur.DeclaringType) {
            if (-not ($vis -eq 2 -or $vis -eq 4 -or $vis -eq 7)) { return $false }
        }
        else {
            if ($vis -ne 1) { return $false }
        }
        $cur = $cur.DeclaringType
    }
    return $true
}

# One row per type in the DLL: full name, effective public, nested, family (protected) nested, short name of a nested base class
function Get-TypeInfo([string]$dll) {
    $m = [dnlib.DotNet.ModuleDefMD]::Load($dll)
    try {
        $list = New-Object System.Collections.ArrayList
        foreach ($t in $m.GetTypes()) {
            $vis = ([int]$t.Attributes) -band 7
            $nested = ($null -ne $t.DeclaringType)
            $family = $nested -and ($vis -eq 4 -or $vis -eq 7)
            $baseShort = $null
            $bt = $t.BaseType
            if (($bt -is [dnlib.DotNet.TypeDef]) -and ($null -ne $bt.DeclaringType)) { $baseShort = $bt.Name }
            [void]$list.Add([pscustomobject]@{
                Name = $t.FullName; Short = $t.Name; EffPublic = (Test-EffPublic $t)
                Nested = $nested; Family = $family; BaseShort = $baseShort
            })
        }
        return , @($list)
    }
    finally { $m.Dispose() }
}

# CASE lines in program order (an ordered map keeps the order of the plain run)
function Get-Cases([string]$text) {
    $map = [ordered]@{}
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^CASE\|([^|]+)\|(.*)$') { $map[$matches[1]] = $matches[2] }
    }
    return $map
}

function Short([string]$s) {
    if ($null -eq $s) { return '(missing)' }
    if ($s.Length -gt 80) { return $s.Substring(0, 80) + '...' }
    return $s
}

$exitCode = 0
try {
    New-Item -ItemType Directory -Force -Path "$work\src" | Out-Null
    foreach ($d in @('a', 'b', 'edge')) {
        Copy-Item -Recurse -Force (Join-Path $fixSrc $d) (Join-Path "$work\src" $d)
    }

    # 1. Publish the B program (framework-dependent, net8.0) into the work folder
    $pub = "$work\pub"
    $r = Invoke-Exe 'dotnet' @('publish', "$work\src\b\CtorCheckB.csproj", '-c', 'Release', '-o', $pub, '--nologo', '-v', 'q') $work
    if ($r.Code -ne 0) {
        Write-Host ('publish failed, exit ' + $r.Code + ': ' + (Short ($r.Out + ' ' + $r.Err)))
        $exitCode = 1
        throw 'publish failed'
    }

    # 2. Type lists from the plain DLL
    $info = Get-TypeInfo "$pub\CtorCheckB.dll"
    $nonPub = @($info | Where-Object { (-not $_.EffPublic) -and ($_.Name -ne '<Module>') })
    $L0 = @($nonPub | ForEach-Object { $_.Name })
    $baseShorts = @($info | Where-Object { $_.Nested -and ($null -ne $_.BaseShort) } | ForEach-Object { $_.BaseShort })
    $baseShorts = @($baseShorts | Sort-Object -Unique)
    $L1 = @($L0 + $baseShorts | Sort-Object -Unique)
    $famNames = @($info | Where-Object { $_.Family } | ForEach-Object { $_.Name })
    $famShort = @($info | Where-Object { $_.Family } | ForEach-Object { $_.Short })
    $L2 = @($L1 + $famNames + $famShort + @('CtorCheck.Fixture.AnnotatedInternal') | Sort-Object -Unique)
    $flags4 = ' skipFields="true" skipMethods="true" skipProperties="true" skipEvents="true"'
    "types in plain DLL: " + $info.Count + "; not effectively public (without <Module>): " + $L0.Count + "; nested base short names: " + $baseShorts.Count + "; family nested types: " + $famNames.Count

    # 3. Control: config from module_2a (directory mode, as bs.exe does)
    $ctl = "$work\control"
    New-Item -ItemType Directory -Force -Path $ctl | Out-Null
    $r = Invoke-Exe $m2a @($pub, "$ctl\obf.xml") $ctl
    if ($r.Code -ne 0) {
        Write-Host ('2A failed, exit ' + $r.Code + ': ' + (Short ($r.Out + ' ' + $r.Err)))
        $exitCode = 1
        throw '2A failed'
    }

    $variants = @(
        @{ Id = 'name-only';                         Names = $L0; Attr = '' },
        @{ Id = 'flags4';                            Names = $L0; Attr = $flags4 },
        @{ Id = 'skipMethods';                       Names = $L0; Attr = ' skipMethods="true"' },
        @{ Id = 'skipProperties';                    Names = $L0; Attr = ' skipProperties="true"' },
        @{ Id = 'flags4+baseShort';                  Names = $L1; Attr = $flags4 },
        @{ Id = 'flags4+baseShort+family+public';    Names = $L2; Attr = $flags4 }
    )

    # 4. Protected runs: control first, then each variant
    $runs = [ordered]@{}
    $typeKept = [ordered]@{}
    $variantList = @(@{ Id = 'control'; Names = @(); Attr = '' }) + $variants
    foreach ($v in $variantList) {
        $vdir = "$work\v-" + ($v.Id -replace '[^A-Za-z0-9]', '_')
        New-Item -ItemType Directory -Force -Path $vdir | Out-Null
        [xml]$doc = Get-Content -Raw -Encoding UTF8 "$ctl\obf.xml"
        foreach ($mod in @($doc.SelectNodes('/Obfuscator/Module'))) {
            foreach ($name in $v.Names) {
                $el = $doc.CreateElement('SkipType')
                $el.SetAttribute('name', $name)
                if ($v.Attr -ne '') {
                    foreach ($pair in [regex]::Matches($v.Attr, '(\w+)="([^"]*)"')) {
                        $el.SetAttribute($pair.Groups[1].Value, $pair.Groups[2].Value)
                    }
                }
                [void]$mod.AppendChild($el)
            }
        }
        $doc.SelectSingleNode("/Obfuscator/Var[@name='OutPath']").SetAttribute('value', "$vdir\protected")
        $doc.Save("$vdir\obf.xml")
        $ob = Invoke-Exe 'dotnet' @($obf, "$vdir\obf.xml") $vdir
        $ob.Out | Set-Content -Encoding UTF8 "$vdir\obfuscar.log"
        $protDll = "$vdir\protected\CtorCheckB.dll"
        if ($ob.Code -ne 0 -or -not (Test-Path -LiteralPath $protDll)) {
            "variant " + $v.Id + ": Obfuscar exit " + $ob.Code + " (no protected DLL)"
            continue
        }
        Copy-Item -Force "$pub\CtorCheckB.runtimeconfig.json" "$vdir\protected"
        Copy-Item -Force "$pub\CtorCheckB.deps.json" "$vdir\protected"
        $rr = Invoke-Exe 'dotnet' @($protDll) "$vdir\protected"
        $runs[$v.Id] = Get-Cases $rr.Out
        # how many non-public type names still exist after protection (SkipType keeps names; HidePrivateApi does not change them)
        $pinfo = Get-TypeInfo $protDll
        $pnames = @($pinfo | ForEach-Object { $_.Name })
        $typeKept[$v.Id] = @($nonPub | Where-Object { $pnames -contains $_.Name }).Count
    }

    $plainRun = Invoke-Exe 'dotnet' @("$pub\CtorCheckB.dll") $pub
    $plain = Get-Cases $plainRun.Out
    "plain run: exit " + $plainRun.Code + ", CASE lines " + $plain.Count

    # 5. Summary: how many cases equal the plain run, and which ones differ
    $ids = @($plain.Keys)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('id | plain | ' + (($variantList | ForEach-Object { $_.Id }) -join ' | '))
    foreach ($id in $ids) {
        $row = @($id, (Short $plain[$id]))
        foreach ($v in $variantList) {
            if (-not $runs.Contains($v.Id)) { $row += '(no run)'; continue }
            $val = $runs[$v.Id][$id]
            if ($val -eq $plain[$id]) { $row += '=' } else { $row += (Short $val) }
        }
        [void]$lines.Add($row -join ' | ')
    }
    $tableFile = "$work\probe_table.txt"
    $lines | Set-Content -Encoding UTF8 $tableFile

    "non-public type names kept after protection (of " + $L0.Count + "), and cases equal to plain (of " + $ids.Count + "):"
    foreach ($v in $variantList) {
        if (-not $runs.Contains($v.Id)) { continue }
        $eq = @($ids | Where-Object { $runs[$v.Id][$_] -eq $plain[$_] }).Count
        "  " + $v.Id.PadRight(40) + " names kept " + $typeKept[$v.Id] + "; equal to plain " + $eq
    }
    $last = $variantList[-1].Id
    if ($runs.Contains($last)) {
        $diff = @($ids | Where-Object { $runs[$last][$_] -ne $plain[$_] })
        "cases still different under '" + $last + "': " + ($diff -join ', ')
    }
    if ($KeepWork) { "table kept: " + $tableFile } else { "table (not kept, use -KeepWork): " + $tableFile }
}
catch {
    if ($exitCode -eq 0) { $exitCode = 1 }
    Write-Host ('probe stopped: ' + $_.Exception.Message) -ForegroundColor Red
}
finally {
    if (-not $KeepWork) {
        if (Test-Path -LiteralPath $work) { Remove-Item -Recurse -Force -LiteralPath $work }
    }
}
exit $exitCode
