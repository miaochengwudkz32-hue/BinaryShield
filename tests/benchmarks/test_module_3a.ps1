<#
.SYNOPSIS
  Benchmark for Module 3A (PE string protection), STEP 2. Written before any feature code.

.DESCRIPTION
  Groups:
    G0  fixtures are valid. Needs no tool. Must PASS before A and B mean anything.
    A   module contract: exit codes and refusals. Needs module_3a.exe.
    B   end to end on protected output: runs the same, referenced secrets are gone
        from the file, structure is valid, only header / .rdata / new section change.
        Needs module_3a.exe.
  Every criterion prints PASS, FAIL or NOT RUN.

  Interface (confirmed 2026-11-20, spec section 3.1):
    module_3a.exe <input PE> <output PE>
    report written to <output PE>.report.json with keys:
      candidates, encoded, skipped (integers); excluded (array of file names)
    exit codes (spec section 8):
      0  ok
      64 usage, or input path equals output path
      65 input refused (not PE, .NET, signed, has TLS callbacks, not x64)
      66 input missing
      70 internal error or write failure
      73 output folder missing (the tool does not create it)
    Native libraries on the Avalonia exclusion list are copied unchanged and listed in "excluded".

  Script exit codes:
    0  all PASS
    1  any FAIL, or the fixtures could not be built (no compiler)
    3  fixtures PASS but module_3a.exe is not built (A and B are NOT RUN)

  Known limits:
    - "signed" means an embedded Authenticode signature only. Catalog-signed system
      files are not detected (accepted limitation, 2026-11-20).
    - TLS callbacks: the tool refuses any EXE or DLL with a TLS callback (spec 5.3, decision
      2026-11-20: callbacks run before the entry point, so the decode stub would be too late).
      The MinGW CRT adds two callbacks (__dyn_tls_init, __dyn_tls_dtor) to every gcc EXE, so the
      B group uses TEST-ONLY copies of sample_c.exe and sample_cpp.exe with the callback array
      pointer cleared (G0.15, folder fx_notls). The code and data are unchanged. The refusal itself
      is still tested with a real user callback (A8, tls_dll.dll).
  Not covered (known gaps):
    - a candidate that cannot be proven referenced (the compiler drops unused literals,
      so the fixture cannot keep one reliably)
    - two strings that overlap through tail merging
    - failure of the page-protection change, and a failed atomic write
    - a real x86 binary (a patched copy of an x64 fixture is used)
    - the real libSkiaSharp.dll (a copy of a test DLL with the same file name is used)

.PARAMETER Tool
  Path to module_3a.exe. Default: src\native\module_3a\module_3a.exe under the repository root.

.PARAMETER Compiler
  gcc (the only option, decision K, 2026-11-20): MinGW-w64 GCC 16.2 (WinLibs, installed).
#>
param(
    [string]$Tool = '',
    [ValidateSet('gcc')][string]$Compiler = 'gcc'
)

$ErrorActionPreference = 'Stop'
$script:Results = New-Object System.Collections.ArrayList
$script:CompilerOk = $false
$script:ToolPresent = $false
$script:CcPath = ''
$script:CxxPath = ''
$script:CscPath = ''

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ([string]::IsNullOrEmpty($Tool)) { $Tool = Join-Path $root 'src\native\module_3a\module_3a.exe' }
$fixDir = Join-Path $PSScriptRoot 'module_3a_fixture'
$srcDir = Join-Path $fixDir 'src'
$out    = Join-Path $fixDir 'out'
$fx     = Join-Path $out 'fx'
$prot   = Join-Path $out 'prot'
$refuse = Join-Path $out 'refuse'
$nat    = Join-Path $out 'native'
$protC  = Join-Path $prot 'sample_c.exe'
$fxNotls = Join-Path $out 'fx_notls'   # TLS-stripped test copies (G0.15); the B group's inputs
. (Join-Path $fixDir 'coff_check.ps1')   # Get-CoffHeader, New-InsertedBytes, Test-CoffPointer

$markerAscii = 'BS3A_SECRET_ASCII_0001'
$markerWide  = 'BS3A_SECRET_WIDE_0002'
$markerDll   = 'BS3A_SECRET_DLL_0004'
$markerCtor  = 'BS3A_SECRET_CTOR_0005'
$allMarkers  = @($markerAscii, $markerWide, $markerDll, $markerCtor)

