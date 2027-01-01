# BinaryShield 使用说明

本文件说明如何构建、运行和理解 BinaryShield。快速概览见 [README.md](README.md)。

> **注意（v0.1-interim）**：第 1–12 节描述的 ConfuserEx2 / `module_1c.exe` 流程不适用于 v0.1-interim 包，因为该包不含 ConfuserEx。该版本的统一入口是 `bs.exe`，用法见第 14 节；第 13 节（Obfuscar）和第 16 节（4A）也适用。第 15 节（3A）不在本包内。

BinaryShield 包含几个模块。`module_1c` 只调用 ConfuserEx2，适用于 .NET Framework 4.x 程序。`bs.exe`（第 14 节）是统一入口，它会为 .NET 8 程序调用 Obfuscar（手动方式见第 13 节）。另有两个独立模块：3A（原生 EXE 字符串保护，第 15 节）和 4A（.NET 8 IL 虚拟化，第 16 节）。

## 1. 前提条件

| 项目 | 要求 |
|---|---|
| 操作系统 | Windows（已在 Windows 11 上测试） |
| .NET 运行时 | .NET Framework 4.x（系统自带即可，已在 4.8.1 上测试） |
| 编译工具 | `csc.exe`（.NET Framework 4.x 自带），或 Visual Studio 2022 的 MSBuild |
| ConfuserEx2 | 1.6.0 的命令行工具 `Confuser.CLI.exe`（见第 2 节） |

BinaryShield 只能处理**托管的 .NET 程序集**（.dll 或 .exe）。原生程序会被拒绝（退出码 65）。

## 2. 获取 ConfuserEx2 1.6.0

BinaryShield 不会自动下载 ConfuserEx2，需要你自己获取：

1. 打开 https://github.com/mkaring/ConfuserEx/releases/tag/v1.6.0 ，下载 `ConfuserEx-CLI.zip`。
2. 核对压缩包的 SHA256（PowerShell）：

   ```bash
   Get-FileHash .\ConfuserEx-CLI.zip -Algorithm SHA256
   ```

   应为 `A00DE7CDDC740F7EDB1BAAB4C6C9073553DCC88F7E873D15B7FD34DDD33753D7`。

3. 解压到任意目录，例如 `C:\tools\ConfuserEx\`。
4. 核对解压后的两个文件（BinaryShield 启动时也会自行校验，不一致会以退出码 2 拒绝运行）：

   | 文件 | SHA256 |
   |---|---|
   | `Confuser.Core.dll` | `12193041A68CBBABB4A9EA7A7C14621407739F613516FEA5CC19D1BD1257C8ED` |
   | `Confuser.CLI.exe` | `0790671F930BD1375FA06ECE29A776404CEE44695E083CACE46C905433644130` |

## 3. 构建

仓库里的源码需要分别编译。下面的命令假设在仓库根目录执行，并使用 `csc.exe`。

```bash
set CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe

%CSC% /nologo /target:exe /platform:anycpu /out:src\dotnet\module_1a\module_1a.exe src\dotnet\module_1a\Program.cs /reference:src\dotnet\module_1a\dnlib.dll

%CSC% /nologo /target:exe /platform:anycpu /out:src\dotnet\module_1b\module_1b.exe src\dotnet\module_1b\Program.cs

