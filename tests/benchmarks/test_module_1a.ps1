# Module 1A 自动化验收测试
# 用法:  powershell -ExecutionPolicy Bypass -File tests\benchmarks\test_module_1a.ps1
# 退出码:  0 = 全部通过 | 1 = 有失败 | 2 = 缺样本 | 3 = 功能尚未构建
#
# 对照 README 的 4 条验收标准:
#   1. 解析测试 .dll 不崩溃
#   2. 输出是合法、可解析的 JSON
#   3. 输出至少包含一条字符串字面量
#   4. 所有 Avalonia 命名空间 skip = true
#   5. 所有 CompiledAvaloniaXaml 与 CompiledAvaloniaXaml.* 命名空间 skip = true（第二份样本 sample_xaml.dll）
#   6. 陷阱命名空间（AvaloniaApp、CompiledAvaloniaXamlHelper、MyApp.Avalonia）skip = false
#   D4-1..D4-5（2026-12-21，决定 D4，spec 第 10 节）：损坏的文件非零退出码、写出 JSON、isManaged 为 null；原生 PE 与托管程序保持退出码 0。
#   D4-7..D4-14（2026-12-21，用户确认）：项数少于 15，或可选头装不下 NumberOfRvaAndSizes 声明的全部项 → 65；项数为 15 与 32 位原生 PE 仍为原生（退出码 0）。
#   N1..N2（2026-12-23）：嵌套类型的 namespace 取外层类型的命名空间，skip 按它判断（样本 tests\test_files\sample_nested_src.cs，用 csc 编译到临时目录）。
#   P1..P4（2026-12-27，spec 第 12 节）：DLL 旁边的 PDB 损坏时，退出码 0，结果与没有 PDB 时相同（同一个 DLL，只改同名 PDB）。修复前：P1、P2、P4 失败，P3 通过。
#   P5..P7（2026-12-28，spec 第 12 节）：内嵌 PDB、同名 .pdb 是目录、同名 .pdb 没有读权限：退出码 0，结果与没有 PDB 时相同（比较 assemblies 与 summary，不比较 input）。修复前结果见 spec 第 12.3 节。

$here    = Split-Path -Parent $MyInvocation.MyCommand.Path
$root    = (Resolve-Path (Join-Path $here '..\..')).Path
$sample  = Join-Path $root 'tests\test_files\sample.dll'
$outJson = Join-Path $root 'tests\test_files\sample.output.json'
$tool    = Join-Path $root 'src\dotnet\module_1a\module_1a.exe'
$sampleXaml = Join-Path $root 'tests\test_files\sample_xaml.dll'
$xamlJson   = Join-Path $root 'tests\test_files\sample_xaml.output.json'

$results = @()
function Check($name, $cond, $detail = '') {
    $script:results += [pscustomobject]@{ Test = $name; Pass = [bool]$cond; Detail = $detail }
}

# --- 前置检查 ---
if (-not (Test-Path $sample)) {
    Write-Host "[缺样本] 找不到测试 .dll: $sample" -ForegroundColor Red
    exit 2
}
if (-not (Test-Path $tool)) {
    Write-Host "[待构建] 找不到功能程序: $tool" -ForegroundColor Yellow
    Write-Host "这是预期的 —— 按工作流，测试先于功能编写。" -ForegroundColor Yellow
    Write-Host "构建 Module 1A 后，重跑本脚本即可验收。" -ForegroundColor Yellow
    exit 3
}

# --- 运行被测工具 ---
if (Test-Path $outJson) { Remove-Item $outJson -Force }
& $tool $sample $outJson
$toolExit = $LASTEXITCODE

# 标准 1: 不崩溃（退出码 0 且产出了 JSON 文件）
Check '1. 解析测试 .dll 不崩溃' (($toolExit -eq 0) -and (Test-Path $outJson)) "工具退出码=$toolExit"

# 标准 2: 合法 JSON
$json = $null
$validJson = $false
if (Test-Path $outJson) {
    try { $json = Get-Content $outJson -Raw -Encoding UTF8 | ConvertFrom-Json; $validJson = $true }
    catch { $validJson = $false }
}
Check '2. 输出是合法可解析 JSON' $validJson

# 收集所有 type 条目
$types = @()
if ($json) {
    foreach ($asm in @($json.assemblies)) {
        foreach ($mod in @($asm.modules)) {
            foreach ($t in @($mod.types)) { $types += $t }
        }
    }
}

# 标准 3: 至少一条字符串字面量
$strCount = 0
foreach ($t in $types) {
    foreach ($m in @($t.methods)) { $strCount += @($m.stringLiterals).Count }
}
Check '3. 至少包含一条字符串字面量' ($strCount -ge 1) "共 $strCount 条"

