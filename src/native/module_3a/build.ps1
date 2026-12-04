# build.ps1 - builds module_3a.exe (Module 3A, Windows x64 PE string protection).
# Toolchain: MinGW-w64 GCC 16.2 (WinLibs POSIX UCRT), see dependencies.md.
# Libraries: LIEF 1.0.0 built with LIEF_ASM=OFF (tools\LIEF-1.0.0\build-noasm\libLIEF.a),
#            Capstone 5.0.9 (tools\Capstone-5.0.9\build\libcapstone.a, CAPSTONE_STATIC).
# Usage:     powershell -ExecutionPolicy Bypass -File src\native\module_3a\build.ps1
$ErrorActionPreference = 'Stop'

$here = $PSScriptRoot
$root = (Resolve-Path (Join-Path $here '..\..\..')).Path
$lief = Join-Path $root 'tools\LIEF-1.0.0'
$cap = Join-Path $root 'tools\Capstone-5.0.9'
$libLief = Join-Path $lief 'build-noasm\libLIEF.a'
$libCap = Join-Path $cap 'build\libcapstone.a'
$out = Join-Path $here 'module_3a.exe'

foreach ($p in @($libLief, $libCap, (Join-Path $cap 'src\include\capstone\capstone.h'), (Join-Path $lief 'src\include'), (Join-Path $lief 'build-noasm\include'))) {
  if (-not (Test-Path $p)) { throw "missing dependency: $p" }
}

$obj = Join-Path $env:TEMP 'bs3a_obj'
New-Item -ItemType Directory -Force -Path $obj | Out-Null

function Invoke-Build-Step {
  param([string]$Tool, [string[]]$Args2)
  & $Tool @Args2
  if ($LASTEXITCODE -ne 0) { throw "step failed ($Tool, exit $LASTEXITCODE): $($Args2 -join ' ')" }
}

$cflags = @('-std=gnu11', '-O2', '-Wall', '-Wextra', '-DUNICODE', '-D_UNICODE', '-DCAPSTONE_STATIC', '-I', (Join-Path $cap 'src\include'))
$cxxflags = @('-std=c++17', '-O2', '-Wall', '-I', (Join-Path $lief 'src\include'), '-I', (Join-Path $lief 'build-noasm\include'))

$srcC = @('module_3a.c', 'pe_read.c', 'scan.c')
$objs = @()
foreach ($f in $srcC) {
  $o = Join-Path $obj ([IO.Path]::ChangeExtension($f, '.o'))
  Invoke-Build-Step 'gcc' ($cflags + @('-c', (Join-Path $here $f), '-o', $o))
  $objs += $o
}
$oCxx = Join-Path $obj 'bridge.o'
Invoke-Build-Step 'g++' ($cxxflags + @('-c', (Join-Path $here 'bridge.cpp'), '-o', $oCxx))
$objs += $oCxx

# Link order: static libs, then system libraries (spec 5.2 / summary: -lws2_32 -lbcrypt after libLIEF.a).
Invoke-Build-Step 'g++' (@('-static', '-municode', '-O2', '-o', $out) + $objs + @($libLief, $libCap, '-lws2_32', '-lbcrypt', '-limagehlp'))

Write-Output "built: $out"