%CSC% /nologo /target:exe /platform:anycpu /out:src\dotnet\module_1c\module_1c.exe src\dotnet\module_1c\Program.cs /reference:src\dotnet\module_1a\dnlib.dll
```

编译后，`module_1c.exe` 会在同级的 `..\module_1a\` 与 `..\module_1b\` 目录中查找 `module_1a.exe` 和 `module_1b.exe`，所以保持仓库的目录结构不变。

也可以用 Visual Studio 2022 的 MSBuild 编译同样的源码（需要 .NET Framework 4.7 目标包时要确认已安装）。

## 4. 快速上手：一条命令完成保护

```bash
module_1c.exe protect "C:\path\to\YourApp.exe" --out "C:\path\to\output" --confuser "C:\tools\ConfuserEx\Confuser.CLI.exe"
```

参数说明：

| 参数 | 含义 |
|---|---|
| `protect` | 子命令（目前只有这一个） |
| `<输入>` | 要保护的 .dll 或 .exe（绝对或相对路径） |
| `--out <目录>` | 输出目录。**必须不存在或为空**，否则拒绝运行（退出码 64）。 |
| `--confuser <路径>` | `Confuser.CLI.exe` 的路径。它所在目录下必须有 `Confuser.Core.dll`。 |
| `--keep-work` | 接受但无实际作用：`work\` 目录始终保留（只有由 `bs.exe` 调用时，成功后才会删除，见第 14 节）。 |

输入文件**不会被修改**。运行前后会计算输入的 SHA256 并在报告中比较。

## 5. 输出结构

```
<输出目录>\
├── protected\                    ← 最终产物
│   ├── YourApp.exe               ← 保护后的程序
│   ├── YourApp.exe.config        ← 输入旁边的 .config（如果存在），含绑定重定向
│   ├── Avalonia.*.dll 等         ← 输入目录中的依赖（原样复制，未保护）
│   └── x64\, x86\, ...           ← 依赖的子目录（例如 SkiaSharp 的原生库）
├── work\                         ← 中间文件（1C 单独运行时始终保留，便于排查；经 `bs.exe` 成功运行后删除）
│   ├── YourApp.exe               ← 输入的副本（原文件不动）
│   ├── manifest.json             ← 模块 1A 的分析结果
│   ├── config.crproj             ← 模块 1B 生成的 ConfuserEx2 配置
│   ├── protected\YourApp.exe     ← ConfuserEx2 的原始输出
│   └── ...                       ← 依赖的副本
└── report.json                   ← 运行报告
```

## 6. 退出码

| 退出码 | 含义 | 该怎么办 |
|---|---|---|
| 0 | 全部完成，复核全部通过（WARN 不算失败） | — |
| 1 | 参数错误 | 检查命令行 |
| 2 | ConfuserEx2 路径无效，或 `Confuser.Core.dll` / `Confuser.CLI.exe` 的 SHA256 不符 | 按第 2 节获取 1.6.0 |
| 3 | 保护已生成，但有复核项 FAIL | 看 `report.json` 的 `checks`，产物保留可供排查 |
| 64 | 输出目录非空，或与输入目录相同或互相包含 | 换一个空的输出目录 |
| 65 | 输入不是托管 .NET 程序集 | 确认输入是 .dll 或 .exe |
| 66 | 输入文件不存在 | 检查路径 |
| 70 | 模块 1A、1B 或 ConfuserEx2 执行失败，或某一步超过 10 分钟被终止 | 看 `report.json` 的 `steps`，每一步的完整输出都保留在那里 |
| 73 | 无法写入输出 | 检查磁盘空间和权限 |

## 7. report.json

`report.json` 的结构如下（示例已省略部分内容）：

```json
{
  "tool": "BinaryShield",
  "module": "1c",
  "schemaVersion": "0.1",
  "input": {
    "path": "C:/path/to/YourApp.exe",
    "sha256_before": "…",
    "sha256_after": "…",
    "unchanged": true
  },
  "steps": {
    "module_1a": { "exit": 0, "stderr": "…" },
    "module_1b": { "exit": 0, "stderr": "…" },
    "confuser":  { "exit": 0, "stderr": "…" }
  },
  "checks": [
    { "id": "a", "name": "…", "status": "PASS", "detail": "…" }
  ],
  "summary": { "pass": 6, "fail": 0, "warn": 0 },
  "exitCode": 0
}
```

- `steps.*.stderr` 保留子进程的完整输出（超过 60 KB 时保留前 40 KB 和后 20 KB）。ConfuserEx2 失败时，首个错误通常在前面。
- `checks` 的每一项含义见第 8 节。

## 8. 复核项

复核只读取元数据和资源流，**不运行**保护后的程序。

| 编号 | 检查 | 失败意味着什么 |
|---|---|---|
| a | 排除范围内每个方法的字符串字面量，保护前后相同 | Avalonia 相关代码的字符串被加密了 |
| b | 排除范围内的类型名与成员签名，保护前后相同 | Avalonia 相关类型被改名了 |
| c | 排除范围内每个方法的指令序列（归一化后）相同 | Avalonia 相关代码被改写了 |
| d | 嵌入资源（包括 `.axaml`）的名字与字节逐个相同 | 界面资源被加密或改写 |
| e | 应用自身的界面类（继承 Avalonia 类型）的指令序列 | WARN：这些类仍受保护，指令被改动时会列出 |
| f | 输入文件的 SHA256 运行前后相同 | 输入被修改了（理论上不应发生） |

"排除范围" 指 `Avalonia` 与 `Avalonia.*` 以及 `CompiledAvaloniaXaml` 与 `CompiledAvaloniaXaml.*` 命名空间。

## 9. 保护规则

BinaryShield 生成的 `config.crproj` 包含两条规则：

**基础规则**：对所有代码使用 ConfuserEx2 的 `normal` 预设，但去掉两项保护：

- `resources`：嵌入的界面资源（`.axaml`）如果被加密，Avalonia 无法加载界面。
- `ref proxy`：ConfuserEx2 1.6.0 无法解析 Avalonia 11 编译 XAML 产生的成员引用，去掉它保护才能完成。

**排除规则**：对排除范围内的命名空间，移除以下全部 12 项保护：

```
anti debug, anti dump, anti ildasm, anti tamper, constants, ctrl flow,
harden, invalid metadata, ref proxy, resources, typescramble, rename
```

`CompiledAvaloniaXaml` 必须排除：Avalonia 编译 XAML 时生成的代码在运行时按名字反射访问，如果被 `rename` 改名，界面会因找不到字段而崩溃。

完整的规则与理由见 `src/dotnet/module_1b/spec.md`。

## 10. 单独使用各个模块

每个模块也可以单独运行。

**模块 1A：分析程序集，输出 JSON 清单**

```bash
module_1a.exe "C:\path\to\YourApp.exe" "C:\path\to\manifest.json"
```

清单列出所有类型、方法和字符串字面量（含 IL 偏移），并把 `Avalonia`、`Avalonia.*` 标为 `skip: true`。

**模块 1B：根据清单生成 ConfuserEx2 配置**

```bash
module_1b.exe "C:\path\to\manifest.json" "C:\path\to\config.crproj"
```

清单中没有 `skip: true` 的类型时，仍会生成配置，并输出 `WARNING`。

## 11. 排错

| 现象 | 可能原因 | 处理 |
|---|---|---|
| 退出码 2 | ConfuserEx2 不是 1.6.0，或文件被替换 | 按第 2 节重新获取并核对 SHA256 |
| 退出码 64 | 输出目录已存在且非空 | 换一个新目录 |
| 退出码 70，`report.json` 的 `confuser.stderr` 中有 `[ERROR]` | ConfuserEx2 在某个保护阶段失败 | 看 stderr 中第一个 `[ERROR]` 及其前后内容；常见原因是某个保护与 Avalonia 的反射访问冲突 |
| 运行时报 `FileLoadException`，提到 `System.Numerics.Vectors` | 应用的 `.config`（绑定重定向）缺失 | 1C 会自动复制 `<程序名>.config`；确认输入旁边确实有这个文件 |
| 运行时报 `Unable to load library 'libSkiaSharp'` | 原生库在子目录（`x64\` 等）中未复制 | 1C 已递归复制依赖；确认输入目录结构完整 |
| 运行时报 `MissingFieldException` 或 `MissingMethodException`，且指向 Avalonia 生成的代码 | 某个被 Avalonia 反射访问的成员被改名 | 确认排除范围包含该命名空间；这类问题应在 `report.json` 的 `checks` 中体现为 b 或 c 的 FAIL |
| 复核 e 为 WARN | 应用自身的界面类被保护，指令有改动 | 正常情况；如果运行异常，需要检查这些类 |
| 某一步超过 10 分钟被终止（退出码 70） | 输入非常大，或 ConfuserEx2 卡住 | 检查输入大小；超时阈值在 `module_1c/Program.cs` 中定义（`StepTimeoutMs`） |

## 12. 已知限制

- 只支持 .NET 程序集。原生程序（PE/ELF 的 C/C++/Rust）暂不支持。
- 依赖 ConfuserEx2 1.6.0。其他版本的规则语法和保护项 ID 未经验证。
- 排除范围内的代码不受保护，基础规则也去掉了 `ref proxy` 与 `resources`。保护强度因此低于全部开启。
- 输入目录中的所有依赖都会原样复制到 `protected\`，不做保护。
- `work\` 目录（1C 单独运行时）始终保留，会占用与输入相当的磁盘空间；经 `bs.exe` 成功运行后会删除（见第 14 节）。
- `.pdb` 调试符号文件不进入输出：保护后的程序已不再对应原 pdb，而且 pdb 含有源文件路径和局部变量名。
- 只在一个 Avalonia 11 示例程序（.NET Framework 4.7，VS 2022 编译）上做过端到端验证。界面能加载并显示；滚动、点击等交互，以及目标程序的真实代码，尚未验证。
- 进程树终止与超时分支没有自动化测试。
- 只在 Windows 上测试。

## 13. Obfuscar（.NET 8 程序）

`module_1c` 只调用 ConfuserEx2，不能处理 .NET 8 程序。2026-11-02 的实测中，ConfuserEx2 1.6.0 连 `preset="none"`（不做任何保护）都失败，报 `TypeResolveException`（找不到 `System.Runtime 8.0.0.0`），原因是推断的，未找到变通方法。

.NET 8 程序可以用 **Obfuscar 3.0.0-beta.22** 手动保护，也可以用统一入口 `bs.exe`（第 14 节）调用它。2A（`module_2a`）只负责生成 `obf.xml` 配置，不运行 Obfuscar。

### 13.1 与 ConfuserEx2 的区别

| 项目 | ConfuserEx2 1.6.0 | Obfuscar 3.0.0-beta.22 |
|---|---|---|
| 支持的运行时 | .NET Framework 4.x | .NET 8（全局工具运行在 .NET 8 上） |
| 保护项 | 多：控制流、反调试、反篡改、字符串加密、改名等（BinaryShield 的规则见第 9 节） | 较少：主要是改名和字符串隐藏（我们在测试中观察到的范围） |
| 配置方式 | 由 BinaryShield 生成 `.crproj` | 手写 XML（`Obfuscator` 根元素，`Module`、`SkipNamespace` 等） |
| 命令行 | `Confuser.CLI.exe` | `dotnet GlobalTools.dll <config.xml>` |
| 版本状态 | 1.6.0 发布于 2022-01，之后的维护状态未知 | 3.0 仍是 beta。稳定线是 2.2.x（面向 .NET Framework，net462） |
| 许可证 | 见上游仓库 | MIT |
| 在本项目中的验证 | 对 .NET Framework 4.7 的测试程序做过端到端验证（第 12 节） | 对 .NET 8 的测试程序做过验证（见 13.5） |

### 13.2 什么时候用哪个

- 目标是 **.NET Framework 4.x**：用 ConfuserEx2，通过 BinaryShield 运行。保护项更多。
- 目标是 **.NET 8**：ConfuserEx2 1.6.0 无法处理，只能用 Obfuscar 3.0 beta。它的保护项较少，不要把它当作强保护。
- 两者都要排除 Avalonia 命名空间（`Avalonia*` 与 `CompiledAvaloniaXaml*`）。Avalonia 的界面代码按名字反射访问，被改名或加密后界面会崩溃。

### 13.3 .NET 8 程序怎么用

1. **获取 Obfuscar**：NuGet 包 `Obfuscar.GlobalTool` 3.0.0-beta.22。核对 `.nupkg` 的 SHA256（见 `dependencies.md`），解压后使用 `tools/net8.0/any/GlobalTools.dll`。
2. **编译程序**：`dotnet build -c Release`，生成 `bin\Release\net8.0\`。
3. **写配置文件**（见下面的示例）。路径必须是绝对路径。
4. **运行**：

   ```bash
   dotnet C:\tools\obfuscar\GlobalTools.dll C:\build\obf.xml
   ```

   成功时输出 `Done.` 并以退出码 0 结束。
5. **组装运行目录**：复制 `bin\Release\net8.0\` 的全部文件，用输出目录中的同名 DLL 替换原来的 DLL，删除不再匹配的 `.pdb`。
6. **运行并验证**：至少在目标平台上启动程序，检查界面、绑定和点击。

配置示例：

```xml
<?xml version='1.0'?>
<Obfuscator>
  <!-- 使用绝对路径。Obfuscar 3.0 beta 不支持 $(...) 变量替换。 -->
  <Var name="InPath" value="C:\build\bin\Release\net8.0" />
  <Var name="OutPath" value="C:\build\obf_out" />
  <Module file="C:\build\bin\Release\net8.0\YourApp.dll">
    <SkipNamespace name="Avalonia*" />
    <SkipNamespace name="CompiledAvaloniaXaml*" />
  </Module>
