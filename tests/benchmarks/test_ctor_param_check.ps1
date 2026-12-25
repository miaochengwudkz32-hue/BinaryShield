# ctor_param_check 基准（2026-12-24）
# spec: src\dotnet\ctor_param_check\spec.md 第 11 节
#
# 用法:  powershell -ExecutionPolicy Bypass -File tests\benchmarks\test_ctor_param_check.ps1 [-KeepWork]
# 退出码: 0 = 全部通过 | 1 = 有失败 | 2 = 缺少测试源文件
#
# 被测工具: src\dotnet\ctor_param_check\ctor_param_check.exe（由 build.ps1 编译）。
#           工具没有构建时，工具相关的检查会 FAIL（信息为：工具尚未构建）。
#           B 组不依赖工具（只用 dist\bs.exe 和 STJ 测试程序）；它检验 spec 的"低"假设，
#           以及高、不列出两类的预测（修订 1 起）。
#
# 组别:
#   A  分类：CtorCheckA.dll（由 tests\test_files\ctor_param_check\a\Types.cs 编译）的每个类型的类别、
#      构造函数参数名、公开属性名、跳过计数、汇总、报告格式
#   B  与 STJ 对照：b\Program.cs 发布后用 bs.exe 保护，普通版和保护版各运行一次，比较往返结果
#   R  只读：输入的 SHA256 与文件列表前后不变；--out 位于输入文件夹之内 → 64 且不写文件
#   E  退出码：66 / 65 / 0+WARN / 64 / 73；被独占锁定 → 66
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

function Check([string]$group, [string]$name, [bool]$cond, [string]$detail = '') {
    [void]$script:results.Add([pscustomobject]@{ Group = $group; Test = $name; Pass = [bool]$cond; Detail = $detail })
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

# 解析报告文本。每个 "== 文件名 ==" 是一块；块里有目标框架、保护标注、[高][低] 列表、跳过计数、汇总。
function Parse-Report([string]$text) {
    $blocks = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return ,$blocks }
    $cur = $null
    $cat = $null
    $item = $null
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^== (.+) ==\s*$') {
            $cur = @{ File = $Matches[1]; Items = (New-Object System.Collections.ArrayList); Target = $null; Protect = $null; Skip = $null; Summary = $null; Conclusion = $false; Text = '' }
            [void]$blocks.Add($cur)
            $cat = $null
            $item = $null
            continue
        }
        if ($null -eq $cur) { continue }
        $cur.Text += $line + "`n"
        if ($line -match '^目标框架:\s*(.*?)\s*$') { $cur.Target = $Matches[1]; $item = $null; continue }
        if ($line -match '目录模式下 bs\.exe 会保护:\s*(是|否)') { $cur.Protect = $Matches[1]; $item = $null; continue }
        if ($line -match '^\[(高|低)\]') { $cat = $Matches[1]; $item = $null; continue }
        if ($line -match '^\s+\d+\.\s+(\S+)\s+\[([^\]]*)\]') {
            $item = @{ Cat = $cat; Name = $Matches[1]; Vis = $Matches[2]; Ctors = (New-Object System.Collections.ArrayList); Props = @(); Text = ($line + "`n") }
            [void]$cur.Items.Add($item)
            continue
        }
        if ($line -match '\.ctor\(.*\)\s+参数名（保护前）:\s*(.*?)\s*$') {
            if ($null -ne $item) {
                [void]$item.Ctors.Add(@($Matches[1] -split ',' | ForEach-Object { $_.Trim() }))
                $item.Text += $line + "`n"
            }
            continue
        }
        if ($line -match '^\s+公开属性:\s*(.*?)\s*$') {
            if ($null -ne $item) {
                $item.Props = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
                $item.Text += $line + "`n"
            }
            continue
        }
        if ($line -match '^跳过（不列出）:') {
            $g = 0; $d = 0; $a = 0
            if ($line -match '编译器生成\s*(\d+)') { $g = [int]$Matches[1] }
            if ($line -match '委托\s*(\d+)') { $d = [int]$Matches[1] }
            if ($line -match 'Avalonia 规则跳过\s*(\d+)') { $a = [int]$Matches[1] }
            $cur.Skip = @{ Gen = $g; Del = $d; Av = $a }
            $item = $null
            continue
        }
        if ($line -match '^汇总:\s*高\s*(\d+)\D+低\s*(\d+)') {
            $cur.Summary = @{ High = [int]$Matches[1]; Low = [int]$Matches[2] }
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

# 解析 STJ 测试程序的输出：CASE|<编号>|OK|<JSON> 或 CASE|<编号>|FAIL|<原因>
function Get-Cases([string]$text) {
    $map = @{}
    if ($null -eq $text) { return $map }
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^CASE\|([^|]+)\|(OK|FAIL)\|(.*)$') { $map[$Matches[1]] = @{ Status = $Matches[2]; Detail = $Matches[3] } }
    }
    return $map
}

