# platform_scan 基准（草案基准 1，2026-12-26）
# spec: src\dotnet\platform_scan\spec.md（第 2–5 节；第 8 节测试计划；第 10 节 D1–D6 已于 2026-12-26 确认；第 11 节基准假定）
#
# 用法:  powershell -ExecutionPolicy Bypass -File tests\benchmarks\test_platform_scan.ps1 [-KeepWork]
# 退出码: 0 = 全部通过 | 1 = 有失败 | 2 = 缺少测试源文件
#
# 被测工具: src\dotnet\platform_scan\platform_scan.exe（代码阶段才编译，目前还没有）。
#           工具没有构建时，依赖工具的检查 FAIL（信息：工具尚未构建）。
#           SETUP 组（编译输入、发布 ListDemo）不依赖工具。
#
# 结果状态: PASS / FAIL；INFO = 只记录、不判定（R-5 已知局限；T-4、T-6 依赖库的 P/Invoke）。
#
# 组别:
#   SETUP  用 csc 编译测试程序集；复制原生 PE 样本（系统自带的 where.exe）；写一个损坏的 .dll；发布 ListDemo（win-x64、linux-x64）；解析器自测（样例报告，不依赖工具）
#   A      用法和退出码（spec 第 5 节）：64、66、65、73（A-13 只读的 --out 文件，A-14 标准输出的管道已关闭）；70 用测试开关（A-15，BS_PLATFORM_SCAN_TEST_FAIL=1）；--out 的规则；标准输出；报告只写文件名
#   P      P1 与 P0（spec 第 4 节）：列表里的 Windows 库（大小写、无 .dll 后缀、入口名）；列表外的库只进 P0；有 P1 时退出码仍为 0
#   R      R1（spec 第 4 节）：成员引用、类型引用、方法签名；全名精确匹配；只声明局部变量（已知局限，INFO）；数组、ref/out、多维数组、泛型实例与泛型方法的类型参数（R-7 至 R-11，输入 RegistryArrays.dll）
#   S      S1（spec 第 4 节）：盘符与 UNC 为中；其它含反斜杠的字符串为低；运行时拼接只看字面量；源码里的 \n 不算
#   F      文件夹（spec 第 2 节）：只看第一层；原生与损坏文件写 WARN 并跳过，退出码 0；路径含空格
#   E      独占锁定：单文件 66；文件夹里的文件全部被锁定（全部跳过）时退出码 65，报告照常写出（WARN 行）；空文件夹（E-3）退出码 65
#   RO     只读：运行前后输入文件夹的文件列表和 SHA256 不变
#   D      确定性：同一输入两次运行，报告的 SHA256 相同
#   T      ListDemo 发布版（win-x64、linux-x64）：应用自己的 ListDemo.dll 的 P1 为 0；依赖库的 P/Invoke 只记录
#
# 报告格式（本基准假定；spec 第 3 节只写了内容，文字格式见 spec 第 11 节，待确认）:
#   标题行       platform_scan 报告（只读）
#   段头         == 文件名 ==            只写文件名，不写输入的绝对路径（沿用 ctor_param_check 的约定）
#   SHA256 行    SHA256: <十六进制>
#   目标框架行   目标框架: <文字>
#   发现行       [严重度] 规则 位置 依据，同一行（严重度：高、中、低、信息；规则：P1、P0、R1、S1）
#   汇总行       汇总: P1 n、P0 n、R1 n、S1 中 n / 低 n
#   跳过行       == 文件名 == 段里只有一行 WARN: 原因，已跳过（与 ctor_param_check 相同；标准错误另输出 WARN 文件名: 原因）
#
# 计数单位（本基准假定，spec 第 11 节，待确认）: P1 和 P0 每个 P/Invoke 方法一条；R1 每个方法一条（不论引用了几次）；S1 每个字符串字面量一条。
#
# 测试输入先复制到临时目录，再编译或发布，不在仓库里生成 bin、obj。运行结束后删除临时目录（加 -KeepWork 则保留）。

param([switch]$KeepWork)

$ErrorActionPreference = 'Stop'
$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$root      = (Resolve-Path (Join-Path $here '..\..')).Path
$fixSrc    = Join-Path $root 'tests\test_files\platform_scan'
$ldSrc     = Join-Path $root 'tests\dotnet8_avalonia\ListDemo'
$tool      = Join-Path $root 'src\dotnet\platform_scan\platform_scan.exe'
$csc       = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$nativeSrc = 'C:\Windows\System32\where.exe'
$work      = Join-Path ([IO.Path]::GetTempPath()) ('bs_platform_scan_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$toolReady = Test-Path -LiteralPath $tool

foreach ($need in @($fixSrc, $ldSrc)) {
    if (-not (Test-Path -LiteralPath $need)) {
        Write-Host ('[缺少测试源文件] ' + $need) -ForegroundColor Red
        exit 2
    }
}

$script:results = New-Object System.Collections.ArrayList

# 两种结果：Check 记 PASS 或 FAIL；Info 只记录（INFO）
function Check([string]$group, [string]$name, [bool]$cond, [string]$detail = '') {
    $state = 'FAIL'
    if ($cond) { $state = 'PASS' }
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; State = $state; Detail = $detail })
}

function Info([string]$group, [string]$name, [string]$detail = '') {
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; State = 'INFO'; Detail = $detail })
}

function Short([string]$s) {
    if ($null -eq $s) { return '' }
    $t = ($s -replace '\s+', ' ').Trim()
    if ($t.Length -gt 200) { return ($t.Substring(0, 200) + '...') }
    return $t
}

function Invoke-Exe([string]$exe, [string[]]$exeArgs, [int]$timeoutMs = 600000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($exeArgs | ForEach-Object { '"' + $_ + '"' })) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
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

