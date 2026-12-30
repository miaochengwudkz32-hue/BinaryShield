# deploy.ps1 - 编译 BinaryShield 各模块，组装扁平的部署目录（bs.exe 与它调用的子模块放在同一目录）。
#
# 用法:
#   powershell -ExecutionPolicy Bypass -File deploy.ps1
#   powershell -ExecutionPolicy Bypass -File deploy.ps1 -ObfuscarNupkg <路径>\obfuscar.globaltool.3.0.0-beta.22.nupkg
#
# 输出（默认 <仓库>\dist）:
#   bs.exe, module_1a.exe, module_1b.exe, module_1c.exe, module_2a.exe, ctor_param_check.exe, platform_scan.exe, base_member_check.exe, dnlib.dll   扁平放置（ctor_param_check.exe、platform_scan.exe 和 base_member_check.exe 是只读检查工具，bs 不调用它们）
#   module_4a.exe 与运行文件（module_4a.dll、*.runtimeconfig.json、*.deps.json、BsVm.Runtime.dll、AsmResolver*.dll）  4A 虚拟化（bs protect --vm）用，dotnet build 编译
#   ConfuserEx-1.6.0\     ConfuserEx2 CLI（先核对 Confuser.CLI.exe / Confuser.Core.dll 的 SHA256）
#   obfuscar\             Obfuscar 运行文件（仅在给出 -ObfuscarNupkg 时；先核对 nupkg 的 SHA256）
#   licenses\             LIEF（Apache-2.0）与 Capstone（BSD）的许可证文件，从 tools\ 复制（security_review N4）
#   deploy-manifest.txt   dist 中每个文件的 SHA256
#
# 本脚本不联网、不下载。ConfuserEx2 必须已经在 -ConfuserDir 中（默认 <仓库>\tools\ConfuserEx-1.6.0）。
# 编译输出写回 src\dotnet\<模块>\，与 USAGE.md 的构建命令一致。