</Obfuscator>
```

要点：

- `InPath` 必须指向包含全部依赖 DLL 的目录。没有它，Obfuscar 只在配置文件所在目录查找依赖，报 `Unable to resolve dependency`。
- `SkipNamespace` 的范围与 BinaryShield 的排除范围相同。
- `KeepPublicApi` 默认为 true：公开类型和成员的名字保留，所以基于反射的 XAML 数据绑定仍然有效。
- `HidePrivateApi` 默认为 true：私有方法会被改名。我们的测试中，私有事件处理方法（如 `OnButtonClick`）在保护后的 DLL 中找不到原名。
- 运行时会输出 `.NET Core/.NET ... referenced assembly directory does not exist` 形式的警告（例如 `Microsoft.NETCore.App.Ref\6.0.0`）。它们不影响结果。

### 13.4 Linux 部署

- Obfuscar 只改写 IL，同一组托管 DLL 可以在 Linux 上运行，前提是运行时版本一致。
- 原生库（例如 `libSkiaSharp.dll`）不能在 Linux 上用，需要换成 Linux 版本。
- 测试 Ubuntu 没有 ICU（libicu）。测试中使用 `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`。真实部署要么安装 libicu，要么保留这个设置。

### 13.5 已验证的范围与限制

- 验证对象是我们自己写的测试程序（Avalonia 11.0.10，.NET 8）。包括 10,000 项的列表、数据绑定、按钮点击；另一个测试程序还包含 DataGrid、多标签页、MVVM 绑定和模态对话框。它们**不是**任何真实程序。
- Windows：两个测试程序的保护版和原始版都通过了全部检查（个别运行中有一次因其他窗口抢走焦点而失败，记录在 `tests/dotnet8_complex/README.md`）。
- Linux（WSL2 + WSLg）：多标签页测试程序的保护版和原始版都通过了 23 项检查。列表测试程序（2026-12-21）的普通版和保护版都通过了 9/9。WSLg 偶尔丢掉一个滚轮 notch，`ui_test.ps1` 会补发并记录补发轮数；丢失的根因未找到。排查结果（2026-12-21）：两组（WSLg 与 xdotool）的第一轮都丢了 1–2 个，之后各轮都是 5/5；用 xdotool 注入时，X 服务器本身只收到 4 个，丢失发生在应用之前；用 WSLg 注入时，X 收到 4 个、应用记录 3 个，应用这一侧是否丢失未证实。未在原生 Linux 上测试。详见 `tests/dotnet8_avalonia/README.md`。
- Obfuscar 3.0 仍是 beta，版本之间可能有变化。
- 保护项很少，程序仍然可以被反编译。
- `bs.exe` 会做复核（n1–n6，规格见 `src/dotnet/module_2b/spec.md`），但复核不能代替运行验证。保护后仍需要自己运行、验证。
- 用 `bs.exe protect` 时由统一入口调用 Obfuscar；手动运行仍然可用。

## 14. 统一入口 bs.exe（模块 2B）

`bs.exe` 把分析和保护合成一条命令，并按程序的 .NET 版本选择工具。它位于 `dist\bs.exe`，由 `deploy.ps1` 生成，旁边已经有所需的工具。

> **运行要求**：运行 `bs protect`（含 `--vm`）的 Windows 电脑需要安装 .NET 8 运行时（装 .NET 8 SDK 也可以），并且 `dotnet` 命令可用。bs.exe 通过 `dotnet` 运行 Obfuscar，4A（module_4a）也是 .NET 8 程序。

```bash
bs.exe analyze "C:\path\to\YourApp.dll" "C:\path\to\analysis.json"
bs.exe protect "C:\path\to\YourApp.dll" --out "C:\path\to\output" --obfuscar "C:\tools\obfuscar\GlobalTools.dll"
bs.exe protect "C:\path\to\YourApp.exe" --out "C:\path\to\output" --confuser "C:\tools\ConfuserEx\Confuser.CLI.exe"
```

**路由**（由程序的 `targetFramework` 决定）

| 目标程序 | 走的路线 | 必须提供的参数 |
|---|---|---|
| .NET Framework 4.x | 直接调用 `module_1c`（ConfuserEx2） | `--confuser` |
| .NET 8 | 1A 分析 → 2A 生成配置 → Obfuscar 保护 → 复核 | `--obfuscar` |
| 其他（非托管等） | 拒绝，退出码 65 | — |

可选参数 `--bin-dir <目录>` 用于指定工具所在的目录。

**4A 虚拟化（可选，仅 .NET 8）**

`--vm <vm.json>` 会在保护之后再运行 4A（第 16 节），把白名单里的方法改写成虚拟化版本。不给 `--vm` 时，流程与之前完全相同。

vm.json 里的名字必须与最终输出一致，因为 Obfuscar 会改名。所以先保护一次，再用这次的输出生成候选名单：

```bash
bs.exe protect "C:\path\to\YourApp.dll" --out "C:\path\to\run1" --obfuscar "C:\tools\obfuscar\GlobalTools.dll"
bs.exe vm-candidates "C:\path\to\run1\protected\YourApp.dll" --out "C:\path\to\cand"
bs.exe protect "C:\path\to\YourApp.dll" --out "C:\path\to\run2" --obfuscar "C:\tools\obfuscar\GlobalTools.dll" --vm "C:\path\to\cand\vm-candidates.json"
```

- `cand\vm-candidates.json` 是 vm.json 格式，每行一条规则（精确的类型名和方法名）。它只列出 4A 能处理的方法：编译器生成的名字、Avalonia 类型和泛型类型不列入。`cand\vm-candidates-report.json` 是 4A 的完整报告，不合格的方法带原因码。
- 把不想虚拟化的行删掉。虚拟化后的程序运行变慢，所以只选需要的方法。然后把这个文件用作 `--vm`。
- 同一输入两次保护，用户类型和方法的名字相同（已在测试夹具上核对）。编译器生成的 `<PrivateImplementationDetails>{GUID}` 每次不同，所以不列入候选。
- `--vm` 的每条规则都必须至少匹配一个方法。有一条匹配不到 → 退出码 65，并列出该规则。
- `--vm` 只用于单文件的 .NET 8 程序。目录输入加 `--vm` → 64；.NET Framework 程序加 `--vm` → 65。
- 4A 失败或复核 FAIL 时，未虚拟化的保护输出移到 `run2\work\obfuscar-only\`，`run2\protected\` 中不留未虚拟化的程序。成功时 `run2\vm-report.json` 是 4A 的报告。
- `vm-candidates` 的退出码：0 成功（没有可用方法时打印 WARN）；64 用法错误，或输出目录已存在且非空；65 不是 .NET 8 程序，或 4A 拒绝；66 输入或工具缺失；70 内部错误；73 无法写入；75 超时或无法启动。

**输出**

- `<输出目录>\protected\`：保护后的文件。
- `<输出目录>\bs-report.json`：运行报告。
- `<输出目录>\work\`：中间文件（清单、配置、Obfuscar 日志、`Mapping.txt` 原名对照表）。运行成功后删除；失败或复核 FAIL 时保留，便于排查；加 `--keep-work` 时始终保留。删除后 `Mapping.txt` 也随之消失，需要对照混淆后的名字时请加 `--keep-work`。

输出目录必须为空，且不能与输入重叠，否则退出码 64。

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | ConfuserEx2 版本不符（1C 透传） |
| 3 | 复核有 FAIL。保护已生成，产物保留供排查 |
| 64 | 用法错误，输出目录非空或与输入重叠，缺少所需参数，或目录输入使用了 `--vm` |
| 65 | 非托管，框架不受支持，或 `--vm` 的规则被 4A 拒绝；输入是自包含发布（目录，或位于自包含目录中的单个 DLL），或顶层 `*.runtimeconfig.json` 无法读取（2026-12-24） |
| 66 | 文件缺失（包括 `--vm` 指定的 vm.json，或 4A 的运行文件） |
| 70 | 内部步骤失败（包括 1A 无法分析输入，例如文件损坏） |
| 73 | 无法写入 |
| 75 | 外部工具失败（ConfuserEx2、Obfuscar 或 4A 返回非 0）；任何工具（1A、2A、1C、4A、Obfuscar）超时或无法启动（2026-12-24 起，无法启动与超时都是 75）；复核的 1A 超时或无法启动 |

**自包含发布不受支持**（2026-12-23 起；2026-12-24 起单个 DLL 也适用）：输入目录的顶层 `*.runtimeconfig.json` 含 `includedFrameworks`，或单个 DLL 位于这样的目录中时，退出码 65，不写输出。请改用框架依赖发布（`dotnet publish`，不加 `--self-contained`）。

**已验证**（2026-12-21，测试程序）：`analyze` 返回 0；无参数、缺 `--out`、.NET 8 缺 `--obfuscar` 都返回 64；对一个 .NET 8 测试程序执行 `protect` 返回 0，并生成 `protected\` 与 `bs-report.json`，`work\` 按默认删除。.NET Framework 路线由 2B 基准 F2 覆盖。2026-12-21 的基准全部通过：单文件 R/E/F 共 42 项，目录模式共 58 项（DV 的 UI 运行未执行）。

注意：`bs.exe` 目前不调用 3A。4A 只在给出 `--vm` 时调用（见上文和第 16 节）。

**2026-12-23 更新**：`--vm` 与 `vm-candidates` 的基准 `tests\benchmarks\test_module_2b_vm.ps1`：V 11/11、CV 5/5 PASS，退出码 0（不需要 `-RunUi`）。嵌套类型在候选名单中写成 `Outer+Inner`（与 4A 报告一致）；4A 两种写法（`Outer/Inner` 与 `Outer+Inner`）都接受。在 WSL Ubuntu（.NET 8.0.34 运行时，非 UI）上运行 Sample 控制台程序的普通版、仅 Obfuscar 版和 `--vm` 版，输出相同。这个发行版没有 ICU，运行时需设置 `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`（只影响运行环境，不影响保护结果）。Avalonia 测试程序（`tests/dotnet8_avalonia`）的 `--vm` 版：候选名单 23 个方法，`protect --vm` 退出码 0，v1、v2 与 n1–n6 全部 PASS；视图模型成员的非 UI 检查输出与普通版相同。窗口和 XAML 绑定尚未做 UI 测试。

## 15. 原生 EXE 字符串保护（模块 3A）

3A 处理 Windows x64 的原生程序（C/C++ 编写的 `.exe`）。它找出 `.rdata` 中能确认被引用的字符串，改为 XOR 编码，并在新增的节中注入解码代码，运行时还原。目的是**减少明文暴露**，不是加密。

状态：3A 基准 36/36 通过。尚未在目标程序上验证。

```bash
module_3a.exe "C:\path\to\YourApp.exe" "C:\path\to\output\YourApp.exe"
```

- 输出 EXE 与 `<输出>.report.json`（统计候选、编码、跳过、排除的数量）。
- 不覆盖已存在的文件。

**限制**

- 只处理 **x64 的 EXE**。DLL 会被拒绝（退出码 65）。
- 含 TLS 回调的 EXE 会被拒绝（65）。已签名的文件也会被拒绝（规格决定 G）。
- 不处理 .NET 程序。托管字符串由 1B、2A 处理。
- 解码后，明文仍会出现在内存中。
- 名称在排除清单中的第三方原生库不会被改动（规格第 6 节）。

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 64 | 用法错误，或输入与输出相同 |
| 65 | 输入被拒绝（DLL、TLS 回调、签名文件等） |
| 66 | 输入不存在 |
| 70 | 内部错误（不写出输出） |
| 73 | 输出已存在，或无法安全创建输出 |

**已验证**（2026-12-21）：一个无 TLS 回调的 EXE 样本返回 0；保护后的程序仍返回预期的退出码 7，并输出正确的文字。DLL 返回 65；含 TLS 回调的样本返回 65；输出已存在时返回 73；无参数返回 64。

## 16. .NET 8 IL 虚拟化（模块 4A）

4A 把 .NET 8 程序集中**白名单里**的方法体换成自定义字节码，由随程序交付的解释器（`BsVm.Runtime.dll`）执行。它比混淆更难分析，但运行慢得多。

> **注意**：这是混淆，不是加密。解释器和字节码都在输出中，可以被分析。

状态：功能代码完成。基准 53 项通过、0 项失败，1 项未运行（需要目标程序，尚未收到）。

```bash
module_4a.exe "C:\path\to\YourApp.dll" "C:\path\to\vm.json" "C:\path\to\output" [--report-only]
```

**输入与输出目录要求**

- 输入：绝对路径，托管的 .NET 8 程序集。输入文件只读，不会被修改。
- 输出目录：必须已存在，且不能与输入在同一目录。
- 不覆盖已存在的文件。

**白名单 `vm.json`**

4A 只处理白名单里的方法。没有任何条目时，没有方法会被处理，退出码 65。

```json
{"schemaVersion":"0.1","methods":[{"type":"YourApp.Calculator","method":"Add"}]}
```

- `type`：完整类型名（含命名空间）；`method`：方法名。两者都可以用 `*` 通配。
- 每个条目都必须同时有 `type` 和 `method`。

**整批拒绝规则**

白名单中选中的方法只要有一个不合格，整次运行都会被拒绝，不写任何文件（退出码 65）。例如选中了被排除的方法（如调用原生代码的方法），会显示 `1 selected method(s) are not eligible; nothing written`。

白名单的每条规则都必须至少匹配一个方法。只要有一条匹配不到（例如拼错了方法名），即使其他规则能匹配，也会整次拒绝（退出码 65），并在错误输出中列出该条规则。

**输出**

| 文件 | 内容 |
|---|---|
| `<程序集名>.dll` | 改写后的程序集 |
| `BsVm.Runtime.dll` | 解释器（面向 net8.0） |
| `vm-report.json` | 每个选中方法的状态和原因，以及统计 |
| `<程序集名>.runtimeconfig.json`、`<程序集名>.deps.json` | 从输入目录复制；`deps.json` 增加 `BsVm.Runtime` |

这些文件要放在同一目录中运行。`--report-only` 只做资格检查，只生成 `vm-report.json`，不写 DLL。

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 成功，所有选中方法都已改写 |
| 64 | 参数错误，或输入与输出目录相同 |
| 65 | 输入或规则被拒（非 .NET 8、Avalonia 程序集名、选中了被排除的方法、`vm.json` 格式错误等） |
| 66 | 输入或 `vm.json` 不存在 |
| 70 | 内部错误（包括写出后的校验失败） |
| 73 | 输出目录不存在，或目标文件已存在（不覆盖） |

**限制**

- 第一版不支持 `ref`、`async`、迭代器和泛型方法体。选中这些方法会被拒绝（65）。
- 字符串只做 XOR 编码，只能挡住静态搜索。
- 性能：热循环变慢很多。2026-12-20 测得约 170–220 倍；2026-12-21 一次测得约 723 倍，原因是运行时未优化，已修复（`BsVm.Runtime.csproj` 设 `<Optimize>true</Optimize>`），现约 160–180 倍。剩余开销来自解释器设计，规格不承诺数字。
- 只处理 .NET 8，不处理原生代码，不做反调试。
- 没有选中的方法保持原样（IL 明文）。
- 4A 已接入 `bs.exe`（`bs.exe protect --vm`，默认关闭，见第 14 节）。`module_4a.exe` 单独运行仍然可用。

**已验证**（2026-12-21，`Fixture` 测试程序）：`Fixture.Primitives.LocalAndArg` 返回 0，并生成上述全部文件；`--report-only` 返回 0，只生成 `vm-report.json`；选中被排除的方法返回 65；白名单为空返回 65；输入不存在返回 66；输出目录不存在返回 73；输入与输出同目录返回 64；无参数返回 64。

**2026-12-23 更新**：新增“每条规则都必须匹配”的检查（拼错的条目 → 65，测试 A19）。不带 `-RunUi` 的基准：PASS 50，FAIL 0，NOT RUN 5（D01–D04 需要 `-RunUi`，F03 需要目标程序），INFO 2。

## 17. 只读检查：ctor_param_check

**它做什么**：读取 .NET 程序集的元数据，列出“非公开”类型中、可能被 System.Text.Json（STJ）等序列化库受影响的类型。它只写报告，不修改输入文件，不运行输入里的代码，也不改变保护。它不属于 `bs.exe` 的流程，`bs.exe` 不调用它。

**为什么需要**：Obfuscar 的 `HidePrivateApi` 会隐藏非公开类型的成员。STJ 遇到这些类型可能出现两种问题：

- 非公开类型有带参数的构造函数：参数名被清除，STJ 抛出 `NotSupportedException`（会报错，容易发现）。
- 非公开类型有公开属性：属性的公开访问器被清除，STJ 把对象写成 `{}`，不报错（数据静默丢失，较难发现）。

公开类型不受这两点影响。以上结论是在测试程序上验证的；目标程序尚未检查。

**构建**：

```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

