# Linux 交付打包 — spec（STEP 1，已确认）

**状态：STEP 1 已确认（2026-12-22）。** L1–L4 按推荐确认。STEP 2 基准：`tests/benchmarks/test_linux_package.ps1`。**STEP 3–5 完成（2026-12-22）：** 构建脚本 `build_linux_package.ps1` 和安装说明模板已写（细节见 §3.2）。**基准 17 项检查 0 FAIL、0 NOT RUN（`-RunUi`，2026-12-22）**：P6 在解锁桌面上通过，plain 与 package 各 10/10，鼠标输入只落在 ListDemo 上。STEP 6 自审未发现需要修改的问题。STEP 8：DeepSeek 审过一次摘录（回复"没有发现真实缺陷"）；Claude 审查暂不做。linux_package 的主要文件已提交到本地 main，并已同步到公开仓库；P6 扩展（`ui_test.ps1` 的 `-AppName`，以及 `-ProtectExclude` 等参数）于 2026-12-30 通过 UI 测试后提交到本地 main（见 §3.2 末尾）。
**名称**：linux_package（未编号，L4 已确认）。**位置**：`src/dotnet/linux_package/`（L4 已确认）。

## 1. 目的

把已经用 bs.exe 保护的 .NET 8 Avalonia 程序，做成一个能在 Linux 上直接运行的文件夹。

CLAUDE.md 的 Linux 计划第 c 步（"构建 Linux 测试包：Linux 原生库加上保护后的托管 DLL"）目前没有对应的步骤。这个模块补上这一步。

本模块只负责：发布 Linux 版、调用 bs.exe 保护、核对结果、整理成文件夹。它不改保护规则，也不改 bs.exe 的保护逻辑。

## 2. 输入

- **Linux 发布目录**：`dotnet publish -c Release -r linux-x64 --self-contained false`（L1 已确认：框架依赖）。Linux 原生库（如 `libSkiaSharp.so`、`libHarfBuzzSharp.so`）在这个目录里。发布在工作目录中做，不写入项目的 `bin`、`obj`（与 2B 的 DV 组相同）。
- **不能用 Windows 发布目录**：它的原生库是 Windows 的 `.dll`，Linux 上不能加载。
- **保护工具**：bs.exe 目录模式（2B），和 Windows 版用同一套规则（2A 生成的正则规则）。

## 3. 输出