if ($null -eq ('BsBytes' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class BsImageHlp {
    [DllImport("imagehlp.dll", CharSet = CharSet.Unicode)]
    public static extern int MapFileAndCheckSumW(string filename, out uint headerSum, out uint checkSum);
}
public static class BsBytes {
    public static int[] DiffOffsets(byte[] a, byte[] b, int max) {
        int n = Math.Min(a.Length, b.Length);
        var list = new List<int>();
        for (int i = 0; i < n && list.Count < max; i++) {
            if (a[i] != b[i]) list.Add(i);
        }
        return list.ToArray();
    }
}
'@
}

# ---------- result helpers ----------

function Add-Result([string]$Id, [string]$Status, [string]$Desc, [string]$Detail) {
    [void]$script:Results.Add([pscustomobject]@{ Id = $Id; Status = $Status })
    $line = ('{0,-8} {1,-7} {2}' -f $Status, $Id, $Desc)
    if ($Detail) { $line = $line + '  [' + $Detail + ']' }
    Write-Host $line
}

function Ok([string]$Detail = '') { return [pscustomobject]@{ Ok = $true; Detail = $Detail } }
function Bad([string]$Detail) { return [pscustomobject]@{ Ok = $false; Detail = $Detail } }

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

function Run-G0([string]$Id, [string]$Desc, [scriptblock]$Body) {
    if ($script:CompilerOk) { Invoke-Check $Id $Desc $Body } else { Skip-Check $Id $Desc 'no compiler available' }
}

function Tool-Check([string]$Id, [string]$Desc, [scriptblock]$Body) {
    if ($script:ToolPresent) { Invoke-Check $Id $Desc $Body } else { Skip-Check $Id $Desc 'module_3a.exe not built' }
}

function Short-Text([string]$Text) {
    if ($null -eq $Text) { return '' }
    $s = ($Text -replace '[\r\n]+', ' | ').Trim()
    if ($s.Length -gt 300) { return ($s.Substring(0, 300) + '...') }
    return $s
}

# ---------- process helper (no PowerShell stderr wrapping) ----------

function Invoke-Native([string]$Exe, [string[]]$Arguments, [string]$WorkDir = '', [int]$TimeoutMs = 120000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = (@($Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    if ($WorkDir -ne '') { $psi.WorkingDirectory = $WorkDir }
    $p = [System.Diagnostics.Process]::Start($psi)
    $ot = $p.StandardOutput.ReadToEndAsync()
    $et = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) {
        $p.Kill()
        return [pscustomobject]@{ Code = -999; Out = ''; Err = 'timeout' }
    }
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $ot.Result; Err = $et.Result }
}

# ---------- byte helpers ----------

function Get-Latin1([byte[]]$Bytes) { return [Text.Encoding]::GetEncoding(28591).GetString($Bytes) }

function Test-Marker([byte[]]$Bytes, [string]$Text, [string]$Enc) {
    if ($Enc -eq 'utf16') { $needle = [Text.Encoding]::Unicode.GetBytes($Text) }
    else { $needle = [Text.Encoding]::ASCII.GetBytes($Text) }
    $hay = Get-Latin1 $Bytes
    $nd = Get-Latin1 $needle
    return ($hay.IndexOf($nd, [StringComparison]::Ordinal) -ge 0)
}

# ---------- minimal PE reader (independent of the tool) ----------

function Get-Pe([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 0x100 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A) { throw "not an MZ file: $Path" }
    $e = [BitConverter]::ToInt32($b, 0x3C)
    if ($e -lt 0 -or ($e + 24) -gt $b.Length) { throw 'bad e_lfanew' }
    if (-not ($b[$e] -eq 0x50 -and $b[$e + 1] -eq 0x45 -and $b[$e + 2] -eq 0 -and $b[$e + 3] -eq 0)) { throw 'no PE signature' }
    $fh = $e + 4
    $opt = $fh + 20
    $optSize = [BitConverter]::ToUInt16($b, $fh + 16)
    $magic = [BitConverter]::ToUInt16($b, $opt)
    $is64 = ($magic -eq 0x20B)
    if ($is64) {
        $ddOff = $opt + 112
        $imageBase = [BitConverter]::ToUInt64($b, $opt + 24)
    } else {
        $ddOff = $opt + 96
        $imageBase = [uint64][BitConverter]::ToUInt32($b, $opt + 28)
    }
    $dirs = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt 16; $i++) {
        [void]$dirs.Add([pscustomobject]@{
            Rva  = [BitConverter]::ToUInt32($b, $ddOff + 8 * $i)
            Size = [BitConverter]::ToUInt32($b, $ddOff + 8 * $i + 4) })
    }
    $nsec = [BitConverter]::ToUInt16($b, $fh + 2)
    $secStart = $opt + $optSize
    $secs = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $nsec; $i++) {
        $o = $secStart + 40 * $i
        [void]$secs.Add([pscustomobject]@{
            Name     = [Text.Encoding]::ASCII.GetString($b, $o, 8).TrimEnd([char]0)
            VirtSize = [BitConverter]::ToUInt32($b, $o + 8)
            Va       = [BitConverter]::ToUInt32($b, $o + 12)
            RawSize  = [BitConverter]::ToUInt32($b, $o + 16)
            RawPtr   = [BitConverter]::ToUInt32($b, $o + 20) })
    }
    return [pscustomobject]@{
        Path          = $Path
        Bytes         = $b
        Machine       = [BitConverter]::ToUInt16($b, $fh)
        Is64          = $is64
        ImageBase     = $imageBase
        Entry         = [BitConverter]::ToUInt32($b, $opt + 16)
        SizeOfHeaders = [BitConverter]::ToUInt32($b, $opt + 60)
        CheckSum      = [BitConverter]::ToUInt32($b, $opt + 64)
        Dirs          = $dirs.ToArray()
        Sections      = $secs.ToArray()
    }
}

function Get-RvaOffset($Pe, [long]$Rva) {
    if ($Rva -lt [long]$Pe.SizeOfHeaders) { return $Rva }
    foreach ($s in $Pe.Sections) {
        $size = [Math]::Max([long]$s.VirtSize, [long]$s.RawSize)
        if ($Rva -ge [long]$s.Va -and $Rva -lt ([long]$s.Va + $size)) {
            return ($Rva - [long]$s.Va + [long]$s.RawPtr)
        }
    }
    return -1
}