param(
    [string]$OutDir = "",
    [string]$ConfuserDir = "",
    [string]$ObfuscarNupkg = ""
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $MyInvocation.MyCommand.Path
$dotnetSrc = Join-Path $repo "src\dotnet"
if (-not $OutDir) { $OutDir = Join-Path $repo "dist" }
if (-not $ConfuserDir) { $ConfuserDir = Join-Path $repo "tools\ConfuserEx-1.6.0" }
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$dnlib = Join-Path $dotnetSrc "module_1a\dnlib.dll"

# 与 dependencies.md 及 module_1c 中的常量一致
$expectedCli = "0790671F930BD1375FA06ECE29A776404CEE44695E083CACE46C905433644130"
$expectedCore = "12193041A68CBBABB4A9EA7A7C14621407739F613516FEA5CC19D1BD1257C8ED"
$expectedObfNupkg = "36EA43A84D83642ADEE9ECEE3D370F36687602B24FEDCF98FCDB572A5A873709"

function Get-Sha([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

function Build-Tool([string]$folder, [string]$outName, [string[]]$extra) {
    $src = Join-Path (Join-Path $dotnetSrc $folder) "Program.cs"
    $out = Join-Path (Join-Path $dotnetSrc $folder) $outName
    $cscArgs = @("/nologo", "/target:exe", "/platform:anycpu", ("/out:" + $out)) + $extra + @($src)
    Write-Host ("编译 " + $folder + " -> " + $outName + " ...")
    & $csc @cscArgs
    if ($LASTEXITCODE -ne 0) { throw ("编译失败: " + $folder) }
    return $out
}

# --- 1. 检查前提 ---
if (-not (Test-Path -LiteralPath $csc)) { throw "找不到 csc.exe: $csc" }
if (-not (Test-Path -LiteralPath $dnlib)) { throw "找不到 dnlib.dll: $dnlib" }
$cliPath = Join-Path $ConfuserDir "Confuser.CLI.exe"
$corePath = Join-Path $ConfuserDir "Confuser.Core.dll"
if (-not (Test-Path -LiteralPath $cliPath) -or -not (Test-Path -LiteralPath $corePath)) {
    throw "ConfuserEx2 目录中缺少 Confuser.CLI.exe 或 Confuser.Core.dll: $ConfuserDir"
}
if ((Get-Sha $cliPath) -ne $expectedCli) { throw "Confuser.CLI.exe 的 SHA256 与 1.6.0 不符，部署中止。" }
if ((Get-Sha $corePath) -ne $expectedCore) { throw "Confuser.Core.dll 的 SHA256 与 1.6.0 不符，部署中止。" }
if ($ObfuscarNupkg) {
    if (-not (Test-Path -LiteralPath $ObfuscarNupkg)) { throw "找不到 Obfuscar nupkg: $ObfuscarNupkg" }
    if ((Get-Sha $ObfuscarNupkg) -ne $expectedObfNupkg) { throw "Obfuscar nupkg 的 SHA256 与 dependencies.md 不符，部署中止。" }
}

# --- 2. 编译 ---
$exe1a = Build-Tool "module_1a" "module_1a.exe" @("/reference:" + $dnlib)
$exe1b = Build-Tool "module_1b" "module_1b.exe" @()
$exe1c = Build-Tool "module_1c" "module_1c.exe" @("/reference:" + $dnlib)
$exe2a = Build-Tool "module_2a" "module_2a.exe" @()
$exe2b = Build-Tool "module_2b" "bs.exe" @("/reference:System.Web.Extensions.dll")
$exeCpc = Build-Tool "ctor_param_check" "ctor_param_check.exe" @("/reference:" + $dnlib)
$exePs = Build-Tool "platform_scan" "platform_scan.exe" @("/reference:" + $dnlib)
$exeBmc = Build-Tool "base_member_check" "base_member_check.exe" @("/reference:" + $dnlib)

# 4A 是 .NET 8 程序，用 dotnet build 编译。module_4a.csproj 的输出目录就是它自己的文件夹（与 test_module_4a.ps1 一致）。
$dir4a = Join-Path $dotnetSrc "module_4a"
$files4a = @("module_4a.exe", "module_4a.dll", "module_4a.runtimeconfig.json", "module_4a.deps.json", "BsVm.Runtime.dll",
    "AsmResolver.dll", "AsmResolver.DotNet.dll", "AsmResolver.PE.dll", "AsmResolver.PE.File.dll")
Write-Host "编译 module_4a（dotnet build）..."
& dotnet build (Join-Path $dir4a "module_4a.csproj") -c Release --nologo
if ($LASTEXITCODE -ne 0) { throw "编译失败: module_4a" }
foreach ($n in $files4a) {
    if (-not (Test-Path -LiteralPath (Join-Path $dir4a $n))) { throw ("module_4a 编译后缺少 " + $n) }
}

# --- 3. 组装扁平目录 ---
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
foreach ($f in @($exe2b, $exe1a, $exe1b, $exe1c, $exe2a, $exeCpc, $exePs, $exeBmc, $dnlib)) {
    Copy-Item -LiteralPath $f -Destination $OutDir -Force
}

foreach ($n in $files4a) { Copy-Item -LiteralPath (Join-Path $dir4a $n) -Destination $OutDir -Force }

$confDest = Join-Path $OutDir "ConfuserEx-1.6.0"
if (Test-Path -LiteralPath $confDest) { Remove-Item -LiteralPath $confDest -Recurse -Force }
Copy-Item -LiteralPath $ConfuserDir -Destination $confDest -Recurse -Force

# --- 3b. 第三方许可证（分发时附带；security_review N4）---
# LIEF 1.0.0 为 Apache-2.0；Capstone 5.0.9 为 BSD，另附其中 LLVM 部分的许可证（LICENSE_LLVM.TXT）。
# 注意：本脚本不构建 module_3a，所以 dist 里没有 LIEF 或 Capstone 编译出的代码；这里只附带许可证文本。
$licDest = Join-Path $OutDir "licenses"
$licFiles = @(
    @{ Src = (Join-Path $repo "tools\LIEF-1.0.0\src\LICENSE"); Dst = "LIEF-1.0.0-LICENSE.txt" },
    @{ Src = (Join-Path $repo "tools\Capstone-5.0.9\src\LICENSE.TXT"); Dst = "Capstone-5.0.9-LICENSE.TXT" },
    @{ Src = (Join-Path $repo "tools\Capstone-5.0.9\src\LICENSE_LLVM.TXT"); Dst = "Capstone-5.0.9-LICENSE_LLVM.TXT" }
)
New-Item -ItemType Directory -Force -Path $licDest | Out-Null
foreach ($lic in $licFiles) {
    if (-not (Test-Path -LiteralPath $lic.Src)) { throw ("找不到许可证文件: " + $lic.Src) }
    Copy-Item -LiteralPath $lic.Src -Destination (Join-Path $licDest $lic.Dst) -Force
}

# --- 4. Obfuscar（可选）：只取 tools/net8.0/any 下的文件 ---
$obfDest = Join-Path $OutDir "obfuscar"
if ($ObfuscarNupkg) {
    if (Test-Path -LiteralPath $obfDest) { Remove-Item -LiteralPath $obfDest -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $obfDest | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $prefix = "tools/net8.0/any/"
    $zip = [IO.Compression.ZipFile]::OpenRead($ObfuscarNupkg)
    try {
        $count = 0
        foreach ($e in $zip.Entries) {
            if (-not $e.FullName.StartsWith($prefix, [StringComparison]::Ordinal)) { continue }
            if ($e.FullName.EndsWith("/", [StringComparison]::Ordinal)) { continue }
            $rel = $e.FullName.Substring($prefix.Length) -replace "/", "\"
            $dest = Join-Path $obfDest $rel
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
            $count++
        }
    }
    finally { $zip.Dispose() }
    if (-not (Test-Path -LiteralPath (Join-Path $obfDest "GlobalTools.dll"))) { throw "nupkg 中没有 tools/net8.0/any/GlobalTools.dll" }
    Write-Host ("Obfuscar: 解压 " + $count + " 个文件到 " + $obfDest)
}

# --- 5. 冒烟测试：bs.exe 能运行，并且能调用同目录的 module_1a.exe ---
$bs = Join-Path $OutDir "bs.exe"
$ErrorActionPreference = "Continue"
& $bs | Out-Null
$usageCode = $LASTEXITCODE
$smokeJson = Join-Path $env:TEMP ("bs_deploy_smoke_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".json")
& $bs analyze (Join-Path $OutDir "module_2a.exe") $smokeJson | Out-Null
$analyzeCode = $LASTEXITCODE
& (Join-Path $OutDir "module_4a.exe") | Out-Null
$usage4a = $LASTEXITCODE
$cpcDist = Join-Path $OutDir "ctor_param_check.exe"
& $cpcDist | Out-Null
$usageCpc = $LASTEXITCODE
$cpcReport = Join-Path $env:TEMP ("cpc_deploy_smoke_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".txt")
& $cpcDist (Join-Path $OutDir "module_2a.exe") --out $cpcReport | Out-Null
$checkCpc = $LASTEXITCODE
$psDist = Join-Path $OutDir "platform_scan.exe"
& $psDist | Out-Null
$usagePs = $LASTEXITCODE
$psReport = Join-Path $env:TEMP ("ps_deploy_smoke_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".txt")
& $psDist (Join-Path $OutDir "module_2a.exe") --out $psReport | Out-Null
$checkPs = $LASTEXITCODE
$bmcDist = Join-Path $OutDir "base_member_check.exe"
& $bmcDist | Out-Null
$usageBmc = $LASTEXITCODE
$bmcReport = Join-Path $env:TEMP ("bmc_deploy_smoke_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".txt")
& $bmcDist (Join-Path $OutDir "module_2a.exe") --out $bmcReport | Out-Null
$checkBmc = $LASTEXITCODE
$ErrorActionPreference = "Stop"
$smokeOk = (Test-Path -LiteralPath $smokeJson)
if (Test-Path -LiteralPath $smokeJson) { Remove-Item -LiteralPath $smokeJson -Force }
$cpcOk = (Test-Path -LiteralPath $cpcReport)
if (Test-Path -LiteralPath $cpcReport) { Remove-Item -LiteralPath $cpcReport -Force }
$psOk = (Test-Path -LiteralPath $psReport)
if (Test-Path -LiteralPath $psReport) { Remove-Item -LiteralPath $psReport -Force }
$bmcOk = (Test-Path -LiteralPath $bmcReport)
if (Test-Path -LiteralPath $bmcReport) { Remove-Item -LiteralPath $bmcReport -Force }
Write-Host ("冒烟测试: bs.exe（无参数）退出码 " + $usageCode + "（应为 64）；analyze 退出码 " + $analyzeCode + "（应为 0）")
Write-Host ("冒烟测试: module_4a.exe（无参数）退出码 " + $usage4a + "（应为 64）")
Write-Host ("冒烟测试: ctor_param_check.exe（无参数）退出码 " + $usageCpc + "（应为 64）；检查 module_2a.exe 退出码 " + $checkCpc + "（应为 0）")
Write-Host ("冒烟测试: platform_scan.exe（无参数）退出码 " + $usagePs + "（应为 64）；检查 module_2a.exe 退出码 " + $checkPs + "（应为 0）")
Write-Host ("冒烟测试: base_member_check.exe（无参数）退出码 " + $usageBmc + "（应为 64）；检查 module_2a.exe 退出码 " + $checkBmc + "（应为 0）")
if ($usageCode -ne 64 -or $analyzeCode -ne 0 -or -not $smokeOk -or $usage4a -ne 64 -or $usageCpc -ne 64 -or $checkCpc -ne 0 -or -not $cpcOk -or $usagePs -ne 64 -or $checkPs -ne 0 -or -not $psOk -or $usageBmc -ne 64 -or $checkBmc -ne 0 -or -not $bmcOk) { throw "冒烟测试失败。" }

# --- 6. 清单：dist 中每个文件的 SHA256 ---
$manifestPath = Join-Path $OutDir "deploy-manifest.txt"
$lines = @()
Get-ChildItem -LiteralPath $OutDir -Recurse -File | Where-Object { $_.Name -ne "deploy-manifest.txt" } | Sort-Object FullName | ForEach-Object {
    $rel = $_.FullName.Substring($OutDir.Length).TrimStart("\")
    $lines += ((Get-Sha $_.FullName) + "  " + $rel)
}
[IO.File]::WriteAllLines($manifestPath, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))

Write-Host ""
Write-Host ("部署完成: " + $OutDir)
Write-Host ("清单: " + $manifestPath + "（" + $lines.Count + " 个文件）")
Write-Host "用法示例:"
Write-Host ("  " + (Join-Path $OutDir "bs.exe") + " protect <程序.dll|exe> --out <输出目录> --bin-dir """ + $OutDir + """ --confuser """ + (Join-Path $OutDir "ConfuserEx-1.6.0\Confuser.CLI.exe") + """")
Write-Host ("  " + (Join-Path $OutDir "ctor_param_check.exe") + " <DLL 或文件夹> [--out <报告文件>]   （只读检查，不改输入文件）")
Write-Host ("  " + (Join-Path $OutDir "platform_scan.exe") + " <程序集或文件夹> [--out <报告文件>]   （只读检查，不改输入文件）")
Write-Host ("  " + (Join-Path $OutDir "base_member_check.exe") + " <DLL 或文件夹> [--out <报告文件>]   （只读检查，列出调用非公开嵌套基类成员的调用点；不改输入文件）")
if ($ObfuscarNupkg) {
    Write-Host ("  .NET 8 程序加 --obfuscar """ + (Join-Path $OutDir "obfuscar\GlobalTools.dll") + """")
} else {
    Write-Host "  .NET 8 程序需要 Obfuscar：用 -ObfuscarNupkg 重新部署，或在 --obfuscar 中指定 GlobalTools.dll。"
}
