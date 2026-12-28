# ctor_param_check 基准（修订 4，2026-12-25；第二轮含 V-3，spec 15.12）
# spec: src\dotnet\ctor_param_check\spec.md 第 11 节和第 15 节
#
# 用法:  powershell -ExecutionPolicy Bypass -File tests\benchmarks\test_ctor_param_check.ps1 [-KeepWork]
# 退出码: 0 = 全部通过 | 1 = 有失败或 NOT RUN | 2 = 缺少测试源文件
#
# 被测工具: src\dotnet\ctor_param_check\ctor_param_check.exe（由 build.ps1 编译）。
#           工具没有构建时，工具相关的检查会 FAIL（信息为：工具尚未构建）。
#           B 组不依赖工具（只用 dist\bs.exe 和 STJ 测试程序）；它检验 spec 的"低"假设，
#           以及高、不列出两类的预测（修订 1 起），和修订 3 的探针（I-1、V-1、C-1、G-1）、修订 4 的探针（NS、V-2），第二轮的探针（V-3，spec 15.12），
#           修订 5 的探针（嵌套类访问、G-2、G-3，spec 15.16）。
#           修订 6 的探针（基类访问，spec 15.17）。
#
# 结果状态: PASS / FAIL；INFO = 只记录、不判定（B 组的 G-1、V-2 的 S-* 行、V-3 的探针行，以及嵌套类访问探针、G-2、G-3 和基类访问探针行）；NOT RUN = 条件没有出现（E14、E15），不算通过。
#
# 组别:
#   A  分类：CtorCheckA.dll（由 tests\test_files\ctor_param_check\a\Types.cs 编译）的每个类型的类别、
#      构造函数参数名、公开属性名、跳过计数、汇总、报告格式
#   I  接口（spec 15.1）：CtorCheckEdge.dll（由 edge\Edge.cs 编译）里，接口不列出，计入跳过计数的"接口"
#   V  protected internal 与 private protected（spec 15.2）；构造函数行写访问级别（D8）；protected internal 不列出（D10，修订 4）
#   G  字段（spec 15.3）：字段不列出，不计数
#   C  继承（spec 15.4）：修订 4 按 D10，protected internal 基类的派生类不列出；D4 规则 2（非公开派生类继承非公开基类的公开属性）留在高组并写继承行，不设继承组，汇总行不写继承数
#   N  嵌套类的有效可见性（spec 15.4 第 2 条，2026-12-27）：n\Nested.cs 编译成 CtorCheckN.dll（SETUP-4）；
#      internal 外层里的公开嵌套类，以及派生自非公开嵌套基类的类，按有效可见性计入规则 2（N1–N4、N6–N7 修复前应 FAIL，N5、N8 修复前后都应 PASS）
#   X  Avalonia 提示行（spec 15.5）：只在引用了 Avalonia* 程序集、且文件名不以 Avalonia 开头的 DLL 里出现；文字写"本段列出的"（X6）
#   B  与 STJ 对照：b\Program.cs 发布后用 bs.exe 保护，普通版和保护版各运行一次，比较往返结果；
#      修订 4 加 NS 组（只读基类，判定）、V-2 组（set 方法的崩溃范围，只记录，spec 15.11）和 V-3 组（第二轮，只记录，spec 15.12）
#   R  只读：输入的 SHA256 与文件列表前后不变；--out 位于输入文件夹之内 → 64 且不写文件
#   E  退出码：66 / 65 / 0+WARN / 64 / 73；被独占锁定 → 66；E14–E16（spec 15.6）；E17 标准输出的管道已关闭 → 73
#   F  文件夹：只看第一层的 DLL；路径含空格
#   T  目标框架："目录模式下 bs.exe 会保护"的标注（.NET 8 → 是；net6.0、netstandard2.0 → 否）
#   D  确定性：同一输入两次运行，报告逐字节相同
#
# 测试输入复制到临时目录后再编译，不在仓库里生成 bin、obj。运行结束后删除临时目录（加 -KeepWork 则保留）。

param([switch]$KeepWork)

$ErrorActionPreference = 'Stop'
$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$root      = (Resolve-Path (Join-Path $here '..\..')).Path
$fixSrc    = Join-Path $root 'tests\test_files\ctor_param_check'
$tool      = Join-Path $root 'src\dotnet\ctor_param_check\ctor_param_check.exe'
$bs        = Join-Path $root 'dist\bs.exe'
$distDir   = Join-Path $root 'dist'
$obfDll    = Join-Path $root 'dist\obfuscar\GlobalTools.dll'
$csc       = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$work      = Join-Path ([IO.Path]::GetTempPath()) ('bs_ctor_check_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$toolReady = Test-Path -LiteralPath $tool

if (-not (Test-Path -LiteralPath $fixSrc)) {
    Write-Host ('[缺少测试源文件] ' + $fixSrc) -ForegroundColor Red
    exit 2
}

$script:results = New-Object System.Collections.ArrayList

# 三种结果：Check 记 PASS 或 FAIL；Info 只记录（INFO）；NotRun 记 NOT RUN（条件没有出现，不算通过）
function Check([string]$group, [string]$name, [bool]$cond, [string]$detail = '') {
    $state = 'FAIL'
    if ($cond) { $state = 'PASS' }
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; State = $state; Detail = $detail })
}

function Info([string]$group, [string]$name, [string]$detail = '') {
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; State = 'INFO'; Detail = $detail })
}

function NotRun([string]$group, [string]$name, [string]$detail = '') {
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; State = 'NOT RUN'; Detail = $detail })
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

# 标准输出的读端在进程启动后立即关闭（E17）：工具写报告时管道已经断开。标准错误照常读取。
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

# 一个检查的说明：工具没有构建 / 输入没有准备好 / 没有运行 / 退出码
function Get-StepNote($r, [bool]$inputOk, [string]$inputName) {
    if (-not $toolReady) { return ('工具尚未构建: ' + $tool) }
    if (-not $inputOk) { return ($inputName + ' 没有准备好') }
    if ($null -eq $r) { return '没有运行' }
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

function Copy-Into([string]$src, [string]$dst) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
}

function Write-Truncated([string]$src, [string]$dst) {
    $bytes = [IO.File]::ReadAllBytes($src)
    $half = [int][math]::Floor($bytes.Length / 2)
    $cut = New-Object byte[] $half
    [Array]::Copy($bytes, $cut, $half)
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    [IO.File]::WriteAllBytes($dst, $cut)
}

# 解析报告文本。每个 "== 文件名 ==" 是一块；块里有目标框架、保护标注、[高][低] 列表（继承行写在高组条目下）、跳过计数、汇总、Avalonia 提示。
# 构造函数：Ctors 是参数名的数组（A 组用）；CtorSig 是 "参数名|访问级别" 的字符串（V 组用；没有标注时访问级别为空）。
function Parse-Report([string]$text) {
    $blocks = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return ,$blocks }
    $cur = $null
    $cat = $null
    $item = $null
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^== (.+) ==\s*$') {
            $cur = @{ File = $Matches[1]; Items = (New-Object System.Collections.ArrayList); Target = $null; Protect = $null; Skip = $null; Summary = $null; Conclusion = $false; AvNote = $false; Text = '' }
            [void]$blocks.Add($cur)
            $cat = $null
            $item = $null
            continue
        }
        if ($null -eq $cur) { continue }
        $cur.Text += $line + "`n"
        if ($line -match '^目标框架:\s*(.*?)\s*$') { $cur.Target = $Matches[1]; $item = $null; continue }
        if ($line -match '目录模式下 bs\.exe 会保护:\s*(是|否)') { $cur.Protect = $Matches[1]; $item = $null; continue }
        if ($line -match '^\[(高·继承|高|低)\]') {
            $cat = $Matches[1]
            if ($cat -eq '高·继承') { $cat = '继承' }
            $item = $null
            continue
        }
        if ($line -match '^提示: 本程序集引用了 Avalonia。') { $cur.AvNote = $true; $item = $null; continue }
        if ($line -match '^\s+\d+\.\s+(\S+)\s+\[([^\]]*)\]') {
            $item = @{ Cat = $cat; Name = $Matches[1]; Vis = $Matches[2]; Ctors = (New-Object System.Collections.ArrayList); CtorSig = (New-Object System.Collections.ArrayList); Props = @(); InhBase = $null; InhProps = @(); Text = ($line + "`n") }
            [void]$cur.Items.Add($item)
            continue
        }
        if ($line -match '^\s+\.ctor\(.*\)\s*(?:\[([^\]]+)\])?\s*参数名（保护前）:\s*(.*?)\s*$') {
            $ctorAcc = [string]$Matches[1]
            $ctorNames = [string]$Matches[2]
            if ($null -ne $item) {
                [void]$item.Ctors.Add(@($ctorNames -split ',' | ForEach-Object { $_.Trim() }))
                [void]$item.CtorSig.Add($ctorNames.Trim() + '|' + $ctorAcc)
                $item.Text += $line + "`n"
            }
            continue
        }
        if ($line -match '^\s+继承的公开属性（声明在 (.+?) 上）:\s*(.*?)\s*$') {
            $inhBase = $Matches[1]
            $inhList = $Matches[2]
            if ($null -ne $item) {
                $item.InhBase = $inhBase
                $item.InhProps = @($inhList -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
                $item.Text += $line + "`n"
            }
            continue
        }
        if ($line -match '^\s+公开属性:\s*(.*?)\s*$') {
            $propList = $Matches[1]
            if ($null -ne $item) {
                $item.Props = @($propList -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
                $item.Text += $line + "`n"
            }
            continue
        }
        if ($line -match '^跳过（不列出）:') {
            $g = 0; $d = 0; $a = 0; $i = 0
            if ($line -match '编译器生成\s*(\d+)') { $g = [int]$Matches[1] }
            if ($line -match '委托\s*(\d+)') { $d = [int]$Matches[1] }
            if ($line -match '接口\s*(\d+)') { $i = [int]$Matches[1] }
            if ($line -match 'Avalonia 规则跳过\s*(\d+)') { $a = [int]$Matches[1] }
            $cur.Skip = @{ Gen = $g; Del = $d; Av = $a; If = $i }
            $item = $null
            continue
        }
        if ($line -match '^汇总:\s*高\s*(\d+)\D+低\s*(\d+)(?:\D+继承\s*(\d+))?') {
            $hi = [int]$Matches[1]
            $lo = [int]$Matches[2]
            $inh = -1
            if ($Matches[3]) { $inh = [int]$Matches[3] }
            $cur.Summary = @{ High = $hi; Low = $lo; Inh = $inh }
            $item = $null
            continue
        }
        if ($line.Trim() -eq '结论: 列出的类型可能受影响。是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。') {
            $cur.Conclusion = $true
            $item = $null
            continue
        }
        if ($null -ne $item) { $item.Text += $line + "`n" }
    }
    return ,$blocks
}

function Get-Block($blocks, [string]$file) {
    foreach ($b in @($blocks)) { if ($b.File -eq $file) { return $b } }
    return $null
}

# 报告里按全名找一个列出的类型；找不到或重复时返回 $null
function Get-ItemByName($blk, [string]$name) {
    if ($null -eq $blk) { return $null }
    $hits = @($blk.Items | Where-Object { $_.Name -ceq $name })
    if ($hits.Count -eq 1) { return $hits[0] }
    return $null
}

# 解析 STJ 测试程序的输出：CASE|<编号>|OK|<JSON>、CASE|<编号>|FAIL|<原因>，或 CASE|<编号>|INFO|<JSON>
function Get-Cases([string]$text) {
    $map = @{}
    if ($null -eq $text) { return $map }
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^CASE\|([^|]+)\|(OK|FAIL|INFO)\|(.*)$') { $map[$Matches[1]] = @{ Status = $Matches[2]; Detail = $Matches[3] } }
    }
    return $map
}

function Get-RunNote($r) {
    if ($null -eq $r) { return '没有运行' }
    return ('退出码 ' + $r.Code)
}

function Get-CodeText($r) {
    if ($null -eq $r) { return '无' }
    return [string]$r.Code
}