function Invoke-Tool([string[]]$toolArgs) {
    if (-not $toolReady) { return $null }
    return (Invoke-Exe $tool $toolArgs)
}

# 标准输出的读端在进程启动后立即关闭（A-14）：工具写报告时管道已经断开。标准错误照常读取。
function Invoke-ToolStdoutClosed([string[]]$toolArgs) {
    if (-not $toolReady) { return $null }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $tool
    $psi.Arguments = (@($toolArgs | ForEach-Object { '"' + $_ + '"' })) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardOutput.Close()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(600000)) {
        try { $p.Kill() } catch { }
        return [pscustomobject]@{ Code = -999; Out = ''; Err = 'timeout' }
    }
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = ''; Err = $errTask.Result }
}

function Get-ToolNote($r) {
    if ($null -eq $r) { return ('工具尚未构建: ' + $tool) }
    return ('退出码 ' + $r.Code)
}

function Get-Sha([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return '' }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

function Get-Snapshot([string]$dir) {
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return '' }
    $lines = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName)) {
        $rel = $f.FullName.Substring($dir.Length).TrimStart('\')
        [void]$lines.Add($rel + '|' + (Get-Sha $f.FullName))
    }
    return ($lines -join "`n")
}

function Read-Text([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}

# 解析报告。每个 "== 文件名 ==" 开始一块；块里是这个程序集的所有行。
# 汇总行的正则用 .*? 跳过 S1 等文字（S1 里有数字 1，用 \D+ 会对不上）。
function Parse-Report([string]$text) {
    $blocks = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return ,$blocks }
    $cur = $null
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^== (.+) ==\s*$') {
            $cur = @{ File = $Matches[1]; Lines = (New-Object System.Collections.ArrayList); Target = $null; Summary = $null }
            [void]$blocks.Add($cur)
            continue
        }
        if ($null -eq $cur) { continue }
        [void]$cur.Lines.Add($line)
        if ($line -match '^目标框架:\s*(.*?)\s*$') { $cur.Target = $Matches[1] }
        if ($line -match '^汇总:.*?P1\D*(\d+)\D+P0\D*(\d+)\D+R1\D*(\d+).*?中\D*(\d+).*?低\D*(\d+)') {
            $cur.Summary = @{ P1 = [int]$Matches[1]; P0 = [int]$Matches[2]; R1 = [int]$Matches[3]; Mid = [int]$Matches[4]; Low = [int]$Matches[5] }
        }
    }
    return ,$blocks
}

function Get-Block($blocks, [string]$file) {
    if ($null -eq $blocks) { return $null }
    foreach ($b in $blocks) { if ($b.File -eq $file) { return $b } }
    return $null
}

function Test-Line($blk, [string]$pattern) {
    if ($null -eq $blk) { return $false }
    foreach ($l in $blk.Lines) { if ($l -match $pattern) { return $true } }
    return $false
}

function Get-LineCount($blk, [string]$pattern) {
    if ($null -eq $blk) { return -1 }
    $n = 0
    foreach ($l in $blk.Lines) { if ($l -match $pattern) { $n++ } }
    return $n
}

function Get-WarnLines([string]$text) {
    $list = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return ,$list }
    foreach ($line in ($text -split "`r?`n")) { if ($line -match 'WARN') { [void]$list.Add($line) } }
    return ,$list
}

# 依赖库（ListDemo.dll 以外）里出现 P/Invoke 的程序集，只记录
function Get-DepNote($blocks, $r) {
    if ($null -eq (Get-Block $blocks 'ListDemo.dll')) { return (Get-ToolNote $r) }
    $dep = New-Object System.Collections.ArrayList
    foreach ($b in $blocks) {
        if (($b.File -ne 'ListDemo.dll') -and ($null -ne $b.Summary) -and (($b.Summary.P1 + $b.Summary.P0) -gt 0)) {
            [void]$dep.Add($b.File + ' P1=' + $b.Summary.P1 + ' P0=' + $b.Summary.P0)
        }
    }
    if ($dep.Count -eq 0) { return '没有依赖库出现 P/Invoke' }
    return ($dep -join '；')
}

# 发布会留下编译服务器和 Avalonia 构建辅助进程（dotnet.exe）。它们的当前目录在临时目录里，会让临时目录删不掉。
# 只停止发布期间新出现、命令行含 VBCSCompiler、MSBuild 或 BuildServices 的 dotnet 进程（按进程号）。
function Get-BuildHelperPids {
    return @(Get-CimInstance Win32_Process -Filter "Name='dotnet.exe'" -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessId })
}

function Stop-NewBuildHelpers($before) {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='dotnet.exe'" -ErrorAction SilentlyContinue)) {
        if (($before -notcontains $p.ProcessId) -and ($p.CommandLine -match 'VBCSCompiler|MSBuild|BuildServices')) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}

function Build-Fixture([string]$name, [string]$srcFile, [string]$outFile, [string]$target) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $outFile) | Out-Null
    $c = Invoke-Exe $csc @('/nologo', ('/target:' + $target), ('/out:' + $outFile), $srcFile)
    Check 'SETUP' $name (($c.Code -eq 0) -and (Test-Path -LiteralPath $outFile)) (Short ($c.Out + ' ' + $c.Err))
}

