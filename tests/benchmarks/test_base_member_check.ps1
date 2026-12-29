param([switch]$KeepWork)
# base_member_check 基准（spec 第 11 节）。2026-12-28 按 D8 改写 B4 的等级和 R5 的 B4 预期，并新增 B11、B12（spec 11.2）。工具代码未编译时，T 组每项记为 FAIL。2026-12-29 加入 D11（B14、B15、R6–R8）和补测（B16–B20、R9–R13，spec 第 11.6 节）。
# 前提：先运行 src\dotnet\base_member_check\build.ps1 编译工具；R 组和保护版检查还需要 deploy.ps1 生成的 dist\（bs.exe 与 Obfuscar）。
# 四部分：
#   SETUP  发布探针程序、编译假程序集和 IL 读取程序。
#   R      运行时复核（不依赖工具）：探针在普通版和保护版（bs.exe 目录模式，Obfuscar 3.0.0-beta.22）中各运行一次。
#          14 个判定用例与预测一致；80 个 INFO 用例只记录（第一次运行前 30 个，其中 9 个对照 B4c、B4d、B4e 是第一次运行后加入的；D11 加入 30 个；补测加入 20 个，D11 与补测都是 2026-12-29 加入）。预测来自 ctor_param_check 的探针（spec 15.15–15.17）。
#          R6–R8 是 D11 的检查（spec 第 12 节 D11）。它们的值是 2026-12-29 第一次运行后写定的观察值，不是事先的预测。
#          R9–R13 是补测的检查（spec 第 11.6 节），同样是第一次运行后写定的观察值。
#   IL     B10（不依赖工具）：dnlib 读取普通版 DLL，12 个调用点（B1、B2）真正声明的类型必须是嵌套基类。
#   T      工具检查 B1–B9、B11–B20。B14、B15 是 D11 的检查（spec 第 12 节 D11）；B16–B20 是补测的检查（spec 第 11.6 节）。工具未编译时每项记为 FAIL（STEP 2 要求每个检查项都给出 PASS 或 FAIL）。
# 退出码：0 没有 FAIL 和 NOT RUN；1 有 FAIL；3 只有 NOT RUN。

$ErrorActionPreference = 'Stop'
$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$root      = (Resolve-Path (Join-Path $here '..\..')).Path
$fixSrc    = Join-Path $root 'tests\test_files\base_member_check'
$tool      = Join-Path $root 'src\dotnet\base_member_check\base_member_check.exe'
$bs        = Join-Path $root 'dist\bs.exe'
$distDir   = Join-Path $root 'dist'
$obfDll    = Join-Path $root 'dist\obfuscar\GlobalTools.dll'
$dnlibSrc  = Join-Path $root 'src\dotnet\module_1a\dnlib.dll'
$csc       = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$work      = Join-Path ([IO.Path]::GetTempPath()) ('bs_bmc_check_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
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

function Get-RunNote($r) {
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

# 解析探针输出：CASE|<编号>|OK|<内容>、CASE|<编号>|FAIL|<内容>，或 CASE|<编号>|INFO|<内容>
function Get-Cases([string]$text) {
    $map = @{}
    if ($null -eq $text) { return $map }
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^CASE\|([^|]+)\|(OK|FAIL|INFO)\|(.*)$') { $map[$Matches[1]] = @{ Status = $Matches[2]; Detail = $Matches[3] } }
    }
    return $map
}

function Show-Case($map, [string]$id) {
    if (-not $map.ContainsKey($id)) { return '缺失' }
    return ($map[$id].Status + '|' + $map[$id].Detail)
}

# 普通版的预期返回值：get 为 ann，普通方法为 hi，set 为 ok。编号中的 get、method 可以在中间（B1-get-int）或末尾（D11-der-int-get）。
function Expected-Value([string]$id) {
    if ($id -match '-get(-|$)') { return 'ann' }
    if ($id -match '-method(-|$)') { return 'hi' }
    return 'ok'
}

# 解析 IL 读取程序的输出：CALL|调用方|指令|种类|父类型|成员名|声明类型
function Parse-Calls([string]$text) {
    $list = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return @() }
    foreach ($line in ($text -split "`r?`n")) {
        $f = $line -split '\|'
        if (($f.Count -eq 7) -and ($f[0] -ceq 'CALL')) {
            [void]$list.Add([pscustomobject]@{ Caller = $f[1]; Op = $f[2]; Kind = $f[3]; Parent = $f[4]; Member = $f[5]; Declared = $f[6] })
        }
    }
    return @($list.ToArray())
}

# 解析工具报告的明细行：[高] 调用方 类型::方法（...）→ ...
function Parse-Rows([string]$text) {
    $list = New-Object System.Collections.ArrayList
    if ($null -eq $text) { return @() }
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^\[(高|中|低|信息)\] 调用方 ([^:\s]+)::([^（\s]+)（调用方可见性：([^）]+)）') {
            [void]$list.Add([pscustomobject]@{ Level = $Matches[1]; Caller = $Matches[2]; Method = $Matches[3]; Vis = $Matches[4] })
        }
    }
    return @($list.ToArray())
}