function Get-ExportNames($Pe) {
    $names = New-Object System.Collections.ArrayList
    $d = $Pe.Dirs[0]
    if ($d.Size -eq 0) { return @() }
    $o = Get-RvaOffset $Pe ([long]$d.Rva)
    if ($o -lt 0) { return @() }
    $b = $Pe.Bytes
    $count = [BitConverter]::ToUInt32($b, [int]($o + 24))
    $namesOff = Get-RvaOffset $Pe ([long][BitConverter]::ToUInt32($b, [int]($o + 32)))
    for ($i = 0; $i -lt $count; $i++) {
        $no = Get-RvaOffset $Pe ([long][BitConverter]::ToUInt32($b, [int]($namesOff + 4 * $i)))
        $end = $no
        while ($b[$end] -ne 0) { $end++ }
        [void]$names.Add([Text.Encoding]::ASCII.GetString($b, [int]$no, [int]($end - $no)))
    }
    return $names.ToArray()
}

function Test-HasTlsCallbacks($Pe) {
    $d = $Pe.Dirs[9]
    if ($d.Size -eq 0) { return $false }
    $o = Get-RvaOffset $Pe ([long]$d.Rva)
    if ($o -lt 0) { return $false }
    $cbVa = [BitConverter]::ToUInt64($Pe.Bytes, [int]($o + 24))
    if ($cbVa -eq 0) { return $false }
    $cbOff = Get-RvaOffset $Pe ([long]($cbVa - $Pe.ImageBase))
    if ($cbOff -lt 0) { return $false }
    return ([BitConverter]::ToUInt64($Pe.Bytes, [int]$cbOff) -ne 0)
}

# PointerToSymbolTable of the COFF header (0 if the image has no COFF symbol table).
function Get-CoffPointer($Pe) {
    $e = [BitConverter]::ToInt32($Pe.Bytes, 0x3C)
    return [long][BitConverter]::ToUInt32($Pe.Bytes, $e + 4 + 8)
}

function Get-PeChecksumComputed([string]$Path) {
    [uint32]$h = 0
    [uint32]$c = 0
    $rc = [BsImageHlp]::MapFileAndCheckSumW($Path, [ref]$h, [ref]$c)
    if ($rc -ne 0) { throw "MapFileAndCheckSumW failed: $rc" }
    return $c
}

# ---------- fixture builds (gcc only) ----------

function Build-Fixture([string]$Kind, [string]$SrcName, [string]$OutName) {
    $src = Join-Path $srcDir $SrcName
    $dst = Join-Path $fx $OutName
    $exe = $script:CcPath
    $a = @('-O2', '-o', $dst)
    if ($Kind -eq 'cpp') { $exe = $script:CxxPath; $a += '-static' }
    if ($Kind -eq 'dll') { $a += @('-shared', '-static-libgcc') }
    $a += $src
    return (Invoke-Native $exe $a $fx)
}

# Test-only copy of an EXE with the TLS callback array pointer cleared: IMAGE_TLS_DIRECTORY64.AddressOfCallBacks
# is at offset 24 of the TLS directory. Needed because the MinGW CRT adds two TLS callbacks to every EXE and the
# tool refuses any TLS callback (spec 5.3). Code and data bytes are not changed.
function New-NoTlsCopy([string]$SrcExe, [string]$DstExe) {
    $pe = Get-Pe $SrcExe
    $dirOff = Get-RvaOffset $pe ([long]$pe.Dirs[9].Rva)
    if ($dirOff -lt 0) { throw "TLS directory not mapped in $SrcExe" }
    $b = $pe.Bytes
    for ($i = 0; $i -lt 8; $i++) { $b[$dirOff + 24 + $i] = 0 }
    [IO.File]::WriteAllBytes($DstExe, $b)
}

# ---------- refusal helper (A3 - A9) ----------

function Test-Refusal([string]$InPath, [string]$OutName) {
    $o = Join-Path $refuse $OutName
    if (Test-Path -LiteralPath $o) { Remove-Item -LiteralPath $o -Force }
    $r = Invoke-Native $Tool @($InPath, $o) '' 300000
    if ($r.Code -ne 65) { return (Bad "exit $($r.Code), expected 65") }
    if (Test-Path -LiteralPath $o) { return (Bad 'output was written for a refused input') }
    return (Ok)
}

# ---------- header ----------

Write-Host ("Module 3A benchmark  compiler={0}  tool={1}" -f $Compiler, $Tool)
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Force -Path $fx, $fxNotls, $prot, $refuse, $nat | Out-Null

# ---------- G0: fixtures ----------

Write-Host ''
Write-Host 'G0  fixtures'

Invoke-Check 'G0.01' ("compiler available ($Compiler)") {
    $gcc = Get-Command gcc.exe -ErrorAction SilentlyContinue
    $gxx = Get-Command g++.exe -ErrorAction SilentlyContinue
    if ($null -eq $gcc -or $null -eq $gxx) { $script:CompilerOk = $false; return (Bad 'gcc.exe / g++.exe not found on PATH') }
    $script:CcPath = $gcc.Source
    $script:CxxPath = $gxx.Source
    $script:CompilerOk = $true
    return (Ok $gcc.Source)
}

