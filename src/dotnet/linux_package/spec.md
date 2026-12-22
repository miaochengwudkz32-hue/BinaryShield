# Linux 交付打包 — spec（草案，STEP 1）

**状态：草案，等待确认。** 没有写代码，没有写基准。确认后进入 STEP 2（先写基准并红跑，再写代码）。
**暂定名**：linux_package（未编号）。**暂定位置**：`src/dotnet/linux_package/spec.md`。编号和位置由你决定。

## 1. 目的

把已经用 bs.exe 保护的 .NET 8 Avalonia 程序，做成一个能在 Linux 上直接运行的文件夹。

CLAUDE.md 的 Linux 计划第 c 步（"构建 Linux 测试包：Linux 原生库加上保护后的托管 DLL"）目前没有对应的步骤。这个模块补上这一步。

本模块只负责：发布 Linux 版、调用 bs.exe 保护、核对结果、整理成文件夹。它不改保护规则，也不改 bs.exe 的保护逻辑。

## 2. 输入

- **Linux 发布目录**：`dotnet publish -c Release -r linux-x64`（自包含还是框架依赖，见决定 L1）。Linux 原生库（如 `libSkiaSharp.so`、`libHarfBuzzSharp.so`）在这个目录里。
- **不能用 Windows 发布目录**：它的原生库是 Windows 的 `.dll`，Linux 上不能加载。
- **保护工具**：bs.exe 目录模式（2B），和 Windows 版用同一套规则（2A 生成的正则规则）。

## 3. 输出

一个文件夹（建议放在 `tests\dotnet8_avalonia\out\linux\` 这类位置）：

- 保护后的托管 DLL（由 bs.exe 写出）；
- 其余文件逐字节不变，包括 Linux 原生库；
- 程序入口是 ELF 可执行文件（如 `ListDemo`，没有 `.exe` 后缀）；
- 一份核对报告，列出每个原生库的文件格式和来源。

## 4. 方法

**方案 A（推荐）：直接用 bs.exe 保护 Linux 发布目录。**
- 不写新的保护代码。新增的只是"发布 linux-x64"这一前置步骤。
- 依据：目录模式的"其余文件逐字节不变"已在 Windows 上测过（基准 DV、DA 组）。Linux 原生库是 `.so` 文件，不是 `.dll`，目录模式会原样复制。

**方案 B（不推荐）：沿用 `run_linux_test.ps1` 的做法。**
- 它只保护 `ListDemo.dll`，规则是 `run_test.ps1` 的通配符规则（`Avalonia*`），不是 bs.exe 的正则规则。
- 所以它测到的不是交付的那套配置。适合当对照，不适合作为交付步骤。

## 5. 需要你确认的决定

**L1. 运行时：自包含还是框架依赖？**
- 自包含：包里带 .NET 运行时，目标方的 Linux 上不用装 .NET。
- 框架依赖：目标方的 Linux 上要装 .NET 8 运行时，包小得多。
- 风险（未验证）：CLAUDE.md 写明，2A 目录模式会对每个顶层 DLL 运行 1A，并把 .NET 8 托管 DLL 合并进同一个 obf.xml。自包含发布把运行时的程序集（如 `System.Private.CoreLib.dll`）也放进了目录，它们可能被纳入保护。本项目没有测过自包含目录。
- **我的推荐：框架依赖**，前提是目标方能装 .NET 8 运行时。这样 bs.exe 的目录规则不用改。如果目标方装不了运行时，就要先给 2B 加"排除运行时程序集"的规则，那需要单独的 spec。

**L2. X11 系统库：打包，还是写进说明？**
- 测试机上用的 X11 库（`libice6`、`libsm6`、`libxi6`、`libxext6`、`libxrender1`）是系统库，`setup_linux_libs.sh` 在不用 root 的情况下把它们解压到 `out\linux\syslibs`。
- **我的推荐：写进说明，不打包。** 系统库体积大、与版本相关，打包容易出问题。

**L3. 全球化（ICU）：装 libicu，还是用 invariant 模式？**
- 测试机没有 libicu，所以测试时用 `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`。
- invariant 模式下，日期、数字格式和排序可能与 Windows 不同。
- **我的推荐：目标方的 Linux 装 libicu。** invariant 只用于没有 libicu 的测试机，并写进说明。

**L4. 模块名和位置**：暂定 `linux_package`，位置 `src/dotnet/linux_package/`。

## 6. 核对项（STEP 2 基准的草案）

| 编号 | 检查内容 |
|---|---|
| P1 | 发布目录里有 `ListDemo`，且它是 ELF 文件（前 4 字节为 `7F 45 4C 46`） |
| P2 | 包内没有 `runtimes\win-*` 下的文件 |
| P3 | 包内每个 `.so` 文件都是 ELF |
| P4 | bs.exe 报告的检查（与 2B 目录模式 DV 组相同的那些）全部 PASS |
| P5 | 未保护的文件与输入逐字节相同（n7） |
| P6 | WSL2 上 `ui_test.ps1 -LinuxExe` 通过：明文版 9/9，保护版 9/9（与 `run_linux_test.ps1` 相同的检查） |
| P7 | 仅在自包含时：运行时程序集未被改动，或报告里有明确说明（取决于 L1） |

P2 和 P3 要在基准里用脚本实现，不能只靠人工看。

## 7. 已知限制

- **原生 Linux 没有测过。** 目前只在 WSL2（WSLg）上测过测试程序。
- **WSLg 有时丢滚轮格**（`run_linux_test.ps1` 有记录）。`ui_test.ps1` 会补发丢失的格数，根因没有找到。
- **平台相关代码检查不了**：Windows 专有的 P/Invoke、注册表访问、反斜杠路径，静态检查发现不了，需要人工看或在 Linux 上运行（CLAUDE.md 前置条件 3）。
- **目标框架要以完整运行目录为准。** CLAUDE.md 里关于目标程序目标框架的两处记录不一致（一处写 .NET 8，一处写未验证）。
- **通过测试程序不等于通过目标程序。** ListDemo 只是替身。

## 8. 不做的事

- 不改 bs.exe 的保护规则，不改 1C。
- 不做 Mono 路线（Avalonia 在 Mono 上未测，CLAUDE.md 已记录）。
- 不保护 ELF 原生库（那是 3B，另起模块）。
- 不打包 X11 系统库（见 L2）。

## 9. 进入 STEP 2 前需要确认的

1. L1 至 L4 的选择（或同意我的推荐）。
2. 模块名和位置（L4）。
3. 目标方完整运行目录（CLAUDE.md 的 W4）不是 STEP 2 的前提：基准可以先用测试程序。但目标程序的验收依赖它。
