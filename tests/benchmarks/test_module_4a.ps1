<#
.SYNOPSIS
  Benchmark for Module 4A (.NET 8 IL virtualization), STEP 2. Written before any feature code.
  Spec: src\dotnet\module_4a\spec.md (section 11 is the plan this script implements).

.DESCRIPTION
  Groups:
    G0  fixtures are valid. Needs no tool. Must PASS before the other groups mean anything.
    A   module contract: exit codes, refusals, output layout, input untouched, report keys.
    B   end to end: the protected run matches the plain run; supported bodies are stub-only;
        unselected methods are unchanged; runtime and deps.json are present.
    C   refusals: every excluded construct is refused (exit 65, nothing written);
        a tampered blob is refused at run time.
    D   Avalonia: ComplexDemo, 23 UI checks on the plain and the 4A-protected build.
        Needs -RunUi. It sends real mouse input: do not touch the mouse while it runs.
    E   timing of HotLoop, plain vs protected. INFO only until -PerfMaxRatio is given
        (spec D12 is still open, so no threshold is set).
    F   coverage report: --report-only reason codes; report-only exits 0 and writes no DLL.
    G   static: the literal is not in plaintext in the protected output. Its UTF-16 copy in the
        metadata heap is reported as INFO (known limit, spec section 12).
    H   Windows Defender scan of the protected output (local only, nothing uploaded).
    I   D13 narrow rule: ToString, GetHashCode, Equals(object) on primitives through an address (spec 15.4).
    X   XAML-generated and compiler-generated members (reasons XAML and CGEN; 2026-12-30): X01 report-only, X02 refusal.
  Every criterion prints PASS, FAIL, NOT RUN or INFO.

  Tool contract (spec section 4, amended 2026-12-20):
    module_4a.exe <input DLL> <vm.json> <output folder> [--report-only]
    vm.json: {"schemaVersion":"0.1","methods":[{"type":"...","method":"..."}]}
    vm-report.json: "methods" rows with "status" (rewritten | eligible | excluded) and "reason";
                    "summary" with selected, rewritten, eligible, excluded.
    reason codes: ADDR PTR VT GEN ASYNC ITER CCTOR NATIVE EH ARGS
    a refused protected method throws BsVm.Runtime.VmRefusedException at run time.

  Known gaps (not covered by the fixture):
    - the no. prefix (C# does not emit it): PREFIX has no case.
    - fault handlers (C# does not emit them).
    - function pointers other than calli (only PtrCalli).
    - the target program (not received yet): coverage is measured on the fixture and ComplexDemo.
    - frame timing and stack depth limits (E measures HotLoop only).

  Script exit codes:
    0  no FAIL and no NOT RUN
    1  at least one FAIL
    3  no FAIL, but some checks are NOT RUN (module_4a.exe not built, or -RunUi not given)
  INFO lines never change the exit code.

.PARAMETER Tool
  Path to module_4a.exe. Default: src\dotnet\module_4a\module_4a.exe under the repository root.
.PARAMETER PerfMaxRatio
  Upper bound for protected / plain time in E. 0 (default) = E is INFO only.
.PARAMETER RunUi
  Run group D.
.PARAMETER BenchN
  HotLoop size for E. Default 2000000.
#>
param(
    [string]$Tool = '',
    [double]$PerfMaxRatio = 0,
    [switch]$RunUi,
    [int]$BenchN = 2000000
)

$ErrorActionPreference = 'Stop'
$script:Results = New-Object System.Collections.ArrayList
$script:PlainOut = ''
$script:Il = $null

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ([string]::IsNullOrEmpty($Tool)) { $Tool = Join-Path $root 'src\dotnet\module_4a\module_4a.exe' }
$toolPresent = Test-Path -LiteralPath $Tool

$fixDir     = Join-Path $PSScriptRoot 'module_4a_fixture'
$projFile   = Join-Path $fixDir 'Fixture\Fixture.csproj'
$golden     = Join-Path $fixDir 'golden_output.txt'
$fxlibSrc   = Join-Path $fixDir 'fxlib\fxlib.cs'
$passSrc    = Join-Path $fixDir 'negative\passthrough.cs'
$outDir     = Join-Path $fixDir 'out'
$plainDir   = Join-Path $outDir 'plain'
$avDir      = Join-Path $outDir 'avname'
$fxDir      = Join-Path $outDir 'fxlib'
$negDir     = Join-Path $outDir 'negative'
$runDir     = Join-Path $outDir 'run'
$plainDll   = Join-Path $plainDir 'Fixture.dll'
$csc        = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$complexBin = Join-Path $root 'tests\dotnet8_complex\ComplexDemo\bin\Release\net8.0'
$uiTest     = Join-Path $root 'tests\dotnet8_complex\ui_test_complex.ps1'
$mpCmd      = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'

# Opcodes allowed in a stub body (spec 8.5). Any other opcode in a supported method means the body was not replaced.
$stubOps = @('^ldc\.i[48]', '^ldarg', '^newarr$', '^dup$', '^box$', '^stelem\.ref$', '^call$', '^unbox\.any$', '^ret$', '^pop$', '^ldtoken$')

# Supported families (spec 7, classes A-C): each Fixture.Scenarios method must contain these opcodes (regex).
$families = @(
    @('Consts',        @('ldc\.i4', 'ldc\.i8', 'ldc\.r4', 'ldc\.r8', '^ldnull$', '^dup$', '^pop$')),
    @('LocalsArgs',    @('^ldloc', '^stloc', '^ldarg', '^starg')),
    @('IntArith',      @('^add$', '^sub$', '^mul$', '^div$', '^rem$', '^and$', '^or$', '^xor$', '^not$', '^neg$', '^shl$', '^shr$')),
    @('UnsignedArith', @('^div\.un$', '^rem\.un$', '^shr\.un$')),
    @('LongArith',     @('^add$', '^div$', '^rem$')),
    @('FloatArith',    @('^conv\.r4$', '^conv\.r8$', '^mul$', '^div$', '^rem$')),
    @('Compare',       @('^ceq$', '^cgt$', '^clt$', '^cgt\.un$', '^clt\.un$')),
    @('Conversions',   @('^conv\.i1$', '^conv\.u1$', '^conv\.i2$', '^conv\.u2$', '^conv\.i4$', '^conv\.u4$', '^conv\.i8$', '^conv\.u8$', '^conv\.r4$', '^conv\.r8$', '^conv\.r\.un$', '^conv\.i$', '^conv\.u$')),
    @('CheckedArith',  @('^conv\.ovf\.i4$', '^add\.ovf$', '^mul\.ovf$')),
    @('Branches',      @('^br(\.s)?$', '^(brtrue|brfalse)(\.s)?$')),
    @('Switch',        @('^switch$')),
    @('Fields',        @('^ldfld$', '^stfld$', '^ldsfld$', '^stsfld$', '^volatile\.$')),
    @('Arrays',        @('^newarr$', '^ldlen$', '^stelem\.i4$', '^ldelem\.i4$', '^stelem\.ref$', '^ldelem\.ref$')),
    @('ArrayInit',     @('^ldtoken$')),
    @('TypeOfToken',   @('^ldtoken$', '^call$')),
    @('Boxing',        @('^box$', '^unbox\.any$', '^isinst$', '^castclass$')),
    @('Strings',       @('^ldstr$')),
    @('Calls',         @('^callvirt$', '^call$')),
    @('NewObjects',    @('^newobj$')),
    @('GenericCalls',  @('^call$')),
    @('Lambdas',       @('^ldftn$', '^newobj$', '^callvirt$')),
    @('Events',        @('^ldftn$', '^newobj$', '^callvirt$')),
    @('Exceptions',    @('^leave(\.s)?$', '^endfinally$', '^throw$')),
    @('Rethrow',       @('^rethrow$')),
    @('ReturnInTry',   @('^leave(\.s)?$')),
    @('Division',      @('^div$', '^rem$')),
    @('StaticInit',    @('^ldsfld$')),
    @('RecurseSum',    @('^call$')),
    @('HotLoop',       @('^rem$', '^add$'))
)

# Excluded cases (spec 7, class D): type, method, expected reason code. One construct each.
$excluded = @(
    @('Fixture.Excluded', 'AddrLock', 'ADDR'),
    @('Fixture.Excluded', 'AddrRefParam', 'ADDR'),
    @('Fixture.Excluded', 'AddrRefReturn', 'ADDR'),
    @('Fixture.Excluded', 'PtrRead', 'PTR'),
    @('Fixture.Excluded', 'PtrStack', 'PTR'),
    @('Fixture.Excluded', 'PtrCalli', 'PTR'),
    @('Fixture.Excluded', 'AsyncMethod', 'ASYNC'),
    @('Fixture.Excluded', 'IterMethod', 'ITER'),
    @('Fixture.Excluded', 'EhFilter', 'EH'),
    @('Fixture.Excluded', 'VarArgs', 'ARGS'),
    @('Fixture.Excluded', 'GetTickCount', 'NATIVE'),
    @('Fixture.Excluded', 'Callback', 'NATIVE'),
    @('Fixture.ShapeBase', 'Area', 'NATIVE'),
    @('Fixture.GenericExcluded`1', 'Echo', 'GEN'),
    @('Fixture.CctorExcluded', '.cctor', 'CCTOR'),
    @('Fixture.VtStruct', 'Get', 'VT')
)

# IL signals that show the fixture really contains each excluded construct (G0.08).
# kind: op = opcode regex, attr = attribute name, eh = clause flag, flag = method flag, type = type-line regex
$excludedSignals = @(
    @('Fixture.Excluded::AddrLock', 'op', '^ldloca'),
    @('Fixture.Excluded::AddrRefParam', 'op', '^ldind\.i4$|^stind\.i4$'),
    @('Fixture.Excluded::AddrRefReturn', 'op', '^ldelema$'),
    @('Fixture.Excluded::PtrRead', 'op', '^ldind\.i4$'),
    @('Fixture.Excluded::PtrStack', 'op', '^localloc$'),
    @('Fixture.Excluded::PtrCalli', 'op', '^calli$'),
    @('Fixture.Excluded::AsyncMethod', 'attr', 'AsyncStateMachineAttribute'),
    @('Fixture.Excluded::IterMethod', 'attr', 'IteratorStateMachineAttribute'),
    @('Fixture.Excluded::EhFilter', 'eh', 'Filter'),
    @('Fixture.Excluded::VarArgs', 'flag', 'varargs'),
    @('Fixture.Excluded::GetTickCount', 'flag', 'pinvoke'),
    @('Fixture.Excluded::Callback', 'attr', 'UnmanagedCallersOnlyAttribute'),
    @('Fixture.ShapeBase::Area', 'flag', 'abstract'),
    @('Fixture.GenericExcluded`1::Echo', 'type', '\sgeneric$'),
    @('Fixture.CctorExcluded::.cctor', 'op', '^stsfld$'),
    @('Fixture.VtStruct::Get', 'type', '\svaluetype')
)

# ---------- result helpers ----------

function Add-Result([string]$Id, [string]$Status, [string]$Desc, [string]$Detail) {
    [void]$script:Results.Add([pscustomobject]@{ Id = $Id; Status = $Status })
    $line = ('{0,-8} {1,-7} {2}' -f $Status, $Id, $Desc)
    if ($Detail) { $line = $line + '  [' + $Detail + ']' }
    Write-Host $line
}

function Ok([string]$Detail = '') { return [pscustomobject]@{ Ok = $true; Detail = $Detail } }
function Bad([string]$Detail = '') { return [pscustomobject]@{ Ok = $false; Detail = $Detail } }

function Invoke-Check([string]$Id, [string]$Desc, [scriptblock]$Body) {
    try {
        $r = @(& $Body) | Select-Object -Last 1
        if ($null -eq $r) { $r = Bad 'no result from check' }
        if ($r.Ok) { Add-Result $Id 'PASS' $Desc $r.Detail } else { Add-Result $Id 'FAIL' $Desc $r.Detail }
    } catch {
        Add-Result $Id 'FAIL' $Desc ('exception: ' + $_.Exception.Message)
    }
}

function Skip-Check([string]$Id, [string]$Desc, [string]$Reason) { Add-Result $Id 'NOT RUN' $Desc $Reason }

function Info-Line([string]$Id, [string]$Desc, [string]$Detail) { Add-Result $Id 'INFO' $Desc $Detail }

# ---------- process and file helpers ----------

function Invoke-Proc([string]$File, [string[]]$ArgList, [int]$TimeoutMs = 120000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = (@($ArgList) | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) {
        $p.Kill()
        return [pscustomobject]@{ Code = -999; Out = ''; Err = 'timeout' }
    }
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result }
}

function Invoke-Tool([string[]]$ArgList) { return Invoke-Proc $Tool $ArgList }

function Norm([string]$s) {
    if ($null -eq $s) { return '' }
    return ($s -replace "`r`n", "`n").TrimEnd("`n")
}

function New-Dir([string]$Path) {
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Recurse -Force }
    New-Item -ItemType Directory -Path $Path | Out-Null
    return $Path
}