Invoke-Check 'G0.02' 'csc.exe (.NET Framework 4.x) available' {
    $c = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (Test-Path -LiteralPath $c) { $script:CscPath = $c; Ok $c } else { Bad 'csc.exe not found' }
}

Run-G0 'G0.03' 'sample_c builds' {
    $r = Build-Fixture 'exe' 'sample_c.c' 'sample_c.exe'
    if ($r.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $fx 'sample_c.exe'))) { Ok }
    else { Bad (Short-Text ($r.Out + ' ' + $r.Err)) }
}

Run-G0 'G0.04' 'sample_c runs: expected stdout and exit code 7' {
    $r = Invoke-Native (Join-Path $fx 'sample_c.exe') @()
    $want = "ascii:$markerAscii`nwide:$markerWide`n"
    $got = ($r.Out -replace "`r", '')
    if ($r.Code -ne 7) { Bad "exit code $($r.Code), expected 7" }
    elseif ($got -ne $want) { Bad ('stdout: ' + (Short-Text $got)) }
    else { Ok }
}

Run-G0 'G0.05' 'plain sample_c contains both secret markers (ASCII and UTF-16LE)' {
    $b = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_c.exe'))
    if (-not (Test-Marker $b $markerAscii 'ascii')) { Bad 'ASCII marker not found in plain build' }
    elseif (-not (Test-Marker $b $markerWide 'utf16')) { Bad 'UTF-16LE marker not found in plain build' }
    else { Ok }
}

Run-G0 'G0.06' 'sample_dll builds; exports bs3a_export_fn; plain DLL has its marker' {
    $r = Build-Fixture 'dll' 'sample_dll.c' 'sample_dll.dll'
    if ($r.Code -ne 0) { return (Bad (Short-Text ($r.Out + ' ' + $r.Err))) }
    $pe = Get-Pe (Join-Path $fx 'sample_dll.dll')
    if (-not ((Get-ExportNames $pe) -contains 'bs3a_export_fn')) { Bad 'export bs3a_export_fn missing' }
    elseif (-not (Test-Marker $pe.Bytes $markerDll 'ascii')) { Bad 'DLL marker not found in plain DLL' }
    else { Ok }
}

Run-G0 'G0.07' 'host_dll builds and loads the plain DLL (prints the DLL secret)' {
    $r = Build-Fixture 'exe' 'host_dll.c' 'host_dll.exe'
    if ($r.Code -ne 0) { return (Bad (Short-Text ($r.Out + ' ' + $r.Err))) }
    $h = Invoke-Native (Join-Path $fx 'host_dll.exe') @((Join-Path $fx 'sample_dll.dll'))
    if ($h.Code -ne 0) { Bad "host exit $($h.Code)" }
    elseif (($h.Out -replace "`r", '') -ne "dll:$markerDll`n") { Bad ('host stdout: ' + (Short-Text $h.Out)) }
    else { Ok }
}

Run-G0 'G0.08' 'sample_cpp builds and prints the static-constructor secret' {
    $r = Build-Fixture 'cpp' 'sample_cpp.cpp' 'sample_cpp.exe'
    if ($r.Code -ne 0) { return (Bad (Short-Text ($r.Out + ' ' + $r.Err))) }
    $x = Invoke-Native (Join-Path $fx 'sample_cpp.exe') @()
    $bytes = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_cpp.exe'))
    if ($x.Code -ne 0) { Bad "exit $($x.Code)" }
    elseif (($x.Out -replace "`r", '') -ne "ctor:$markerCtor`n") { Bad ('stdout: ' + (Short-Text $x.Out)) }
    elseif (-not (Test-Marker $bytes $markerCtor 'ascii')) { Bad 'ctor marker not in plain build: fixture would test nothing' }
    else { Ok }
}

Run-G0 'G0.09' 'tls_dll builds and has TLS callbacks (fixture for refusal A8)' {
    $r = Build-Fixture 'dll' 'tls_dll.c' 'tls_dll.dll'
    if ($r.Code -ne 0) { return (Bad (Short-Text ($r.Out + ' ' + $r.Err))) }
    if (Test-HasTlsCallbacks (Get-Pe (Join-Path $fx 'tls_dll.dll'))) { Ok } else { Bad 'no TLS callbacks in fixture' }
}

Invoke-Check 'G0.10' 'dotnet_app builds with csc and has a CLR header (fixture for refusal A6)' {
    if (-not $script:CscPath) { return (Bad 'csc.exe not located (G0.02)') }
    $dst = Join-Path $fx 'dotnet_app.exe'
    $r = Invoke-Native $script:CscPath @('/nologo', ('/out:' + $dst), (Join-Path $srcDir 'dotnet_app.cs'))
    if ($r.Code -ne 0) { return (Bad (Short-Text ($r.Out + ' ' + $r.Err))) }
    if ((Get-Pe $dst).Dirs[14].Size -gt 0) { Ok } else { Bad 'no CLR header' }
}