`deploy.ps1` 会生成 `dist\ctor_param_check.exe`，并把 `dnlib.dll` 放在同一目录。只想单独构建它时，运行 `src\dotnet\ctor_param_check\build.ps1`（输出在源码目录，不入库）。

**用法**：

```powershell
dist\ctor_param_check.exe <DLL 或文件夹> [--out <报告文件>]
```

- 不加 `--out`：报告打印到屏幕（标准输出）。
- 加 `--out`：写入 UTF-8 文本文件（无 BOM）。报告文件不能放在输入文件夹里；它的上级文件夹必须已存在（工具不会替你创建文件夹）。
- 输入是文件夹时：只看该文件夹第一层的 `.dll`（不进子文件夹），按文件名排序。不是托管 .NET 程序集的文件会被跳过，报告和标准错误里各写一行 WARN。

示例：

```powershell
dist\ctor_param_check.exe .\protected --out .\cpc-report.txt
```

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 完成，报告已输出（列出的类型不一定会出问题） |
| 64 | 用法错误，或报告文件位置不允许（例如 `--out` 指向输入文件夹之内，或指向已存在的文件夹） |
| 65 | 单个输入不是可读的托管 .NET 程序集；文件夹里没有可检查的程序集 |
| 66 | 输入不存在、无法读取，或文件夹无法列出（权限不足） |
| 70 | 内部错误；或检查期间输入文件被改动（结果作废） |
| 73 | 无法写出报告文件（例如上级文件夹不存在、写入失败，或标准输出写入失败） |