function Ensure-Dir([string]$Path) {
    New-Item -ItemType Directory -Force -Path $Path | Out-Null
    return $Path
}

# Writes a vm.json. Each spec is "Type|Method". An empty list writes an empty whitelist.
function New-VmFile([string]$Path, [string[]]$Specs) {
    $items = @()
    foreach ($s in $Specs) {
        $p = $s -split '\|', 2
        $items += ('{"type":"' + $p[0] + '","method":"' + $p[1] + '"}')
    }
    $json = '{"schemaVersion":"0.1","methods":[' + ($items -join ',') + ']}'
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $Path
}

function Excluded-Specs {
    return @($excluded | ForEach-Object { $_[0] + '|' + $_[1] })
}

# True when the file contains the text, as ASCII (default) or UTF-16LE. Latin-1 keeps one byte per char.
function Test-Bytes([string]$Path, [string]$Text, [string]$Enc) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $latin = [Text.Encoding]::GetEncoding(28591)
    $hay = $latin.GetString($bytes)
    if ($Enc -eq 'utf16') { $nb = [Text.Encoding]::Unicode.GetBytes($Text) } else { $nb = [Text.Encoding]::ASCII.GetBytes($Text) }
    $needle = $latin.GetString($nb)
    return $hay.Contains($needle)
}

# Reads the IL report written by Fixture.dll --il (one line per type and per method).
function Get-IlReport([string]$Dll) {
    $r = Invoke-Proc 'dotnet' @($Dll, '--il')
    if ($r.Code -ne 0) { throw ('--il exit ' + $r.Code + ' ' + $r.Err) }
    $methods = @{}
    $types = @{}
    foreach ($raw in ($r.Out -split "`n")) {
        $line = $raw.TrimEnd("`r")
        if ($line.StartsWith('T ')) {
            $parts = $line -split ' '
            $types[$parts[1]] = $line
        } elseif ($line.StartsWith('M ')) {
            $bar = $line.IndexOf(' |')
            if ($bar -ge 0) {
                $head = $line.Substring(0, $bar)
                $ops = @(($line.Substring($bar + 2).Trim()) -split ' ' | Where-Object { $_ -ne '' })
            } else {
                $head = $line
                $ops = @()
            }
            $key = (($head -split ' ')[1])
            $methods[$key] = [pscustomobject]@{ Key = $key; Head = $head; Ops = $ops }
        }
    }
    return [pscustomobject]@{ Methods = $methods; Types = $types }
}