# 标准 4: 所有 Avalonia 命名空间 skip = true
$avTypes = @($types | Where-Object { $_.namespace -eq 'Avalonia' -or $_.namespace -like 'Avalonia.*' })
$avBad   = @($avTypes | Where-Object { -not $_.skip })
Check '4. 所有 Avalonia 命名空间 skip=true' (($avTypes.Count -ge 1) -and ($avBad.Count -eq 0)) "Avalonia 类型 $($avTypes.Count) 个, 违规 $($avBad.Count) 个"

# --- 第二份样本：CompiledAvaloniaXaml 规则（与 Avalonia 规则一致，见 CLAUDE.md）---
$xamlTypes = @()
if (-not (Test-Path $sampleXaml)) {
    Check '5. CompiledAvaloniaXaml 与 CompiledAvaloniaXaml.* 命名空间 skip=true' $false "缺少样本 sample_xaml.dll（用 csc 由 sample_xaml_src.cs 编译）"
    Check '6. 陷阱命名空间 skip=false' $false "缺少样本 sample_xaml.dll"
} else {
    if (Test-Path $xamlJson) { Remove-Item $xamlJson -Force }
    & $tool $sampleXaml $xamlJson
    $xamlExit = $LASTEXITCODE
    $xj = $null
    try { $xj = Get-Content $xamlJson -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $xj = $null }
    if ($xj) {
        foreach ($asm in @($xj.assemblies)) {
            foreach ($mod in @($asm.modules)) {
                foreach ($t in @($mod.types)) { $xamlTypes += $t }
            }
        }
    }
    $cxTypes = @($xamlTypes | Where-Object { $_.namespace -eq 'CompiledAvaloniaXaml' -or $_.namespace -like 'CompiledAvaloniaXaml.*' })
    $cxBad   = @($cxTypes | Where-Object { -not $_.skip })
    Check '5. CompiledAvaloniaXaml 与 CompiledAvaloniaXaml.* 命名空间 skip=true' (($xamlExit -eq 0) -and ($cxTypes.Count -ge 2) -and ($cxBad.Count -eq 0)) "工具退出码=$xamlExit, CompiledAvaloniaXaml 类型 $($cxTypes.Count) 个, 违规 $($cxBad.Count) 个"

    $traps   = @($xamlTypes | Where-Object { $_.namespace -in @('AvaloniaApp', 'CompiledAvaloniaXamlHelper', 'MyApp.Avalonia') })
    $trapBad = @($traps | Where-Object { $_.skip })
    Check '6. 陷阱命名空间（AvaloniaApp / CompiledAvaloniaXamlHelper / MyApp.Avalonia）skip=false' (($traps.Count -eq 3) -and ($trapBad.Count -eq 0)) "陷阱类型 $($traps.Count) 个, 误排除 $($trapBad.Count) 个"
}