$setupError = $null
$dllA = ''; $dllT6 = ''; $dllStd = ''; $dllSub = ''
$dllEdge = ''; $dllStub = ''; $dllUses = ''; $dllUsesAv = ''; $fXBoth = ''
$fA = ''; $fMixed = ''; $fBroken = ''; $fEmpty = ''; $fSub = ''; $fSpace = ''; $fExisting = ''
$junkFile = ''; $nativeFile = ''; $truncFile = ''; $lockFile = ''
$edgeBuildOk = $false
$xOk = $false

try {
    try {
        New-Item -ItemType Directory -Force -Path $work | Out-Null
        Copy-Item -LiteralPath $fixSrc -Destination (Join-Path $work 'src') -Recurse -Force

        $outA = Join-Path $work 'out_a'
        $bA = Invoke-Exe 'dotnet' @('build', (Join-Path $work 'src\a\CtorCheckA.csproj'), '-c', 'Release', '-o', $outA, '--nologo', '-v', 'q')
        if ($bA.Code -ne 0) { throw ('dotnet build 失败（CtorCheckA）: ' + (Short ($bA.Out + ' ' + $bA.Err))) }
        $dllA = Join-Path $outA 'CtorCheckA.dll'

        $outCsc = Join-Path $work 'out_csc'
        New-Item -ItemType Directory -Force -Path $outCsc | Out-Null
        foreach ($n in @('Tfm6', 'TfmStd20', 'SubOnly')) {
            $c = Invoke-Exe $csc @('/nologo', '/target:library', ('/out:' + (Join-Path $outCsc ($n + '.dll'))), (Join-Path $work ('src\csc\' + $n + '.cs')))
            if ($c.Code -ne 0) { throw ('csc 编译失败: ' + $n + ' ' + (Short $c.Out)) }
        }
        $dllT6  = Join-Path $outCsc 'Tfm6.dll'
        $dllStd = Join-Path $outCsc 'TfmStd20.dll'
        $dllSub = Join-Path $outCsc 'SubOnly.dll'

        $in = Join-Path $work 'in'
        $truncFile = Join-Path $in 'trunc\broken.dll'
        Write-Truncated $dllA $truncFile
        $fA = Join-Path $in 'f_a'
        Copy-Into $dllA (Join-Path $fA 'CtorCheckA.dll')
        $fMixed = Join-Path $in 'f_mixed'
        Copy-Into $dllA (Join-Path $fMixed 'CtorCheckA.dll')
        Copy-Into $truncFile (Join-Path $fMixed 'broken.dll')
        $fBroken = Join-Path $in 'f_broken'
        Copy-Into $truncFile (Join-Path $fBroken 'broken.dll')
        $fEmpty = Join-Path $in 'f_empty'
        New-Item -ItemType Directory -Force -Path $fEmpty | Out-Null
        $fSub = Join-Path $in 'f_sub'
        Copy-Into $dllA (Join-Path $fSub 'CtorCheckA.dll')
        Copy-Into $dllSub (Join-Path $fSub 'deep\SubOnly.dll')
        $fSpace = Join-Path $in 'f with space'
        Copy-Into $dllA (Join-Path $fSpace 'CtorCheckA.dll')
        $junkFile = Join-Path $in 'junk\notdotnet.dll'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $junkFile) | Out-Null
        [IO.File]::WriteAllText($junkFile, 'This is plain text, not a .NET assembly.', (New-Object Text.UTF8Encoding($false)))
        $nativeFile = Join-Path $in 'native\kernel32.dll'
        Copy-Into (Join-Path $env:SystemRoot 'System32\kernel32.dll') $nativeFile
        $lockFile = Join-Path $in 'locked\CtorCheckA.dll'
        Copy-Into $dllA $lockFile
        $fExisting = Join-Path $work 'existing_out'
        New-Item -ItemType Directory -Force -Path $fExisting | Out-Null
    }
    catch {
        $setupError = $_.Exception.Message
        Check 'SETUP' '准备测试输入（构建 CtorCheckA、csc 合成程序集、复制输入）' $false $setupError
    }

    if ($null -eq $setupError) {
        Check 'SETUP' '准备测试输入（构建 CtorCheckA、csc 合成程序集、复制输入）' $true ''
    }

    # SETUP-2：修订 3 的边缘情况类型（edge\Edge.cs，I、V、G、C 组的分类输入；B 组也用它）
    $outEdge = Join-Path $work 'out_edge'
    $bEdge = $null
    try {
        $bEdge = Invoke-Exe 'dotnet' @('build', (Join-Path $work 'src\edge\CtorCheckEdge.csproj'), '-c', 'Release', '-o', $outEdge, '--nologo', '-v', 'q')
        $edgeBuildOk = (($bEdge.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $outEdge 'CtorCheckEdge.dll')))
        if ($edgeBuildOk) { $dllEdge = Join-Path $outEdge 'CtorCheckEdge.dll' }
    }
    catch { $edgeBuildOk = $false }
    $edgeDetail = '没有运行'
    if ($null -ne $bEdge) { $edgeDetail = ('退出码 ' + $bEdge.Code + ' ' + (Short ($bEdge.Out + ' ' + $bEdge.Err))) }
    Check 'SETUP' 'SETUP-2 构建 CtorCheckEdge.dll（edge\Edge.cs，修订 3 的边缘情况类型）' $edgeBuildOk $edgeDetail

    # SETUP-3：X 组的假程序集。Avalonia.Stub.dll 的文件名以 Avalonia 开头；UsesAvalonia.dll 引用它；
    # Avalonia.UsesStub.dll 也引用它，但文件名以 Avalonia 开头（测"文件名"规则，spec 15.5）。
    $outX = Join-Path $work 'out_x'
    $dllStub = Join-Path $outX 'Avalonia.Stub.dll'
    $dllUses = Join-Path $outX 'UsesAvalonia.dll'
    $dllUsesAv = Join-Path $outX 'Avalonia.UsesStub.dll'
    $xDetail = '没有运行'
    try {
        New-Item -ItemType Directory -Force -Path $outX | Out-Null
        $cs1 = Invoke-Exe $csc @('/nologo', '/target:library', ('/out:' + $dllStub), (Join-Path $work 'src\x\Avalonia.Stub.cs'))
        $cs2 = Invoke-Exe $csc @('/nologo', '/target:library', ('/reference:' + $dllStub), ('/out:' + $dllUses), (Join-Path $work 'src\x\UsesAvalonia.cs'))
        $cs3 = Invoke-Exe $csc @('/nologo', '/target:library', ('/reference:' + $dllStub), ('/out:' + $dllUsesAv), (Join-Path $work 'src\x\UsesAvalonia.cs'))
        $xDetail = ('csc 退出码 ' + $cs1.Code + ' / ' + $cs2.Code + ' / ' + $cs3.Code + '；' + (Short ($cs1.Out + ' ' + $cs1.Err + ' ' + $cs2.Out + ' ' + $cs2.Err + ' ' + $cs3.Out + ' ' + $cs3.Err)))
        if (($cs1.Code -eq 0) -and ($cs2.Code -eq 0) -and ($cs3.Code -eq 0)) {
            $fXBoth = Join-Path $work 'in\x_both'
            Copy-Into $dllUses (Join-Path $fXBoth 'UsesAvalonia.dll')
            Copy-Into $dllStub (Join-Path $fXBoth 'Avalonia.Stub.dll')
            $xOk = $true
        }
    }
    catch { $xDetail = $_.Exception.Message }
    Check 'SETUP' 'SETUP-3 编译 X 组的假程序集（Avalonia.Stub.dll、UsesAvalonia.dll、Avalonia.UsesStub.dll）' $xOk $xDetail

    # SETUP-4：N 组的嵌套类固定装置（n\Nested.cs，spec 15.4 第 2 条）。用 csc 编译成 CtorCheckN.dll。
    $outN = Join-Path $work 'out_n'
    $dllN = Join-Path $outN 'CtorCheckN.dll'
    $nOk = $false
    $nDetail = '没有运行'
    try {
        New-Item -ItemType Directory -Force -Path $outN | Out-Null
        $cN = Invoke-Exe $csc @('/nologo', '/target:library', ('/out:' + $dllN), (Join-Path $work 'src\n\Nested.cs'))
        $nOk = (($cN.Code -eq 0) -and (Test-Path -LiteralPath $dllN))
        $nDetail = ('csc 退出码 ' + $cN.Code + ' ' + (Short ($cN.Out + ' ' + $cN.Err)))
    }
    catch { $nDetail = $_.Exception.Message }
    Check 'SETUP' 'SETUP-4 编译 N 组的嵌套类固定装置（n\Nested.cs → CtorCheckN.dll，spec 15.4 第 2 条）' $nOk $nDetail

    # ================= A 分类 =================
    $repA = Join-Path $work 'r_a.txt'
    $rA = Invoke-Tool @($dllA, '--out', $repA)
    $textA = Read-Text $repA
    $blocksA = Parse-Report $textA
    $blkA = Get-Block $blocksA 'CtorCheckA.dll'

    Check 'A' 'A0-1 CtorCheckA.dll：退出码 0，写出报告' (($null -ne $rA) -and ($rA.Code -eq 0) -and (Test-Path -LiteralPath $repA)) (Get-ToolNote $rA)
    Check 'A' 'A0-2 报告第一行是标题，并写明只读' (($null -ne $textA) -and ($textA -match '(?m)^ctor_param_check 报告（只读')) (Get-ToolNote $rA)
    Check 'A' 'A0-3 报告里的 SHA256 与输入文件一致' (($null -ne $textA) -and ($textA -match ('SHA256:\s*' + (Get-Sha $dllA)))) (Get-ToolNote $rA)
    Check 'A' 'A0-4 报告只写文件名，不写输入的绝对路径' (($null -ne $textA) -and (-not $textA.Contains($work)) -and ($textA -match '== CtorCheckA\.dll ==')) (Get-ToolNote $rA)
    Check 'A' 'A0-5 报告有结论行（只提示，要看目标程序是否真的用 STJ 序列化）' (($null -ne $textA) -and ($textA -match '结论: 列出的类型可能受影响。是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。')) (Get-ToolNote $rA)
    $rAOut = Invoke-Tool @($dllA)
    Check 'A' 'A0-6 不带 --out：报告输出到控制台，退出码 0' (($null -ne $rAOut) -and ($rAOut.Code -eq 0) -and ($rAOut.Out -match 'ctor_param_check 报告')) (Get-ToolNote $rAOut)

    # 每个类型的期望类别、构造函数参数名、公开属性名（依据：spec 5.3 的规则，以及 Types.cs 编译后的实际元数据；
    # 2026-12-24 用反射转储核对过：高 19、低 3、跳过 编译器生成 1 / 委托 2 / Avalonia 3）。低类别的类型是公开的，不写公开属性。
    $expA = @(
        @{ Name = 'CtorCheck.Fixture.OnlyParam';               Cat = '高'; Ctors = @('name, count'); Props = @('Name', 'Count') }
        @{ Name = 'CtorCheck.Fixture.MidRisk';                 Cat = '高'; Ctors = @('name');        Props = @('Name') }
        @{ Name = 'CtorCheck.Fixture.InternalDto';             Cat = '高'; Ctors = @();              Props = @('Name', 'Count') }
        @{ Name = 'CtorCheck.Fixture.GetOnlyDto';              Cat = '高'; Ctors = @();              Props = @('Id') }
        @{ Name = 'CtorCheck.Fixture.TwoParamCtors';           Cat = '高'; Ctors = @('a', 'a, b');   Props = @('A', 'B') }
        @{ Name = 'CtorCheck.Fixture.PubLowInternalCtor';      Cat = '低'; Ctors = @('x');           Props = @() }
        @{ Name = 'CtorCheck.Fixture.AnnotatedInternal';       Cat = '低'; Ctors = @('name');        Props = @() }
        @{ Name = 'CtorCheck.Fixture.SealedPubRec';            Cat = '低'; Ctors = @('Name', 'original'); Props = @() }
        @{ Name = 'CtorCheck.Fixture.IntRec';                  Cat = '高'; Ctors = @('Name', 'original'); Props = @('Name') }
        @{ Name = 'CtorCheck.Fixture.Box`1';                   Cat = '高'; Ctors = @('value');       Props = @('Value') }
        @{ Name = 'CtorCheck.Fixture.Pt';                      Cat = '高'; Ctors = @('x, y');        Props = @('X', 'Y') }
        @{ Name = 'CtorCheck.Fixture.AbsBase';                 Cat = '高'; Ctors = @('name');        Props = @('Name'); Note = '抽象类型通常不直接创建' }
        @{ Name = 'CtorCheck.Fixture.OuterInt/ProtInnerInInt'; Cat = '高'; Ctors = @('x');           Props = @('X') }
        @{ Name = 'CtorCheck.Fixture.OuterPub2/IntInner';      Cat = '高'; Ctors = @('x');           Props = @('X') }
        @{ Name = 'CtorCheck.Fixture.OuterInt2/PubInner';      Cat = '高'; Ctors = @('x');           Props = @('X') }
        @{ Name = 'AvaloniaApp.TrapApp';                       Cat = '高'; Ctors = @('s');           Props = @('S') }
        @{ Name = 'CompiledAvaloniaXamlHelper.TrapHelper';     Cat = '高'; Ctors = @('s');           Props = @('S') }
        @{ Name = 'MyApp.Avalonia.TrapMy';                     Cat = '高'; Ctors = @('s');           Props = @('S') }
    )
    foreach ($row in $expA) {
        $hits = @()
        if ($null -ne $blkA) { $hits = @($blkA.Items | Where-Object { $_.Name -ceq $row.Name }) }
        $wantCtorText = '无'
        if ($row.Ctors.Count -gt 0) { $wantCtorText = ($row.Ctors -join ' | ') }
        $wantPropText = '无'
        if ($row.Props.Count -gt 0) { $wantPropText = ($row.Props -join ', ') }
        $label = 'A ' + $row.Name + ' → [' + $row.Cat + ']，参数名 ' + $wantCtorText + '，公开属性 ' + $wantPropText
        if ($hits.Count -ne 1) {
            Check 'A' $label $false ('列出 ' + $hits.Count + ' 次（应为 1 次）；' + (Get-ToolNote $rA))
            continue
        }
        $it = $hits[0]
        $problems = @()
        if ($it.Cat -ne $row.Cat) { $problems += ('类别 ' + $it.Cat + '，应为 ' + $row.Cat) }
        $gotNames = @($it.Ctors | ForEach-Object { ($_ -join ', ') } | Sort-Object)
        $wantNames = @($row.Ctors | Sort-Object)
        if (($gotNames -join ' | ') -ne ($wantNames -join ' | ')) { $problems += ('参数名 ' + ($gotNames -join ' | ') + '，应为 ' + ($wantNames -join ' | ')) }
        $gotProps = @($it.Props | Sort-Object)
        $wantProps = @($row.Props | Sort-Object)
        if (($gotProps -join ', ') -ne ($wantProps -join ', ')) { $problems += ('公开属性 ' + ($gotProps -join ', ') + '，应为 ' + ($wantProps -join ', ')) }
        if ($row.ContainsKey('Note') -and ($it.Text -notlike ('*' + $row.Note + '*'))) { $problems += ('缺少备注：' + $row.Note) }
        Check 'A' $label ($problems.Count -eq 0) ($problems -join '；')
    }

    # 不列出：没有带参数的构造函数，或属于 spec 5.1 / 5.3 的"不列出"情形（公开 + public/protected 构造函数，等）
    # 不列出：没有带参数的构造函数，也没有可计入的公开实例属性；或公开类型；或被跳过（跳过的计入跳过计数，不在这里）。
    # PropEdge：静态属性、索引器、字段、私有属性都不计。InheritedOnly：属性声明在公开基类上，不计。
    $expNotListed = @(
        'CtorCheck.Fixture.PubPublicCtor', 'CtorCheck.Fixture.PubProtCtor', 'CtorCheck.Fixture.PubRec', 'CtorCheck.Fixture.PubAbs',
        'CtorCheck.Fixture.OuterPub/ProtInner', 'CtorCheck.Fixture.OuterPub', 'CtorCheck.Fixture.OuterPub2',
        'CtorCheck.Fixture.OuterInt', 'CtorCheck.Fixture.OuterInt2',
        'CtorCheck.Fixture.Iter', 'CtorCheck.Fixture.Iter/<Count3>d__0',
        'CtorCheck.Fixture.AsyncHolder', 'CtorCheck.Fixture.AsyncHolder/<Work>d__0',
        'CtorCheck.Fixture.AnonHolder', 'CtorCheck.Fixture.LinqHolder',
        'CtorCheck.Fixture.PubHandler', 'CtorCheck.Fixture.CalcOp',
        'Avalonia.Fake.AvHidden', 'CompiledAvaloniaXaml.XamlHolder', 'CompiledAvaloniaXaml.XamlHolder/Inner',
        'CtorCheck.Fixture.PropEdge', 'CtorCheck.Fixture.InheritedOnly', 'CtorCheck.Fixture.PublicBase'
    )
    $listedA = @()
    if ($null -ne $blkA) { $listedA = @($blkA.Items | ForEach-Object { $_.Name }) }
    $wrongA = @($expNotListed | Where-Object { $listedA -ccontains $_ })
    Check 'A' ('不列出：以下 ' + $expNotListed.Count + ' 个名字都不在列表里（含编译器生成、委托、Avalonia 规则、静态类，以及没有带参数构造函数也没有公开实例属性的类型）') (($null -ne $blkA) -and ($wrongA.Count -eq 0)) ('错误列出: ' + ($wrongA -join ', ') + '；' + (Get-ToolNote $rA))

    # 匿名类型：有属性的 4 个都是 [高]（含 LINQ 生成的类型，它的属性名 <>h__TransparentIdentifier0 也要照常处理）；空匿名类型不列出
    $anonItems = @()
    if ($null -ne $blkA) { $anonItems = @($blkA.Items | Where-Object { $_.Name -like '<>f__AnonymousType*' }) }
    $anonCtorNames = @()
    foreach ($ai in $anonItems) { foreach ($cn in $ai.Ctors) { $anonCtorNames += ($cn -join ', ') } }
    $anonWant = @('<>h__TransparentIdentifier0, c', 'Name, Count', 'a, b', 'a, b, c')
    $anonAllHigh = (@($anonItems | Where-Object { $_.Cat -ne '高' })).Count -eq 0
    $gotAnon = (@($anonCtorNames | Sort-Object)) -join ' | '
    $wantAnon = (@($anonWant | Sort-Object)) -join ' | '
    $anonOk = (($anonItems.Count -eq 4) -and $anonAllHigh -and ($gotAnon -eq $wantAnon))
    Check 'A' '匿名类型：有属性的 4 个都是 [高]，参数名正确；空匿名类型不列出' $anonOk ('列出 ' + $anonItems.Count + ' 个（应为 4）；参数名 ' + $gotAnon + '；' + (Get-ToolNote $rA))

    $skipOk = (($null -ne $blkA) -and ($null -ne $blkA.Skip) -and ($blkA.Skip.Gen -eq 1) -and ($blkA.Skip.Del -eq 2) -and ($blkA.Skip.Av -eq 3))
    $skipGot = ''
    if (($null -ne $blkA) -and ($null -ne $blkA.Skip)) { $skipGot = ('编译器生成 ' + $blkA.Skip.Gen + '，委托 ' + $blkA.Skip.Del + '，Avalonia ' + $blkA.Skip.Av) }
    Check 'A' '跳过计数：编译器生成 1、委托 2、Avalonia 规则跳过 3（只计数，不列出）' $skipOk ($skipGot + '；' + (Get-ToolNote $rA))
    $sumOk = (($null -ne $blkA) -and ($null -ne $blkA.Summary) -and ($blkA.Summary.High -eq 19) -and ($blkA.Summary.Low -eq 3))
    $sumGot = ''
    if (($null -ne $blkA) -and ($null -ne $blkA.Summary)) { $sumGot = ('高 ' + $blkA.Summary.High + '，低 ' + $blkA.Summary.Low) }
    Check 'A' '汇总：高 19、低 3（中已并入高）' $sumOk ($sumGot + '；' + (Get-ToolNote $rA))

    # ================= I 接口（spec 15.1）=================
    # 报告的类型都在 CtorCheckEdge.dll 里（edge\Edge.cs）。
    $repEdge = Join-Path $work 'r_edge.txt'
    $rEdge = $null
    if ($edgeBuildOk) { $rEdge = Invoke-Tool @($dllEdge, '--out', $repEdge) }
    $textEdge = Read-Text $repEdge
    $blkEdge = Get-Block (Parse-Report $textEdge) 'CtorCheckEdge.dll'
    $listedEdge = @()
    if ($null -ne $blkEdge) { $listedEdge = @($blkEdge.Items | ForEach-Object { $_.Name }) }
    $edgeNote = Get-StepNote $rEdge $edgeBuildOk 'CtorCheckEdge.dll（SETUP-2）'

    Check 'I' 'I1 内部接口 IFoo（有公开属性）：不列出' (($null -ne $blkEdge) -and ($listedEdge -cnotcontains 'CtorCheck.Edge.IFoo')) ($edgeNote + '；列出的类型: ' + ($listedEdge -join ', '))
    Check 'I' 'I2 公开接口 IPubFoo、无属性的接口 IMarker、公开实现类 FooPub、公开泛型容器 Holder`1：都不列出' (($null -ne $blkEdge) -and ($listedEdge -cnotcontains 'CtorCheck.Edge.IPubFoo') -and ($listedEdge -cnotcontains 'CtorCheck.Edge.IMarker') -and ($listedEdge -cnotcontains 'CtorCheck.Edge.FooPub') -and ($listedEdge -cnotcontains 'CtorCheck.Edge.Holder`1')) $edgeNote
    $fooInt = Get-ItemByName $blkEdge 'CtorCheck.Edge.FooInt'
    $fooIntOk = (($null -ne $fooInt) -and ($fooInt.Cat -eq '高') -and (($fooInt.Props -join ', ') -eq 'Name') -and (@($fooInt.Ctors | ForEach-Object { $_ -join ', ' }) -contains 'n'))
    Check 'I' 'I3 内部实现类 FooInt（带参数构造函数 + 公开属性）：[高]，参数名 n，公开属性 Name' $fooIntOk $edgeNote
    $skipEdge = $null
    if ($null -ne $blkEdge) { $skipEdge = $blkEdge.Skip }
    $ifGot = '无'
    if ($null -ne $skipEdge) { $ifGot = [string]$skipEdge.If }
    Check 'I' 'I4 跳过行写出"接口 2 个"（IFoo、IPubFoo 有公开属性；IMarker 没有属性，不计）' (($null -ne $skipEdge) -and ($skipEdge.If -eq 2)) ('接口计数 ' + $ifGot + '；' + $edgeNote)
    Check 'I' 'I5 跳过行仍写出 Avalonia 规则跳过 1（AvBase；只计数）' (($null -ne $skipEdge) -and ($skipEdge.Av -eq 1)) $edgeNote

    # ================= V protected internal / private protected（spec 15.2；修订 4：D10、D8）=================
    # D10：protected internal 按实测不列出（V-1a、V-1c 的保护版参数名和属性都保留）。
    $icV = Get-ItemByName $blkEdge 'CtorCheck.Edge.InternalPICtor'
    Check 'V' 'V1 OuterV/PI（protected internal 嵌套类，带参数构造函数）：不列出（D10）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterV/PI') $edgeNote
    Check 'V' 'V2 InternalPICtor 的构造函数行写 [protected internal]（D8：构造函数自己声明的级别）' (($null -ne $icV) -and ($icV.CtorSig -contains 'x|protected internal')) $edgeNote
    Check 'V' 'V3 PubLowPI、PubLowPIAnn（公开类型，protected internal 带参数构造函数）：都不列出（D10）' (($listedEdge -cnotcontains 'CtorCheck.Edge.PubLowPI') -and ($listedEdge -cnotcontains 'CtorCheck.Edge.PubLowPIAnn')) $edgeNote
    Check 'V' 'V4 InternalPICtor（内部类，公开属性 X）：[高]，标签 [internal]' (($null -ne $icV) -and ($icV.Cat -eq '高') -and ($icV.Vis -eq 'internal') -and (($icV.Props -join ', ') -eq 'X')) $edgeNote
    Check 'V' 'V5 公开构造函数的行也写访问级别：FooInt 的 n 行写 [public]（D8）' (($null -ne $fooInt) -and ($fooInt.CtorSig -contains 'n|public')) $edgeNote
    Check 'V' 'V6 PIPropOnly（只有 protected internal 属性，两个访问器都不是 public）：不列出' ($listedEdge -cnotcontains 'CtorCheck.Edge.PIPropOnly') $edgeNote
    $piMixed = Get-ItemByName $blkEdge 'CtorCheck.Edge.PIMixed'
    Check 'V' 'V7 PIMixed（get 是 public，set 是 protected internal）：[高]，公开属性 Name' (($null -ne $piMixed) -and ($piMixed.Cat -eq '高') -and (($piMixed.Props -join ', ') -eq 'Name')) $edgeNote
    $ppV = Get-ItemByName $blkEdge 'CtorCheck.Edge.OuterPP/PP'
    Check 'V' 'V8 OuterPP/PP（private protected 嵌套类，带参数构造函数）：[高]，标签 [private protected]' (($null -ne $ppV) -and ($ppV.Cat -eq '高') -and ($ppV.Vis -eq 'private protected')) $edgeNote

    # ================= G 字段（spec 15.3）=================
    $faG = Get-ItemByName $blkEdge 'CtorCheck.Edge.FieldAndProp'
    Check 'G' 'G1 FieldAndProp（公开字段 F + 公开属性 Name）：[高]，公开属性只有 Name（字段不列）' (($null -ne $faG) -and ($faG.Cat -eq '高') -and (($faG.Props -join ', ') -eq 'Name')) $edgeNote
    Check 'G' 'G2 OnlyFieldsDto（只有公开字段）：不列出' ($listedEdge -cnotcontains 'CtorCheck.Edge.OnlyFieldsDto') $edgeNote
    Check 'G' 'G3 报告里没有字段相关的行（字段不分类，报告不变）' (($null -ne $textEdge) -and (-not $textEdge.Contains('字段'))) $edgeNote

    # ================= C 继承（spec 15.4；修订 4：D10，继承组 D4 暂缓，见 15.11）=================
    # D10：protected internal 基类按公开处理，它的公开属性不计入。所以 C1–C4、C7 都不列出。
    # 继承组（[高·继承]）暂时没有成员：D4 规则 1 不可能出现（CS0060），规则 2 的情形 Edge.cs 里没有。
    Check 'C' 'C1 BaseC（protected internal 基类，声明了公开属性 Name）：不列出（D10）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/BaseC') $edgeNote
    Check 'C' 'C2 DerivedC（受保护派生类，继承 BaseC.Name）：不列出（D10）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/DerivedC') $edgeNote
    Check 'C' 'C3 DeepC（沿继承链两层，Name 声明在 BaseC 上）：不列出（D10）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/DeepC') $edgeNote
    Check 'C' 'C4 IntDerivedC（非公开派生类，继承 BaseC.Name）：不列出（D10：BaseC 按公开处理，不属于 D4 规则 2）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/IntDerivedC') $edgeNote
    Check 'C' 'C5 OverC（派生类覆盖了 Name）：不列出' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/OverC') $edgeNote
    Check 'C' 'C6 DerivedAv（非公开派生类，基类在 Avalonia 规则的命名空间里）：不列出（规则 4）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterAv/DerivedAv') $edgeNote
    Check 'C' 'C7 BaseV（protected internal，virtual 公开属性 Name）：不列出（D10）' ($listedEdge -cnotcontains 'CtorCheck.Edge.OuterC/BaseV') $edgeNote

    $gotHigh = @()
    $gotLow = @()
    $gotInh = @()
    if ($null -ne $blkEdge) {
        $gotHigh = @($blkEdge.Items | Where-Object { $_.Cat -eq '高' } | ForEach-Object { $_.Name } | Sort-Object)
        $gotLow = @($blkEdge.Items | Where-Object { $_.Cat -eq '低' } | ForEach-Object { $_.Name } | Sort-Object)
        $gotInh = @($blkEdge.Items | Where-Object { $_.Cat -eq '继承' } | ForEach-Object { $_.Name } | Sort-Object)
    }
    # 修订 4（D10）：protected internal 按公开处理，不列出。
    # 修订 4（D4 规则 2，2026-12-25 确认）：非公开派生类继承非公开基类的公开属性，留在高组（写继承行），不设继承组。
    $wantHigh = @('CtorCheck.Edge.FieldAndProp', 'CtorCheck.Edge.FooInt', 'CtorCheck.Edge.InhBaseInt', 'CtorCheck.Edge.InhDerivedInt', 'CtorCheck.Edge.InternalPICtor', 'CtorCheck.Edge.OuterPP/PP', 'CtorCheck.Edge.PIMixed' | Sort-Object)
    $wantLow = @()
    $wantInh = @()
    $setOk = (($gotHigh -join '|') -ceq ($wantHigh -join '|')) -and (($gotLow -join '|') -ceq ($wantLow -join '|')) -and (($gotInh -join '|') -ceq ($wantInh -join '|'))
    Check 'C' 'C8 列出的集合完全一致（D10、D4 规则 2）：高 7（含 InhBaseInt、InhDerivedInt、InternalPICtor；不含 BaseC、BaseV、OuterV/PI、PubLow*）、低 0、继承组 0' $setOk ('高: ' + ($gotHigh -join ', ') + '；低: ' + ($gotLow -join ', ') + '；继承: ' + ($gotInh -join ', ') + '；' + $edgeNote)
    $sumE = $null
    if ($null -ne $blkEdge) { $sumE = $blkEdge.Summary }
    $sumEText = '无汇总行'
    if ($null -ne $sumE) { $sumEText = ('高 ' + $sumE.High + '，低 ' + $sumE.Low) }
    Check 'C' 'C9 汇总行写 "汇总: 高 7，低 0"（修订 4：继承行不计数，D4 规则 2）' (($null -ne $sumE) -and ($sumE.High -eq 7) -and ($sumE.Low -eq 0)) ($sumEText + '；' + $edgeNote)
    # C10（修订 4，D4 规则 2，2026-12-25 确认）：InhDerivedInt 没有自己的属性，继承非公开基类 InhBaseInt 的公开属性 Name。
    # 报告应写：高，标签 [internal]，并有一行"继承的公开属性（声明在 CtorCheck.Edge.InhBaseInt 上）: Name"。
    $idInh = Get-ItemByName $blkEdge 'CtorCheck.Edge.InhDerivedInt'
    $c10ok = (($null -ne $idInh) -and ($idInh.Cat -eq '高') -and ($idInh.Vis -eq 'internal') -and ($idInh.InhBase -ceq 'CtorCheck.Edge.InhBaseInt') -and (($idInh.InhProps -join ', ') -ceq 'Name'))
    $c10Got = '报告里没有这个类型'
    if ($null -ne $idInh) { $c10Got = ('[' + $idInh.Cat + '] [' + $idInh.Vis + ']；继承行：' + $idInh.InhBase + ' / ' + ($idInh.InhProps -join ', ')) }
    Check 'C' 'C10 InhDerivedInt（非公开派生类，继承非公开基类 InhBaseInt.Name）：高，标签 [internal]，有继承行（D4 规则 2）' $c10ok ($c10Got + '；' + $edgeNote)

    # ================= N 嵌套类的有效可见性（spec 15.4 第 2 条，2026-12-27）=================
    # 固定装置 n\Nested.cs：公开嵌套类放在 internal 外层里，按有效可见性计入规则 2。
    # 旧代码只看类型自己的声明（公开），会漏报 N1、N2、N3、N4、N6、N7；N5 和 N8 在旧代码上也通过（防止多报）。
    $repN = Join-Path $work 'r_n.txt'
    $rN = $null
    if ($nOk) { $rN = Invoke-Tool @($dllN, '--out', $repN) }
    $textN = Read-Text $repN
    $blkN = Get-Block (Parse-Report $textN) 'CtorCheckN.dll'
    $listedN = @()
    if ($null -ne $blkN) { $listedN = @($blkN.Items | ForEach-Object { $_.Name }) }
    $nNote = Get-StepNote $rN $nOk 'CtorCheckN.dll（SETUP-4）'

    $n1 = Get-ItemByName $blkN 'CtorCheck.Nested.NOuter1/NDerivedNested'
    $n1Got = '报告里没有这个类型'
    if ($null -ne $n1) { $n1Got = ('[' + $n1.Cat + '] [' + $n1.Vis + ']；继承行：' + $n1.InhBase + ' / ' + ($n1.InhProps -join ', ')) }
    $n1ok = (($null -ne $n1) -and ($n1.Cat -eq '高') -and ($n1.Vis -ceq 'public；外层类型非公开') -and ($n1.InhBase -ceq 'CtorCheck.Nested.NBaseTop') -and (($n1.InhProps -join ', ') -ceq 'Name'))
    Check 'N' 'N1 NOuter1/NDerivedNested（internal 外层里的公开嵌套类，派生自 internal 基类 NBaseTop.Name）：[高]，标签 [public；外层类型非公开]，继承行声明在 NBaseTop 上' $n1ok ($n1Got + '；' + $nNote)

    $n2 = Get-ItemByName $blkN 'CtorCheck.Nested.NDerivedTop'
    $n2Got = '报告里没有这个类型'
    if ($null -ne $n2) { $n2Got = ('[' + $n2.Cat + '] [' + $n2.Vis + ']；继承行：' + $n2.InhBase + ' / ' + ($n2.InhProps -join ', ')) }
    $n2ok = (($null -ne $n2) -and ($n2.Cat -eq '高') -and ($n2.Vis -ceq 'internal') -and ($n2.InhBase -ceq 'CtorCheck.Nested.NOuter2/NBaseNested') -and (($n2.InhProps -join ', ') -ceq 'Count'))
    Check 'N' 'N2 NDerivedTop（internal 顶层类，派生自 internal 外层里的公开嵌套类 NOuter2/NBaseNested.Count）：[高]，标签 [internal]，继承行声明在 NOuter2/NBaseNested 上' $n2ok ($n2Got + '；' + $nNote)

    $n3 = Get-ItemByName $blkN 'CtorCheck.Nested.NOuter6/NMid6'
    $n3Text = ''
    $n3Got = '报告里没有这个类型'
    if ($null -ne $n3) { $n3Text = $n3.Text; $n3Got = ('[' + $n3.Cat + '] [' + $n3.Vis + ']；公开属性：' + ($n3.Props -join ', ')) }
    $n3ok = (($null -ne $n3) -and ($n3.Cat -eq '高') -and (($n3.Props -join ', ') -ceq 'Tag') -and $n3Text.Contains('继承的公开属性（声明在 CtorCheck.Nested.NBaseTop 上）: Name'))
    Check 'N' 'N3 NOuter6/NMid6（internal 外层里的公开嵌套类，公开属性 Tag，派生自 NBaseTop）：[高]，公开属性 Tag，并有继承行（声明在 NBaseTop 上）: Name' $n3ok ($n3Got + '；' + $nNote)

    $n4 = Get-ItemByName $blkN 'CtorCheck.Nested.NDeep6'
    $n4Text = ''
    $n4Got = '报告里没有这个类型'
    if ($null -ne $n4) { $n4Text = $n4.Text; $n4Got = ('[' + $n4.Cat + '] [' + $n4.Vis + ']') }
    $n4ok = (($null -ne $n4) -and ($n4.Cat -eq '高') -and $n4Text.Contains('继承的公开属性（声明在 CtorCheck.Nested.NOuter6/NMid6 上）: Tag') -and $n4Text.Contains('继承的公开属性（声明在 CtorCheck.Nested.NBaseTop 上）: Name'))
    Check 'N' 'N4 NDeep6（internal 顶层类，派生自 NOuter6/NMid6）：[高]，两行继承：声明在 NOuter6/NMid6 上的 Tag，和声明在 NBaseTop 上的 Name（链上两层都计入）' $n4ok ($n4Got + '；' + $nNote)

    $negN = @('CtorCheck.Nested.NDerivedFromPub', 'CtorCheck.Nested.NOuter3/NBasePub', 'CtorCheck.Nested.NOuter4/NDerivedFromPubTop', 'CtorCheck.Nested.PublicBaseTop', 'CtorCheck.Nested.NBaseNoProp', 'CtorCheck.Nested.NDerivedNoProp')
    $negNHit = @($negN | Where-Object { $listedN -ccontains $_ })
    $n5ok = (($null -ne $blkN) -and ($negNHit.Count -eq 0))
    Check 'N' 'N5 负例：NDerivedFromPub、NOuter3/NBasePub、NOuter4/NDerivedFromPubTop、PublicBaseTop、NBaseNoProp、NDerivedNoProp 都不列出（基类有效公开，或基类没有公开属性）' $n5ok ($nNote + '；列出的负例: ' + ($negNHit -join ', '))

    $gotN = @()
    $lowN = @()
    if ($null -ne $blkN) {
        $gotN = @($blkN.Items | Where-Object { $_.Cat -eq '高' } | ForEach-Object { $_.Name } | Sort-Object)
        $lowN = @($blkN.Items | Where-Object { $_.Cat -eq '低' })
    }
    $wantN = @('CtorCheck.Nested.NBaseTop', 'CtorCheck.Nested.NDeep6', 'CtorCheck.Nested.NDerivedTop', 'CtorCheck.Nested.NOuter1/NDerivedNested', 'CtorCheck.Nested.NOuter2/NBaseNested', 'CtorCheck.Nested.NOuter6/NMid6' | Sort-Object)
    $setN = (($null -ne $blkN) -and (($gotN -join '|') -ceq ($wantN -join '|')) -and ($lowN.Count -eq 0))
    Check 'N' 'N6 列出的集合完全一致：高 6（NBaseTop、NOuter1/NDerivedNested、NOuter2/NBaseNested、NDerivedTop、NOuter6/NMid6、NDeep6），低 0' $setN ('高: ' + ($gotN -join ', ') + '；低: ' + $lowN.Count + '；' + $nNote)
    $sumN = $null
    if ($null -ne $blkN) { $sumN = $blkN.Summary }
    $sumNText = '无汇总行'
    if ($null -ne $sumN) { $sumNText = ('高 ' + $sumN.High + '，低 ' + $sumN.Low) }
    Check 'N' 'N7 汇总行写 "汇总: 高 6，低 0"（继承行不计数）' (($null -ne $sumN) -and ($sumN.High -eq 6) -and ($sumN.Low -eq 0)) ($sumNText + '；' + $nNote)
    Check 'N' 'N8 工具退出码为 0' (($null -ne $rN) -and ($rN.Code -eq 0)) $nNote

    # ================= X Avalonia 提示行（spec 15.5）=================
    $repX1 = Join-Path $work 'r_x1.txt'
    $rX1 = $null
    if ($xOk) { $rX1 = Invoke-Tool @($dllUses, '--out', $repX1) }
    $xU = Get-Block (Parse-Report (Read-Text $repX1)) 'UsesAvalonia.dll'
    Check 'X' 'X1 引用了 Avalonia.Stub 的 DLL（文件名不以 Avalonia 开头）：段落里有提示行' (($null -ne $xU) -and $xU.AvNote) (Get-StepNote $rX1 $xOk 'X 组假程序集（SETUP-3）')
    $textX1 = Read-Text $repX1
    Check 'X' 'X6 提示行写作"本段列出的非公开类型"，不写"上面列出的"（spec 15.5）' (($textX1 -match '本段列出的非公开类型若被绑定') -and ($textX1 -notmatch '上面列出的')) (Get-StepNote $rX1 $xOk 'X 组假程序集（SETUP-3）')

    $repX2 = Join-Path $work 'r_x2.txt'
    $rX2 = $null
    if ($xOk) { $rX2 = Invoke-Tool @($dllStub, '--out', $repX2) }
    $xS = Get-Block (Parse-Report (Read-Text $repX2)) 'Avalonia.Stub.dll'
    Check 'X' 'X2 Avalonia.Stub.dll（文件名以 Avalonia 开头，本身不引用 Avalonia）：没有提示行' (($null -ne $xS) -and (-not $xS.AvNote)) (Get-StepNote $rX2 $xOk 'X 组假程序集（SETUP-3）')

    Check 'X' 'X3 CtorCheckA.dll（不引用 Avalonia 程序集）：没有提示行' (($null -ne $blkA) -and (-not $blkA.AvNote)) (Get-ToolNote $rA)

    $repX4 = Join-Path $work 'r_x4.txt'
    $rX4 = $null
    if ($xOk) { $rX4 = Invoke-Tool @($fXBoth, '--out', $repX4) }
    $textX4 = Read-Text $repX4
    $x4U = Get-Block (Parse-Report $textX4) 'UsesAvalonia.dll'
    $x4S = Get-Block (Parse-Report $textX4) 'Avalonia.Stub.dll'
    Check 'X' 'X4 文件夹（两个 DLL）：提示行只在 UsesAvalonia.dll 的段落里，Avalonia.Stub.dll 的段落里没有' (($null -ne $x4U) -and ($null -ne $x4S) -and $x4U.AvNote -and (-not $x4S.AvNote)) (Get-StepNote $rX4 $xOk 'X 组假程序集（SETUP-3）')

    $repX5 = Join-Path $work 'r_x5.txt'
    $rX5 = $null
    if ($xOk) { $rX5 = Invoke-Tool @($dllUsesAv, '--out', $repX5) }
    $xV = Get-Block (Parse-Report (Read-Text $repX5)) 'Avalonia.UsesStub.dll'
    Check 'X' 'X5 文件名以 Avalonia 开头、但引用了 Avalonia.Stub 的 DLL：没有提示行（规则按文件名判断）' (($null -ne $xV) -and (-not $xV.AvNote)) (Get-StepNote $rX5 $xOk 'X 组假程序集（SETUP-3）')

    # ================= B 与 STJ 对照（不依赖工具）=================
    $bPub = Join-Path $work 'pub_b'
    $bOut = Join-Path $work 'out_b'
    $bpOk = $false
    $bp = $null
    if ($null -eq $setupError) {
        $bp = Invoke-Exe 'dotnet' @('publish', (Join-Path $work 'src\b\CtorCheckB.csproj'), '-c', 'Release', '-o', $bPub, '--nologo', '-v', 'q')
        $bpOk = (($bp.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $bPub 'CtorCheckB.dll')))
    }
    $bpDetail = '准备测试输入失败'
    if ($null -ne $bp) { $bpDetail = ('退出码 ' + $bp.Code + ' ' + (Short ($bp.Out + ' ' + $bp.Err))) }
    Check 'B' 'B0-1 发布 STJ 测试程序（net8.0，框架依赖；含 edge\Edge.cs 的探针类型）' $bpOk $bpDetail

    $bsRes = $null
    if ($bpOk -and (Test-Path -LiteralPath $bs) -and (Test-Path -LiteralPath $obfDll)) {
        $bsRes = Invoke-Exe $bs @('protect', $bPub, '--out', $bOut, '--bin-dir', $distDir, '--obfuscar', $obfDll)
    }
    $bsDetail = 'dist\bs.exe 或 GlobalTools.dll 缺失，或上一步失败'
    if ($null -ne $bsRes) { $bsDetail = ('退出码 ' + $bsRes.Code + ' ' + (Short ($bsRes.Out + ' ' + $bsRes.Err))) }
    Check 'B' 'B0-2 bs.exe protect（目录模式，Obfuscar 规则与 2B 相同）：退出码 0' (($null -ne $bsRes) -and ($bsRes.Code -eq 0)) $bsDetail

    $protDll = $null
    if (Test-Path -LiteralPath $bOut) {
        $pf = Get-ChildItem -LiteralPath $bOut -Recurse -Filter 'CtorCheckB.dll' -File | Select-Object -First 1
        if ($null -ne $pf) { $protDll = $pf.FullName }
    }
    $plainRun = $null
    if ($bpOk) { $plainRun = Invoke-Exe 'dotnet' @((Join-Path $bPub 'CtorCheckB.dll')) }
    $protRun = $null
    if ($null -ne $protDll) { $protRun = Invoke-Exe 'dotnet' @($protDll) }
    $plainMap = @{}
    if ($null -ne $plainRun) { $plainMap = Get-Cases $plainRun.Out }
    $protMap = @{}
    if ($null -ne $protRun) { $protMap = Get-Cases $protRun.Out }
    # 用例总数：修订 1 之前 18 个；修订 3 新增 I-1、V-1a/b/c、C-1a–e、G-1（INFO）共 10 个 → 28；
    #   修订 4 新增 NS-1–5（5 个，判定）和 V-2 的 S-*（10 个，INFO）→ 43。第二轮（spec 15.12）新增 V-3 的探针（10 个，INFO）→ 53。INFO 共 21 个（G-1、S-* 和 V-3 探针）。
    # 修订 5（spec 15.16）：新增嵌套类访问探针（7 个）、G-2、G-3（共 9 个，INFO）→ 62；INFO 共 30 个。
    # 修订 6（spec 15.17）：新增基类访问探针（6 个，INFO）→ 68；INFO 共 36 个。
    $bCaseTotal = 68
    Check 'B' ('B0-3 普通版运行：退出码 0，输出 ' + $bCaseTotal + ' 行 CASE（含 36 个 INFO）') (($null -ne $plainRun) -and ($plainRun.Code -eq 0) -and ($plainMap.Count -eq $bCaseTotal)) ((Get-RunNote $plainRun) + '；用例数 ' + $plainMap.Count)
    Check 'B' ('B0-4 保护版运行：退出码 0，输出 ' + $bCaseTotal + ' 行 CASE（含 36 个 INFO；修订 4：创建对象的异常不再让程序退出）') (($null -ne $protRun) -and ($protRun.Code -eq 0) -and ($protMap.Count -eq $bCaseTotal)) ((Get-RunNote $protRun) + '；用例数 ' + $protMap.Count)

    # 期望（spec 11 B 组，修订 1）：高（包括原来的中）→ 保护版失败、普通版成功；不列出 → 保护版成功。
    # 低（spec 5.3 的假设）：没有标记 → 保护版结果与普通版相同；带 [JsonConstructor] 标记 → 普通版 OK、保护版 FAIL。
    # 修订 3（spec 15）：I-1（接口，只做序列化）普通版和保护版 OK；V-1b 与普通版相同。
    # 修订 4（spec 15.11）：
    #   V-1a、V-1c 保护版 OK（D10：protected internal 不被隐藏，参数名和属性保留）。修订 3 的预测（V-1a、V-1c 保护版 FAIL）与实测相反。
    #   C-1a–e 保护版 FAIL，原因 create:MissingMethodException：外层类里调用基类的 set 方法时抛出。这不是 STJ 的问题，
    #     工具的分类检查也看不到它。修订 3 的预测（C-1d、C-1e 保护版 OK）与实测不符。
    #   NS-1、NS-2、NS-4 保护版 OK（基类只有 get，没有 set）；NS-3、NS-5 保护版 FAIL，原因 PropCount0Expected1（内部类的只读公开属性被隐藏）。
    #   S-*（V-2）只记录，不判定：见 G-1 之后的 INFO 循环。
    # 判断：往返结果相同，且 JSON 的属性数量等于期望（属性名不比较，因为 Obfuscar 可能改名）。
    # 历史（2026-12-24）：第一次红跑时 L-AnnotatedInternal 的期望写成"相同"，与假设矛盾，已改正；
    #   H-Pt 的往返比较原先不查属性数量，`{}` 被当成 OK，已加属性数量检查。
    #   修订 1 之前的红跑：中的样例（H-MidRisk）和只有公开属性的内部类（H-InternalPropsOnly）保护后都是 {}，与当时的预测相反；
    #   修订 1 把它们归入高，期望表随之更新。
    $bCases = @(
        @{ Id = 'H-OnlyParam';          Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-AnonProps';          Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-IntRec';             Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-Box';                Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-Pt';                 Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-NestedInternal';     Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-PubInnerInInternal'; Cat = '高';     Plain = 'OK';  Prot = 'FAIL' }
        @{ Id = 'H-MidRisk';            Cat = '高（原中，已并入）'; Plain = 'OK'; Prot = 'FAIL' }
        @{ Id = 'H-InternalPropsOnly';  Cat = '高（只有公开属性）'; Plain = 'OK'; Prot = 'FAIL' }
        @{ Id = 'H-GetOnlyProp';        Cat = '高（只读公开属性）'; Plain = 'OK'; Prot = 'FAIL' }
        @{ Id = 'PublicTypePublicCtor';      Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'PublicRecord';             Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'ProtectedNestedInPublic';  Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'NoPublicInstanceProps'; Cat = '不列出（没有可计入的公开实例属性）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'PropInheritedFromPublicBase'; Cat = '不列出（属性声明在公开基类上）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'L-PubLowInternalCtor'; Cat = '低';     Plain = 'ANY'; Prot = 'SAME' }
        @{ Id = 'L-SealedPubRec';       Cat = '低';     Plain = 'ANY'; Prot = 'SAME' }
        @{ Id = 'L-AnnotatedInternal';  Cat = '低（标记 [JsonConstructor]）'; Plain = 'OK'; Prot = 'FAIL' }
        @{ Id = 'I-1-HolderIface';      Cat = '接口（只做序列化；内层对象的属性个数，spec 15.1）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'V-1a-ProtIntNested';   Cat = '不列出（D10：protected internal 嵌套类，带参数构造函数）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'V-1b-PubLowPI';        Cat = '不列出（D10：protected internal 构造函数，无标记）'; Plain = 'ANY'; Prot = 'SAME' }
        @{ Id = 'V-1c-PubLowPIAnn';     Cat = '不列出（D10：protected internal 构造函数，[JsonConstructor]）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'C-1a-DerivedC';        Cat = '不列出（D10：受保护派生类，继承 protected internal 基类的属性，spec 15.4）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'create:MissingMethodException' }
        @{ Id = 'C-1b-DeepC';           Cat = '不列出（D10：沿继承链两层）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'create:MissingMethodException' }
        @{ Id = 'C-1c-IntDerivedC';     Cat = '不列出（D10：非公开派生类，继承的公开属性）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'create:MissingMethodException' }
        @{ Id = 'C-1d-OverC';           Cat = '不列出（派生类覆盖了属性）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'create:MissingMethodException' }
        @{ Id = 'C-1e-DerivedAv';       Cat = '不列出（基类在 Avalonia 规则的命名空间里）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'create:MissingMethodException' }
        @{ Id = 'NS-1-DerP';            Cat = '不列出（D10：受保护派生类，继承 protected internal 基类的只读属性）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'NS-2-DerI';            Cat = '不列出（D10：内部派生类，继承 protected internal 基类的只读属性）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'NS-3-DerII';           Cat = '内部派生类，继承内部基类的只读属性（D4 规则 2 的情形，已确认，见 15.4）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'PropCount0Expected1' }
        @{ Id = 'NS-4-BasePI';          Cat = '不列出（D10：protected internal 类型的只读属性）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'NS-5-BaseI';           Cat = '高（内部类型的只读公开属性）'; Plain = 'OK'; Prot = 'FAIL'; ProtReason = 'PropCount0Expected1' }
    )
    foreach ($c in $bCases) {
        $pl = $plainMap[$c.Id]
        $pr = $protMap[$c.Id]
        $want = '保护版与普通版结果相同'
        if ($c.Prot -ne 'SAME') {
            $want = ('普通版 ' + $c.Plain + '，保护版 ' + $c.Prot)
            if ($c.ContainsKey('ProtReason')) { $want = $want + '（原因 ' + $c.ProtReason + '）' }
        }
        $got = '无输出'
        $problems = @()
        if ($null -eq $pl) { $problems += '普通版没有这个用例的输出' }
        if ($null -eq $pr) { $problems += '保护版没有这个用例的输出' }
        if (($null -ne $pl) -and ($null -ne $pr)) {
            $got = ('普通版 ' + $pl.Status + '，保护版 ' + $pr.Status)
            if ($pr.Status -eq 'FAIL') { $got = $got + '（' + $pr.Detail + '）' }
            if (($c.Plain -eq 'OK') -and ($pl.Status -ne 'OK')) { $problems += '普通版应为 OK' }
            if (($c.Prot -eq 'OK') -and ($pr.Status -ne 'OK')) { $problems += ('保护版应为 OK（' + $pr.Detail + '）') }
            if (($c.Prot -eq 'FAIL') -and ($pr.Status -ne 'FAIL')) { $problems += ('保护版应为 FAIL（实际 ' + $pr.Status + '：' + $pr.Detail + '）') }
            if (($c.Prot -eq 'FAIL') -and $c.ContainsKey('ProtReason') -and ($pr.Status -eq 'FAIL') -and ($pr.Detail -ne $c.ProtReason)) { $problems += ('保护版原因应为 ' + $c.ProtReason + '，实际为 ' + $pr.Detail) }
            if (($c.Prot -eq 'SAME') -and ($pr.Status -ne $pl.Status)) { $problems += '保护版与普通版结果不同' }
        }
        Check 'B' ('B ' + $c.Id + '（' + $c.Cat + '）：' + $want) ($problems.Count -eq 0) ($got + '；' + ($problems -join '；'))
    }

    # G-1：只记录，不判定（spec 15.3，D3 由你决定）。普通版与保护版的 JSON 原样写出。
    $g1p = $plainMap['G-1-OnlyFieldsDto']
    $g1q = $protMap['G-1-OnlyFieldsDto']
    $g1pText = '无输出'
    if ($null -ne $g1p) { $g1pText = $g1p.Detail }
    $g1qText = '无输出'
    if ($null -ne $g1q) { $g1qText = $g1q.Detail }
    Info 'B' 'B G-1-OnlyFieldsDto（IncludeFields = true；只记录，不判定，spec 15.3 / D3）' ('普通版 ' + $g1pText + '；保护版 ' + $g1qText)

    # V-2（修订 4，D11，spec 15.11）：set 方法的崩溃范围。只记录，不判定。
    # S-PI-1/2、S-P-1/2、S-I-1/2：set 写在外层类 OuterS 的工厂方法里；S-PI-3/4、S-I-3/4：set 写在 Main（Program.cs）里。
    foreach ($sid in @('S-PI-1', 'S-PI-2', 'S-PI-3', 'S-PI-4', 'S-P-1', 'S-P-2', 'S-I-1', 'S-I-2', 'S-I-3', 'S-I-4')) {
        $sp = $plainMap[$sid]
        $sq = $protMap[$sid]
        $spText = '无输出'
        if ($null -ne $sp) { $spText = $sp.Detail }
        $sqText = '无输出'
        if ($null -ne $sq) { $sqText = $sq.Detail }
        Info 'B' ('B ' + $sid + '（V-2 set 方法的崩溃范围，只记录，spec 15.11）') ('普通版 ' + $spText + '；保护版 ' + $sqText)
    }

    # V-3（修订 4 第二轮，spec 15.12）：set 方法的崩溃范围（顶层类、类自己的 set、嵌套类的 get 和普通方法）。只记录，不判定。
    # 顶层类（5 个用例：TopPublicSetByOtherClass、TopPublicSetByMain、TopInternalSetByOtherClass、TopPublicSetSelfByMain、TopPublicMakeSelfStatic）；NestedPublicSetByOuter 外层类设置，NestedPublicSetByMain Main 设置，NestedPublicSetSelfByMain 嵌套类自己设置；NestedPublicGetByOuter 外层类读取 get；NestedPublicMethodByOuter 外层类调用普通方法。
    foreach ($vid in @('TopPublicSetByOtherClass', 'TopPublicSetByMain', 'TopInternalSetByOtherClass', 'TopPublicSetSelfByMain', 'TopPublicMakeSelfStatic', 'NestedPublicSetByOuter', 'NestedPublicSetByMain', 'NestedPublicSetSelfByMain', 'NestedPublicGetByOuter', 'NestedPublicMethodByOuter')) {
        $vp = $plainMap[$vid]
        $vq = $protMap[$vid]
        $vpText = '无输出'
        if ($null -ne $vp) { $vpText = $vp.Detail }
        $vqText = '无输出'
        if ($null -ne $vq) { $vqText = $vq.Detail }
        Info 'B' ('B ' + $vid + '（V-3 set 方法的崩溃范围，第二轮，只记录，spec 15.12）') ('普通版 ' + $vpText + '；保护版 ' + $vqText)
    }

    # 嵌套类访问、G-2、G-3（修订 5，spec 15.16）：外层公开类直接访问非公开嵌套类的成员，以及 IncludeFields 下的字段。只记录，不判定。
    # 预测写在 spec 15.16（运行前写下）；这里只记录实际输出。
    foreach ($wid in @('NestedInternalGet', 'NestedInternalMethod', 'NestedProtectedGet', 'NestedProtectedMethod', 'NestedInternalSet', 'NestedProtectedSet', 'NestedInternalGetOnlyDto', 'G-2-PubField', 'G-3-IntNestedField')) {
        $wp = $plainMap[$wid]
        $wq = $protMap[$wid]
        $wpText = '无输出'
        if ($null -ne $wp) { $wpText = $wp.Detail }
        $wqText = '无输出'
        if ($null -ne $wq) { $wqText = $wq.Detail }
        Info 'B' ('B ' + $wid + '（spec 15.16，只记录，不判定）') ('普通版 ' + $wpText + '；保护版 ' + $wqText)
    }

    # 基类访问（修订 6，spec 15.17）：嵌套基类的 get 访问器和普通方法，由外层公开类通过派生类调用。只记录，不判定。
    foreach ($tid in @('BaseGetInternal', 'BaseMethodInternal', 'BaseGetProtected', 'BaseMethodProtected', 'BaseGetProtInternal', 'BaseMethodProtInternal')) {
        $tp = $plainMap[$tid]
        $tq = $protMap[$tid]
        $tpText = '无输出'
        if ($null -ne $tp) { $tpText = $tp.Detail }
        $tqText = '无输出'
        if ($null -ne $tq) { $tqText = $tq.Detail }
        Info 'B' ('B ' + $tid + '（spec 15.17，只记录，不判定）') ('普通版 ' + $tpText + '；保护版 ' + $tqText)
    }

    $btRes = $null
    $btText = $null
    if ($null -ne $protDll) {
        $btRes = Invoke-Tool @($protDll, '--out', (Join-Path $work 'r_bt.txt'))
        $btText = Read-Text (Join-Path $work 'r_bt.txt')
    }
    Check 'B' 'B-tool 保护版作为输入：报告里参数名显示为（空）（spec 8）' (($null -ne $btText) -and ($btText.Contains('（空）'))) (Get-ToolNote $btRes)

    # ================= R 只读 =================
    $shaA = Get-Sha $dllA
    $rR1 = Invoke-Tool @($dllA, '--out', (Join-Path $work 'r_r1.txt'))
    Check 'R' 'R1 单个 DLL：退出码 0，运行前后 SHA256 相同' (($null -ne $rR1) -and ($rR1.Code -eq 0) -and ($shaA -ne '') -and ((Get-Sha $dllA) -eq $shaA)) (Get-ToolNote $rR1)

    $snapF = Get-Snapshot $fA
    $rR2 = Invoke-Tool @($fA, '--out', (Join-Path $work 'r_r2.txt'))
    Check 'R' 'R2 文件夹输入：退出码 0，文件列表与 SHA256 前后相同' (($null -ne $rR2) -and ($rR2.Code -eq 0) -and ($snapF -ne '') -and ((Get-Snapshot $fA) -eq $snapF)) (Get-ToolNote $rR2)

    $inside = Join-Path $fA 'report_inside.txt'
    $rR3 = Invoke-Tool @($fA, '--out', $inside)
    Check 'R' 'R3 --out 位于输入文件夹之内：退出码 64，不写文件，输入不变' (($null -ne $rR3) -and ($rR3.Code -eq 64) -and (-not (Test-Path -LiteralPath $inside)) -and ((Get-Snapshot $fA) -eq $snapF)) (Get-ToolNote $rR3)

    $shaTrunc = Get-Sha $truncFile
    $rR4 = Invoke-Tool @($truncFile, '--out', (Join-Path $work 'r_r4.txt'))
    Check 'R' 'R4 损坏的输入：退出码 65，输入 SHA256 不变' (($null -ne $rR4) -and ($rR4.Code -eq 65) -and ($shaTrunc -ne '') -and ((Get-Sha $truncFile) -eq $shaTrunc)) (Get-ToolNote $rR4)

    # R5：覆盖已有报告：先得到报告 A；报告 B 里放入旧文字，再用 --out B 运行，结果应与 A 逐字节相同
    $r5A = Join-Path $work 'r_r5_a.txt'
    $r5B = Join-Path $work 'r_r5_b.txt'
    $rR5a = Invoke-Tool @($dllA, '--out', $r5A)
    [IO.File]::WriteAllText($r5B, 'OLD-REPORT-MARKER', (New-Object Text.UTF8Encoding($false)))
    $rR5b = Invoke-Tool @($dllA, '--out', $r5B)
    $shaR5a = Get-Sha $r5A
    $shaR5b = Get-Sha $r5B
    $textR5b = Read-Text $r5B
    Check 'R' 'R5 覆盖已有报告：两次退出码都是 0，报告 B 与新建的报告 A 逐字节相同，旧内容已被替换，输入 SHA256 不变' (($null -ne $rR5a) -and ($null -ne $rR5b) -and ($rR5a.Code -eq 0) -and ($rR5b.Code -eq 0) -and ($shaR5a -ne '') -and ($shaR5a -eq $shaR5b) -and (-not ($textR5b -like '*OLD-REPORT-MARKER*')) -and ((Get-Sha $dllA) -eq $shaA)) (Get-ToolNote $rR5b)

    # ================= E 退出码 =================
    $rE1 = Invoke-Tool @((Join-Path $work 'in\no_such.dll'))
    Check 'E' 'E1 路径不存在：退出码 66' (($null -ne $rE1) -and ($rE1.Code -eq 66)) (Get-ToolNote $rE1)

    $rE2 = Invoke-Tool @($fEmpty)
    Check 'E' 'E2 空文件夹：退出码 65' (($null -ne $rE2) -and ($rE2.Code -eq 65)) (Get-ToolNote $rE2)

    $rE3 = Invoke-Tool @($junkFile)
    Check 'E' 'E3 单个文件，不是 .NET 程序集（纯文本）：退出码 65' (($null -ne $rE3) -and ($rE3.Code -eq 65)) (Get-ToolNote $rE3)

    $rE4 = Invoke-Tool @($nativeFile)
    Check 'E' 'E4 单个原生 DLL（kernel32.dll 的副本）：退出码 65' (($null -ne $rE4) -and ($rE4.Code -eq 65)) (Get-ToolNote $rE4)

    $rE5 = Invoke-Tool @($truncFile)
    Check 'E' 'E5 单个截断的托管 DLL：退出码 65' (($null -ne $rE5) -and ($rE5.Code -eq 65)) (Get-ToolNote $rE5)

    $repE6 = Join-Path $work 'r_e6.txt'
    $rE6 = Invoke-Tool @($fMixed, '--out', $repE6)
    $textE6 = Read-Text $repE6
    $blkE6 = Get-Block (Parse-Report $textE6) 'CtorCheckA.dll'
    Check 'E' 'E6 文件夹：一个损坏、一个正常 → 退出码 0，报告有 WARN 行，并且检查了正常的 DLL' (($null -ne $rE6) -and ($rE6.Code -eq 0) -and ($null -ne $textE6) -and ($textE6 -match 'WARN') -and ($null -ne $blkE6)) (Get-ToolNote $rE6)

    $rE7 = Invoke-Tool @($fBroken)
    Check 'E' 'E7 文件夹：只有损坏的 DLL（没有可检查的）→ 退出码 65' (($null -ne $rE7) -and ($rE7.Code -eq 65)) (Get-ToolNote $rE7)

    $rE8 = Invoke-Tool @($dllA, '--out', $fExisting)
    Check 'E' 'E8 --out 是已存在的文件夹：退出码 64' (($null -ne $rE8) -and ($rE8.Code -eq 64)) (Get-ToolNote $rE8)

    $noParent = Join-Path $work 'in\no_such_dir\r.txt'
    $rE9 = Invoke-Tool @($dllA, '--out', $noParent)
    Check 'E' 'E9 --out 的上级文件夹不存在：退出码 73，且工具不自动创建文件夹' (($null -ne $rE9) -and ($rE9.Code -eq 73) -and (-not (Test-Path -LiteralPath (Split-Path -Parent $noParent)))) (Get-ToolNote $rE9)

    $rE10 = Invoke-Tool @()
    Check 'E' 'E10 没有参数：退出码 64' (($null -ne $rE10) -and ($rE10.Code -eq 64)) (Get-ToolNote $rE10)

    $rE11 = Invoke-Tool @($dllA, '--bogus')
    Check 'E' 'E11 未知参数：退出码 64' (($null -ne $rE11) -and ($rE11.Code -eq 64)) (Get-ToolNote $rE11)

    $rE12 = $null
    $lock = $null
    try {
        $lock = [IO.File]::Open($lockFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $rE12 = Invoke-Tool @($lockFile, '--out', (Join-Path $work 'r_e12.txt'))
    }
    finally {
        if ($null -ne $lock) { $lock.Dispose() }
    }
    Check 'E' 'E12 文件被其它程序独占锁定：退出码 66' (($null -ne $rE12) -and ($rE12.Code -eq 66)) (Get-ToolNote $rE12)

    # E13：报告文件被其它程序独占锁定，写入失败 → 退出码 73（写入失败那一支；E9 测的是上级文件夹不存在）
    $e13Out = Join-Path $work 'r_e13_locked.txt'
    [IO.File]::WriteAllText($e13Out, 'E13-KNOWN-CONTENT', (New-Object Text.UTF8Encoding($false)))
    $rE13 = $null
    $e13Lock = $null
    try {
        $e13Lock = [IO.File]::Open($e13Out, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $rE13 = Invoke-Tool @($dllA, '--out', $e13Out)
    }
    finally {
        if ($null -ne $e13Lock) { $e13Lock.Dispose() }
    }
    $e13Text = Read-Text $e13Out
    Check 'E' 'E13 报告文件被其它程序独占锁定（写入失败）：退出码 73，错误输出含无法写出报告文件，被锁定的文件内容不变，输入 SHA256 不变' (($null -ne $rE13) -and ($rE13.Code -eq 73) -and ($rE13.Err -like '*无法写出报告文件*') -and ($e13Text -eq 'E13-KNOWN-CONTENT') -and ((Get-Sha $dllA) -eq $shaA)) (Get-ToolNote $rE13)

    # E14：输入在检查期间被改动（情况 c，退出码 70）。两个版本只有 PE 头里的 TimeDateStamp 一个字节不同（长度相同）。
    # 后台作业用临时文件加原子替换（File.Replace）在两个版本之间反复切换。运行 20 次，每次用新的 --out 路径。
    $e14Dir = Join-Path $work 'e14_in'
    $e14Target = Join-Path $e14Dir 'CtorCheckA.dll'
    # 变体放在单独的文件夹 e14_var；报告写在 $work（它的上一级）。--out 位于输入文件夹之内会返回 64（R3），所以两者必须分开。
    $e14VarDir = Join-Path $work 'e14_var'
    $e14VarA = Join-Path $e14VarDir 'e14_varA.dll'
    $e14VarB = Join-Path $e14VarDir 'e14_varB.dll'
    $e14Flag = Join-Path $work 'e14_stop.flag'
    $e14Status = Join-Path $work 'e14_flips.txt'
    # File.Replace 的备份文件必须是真实路径：Windows PowerShell 5.1 把 $null 传成空字符串，.NET Framework 会报"路径的形式不合法"。
    $e14Bak = Join-Path $work 'e14_swap.bak'
    $e14Out = Join-Path $work 'e14_out'
    $shaVarA = ''
    $shaVarB = ''
    $preA = $null
    $preB = $null
    try {
        New-Item -ItemType Directory -Force -Path $e14Dir | Out-Null
        New-Item -ItemType Directory -Force -Path $e14Out | Out-Null
        New-Item -ItemType Directory -Force -Path $e14VarDir | Out-Null
        $bytesA = [IO.File]::ReadAllBytes($dllA)
        $lfa = [BitConverter]::ToInt32($bytesA, 0x3C)
        $bytesB = [byte[]]$bytesA.Clone()
        $bytesB[$lfa + 8] = $bytesB[$lfa + 8] -bxor 0x01
        [IO.File]::WriteAllBytes($e14VarA, $bytesA)
        [IO.File]::WriteAllBytes($e14VarB, $bytesB)
        $shaVarA = Get-Sha $e14VarA
        $shaVarB = Get-Sha $e14VarB
        $preA = Invoke-Tool @($e14VarA, '--out', (Join-Path $work 'e14_pre_a.txt'))
        $preB = Invoke-Tool @($e14VarB, '--out', (Join-Path $work 'e14_pre_b.txt'))
        $e14PreOk = (($null -ne $preA) -and ($null -ne $preB) -and ($preA.Code -eq 0) -and ($preB.Code -eq 0) -and ($shaVarA -ne '') -and ($shaVarA -ne $shaVarB))
        Check 'E' 'E14-pre 前提：两个版本都能被正常读取（退出码 0），SHA256 不同' $e14PreOk ('版本 A 退出码 ' + (Get-CodeText $preA) + '，版本 B 退出码 ' + (Get-CodeText $preB) + '；' + (Get-ToolNote $preA))

        if ($e14PreOk) {
            New-Item -ItemType Directory -Force -Path $e14Dir | Out-Null
            Copy-Item -LiteralPath $e14VarA -Destination $e14Target -Force
            $e14Job = Start-Job -ScriptBlock {
                param($va, $vb, $target, $flag, $statusFile, $bakFile)
                $i = 0
                $okN = 0
                $errN = 0
                $lastErr = ''
                while (-not (Test-Path -LiteralPath $flag)) {
                    $src = $va
                    if (($i % 2) -eq 1) { $src = $vb }
                    try {
                        [IO.File]::Copy($src, ($target + '.tmp'), $true)
                        [IO.File]::Replace(($target + '.tmp'), $target, $bakFile)
                        $okN++
                    }
                    catch { $errN++; $lastErr = $_.Exception.Message }
                    $i++
                }
                [IO.File]::WriteAllText($statusFile, ('翻转成功 ' + $okN + ' 次，失败 ' + $errN + ' 次；最后一次失败：' + $lastErr), (New-Object Text.UTF8Encoding($false)))
            } -ArgumentList $e14VarA, $e14VarB, $e14Target, $e14Flag, $e14Status, $e14Bak
            $e14Runs = New-Object System.Collections.ArrayList
            try {
                for ($k = 1; $k -le 20; $k++) {
                    $repK = Join-Path $e14Out ('rep_' + $k + '.txt')
                    $rk = Invoke-Tool @($e14Target, '--out', $repK)
                    $textK = Read-Text $repK
                    $shaK = ''
                    if (($null -ne $textK) -and ($textK -match 'SHA256:\s*([0-9A-Fa-f]{64})')) { $shaK = $Matches[1].ToUpper() }
                    [void]$e14Runs.Add([pscustomobject]@{ K = $k; Code = $rk.Code; Out = $rk.Out; Err = $rk.Err; Exists = (Test-Path -LiteralPath $repK); Sha = $shaK })
                }
            }
            finally {
                [IO.File]::WriteAllText($e14Flag, 'stop', (New-Object Text.UTF8Encoding($false)))
                Wait-Job -Job $e14Job -Timeout 15 | Out-Null
                Stop-Job -Job $e14Job -ErrorAction SilentlyContinue
                Remove-Job -Job $e14Job -Force -ErrorAction SilentlyContinue
            }

            $n70 = @($e14Runs | Where-Object { $_.Code -eq 70 }).Count
            $n70c = @($e14Runs | Where-Object { ($_.Code -eq 70) -and ($_.Err -like '*检查期间输入文件被改动*') }).Count
            $badCode = @($e14Runs | Where-Object { @(0, 65, 66, 70) -notcontains $_.Code })
            $bad70 = @($e14Runs | Where-Object { ($_.Code -eq 70) -and ($_.Exists -or ($_.Out.Trim() -ne '') -or (-not (($_.Err -like '*检查期间输入文件被改动*') -or ($_.Err -like '*内部错误（IOException）*')))) })
            $badSha = @($e14Runs | Where-Object { ($_.Code -eq 0) -and (@($shaVarA, $shaVarB) -notcontains $_.Sha) })
            $codeDist = @($e14Runs | Group-Object -Property Code | ForEach-Object { 'exit ' + $_.Name + ' × ' + $_.Count }) -join '，'
            $e14Detail = ('退出码分布: ' + $codeDist + '；情况 c 的次数 ' + $n70c + '；后台作业：' + (Read-Text $e14Status))
            $invariantsOk = (($badCode.Count -eq 0) -and ($bad70.Count -eq 0) -and ($badSha.Count -eq 0))
            if ($n70 -eq 0) {
                NotRun 'E' 'E14 输入在检查期间被改动（情况 c）：退出码 70，没有报告' ('20 次都没有触发 70，NOT RUN（不算 PASS）。' + $e14Detail)
            }
            elseif ($invariantsOk -and ($n70c -eq 0)) {
                NotRun 'E' 'E14 输入在检查期间被改动（情况 c）：退出码 70，没有报告' ('触发了 70，但没有一次是情况 c（只有情况 c′），条件没有出现，NOT RUN（不算 PASS）。' + $e14Detail)
            }
            else {
                Check 'E' 'E14 输入在检查期间被改动（情况 c）：退出码 70 的运行没有报告、stdout 为空、stderr 为情况 c 或 c′ 的文字，且至少一次是情况 c；退出码 0 的报告 SHA256 是两个版本之一；退出码只能是 0、65、66、70' (($badCode.Count -eq 0) -and ($bad70.Count -eq 0) -and ($badSha.Count -eq 0) -and ($n70c -ge 1)) ('非法退出码 ' + $badCode.Count + ' 次，70 的违规 ' + $bad70.Count + ' 次，SHA256 违规 ' + $badSha.Count + ' 次；' + $e14Detail)
            }
        }
        else {
            Check 'E' 'E14 输入在检查期间被改动（情况 c）' $false '前提（E14-pre）不成立，没有运行'
        }
    }
    catch {
        Check 'E' 'E14 输入在检查期间被改动（情况 c）' $false ('E14 运行出错：' + $_.Exception.Message)
    }

    # E15：目录无法列出（情况 a，spec 15.6）。用 icacls 拒绝当前用户读取 $work 里的一个文件夹（不需要管理员权限）。
    # 先确认 GetFiles 确实被拒绝；确认不了就记 NOT RUN。
    $e15Dir = Join-Path $work 'e15_locked'
    New-Item -ItemType Directory -Force -Path $e15Dir | Out-Null
    Copy-Item -LiteralPath $dllA -Destination (Join-Path $e15Dir 'CtorCheckA.dll') -Force
    $e15User = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $e15Denied = $false
    $e15Pre = $false
    $rE15 = $null
    try {
        & icacls $e15Dir /deny ("${e15User}:(OI)(CI)(R)") | Out-Null
        $e15Denied = ($LASTEXITCODE -eq 0)
        if ($e15Denied) {
            try { [void][IO.Directory]::GetFiles($e15Dir) }
            catch { $e15Pre = (($_.Exception -is [UnauthorizedAccessException]) -or ($_.Exception.InnerException -is [UnauthorizedAccessException])) }
        }
        if ($e15Pre) { $rE15 = Invoke-Tool @($e15Dir, '--out', (Join-Path $work 'r_e15.txt')) }
    }
    finally {
        if ($e15Denied) { & icacls $e15Dir /remove:d $e15User | Out-Null }
    }
    if ($e15Pre) {
        Check 'E' 'E15 目录无法列出（权限被拒绝，情况 a）：退出码 66' (($null -ne $rE15) -and ($rE15.Code -eq 66)) (Get-ToolNote $rE15)
    }
    else {
        NotRun 'E' 'E15 目录无法列出（情况 a）：退出码 66' 'icacls 拒绝读取没有生效（前提不成立），NOT RUN'
    }

    # E16：失败时不删改已有报告（D9）。--out 指向一个已有的文件（内容带标记），输入是截断的 DLL（退出码 65）。
    $e16Out = Join-Path $work 'r_e16_marker.txt'
    [IO.File]::WriteAllText($e16Out, 'E16-MARKER', (New-Object Text.UTF8Encoding($false)))
    $rE16 = Invoke-Tool @($truncFile, '--out', $e16Out)
    $e16Text = Read-Text $e16Out
    Check 'E' 'E16 失败（截断的 DLL）：退出码 65，已有的报告文件内容不变（D9）' (($null -ne $rE16) -and ($rE16.Code -eq 65) -and ($e16Text -eq 'E16-MARKER')) (Get-ToolNote $rE16)

    # E17：标准输出的管道在工具写报告之前已关闭：写出失败，退出码 73（D7，spec 15.6 (a')）
    $rE17 = Invoke-ToolStdoutClosed @($dllA)
    Check 'E' 'E17 标准输出的管道已关闭：退出码 73，错误输出含无法写出报告' (($null -ne $rE17) -and ($rE17.Code -eq 73) -and ($rE17.Err -like '*无法写出报告*')) (Get-ToolNote $rE17)

    # ================= F 文件夹 =================
    $repF1 = Join-Path $work 'r_f1.txt'
    $rF1 = Invoke-Tool @($fSub, '--out', $repF1)
    $textF1 = Read-Text $repF1
    $blocksF1 = Parse-Report $textF1
    $f1Ok = (($null -ne $rF1) -and ($rF1.Code -eq 0) -and ($null -ne (Get-Block $blocksF1 'CtorCheckA.dll')) -and ($null -eq (Get-Block $blocksF1 'SubOnly.dll')) -and ($null -ne $textF1) -and (-not $textF1.Contains('SubOnlyType')))
    Check 'F' 'F1 文件夹：只检查第一层的 DLL（子文件夹 deep 里的 SubOnly.dll 不检查）' $f1Ok (Get-ToolNote $rF1)

    $repF2 = Join-Path $work 'r_f2.txt'
    $rF2 = Invoke-Tool @($fSpace, '--out', $repF2)
    $textF2 = Read-Text $repF2
    Check 'F' 'F2 路径含空格的文件夹：退出码 0，报告有 CtorCheckA.dll' (($null -ne $rF2) -and ($rF2.Code -eq 0) -and ($null -ne (Get-Block (Parse-Report $textF2) 'CtorCheckA.dll'))) (Get-ToolNote $rF2)

    # ================= T 目标框架 =================
    $repT1 = Join-Path $work 'r_t1.txt'
    $rT1 = Invoke-Tool @($dllA, '--out', $repT1)
    $bT1 = Get-Block (Parse-Report (Read-Text $repT1)) 'CtorCheckA.dll'
    Check 'T' 'T1 .NET 8 的 DLL：目标框架 .NETCoreApp,Version=v8.0，目录模式下 bs.exe 会保护：是' (($null -ne $bT1) -and ($bT1.Target -eq '.NETCoreApp,Version=v8.0') -and ($bT1.Protect -eq '是')) (Get-ToolNote $rT1)

    $repT2 = Join-Path $work 'r_t2.txt'
    $rT2 = Invoke-Tool @($dllT6, '--out', $repT2)
    $bT2 = Get-Block (Parse-Report (Read-Text $repT2)) 'Tfm6.dll'
    Check 'T' 'T2 net6.0（合成标记）：目标框架 .NETCoreApp,Version=v6.0，目录模式下 bs.exe 会保护：否' (($null -ne $bT2) -and ($bT2.Target -eq '.NETCoreApp,Version=v6.0') -and ($bT2.Protect -eq '否')) (Get-ToolNote $rT2)

    $repT3 = Join-Path $work 'r_t3.txt'
    $rT3 = Invoke-Tool @($dllStd, '--out', $repT3)
    $bT3 = Get-Block (Parse-Report (Read-Text $repT3)) 'TfmStd20.dll'
    Check 'T' 'T3 netstandard2.0（合成标记）：目标框架 .NETStandard,Version=v2.0，目录模式下 bs.exe 会保护：否' (($null -ne $bT3) -and ($bT3.Target -eq '.NETStandard,Version=v2.0') -and ($bT3.Protect -eq '否')) (Get-ToolNote $rT3)

    # ================= D 确定性 =================
    $repD1 = Join-Path $work 'r_d1.txt'
    $repD2 = Join-Path $work 'r_d2.txt'
    $rD1 = Invoke-Tool @($dllA, '--out', $repD1)
    $rD2 = Invoke-Tool @($dllA, '--out', $repD2)
    $shaD1 = Get-Sha $repD1
    $shaD2 = Get-Sha $repD2
    Check 'D' 'D1 同一输入运行两次：退出码均为 0，两份报告逐字节相同' (($null -ne $rD1) -and ($null -ne $rD2) -and ($rD1.Code -eq 0) -and ($rD2.Code -eq 0) -and ($shaD1 -ne '') -and ($shaD1 -eq $shaD2)) (Get-ToolNote $rD1)
}
catch {
    Check 'SETUP' '基准运行中出现未预料的错误' $false $_.Exception.Message
}
finally {
    if ((-not $KeepWork) -and (Test-Path -LiteralPath $work)) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host '=== ctor_param_check 基准结果 ===' -ForegroundColor Cyan
foreach ($r in @($script:results)) {
    $color = 'Red'
    if ($r.State -eq 'PASS') { $color = 'Green' }
    if ($r.State -eq 'INFO') { $color = 'Gray' }
    if ($r.State -eq 'NOT RUN') { $color = 'Yellow' }
    $line = ('[' + $r.State + '] ' + $r.Test)
    if (($r.State -ne 'PASS') -and $r.Detail) { $line += ('  -- ' + $r.Detail) }
    Write-Host $line -ForegroundColor $color
}
Write-Host ''
$totalFail = 0
$notRunTotal = 0
foreach ($g in @($script:results | ForEach-Object { $_.Group } | Select-Object -Unique)) {
    $rs = @($script:results | Where-Object { ($_.Group -eq $g) -and ($_.State -ne 'INFO') })
    $ok = @($rs | Where-Object { $_.State -eq 'PASS' }).Count
    $nr = @($rs | Where-Object { $_.State -eq 'NOT RUN' }).Count
    $totalFail += ($rs.Count - $ok)
    $notRunTotal += $nr
    $nrText = ''
    if ($nr -gt 0) { $nrText = '（NOT RUN ' + $nr + '）' }
    Write-Host ('组 ' + $g + ': ' + $ok + '/' + $rs.Count + ' PASS' + $nrText)
}
Write-Host ('失败合计: ' + $totalFail + '（其中 NOT RUN ' + $notRunTotal + '）')
if ($totalFail -eq 0) { exit 0 }
exit 1