Invoke-Check 'G0.11' 'signed fixture: copy of an x64 exe with an EMBEDDED Authenticode signature (fixture for A7)' {
    # System files such as cmd.exe are catalog-signed: no signature table inside the PE, so they are not used.
    $cands = @(
        'C:\Program Files\dotnet\dotnet.exe',
        'C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\IDE\devenv.exe',
        'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
    )
    $src = $null
    foreach ($c in $cands) {
        if (-not (Test-Path -LiteralPath $c)) { continue }
        $pe = Get-Pe $c
        if ($pe.Machine -eq 0x8664 -and $pe.Dirs[4].Size -gt 0) { $src = $c; break }
    }
    if ($null -eq $src) { return (Bad 'no x64 exe with an embedded signature found in the candidate list') }
    Copy-Item -LiteralPath $src -Destination (Join-Path $fx 'signed_fixture.exe') -Force
    Ok (Split-Path -Leaf $src)
}

Run-G0 'G0.12' 'x86 fixture (sample_c with Machine patched to i386) (fixture for A9)' {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_c.exe'))
    $e = [BitConverter]::ToInt32($bytes, 0x3C)
    $bytes[$e + 4] = 0x4C
    $bytes[$e + 5] = 0x01
    $dst = Join-Path $fx 'x86_fixture.exe'
    [IO.File]::WriteAllBytes($dst, $bytes)
    $pe = Get-Pe $dst
    if ($pe.Machine -eq 0x14C) { Ok } else { Bad ('machine 0x{0:X4}' -f $pe.Machine) }
}

Run-G0 'G0.13' 'COFF helper rejects the known defect (5 bytes inserted at the symbol table, pointer not updated)' {
    $src = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_c.exe'))
    $e = [BitConverter]::ToInt32($src, 0x3C)
    $p = [int][BitConverter]::ToUInt32($src, $e + 4 + 8)
    $bad = New-InsertedBytes $src $p ([byte[]](0xE9, 0, 0, 0, 0))
    $r = Test-CoffPointer $src $bad
    if ($r.Ok) { Bad 'helper accepted the defective output (self-test failed)' }
    else { Ok ('defect detected: ' + $r.Detail) }
}

Run-G0 'G0.14' 'COFF helper accepts the correct fix (5 bytes inserted, pointer set to P+5)' {
    $src = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_c.exe'))
    $e = [BitConverter]::ToInt32($src, 0x3C)
    $p = [BitConverter]::ToUInt32($src, $e + 4 + 8)
    $good = New-InsertedBytes $src ([int]$p) ([byte[]](0xE9, 0, 0, 0, 0))
    [Array]::Copy([BitConverter]::GetBytes([uint32]($p + 5)), 0, $good, $e + 4 + 8, 4)
    $r = Test-CoffPointer $src $good
    if ($r.Ok) { Ok ('accepted: ' + $r.Detail) } else { Bad ('helper rejected the correct fix: ' + $r.Detail) }
}

Run-G0 'G0.15' 'TLS-stripped copies of sample_c and sample_cpp (CRT callbacks cleared; B-group input, see header)' {
    foreach ($n in @('sample_c.exe', 'sample_cpp.exe')) {
        if (-not (Test-HasTlsCallbacks (Get-Pe (Join-Path $fx $n)))) { return (Bad "$n has no TLS callbacks to clear") }
        New-NoTlsCopy (Join-Path $fx $n) (Join-Path $fxNotls $n)
        if (Test-HasTlsCallbacks (Get-Pe (Join-Path $fxNotls $n))) { return (Bad "$n still has TLS callbacks after clearing") }
    }
    $c = Invoke-Native (Join-Path $fxNotls 'sample_c.exe') @()
    $x = Invoke-Native (Join-Path $fxNotls 'sample_cpp.exe') @()
    if ($c.Code -ne 7 -or ($c.Out -replace "`r", '') -ne "ascii:$markerAscii`nwide:$markerWide`n") { return (Bad 'stripped sample_c changed behaviour') }
    if ($x.Code -ne 0 -or ($x.Out -replace "`r", '') -ne "ctor:$markerCtor`n") { return (Bad 'stripped sample_cpp changed behaviour') }
    if (-not (Test-Marker ([IO.File]::ReadAllBytes((Join-Path $fxNotls 'sample_cpp.exe'))) $markerCtor 'ascii')) { return (Bad 'ctor marker missing from stripped copy') }
    Ok 'same stdout and exit code as the CRT build'
}

$script:ToolPresent = Test-Path -LiteralPath $Tool

# ---------- A: module contract ----------

Write-Host ''
Write-Host ("A   module contract  (tool present: {0})" -f $script:ToolPresent)

Tool-Check 'A1' 'no arguments: exit 64' {
    $r = Invoke-Native $Tool @()
    if ($r.Code -eq 64) { Ok } else { Bad "exit $($r.Code), expected 64" }
}

Tool-Check 'A2' 'missing input: exit 66, no output written' {
    $i = Join-Path $refuse 'missing.exe'
    $o = Join-Path $refuse 'a2_out.exe'
    $r = Invoke-Native $Tool @($i, $o) '' 300000
    if ($r.Code -ne 66) { Bad "exit $($r.Code), expected 66" }
    elseif (Test-Path -LiteralPath $o) { Bad 'output was written' }
    else { Ok }
}

Tool-Check 'A3' 'text file as input (not PE): exit 65, no output written' {
    $t = Join-Path $refuse 'a3_not_pe.exe'
    Set-Content -LiteralPath $t -Value 'not a PE file' -Encoding ASCII
    Test-Refusal $t 'a3_out.exe'
}