# --- 第三组（2026-12-23，修复 1A 的嵌套类型缺口）：嵌套类型的 namespace 取最外层类型的命名空间，skip 按它判断 ---
# dnlib 给嵌套类型的 Namespace 为空；修复前 1A 把 Avalonia 内的嵌套类型记为 skip=false。样本：tests\test_files\sample_nested_src.cs（用 csc 编译到临时目录）。
$cscExe   = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$nestSrc  = Join-Path $root 'tests\test_files\sample_nested_src.cs'
$nestDir  = Join-Path ([IO.Path]::GetTempPath()) ('bs_1a_nested_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $nestDir | Out-Null
$nestDll  = Join-Path $nestDir 'sample_nested.dll'
$nestJson = Join-Path $nestDir 'sample_nested.output.json'
$nestBuilt = $false
if ((Test-Path -LiteralPath $cscExe) -and (Test-Path -LiteralPath $nestSrc)) {
    & $cscExe /nologo /target:library /platform:anycpu ("/out:" + $nestDll) $nestSrc | Out-Null
    $nestBuilt = (($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $nestDll))
}
if (-not $nestBuilt) {
    Check 'N1 嵌套于 Avalonia / CompiledAvaloniaXaml 的类型：skip=true，namespace 为外层类型的命名空间' $false 'csc 不可用或样本编译失败'
    Check 'N2 嵌套于陷阱命名空间的类型：skip=false，namespace 为外层类型的命名空间' $false 'csc 不可用或样本编译失败'
} else {
    & $tool $nestDll $nestJson
    $nestExit = $LASTEXITCODE
    $nestTypes = @()
    $nj = $null
    if (Test-Path -LiteralPath $nestJson) { try { $nj = Get-Content -LiteralPath $nestJson -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $nj = $null } }
    if ($nj) {
        foreach ($asm in @($nj.assemblies)) {
            foreach ($mod in @($asm.modules)) {
                foreach ($t in @($mod.types)) { $nestTypes += $t }
            }
        }
    }
    # 期望：fullName（1A 的写法为 Outer/Inner）→ 外层类型的命名空间
    $wantAv = @(
        @{ Full = 'Avalonia.Fake.Shell/Hidden';            Ns = 'Avalonia.Fake' },
        @{ Full = 'Avalonia.Fake.Shell/Hidden/Deeper';     Ns = 'Avalonia.Fake' },
        @{ Full = 'CompiledAvaloniaXaml.XamlHolder/Inner'; Ns = 'CompiledAvaloniaXaml' }
    )
    $wantTrap = @(
        @{ Full = 'MyApp.Plain/Nested2';      Ns = 'MyApp' },
        @{ Full = 'AvaloniaApp.Trap/Nested3'; Ns = 'AvaloniaApp' }
    )
    $avBadList = @()
    foreach ($w in $wantAv) {
        $f = @($nestTypes | Where-Object { $_.fullName -ceq $w.Full })
        if ($f.Count -ne 1) { $avBadList += ($w.Full + ': 未找到'); continue }
        if ((-not $f[0].skip) -or ($f[0].namespace -cne $w.Ns)) { $avBadList += ($w.Full + ': namespace=' + $f[0].namespace + ', skip=' + $f[0].skip) }
    }
    $avDetail = if ($avBadList.Count -eq 0) { '3 个嵌套类型全部正确' } else { $avBadList -join '; ' }
    Check 'N1 嵌套于 Avalonia / CompiledAvaloniaXaml 的类型：skip=true，namespace 为外层类型的命名空间' (($nestExit -eq 0) -and ($avBadList.Count -eq 0)) ("工具退出码=$nestExit; " + $avDetail)
    $trapBadList = @()
    foreach ($w in $wantTrap) {
        $f = @($nestTypes | Where-Object { $_.fullName -ceq $w.Full })
        if ($f.Count -ne 1) { $trapBadList += ($w.Full + ': 未找到'); continue }
        if (($f[0].skip -ne $false) -or ($f[0].namespace -cne $w.Ns)) { $trapBadList += ($w.Full + ': namespace=' + $f[0].namespace + ', skip=' + $f[0].skip) }
    }
    $trapDetail = if ($trapBadList.Count -eq 0) { '2 个嵌套类型全部正确' } else { $trapBadList -join '; ' }
    Check 'N2 嵌套于陷阱命名空间的类型：skip=false，namespace 为外层类型的命名空间' (($nestExit -eq 0) -and ($trapBadList.Count -eq 0)) ("工具退出码=$nestExit; " + $trapDetail)
}
Remove-Item -LiteralPath $nestDir -Recurse -Force -ErrorAction SilentlyContinue

# --- D4（2026-12-21，决定 D4，spec 第 10 节）：损坏的文件必须非零退出，并写出 JSON ---
$d4Dir = Join-Path ([IO.Path]::GetTempPath()) ('bs_1a_d4_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $d4Dir | Out-Null

# .NET 8 样本：复制到临时目录后再编译，避免在仓库里生成 bin/obj
$s8Src = Join-Path $root 'tests\benchmarks\module_2a_fixture\Sample'
$s8Dir = Join-Path $d4Dir 'sample8'
$s8Out = Join-Path $d4Dir 'sample8_out'
Copy-Item -LiteralPath $s8Src -Destination $s8Dir -Recurse
& dotnet build (Join-Path $s8Dir 'Sample.csproj') -c Release -o $s8Out --nologo | Out-Null
$s8Dll = Join-Path $s8Out 'Sample.dll'
$s8Ok = Test-Path -LiteralPath $s8Dll

# D4-1 输入：同一个样本，元数据签名 "BSJB" 覆盖为零（CLI 头仍在，所以是损坏的托管程序）
$corruptDll = Join-Path $d4Dir 'corrupt.dll'
$corruptOk = $false
if ($s8Ok) {
    $bytes = [IO.File]::ReadAllBytes($s8Dll)
    $idx = -1
    for ($i = 0; $i -lt $bytes.Length - 3; $i++) {
        if ($bytes[$i] -eq 0x42 -and $bytes[$i+1] -eq 0x53 -and $bytes[$i+2] -eq 0x4A -and $bytes[$i+3] -eq 0x42) { $idx = $i; break }
    }
    if ($idx -ge 0) {
        for ($k = 0; $k -lt 4; $k++) { $bytes[$idx + $k] = 0 }
        [IO.File]::WriteAllBytes($corruptDll, $bytes)
        $corruptOk = $true
    }
}
# D4-2 输入：以 MZ 开头、其余全为零的 1024 字节文件（PE 头不可读）
$badMzDll = Join-Path $d4Dir 'badmz.dll'
$mzBytes = New-Object byte[] 1024
$mzBytes[0] = 0x4D
$mzBytes[1] = 0x5A
[IO.File]::WriteAllBytes($badMzDll, $mzBytes)
# D4-3 输入：纯文本，扩展名 .dll
$textDll = Join-Path $d4Dir 'text.dll'
[IO.File]::WriteAllText($textDll, 'this is not an assembly')
# D4-4 输入：原生 PE，没有 CLI 头
$nativeDll = Join-Path $d4Dir 'kernel32.dll'
Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\kernel32.dll') -Destination $nativeDll

function Invoke-D4Tool([string]$inPath, [string]$tag) {
    $jsonPath = Join-Path $d4Dir ($tag + '.json')
    if (Test-Path -LiteralPath $jsonPath) { Remove-Item -LiteralPath $jsonPath -Force }
    & $tool $inPath $jsonPath
    $code = $LASTEXITCODE
    $written = Test-Path -LiteralPath $jsonPath
    $j = $null
    if ($written) { try { $j = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $j = $null } }
    return [pscustomobject]@{ Code = $code; Written = $written; Json = $j }
}
function Get-D4Input($r) {
    if ($null -eq $r.Json -or $null -eq $r.Json.input) { return $null }
    return $r.Json.input
}
function Format-D4Detail($r) {
    if (-not $r.Written) { return "exit=$($r.Code), JSON not written" }
    $inp = Get-D4Input $r
    if ($null -eq $inp) { return "exit=$($r.Code), JSON has no input object" }
    $names = @($inp.PSObject.Properties.Name)
    $m = 'missing'
    if ($names -contains 'isManaged') { if ($null -eq $inp.isManaged) { $m = 'null' } else { $m = [string]$inp.isManaged } }
    $e = 'missing'
    if ($names -contains 'error') { $e = [string]$inp.error }
    if ($e.Length -gt 90) { $e = $e.Substring(0, 90) + '...' }
    return "exit=$($r.Code), isManaged=$m, error=$e"
}
function Test-D4Damaged($r) {
    $inp = Get-D4Input $r
    if (-not $r.Written -or $null -eq $inp) { return $false }
    $names = @($inp.PSObject.Properties.Name)
    return (($r.Code -eq 65) -and ($names -contains 'isManaged') -and ($null -eq $inp.isManaged) -and ($names -contains 'error') -and (-not [string]::IsNullOrEmpty([string]$inp.error)))
}
function Test-D4Native($r) {
    $inp = Get-D4Input $r
    return (($r.Code -eq 0) -and $r.Written -and ($null -ne $inp) -and ($inp.isManaged -eq $false))
}
function Test-D4Managed($r) {
    $inp = Get-D4Input $r
    return (($r.Code -eq 0) -and $r.Written -and ($null -ne $inp) -and ($inp.isManaged -eq $true))
}

$dmgName = 'D4-{0} {1}：退出码 65，写出 JSON，isManaged 为 null，error 非空'
if (-not $corruptOk) {
    Check ($dmgName -f 1, '损坏的托管 DLL（BSJB 被覆盖）') $false 'fixture not built (dotnet build or BSJB not found)'
} else {
    $r1 = Invoke-D4Tool $corruptDll 'd4_1'
    Check ($dmgName -f 1, '损坏的托管 DLL（BSJB 被覆盖）') (Test-D4Damaged $r1) (Format-D4Detail $r1)
}
$r2 = Invoke-D4Tool $badMzDll 'd4_2'
Check ($dmgName -f 2, '文件头 MZ 之后全为零（PE 头不可读）') (Test-D4Damaged $r2) (Format-D4Detail $r2)
$r3 = Invoke-D4Tool $textDll 'd4_3'
Check ($dmgName -f 3, '纯文本、扩展名 .dll') (Test-D4Damaged $r3) (Format-D4Detail $r3)
$r4 = Invoke-D4Tool $nativeDll 'd4_4'
Check 'D4-4 原生 PE（没有 CLI 头）：退出码 0，写出 JSON，isManaged 为 false' (Test-D4Native $r4) (Format-D4Detail $r4)
if (-not $s8Ok) {
    Check 'D4-5 未改动的 .NET 8 样本：退出码 0，写出 JSON，isManaged 为 true' $false 'fixture not built (dotnet build failed)'
} else {
    $r5 = Invoke-D4Tool $s8Dll 'd4_5'
    Check 'D4-5 未改动的 .NET 8 样本：退出码 0，写出 JSON，isManaged 为 true' (Test-D4Managed $r5) (Format-D4Detail $r5)
}
# D4-6 输入：文件被另一个进程独占打开，读不到。spec 第 10.2 节 (f)：退出码 66，不写 JSON。
$lockedDll = Join-Path $d4Dir 'locked.dll'
[IO.File]::WriteAllBytes($lockedDll, $mzBytes)
$lockStream = [IO.File]::Open($lockedDll, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
try {
    $r6 = Invoke-D4Tool $lockedDll 'd4_6'
} finally {
    $lockStream.Close()
}
Check 'D4-6 文件被独占（读不到）：退出码 66，不写 JSON' (($r6.Code -eq 66) -and (-not $r6.Written)) (Format-D4Detail $r6)
# --- D4-7..D4-11（2026-12-21，用户确认）：数据目录项数与可选头大小检查 ---
# 只改项数或可选头大小，其余字节不动。第 14 项的 RVA 在原生 PE 中为 0。
function Get-PeLayout([byte[]]$b) {
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($b, $opt)
    $countAt = $opt + 108
    if ($magic -eq 0x10B) { $countAt = $opt + 92 }
    return [pscustomobject]@{ Magic = $magic; SizeAt = $pe + 20; CountAt = $countAt }
}
function Set-PeBytes([byte[]]$b, [int]$at, [byte[]]$value) { [Array]::Copy($value, 0, $b, $at, $value.Length) }
$pe64 = [IO.File]::ReadAllBytes($nativeDll)
$lay64 = Get-PeLayout $pe64
# D4-7 输入：原生 PE（PE32+），数据目录项数改为 14（没有第 14 项）
$cnt14 = Join-Path $d4Dir 'cnt14.dll'
$b7 = [byte[]]$pe64.Clone()
Set-PeBytes $b7 $lay64.CountAt ([BitConverter]::GetBytes([uint32]14))
[IO.File]::WriteAllBytes($cnt14, $b7)
$r7 = Invoke-D4Tool $cnt14 'd4_7'
Check 'D4-7 原生 PE，数据目录项数为 14（没有第 14 项）：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r7) (Format-D4Detail $r7)
# D4-8 输入：原生 PE（PE32+），可选头大小改为 200（装不下第 14 项，需要 232 字节）
$optShort = Join-Path $d4Dir 'optshort.dll'
$b8 = [byte[]]$pe64.Clone()
Set-PeBytes $b8 $lay64.SizeAt ([BitConverter]::GetBytes([uint16]200))
[IO.File]::WriteAllBytes($optShort, $b8)
$r8 = Invoke-D4Tool $optShort 'd4_8'
Check 'D4-8 原生 PE，可选头大小为 200（装不下第 14 项）：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r8) (Format-D4Detail $r8)
# D4-9 输入：原生 PE（PE32+），数据目录项数为 15（第 14 项存在且为 0）：边界值，仍是原生
$cnt15 = Join-Path $d4Dir 'cnt15.dll'
$b9 = [byte[]]$pe64.Clone()
Set-PeBytes $b9 $lay64.CountAt ([BitConverter]::GetBytes([uint32]15))
[IO.File]::WriteAllBytes($cnt15, $b9)
$r9 = Invoke-D4Tool $cnt15 'd4_9'
Check 'D4-9 原生 PE，数据目录项数为 15（边界值）：退出码 0，写出 JSON，isManaged 为 false' (Test-D4Native $r9) (Format-D4Detail $r9)
# D4-12 输入：原生 PE（PE32+），数据目录项数改为 100，可选头大小保持 240（装不下 100 项）
$cnt100 = Join-Path $d4Dir 'cnt100.dll'
$b12 = [byte[]]$pe64.Clone()
Set-PeBytes $b12 $lay64.CountAt ([BitConverter]::GetBytes([uint32]100))
[IO.File]::WriteAllBytes($cnt100, $b12)
$r12 = Invoke-D4Tool $cnt100 'd4_12'
Check 'D4-12 原生 PE，数据目录项数为 100，可选头大小为 240（装不下全部项）：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r12) (Format-D4Detail $r12)
# D4-13 输入：原生 PE（PE32+），可选头大小改为 232（能装下 15 项，装不下 16 项）：边界值，判为损坏
$opt232 = Join-Path $d4Dir 'opt232.dll'
$b13 = [byte[]]$pe64.Clone()
Set-PeBytes $b13 $lay64.SizeAt ([BitConverter]::GetBytes([uint16]232))
[IO.File]::WriteAllBytes($opt232, $b13)
$r13 = Invoke-D4Tool $opt232 'd4_13'
Check 'D4-13 原生 PE，可选头大小为 232（装不下 16 项，边界值）：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r13) (Format-D4Detail $r13)
# D4-10 / D4-11：32 位原生 PE（PE32），取 SysWOW64 的 kernel32.dll 副本，检查 PE32 的偏移
$k32Src = Join-Path $env:SystemRoot 'SysWOW64\kernel32.dll'
if (-not (Test-Path -LiteralPath $k32Src)) {
    Check 'D4-10 32 位原生 PE（PE32）：退出码 0，写出 JSON，isManaged 为 false' $false 'fixture missing: SysWOW64\kernel32.dll'
    Check 'D4-11 32 位原生 PE（PE32），数据目录项数为 14：退出码 65，写出 JSON，isManaged 为 null，error 非空' $false 'fixture missing: SysWOW64\kernel32.dll'
} else {
    $k32 = Join-Path $d4Dir 'kernel32_32.dll'
    Copy-Item -LiteralPath $k32Src -Destination $k32
    $pe32 = [IO.File]::ReadAllBytes($k32)
    $lay32 = Get-PeLayout $pe32
    $r10 = Invoke-D4Tool $k32 'd4_10'
    Check 'D4-10 32 位原生 PE（PE32）：退出码 0，写出 JSON，isManaged 为 false' ((Test-D4Native $r10) -and ($lay32.Magic -eq 0x10B)) (Format-D4Detail $r10)
    $cnt32 = Join-Path $d4Dir 'cnt14_32.dll'
    $b11 = [byte[]]$pe32.Clone()
    Set-PeBytes $b11 $lay32.CountAt ([BitConverter]::GetBytes([uint32]14))
    [IO.File]::WriteAllBytes($cnt32, $b11)
    $r11 = Invoke-D4Tool $cnt32 'd4_11'
    Check 'D4-11 32 位原生 PE（PE32），数据目录项数为 14：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r11) (Format-D4Detail $r11)
    # D4-14 输入：32 位原生 PE（PE32），可选头大小改为 216（能装下 15 项，装不下 16 项）：边界值，判为损坏
    $opt216 = Join-Path $d4Dir 'opt216_32.dll'
    $b14 = [byte[]]$pe32.Clone()
    Set-PeBytes $b14 $lay32.SizeAt ([BitConverter]::GetBytes([uint16]216))
    [IO.File]::WriteAllBytes($opt216, $b14)
    $r14 = Invoke-D4Tool $opt216 'd4_14'
    Check 'D4-14 32 位原生 PE（PE32），可选头大小为 216（装不下 16 项，边界值）：退出码 65，写出 JSON，isManaged 为 null，error 非空' (Test-D4Damaged $r14) (Format-D4Detail $r14)
}
Remove-Item -LiteralPath $d4Dir -Recurse -Force -ErrorAction SilentlyContinue

# --- P 组（2026-12-27，spec 第 12 节）：DLL 旁边的 PDB 损坏时，退出码仍为 0，结果与没有 PDB 时相同 ---
# 1A 只读程序集的元数据，不需要调试符号；dnlib 默认会读同名 .pdb，读到坏文件时失败。P1–P4 只改 PDB，DLL 不变。
# P5–P7（2026-12-28）：内嵌 PDB、同名 .pdb 是目录、同名 .pdb 没有读权限。比较 assemblies 与 summary，不比较 input（DLL 字节不同时 input.sha256 必然不同）。
$pDir = Join-Path ([IO.Path]::GetTempPath()) ('bs_1a_pdb_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $pDir | Out-Null
$pBuildSrc = Join-Path $pDir 'sample'
$pOut      = Join-Path $pDir 'out'
Copy-Item -LiteralPath (Join-Path $root 'tests\benchmarks\module_2a_fixture\Sample') -Destination $pBuildSrc -Recurse
& dotnet build (Join-Path $pBuildSrc 'Sample.csproj') -c Release -o $pOut --nologo | Out-Null
$pDll = Join-Path $pOut 'Sample.dll'
$pPdb = Join-Path $pOut 'Sample.pdb'
$pOk  = (Test-Path -LiteralPath $pDll) -and (Test-Path -LiteralPath $pPdb)

# P5 的构建：同一份源码，DebugType=embedded（符号写进 DLL，不生成 .pdb 文件）。用单独的副本，并加 --no-incremental，避免沿用便携构建的输出。
$pBuildSrcEmb = Join-Path $pDir 'sample_emb'
$pOutEmb      = Join-Path $pDir 'out_emb'
Copy-Item -LiteralPath (Join-Path $root 'tests\benchmarks\module_2a_fixture\Sample') -Destination $pBuildSrcEmb -Recurse
& dotnet build (Join-Path $pBuildSrcEmb 'Sample.csproj') -c Release -o $pOutEmb --nologo --no-incremental -p:DebugType=embedded | Out-Null
$pDllEmb        = Join-Path $pOutEmb 'Sample.dll'
$pDllEmbExists  = Test-Path -LiteralPath $pDllEmb
$pEmbPdbFile    = Test-Path -LiteralPath (Join-Path $pOutEmb 'Sample.pdb')
$pEmbMarker     = $false
if ($pDllEmbExists) { $pEmbMarker = ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($pDllEmb))).Contains('MPDB') }
# P5 前提：DLL 存在，DLL 里有内嵌 PDB 的标记 "MPDB"，且输出目录里没有单独的 .pdb 文件
$pOkEmb   = $pDllEmbExists -and (-not $pEmbPdbFile) -and $pEmbMarker
$pEmbInfo = '前提：DLL 存在=' + $pDllEmbExists + '，MPDB 标记=' + $pEmbMarker + '，单独的 .pdb=' + $pEmbPdbFile

# 运行一次：把 $srcDll（默认：便携 PDB 构建的 DLL）复制到自己的目录，再按 $kind 放置同名 PDB：
#   none = 不放 PDB；file = 写入 $pdbBytes（$null 表示不放）；dir = 放一个同名目录；
#   deny = 写入 $pdbBytes，并拒绝当前用户读取（运行后还原权限）。
# 返回：Code 退出码；Json 解析后的输出；Denied 为 deny 时确认读取确实被拒绝（P7 的前提）。
function Invoke-PdbCase([string]$tag, $pdbBytes, [string]$kind = 'file', [string]$srcDll = '') {
    if ($srcDll -eq '') { $srcDll = $pDll }
    $dir = Join-Path $pDir $tag
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $dll = Join-Path $dir 'Sample.dll'
    Copy-Item -LiteralPath $srcDll -Destination $dll
    $pdbPath = Join-Path $dir 'Sample.pdb'
    if ($kind -eq 'dir') {
        New-Item -ItemType Directory -Path $pdbPath | Out-Null
    } elseif ($null -ne $pdbBytes) {
        [IO.File]::WriteAllBytes($pdbPath, [byte[]]$pdbBytes)
    }
    $origAcl = $null
    $denied = $false
    if ($kind -eq 'deny') {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $origAcl = Get-Acl -LiteralPath $pdbPath
        $acl = Get-Acl -LiteralPath $pdbPath
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'Read', 'Deny')))
        Set-Acl -LiteralPath $pdbPath -AclObject $acl
        $readable = $true
        try { $null = [IO.File]::ReadAllBytes($pdbPath) } catch { $readable = $false }
        $denied = (-not $readable)
    }
    $jsonPath = Join-Path $dir 'out.json'
    try {
        & $tool $dll $jsonPath | Out-Null
        $code = $LASTEXITCODE
    } finally {
        if ($null -ne $origAcl) { Set-Acl -LiteralPath $pdbPath -AclObject $origAcl }
    }
    $j = $null
    if (Test-Path -LiteralPath $jsonPath) { try { $j = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $j = $null } }
    return [pscustomobject]@{ Code = $code; Json = $j; Denied = $denied }
}
function Test-PdbManaged($r) {
    return (($r.Code -eq 0) -and ($null -ne $r.Json) -and ($null -ne $r.Json.input) -and ($r.Json.input.isManaged -eq $true))
}
function Format-PdbDetail($r) {
    $m = 'no JSON'
    if (($null -ne $r.Json) -and ($null -ne $r.Json.input)) {
        if ($null -eq $r.Json.input.isManaged) { $m = 'null' } else { $m = [string]$r.Json.input.isManaged }
    }
    return ('exit={0} (0x{1:X8}), isManaged={2}' -f $r.Code, $r.Code, $m)
}
# 与没有 PDB 的结果 $rA 比较：先确认两者都是托管且成功，再比较 assemblies 与 summary（不比较 input）
function Test-SameAsNoPdb($r) {
    if (-not (Test-PdbManaged $r)) { return $false }
    if (-not (Test-PdbManaged $rA)) { return $false }
    $refA = ConvertTo-Json -InputObject $rA.Json.assemblies -Depth 50 -Compress
    $refS = ConvertTo-Json -InputObject $rA.Json.summary -Depth 50 -Compress
    $gotA = ConvertTo-Json -InputObject $r.Json.assemblies -Depth 50 -Compress
    $gotS = ConvertTo-Json -InputObject $r.Json.summary -Depth 50 -Compress
    return (($refA -ceq $gotA) -and ($refS -ceq $gotS))
}