**读报告**

报告按文件分段。每段开头是文件名、SHA256、目标框架，以及“目录模式下 bs.exe 会保护：是/否”。

- “非公开”的判断：类型自己和它的所有外层类型都是 public、protected 或 protected internal 时才算公开。嵌套在 internal 类型里的 public 类型是非公开的，它继承的公开属性也按非公开计（2026-12-27 起）。
- `[高]`：非公开类型，并且有带参数的构造函数，或有公开属性（包括从非公开基类继承来的公开属性，这种情况会多写一行"继承的公开属性（声明在 X 上）"）。先看这一部分。每条列出构造函数签名、它自己的访问级别、保护前的参数名，以及公开属性名。
- `[低]`：类型本身是公开的，但有带参数的构造函数，而它既不是 public、protected 也不是 protected internal。参数名会被清空，但只有构造函数带 `[JsonConstructor]` 等特殊标记时才可能出问题。这一结论只有几个测试样例支持，且只测了 STJ。
- `跳过（不列出）`：编译器生成的类型、委托、接口（只计有公开属性的接口），以及 Avalonia 规则（与 2A 的 `SkipNamespace` 相同）跳过的类型数量。
- 引用了 Avalonia 程序集的 DLL（文件名不以 Avalonia 开头）：在"目标框架"行之后有一行提示。Avalonia 的数据绑定可能用反射读取属性，这一行只说明这种可能，工具不判断哪些类型被绑定。
- `汇总` 和 `结论`：报告最后两行。结论原文是：列出的类型可能受影响；是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。