function Parse-UiSummary([string]$Text) {
    if ($Text -match 'SUMMARY: (PASS|FAIL) \(([^)]*)\) - (\d+) passed, (\d+) failed') {
        return [pscustomobject]@{ Verdict = $matches[1]; Pass = [int]$matches[3]; Fail = [int]$matches[4] }
    }
    return $null
}

# ================= G0: fixtures (no tool needed) =================

Invoke-Check 'G0.01' 'fixture builds (Release, net8.0)' {
    $b = Invoke-Proc 'dotnet' @('build', $projFile, '-c', 'Release', '-o', $plainDir, '--nologo') 300000
    if ($b.Code -eq 0 -and (Test-Path -LiteralPath $plainDll)) { Ok 'exit 0' } else { Bad ('exit ' + $b.Code + ' ' + $b.Out) }
}

Invoke-Check 'G0.02' 'fixture builds under a second assembly name (Avalonia.Controls, for A11)' {
    $b = Invoke-Proc 'dotnet' @('build', $projFile, '-c', 'Release', '-o', $avDir, '-p:AssemblyName=Avalonia.Controls', '--nologo') 300000
    if ($b.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $avDir 'Avalonia.Controls.dll'))) { Ok } else { Bad ('exit ' + $b.Code) }
}

Invoke-Check 'G0.03' 'plain run exits 0 and matches golden_output.txt' {
    $r = Invoke-Proc 'dotnet' @($plainDll)
    $script:PlainOut = Norm $r.Out
    if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
    if ((Norm ([IO.File]::ReadAllText($golden))) -eq $script:PlainOut) { Ok } else { Bad 'output differs from golden_output.txt' }
}

Invoke-Check 'G0.04' 'plain run is deterministic (two runs identical)' {
    $a = Norm (Invoke-Proc 'dotnet' @($plainDll)).Out
    $b = Norm (Invoke-Proc 'dotnet' @($plainDll)).Out
    if ($a -eq $b -and $a.Length -gt 0) { Ok } else { Bad 'runs differ' }
}

Invoke-Check 'G0.05' 'IL report can be read (--il)' {
    $script:Il = Get-IlReport $plainDll
    $n = @($script:Il.Methods.Keys | Where-Object { $_ -like 'Fixture.Scenarios::*' }).Count
    if ($n -gt 0) { Ok ('Scenarios methods: ' + $n) } else { Bad 'no Fixture.Scenarios methods found' }
}

Invoke-Check 'G0.06' 'supported methods contain no excluded construct (spec 7, class D)' {
    if ($null -eq $script:Il) { return Bad 'no IL report' }
    $bad = @()
    $banned = @('^ldloca', '^ldarga', '^ldflda', '^ldsflda', '^ldelema', '^ldind', '^stind', '^localloc', '^calli$', '^jmp$', '^constrained\.', '^initobj$', '^mkrefany$', '^refanyval$', '^refanytype$', '^arglist$')
    $names = @($families | ForEach-Object { $_[0] })
    foreach ($f in $families) {
        $m = $script:Il.Methods['Fixture.Scenarios::' + $f[0]]
        if ($null -eq $m) { $bad += ($f[0] + ' missing'); continue }
        foreach ($pat in $banned) {
            if (@($m.Ops | Where-Object { $_ -match $pat }).Count -gt 0) { $bad += ($f[0] + ' ' + $pat) }
        }
        if ($m.Head -match 'attr:(Async|Iterator)StateMachineAttribute|eh:(Filter|Fault)|varargs|pinvoke|abstract|nobody') { $bad += ($f[0] + ' flags') }
    }
    $extra = @($script:Il.Methods.Keys | Where-Object { $_ -like 'Fixture.Scenarios::*' } | Where-Object { $names -notcontains ($_ -replace '^Fixture\.Scenarios::', '') })
    if ($extra.Count -gt 0) { $bad += ('extra methods: ' + ($extra -join ',')) }
    if ($bad.Count -eq 0) { Ok } else { Bad ($bad -join '; ') }
}

Invoke-Check 'G0.07' 'supported families are present in the fixture IL (spec 7, classes A-C)' {
    if ($null -eq $script:Il) { return Bad 'no IL report' }
    $missing = @()
    foreach ($f in $families) {
        $m = $script:Il.Methods['Fixture.Scenarios::' + $f[0]]
        if ($null -eq $m) { $missing += ($f[0] + '(method)'); continue }
        foreach ($pat in $f[1]) {
            if (@($m.Ops | Where-Object { $_ -match $pat }).Count -eq 0) { $missing += ($f[0] + ':' + $pat) }
        }
    }
    if ($missing.Count -eq 0) { Ok ('' + $families.Count + ' methods') } else { Bad ($missing -join ' ') }
}

Invoke-Check 'G0.08' 'excluded methods carry their exclusion signal (spec 7, class D)' {
    if ($null -eq $script:Il) { return Bad 'no IL report' }
    $missing = @()
    foreach ($s in $excludedSignals) {
        $key = $s[0]; $kind = $s[1]; $pat = $s[2]
        $typeName = $key.Substring(0, $key.IndexOf('::'))
        if ($kind -eq 'type') {
            $line = $script:Il.Types[$typeName]
            if ($null -eq $line -or -not ($line -match $pat)) { $missing += $key }
            continue
        }
        $m = $script:Il.Methods[$key]
        if ($null -eq $m) { $missing += ($key + '(method)'); continue }
        $ok = $false
        switch ($kind) {
            'op'   { $ok = (@($m.Ops | Where-Object { $_ -match $pat }).Count -gt 0) }
            'attr' { $ok = ($m.Head -match ('attr:' + $pat)) }
            'eh'   { $ok = ($m.Head -match ('eh:' + $pat)) }
            'flag' { $ok = ($m.Head -match (' ' + $pat + '(\s|$)')) }
        }
        if (-not $ok) { $missing += $key }
    }
    if ($missing.Count -eq 0) { Ok ('' + $excludedSignals.Count + ' signals') } else { Bad ($missing -join ' ') }
}

Invoke-Check 'G0.09' 'literal is stored as UTF-16 in the plain metadata (baseline for G02)' {
    if (Test-Bytes $plainDll 'STR_ALPHA_7731' 'utf16') { Ok } else { Bad 'not found' }
}

Invoke-Check 'G0.10' 'bench mode runs (--bench) and prints a BENCH line' {
    $r = Invoke-Proc 'dotnet' @($plainDll, '--bench', '200000')
    if ($r.Code -eq 0 -and $r.Out -match '^BENCH result=') { Ok } else { Bad ('exit ' + $r.Code) }
}

Invoke-Check 'G0.11' 'library for A12 (.NET Framework 4.x) builds with csc' {
    Ensure-Dir $fxDir | Out-Null
    $dst = Join-Path $fxDir 'fxlib.dll'
    $r = Invoke-Proc $csc @('/nologo', '/target:library', ('/out:' + $dst), $fxlibSrc)
    if ($r.Code -eq 0 -and (Test-Path -LiteralPath $dst)) { Ok } else { Bad ('csc exit ' + $r.Code + ' ' + $r.Out) }
}

Invoke-Check 'G0.12' 'pass-through negative control builds (csc)' {
    Ensure-Dir $negDir | Out-Null
    $dst = Join-Path $negDir 'passthrough.exe'
    $r = Invoke-Proc $csc @('/nologo', '/target:exe', ('/out:' + $dst), $passSrc)
    if ($r.Code -eq 0 -and (Test-Path -LiteralPath $dst)) { Ok } else { Bad ('csc exit ' + $r.Code + ' ' + $r.Out) }
}