Tool-Check 'A4' 'input path equals output path: exit 64, input unchanged' {
    $p = Join-Path $refuse 'a4_same.exe'
    Copy-Item -LiteralPath (Join-Path $fx 'sample_c.exe') -Destination $p -Force
    $before = (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash
    $r = Invoke-Native $Tool @($p, $p) '' 300000
    $after = (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash
    if ($r.Code -ne 64) { Bad "exit $($r.Code), expected 64" }
    elseif ($before -ne $after) { Bad 'input was modified' }
    else { Ok }
}

Tool-Check 'A5' 'output folder missing: exit 73, tool does not create it' {
    $o = Join-Path $refuse 'no_such_dir\a5_out.exe'
    $r = Invoke-Native $Tool @((Join-Path $fx 'sample_c.exe'), $o) '' 300000
    if ($r.Code -ne 73) { Bad "exit $($r.Code), expected 73" }
    elseif (Test-Path -LiteralPath (Join-Path $refuse 'no_such_dir')) { Bad 'tool created the folder' }
    else { Ok }
}

Tool-Check 'A6' '.NET assembly refused: exit 65, no output written' {
    Test-Refusal (Join-Path $fx 'dotnet_app.exe') 'a6_out.exe'
}

Tool-Check 'A7' 'signed PE refused: exit 65, no output written' {
    Test-Refusal (Join-Path $fx 'signed_fixture.exe') 'a7_out.exe'
}

Tool-Check 'A8' 'DLL with TLS callbacks refused: exit 65, no output written' {
    Test-Refusal (Join-Path $fx 'tls_dll.dll') 'a8_out.dll'
}

Tool-Check 'A9' 'x86 PE refused: exit 65, no output written' {
    Test-Refusal (Join-Path $fx 'x86_fixture.exe') 'a9_out.exe'
}

Tool-Check 'A10' 'native DLL on the Avalonia exclusion list: copied unchanged, listed in excluded' {
    $inDir = Join-Path $nat 'in'
    $outDir = Join-Path $nat 'out'
    New-Item -ItemType Directory -Force -Path $inDir, $outDir | Out-Null
    $i = Join-Path $inDir 'libSkiaSharp.dll'
    $o = Join-Path $outDir 'libSkiaSharp.dll'
    Copy-Item -LiteralPath (Join-Path $fx 'sample_dll.dll') -Destination $i -Force
    $r = Invoke-Native $Tool @($i, $o) '' 300000
    if ($r.Code -ne 0) { return (Bad "exit $($r.Code), expected 0") }
    if (-not (Test-Path -LiteralPath $o)) { return (Bad 'no output written') }
    $hi = (Get-FileHash -Algorithm SHA256 -LiteralPath $i).Hash
    $ho = (Get-FileHash -Algorithm SHA256 -LiteralPath $o).Hash
    if ($hi -ne $ho) { return (Bad 'output bytes differ from input') }
    $rep = $o + '.report.json'
    if (-not (Test-Path -LiteralPath $rep)) { return (Bad 'no report file') }
    $j = Get-Content -LiteralPath $rep -Raw | ConvertFrom-Json
    if (@($j.excluded) -contains 'libSkiaSharp.dll') { Ok 'bytes identical, listed in excluded' }
    else { Bad 'not listed in report.excluded' }
}

Tool-Check 'A11' 'COFF symbol table pointer past the end of the file: exit 65, no output, refused by the COFF bounds check' {
    # Uses the TLS-stripped copy so that the TLS rule cannot refuse the file first.
    $p = Join-Path $refuse 'a11_symptr.exe'
    $o = Join-Path $refuse 'a11_out.exe'
    Copy-Item -LiteralPath (Join-Path $fxNotls 'sample_c.exe') -Destination $p -Force
    $bytes = [IO.File]::ReadAllBytes($p)
    $e = [BitConverter]::ToInt32($bytes, 0x3C)
    # 0xFFFFFF00 written in decimal: PowerShell reads the hex literal as a signed int32 (-256) and [uint32] rejects it.
    [Array]::Copy([BitConverter]::GetBytes([uint32]4294967040), 0, $bytes, $e + 12, 4)   # COFF PointerToSymbolTable
    [IO.File]::WriteAllBytes($p, $bytes)
    $r = Invoke-Native $Tool @($p, $o) '' 300000
    if ($r.Code -ne 65) { return (Bad "exit $($r.Code), expected 65") }
    if (Test-Path -LiteralPath $o) { return (Bad 'output written') }
    if ([string]$r.Err -notmatch 'COFF') { return (Bad ('exit 65, but not from the COFF check: ' + (Short-Text $r.Err))) }
    Ok 'refused by the COFF table bounds check'
}

# ---------- B: end to end ----------

Write-Host ''
Write-Host ("B   end to end  (tool present: {0})" -f $script:ToolPresent)

Tool-Check 'B1' 'sample_c protected: exit 0, output and report written, report keys present' {
    $r = Invoke-Native $Tool @((Join-Path $fxNotls 'sample_c.exe'), $protC) '' 300000
    if ($r.Code -ne 0) { return (Bad ("exit $($r.Code): " + (Short-Text $r.Err))) }
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'no output file') }
    $rep = $protC + '.report.json'
    if (-not (Test-Path -LiteralPath $rep)) { return (Bad 'no report file') }
    $j = Get-Content -LiteralPath $rep -Raw | ConvertFrom-Json
    $names = @($j.PSObject.Properties.Name)
    $missing = @('candidates', 'encoded', 'skipped', 'excluded') | Where-Object { $names -notcontains $_ }
    if ($missing) { Bad ('report missing keys: ' + ($missing -join ', ')) }
    elseif ([int]$j.encoded -lt 2) { Bad "encoded=$($j.encoded), expected at least 2" }
    elseif ([int]$j.candidates -lt [int]$j.encoded) { Bad 'candidates < encoded' }
    else { Ok "encoded=$($j.encoded) candidates=$($j.candidates) skipped=$($j.skipped)" }
}