一个文件夹（默认 `tests\dotnet8_avalonia\out\linux_package\`。不用 `out\linux\`：那里是 WSL 测试的 `syslibs`，混用会让旧文件冒充新结果）：

- 保护后的托管 DLL（由 bs.exe 写出）；
- 其余文件逐字节不变，包括 Linux 原生库；不含 `*.pdb`；
- 程序入口是 ELF 可执行文件 `ListDemo`（没有 `.exe` 后缀）；
- `INSTALL_LINUX.txt`：安装说明（.NET 8 运行时、libicu、X11 库的名字、`chmod +x`）；
- 一份核对报告，列出每个原生库的文件格式和来源。

### 3.1 命令行（STEP 2 为基准暂定，STEP 4 前可以改）

```
powershell -ExecutionPolicy Bypass -File src\dotnet\linux_package\build_linux_package.ps1 -OutDir <包目录> -WorkDir <工作目录> -ObfuscarDll <GlobalTools.dll>
```

- `-OutDir`：输出的包目录（默认 `tests\dotnet8_avalonia\out\linux_package`）。
- `-WorkDir`：工作目录（默认 `tests\dotnet8_avalonia\out\linux_package_work`）。固定布局：`<WorkDir>\publish`（Linux 发布）、`<WorkDir>\bs`（bs.exe 的 `--out`，含 `bs-report.json` 和 `protected\`）。
- `-ObfuscarDll`：默认 `dist\obfuscar\GlobalTools.dll`。
- bs.exe 用 `dist\bs.exe`，并传 `--bin-dir dist`。
- 退出码：见 §3.2。

### 3.2 STEP 4 实现细节（2026-12-22）

- **文件**：`build_linux_package.ps1`（构建脚本）、`INSTALL_LINUX.template.txt`（安装说明模板，UTF-8）。脚本只用 ASCII，因为 Windows PowerShell 5.1 按系统编码读取无 BOM 的 .ps1，中文会乱码。
- **额外参数**：`-ProjectPath`（默认 `tests\dotnet8_avalonia\ListDemo\ListDemo.csproj`）、`-BinDir`（默认 `dist`，含 bs.exe 和它的工具）、`-AppName`（默认 `ListDemo`）、`-CleanWork`。
- **退出码**：0 包已生成并通过核对；64 文件夹不能用（`-OutDir` 已存在且非空或不是文件夹；`-WorkDir` 不是本脚本建的；两者相同或互相包含）；66 前置条件缺失（dotnet、bs.exe、GlobalTools.dll、项目文件、安装说明模板）；70 `dotnet publish` 失败（日志 `<WorkDir>\publish.log`）；71 bs.exe 失败（日志 `<WorkDir>\bs.log`）；72 核对失败（细节在 `<OutDir>\package-report.txt`）；73 未预料的错误。
- **工作目录**：脚本在里面放标记文件 `work-marker.txt`。下次运行时只替换带标记的目录或空目录，其它目录一律拒绝（退出码 64），不删除。成功后保留工作目录（发布输出和 bs.exe 输出），`-CleanWork` 才删除。
- **发布**：在工作目录里的副本上进行（复制时跳过 `bin`、`obj`），项目目录不被改动。
- **包目录**：`-OutDir` 必须不存在或为空，避免旧文件混进新包。
- **安装说明**：由模板生成，`{APP}` 替换为程序名。
- **package-report.txt**：核对结果（PASS/FAIL 和细节）、bs.exe 退出码、包内每个 ELF 文件的格式和来源（来自 `ListDemo.deps.json` 的原生资产，找不到时写"SDK 输出"）。不含绝对路径。
- **核对项与基准的对应**：V1↔P1，V2↔P2，V3↔P3，V4↔P7，V5↔P9，V6↔P5（pdb 部分），V7↔P8，V8↔P4，V9↔P5（逐字节部分）。P6 不在脚本里，只在基准里（需要 `-RunUi`）。
- **手工检查的拒绝路径**（不在基准里，2026-12-22）：`-OutDir` 非空 → 64；`-WorkDir` 不是本脚本建的 → 64，里面的文件保留；`-ObfuscarDll` 缺失 → 66。
- **2026-12-30 扩展**：`build_linux_package.ps1` 新增 `-ProtectExclude "<模式>"`：用 `;` 分隔多个模式，每个模式作为一个 `--exclude` 传给 bs.exe（默认空，bs.exe 的参数不变）。它是字符串而不是数组，因为 `powershell -File` 只保留数组参数的第一个元素（已测）。只端到端测过单个模式（`Avalonia*.dll`），`;` 分隔未端到端测试。`test_linux_package.ps1` 新增 `-ProjectPath`、`-AppName`、`-ProtectExclude`、`-ExpectedItems`、`-ButtonX`、`-ButtonY`、`-UiOutDir`（后五项只影响 P6）。`ui_test.ps1` 新增 `-AppName`（进程名、窗口标题前缀 `<AppName>*`、Linux 可执行文件名）。P1–P9 的检查编号不变；默认值仍是 ListDemo。测试（WSLg，桌面解锁）：另一个 Avalonia 测试程序的 P6 运行 17/17（`-ButtonX 137 -ButtonY 98`，普通版与包各 10/10）；ListDemo 回归 17/17（默认参数）。

## 4. 方法

**方案 A（推荐，已采用）：直接用 bs.exe 保护 Linux 发布目录。**
- 不写新的保护代码。新增的只是"发布 linux-x64"这一前置步骤。
- 依据：目录模式的"其余文件逐字节不变"已在 Windows 上测过（基准 DV、DA 组）。Linux 原生库是 `.so` 文件，不是 `.dll`，目录模式会原样复制。

**方案 B（不推荐）：沿用 `run_linux_test.ps1` 的做法。**
- 它用自包含发布，直接调用 Obfuscar，只保护 `ListDemo.dll`，规则是 `run_test.ps1` 的通配符规则（`Avalonia*`），不是 bs.exe 的正则规则。
- 所以它测到的不是交付的那套配置。保留作对照，不作为交付步骤。

## 5. 已确认的决定（2026-12-22，全部按推荐）

- **L1 运行时：框架依赖。** 目标方的 Linux 上要装 .NET 8 运行时，包小，bs.exe 的目录规则不用改。自包含的风险（运行时程序集被纳入保护）未验证，本模块不做；P7 防止误发布成自包含。目标方装不了运行时时，需要另写 spec：给 2B 加"排除运行时程序集"的规则。
- **L2 X11 系统库：写进说明，不打包。** 测试机上的库（`libice6`、`libsm6`、`libxi6`、`libxext6`、`libxrender1`）由 `setup_linux_libs.sh` 解压到 `syslibs`，只用于测试。
- **L3 全球化：目标方的 Linux 安装 libicu。** invariant 模式（`DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`）只用于没有 libicu 的测试机，并在说明中写明。P9 保证包本身不开启 invariant。
- **L4 模块名和位置：** 暂定 `linux_package`，位置 `src/dotnet/linux_package/`，不占模块编号。它只负责打包，保护仍由 bs.exe 完成。

## 6. 核对项（STEP 2 基准：`tests/benchmarks/test_linux_package.ps1`）

| 编号 | 检查内容 |
|---|---|
| B0 | 构建脚本运行并退出码 0（§3.1） |
| P1 | 包内有 `ListDemo`，且它是 ELF 文件（前 4 字节为 `7F 45 4C 46`） |
| P2 | 包内没有 Windows 原生库：没有 `runtimes\win*` 下的文件，也没有不含 CLI 头的 PE 文件（即 Windows 原生 DLL） |
| P3 | 包内有 `libSkiaSharp.so`，至少一个 `.so`，且每个 `.so` 都是 ELF |
| P4 | bs.exe 报告的检查 n1、n2、n4、n5、n6、n7、n8 全部 PASS（与 2B 的 DV 组相同），且 `ListDemo.dll` 与发布目录不同 |
| P5 | 报告 `included` 之外的文件（不含 `*.pdb`）与发布目录逐字节相同（n7）；包内没有 `*.pdb` |
| P6 | WSL2 上 `ui_test.ps1 -LinuxExe`：发布版和包各自退出码 0（即 9/9，与 `run_linux_test.ps1` 相同）。需要 `-RunUi`，会移动鼠标；不加开关时 NOT RUN |
| P7 | 框架依赖（L1）：包内没有 `System.Private.CoreLib.dll` 和 `libcoreclr.so` |
| P8 | `INSTALL_LINUX.txt` 写明 .NET 8、libicu、五个 X11 库的名字，以及 `chmod +x` |
| P9 | `ListDemo.runtimeconfig.json` 没有开启 `System.Globalization.Invariant`（L3） |

P1–P9 都由脚本判定，不靠人工看。没有包时（B0 失败），每个 P 检查都报 FAIL，不会因为没有文件而虚假通过。

## 7. 已知限制

- **原生 Linux 没有测过。** 目前只在 WSL2（WSLg）上测过测试程序。
- **WSLg 有时丢滚轮格**（`run_linux_test.ps1` 有记录）。`ui_test.ps1` 会补发丢失的格数，根因没有找到。
- **可执行位会丢失。** 从 Windows 复制的 `ListDemo` 没有可执行位，安装说明要求 `chmod +x`（P8）。
- **平台相关代码检查不了**：Windows 专有的 P/Invoke、注册表访问、反斜杠路径，静态检查发现不了，需要人工看或在 Linux 上运行（CLAUDE.md 前置条件 3）。
- **目标框架要以完整运行目录为准。** CLAUDE.md 里关于目标程序目标框架的两处记录不一致（一处写 .NET 8，一处写未验证）。
- **通过测试程序不等于通过目标程序。** ListDemo 只是替身。
- **`run_linux_test.ps1` 不是交付方案。** 它用自包含发布和通配符规则，保留作对照。
- **发布在工作目录副本上进行。** 项目目录外的 MSBuild 配置（Directory.Build.*、global.json、nuget.config）可能影响结果。2026-12-22 检查：测试项目的上层目录里没有这些文件。

## 8. 不做的事

- 不改 bs.exe 的保护规则，不改 1C。
- 不做 Mono 路线（Avalonia 在 Mono 上未测，CLAUDE.md 已记录）。
- 不保护 ELF 原生库（那是 3B，另起模块）。
- 不打包 X11 系统库（见 L2）。

## 9. STEP 1 确认记录

1. L1–L4：按推荐确认（2026-12-22）。
2. 模块名和位置（L4）：按推荐确认。
3. §3.1 的命令行、`build_linux_package.ps1`、`INSTALL_LINUX.txt` 这些名字是 STEP 2 为基准暂定的，STEP 4 前可以改。
4. 目标方完整运行目录（CLAUDE.md 的 W4）不是 STEP 2 的前提：基准先用测试程序。但目标程序的验收依赖它，仍待办。