**[高] 类型怎么处理**

先确认目标程序是否真的用 STJ 或类似的库去序列化这些类型。如果确实要用，下面两种做法在测试程序上验证过（目标程序未验证）：

- 在类型上加 `[Obfuscation(Exclude = true)]`，让 Obfuscar 不处理这个类型。
- 为 STJ 使用源生成的 `JsonSerializerContext`（需要改代码）。

本工具不改保护规则，也不替你选做法。

**限制**

- 只读元数据，不运行程序，所以不知道目标程序是否真的序列化这些类型。
- 非公开类型的公开属性，保护后被 STJ 序列化为 `{}`，不报错（数据静默丢失）。只测了 STJ 和 Obfuscar 3.0.0-beta.22。项目保持 `HidePrivateApi` 开启（2A 生成的配置中一直是开启）。在探针中关闭它可以避免这一条，但会削弱保护，所以没有这样做。（规格第 15.12 节第 5 点，第 15.16 节）
- 非公开嵌套基类的成员（指被其它嵌套类派生的非公开嵌套类），被公开类的方法调用时，保护版在运行到该调用时抛出 `MissingMethodException`（测试程序上观察到，原因未查明）。调用可以是直接的，也可以是通过派生类的。这是 `bs.exe` 保护输出的问题，本工具检查不到。外层类之外的调用方也会抛：2026-12-28 的另一组测试程序中，其它公开类的方法、内部类型的方法和 lambda 经派生类读取或设置，都抛出了 `MissingMethodException`，所以不能只检查外层公开类的方法。（规格第 15.15 至 15.17 节）
  - 基类的 set 访问器：由外层公开类的方法设置时会抛，无论是直接设置（如 `new 基类 { Name = ... }`），还是通过派生类设置；在 ctor 探针中，Main 里的 lambda 通过派生类设置时没有抛；在另一组测试程序中，同样写法的设置都抛出（见上）。
  - 基类的 get 访问器：由外层公开类的方法通过派生类读取时会抛（内部、受保护、protected internal 三种基类都测了）。直接读取基类对象没有测。
  - 基类的普通方法：由外层公开类的方法通过派生类调用时，只有内部基类会抛；受保护和 protected internal 基类没有抛。直接调用没有测。
  - 不是任何类的基类的非公开嵌套类：外层公开类调用它的 get 访问器、普通方法和 set 访问器（内部、受保护各测了一次）都没有抛。
  - 关闭 `HidePrivateApi`（只在测试程序上测过）：内部基类的普通方法不再抛；上面 get 和 set 的崩溃仍然发生。
  - 公开嵌套基类（不是非公开的）：经派生类的 get 访问器被公开类的方法读取时，另一组测试程序中抛出 `MissingMethodException`；普通方法没有抛。只测了一次，原因未查明。
- 只检查 `HidePrivateApi` 带来的影响，只测了 STJ；不检查其他库，也不检查其他混淆设置。
- 原生 DLL 不是托管程序集，单个输入时返回 65，文件夹模式下跳过。
- 结果只对检查时的文件有效；检查期间文件被改动时返回 70。

**已验证**：`tests/benchmarks/test_ctor_param_check.ps1` 137 PASS，0 FAIL，1 NOT RUN（E14，按决定保持；E 组 17/18）（2026-12-28，基类访问探针之后；E17 加入之前（2026-12-27，提示行改字（X6）之后）为 136 PASS；改字前为 135 PASS，嵌套类有效可见性修复之后；2026-12-25 为 126 PASS）。规格见 `src/dotnet/ctor_param_check/spec.md`。

## 18. 只读检查：platform_scan

**它做什么**：读取 .NET 程序集的元数据（不运行它），列出三类可能与平台有关的用法，供人工复核：

- P1 / P0：P/Invoke（调用原生 DLL 的方法）。DLL 名在 Windows 专用库列表里的记为 `[高] P1`；其它记为 `[信息] P0`。
- R1：方法体的指令引用了 `Microsoft.Win32` 命名空间里的注册表类型（`Registry`、`RegistryKey` 等），或方法自己的签名（参数和返回值）里有这些类型；它调用的成员的签名里有这些类型也算。记为 `[高] R1`。
- S1：含反斜杠的字符串字面量。盘符开头（如 `C:\...`）或 UNC 路径（如 `\\服务器\...`）记为 `[中] S1`；其它记为 `[低] S1`。