Tool-Check 'B2' 'referenced secrets (ASCII and UTF-16LE) absent from protected sample_c' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $b = [IO.File]::ReadAllBytes($protC)
    if (Test-Marker $b $markerAscii 'ascii') { Bad 'ASCII secret still present' }
    elseif (Test-Marker $b $markerWide 'utf16') { Bad 'UTF-16LE secret still present' }
    else { Ok }
}

Tool-Check 'B3' 'protected sample_c: same stdout and exit code as plain' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $p = Invoke-Native (Join-Path $fxNotls 'sample_c.exe') @()
    $q = Invoke-Native $protC @()
    if ($q.Code -ne $p.Code) { Bad "exit $($q.Code) vs plain $($p.Code)" }
    elseif (($q.Out -replace "`r", '') -ne ($p.Out -replace "`r", '')) { Bad ('stdout differs: ' + (Short-Text $q.Out)) }
    else { Ok "exit $($q.Code), stdout identical" }
}

Tool-Check 'B4' 'protected sample_c: x64, one new section, checksum recomputed' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $pp = Get-Pe (Join-Path $fxNotls 'sample_c.exe')
    $pq = Get-Pe $protC
    if ($pq.Machine -ne 0x8664) { Bad 'machine changed' }
    elseif ($pq.Sections.Count -ne ($pp.Sections.Count + 1)) { Bad "sections $($pq.Sections.Count), expected $($pp.Sections.Count + 1)" }
    else {
        $calc = Get-PeChecksumComputed $protC
        if ($calc -ne $pq.CheckSum) { Bad ('checksum header 0x{0:X8}, computed 0x{1:X8}' -f $pq.CheckSum, $calc) }
        else { Ok }
    }
}

# Layout expected (spec 5.2 step 11): [input body] [new section] [COFF symbol + string tables].
# In MinGW output the COFF tables are at the end of the input file, so appending a section moves them
# back by the section size. They must be byte-identical after the move (B10 checks the pointer).
Tool-Check 'B5' 'protected sample_c: only header and .rdata change in the body; new section appended; COFF tables moved, bytes identical' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $plainPath = Join-Path $fxNotls 'sample_c.exe'
    $ib = [IO.File]::ReadAllBytes($plainPath)
    $pp = Get-Pe $plainPath
    $pq = Get-Pe $protC
    $rd = $pp.Sections | Where-Object { $_.Name -eq '.rdata' } | Select-Object -First 1
    if ($null -eq $rd) { return (Bad 'plain build has no .rdata section') }
    if ($pq.Sections.Count -lt 1) { return (Bad 'protected file has no sections') }
    $ns = $pq.Sections[-1]
    $nsStart = [long]$ns.RawPtr
    $nsEnd = $nsStart + [long]$ns.RawSize
    $inPtr = Get-CoffPointer $pp
    $outPtr = Get-CoffPointer $pq
    $bodyLen = if ($inPtr -gt 0) { $inPtr } else { [long]$ib.Length }
    $tailLen = [long]$ib.Length - $bodyLen
    if ($nsStart -lt $bodyLen) { return (Bad 'new section overlaps the input body') }
    if ($outPtr -ne 0 -and $outPtr -ne $nsEnd) { return (Bad ('COFF table at 0x{0:X}, expected right after the new section (0x{1:X})' -f $outPtr, $nsEnd)) }
    if ($pq.Bytes.Length -ne ($nsEnd + $tailLen)) { return (Bad 'file length does not match body + new section + COFF tables') }
    if ($tailLen -gt 0) {
        $a = New-Object byte[] $tailLen
        $c = New-Object byte[] $tailLen
        [Array]::Copy($ib, $bodyLen, $a, 0, $tailLen)
        [Array]::Copy($pq.Bytes, $nsEnd, $c, 0, $tailLen)
        if (@([BsBytes]::DiffOffsets($a, $c, 1)).Count -gt 0) { return (Bad 'COFF symbol/string table bytes differ after the move') }
    }
    $ranges = @(
        @([long]0, [long]$pp.SizeOfHeaders),
        @([long]$rd.RawPtr, ([long]$rd.RawPtr + [long]$rd.RawSize))
    )
    $diffs = [BsBytes]::DiffOffsets($ib, $pq.Bytes, 100000000) | Where-Object { $_ -lt $bodyLen }
    $outside = New-Object System.Collections.ArrayList
    foreach ($d in $diffs) {
        $inside = $false
        foreach ($rg in $ranges) {
            if ($d -ge $rg[0] -and $d -lt $rg[1]) { $inside = $true; break }
        }
        if (-not $inside) { [void]$outside.Add($d) }
    }
    if ($outside.Count -gt 0) {
        Bad ("{0} body byte(s) changed outside header/.rdata; first at 0x{1:X}" -f $outside.Count, [int]$outside[0])
    } else {
        Ok ("{0} body byte(s) changed, all in header or .rdata; {1} COFF byte(s) moved intact" -f @($diffs).Count, $tailLen)
    }
}