# ---- 预期（先写定，运行前不改；spec 第 11 节）----
# 判定用例（14 个）：普通版都应正常返回；保护版按 $predProt
$judged = @(
    'B1-get-int', 'B1-method-int', 'B1-get-prot', 'B1-method-prot', 'B1-get-pi', 'B1-method-pi',
    'B2-set-int-direct', 'B2-set-int-der', 'B2-set-prot-direct', 'B2-set-prot-der', 'B2-set-pi-direct', 'B2-set-pi-der',
    'B4-main-set-int-der', 'B4-main-set-pi-der'
)
# INFO 用例（B 组 18 个，其中 9 个对照 B4c、B4d、B4e 是第一次运行后加入的；D11 组 30 个，见下）：只记录
$infoIds = @(
    'B3-base-call',
    'B4-main-get-int-der', 'B4-main-method-int-der', 'B4-main-get-pi-der', 'B4-main-method-pi-der',
    'B5-top-get', 'B5-top-method',
    'B6-pubnested-get', 'B6-pubnested-method', 'B4c-prog-get-int-der', 'B4c-prog-set-int-der', 'B4c-prog-set-pi-der', 'B4d-internal-type-get-int-der', 'B4d-internal-type-set-int-der', 'B4d-internal-type-set-pi-der', 'B4e-lambda-get-int-der', 'B4e-lambda-set-int-der', 'B4e-lambda-set-pi-der'
)
# D11（2026-12-29 加入，只记录；spec 第 12 节 D11）：派生类内的调用、嵌套派生类、基类方法体内的自调用（经派生类进入，或由外层类直接进入），以及外层类直接调用内部基类（对照）
$d11Der = @(
    'D11-der-int-method', 'D11-der-int-get', 'D11-der-int-set', 'D11-der-prot-method', 'D11-der-prot-get', 'D11-der-prot-set', 'D11-der-pi-method', 'D11-der-pi-get', 'D11-der-pi-set',
    'D11-nest-int-method', 'D11-nest-int-get', 'D11-nest-int-set', 'D11-nest-prot-method', 'D11-nest-prot-get', 'D11-nest-prot-set', 'D11-nest-pi-method', 'D11-nest-pi-get', 'D11-nest-pi-set'
)
$d11SelfOk = @(
    'D11-selfvia-int-method', 'D11-selfvia-int-get', 'D11-selfvia-int-set',
    'D11-self-prot-method', 'D11-self-prot-get', 'D11-self-prot-set', 'D11-self-pi-method', 'D11-self-pi-get', 'D11-self-pi-set'
)
$d11OuterInt = @('D11-self-int-method', 'D11-self-int-get', 'D11-self-int-set')
$d11Ids = @($d11Der + $d11SelfOk + $d11OuterInt)
# 补测（2026-12-29 加入，只记录；spec 第 11.6 节）：覆写、泛型、接口、非派生的嵌套调用方，以及非基类的虚成员（对照）
$extIds = @(
    'OV-get-der', 'OV-method-der', 'OV-get-base', 'OV-method-base', 'OV-method-prot-base',
    'GN-get-der', 'GN-method-der', 'GN-set-der', 'GN-get-direct', 'GN-method-direct', 'GN-method-prot-der',
    'IF-method-iface', 'IF-get-iface', 'IF-method-impl',
    'NC-get-helper', 'NC-method-helper', 'NC-get-helper-der', 'NC-method-prot-helper',
    'VC-method-virt', 'VC-get-virt'
)
$allIds = @($judged + $infoIds + $d11Ids + $extIds)
$predProt = @{
    'B1-get-int' = 'FAIL'; 'B1-method-int' = 'FAIL'; 'B1-get-prot' = 'FAIL'; 'B1-method-prot' = 'OK'; 'B1-get-pi' = 'FAIL'; 'B1-method-pi' = 'OK';
    'B2-set-int-direct' = 'FAIL'; 'B2-set-int-der' = 'FAIL'; 'B2-set-prot-direct' = 'FAIL'; 'B2-set-prot-der' = 'FAIL'; 'B2-set-pi-direct' = 'FAIL'; 'B2-set-pi-der' = 'FAIL';
    # 第一次运行前的预测为 OK，实际抛出 MissingMethodException；D8 后改为观察值（spec 11.3）
    'B4-main-set-int-der' = 'FAIL'; 'B4-main-set-pi-der' = 'FAIL'
}
# B10：12 个调用点（B1、B2）真正声明的类型
$ilWant = @(
    @{ Caller = 'BmcProbe.OuterBaseAccess::ReadIntBaseGet'; Member = 'get_Name'; Declared = 'BmcProbe.OuterBaseAccess/IntBase' },
    @{ Caller = 'BmcProbe.OuterBaseAccess::CallIntBaseGreet'; Member = 'Greet'; Declared = 'BmcProbe.OuterBaseAccess/IntBase' },
    @{ Caller = 'BmcProbe.OuterBaseAccess::ReadProtBaseGet'; Member = 'get_Name'; Declared = 'BmcProbe.OuterBaseAccess/ProtBase' },
    @{ Caller = 'BmcProbe.OuterBaseAccess::CallProtBaseGreet'; Member = 'Greet'; Declared = 'BmcProbe.OuterBaseAccess/ProtBase' },
    @{ Caller = 'BmcProbe.OuterBaseAccess::ReadPIBaseGet'; Member = 'get_Name'; Declared = 'BmcProbe.OuterBaseAccess/PIBase' },
    @{ Caller = 'BmcProbe.OuterBaseAccess::CallPIBaseGreet'; Member = 'Greet'; Declared = 'BmcProbe.OuterBaseAccess/PIBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetIDirect'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/ISetBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetIViaDer'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/ISetBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetPDirect'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/PSetBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetPViaDer'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/PSetBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetPIDirect'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/PISetBase' },
    @{ Caller = 'BmcProbe.OuterBaseSet::SetPIViaDer'; Member = 'set_Name'; Declared = 'BmcProbe.OuterBaseSet/PISetBase' }
)
# T 组的检查项名称（按 spec 第 11 节 B1–B9、B11–B15）
$tNames = @(
    'B1 OuterBaseAccess（B1 输入）：6 行，等级与第 11 节一致',
    'B2 OuterBaseSet（B2 输入）：6 行，都是高（直接与经派生类各一）',
    'B3 base. 调用（OuterBaseCall）：不列出',
    'B4 外层类之外（MainSide）：6 行，依次为 GetIntDerName 高、CallIntDerGreet 中、GetPIDerName 高、CallPIDerGreet 低、SetIntDer 高、SetPIDer 高（D8）',
    'B5 顶层非公开基类（OuterTop）：2 行，都是信息',
    'B6 公开嵌套基类（OuterPub）：2 行，都是信息',
    'B7 跨程序集基类（UsesStub.dll）：2 行，都是信息，退出码 0',
    'B8 工具运行前后输入文件夹的文件列表与 SHA256 不变',
    'B9a 用法错误（退出码 64）：无参数、未知参数、--out 在输入文件夹之内、--out 是已存在的文件夹',
    'B9b 原生 PE（退出码 65）',
    'B9c 路径不存在（退出码 66）',
    'B9d --out 的上级文件夹不存在（退出码 73）',
    'B11 对照组的调用方（D8）：Program（公开，3 行）、InternalSide（内部，3 行）、Program 的 lambda 类（私有，3 行），等级都是高，可见性标注正确',
    'B12 文件夹模式（D8）：退出码 0，行数与文件模式相同',
    'B13 外部基类的重载（D10）：OuterOverload 中 CallNoArg、CallInt 各 1 行，都是信息；CallStr（派生类自己的重载）不列出',
    'B14 派生类内的调用与基类自己的方法体（D11）：不列出（派生类 IDer、PDer、PIDer，嵌套派生类 INest、PNest、PINest，以及基类 IBase、PBase、PIBase 自己的方法）',
    'B15 外层类 OuterSelf 直接调用嵌套基类的 9 个成员（D11 对照）：都列出，中 3（内部基类）、低 6（受保护与 protected internal）',
    'B16 覆写（OuterOverride，补测）：5 行，经基类引用与经派生类引用的覆写都列出（IL 声明于基类），内部基类的 get 为高、方法为中，受保护基类的覆写为低',
    'B17 泛型基类（OuterGeneric，补测）：6 行，内部泛型基类的 get 与 set 为高（经派生类与直接引用实例）、方法为中，受保护泛型基类的方法为低',
    'B18 接口（OuterInterface，补测）：不列出（接口不是基类，0 行）',
    'B19 嵌套在基类之内、不是派生类的调用方（OuterNonDerived，补测）：4 行，都是信息',
    'B20 对照：非基类内部类型的虚成员（OuterVirtual，补测）：不列出（0 行）'
)

# ---- 准备 ----
New-Item -ItemType Directory -Force -Path $work | Out-Null
$srcDir   = Join-Path $work 'src'
$binDir   = Join-Path $work 'bin'
$pubPlain = Join-Path $work 'pub_plain'
$bOut     = Join-Path $work 'out_protect'
$plainDll = Join-Path $pubPlain 'BmcProbe.dll'
$stubDll  = Join-Path $binDir 'Avalonia.Stub.dll'
$crossDll = Join-Path $binDir 'UsesStub.dll'
$ilrefExe = Join-Path $binDir 'IlRef.exe'
Copy-Item -LiteralPath $fixSrc -Destination $srcDir -Recurse -Force
New-Item -ItemType Directory -Force -Path $binDir | Out-Null

# ---- SETUP ----
$pub = Invoke-Exe 'dotnet' @('publish', (Join-Path $srcDir 'probe\BmcProbe.csproj'), '-c', 'Release', '-o', $pubPlain, '--nologo', '-v', 'q')
$pubOk = (($pub.Code -eq 0) -and (Test-Path -LiteralPath $plainDll))
Check 'SETUP' 'SETUP-1 发布探针程序（net8.0，框架依赖）：退出码 0，输出 BmcProbe.dll' $pubOk ('退出码 ' + $pub.Code + ' ' + (Short ($pub.Out + ' ' + $pub.Err)))

$c1 = Invoke-Exe $csc @('/nologo', '/target:library', ('/out:' + $stubDll), (Join-Path $srcDir 'stub\Avalonia.Stub.cs'))
$c2 = Invoke-Exe $csc @('/nologo', '/target:library', ('/reference:' + $stubDll), ('/out:' + $crossDll), (Join-Path $srcDir 'cross\UsesStub.cs'))
Check 'SETUP' 'SETUP-2 编译假程序集 Avalonia.Stub.dll 和引用它的 UsesStub.dll（B7 输入）' (($c1.Code -eq 0) -and ($c2.Code -eq 0)) ('csc 退出码 ' + $c1.Code + ' / ' + $c2.Code + ' ' + (Short ($c1.Out + ' ' + $c2.Out)))

Copy-Item -LiteralPath $dnlibSrc -Destination (Join-Path $binDir 'dnlib.dll') -Force
$c3 = Invoke-Exe $csc @('/nologo', '/target:exe', '/platform:anycpu', '/debug-', ('/reference:' + (Join-Path $binDir 'dnlib.dll')), ('/out:' + $ilrefExe), (Join-Path $srcDir 'ilref\IlRef.cs'))
$ilBuildOk = (($c3.Code -eq 0) -and (Test-Path -LiteralPath $ilrefExe))
Check 'SETUP' 'SETUP-3 编译 IL 读取程序（dnlib 4.5.0，只读）' $ilBuildOk ('csc 退出码 ' + $c3.Code + ' ' + (Short ($c3.Out + ' ' + $c3.Err)))

# ---- R：运行时复核 ----
$plainRun = $null
$plainMap = @{}
if ($pubOk) {
    $plainRun = Invoke-Exe 'dotnet' @($plainDll)
    $plainMap = Get-Cases $plainRun.Out
}
$plainMissing = @($allIds | Where-Object { -not $plainMap.ContainsKey($_) })
Check 'R' 'R1 普通版运行：退出码 0，82 个登记用例都有输出' (($null -ne $plainRun) -and ($plainRun.Code -eq 0) -and ($plainMissing.Count -eq 0)) ((Get-RunNote $plainRun) + '；缺少 ' + $plainMissing.Count + ' 个')

$badPlain = @()
foreach ($id in $judged) {
    $ok = $plainMap.ContainsKey($id) -and ($plainMap[$id].Status -eq 'OK') -and ($plainMap[$id].Detail -ceq (Expected-Value $id))
    if (-not $ok) { $badPlain += ($id + ' ' + (Show-Case $plainMap $id)) }
}
Check 'R' 'R2 普通版：14 个判定用例都正常返回（get 为 ann，普通方法为 hi，set 为 ok）' ($badPlain.Count -eq 0) $(if ($badPlain.Count -eq 0) { '全部一致' } else { '不符：' + ($badPlain -join '; ') })

$bsRes = $null
if ($pubOk -and (Test-Path -LiteralPath $bs) -and (Test-Path -LiteralPath $obfDll)) {
    $bsRes = Invoke-Exe $bs @('protect', $pubPlain, '--out', $bOut, '--bin-dir', $distDir, '--obfuscar', $obfDll)
}
$protDll = $null
if (($null -ne $bsRes) -and ($bsRes.Code -eq 0)) {
    # 只用 bs.exe 的输出文件夹 protected\；退出码不是 0 时不运行保护版（R4、R5 随之记为 FAIL）
    $pf = Join-Path $bOut 'protected\BmcProbe.dll'
    if (Test-Path -LiteralPath $pf -PathType Leaf) { $protDll = $pf }
}
Check 'R' 'R3 bs.exe protect（目录模式，Obfuscar 规则与 2B 相同）：退出码 0，输出 BmcProbe.dll' (($null -ne $bsRes) -and ($bsRes.Code -eq 0) -and ($null -ne $protDll)) ((Get-RunNote $bsRes) + '；输出 ' + $(if ($null -ne $protDll) { '有' } else { '无' }))

$protRun = $null
$protMap = @{}
if ($null -ne $protDll) {
    $protRun = Invoke-Exe 'dotnet' @($protDll)
    $protMap = Get-Cases $protRun.Out
}
$protMissing = @($allIds | Where-Object { -not $protMap.ContainsKey($_) })
Check 'R' 'R4 保护版运行：退出码 0，82 个登记用例都有输出' (($null -ne $protRun) -and ($protRun.Code -eq 0) -and ($protMissing.Count -eq 0)) ((Get-RunNote $protRun) + '；缺少 ' + $protMissing.Count + ' 个')

$badProt = @()
foreach ($id in $judged) {
    $want = $predProt[$id]
    $ok = $protMap.ContainsKey($id) -and ($protMap[$id].Status -eq $want)
    if ($ok -and ($want -eq 'FAIL')) { $ok = ($protMap[$id].Detail -like '*MissingMethodException*') }
    if (-not $ok) { $badProt += ($id + ' 预测 ' + $want + '，实际 ' + (Show-Case $protMap $id)) }
}
Check 'R' 'R5 保护版：14 个判定用例与预测一致（经派生类的 get、set 和内部基类的普通方法抛 MissingMethodException；受保护与 protected internal 的普通方法不抛；B4-main-set-* 为 D8 后的观察值，见 spec 11.3）' ($badProt.Count -eq 0) $(if ($badProt.Count -eq 0) { '全部一致' } else { '不符：' + ($badProt -join '; ') })

# R6–R8（D11）：观察值（2026-12-29 第一次运行后写定，spec 第 12 节 D11）。R6 派生类内调用与嵌套派生类，R7 基类方法体内的自调用，R8 外层类直接调用内部基类（对照）。
$badDer = @()
foreach ($id in $d11Der) {
    if (-not ($plainMap.ContainsKey($id) -and ($plainMap[$id].Status -eq 'INFO') -and ($plainMap[$id].Detail -ceq (Expected-Value $id)))) { $badDer += ('普通版 ' + $id + ' ' + (Show-Case $plainMap $id)) }
    if (-not ($protMap.ContainsKey($id) -and ($protMap[$id].Status -eq 'INFO') -and ($protMap[$id].Detail -ceq (Expected-Value $id)))) { $badDer += ('保护版 ' + $id + ' ' + (Show-Case $protMap $id)) }
}
Check 'R' 'R6 D11：派生类内调用继承成员，以及嵌套派生类（18 个用例），普通版与保护版都正常返回（观察值）' ($badDer.Count -eq 0) $(if ($badDer.Count -eq 0) { '全部一致' } else { '不符：' + ($badDer -join '; ') })

$badSelf = @()
foreach ($id in $d11SelfOk) {
    if (-not ($plainMap.ContainsKey($id) -and ($plainMap[$id].Status -eq 'INFO') -and ($plainMap[$id].Detail -ceq (Expected-Value $id)))) { $badSelf += ('普通版 ' + $id + ' ' + (Show-Case $plainMap $id)) }
    if (-not ($protMap.ContainsKey($id) -and ($protMap[$id].Status -eq 'INFO') -and ($protMap[$id].Detail -ceq (Expected-Value $id)))) { $badSelf += ('保护版 ' + $id + ' ' + (Show-Case $protMap $id)) }
}
Check 'R' 'R7 D11：基类方法体内的自调用正常（9 个用例：经派生类 IDer 进入的内部基类 3 个，以及受保护与 protected internal 基类 6 个），两版都正常返回（观察值）' ($badSelf.Count -eq 0) $(if ($badSelf.Count -eq 0) { '全部一致' } else { '不符：' + ($badSelf -join '; ') })

$badOuter = @()
foreach ($id in $d11OuterInt) {
    if (-not ($plainMap.ContainsKey($id) -and ($plainMap[$id].Status -eq 'INFO') -and ($plainMap[$id].Detail -ceq (Expected-Value $id)))) { $badOuter += ('普通版 ' + $id + ' ' + (Show-Case $plainMap $id)) }
    if (-not ($protMap.ContainsKey($id) -and ($protMap[$id].Status -eq 'INFO') -and ($protMap[$id].Detail -ceq 'exc:MissingMethodException'))) { $badOuter += ('保护版 ' + $id + ' ' + (Show-Case $protMap $id)) }
}
Check 'R' 'R8 D11：外层类 OuterSelf 直接调用内部基类的方法、读取和写入（3 个用例）：普通版正常，保护版抛 MissingMethodException（与 B1、B2 相同，见 spec 第 12 节 D11）（观察值）' ($badOuter.Count -eq 0) $(if ($badOuter.Count -eq 0) { '全部一致' } else { '不符：' + ($badOuter -join '; ') })

# R9–R13（补测，spec 第 11.6 节）：观察值，探针第一次运行后写定（不是事先的预测）。保护版抛出写作 EXC。
$extPlain = @{
    'OV-get-der' = 'bob'; 'OV-method-der' = 'hey'; 'OV-get-base' = 'bob'; 'OV-method-base' = 'hey'; 'OV-method-prot-base' = 'yo';
    'GN-get-der' = 'ann'; 'GN-method-der' = 'hi'; 'GN-set-der' = 'ok'; 'GN-get-direct' = 'ann'; 'GN-method-direct' = 'hi'; 'GN-method-prot-der' = 'hi';
    'IF-method-iface' = 'hi'; 'IF-get-iface' = 'ann'; 'IF-method-impl' = 'hi';
    'NC-get-helper' = 'ann'; 'NC-method-helper' = 'hi'; 'NC-get-helper-der' = 'ann'; 'NC-method-prot-helper' = 'hi';
    'VC-method-virt' = 'hi'; 'VC-get-virt' = 'ann'
}
$extProt = @{
    'OV-get-der' = 'EXC'; 'OV-method-der' = 'EXC'; 'OV-get-base' = 'EXC'; 'OV-method-base' = 'EXC'; 'OV-method-prot-base' = 'yo';
    'GN-get-der' = 'EXC'; 'GN-method-der' = 'EXC'; 'GN-set-der' = 'EXC'; 'GN-get-direct' = 'EXC'; 'GN-method-direct' = 'EXC'; 'GN-method-prot-der' = 'hi';
    'IF-method-iface' = 'hi'; 'IF-get-iface' = 'ann'; 'IF-method-impl' = 'hi';
    'NC-get-helper' = 'ann'; 'NC-method-helper' = 'hi'; 'NC-get-helper-der' = 'ann'; 'NC-method-prot-helper' = 'hi';
    'VC-method-virt' = 'hi'; 'VC-get-virt' = 'ann'
}
# 一组用例的不符项：预期为 EXC 的，必须是 INFO 且抛出 MissingMethodException；其它必须是 INFO 且返回该值
function Get-ExtBad([string[]]$ids, [string]$side, $map, $want) {
    $bad = @()
    foreach ($id in $ids) {
        $w = $want[$id]
        $ok = $map.ContainsKey($id) -and ($map[$id].Status -eq 'INFO')
        if ($ok) {
            if ($w -eq 'EXC') { $ok = ($map[$id].Detail -like '*MissingMethodException*') } else { $ok = ($map[$id].Detail -ceq $w) }
        }
        if (-not $ok) { $bad += ($side + ' ' + $id + ' ' + (Show-Case $map $id)) }
    }
    return $bad
}
$ovIds = @('OV-get-der', 'OV-method-der', 'OV-get-base', 'OV-method-base', 'OV-method-prot-base')
$gnIds = @('GN-get-der', 'GN-method-der', 'GN-set-der', 'GN-get-direct', 'GN-method-direct', 'GN-method-prot-der')
$ifIds = @('IF-method-iface', 'IF-get-iface', 'IF-method-impl')
$ncIds = @('NC-get-helper', 'NC-method-helper', 'NC-get-helper-der', 'NC-method-prot-helper')
$vcIds = @('VC-method-virt', 'VC-get-virt')
$badOv = @(@(Get-ExtBad $ovIds '普通版' $plainMap $extPlain) + @(Get-ExtBad $ovIds '保护版' $protMap $extProt))
Check 'R' 'R9 补测（覆写，5 个）：普通版返回 bob、hey、bob、hey、yo；保护版经内部基类的 4 个（经派生类与经基类引用）抛出 MissingMethodException，受保护基类的覆写返回 yo（观察值，spec 11.6）' ($badOv.Count -eq 0) $(if ($badOv.Count -eq 0) { '全部一致' } else { '不符：' + ($badOv -join '; ') })
$badGn = @(@(Get-ExtBad $gnIds '普通版' $plainMap $extPlain) + @(Get-ExtBad $gnIds '保护版' $protMap $extProt))
Check 'R' 'R10 补测（泛型，6 个）：内部泛型基类的 get、set、方法（经派生类与直接引用实例，5 个）抛出 MissingMethodException；受保护泛型基类的方法正常返回 hi（观察值，spec 11.6）' ($badGn.Count -eq 0) $(if ($badGn.Count -eq 0) { '全部一致' } else { '不符：' + ($badGn -join '; ') })
$badIf = @(@(Get-ExtBad $ifIds '普通版' $plainMap $extPlain) + @(Get-ExtBad $ifIds '保护版' $protMap $extProt))
Check 'R' 'R11 补测（接口，3 个）：普通版与保护版都正常返回（观察值；工具不列出，见 B18）' ($badIf.Count -eq 0) $(if ($badIf.Count -eq 0) { '全部一致' } else { '不符：' + ($badIf -join '; ') })
$badNc = @(@(Get-ExtBad $ncIds '普通版' $plainMap $extPlain) + @(Get-ExtBad $ncIds '保护版' $protMap $extProt))
Check 'R' 'R12 补测（嵌套在基类之内、不是派生类的调用方，4 个）：普通版与保护版都正常返回（观察值；工具记为信息，见 B19）' ($badNc.Count -eq 0) $(if ($badNc.Count -eq 0) { '全部一致' } else { '不符：' + ($badNc -join '; ') })
$badVc = @(@(Get-ExtBad $vcIds '普通版' $plainMap $extPlain) + @(Get-ExtBad $vcIds '保护版' $protMap $extProt))
Check 'R' 'R13 补测（对照：非基类内部类型的虚方法与虚属性，2 个）：普通版与保护版都正常返回，所以保护版的抛出与虚成员本身无关（观察值）' ($badVc.Count -eq 0) $(if ($badVc.Count -eq 0) { '全部一致' } else { '不符：' + ($badVc -join '; ') })

foreach ($id in @($infoIds + $d11Ids + $extIds)) {
    Info 'R' ('INFO 用例 ' + $id) ('普通版 ' + (Show-Case $plainMap $id) + '；保护版 ' + (Show-Case $protMap $id))
}

# ---- IL：B10 ----
$calls = @()
$ilRun = $null
if ($pubOk -and (Test-Path -LiteralPath $ilrefExe)) {
    $ilRun = Invoke-Exe $ilrefExe @($plainDll)
    $calls = @(Parse-Calls $ilRun.Out)
}
Check 'IL' 'IL0 IL 读取程序运行：退出码 0，读到调用点' (($null -ne $ilRun) -and ($ilRun.Code -eq 0) -and ($calls.Count -gt 0)) ((Get-RunNote $ilRun) + '；调用点 ' + $calls.Count)

$ilBad = @()
foreach ($w in $ilWant) {
    $hits = @($calls | Where-Object { ($_.Caller -ceq $w.Caller) -and ($_.Member -ceq $w.Member) })
    $declared = '无'
    if ($hits.Count -gt 0) { $declared = $hits[0].Declared }
    if (($hits.Count -ne 1) -or ($declared -cne $w.Declared)) { $ilBad += ($w.Caller + ' ' + $w.Member + ' → ' + $declared) }
    if ($hits.Count -eq 1) {
        Info 'IL' ('调用点 ' + $w.Caller + ' ' + $w.Member) ('引用 ' + $hits[0].Kind + '，引用中的父类型 ' + $hits[0].Parent + '，声明于 ' + $hits[0].Declared)
    }
}
Check 'IL' 'B10 B1、B2 的 12 个调用点：真正声明的类型是嵌套基类（直接引用与经派生类引用都是）' ($ilBad.Count -eq 0) $(if ($ilBad.Count -eq 0) { '全部一致' } else { '不符：' + ($ilBad -join '; ') })

# ---- T：工具检查（B1–B9）----
if (-not $toolReady) {
    $noTool = '工具未编译：' + $tool + ' 不存在（先运行 src\dotnet\base_member_check\build.ps1）'
    foreach ($name in $tNames) { Check 'T' $name $false $noTool }
    NotRun 'T' 'B9e 内部错误（退出码 70）' '未实现：需要检查期间改动输入文件的竞争条件（与 ctor E14 相同的方法），本基准没有复制'
} else {
    $snapBefore = Get-Snapshot $pubPlain
    $repA = Join-Path $work 'rep_plain.txt'
    $rA = Invoke-Tool @($plainDll, '--out', $repA)
    $rowsA = @(Parse-Rows (Read-Text $repA))

    $b1Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterBaseAccess' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b1Want = @('ReadIntBaseGet=高', 'CallIntBaseGreet=中', 'ReadProtBaseGet=高', 'CallProtBaseGreet=低', 'ReadPIBaseGet=高', 'CallPIBaseGreet=低') | Sort-Object
    Check 'T' $tNames[0] ((($null -ne $rA) -and ($rA.Code -eq 0)) -and ((($b1Got) -join ';') -ceq (($b1Want) -join ';'))) ('实际：' + ($b1Got -join '; '))

    $b2Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterBaseSet' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b2Want = @('SetIDirect=高', 'SetIViaDer=高', 'SetPDirect=高', 'SetPViaDer=高', 'SetPIDirect=高', 'SetPIViaDer=高') | Sort-Object
    Check 'T' $tNames[1] ((($b2Got) -join ';') -ceq (($b2Want) -join ';')) ('实际：' + ($b2Got -join '; '))

    $b3Got = @($rowsA | Where-Object { $_.Caller -like 'BmcProbe.OuterBaseCall*' })
    Check 'T' $tNames[2] ($b3Got.Count -eq 0) ('列出 ' + $b3Got.Count + ' 行')

    $b4Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.MainSide' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b4Want = @('GetIntDerName=高', 'CallIntDerGreet=中', 'GetPIDerName=高', 'CallPIDerGreet=低', 'SetIntDer=高', 'SetPIDer=高') | Sort-Object
    Check 'T' $tNames[3] ((($b4Got) -join ';') -ceq (($b4Want) -join ';')) ('实际：' + ($b4Got -join '; '))

    $b5Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterTop' })
    $b5Info = @($b5Got | Where-Object { $_.Level -ceq '信息' })
    Check 'T' $tNames[4] (($b5Got.Count -eq 2) -and ($b5Info.Count -eq 2)) ('行 ' + $b5Got.Count + '，信息 ' + $b5Info.Count)

    $b6Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterPub' })
    $b6Info = @($b6Got | Where-Object { $_.Level -ceq '信息' })
    Check 'T' $tNames[5] (($b6Got.Count -eq 2) -and ($b6Info.Count -eq 2)) ('行 ' + $b6Got.Count + '，信息 ' + $b6Info.Count)

    $repB = Join-Path $work 'rep_cross.txt'
    $rB = Invoke-Tool @($crossDll, '--out', $repB)
    $rowsB = @(Parse-Rows (Read-Text $repB))
    $b7Got = @($rowsB | Where-Object { $_.Caller -ceq 'BmcProbe.Cross.OuterCross' })
    $b7Info = @($b7Got | Where-Object { $_.Level -ceq '信息' })
    Check 'T' $tNames[6] (($null -ne $rB) -and ($rB.Code -eq 0) -and ($b7Got.Count -eq 2) -and ($b7Info.Count -eq 2)) ((Get-RunNote $rB) + '；行 ' + $b7Got.Count)

    # B13（D10）：外部基类的重载。按参数找到外部基类的 Greet()、Greet(int)；派生类自己的 Greet(string) 不列出
    $b13Got = @($rowsB | Where-Object { $_.Caller -ceq 'BmcProbe.Cross.OuterOverload' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b13Want = @('CallNoArg=信息', 'CallInt=信息') | Sort-Object
    Check 'T' $tNames[14] ((($b13Got) -join ';') -ceq (($b13Want) -join ';')) ('实际：' + ($b13Got -join '; '))

    # B14（D11）：派生类内的调用（继承成员、嵌套派生类）与基类自己的方法体内的调用都不列出（第 5 节：调用方是 N 本身或其派生类时不列出）
    $d11Callers = @('BmcProbe.OuterSelf/IDer', 'BmcProbe.OuterSelf/PDer', 'BmcProbe.OuterSelf/PIDer', 'BmcProbe.OuterSelf/IBase', 'BmcProbe.OuterSelf/PBase', 'BmcProbe.OuterSelf/PIBase', 'BmcProbe.OuterNested/IBase/INest', 'BmcProbe.OuterNested/PBase/PNest', 'BmcProbe.OuterNested/PIBase/PINest')
    $b14Got = @($rowsA | Where-Object { $d11Callers -ccontains $_.Caller })
    Check 'T' $tNames[15] ($b14Got.Count -eq 0) ('列出 ' + $b14Got.Count + ' 行')

    # B15（D11）：外层类 OuterSelf 直接调用嵌套基类的 9 个成员（OuterSelf 不是派生类）都列出；等级与 B14 对照
    $b15Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterSelf' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b15Want = @('IBaseSelfGet=中', 'IBaseSelfMethod=中', 'IBaseSelfSet=中', 'PBaseSelfGet=低', 'PBaseSelfMethod=低', 'PBaseSelfSet=低', 'PIBaseSelfGet=低', 'PIBaseSelfMethod=低', 'PIBaseSelfSet=低') | Sort-Object
    Check 'T' $tNames[16] ((($b15Got) -join ';') -ceq (($b15Want) -join ';')) ('实际：' + ($b15Got -join '; '))

    # B16–B20（补测，spec 第 11.6 节）：覆写、泛型基类、接口、嵌套在基类之内的非派生调用方，以及非基类的虚成员（对照）
    $b16Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterOverride' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b16Want = @('OvGetBase=高', 'OvGetDer=高', 'OvMethodBase=中', 'OvMethodDer=中', 'OvMethodProtBase=低') | Sort-Object
    Check 'T' $tNames[17] ((($b16Got) -join ';') -ceq (($b16Want) -join ';')) ('实际：' + ($b16Got -join '; '))

    $b17Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterGeneric' } | ForEach-Object { $_.Method + '=' + $_.Level } | Sort-Object)
    $b17Want = @('GnGetDer=高', 'GnSetDer=高', 'GnGetDirect=高', 'GnMethodDer=中', 'GnMethodDirect=中', 'GnMethodProtDer=低') | Sort-Object
    Check 'T' $tNames[18] ((($b17Got) -join ';') -ceq (($b17Want) -join ';')) ('实际：' + ($b17Got -join '; '))

    $b18Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterInterface' })
    Check 'T' $tNames[19] ($b18Got.Count -eq 0) ('列出 ' + $b18Got.Count + ' 行')

    $b19Got = @($rowsA | Where-Object { ($_.Caller -ceq 'BmcProbe.OuterNonDerived/NBase/Helper') -or ($_.Caller -ceq 'BmcProbe.OuterNonDerived/PNBase/PHelper') })
    $b19Info = @($b19Got | Where-Object { $_.Level -ceq '信息' })
    Check 'T' $tNames[20] (($b19Got.Count -eq 4) -and ($b19Info.Count -eq 4)) ('行 ' + $b19Got.Count + '，信息 ' + $b19Info.Count)

    $b20Got = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.OuterVirtual' })
    Check 'T' $tNames[21] ($b20Got.Count -eq 0) ('列出 ' + $b20Got.Count + ' 行')

    $rNoArg = Invoke-Tool @()
    $rBogus = Invoke-Tool @($plainDll, '--bogus')
    $insideOut = Join-Path $pubPlain 'inside_report.txt'
    $rInside = Invoke-Tool @($pubPlain, '--out', $insideOut)
    $existDir = Join-Path $work 'exists_dir'
    New-Item -ItemType Directory -Force -Path $existDir | Out-Null
    $rExist = Invoke-Tool @($plainDll, '--out', $existDir)
    Check 'T' $tNames[8] (($rNoArg.Code -eq 64) -and ($rBogus.Code -eq 64) -and ($rInside.Code -eq 64) -and ($rExist.Code -eq 64) -and (-not (Test-Path -LiteralPath $insideOut))) ('退出码 ' + $rNoArg.Code + ' / ' + $rBogus.Code + ' / ' + $rInside.Code + ' / ' + $rExist.Code)

    $nativeDir = Join-Path $work 'native'
    New-Item -ItemType Directory -Force -Path $nativeDir | Out-Null
    $nativeFile = Join-Path $nativeDir 'notepad.exe'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'notepad.exe') -Destination $nativeFile -Force
    $rNative = Invoke-Tool @($nativeFile)
    Check 'T' $tNames[9] ($rNative.Code -eq 65) ('退出码 ' + $rNative.Code)

    $rMissing = Invoke-Tool @((Join-Path $work 'no_such_file.dll'))
    Check 'T' $tNames[10] ($rMissing.Code -eq 66) ('退出码 ' + $rMissing.Code)

    $rOutNoDir = Invoke-Tool @($plainDll, '--out', (Join-Path $work 'no_such_dir\r.txt'))
    Check 'T' $tNames[11] ($rOutNoDir.Code -eq 73) ('退出码 ' + $rOutNoDir.Code)

    # B11（D8）：对照组的调用方都列出，等级为高，可见性标注正确
    $b11Prog = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.Program' })
    $b11Int = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.InternalSide' })
    $b11Lam = @($rowsA | Where-Object { $_.Caller -ceq 'BmcProbe.Program/<>c' })
    $b11ProgOk = (($b11Prog.Count -eq 3) -and (@($b11Prog | Where-Object { ($_.Level -ceq '高') -and ($_.Vis -ceq '公开') }).Count -eq 3))
    $b11IntOk = (($b11Int.Count -eq 3) -and (@($b11Int | Where-Object { ($_.Level -ceq '高') -and ($_.Vis -ceq '内部') }).Count -eq 3))
    $b11LamOk = (($b11Lam.Count -eq 3) -and (@($b11Lam | Where-Object { ($_.Level -ceq '高') -and ($_.Vis -ceq '私有') }).Count -eq 3))
    Check 'T' $tNames[12] ($b11ProgOk -and $b11IntOk -and $b11LamOk) ('Program ' + $b11Prog.Count + ' 行，InternalSide ' + $b11Int.Count + ' 行，lambda 类 ' + $b11Lam.Count + ' 行')

    # B12（D8）：文件夹模式的行数与文件模式相同，退出码 0
    $repF = Join-Path $work 'rep_folder.txt'
    $rF = Invoke-Tool @($pubPlain, '--out', $repF)
    $rowsF = @(Parse-Rows (Read-Text $repF))
    Check 'T' $tNames[13] (($null -ne $rF) -and ($rF.Code -eq 0) -and ($rowsA.Count -gt 0) -and ($rowsF.Count -eq $rowsA.Count)) ((Get-RunNote $rF) + '；文件夹 ' + $rowsF.Count + ' 行，文件 ' + $rowsA.Count + ' 行')

    NotRun 'T' 'B9e 内部错误（退出码 70）' '未实现：需要检查期间改动输入文件的竞争条件（与 ctor E14 相同的方法），本基准没有复制'

    $snapAfter = Get-Snapshot $pubPlain
    Check 'T' $tNames[7] ((-not [string]::IsNullOrEmpty($snapBefore)) -and ($snapAfter -ceq $snapBefore)) ('文件列表与 SHA256 ' + $(if ($snapAfter -ceq $snapBefore) { '相同' } else { '不同' }))
}

# ---- 结果 ----
if (-not $KeepWork) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
foreach ($r in $script:results) { Write-Host ('[' + $r.State + '] ' + $r.Test + ' — ' + $r.Detail) }
$passN = @($script:results | Where-Object { $_.State -eq 'PASS' }).Count
$failN = @($script:results | Where-Object { $_.State -eq 'FAIL' }).Count
$notRunN = @($script:results | Where-Object { $_.State -eq 'NOT RUN' }).Count
$infoN = @($script:results | Where-Object { $_.State -eq 'INFO' }).Count
Write-Host ('汇总：PASS ' + $passN + '，FAIL ' + $failN + '，NOT RUN ' + $notRunN + '，INFO ' + $infoN)
if ($failN -gt 0) { exit 1 }
if ($notRunN -gt 0) { exit 3 }
exit 0