**为什么需要**：需要在 Linux 上运行的程序，其中 Windows 专用的 P/Invoke、注册表访问和反斜杠路径，现有的静态检查（模块 1A 和 `ctor_param_check`）都不检测，需要人工复核。这个工具把它们列出来。

**它不能证明什么**：报告里的每一条只是需要人工判断的位置，不是“程序在 Linux 上会失败”的证明。它只看元数据：反射、运行时拼接出来的路径，以及 Windows 专用的 .NET API（如 WMI、`Process.Start` 启动 `.exe`）都不检查。P1 的库列表是固定的，不在列表里的 Windows 库（如 `d3d11.dll`）只会出现在 `[信息] P0` 中。

它只写报告，不修改输入文件，不运行输入里的代码。`bs.exe` 不调用它。

**构建**：

```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

`deploy.ps1` 会生成 `dist\platform_scan.exe`，并把 `dnlib.dll` 放在同一目录。只想单独构建时，运行 `src\dotnet\platform_scan\build.ps1`（输出在源码目录，不入库）。

**用法**：

```powershell
dist\platform_scan.exe <程序集（.dll 或 .exe）或文件夹> [--out <报告文件>]
```

- 不加 `--out`：报告打印到屏幕（标准输出）。
- 加 `--out`：写入 UTF-8 文本文件（无 BOM）。报告文件不能是已存在的文件夹，也不能放在输入文件夹里；它的上级文件夹必须已存在（工具不会替你创建文件夹）。
- 输入是文件夹时：只看该文件夹第一层的 `.dll` 和 `.exe`（不进子文件夹），按文件名排序。原生 DLL 和无法读取的文件会被跳过：报告里为它写一段 `== 文件名 ==`，内容是 WARN 和原因；标准错误里写一行 WARN。

示例（输出是一次真实运行的结果，取自测试用的程序集 `PinvokeA.dll`，不是你的程序；`SHA256` 的值随文件变化，这里省略）：

```powershell
dist\platform_scan.exe .\protected\MyApp.dll --out .\scan-report.txt
```

```
platform_scan 报告（只读）：没有修改输入，没有运行输入中的代码

== PinvokeA.dll ==
SHA256: ……
目标框架: （未标注）
[高] P1 Fix.P.Native.GetTickCount kernel32.dll
[高] P1 Fix.P.Native.MessageBeep user32
[高] P1 Fix.P.Native.GetCurrentProcessId KERNEL32.DLL
[高] P1 Fix.P.Native.PutsWin msvcrt.dll，入口 puts
[高] P1 Fix.P.Native.RegOpen advapi32.dll，入口 RegOpenKeyExW
[信息] P0 Fix.P.Native.getpid libc
[信息] P0 Fix.P.Native.sk_version libSkiaSharp
[信息] P0 Fix.P.Native.NotWindows kernel32x.dll
[信息] P0 Fix.P.Native.D3D11Stub d3d11.dll
汇总: P1 5、P0 4、R1 0、S1 中 0 / 低 0
```

**读报告**

- 每个程序集一段：文件名、SHA256、目标框架（来自元数据，没有标注时写“（未标注）”），然后是各条发现，最后是汇总行。
- 发现按严重度排序：高、中、低、信息。P 组的依据是 DLL 名（入口名与方法名不同时，后面加上入口名）；R 组的依据是成员名或签名里的注册表类型；S 组的依据是字符串内容，用双引号括起，换行换成空格，超过 160 个字符截断。
- 一个 P/Invoke 方法记一条；R1 每个方法最多一条；S1 每处字符串字面量记一条（同一字符串在两处出现就记两条）。
- 汇总行不影响退出码：有发现也返回 0。

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 扫描完成，报告已输出（有发现也是 0）。文件夹里至少有一个文件被检查 |
| 64 | 用法错误，或 `--out` 位置不允许（指向已存在的文件夹，或在输入文件夹之内） |
| 65 | 单个输入不是可读的托管程序集（例如原生 DLL，或损坏）；或文件夹里一个文件都没有检查（顶层没有 `.dll` 或 `.exe`，或全部被跳过）。文件夹模式下报告照常写出，里面有跳过的原因 |
| 66 | 输入不存在；单个文件输入时无法读取（例如被独占锁定）；或文件夹无法列出。文件夹里单个无法读取的文件只会被跳过，不返回 66 |
| 70 | 内部错误；或检查期间输入文件被改动（结果作废） |
| 73 | 无法写出报告文件（上级文件夹不存在、写入失败，或标准输出写入失败） |

**限制**

- 只读元数据，不运行程序，所以不知道程序是否真的会走到这些代码。
- 反射、动态加载、运行时拼接的路径不检查；字符串只看字面量。
- P1 的库列表固定（见规格第 4 节）。不检查原生库本身的内容（C/C++ 代码）。
- 结果只对检查时的文件有效；检查期间文件被改动时返回 70。

**已验证**：`tests/benchmarks/test_platform_scan.ps1` 69 PASS，0 FAIL，3 INFO（2026-12-30；2026-12-27 的 66 PASS 之后加入了 A-13 至 A-15）。规格见 `src/dotnet/platform_scan/spec.md`。

## 19. 只读检查：base_member_check

**它做什么**：读取 .NET 程序集的元数据（不运行它），列出代码中调用“非公开嵌套基类”成员的调用点。这些调用点在保护版中可能抛出 `MissingMethodException`（见第 17 节限制 ②）。每一行给出调用方、调用方可见性、被调用的成员、声明它的类型和调用次数，并按等级排序：

- 高：声明类型是嵌套类型，有效可见性为内部、受保护或受保护的内部，调用的是 get 或 set 访问器。
- 中：声明类型是嵌套的内部类型，调用的是普通方法。
- 低：声明类型是嵌套的受保护或受保护的内部类型，调用的是普通方法。
- 信息：只列出，不判定。包括字段、静态成员、私有成员和事件访问器；公开的嵌套基类；顶层的非公开基类；调用方在基类之内；另一个程序集里的基类（无法解析可见性）。

等级是按探针结果定的经验规则（Obfuscar 3.0.0-beta.22，`HidePrivateApi` 开启），不是对 Obfuscar 改名规则的模拟（规格第 5 节）。

**不列出**：调用方是基类本身或其派生类（如 `base.` 调用）；构造函数；声明类型不是基类；公开的顶层基类；`System.` 和 `Microsoft.` 开头的基类。

（D11，2026-12-29 探针：派生类内直接调用继承成员、嵌套派生类，以及基类方法体内的自调用，在保护版都不抛，所以不列出。调用方嵌套在基类之内但不是派生类的情形，2026-12-29 补测中测过：保护版不抛，工具记为信息（规格第 11.6 节）。）

**它不能证明什么**：报告只说明这些调用点存在，不说明它们在运行时会被执行，也不说明保护版会失败。它只读元数据，看不到反射、运行时拼接的成员名和动态代理。它不修复问题：保护版的行为不变。

它只写报告，不修改输入文件，不运行输入里的代码。`bs.exe` 不调用它。

**构建**：

```powershell
powershell -ExecutionPolicy Bypass -File deploy.ps1
```

`deploy.ps1` 会生成 `dist\base_member_check.exe`，并把 `dnlib.dll` 放在同一目录。只想单独构建时，运行 `src\dotnet\base_member_check\build.ps1`（输出在源码目录，不入库）。

**用法**：

```powershell
dist\base_member_check.exe <DLL 或文件夹> [--out <报告文件>]
```

- 不加 `--out`：报告打印到屏幕（标准输出）。
- 加 `--out`：写入 UTF-8 文本文件（无 BOM）。报告文件不能是已存在的文件夹，也不能放在输入文件夹里；它的上级文件夹必须已存在（工具不会替你创建文件夹）。
- 输入是文件夹时：只看该文件夹第一层的 `.dll`（不进子文件夹），按文件名排序。无法读取的 DLL 会被跳过：报告里为它写一段 `== 文件名 ==`，内容是 WARN 和原因；标准错误里写一行 WARN。

示例（输出是一次真实运行的节选，取自测试用的探针程序集 `BmcProbe.dll`，不是你的程序。`SHA256` 的值随文件变化，这里省略；中间省略的行用“……”表示）：

```powershell
dist\base_member_check.exe .\protected\MyApp.dll --out .\base-report.txt
```

```
base_member_check 报告（只读：没有修改输入，没有运行输入中的代码；只提示，不改保护）
等级（只提示）：高、中、低、信息。判定规则见 spec.md 第 5 节。本报告不判断程序会不会走到这些调用点。