$pNames = @{
    P1 = 'P1 PDB 前 1 KB 完好、其余为零（复现到的崩溃形式）：退出码 0，写出 JSON，isManaged 为 true'
    P2 = 'P2 PDB 以 BSJB 开头、其余为伪随机字节：退出码 0，写出 JSON，isManaged 为 true'
    P3 = 'P3 PDB 为 0 字节：退出码 0，写出 JSON，isManaged 为 true'
    P4 = 'P4 坏 PDB（P1、P2、P3 都要）时的 assemblies 与 summary 与没有 PDB 时完全相同'
    P5 = 'P5 内嵌 PDB（DebugType=embedded，符号在 DLL 内，同目录没有 .pdb）：退出码 0，写出 JSON，isManaged 为 true，assemblies 与 summary 与无 PDB 的便携构建相同'
    P6 = 'P6 同名 .pdb 是目录：退出码 0，写出 JSON，isManaged 为 true，assemblies 与 summary 与没有 PDB 时相同'
    P7 = 'P7 同名 .pdb 没有读权限（前提：确认当前用户确实读不到）：退出码 0，写出 JSON，isManaged 为 true，assemblies 与 summary 与没有 PDB 时相同'
}
if (-not $pOk) {
    foreach ($k in @('P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7')) { Check $pNames[$k] $false 'fixture not built (dotnet build failed)' }
} else {
    $pdbFull = [IO.File]::ReadAllBytes($pPdb)
    $pHead1k = New-Object byte[] $pdbFull.Length
    [Array]::Copy($pdbFull, 0, $pHead1k, 0, [Math]::Min(1024, $pdbFull.Length))
    $pJunk = New-Object byte[] 4096
    $pRng = New-Object System.Random 20261227   # 固定种子：每次运行得到相同的字节
    $pRng.NextBytes($pJunk)
    $pJunk[0] = 0x42; $pJunk[1] = 0x53; $pJunk[2] = 0x4A; $pJunk[3] = 0x42
    $pZero = [byte[]]@()

    $rA  = Invoke-PdbCase 'p0_no_pdb' $null
    $rP1 = Invoke-PdbCase 'p1_head1k' $pHead1k
    $rP2 = Invoke-PdbCase 'p2_junk'   $pJunk
    $rP3 = Invoke-PdbCase 'p3_zero'   $pZero

    Check $pNames['P1'] (Test-PdbManaged $rP1) (Format-PdbDetail $rP1)
    Check $pNames['P2'] (Test-PdbManaged $rP2) (Format-PdbDetail $rP2)
    Check $pNames['P3'] (Test-PdbManaged $rP3) (Format-PdbDetail $rP3)

    # P4：P1、P2、P3 三个坏 PDB 都必须与没有 PDB 时的 assemblies 与 summary 完全相同
    $same = $false
    if (Test-PdbManaged $rA) {
        $same = $true
        $refA = ConvertTo-Json -InputObject $rA.Json.assemblies -Depth 50 -Compress
        $refS = ConvertTo-Json -InputObject $rA.Json.summary -Depth 50 -Compress
        foreach ($r in @($rP1, $rP2, $rP3)) {
            if (-not (Test-PdbManaged $r)) { $same = $false; break }
            $gotA = ConvertTo-Json -InputObject $r.Json.assemblies -Depth 50 -Compress
            $gotS = ConvertTo-Json -InputObject $r.Json.summary -Depth 50 -Compress
            if (-not (($refA -ceq $gotA) -and ($refS -ceq $gotS))) { $same = $false; break }
        }
    }
    Check $pNames['P4'] $same ('无 PDB: ' + (Format-PdbDetail $rA) + '；P1: ' + (Format-PdbDetail $rP1) + '；P2: ' + (Format-PdbDetail $rP2) + '；P3: ' + (Format-PdbDetail $rP3))

    # P5：内嵌 PDB 构建的 DLL，同目录没有 .pdb。前提不成立时直接判 FAIL，并写明哪一条不成立。
    if (-not $pOkEmb) {
        Check $pNames['P5'] $false ('前提不成立 — ' + $pEmbInfo)
    } else {
        $rP5 = Invoke-PdbCase 'p5_embedded' $null 'none' $pDllEmb
        $same5 = Test-SameAsNoPdb $rP5
        Check $pNames['P5'] $same5 ('embedded: ' + (Format-PdbDetail $rP5) + '；与无 PDB 的便携构建相同: ' + [string]$same5 + '；' + $pEmbInfo)
    }

    # P6：同名 .pdb 是一个目录（不是文件）
    $rP6 = Invoke-PdbCase 'p6_pdb_dir' $null 'dir'
    $same6 = Test-SameAsNoPdb $rP6
    Check $pNames['P6'] $same6 (Format-PdbDetail $rP6)

    # P7：同名 .pdb 是一个有效的 PDB，但当前用户被拒绝读取。若拒绝读取没有生效（前提不成立），判 FAIL。
    $rP7 = Invoke-PdbCase 'p7_pdb_denied' $pdbFull 'deny'
    $same7 = Test-SameAsNoPdb $rP7
    Check $pNames['P7'] ($rP7.Denied -and $same7) ('读取被拒绝: ' + [string]$rP7.Denied + '；' + (Format-PdbDetail $rP7) + '；与无 PDB 相同: ' + [string]$same7)
}
Remove-Item -LiteralPath $pDir -Recurse -Force -ErrorAction SilentlyContinue

# --- 汇总 ---
Write-Host ""
Write-Host "==== Module 1A 验收结果 ===="
foreach ($r in $results) {
    $mark  = if ($r.Pass) { 'PASS' } else { 'FAIL' }
    $color = if ($r.Pass) { 'Green' } else { 'Red' }
    Write-Host ("[{0}] {1}  {2}" -f $mark, $r.Test, $r.Detail) -ForegroundColor $color
}
$fail = @($results | Where-Object { -not $_.Pass }).Count
Write-Host ""
if ($fail -eq 0) { Write-Host "全部通过 ✅" -ForegroundColor Green; exit 0 }
else { Write-Host ("$fail 项失败 ❌") -ForegroundColor Red; exit 1 }