Tool-Check 'B6' 'sample_dll (a DLL) refused: exit 65, no output written, input DLL unchanged (EXE-only template)' {
    $pDll = Join-Path $prot 'sample_dll.dll'
    if (Test-Path -LiteralPath $pDll) { Remove-Item -LiteralPath $pDll -Force }
    $inDll = Join-Path $fx 'sample_dll.dll'
    $before = (Get-FileHash -Algorithm SHA256 -LiteralPath $inDll).Hash
    $r = Invoke-Native $Tool @($inDll, $pDll) '' 300000
    $after = (Get-FileHash -Algorithm SHA256 -LiteralPath $inDll).Hash
    if ($r.Code -ne 65) { Bad "exit $($r.Code), expected 65" }
    elseif (Test-Path -LiteralPath $pDll) { Bad 'output was written for a DLL' }
    elseif ($before -ne $after) { Bad 'input DLL was modified' }
    else { Ok }
}

Tool-Check 'B7' 'protected sample_cpp (static-constructor string): secret absent, output identical' {
    $pCpp = Join-Path $prot 'sample_cpp.exe'
    $r = Invoke-Native $Tool @((Join-Path $fxNotls 'sample_cpp.exe'), $pCpp) '' 300000
    if ($r.Code -ne 0) { return (Bad "tool exit $($r.Code)") }
    $b = [IO.File]::ReadAllBytes($pCpp)
    if (Test-Marker $b $markerCtor 'ascii') { return (Bad 'constructor secret still present') }
    $x = Invoke-Native $pCpp @()
    if ($x.Code -ne 0) { Bad "exit $($x.Code)" }
    elseif (($x.Out -replace "`r", '') -ne "ctor:$markerCtor`n") { Bad ('stdout: ' + (Short-Text $x.Out)) }
    else { Ok }
}

Tool-Check 'B8' 'reports contain none of the secret markers (no plaintext in reports)' {
    $reps = @(
        (Join-Path $prot 'sample_c.exe.report.json'),
        (Join-Path $prot 'sample_cpp.exe.report.json')
    )
    $leak = New-Object System.Collections.ArrayList
    foreach ($rp in $reps) {
        if (-not (Test-Path -LiteralPath $rp)) { return (Bad ('missing report: ' + (Split-Path -Leaf $rp))) }
        $txt = [IO.File]::ReadAllText($rp)
        foreach ($m in $allMarkers) {
            if ($txt.Contains($m)) { [void]$leak.Add((Split-Path -Leaf $rp) + ':' + $m) }
        }
    }
    if ($leak.Count -gt 0) { Bad ('plaintext in report: ' + ($leak -join ', ')) } else { Ok }
}

Tool-Check 'B9' 'protected sample_c: entry point moved into the new section (stub injected)' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $pp = Get-Pe (Join-Path $fxNotls 'sample_c.exe')
    $pq = Get-Pe $protC
    $ns = $pq.Sections[-1]
    $entry = [long]$pq.Entry
    $lo = [long]$ns.Va
    $hi = $lo + [Math]::Max([long]$ns.VirtSize, [long]$ns.RawSize)
    if ($pq.Entry -eq $pp.Entry) { Bad 'entry point unchanged' }
    elseif ($entry -lt $lo -or $entry -ge $hi) { Bad ('entry 0x{0:X} not in last section {1} [0x{2:X}, 0x{3:X})' -f $entry, $ns.Name, $lo, $hi) }
    else { Ok ('entry 0x{0:X} in {1}' -f $entry, $ns.Name) }
}

Tool-Check 'B10' 'protected sample_c: COFF symbol table pointer corrected; symbol and string tables identical to input' {
    if (-not (Test-Path -LiteralPath $protC)) { return (Bad 'protected file missing (B1)') }
    $inBytes = [IO.File]::ReadAllBytes((Join-Path $fx 'sample_c.exe'))
    $outBytes = [IO.File]::ReadAllBytes($protC)
    Test-CoffPointer $inBytes $outBytes
}

# ---------- summary ----------

$passN = @($script:Results | Where-Object { $_.Status -eq 'PASS' }).Count
$failN = @($script:Results | Where-Object { $_.Status -eq 'FAIL' }).Count
$skipN = @($script:Results | Where-Object { $_.Status -eq 'NOT RUN' }).Count
Write-Host ''
Write-Host ("Summary: PASS {0}, FAIL {1}, NOT RUN {2}" -f $passN, $failN, $skipN)
if ($failN -gt 0 -or -not $script:CompilerOk) { Write-Host 'Result: FAIL (a check failed, or fixtures could not be built)'; exit 1 }
if (-not $script:ToolPresent) { Write-Host 'Result: fixtures PASS; module_3a.exe not built, A and B NOT RUN'; exit 3 }
Write-Host 'Result: PASS'
exit 0