function Get-RunNote($r) {
    if ($null -eq $r) { return '没有运行' }
    return ('退出码 ' + $r.Code)
}

$setupError = $null
$dllA = ''; $dllT6 = ''; $dllStd = ''; $dllSub = ''
$fA = ''; $fMixed = ''; $fBroken = ''; $fEmpty = ''; $fSub = ''; $fSpace = ''; $fExisting = ''
$junkFile = ''; $nativeFile = ''; $truncFile = ''; $lockFile = ''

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
    Check 'B' 'B0-1 发布 STJ 测试程序（net8.0，框架依赖）' $bpOk $bpDetail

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
    Check 'B' 'B0-3 普通版运行：退出码 0，输出 18 个用例' (($null -ne $plainRun) -and ($plainRun.Code -eq 0) -and ($plainMap.Count -eq 18)) ((Get-RunNote $plainRun) + '；用例数 ' + $plainMap.Count)
    Check 'B' 'B0-4 保护版运行：退出码 0，输出 18 个用例' (($null -ne $protRun) -and ($protRun.Code -eq 0) -and ($protMap.Count -eq 18)) ((Get-RunNote $protRun) + '；用例数 ' + $protMap.Count)

    # 期望（spec 11 B 组，修订 1）：高（包括原来的中）→ 保护版失败、普通版成功；不列出 → 保护版成功。
    # 低（spec 5.3 的假设）：没有标记 → 保护版结果与普通版相同；带 [JsonConstructor] 标记 → 普通版 OK、保护版 FAIL。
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
        @{ Id = 'N-PubPublicCtor';      Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'N-PubRec';             Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'N-ProtInnerInPublic';  Cat = '不列出'; Plain = 'OK';  Prot = 'OK' }
        @{ Id = 'N-NoPublicInstanceProps'; Cat = '不列出（没有可计入的公开实例属性）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'N-InheritedFromPublic'; Cat = '不列出（属性声明在公开基类上）'; Plain = 'OK'; Prot = 'OK' }
        @{ Id = 'L-PubLowInternalCtor'; Cat = '低';     Plain = 'ANY'; Prot = 'SAME' }
        @{ Id = 'L-SealedPubRec';       Cat = '低';     Plain = 'ANY'; Prot = 'SAME' }
        @{ Id = 'L-AnnotatedInternal';  Cat = '低（标记 [JsonConstructor]）'; Plain = 'OK'; Prot = 'FAIL' }
    )
    foreach ($c in $bCases) {
        $pl = $plainMap[$c.Id]
        $pr = $protMap[$c.Id]
        $want = '保护版与普通版结果相同'
        if ($c.Prot -ne 'SAME') { $want = ('普通版 ' + $c.Plain + '，保护版 ' + $c.Prot) }
        $got = '无输出'
        $problems = @()
        if ($null -eq $pl) { $problems += '普通版没有这个用例的输出' }
        if ($null -eq $pr) { $problems += '保护版没有这个用例的输出' }
        if (($null -ne $pl) -and ($null -ne $pr)) {
            $got = ('普通版 ' + $pl.Status + '，保护版 ' + $pr.Status)
            if (($c.Plain -eq 'OK') -and ($pl.Status -ne 'OK')) { $problems += '普通版应为 OK' }
            if (($c.Prot -eq 'OK') -and ($pr.Status -ne 'OK')) { $problems += ('保护版应为 OK（' + $pr.Detail + '）') }
            if (($c.Prot -eq 'FAIL') -and ($pr.Status -ne 'FAIL')) { $problems += '保护版应为 FAIL' }
            if (($c.Prot -eq 'SAME') -and ($pr.Status -ne $pl.Status)) { $problems += '保护版与普通版结果不同' }
        }
        Check 'B' ('B ' + $c.Id + '（' + $c.Cat + '）：' + $want) ($problems.Count -eq 0) ($got + '；' + ($problems -join '；'))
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
    $mark = 'FAIL'
    $color = 'Red'
    if ($r.Pass) { $mark = 'PASS'; $color = 'Green' }
    $line = ('[' + $mark + '] ' + $r.Test)
    if ((-not $r.Pass) -and $r.Detail) { $line += ('  -- ' + $r.Detail) }
    Write-Host $line -ForegroundColor $color
}
Write-Host ''
$totalFail = 0
foreach ($g in @($script:results | ForEach-Object { $_.Group } | Select-Object -Unique)) {
    $rs = @($script:results | Where-Object { $_.Group -eq $g })
    $ok = @($rs | Where-Object { $_.Pass }).Count
    $totalFail += ($rs.Count - $ok)
    Write-Host ('组 ' + $g + ': ' + $ok + '/' + $rs.Count + ' PASS')
}
Write-Host ('失败合计: ' + $totalFail)
if ($totalFail -eq 0) { exit 0 }
exit 1