== BmcProbe.dll ==
SHA256: ……
[高] 调用方 BmcProbe.InternalSide::GetIntDerName（调用方可见性：内部）→ get 访问器 get_Name，声明于嵌套类型 BmcProbe.OuterBaseAccess/IntBase（内部）× 1
……
[高] 调用方 BmcProbe.MainSide::GetIntDerName（调用方可见性：公开）→ get 访问器 get_Name，声明于嵌套类型 BmcProbe.OuterBaseAccess/IntBase（内部）× 1
……
[中] 调用方 BmcProbe.MainSide::CallIntDerGreet（调用方可见性：公开）→ 普通方法 Greet，声明于嵌套类型 BmcProbe.OuterBaseAccess/IntBase（内部）× 1
……
[低] 调用方 BmcProbe.MainSide::CallPIDerGreet（调用方可见性：公开）→ 普通方法 Greet，声明于嵌套类型 BmcProbe.OuterBaseAccess/PIBase（受保护的内部）× 1
……
[信息] 调用方 BmcProbe.OuterTop::CallTopGreet（调用方可见性：公开）→ 普通方法 Greet，声明于顶层类型 BmcProbe.TopBase（内部）× 1
……

汇总: 高 22，中 2，低 3，信息 4
```

**读报告**

- 每个程序集一段：文件名、SHA256，然后是各条发现。最后一行是汇总：`汇总: 高 N，中 N，低 N，信息 N`。
- 发现先按等级排序（高、中、低、信息）；同一等级内按调用方类型名、方法名、成员名排序。
- 同一调用方方法、同一成员只记一行；`× N` 是这个方法里调用它的次数。
- 调用方可见性是调用方方法的访问级别，与它所在类型（含所有外层类型）的有效可见性取交集。
- 汇总和等级不影响退出码：有发现也返回 0。

**退出码**

| 退出码 | 含义 |
|---|---|
| 0 | 检查完成，报告已输出（有发现也是 0）。文件夹里至少有一个 DLL 被检查 |
| 64 | 用法错误；或 `--out` 指向已存在的文件夹，或位于输入文件夹之内 |
| 65 | 单个输入不是可读的托管 .NET 程序集（例如原生 DLL，或损坏）；或文件夹里没有一个可检查的托管 DLL（此时不写报告） |
| 66 | 输入不存在；单个文件无法读取（例如被独占锁定）；文件夹无法列出。文件夹里单个无法读取的 DLL 只会被跳过 |
| 70 | 内部错误；或检查期间输入文件被改动（结果作废） |
| 73 | 无法写出报告（`--out` 的上级文件夹不存在、写入失败，或标准输出写入失败） |

**限制**

- 样本小：等级只来自 Obfuscar 3.0.0-beta.22 的探针结果；3.0.3 及以上版本未测（规格第 10 节）。
- 字段、静态成员、私有成员和事件访问器没有实际测过，记为信息。构造函数调用不列出。
- 派生类访问另一个嵌套基类实例的成员时，不列出（已知限制）。
- 覆写（override）、泛型基类、接口和嵌套在基类之内的非派生调用方已补测（规格第 11.6 节）。仍没有测过：泛型方法、显式接口实现、接口默认方法、protected internal 基类的覆写（规格第 10 节）。
- 重载按参数类型区分。找不到同名且参数相同的成员时，只按名字匹配（例如泛型实例，参数类型写法不同），结果可能与实际声明不符（规格第 6 节第 3 步）。
- 另一个程序集里的基类（不是 `System.` 或 `Microsoft.`）的成员调用都记为信息，报告可能较长。
- 报告里有目标程序的类型名。规格建议把报告放在仓库之外（第 9 节）。

**已验证**：`tests/benchmarks/test_base_member_check.ps1`：PASS 40，FAIL 0，NOT RUN 1（B9e：运行中输入被改动时返回 70，未实现），INFO 80，退出码 3（2026-12-29，加入补测后）。规格见 `src/dotnet/base_member_check/spec.md`。

## 20. 相关文件

- `src/dotnet/module_1a/spec.md`、`src/dotnet/module_1b/spec.md`、`src/dotnet/module_1c/spec.md`：各模块的规格与决定点。
- `dependencies.md`：依赖清单与校验值。
- `src/dotnet/module_2b/spec.md`、`src/native/module_3a/spec.md`、`src/dotnet/module_4a/spec.md`：`bs.exe`、3A、4A 的规格与决定点。规格面向开发者，不是使用说明。
- `src/dotnet/ctor_param_check/spec.md`：只读检查工具的规格（用法见第 17 节）。
- `src/dotnet/platform_scan/spec.md`：只读检查工具的规格（用法见第 18 节）。
- `src/dotnet/base_member_check/spec.md`：只读检查工具的规格（用法见第 19 节）。
- `tests/benchmarks/`：各模块的验收脚本（`powershell -ExecutionPolicy Bypass -File <脚本> -Confuser <路径>`）。
