# 构建 base_member_check.exe。做法与 ctor_param_check 的 build.ps1 相同：csc.exe（.NET Framework 4.x）+ module_1a 的 dnlib.dll。
# 输出 base_member_check.exe，并把 dnlib.dll 复制到本文件夹（运行时需要）。两个文件都在 .gitignore 中，不入库。
$ErrorActionPreference = 'Stop'
$here  = Split-Path -Parent $MyInvocation.MyCommand.Path
$root  = (Resolve-Path (Join-Path $here '..\..\..')).Path
$csc   = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$dnlib = Join-Path $root 'src\dotnet\module_1a\dnlib.dll'
$src   = Join-Path $here 'Program.cs'
$exe   = Join-Path $here 'base_member_check.exe'

if (-not (Test-Path -LiteralPath $csc))   { throw ('找不到 csc.exe: ' + $csc) }
if (-not (Test-Path -LiteralPath $dnlib)) { throw ('找不到 dnlib.dll: ' + $dnlib) }

& $csc /nologo /target:exe /platform:anycpu /debug- ('/reference:' + $dnlib) ('/out:' + $exe) $src
if ($LASTEXITCODE -ne 0) { throw ('csc 编译失败（退出码 ' + $LASTEXITCODE + '）') }

Copy-Item -LiteralPath $dnlib -Destination (Join-Path $here 'dnlib.dll') -Force
Write-Host ('已构建: ' + $exe)