# ================= Tool groups =================

if (-not $toolPresent) {
    $why = 'module_4a.exe not built (expected at ' + $Tool + '; spec D5)'
    Skip-Check 'A' 'module contract (A01-A19)' $why
    Skip-Check 'B' 'end to end on protected output (B01-B06)' $why
    Skip-Check 'C' 'refusals and tamper (C01-C02)' $why
    if ($RunUi) { Skip-Check 'D' 'Avalonia ComplexDemo UI (D01-D04)' $why } else { Skip-Check 'D' 'Avalonia ComplexDemo UI (D01-D04)' 'needs -RunUi (real mouse input)' }
    Skip-Check 'E' 'timing (E01)' $why
    Skip-Check 'F' 'coverage report (F01-F03)' $why
    Skip-Check 'G' 'static checks (G01-G02)' $why
    Skip-Check 'H' 'Defender scan (H01)' $why
} else {

    function Invoke-Refusal([string]$Id, [string]$Desc, [string]$InPath, [string]$VmPath, [string]$OutFolder, [int]$Expect, [bool]$MustBeEmpty) {
        Invoke-Check $Id $Desc {
            $r = Invoke-Tool @($InPath, $VmPath, $OutFolder)
            $problems = @()
            if ($r.Code -ne $Expect) { $problems += ('exit ' + $r.Code + ' (want ' + $Expect + ')') }
            if ($MustBeEmpty -and (Test-Path -LiteralPath $OutFolder)) {
                $n = @(Get-ChildItem -LiteralPath $OutFolder -Force).Count
                if ($n -ne 0) { $problems += ('wrote ' + $n + ' item(s)') }
            }
            if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
        }
    }

    Ensure-Dir $runDir | Out-Null
    $vmAll   = New-VmFile (Join-Path $runDir 'vm_supported.json') @('Fixture.Scenarios|*')
    $hashIn  = (Get-FileHash -LiteralPath $plainDll -Algorithm SHA256).Hash
    $protDir = Ensure-Dir (Join-Path $runDir 'prot')
    $protDll = Join-Path $protDir 'Fixture.dll'

    # ---------- A: module contract ----------
    Invoke-Check 'A01' 'no arguments -> exit 64' {
        $r = Invoke-Tool @()
        if ($r.Code -eq 64) { Ok } else { Bad ('exit ' + $r.Code) }
    }

    Invoke-Check 'A02' 'two arguments -> exit 64' {
        $r = Invoke-Tool @($plainDll, $vmAll)
        if ($r.Code -eq 64) { Ok } else { Bad ('exit ' + $r.Code) }
    }

    $a03out = Ensure-Dir (Join-Path $runDir 'a03')
    Invoke-Refusal 'A03' 'input missing -> exit 66' (Join-Path $fixDir 'no_such_file.dll') $vmAll $a03out 66 $false

    Invoke-Refusal 'A04' 'vm.json missing -> exit 66' $plainDll (Join-Path $runDir 'no_such_vm.json') $a03out 66 $false

    Invoke-Refusal 'A05' 'output folder missing -> exit 73 (the tool does not create it)' $plainDll $vmAll (Join-Path $runDir 'no_such_folder') 73 $false

    Invoke-Refusal 'A06' 'input and output in the same folder -> exit 64' $plainDll $vmAll $plainDir 64 $false

    $vmEmpty = New-VmFile (Join-Path $runDir 'vm_empty.json') @()
    Invoke-Refusal 'A07' 'empty whitelist -> exit 65, nothing written' $plainDll $vmEmpty (New-Dir (Join-Path $runDir 'a07')) 65 $true

    $vmBroken = Join-Path $runDir 'vm_broken.json'
    [IO.File]::WriteAllText($vmBroken, '{ "schemaVersion": "0.1", "methods": [ ', (New-Object System.Text.UTF8Encoding($false)))
    Invoke-Refusal 'A08' 'malformed vm.json -> exit 65, nothing written' $plainDll $vmBroken (New-Dir (Join-Path $runDir 'a08')) 65 $true

    $vmAvalonia = New-VmFile (Join-Path $runDir 'vm_avalonia.json') @('Avalonia.Probe.AvaloniaProbe|*')
    Invoke-Refusal 'A09' 'whitelist selects an Avalonia namespace -> exit 65, nothing written' $plainDll $vmAvalonia (New-Dir (Join-Path $runDir 'a09')) 65 $true

    $vmXaml = New-VmFile (Join-Path $runDir 'vm_xaml.json') @('CompiledAvaloniaXaml.Sub.XamlProbe|*')
    Invoke-Refusal 'A10' 'whitelist selects CompiledAvaloniaXaml -> exit 65, nothing written' $plainDll $vmXaml (New-Dir (Join-Path $runDir 'a10')) 65 $true

    Invoke-Refusal 'A11' 'assembly named Avalonia.Controls (framework rule) -> exit 65' (Join-Path $avDir 'Avalonia.Controls.dll') $vmAll (New-Dir (Join-Path $runDir 'a11')) 65 $false

    $vmFx = New-VmFile (Join-Path $runDir 'vm_fx.json') @('FxLib.Hello|*')
    Invoke-Refusal 'A12' '.NET Framework input -> exit 65' (Join-Path $fxDir 'fxlib.dll') $vmFx (New-Dir (Join-Path $runDir 'a12')) 65 $false

    $garbage = Ensure-Dir (Join-Path $runDir 'garbage')
    $garbageDll = Join-Path $garbage 'garbage.dll'
    [IO.File]::WriteAllText($garbageDll, 'this is not a PE file', (New-Object System.Text.UTF8Encoding($false)))
    Invoke-Refusal 'A13' 'input is not a PE file -> exit 65' $garbageDll $vmAll (New-Dir (Join-Path $runDir 'a13')) 65 $false

    $a14out = Ensure-Dir (Join-Path $runDir 'a14')
    [IO.File]::WriteAllText((Join-Path $a14out 'Fixture.dll'), 'placeholder', (New-Object System.Text.UTF8Encoding($false)))
    Invoke-Refusal 'A14' 'output file already exists -> exit 73 (no overwrite)' $plainDll $vmAll $a14out 73 $false

    Invoke-Check 'A15' 'successful run: exit 0 and output files present' {
        $r = Invoke-Tool @($plainDll, $vmAll, (New-Dir $protDir))
        $problems = @()
        if ($r.Code -ne 0) { $problems += ('exit ' + $r.Code + ' ' + $r.Err) }
        foreach ($f in @('Fixture.dll', 'BsVm.Runtime.dll', 'vm-report.json', 'Fixture.runtimeconfig.json', 'Fixture.deps.json')) {
            if (-not (Test-Path -LiteralPath (Join-Path $protDir $f))) { $problems += ('missing ' + $f) }
        }
        if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
    }

    Invoke-Check 'A16' 'input file SHA-256 unchanged by the run' {
        $hashAfter = (Get-FileHash -LiteralPath $plainDll -Algorithm SHA256).Hash
        if ($hashAfter -eq $hashIn) { Ok } else { Bad 'input changed' }
    }

    Invoke-Check 'A17' 'deps.json lists BsVm.Runtime (spec 4 amendment)' {
        $p = Join-Path $protDir 'Fixture.deps.json'
        if (-not (Test-Path -LiteralPath $p)) { return Bad 'no deps.json in output' }
        if ([IO.File]::ReadAllText($p) -match 'BsVm\.Runtime') { Ok } else { Bad 'BsVm.Runtime not listed' }
    }

    Invoke-Check 'A18' 'report: every supported method is rewritten; summary counts match' {
        $rp = Join-Path $protDir 'vm-report.json'
        if (-not (Test-Path -LiteralPath $rp)) { return Bad 'no vm-report.json' }
        $rep = Get-Content -Raw -Encoding UTF8 -LiteralPath $rp | ConvertFrom-Json
        $rows = @($rep.methods)
        $want = @($script:Il.Methods.Keys | Where-Object { $_ -like 'Fixture.Scenarios::*' })
        $bad = @()
        foreach ($k in $want) {
            $name = $k -replace '^Fixture\.Scenarios::', ''
            $row = @($rows | Where-Object { $_.type -eq 'Fixture.Scenarios' -and $_.method -eq $name })
            if ($row.Count -ne 1) { $bad += ($name + ' row count ' + $row.Count); continue }
            if ($row[0].status -ne 'rewritten') { $bad += ($name + ' ' + $row[0].status) }
        }
        if ($rep.summary.rewritten -ne $want.Count) { $bad += ('summary.rewritten ' + $rep.summary.rewritten + ' want ' + $want.Count) }
        if ($bad.Count -eq 0) { Ok ('' + $want.Count + ' rows') } else { Bad ($bad -join '; ') }
    }

    # A whitelist entry that matches no method (a typo) is refused even when another entry matches.
    $vmBogus = New-VmFile (Join-Path $runDir 'vm_bogus.json') @('Fixture.Scenarios|*', 'Fixture.Scenarios|LocalsArg')
    Invoke-Check 'A19' 'whitelist entry that matches no method -> exit 65, the entry named on stderr, nothing written' {
        $a19out = New-Dir (Join-Path $runDir 'a19')
        $r = Invoke-Tool @($plainDll, $vmBogus, $a19out)
        $problems = @()
        if ($r.Code -ne 65) { $problems += ('exit ' + $r.Code + ' (want 65)') }
        if ($r.Err -notmatch 'matches no method: Fixture\.Scenarios :: LocalsArg') { $problems += 'stderr does not name the unmatched entry' }
        $n = @(Get-ChildItem -LiteralPath $a19out -Force).Count
        if ($n -ne 0) { $problems += ('wrote ' + $n + ' item(s)') }
        if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
    }

    # ---------- B: end to end ----------
    $ilProt = $null
    if (Test-Path -LiteralPath $protDll) {
        try { $ilProt = Get-IlReport $protDll } catch { $ilProt = $null }
    }

    Invoke-Check 'B01' 'protected run: exit 0 and output identical to the plain run (all scenarios)' {
        if (-not (Test-Path -LiteralPath $protDll)) { return Bad 'no protected output (A15 failed)' }
        $r = Invoke-Proc 'dotnet' @($protDll)
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
        if ((Norm $r.Out) -eq $script:PlainOut) { Ok } else { Bad 'stdout differs from plain' }
    }

    Invoke-Check 'B02' 'protected run is deterministic (two runs identical)' {
        if (-not (Test-Path -LiteralPath $protDll)) { return Bad 'no protected output' }
        $a = Norm (Invoke-Proc 'dotnet' @($protDll)).Out
        $b = Norm (Invoke-Proc 'dotnet' @($protDll)).Out
        if ($a -eq $b -and $a.Length -gt 0) { Ok } else { Bad 'runs differ or no output' }
    }

    Invoke-Check 'B03' 'every supported body is stub-only (opcodes within the stub set, spec 8.5)' {
        if ($null -eq $ilProt) { return Bad 'no protected IL report' }
        $bad = @()
        $keys = @($ilProt.Methods.Keys | Where-Object { $_ -like 'Fixture.Scenarios::*' })
        foreach ($k in $keys) {
            $m = $ilProt.Methods[$k]
            if (@($m.Ops | Where-Object { $_ -eq 'call' }).Count -eq 0) { $bad += ($k + ' no call'); continue }
            foreach ($op in $m.Ops) {
                $okOp = $false
                foreach ($pat in $stubOps) { if ($op -match $pat) { $okOp = $true; break } }
                if (-not $okOp) { $bad += ($k + ' ' + $op); break }
            }
        }
        $wantCount = @($script:Il.Methods.Keys | Where-Object { $_ -like 'Fixture.Scenarios::*' }).Count
        if ($keys.Count -ne $wantCount) { $bad += ('count ' + $keys.Count + ' want ' + $wantCount) }
        if ($bad.Count -eq 0) { Ok ('' + $keys.Count + ' bodies') } else { Bad ($bad -join '; ') }
    }

    Invoke-Check 'B04' 'unselected methods unchanged (same opcodes as plain, spec 5 step 8)' {
        if ($null -eq $ilProt) { return Bad 'no protected IL report' }
        $diff = @()
        foreach ($k in $script:Il.Methods.Keys) {
            if ($k -like 'Fixture.Scenarios::*') { continue }
            $pm = $ilProt.Methods[$k]
            if ($null -eq $pm) { $diff += ('missing ' + $k); continue }
            if (($script:Il.Methods[$k].Ops -join ' ') -ne ($pm.Ops -join ' ')) { $diff += $k }
        }
        if ($diff.Count -eq 0) { Ok } else { Bad ($diff -join '; ') }
    }

    Invoke-Check 'B05' 'runtime library and runtime config are present in the output' {
        $p = Join-Path $protDir 'BsVm.Runtime.dll'
        if ((Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p).Length -gt 0) -and (Test-Path -LiteralPath (Join-Path $protDir 'Fixture.runtimeconfig.json'))) { Ok } else { Bad 'missing' }
    }

    Invoke-Check 'B06' 'bench result on protected build equals plain (differential)' {
        if (-not (Test-Path -LiteralPath $protDll)) { return Bad 'no protected output' }
        $a = Invoke-Proc 'dotnet' @($plainDll, '--bench', '200000')
        $b = Invoke-Proc 'dotnet' @($protDll, '--bench', '200000')
        $ra = if ($a.Out -match 'result=(\d+)') { $matches[1] } else { 'none' }
        $rb = if ($b.Out -match 'result=(\d+)') { $matches[1] } else { 'none' }
        if ($b.Code -eq 0 -and $ra -eq $rb -and $ra -ne 'none') { Ok ('result ' + $ra) } else { Bad ('plain ' + $ra + ' protected ' + $rb + ' exit ' + $b.Code) }
    }

    # ---------- C: refusals ----------
    Invoke-Check 'C01' ('all ' + $excluded.Count + ' excluded constructs refused: exit 65, nothing written') {
        $problems = @()
        $i = 0
        foreach ($e in $excluded) {
            $i++
            $vm = New-VmFile (Join-Path $runDir ('c01_' + $i + '.json')) @(($e[0] + '|' + $e[1]))
            $od = Ensure-Dir (Join-Path $runDir ('c01_' + $i))
            Get-ChildItem -LiteralPath $od -Force | Remove-Item -Recurse -Force
            $r = Invoke-Tool @($plainDll, $vm, $od)
            $n = @(Get-ChildItem -LiteralPath $od -Force).Count
            if ($r.Code -ne 65 -or $n -ne 0) { $problems += ($e[0] + '::' + $e[1] + ' exit ' + $r.Code + ' items ' + $n) }
        }
        if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
    }

    Invoke-Check 'C02' 'tampered blob is refused at run time (VmRefusedException or non-zero exit)' {
        if (-not (Test-Path -LiteralPath $protDll)) { return Bad 'no protected output (A15 failed)' }
        $tDir = New-Dir (Join-Path $runDir 'tamper')
        Copy-Item -Path (Join-Path $protDir '*') -Destination $tDir -Recurse
        $tDll = Join-Path $tDir 'Fixture.dll'
        $bytes = [IO.File]::ReadAllBytes($tDll)
        $hay = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
        $pos = $hay.IndexOf('BSVM', [StringComparison]::Ordinal)
        if ($pos -lt 0) { return Bad 'no BSVM blob magic found in the output' }
        $bytes[$pos + 4] = [byte]($bytes[$pos + 4] -bxor 0xFF)
        [IO.File]::WriteAllBytes($tDll, $bytes)
        $r = Invoke-Proc 'dotnet' @($tDll)
        $refused = (($r.Code -ne 0) -or (($r.Out + $r.Err) -match 'VmRefusedException'))
        if ($refused -and ((Norm $r.Out) -ne $script:PlainOut)) { Ok } else { Bad ('exit ' + $r.Code + ', output matches plain or no refusal') }
    }

    # ---------- I: D13 narrow rule (ToString, GetHashCode, Equals(object) on a primitive through an address) ----------
    # Positive cases: Fixture.Primitives (LocalAndArg, Hashes, Equality, InstanceField, ArrayElem).
    # Negative cases: CompareOnly (CompareTo) and EqualsInt (Equals(int)) must stay ADDR (spec section 9, D13).
    $primMethods = @('LocalAndArg', 'Hashes', 'Equality', 'InstanceField', 'ArrayElem')
    $primSpecs   = @($primMethods | ForEach-Object { 'Fixture.Primitives|' + $_ })
    $vmPrim      = New-VmFile (Join-Path $runDir 'vm_prim.json') $primSpecs
    $vmCmp       = New-VmFile (Join-Path $runDir 'vm_cmp.json') @('Fixture.Primitives|CompareOnly', 'Fixture.Primitives|EqualsInt')
    $iDir        = New-Dir (Join-Path $runDir 'i01')
    $iDll        = Join-Path $iDir 'Fixture.dll'

    Invoke-Check 'I01' 'D13 narrow rule: the five Primitives methods are rewritten (exit 0, every row rewritten)' {
        $r = Invoke-Tool @($plainDll, $vmPrim, $iDir)
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
        $rep = Get-Content -LiteralPath (Join-Path $iDir 'vm-report.json') -Raw | ConvertFrom-Json
        $rows = @($rep.methods)
        $notRewritten = @($rows | Where-Object { $_.status -ne 'rewritten' })
        if ($rows.Count -eq 5 -and $notRewritten.Count -eq 0 -and [int]$rep.summary.rewritten -eq 5) { Ok }
        else { Bad ('rows ' + $rows.Count + ', not rewritten ' + $notRewritten.Count) }
    }

    Invoke-Check 'I02' 'D13 narrow rule: the protected Primitives build runs and its output equals the plain run' {
        if (-not (Test-Path -LiteralPath $iDll)) { return Bad 'no output (I01 failed)' }
        $r = Invoke-Proc 'dotnet' @($iDll)
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
        if ((Norm $r.Out) -eq $script:PlainOut) { Ok } else { Bad 'stdout differs from plain' }
    }

    Invoke-Check 'I03' 'D13 narrow rule: each rewritten Primitives body is stub-only (no address opcode left)' {
        if (-not (Test-Path -LiteralPath $iDll)) { return Bad 'no output (I01 failed)' }
        $il = Get-IlReport $iDll
        $bad = @()
        foreach ($pm in $primMethods) {
            $keys = @($il.Methods.Keys | Where-Object { $_ -like ('Fixture.Primitives::' + $pm + '*') })
            if ($keys.Count -ne 1) { $bad += ($pm + ' found ' + $keys.Count + ' times'); continue }
            $ops = @($il.Methods[$keys[0]].Ops)
            if (@($ops | Where-Object { $_ -eq 'call' }).Count -eq 0) { $bad += ($pm + ' no call'); continue }
            foreach ($op in $ops) {
                $okOp = $false
                foreach ($pat in $stubOps) { if ($op -match $pat) { $okOp = $true; break } }
                if (-not $okOp) { $bad += ($pm + ' ' + $op); break }
            }
        }
        if ($bad.Count -eq 0) { Ok } else { Bad ($bad -join '; ') }
    }

    Invoke-Check 'I04' 'D13 narrow rule: CompareTo and Equals(int) report ADDR (report-only: both excluded, reason ADDR)' {
        $rDir = New-Dir (Join-Path $runDir 'i04')
        $r = Invoke-Tool @($plainDll, $vmCmp, $rDir, '--report-only')
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code) }
        $rep = Get-Content -LiteralPath (Join-Path $rDir 'vm-report.json') -Raw | ConvertFrom-Json
        $rows = @($rep.methods)
        $ok = ($rows.Count -eq 2) -and (@($rows | Where-Object { $_.status -eq 'excluded' -and $_.reason -eq 'ADDR' }).Count -eq 2)
        if ($ok) { Ok } else { Bad ('rows ' + (@($rows | ForEach-Object { $_.method + '=' + $_.status + '/' + $_.reason }) -join ', ')) }
    }

    Invoke-Refusal 'I05' 'D13 narrow rule: a normal run with those two methods exits 65 and writes nothing' $plainDll $vmCmp (New-Dir (Join-Path $runDir 'i05')) 65 $true

    # ---------- I (cont.): ldvirtftn on generic methods (Fixture.Dispatch; spec 15.7) ----------
    $dispSpecs = @('Fixture.Dispatch|GenericVirtual', 'Fixture.Dispatch|GenericInterface')
    $vmDisp    = New-VmFile (Join-Path $runDir 'vm_dispatch.json') $dispSpecs
    $dispDir   = New-Dir (Join-Path $runDir 'i06')
    $dispDll   = Join-Path $dispDir 'Fixture.dll'

    Invoke-Check 'I06' 'generic ldvirtftn: both Dispatch methods are rewritten (exit 0, every row rewritten)' {
        $r = Invoke-Tool @($plainDll, $vmDisp, $dispDir)
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
        $rep = Get-Content -LiteralPath (Join-Path $dispDir 'vm-report.json') -Raw | ConvertFrom-Json
        $rows = @($rep.methods)
        $notRewritten = @($rows | Where-Object { $_.status -ne 'rewritten' })
        if ($rows.Count -eq 2 -and $notRewritten.Count -eq 0) { Ok }
        else { Bad ('rows ' + $rows.Count + ', not rewritten ' + $notRewritten.Count) }
    }

    Invoke-Check 'I07' 'generic ldvirtftn: the protected build prints the same lines as the plain run' {
        if (-not (Test-Path -LiteralPath $dispDll)) { return Bad 'no output (I06 failed)' }
        $r = Invoke-Proc 'dotnet' @($dispDll)
        if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
        if ((Norm $r.Out) -eq $script:PlainOut) { Ok } else { Bad 'stdout differs from plain' }
    }

    # ---------- D: Avalonia (needs -RunUi) ----------
    if (-not $RunUi) {
        Skip-Check 'D01' 'ComplexDemo plain build exists' 'needs -RunUi (real mouse input)'
        Skip-Check 'D02' 'ComplexDemo protected with 4A (RelayCommand, CustomerModel)' 'needs -RunUi (real mouse input)'
        Skip-Check 'D03' 'UI checks on the plain ComplexDemo: 23 of 23' 'needs -RunUi (real mouse input)'
        Skip-Check 'D04' 'UI checks on the 4A-protected ComplexDemo: 23 of 23' 'needs -RunUi (real mouse input)'
    } else {
        Invoke-Check 'D01' 'ComplexDemo plain build exists' {
            if (Test-Path -LiteralPath (Join-Path $complexBin 'ComplexDemo.dll')) { Ok } else { Bad 'build tests\dotnet8_complex first (run_test.ps1)' }
        }

        $dDir = Join-Path $runDir 'complex_4a'
        $vmD = New-VmFile (Join-Path $runDir 'vm_complex.json') @('ComplexDemo.RelayCommand|*', 'ComplexDemo.CustomerModel|*')
        Invoke-Check 'D02' 'ComplexDemo protected with 4A (RelayCommand, CustomerModel): exit 0' {
            if (-not (Test-Path -LiteralPath (Join-Path $complexBin 'ComplexDemo.dll'))) { return Bad 'no plain build' }
            $r = Invoke-Tool @((Join-Path $complexBin 'ComplexDemo.dll'), $vmD, (New-Dir $dDir))
            if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
            # copy the rest of the app folder (Avalonia DLLs, native libs, ComplexDemo.exe); the three files 4A writes are excluded
            Get-ChildItem -LiteralPath $complexBin -File | Where-Object { $_.Name -notin @('ComplexDemo.dll', 'ComplexDemo.runtimeconfig.json', 'ComplexDemo.deps.json') } | Copy-Item -Destination $dDir
            Get-ChildItem -LiteralPath $complexBin -Directory | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $dDir -Recurse }
            Ok
        }

        Invoke-Check 'D03' 'UI checks on the plain ComplexDemo: 23 of 23' {
            $ui = Join-Path $runDir 'complex_ui_plain'
            Ensure-Dir $ui | Out-Null
            $r = Invoke-Proc 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uiTest, '-ExePath', (Join-Path $complexBin 'ComplexDemo.exe'), '-OutDir', $ui, '-Label', 'plain') 900000
            $s = Parse-UiSummary $r.Out
            if ($null -ne $s -and $s.Verdict -eq 'PASS' -and $s.Pass -eq 23 -and $s.Fail -eq 0) { Ok ('' + $s.Pass + ' passed') } else { Bad ('exit ' + $r.Code + ' ' + $(if ($null -ne $s) { $s.Pass.ToString() + ' passed, ' + $s.Fail + ' failed' } else { 'no SUMMARY line' })) }
        }

        Invoke-Check 'D04' 'UI checks on the 4A-protected ComplexDemo: 23 of 23' {
            if (-not (Test-Path -LiteralPath (Join-Path $dDir 'ComplexDemo.dll'))) { return Bad 'no protected build (D02 failed)' }
            $ui = Join-Path $runDir 'complex_ui_vm'
            Ensure-Dir $ui | Out-Null
            $r = Invoke-Proc 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uiTest, '-ExePath', (Join-Path $dDir 'ComplexDemo.exe'), '-OutDir', $ui, '-Label', 'vm4a') 900000
            $s = Parse-UiSummary $r.Out
            if ($null -ne $s -and $s.Verdict -eq 'PASS' -and $s.Pass -eq 23 -and $s.Fail -eq 0) { Ok ('' + $s.Pass + ' passed') } else { Bad ('exit ' + $r.Code + ' ' + $(if ($null -ne $s) { $s.Pass.ToString() + ' passed, ' + $s.Fail + ' failed' } else { 'no SUMMARY line' })) }
        }
    }

    # ---------- E: timing (INFO unless -PerfMaxRatio) ----------
    try {
        $tp = @(); $tq = @()
        for ($i = 0; $i -lt 3; $i++) {
            $a = Invoke-Proc 'dotnet' @($plainDll, '--bench', [string]$BenchN)
            $b = Invoke-Proc 'dotnet' @($protDll, '--bench', [string]$BenchN)
            if ($a.Out -match 'ms=([0-9.]+)') { $tp += [double]$matches[1] }
            if ($b.Out -match 'ms=([0-9.]+)') { $tq += [double]$matches[1] }
        }
        if ($tp.Count -eq 0 -or $tq.Count -eq 0) {
            Add-Result 'E01' 'FAIL' 'HotLoop timing, plain vs protected' 'no BENCH line'
        } else {
            $ratio = ([double](($tq | Measure-Object -Minimum).Minimum)) / ([double](($tp | Measure-Object -Minimum).Minimum))
            $detail = ('plain ' + (($tp | Measure-Object -Minimum).Minimum) + ' ms, protected ' + (($tq | Measure-Object -Minimum).Minimum) + ' ms, ratio ' + [math]::Round($ratio, 2))
            if ($PerfMaxRatio -gt 0) {
                if ($ratio -le $PerfMaxRatio) { Add-Result 'E01' 'PASS' 'HotLoop timing within -PerfMaxRatio' $detail }
                else { Add-Result 'E01' 'FAIL' 'HotLoop timing within -PerfMaxRatio' $detail }
            } else {
                Info-Line 'E01' 'HotLoop timing (no threshold: spec D12 open)' $detail
            }
        }
    } catch {
        Add-Result 'E01' 'FAIL' 'HotLoop timing' ('exception: ' + $_.Exception.Message)
    }

    # ---------- F: coverage report ----------
    $fDir = New-Dir (Join-Path $runDir 'report_only')
    $vmF = New-VmFile (Join-Path $runDir 'vm_all.json') (@('Fixture.Scenarios|*') + (Excluded-Specs))
    Invoke-Check 'F01' 'report-only: exit 0, no DLL, reason code per method as expected' {
        $r = Invoke-Tool @($plainDll, $vmF, $fDir, '--report-only')
        $problems = @()
        if ($r.Code -ne 0) { $problems += ('exit ' + $r.Code + ' ' + $r.Err) }
        if (Test-Path -LiteralPath (Join-Path $fDir 'Fixture.dll')) { $problems += 'wrote a DLL' }
        $rp = Join-Path $fDir 'vm-report.json'
        if (-not (Test-Path -LiteralPath $rp)) { return Bad 'no vm-report.json' }
        $rows = @((Get-Content -Raw -Encoding UTF8 -LiteralPath $rp | ConvertFrom-Json).methods)
        foreach ($row in @($rows | Where-Object { $_.type -eq 'Fixture.Scenarios' })) {
            if ($row.status -ne 'eligible') { $problems += ($row.method + ' ' + $row.status) }
        }
        foreach ($e in $excluded) {
            $row = @($rows | Where-Object { $_.type -eq $e[0] -and $_.method -eq $e[1] })
            if ($row.Count -ne 1) { $problems += ($e[0] + '::' + $e[1] + ' row count ' + $row.Count); continue }
            if ($row[0].status -ne 'excluded' -or $row[0].reason -ne $e[2]) { $problems += ($e[1] + ' ' + $row[0].status + '/' + $row[0].reason + ' want excluded/' + $e[2]) }
        }
        if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
    }

    Invoke-Check 'F02' 'report-only summary counts match the rows' {
        $rp = Join-Path $fDir 'vm-report.json'
        if (-not (Test-Path -LiteralPath $rp)) { return Bad 'no vm-report.json (F01 failed)' }
        $rep = Get-Content -Raw -Encoding UTF8 -LiteralPath $rp | ConvertFrom-Json
        $rows = @($rep.methods)
        $elig = @($rows | Where-Object { $_.status -eq 'eligible' }).Count
        $exc  = @($rows | Where-Object { $_.status -eq 'excluded' }).Count
        if ($rep.summary.selected -eq $rows.Count -and $rep.summary.eligible -eq $elig -and $rep.summary.excluded -eq $exc) { Ok ('selected ' + $rows.Count) } else { Bad ('summary ' + ($rep.summary | ConvertTo-Json -Compress)) }
    }

    Skip-Check 'F03' 'coverage on the target program (.NET 8)' 'target program not received yet (CLAUDE.md, 2026-12-20)'

    # ---------- G: static ----------
    if (-not (Test-Path -LiteralPath $protDll)) {
        Skip-Check 'G01' 'literal not in plaintext in the protected output' 'no protected output (A15 failed)'
        Skip-Check 'G02' 'UTF-16 residue of the literal (INFO)' 'no protected output (A15 failed)'
    } else {
        # Only the ASCII form is searched: .NET keeps user strings as UTF-16, so the ASCII form is
        # never in a plain build either. The BSVM check makes a do-nothing tool fail this line.
        # The UTF-16 residue is reported by G02 (known limit, spec section 12).
        Invoke-Check 'G01' 'literal not in plaintext (ASCII) in any protected .dll, and a blob exists' {
            if (-not (Test-Bytes $protDll 'BSVM' 'ascii')) { return Bad 'no BSVM blob in Fixture.dll (nothing protected)' }
            $hits = @(Get-ChildItem -LiteralPath $protDir -File -Filter '*.dll' | Where-Object { Test-Bytes $_.FullName 'STR_ALPHA_7731' 'ascii' } | ForEach-Object { $_.Name })
            if ($hits.Count -eq 0) { Ok } else { Bad ('found in ' + ($hits -join ', ')) }
        }
        $res = Test-Bytes $protDll 'STR_ALPHA_7731' 'utf16'
        if ($res) { Info-Line 'G02' 'UTF-16 copy of the literal remains in the metadata heap (known limit, spec 12)' 'present' } else { Info-Line 'G02' 'UTF-16 copy of the literal remains in the metadata heap (known limit, spec 12)' 'absent' }
    }

    # ---------- X: XAML-generated and compiler-generated members (spec 7, reasons XAML and CGEN; 2026-12-30) ----------
    $cdPlainDll = Join-Path $complexBin 'ComplexDemo.dll'
    if (-not (Test-Path -LiteralPath $cdPlainDll)) {
        Skip-Check 'X01' 'report-only on ComplexDemo: XAML members -> XAML, compiler-generated -> CGEN, user members eligible' 'ComplexDemo plain build missing (run tests\dotnet8_complex\run_test.ps1 first)'
        Skip-Check 'X02' 'a whitelisted XAML member is refused in rewrite mode (exit 65, "(XAML)" on stderr, nothing written)' 'ComplexDemo plain build missing'
    } else {
        # type, method, expected: XAML / CGEN (excluded with that reason) or eligible (no reason)
        $xCases = @(
            @('ComplexDemo.App', '!XamlIlPopulate', 'XAML'),
            @('ComplexDemo.App', '!XamlIlPopulateTrampoline', 'XAML'),
            @('ComplexDemo.DetailsWindow', '!XamlIlPopulate', 'XAML'),
            @('ComplexDemo.DetailsWindow', '!XamlIlPopulateTrampoline', 'XAML'),
            @('ComplexDemo.MainWindow', '!XamlIlPopulate', 'XAML'),
            @('ComplexDemo.MainWindow', '!XamlIlPopulateTrampoline', 'XAML'),
            @('ComplexDemo.MainWindow+DynamicSetters_1', 'DynamicSetter_1', 'XAML'),
            @('ComplexDemo.Program+<>c', '<Main>b__0_0', 'CGEN'),
            @('ComplexDemo.MainWindow', 'OnOpened', 'eligible'),
            @('ComplexDemo.MainWindow', 'InitializeComponent', 'eligible'),
            @('ComplexDemo.CustomerModel', 'get_Name', 'eligible')
        )
        $xSpecs = @($xCases | ForEach-Object { $_[0] + '|' + $_[1] })
        $xDir = New-Dir (Join-Path $runDir 'xaml_report')
        $vmX = New-VmFile (Join-Path $runDir 'vm_xaml.json') $xSpecs
        Invoke-Check 'X01' 'report-only on ComplexDemo: 7 XAML members -> XAML, <>c lambda -> CGEN, user members eligible' {
            $r = Invoke-Tool @($cdPlainDll, $vmX, $xDir, '--report-only')
            if ($r.Code -ne 0) { return Bad ('exit ' + $r.Code + ' ' + $r.Err) }
            $rp = Join-Path $xDir 'vm-report.json'
            if (-not (Test-Path -LiteralPath $rp)) { return Bad 'no vm-report.json' }
            $rows = @((Get-Content -Raw -Encoding UTF8 -LiteralPath $rp | ConvertFrom-Json).methods)
            $problems = @()
            foreach ($c in $xCases) {
                $label = $c[0] + '|' + $c[1]
                $row = @($rows | Where-Object { $_.type -ceq $c[0] -and $_.method -ceq $c[1] })
                if ($row.Count -ne 1) { $problems += ($label + ' rows ' + $row.Count); continue }
                if ($c[2] -eq 'eligible') {
                    if ($row[0].status -ne 'eligible') { $problems += ($label + ' is ' + $row[0].status + '/' + $row[0].reason + ', want eligible') }
                } elseif ($row[0].status -ne 'excluded' -or $row[0].reason -ne $c[2]) {
                    $problems += ($label + ' is ' + $row[0].status + '/' + $row[0].reason + ', want excluded/' + $c[2])
                }
            }
            if ($problems.Count -eq 0) { Ok ($xCases.Count.ToString() + ' rows as expected') } else { Bad ($problems -join '; ') }
        }
        Invoke-Check 'X02' 'a whitelisted XAML member is refused in rewrite mode: exit 65, "(XAML)" on stderr, no DLL written' {
            $vmX2 = New-VmFile (Join-Path $runDir 'vm_xaml_refuse.json') @('ComplexDemo.MainWindow|!XamlIlPopulate')
            $od = New-Dir (Join-Path $runDir 'xaml_refuse')   # 4A exits 73 when the output folder does not exist (spec 4)
            $r = Invoke-Tool @($cdPlainDll, $vmX2, $od)
            $problems = @()
            if ($r.Code -ne 65) { $problems += ('exit ' + $r.Code + ' (want 65)') }
            if ($r.Err -notmatch '\(XAML\)') { $problems += 'no (XAML) on stderr' }
            if (Test-Path -LiteralPath (Join-Path $od 'ComplexDemo.dll')) { $problems += 'wrote a DLL' }
            if ($problems.Count -eq 0) { Ok } else { Bad ($problems -join '; ') }
        }
    }

    # ---------- H: Defender (local) ----------
    if (-not (Test-Path -LiteralPath $mpCmd)) {
        Skip-Check 'H01' 'Defender scan of the protected output finds no threat' 'MpCmdRun.exe not found'
    } else {
        Invoke-Check 'H01' 'Defender scan of the protected output finds no threat (exit 0)' {
            if (-not (Test-Path -LiteralPath $protDir)) { return Bad 'no protected output' }
            $r = Invoke-Proc $mpCmd @('-Scan', '-ScanType', '3', '-File', $protDir, '-DisableRemediation') 900000
            if ($r.Code -eq 0) { Ok 'exit 0 (MpCmdRun: 2 = threat found)' } else { Bad ('MpCmdRun exit ' + $r.Code) }
        }
    }
}

# ================= summary =================

$nFail = @($script:Results | Where-Object { $_.Status -eq 'FAIL' }).Count
$nPass = @($script:Results | Where-Object { $_.Status -eq 'PASS' }).Count
$nNot  = @($script:Results | Where-Object { $_.Status -eq 'NOT RUN' }).Count
$nInfo = @($script:Results | Where-Object { $_.Status -eq 'INFO' }).Count
Write-Host ''
Write-Host ('PASS ' + $nPass + '  FAIL ' + $nFail + '  NOT RUN ' + $nNot + '  INFO ' + $nInfo)
if ($nFail -gt 0) { exit 1 }
if ($nNot -gt 0) { exit 3 }
exit 0