$inDir    = Join-Path $work 'in'
$dllP     = Join-Path $inDir 'PinvokeA.dll'
$exeF     = Join-Path $inDir 'ExeA.exe'
$nativeF  = Join-Path $inDir 'NativeSample.exe'
$brokenF  = Join-Path $inDir 'broken.dll'
$subB     = Join-Path $inDir 'sub\PinvokeB.dll'
$dllR     = Join-Path $work 'r\RegistryA.dll'
$dllRA    = Join-Path $work 'r\RegistryArrays.dll'
$dllS     = Join-Path $work 's\StringsA.dll'
$repDir   = Join-Path $work 'rep'
$lockDir  = Join-Path $work 'locked'
$lockFile = Join-Path $lockDir 'PinvokeA.dll'
$spaceDir = Join-Path $work 'in with space'
$existDir = Join-Path $work 'existing'
$pubWin   = Join-Path $work 'pub_win'
$pubLin   = Join-Path $work 'pub_linux'

try {
    New-Item -ItemType Directory -Force -Path $inDir, $repDir, $lockDir | Out-Null
    $src = Join-Path $work 'src'
    Copy-Item -LiteralPath $fixSrc -Destination $src -Recurse -Force

    # SETUP-1 到 SETUP-5：编译测试程序集（源码在 tests\test_files\platform_scan，编译在临时目录）
    Build-Fixture 'SETUP-1 csc 编译 PinvokeA.dll（p\PinvokeA.cs）' (Join-Path $src 'p\PinvokeA.cs') $dllP 'library'
    Build-Fixture 'SETUP-2 csc 编译 PinvokeB.dll（p\PinvokeB.cs，放进子文件夹 sub）' (Join-Path $src 'p\PinvokeB.cs') $subB 'library'
    Build-Fixture 'SETUP-3 csc 编译 ExeA.exe（f\ExeA.cs，托管的可执行文件）' (Join-Path $src 'f\ExeA.cs') $exeF 'exe'
    Build-Fixture 'SETUP-4 csc 编译 RegistryA.dll（r\Registry.cs）' (Join-Path $src 'r\Registry.cs') $dllR 'library'
    Build-Fixture 'SETUP-5 csc 编译 StringsA.dll（s\Strings.cs）' (Join-Path $src 's\Strings.cs') $dllS 'library'

    # SETUP-6：原生 PE 样本（复制系统自带的 where.exe，不修改原件）
    $nativeOk = $false
    if (Test-Path -LiteralPath $nativeSrc) {
        Copy-Item -LiteralPath $nativeSrc -Destination $nativeF -Force
        $nativeOk = Test-Path -LiteralPath $nativeF
    }
    Check 'SETUP' 'SETUP-6 复制原生 PE 样本（where.exe 的副本）' $nativeOk ('来源: ' + $nativeSrc)

    # SETUP-7：损坏的 .dll（内容不是 PE 文件）
    [IO.File]::WriteAllText($brokenF, "not a managed assembly`r`n", [Text.Encoding]::ASCII)
    Check 'SETUP' 'SETUP-7 写入损坏的 broken.dll（内容不是 PE 文件）' (Test-Path -LiteralPath $brokenF) ''

    # 带空格的输入文件夹副本；被锁定用的副本
    Copy-Item -LiteralPath $inDir -Destination $spaceDir -Recurse -Force
    New-Item -ItemType Directory -Force -Path $existDir | Out-Null
    Copy-Item -LiteralPath $dllP -Destination $lockFile -Force

    # SETUP-8、SETUP-9：发布 ListDemo（在副本里发布，不在仓库里生成 bin、obj）
    # 加 --disable-build-servers：不留下编译服务器进程。它的当前目录在临时目录里，会让临时目录删不掉（第一次红跑遇到过）。
    $ldCopy = Join-Path $work 'ld'
    Copy-Item -LiteralPath $ldSrc -Destination $ldCopy -Recurse -Force
    Remove-Item -LiteralPath (Join-Path $ldCopy 'bin'), (Join-Path $ldCopy 'obj') -Recurse -Force -ErrorAction SilentlyContinue
    $ldProj = Join-Path $ldCopy 'ListDemo.csproj'
    $helpersBefore = Get-BuildHelperPids
    $pw = Invoke-Exe 'dotnet' @('publish', $ldProj, '-c', 'Release', '-r', 'win-x64', '--self-contained', 'false', '-o', $pubWin, '--nologo', '-v', 'q', '--disable-build-servers')
    Check 'SETUP' 'SETUP-8 发布 ListDemo（win-x64，框架依赖）' (($pw.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $pubWin 'ListDemo.dll'))) (Short ($pw.Out + ' ' + $pw.Err))
    $pl = Invoke-Exe 'dotnet' @('publish', $ldProj, '-c', 'Release', '-r', 'linux-x64', '--self-contained', 'false', '-o', $pubLin, '--nologo', '-v', 'q', '--disable-build-servers')
    Check 'SETUP' 'SETUP-9 发布 ListDemo（linux-x64，框架依赖）' (($pl.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $pubLin 'ListDemo.dll'))) (Short ($pl.Out + ' ' + $pl.Err))

    # SETUP-10：解析器自测（样例报告；不依赖工具，工具未构建时也运行）。S1 的数字 1 不能让汇总行解析失败。
    $sample = "platform_scan 报告（只读）`r`n== X.dll ==`r`nSHA256: AB`r`n目标框架: .NET 8`r`n[高] P1 Fix.P.Native.GetTickCount 依据 kernel32.dll`r`n汇总: P1 1、P0 0、R1 0、S1 中 2 / 低 3`r`n== Y.exe ==`r`nWARN: 原因，已跳过`r`n"
    $selfX = Get-Block (Parse-Report $sample) 'X.dll'
    $selfY = Get-Block (Parse-Report $sample) 'Y.exe'
    $selfOk = (($null -ne $selfX) -and ($null -ne $selfX.Summary) -and ($selfX.Summary.P1 -eq 1) -and ($selfX.Summary.P0 -eq 0) -and ($selfX.Summary.R1 -eq 0) -and ($selfX.Summary.Mid -eq 2) -and ($selfX.Summary.Low -eq 3) -and ($selfX.Target -eq '.NET 8') -and (Test-Line $selfY '^WARN:'))
    Check 'SETUP' 'SETUP-10 解析器自测：汇总行（中 2、低 3）、目标框架行、跳过段的 WARN 行都能读出' $selfOk ''
    Stop-NewBuildHelpers $helpersBefore

    # SETUP-11：编译 RegistryArrays.dll（r\RegistryArrays.cs：数组、ref/out、多维数组、泛型实例；R-7 至 R-11 用）
    Build-Fixture 'SETUP-11 csc 编译 RegistryArrays.dll（r\RegistryArrays.cs）' (Join-Path $src 'r\RegistryArrays.cs') $dllRA 'library'

    # 只读检查的基线（运行工具之前）
    $roBefore = Get-Snapshot $inDir
    $shaR0 = Get-Sha $dllR
    $shaS0 = Get-Sha $dllS

    # A：用法和退出码
    $rA1 = Invoke-Tool @()
    Check 'A' 'A-1 无参数：退出码 64（用法错误）' (($null -ne $rA1) -and ($rA1.Code -eq 64)) (Get-ToolNote $rA1)

    $rA2 = Invoke-Tool @((Join-Path $work 'nope\missing.dll'))
    Check 'A' 'A-2 输入路径不存在：退出码 66' (($null -ne $rA2) -and ($rA2.Code -eq 66)) (Get-ToolNote $rA2)

    $rA3 = Invoke-Tool @($nativeF)
    Check 'A' 'A-3 单个输入是原生 PE：退出码 65' (($null -ne $rA3) -and ($rA3.Code -eq 65)) (Get-ToolNote $rA3)

    $rA4 = Invoke-Tool @($brokenF)
    Check 'A' 'A-4 单个输入是损坏的 .dll：退出码 65' (($null -ne $rA4) -and ($rA4.Code -eq 65)) (Get-ToolNote $rA4)

    $rA5 = Invoke-Tool @($dllP, '--out', $existDir)
    Check 'A' 'A-5 --out 指向已存在的文件夹：退出码 64' (($null -ne $rA5) -and ($rA5.Code -eq 64)) (Get-ToolNote $rA5)

    $rA6 = Invoke-Tool @($inDir, '--out', (Join-Path $inDir 'r6.txt'))
    $wrote6 = Test-Path -LiteralPath (Join-Path $inDir 'r6.txt')
    Check 'A' 'A-6 --out 位于输入文件夹之内：退出码 64，且没有写出文件' (($null -ne $rA6) -and ($rA6.Code -eq 64) -and (-not $wrote6)) (Get-ToolNote $rA6)

    $rA7 = Invoke-Tool @($dllP, '--out', (Join-Path $work 'no_such_dir\r7.txt'))
    Check 'A' 'A-7 --out 的上级文件夹不存在：退出码 73' (($null -ne $rA7) -and ($rA7.Code -eq 73)) (Get-ToolNote $rA7)

    $rA8 = Invoke-Tool @($dllP, '--bogus')
    Check 'A' 'A-8 未知参数 --bogus：退出码 64' (($null -ne $rA8) -and ($rA8.Code -eq 64)) (Get-ToolNote $rA8)

    $rA9 = Invoke-Tool @($dllP, $dllR)
    Check 'A' 'A-9 两个输入路径：退出码 64' (($null -ne $rA9) -and ($rA9.Code -eq 64)) (Get-ToolNote $rA9)

    $rA10 = Invoke-Tool @($dllP)
    Check 'A' 'A-10 不带 --out：报告输出到标准输出，退出码 0' (($null -ne $rA10) -and ($rA10.Code -eq 0) -and ($rA10.Out -match 'platform_scan 报告（只读）')) (Get-ToolNote $rA10)

    # 主运行（PinvokeA.dll）：A-11、A-12 和 P 组共用这份报告
    $repMain = Join-Path $repDir 'main.txt'
    $rMain = Invoke-Tool @($dllP, '--out', $repMain)
    $textMain = Read-Text $repMain
    $blkP = Get-Block (Parse-Report $textMain) 'PinvokeA.dll'
    Check 'A' 'A-11 --out 写出报告：退出码 0；标题行；段头 == PinvokeA.dll ==；SHA256 行与输入一致；目标框架行存在' (($null -ne $rMain) -and ($rMain.Code -eq 0) -and ($null -ne $textMain) -and ($textMain -match '(?m)^platform_scan 报告（只读）') -and ($null -ne $blkP) -and (Test-Line $blkP ('^SHA256:\s*' + (Get-Sha $dllP) + '\s*$')) -and (Test-Line $blkP '^目标框架:')) (Get-ToolNote $rMain)
    Check 'A' 'A-12 报告只写文件名，不写输入的绝对路径（沿用 ctor_param_check 的约定；spec 第 11 节待确认）' (($null -ne $textMain) -and (-not $textMain.Contains($work)) -and ($null -ne $blkP)) (Get-ToolNote $rMain)

    # A-13：--out 指向只读文件：写入失败，退出码 73；原文件内容不变（spec 第 5 节）
    $roDir = Join-Path $work 'readonly'
    New-Item -ItemType Directory -Force -Path $roDir | Out-Null
    $repRo = Join-Path $roDir 'ro.txt'
    [IO.File]::WriteAllText($repRo, 'old report', [Text.Encoding]::ASCII)
    Set-ItemProperty -LiteralPath $repRo -Name IsReadOnly -Value $true
    $rA13 = Invoke-Tool @($dllP, '--out', $repRo)
    $textRo = Read-Text $repRo
    Check 'A' 'A-13 --out 指向只读文件：写入失败，退出码 73；原文件内容不变' (($null -ne $rA13) -and ($rA13.Code -eq 73) -and ($textRo -eq 'old report')) (Get-ToolNote $rA13)

    # A-14：标准输出的管道在工具写报告之前已关闭：写出失败，退出码 73（spec 第 5 节）
    $rA14 = Invoke-ToolStdoutClosed @($dllP)
    Check 'A' 'A-14 标准输出的管道已关闭：写出失败，退出码 73' (($null -ne $rA14) -and ($rA14.Code -eq 73)) (Get-ToolNote $rA14)

    # A-15：退出码 70（内部错误）。测试开关 BS_PLATFORM_SCAN_TEST_FAIL=1 让检查阶段人为失败（spec 第 5 节）。
    # 只在这一次运行时设置，运行后删除；失败时不应该写出报告文件。
    $repA15 = Join-Path $repDir 'a15.txt'
    $env:BS_PLATFORM_SCAN_TEST_FAIL = '1'
    try { $rA15 = Invoke-Tool @($dllP, '--out', $repA15) } finally { Remove-Item -Path Env:BS_PLATFORM_SCAN_TEST_FAIL -ErrorAction SilentlyContinue }
    $wroteA15 = Test-Path -LiteralPath $repA15
    Check 'A' 'A-15 测试开关 BS_PLATFORM_SCAN_TEST_FAIL=1（检查阶段失败）：退出码 70，错误输出含"内部错误"，没有写出报告文件' (($null -ne $rA15) -and ($rA15.Code -eq 70) -and ($rA15.Err -like '*内部错误*') -and (-not $wroteA15)) (Get-ToolNote $rA15)

    # P：P1 与 P0（输入：PinvokeA.dll）
    Check 'P' 'P-1 有 P1 发现时退出码仍为 0（spec 第 5 节；D5）' (($null -ne $rMain) -and ($rMain.Code -eq 0)) (Get-ToolNote $rMain)
    Check 'P' 'P-2 GetTickCount（kernel32.dll）：[高] P1' (Test-Line $blkP '\[高\]\s*P1.*GetTickCount.*kernel32') (Get-ToolNote $rMain)
    Check 'P' 'P-3 MessageBeep（user32，没有 .dll 后缀）：[高] P1' (Test-Line $blkP '\[高\]\s*P1.*MessageBeep.*user32') (Get-ToolNote $rMain)
    Check 'P' 'P-4 GetCurrentProcessId（KERNEL32.DLL，大写）：[高] P1' (Test-Line $blkP '\[高\]\s*P1.*GetCurrentProcessId.*KERNEL32') (Get-ToolNote $rMain)
    Check 'P' 'P-5 PutsWin（msvcrt.dll，入口名 puts）：[高] P1' (Test-Line $blkP '\[高\]\s*P1.*PutsWin.*msvcrt') (Get-ToolNote $rMain)
    Check 'P' 'P-6 RegOpen（advapi32.dll，入口名 RegOpenKeyExW）：[高] P1' (Test-Line $blkP '\[高\]\s*P1.*RegOpen.*advapi32') (Get-ToolNote $rMain)
    Check 'P' 'P-7 getpid（libc）：[信息] P0，不在高组' ((Test-Line $blkP '\[信息\]\s*P0.*getpid.*libc') -and (-not (Test-Line $blkP '\[高\].*getpid'))) (Get-ToolNote $rMain)
    Check 'P' 'P-8 sk_version（libSkiaSharp）：[信息] P0' (Test-Line $blkP '\[信息\]\s*P0.*sk_version.*libSkiaSharp') (Get-ToolNote $rMain)
    Check 'P' 'P-9 NotWindows（kernel32x.dll，名字像 kernel32 但不在列表里）：[信息] P0' (Test-Line $blkP '\[信息\]\s*P0.*NotWindows.*kernel32x') (Get-ToolNote $rMain)
    Check 'P' 'P-10 D3D11Stub（d3d11.dll，Windows 库但不在列表里，spec 第 9 节）：[信息] P0' (Test-Line $blkP '\[信息\]\s*P0.*D3D11Stub.*d3d11') (Get-ToolNote $rMain)
    Check 'P' 'P-11 汇总：P1 5、P0 4、R1 0、中 0、低 0' (($null -ne $blkP) -and ($null -ne $blkP.Summary) -and ($blkP.Summary.P1 -eq 5) -and ($blkP.Summary.P0 -eq 4) -and ($blkP.Summary.R1 -eq 0) -and ($blkP.Summary.Mid -eq 0) -and ($blkP.Summary.Low -eq 0)) (Get-ToolNote $rMain)
    Check 'P' 'P-12 每个 P/Invoke 方法一条：发现行共 9 条（P1 5 条 + P0 4 条）' ((Get-LineCount $blkP '^\s*\[(高|中|低|信息)\]\s*P[01]\b') -eq 9) (Get-ToolNote $rMain)

    # R：R1（输入：RegistryA.dll）
    $repR = Join-Path $repDir 'R.txt'
    $rR = Invoke-Tool @($dllR, '--out', $repR)
    $blkR = Get-Block (Parse-Report (Read-Text $repR)) 'RegistryA.dll'
    Check 'R' 'R-1 成员引用（Microsoft.Win32.Registry.CurrentUser、OpenSubKey；MemberRead）：[高] R1' (Test-Line $blkR '\[高\]\s*R1.*MemberRead') (Get-ToolNote $rR)
    Check 'R' 'R-2 类型引用（typeof(RegistryView)；ViewType）：[高] R1' (Test-Line $blkR '\[高\]\s*R1.*ViewType') (Get-ToolNote $rR)
    Check 'R' 'R-3 方法签名中的类型引用（RegistryKey 参数；KeyParam）：[高] R1' (Test-Line $blkR '\[高\]\s*R1.*KeyParam') (Get-ToolNote $rR)
    Check 'R' 'R-4 全名精确匹配：Fix.R.Registry 和 Microsoft.Win32.RegistryHelper 都不列出' (($null -ne $blkR) -and (-not (Test-Line $blkR 'R1.*(CustomRegistryUse|PrefixLookalike)'))) (Get-ToolNote $rR)
    $detR5 = Get-ToolNote $rR
    if ($null -ne $blkR) { $detR5 = '列出 ' + (Get-LineCount $blkR 'R1.*DeclaredOnly') + ' 条（已知局限下应为 0）' }
    Info 'R' 'R-5 已知局限：DeclaredOnly 只声明局部变量，不计（spec 第 4 节、第 9 节）' $detR5
    Check 'R' 'R-6 汇总：R1 3、P1 0、P0 0、中 0、低 0；R1 发现行共 3 条（每个方法一条）' (($null -ne $blkR) -and ($null -ne $blkR.Summary) -and ($blkR.Summary.R1 -eq 3) -and ($blkR.Summary.P1 -eq 0) -and ($blkR.Summary.P0 -eq 0) -and ($blkR.Summary.Mid -eq 0) -and ($blkR.Summary.Low -eq 0) -and ((Get-LineCount $blkR '^\s*\[(高|中|低|信息)\]\s*R1\b') -eq 3)) (Get-ToolNote $rR)

    # R-7 至 R-11：数组、ref/out 参数、多维数组、泛型实例、泛型方法的类型参数（输入：RegistryArrays.dll；2026-12-27 加入）
    $repRA = Join-Path $repDir 'RA.txt'
    $rRA = Invoke-Tool @($dllRA, '--out', $repRA)
    $blkRA = Get-Block (Parse-Report (Read-Text $repRA)) 'RegistryArrays.dll'
    $preA = '\[高\]\s*R1\s+Fix\.R\.Collections\.Arrays\.'
    $preG = '\[高\]\s*R1\s+Fix\.R\.Collections\.Generics\.'
    $sigT = '\s+签名含 Microsoft\.Win32\.RegistryKey$'
    $bodyT = '\s+Microsoft\.Win32\.RegistryKey$'
    $genT = '\s+成员泛型参数含 Microsoft\.Win32\.RegistryKey$'
    Check 'R' 'R-7 数组、ref、out 参数和返回数组：签名中的 RegistryKey 各一条（ArrParam、RefParam、OutParam、ArrRet）' ((Test-Line $blkRA ($preA + 'ArrParam' + $sigT)) -and (Test-Line $blkRA ($preA + 'RefParam' + $sigT)) -and (Test-Line $blkRA ($preA + 'OutParam' + $sigT)) -and (Test-Line $blkRA ($preA + 'ArrRet' + $sigT))) (Get-ToolNote $rRA)
    Check 'R' 'R-8 多维数组 RegistryKey[,] 与泛型列表的数组 List<RegistryKey>[]：签名中的 RegistryKey 各一条（MultiArr、ListArrParam）' ((Test-Line $blkRA ($preA + 'MultiArr' + $sigT)) -and (Test-Line $blkRA ($preA + 'ListArrParam' + $sigT))) (Get-ToolNote $rRA)
    Check 'R' 'R-9 方法体中的 typeof(RegistryKey[]) 与 new RegistryKey[1]：各一条，依据为 Microsoft.Win32.RegistryKey（TypeOfArr、NewArr）' ((Test-Line $blkRA ($preA + 'TypeOfArr' + $bodyT)) -and (Test-Line $blkRA ($preA + 'NewArr' + $bodyT))) (Get-ToolNote $rRA)
    Check 'R' 'R-10 泛型方法的类型参数：GenM<RegistryKey>() 一条（成员泛型参数含）；GenM<int>() 与 typeof(int[]) 不列出（GenCallPlain、Plain）' ((Test-Line $blkRA ($preG + 'GenCall' + $genT)) -and (-not (Test-Line $blkRA 'Generics\.(GenCallPlain|Plain)\b'))) (Get-ToolNote $rRA)
    Check 'R' 'R-11 汇总：R1 9、P1 0、P0 0、中 0、低 0；R1 发现行共 9 条（每个方法一条）' (($null -ne $blkRA) -and ($null -ne $blkRA.Summary) -and ($blkRA.Summary.R1 -eq 9) -and ($blkRA.Summary.P1 -eq 0) -and ($blkRA.Summary.P0 -eq 0) -and ($blkRA.Summary.Mid -eq 0) -and ($blkRA.Summary.Low -eq 0) -and ((Get-LineCount $blkRA '^\s*\[(高|中|低|信息)\]\s*R1\b') -eq 9)) (Get-ToolNote $rRA)

    # S：S1（输入：StringsA.dll）
    $repS = Join-Path $repDir 'S.txt'
    $rS = Invoke-Tool @($dllS, '--out', $repS)
    $blkS = Get-Block (Parse-Report (Read-Text $repS)) 'StringsA.dll'
    Check 'S' 'S-1 盘符路径（Drive）：[中] S1' (Test-Line $blkS ('\[中\]\s*S1.*Drive.*' + [regex]::Escape('C:\Temp\out.txt'))) (Get-ToolNote $rS)
    Check 'S' 'S-2 UNC 路径（Unc）：[中] S1' (Test-Line $blkS ('\[中\]\s*S1.*Unc.*' + [regex]::Escape('\\server\share\file.txt'))) (Get-ToolNote $rS)
    Check 'S' 'S-3 相对路径（Relative）：[低] S1' (Test-Line $blkS ('\[低\]\s*S1.*Relative.*' + [regex]::Escape('data\config.xml'))) (Get-ToolNote $rS)
    Check 'S' 'S-4 正则 \d+（RegexLike）：[低] S1' (Test-Line $blkS ('\[低\]\s*S1.*RegexLike.*' + [regex]::Escape('\d+'))) (Get-ToolNote $rS)
    Check 'S' 'S-5 运行时拼接（Concat）：字面量 \Temp 为 [低]，拼接结果不是中' ((Test-Line $blkS ('\[低\]\s*S1.*Concat.*' + [regex]::Escape('\Temp')))  -and (-not (Test-Line $blkS '\[中\].*Concat'))) (Get-ToolNote $rS)
    Check 'S' 'S-6 不列出：Plain、Escape（源码有 \n，运行时字符串不含反斜杠）、DriveOnly（只有 C:）' (($null -ne $blkS) -and (-not (Test-Line $blkS 'S1.*(Plain|Escape|DriveOnly)'))) (Get-ToolNote $rS)
    Check 'S' 'S-7 汇总：P1 0、P0 0、R1 0、中 2、低 3；S1 发现行共 5 条' (($null -ne $blkS) -and ($null -ne $blkS.Summary) -and ($blkS.Summary.P1 -eq 0) -and ($blkS.Summary.P0 -eq 0) -and ($blkS.Summary.R1 -eq 0) -and ($blkS.Summary.Mid -eq 2) -and ($blkS.Summary.Low -eq 3) -and ((Get-LineCount $blkS '^\s*\[(中|低)\]\s*S1\b') -eq 5)) (Get-ToolNote $rS)

    # F：文件夹（输入：in 文件夹，含 PinvokeA.dll、ExeA.exe、NativeSample.exe、broken.dll、sub\PinvokeB.dll）
    $repF = Join-Path $repDir 'F.txt'
    $rF = Invoke-Tool @($inDir, '--out', $repF)
    $textF = Read-Text $repF
    $blocksF = Parse-Report $textF
    $warnF = Get-WarnLines $textF
    Check 'F' 'F-1 文件夹：退出码 0（有跳过的文件也是 0）' (($null -ne $rF) -and ($rF.Code -eq 0)) (Get-ToolNote $rF)
    Check 'F' 'F-2 只看第一层：PinvokeA.dll、ExeA.exe 有段落；sub 里的 PinvokeB.dll 没有' (($null -ne (Get-Block $blocksF 'PinvokeA.dll')) -and ($null -ne (Get-Block $blocksF 'ExeA.exe')) -and ($null -eq (Get-Block $blocksF 'PinvokeB.dll'))) (Get-ToolNote $rF)
    $bNat = Get-Block $blocksF 'NativeSample.exe'
    $bBrk = Get-Block $blocksF 'broken.dll'
    Check 'F' 'F-3 原生文件（NativeSample.exe）和损坏文件（broken.dll）各有一段，段里一行 WARN，没有 SHA256 行；报告共 2 行 WARN' ((Test-Line $bNat '^\s*WARN:') -and (Test-Line $bBrk '^\s*WARN:') -and (-not (Test-Line $bNat '^SHA256:')) -and (-not (Test-Line $bBrk '^SHA256:')) -and ($warnF.Count -eq 2)) (Get-ToolNote $rF)
    Check 'F' 'F-4 托管的 ExeA.exe：[高] P1（MessageBeep，user32）' (Test-Line (Get-Block $blocksF 'ExeA.exe') '\[高\]\s*P1.*MessageBeep.*user32') (Get-ToolNote $rF)
    $repF2 = Join-Path $repDir 'F2.txt'
    $rF2 = Invoke-Tool @($spaceDir, '--out', $repF2)
    $blocksF2 = Parse-Report (Read-Text $repF2)
    Check 'F' 'F-5 路径含空格（in with space）：退出码 0；段落与 F-2 相同' (($null -ne $rF2) -and ($rF2.Code -eq 0) -and ($null -ne (Get-Block $blocksF2 'PinvokeA.dll')) -and ($null -ne (Get-Block $blocksF2 'ExeA.exe')) -and ($null -eq (Get-Block $blocksF2 'PinvokeB.dll'))) (Get-ToolNote $rF2)

    # E：独占锁定（锁定 locked 文件夹里的 PinvokeA.dll，整个 E 组期间保持锁定）
    $repE2 = Join-Path $repDir 'E2.txt'
    $rE1 = $null
    $rE2 = $null
    $lockErr = ''
    $fsLock = $null
    try {
        $fsLock = [IO.File]::Open($lockFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $rE1 = Invoke-Tool @($lockFile)
        $rE2 = Invoke-Tool @($lockDir, '--out', $repE2)
    }
    catch { $lockErr = $_.Exception.Message }
    finally { if ($null -ne $fsLock) { $fsLock.Close() } }
    $detE1 = Get-ToolNote $rE1
    if ($lockErr -ne '') { $detE1 = '锁定失败: ' + $lockErr }
    Check 'E' 'E-1 单个文件被独占锁定：退出码 66' (($null -ne $rE1) -and ($rE1.Code -eq 66)) $detE1
    $blocksE2 = Parse-Report (Read-Text $repE2)
    $bE2 = Get-Block $blocksE2 'PinvokeA.dll'
    Check 'E' 'E-2 文件夹里的文件全部被独占锁定（没有可检查的文件）：退出码 65；该文件有一段，段里一行 WARN（跳过）' (($null -ne $rE2) -and ($rE2.Code -eq 65) -and (Test-Line $bE2 '^\s*WARN:')) (Get-ToolNote $rE2)

    # E-3：空文件夹（顶层没有 .dll 或 .exe）：退出码 65；报告照常写出，有 NoFiles 行，没有段落（spec 第 2、5 节；2026-12-27 用户决定）
    $emptyDir = Join-Path $work 'empty'
    New-Item -ItemType Directory -Force -Path $emptyDir | Out-Null
    $repE3 = Join-Path $repDir 'E3.txt'
    $rE3 = Invoke-Tool @($emptyDir, '--out', $repE3)
    $textE3 = Read-Text $repE3
    Check 'E' 'E-3 空文件夹（顶层没有 .dll 或 .exe）：退出码 65；报告照常写出，标题行存在，有一行（文件夹顶层没有 .dll 或 .exe），没有段落' (($null -ne $rE3) -and ($rE3.Code -eq 65) -and ($null -ne $textE3) -and ($textE3 -match '(?m)^platform_scan 报告（只读）') -and ($textE3 -match '(?m)^（文件夹顶层没有 \.dll 或 \.exe）\s*$') -and (-not ($textE3 -match '(?m)^== '))) (Get-ToolNote $rE3)

    # D：确定性（同一输入运行两次）
    $d1 = Join-Path $repDir 'D1.txt'
    $d2 = Join-Path $repDir 'D2.txt'
    $rD1 = Invoke-Tool @($dllP, '--out', $d1)
    $rD2 = Invoke-Tool @($dllP, '--out', $d2)
    $hD1 = Get-Sha $d1
    $hD2 = Get-Sha $d2
    Check 'D' 'D-1 同一输入两次运行，报告的 SHA256 相同（逐字节相同）' (($null -ne $rD1) -and ($null -ne $rD2) -and ($hD1 -ne '') -and ($hD1 -eq $hD2)) (Get-ToolNote $rD1)

    # RO：只读（工具确实运行过，并且输入没有变化）
    $roAfter = Get-Snapshot $inDir
    $roOk = (($null -ne $rMain) -and ($roBefore -ne '') -and ($roBefore -eq $roAfter) -and ((Get-Sha $dllR) -eq $shaR0) -and ((Get-Sha $dllS) -eq $shaS0))
    Check 'RO' 'RO-1 运行前后：输入文件夹的文件列表和 SHA256 不变；RegistryA.dll、StringsA.dll 的 SHA256 不变' $roOk (Get-ToolNote $rMain)

    # T：ListDemo 发布版（应用自己的 DLL 的 P1 应为 0；依赖库只记录）
    $repTw = Join-Path $repDir 'T_win.txt'
    $rTw = Invoke-Tool @($pubWin, '--out', $repTw)
    $blocksTw = Parse-Report (Read-Text $repTw)
    $blkLdW = Get-Block $blocksTw 'ListDemo.dll'
    Check 'T' 'T-1 ListDemo（win-x64）：退出码 0，报告写出' (($null -ne $rTw) -and ($rTw.Code -eq 0) -and (Test-Path -LiteralPath $repTw)) (Get-ToolNote $rTw)
    Check 'T' 'T-2 应用自己的 ListDemo.dll：P1 为 0（汇总）' (($null -ne $blkLdW) -and ($null -ne $blkLdW.Summary) -and ($blkLdW.Summary.P1 -eq 0)) (Get-ToolNote $rTw)
    Check 'T' 'T-3 ListDemo.dll 的目标框架行含 8.0' (($null -ne $blkLdW) -and ($blkLdW.Target -match '8\.0')) (Get-ToolNote $rTw)
    Info 'T' 'T-4 依赖库的 P/Invoke（win-x64，只记录，不作为通过条件）' (Get-DepNote $blocksTw $rTw)

    $repTl = Join-Path $repDir 'T_linux.txt'
    $rTl = Invoke-Tool @($pubLin, '--out', $repTl)
    $blocksTl = Parse-Report (Read-Text $repTl)
    $blkLdL = Get-Block $blocksTl 'ListDemo.dll'
    Check 'T' 'T-5 ListDemo（linux-x64）：退出码 0；ListDemo.dll 的 P1 为 0' (($null -ne $rTl) -and ($rTl.Code -eq 0) -and ($null -ne $blkLdL) -and ($null -ne $blkLdL.Summary) -and ($blkLdL.Summary.P1 -eq 0)) (Get-ToolNote $rTl)
    Info 'T' 'T-6 依赖库的 P/Invoke（linux-x64，只记录，不作为通过条件）' (Get-DepNote $blocksTl $rTl)
}
catch {
    Check 'SETUP' '运行中出现异常' $false ($_.Exception.Message)
}
finally {
    if ($KeepWork) { Write-Host ('临时目录保留: ' + $work) }
    else { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host ''
Write-Host '=== platform_scan 基准结果 ===' -ForegroundColor Cyan
foreach ($r in $script:results) {
    $color = 'Gray'
    if ($r.State -eq 'PASS') { $color = 'Green' }
    elseif ($r.State -eq 'FAIL') { $color = 'Red' }
    elseif ($r.State -eq 'INFO') { $color = 'DarkCyan' }
    $line = '[' + $r.State + '] ' + $r.Test
    if ($r.Detail) { $line = $line + '  — ' + $r.Detail }
    Write-Host $line -ForegroundColor $color
}
Write-Host ''
$groups = @($script:results | ForEach-Object { $_.Group } | Select-Object -Unique)
$totalFail = 0
foreach ($g in $groups) {
    $rs = @($script:results | Where-Object { ($_.Group -eq $g) -and ($_.State -ne 'INFO') })
    $okN = @($rs | Where-Object { $_.State -eq 'PASS' }).Count
    $totalFail += ($rs.Count - $okN)
    Write-Host ('组 ' + $g + ': ' + $okN + '/' + $rs.Count + ' PASS')
}
Write-Host ('失败合计: ' + $totalFail)
if ($totalFail -gt 0) { exit 1 }
exit 0
