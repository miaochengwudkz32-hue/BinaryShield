# Module 2A — Obfuscar 3.0 配置生成器 · 规格文档

> 状态：**已实现，基准全部通过（2026-11-20）**：P 15/15、A 35/35、B 8/8（`tests/benchmarks/test_module_2a.ps1`）。STEP 8：DeepSeek 第一轮与 Haiku 5.5 交叉审查（第 13 节）已完成并修改；Opus 审查待做。正则结尾已改为 `\z`（见第 13 节）。目录输入（第 14 节）已于 2026-12-20 实现，基准 50/50。
> 对应：Obfuscar 3.0.0-beta.22（`Obfuscar.GlobalTool`，见 `dependencies.md`）。
>
> 决定点 A 已确认为正则写法 `rx="^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z"`。基准 P 组已实测通过（Obfuscar 接受该写法，跳过效果正确；不带 `^` `$` 的对照版会误伤 AvaloniaApp47）。其余决定点 B–I 按推荐方案确认。

## 1. 目标

读取 Module 1A 输出的 JSON 清单，生成一份 Obfuscar 3.0 的 XML 配置文件（`obf.xml`）。
配置里对 `Avalonia` 与 `CompiledAvaloniaXaml` 两个命名空间使用 `SkipNamespace` 排除，输出目录为 `protected\` 子目录。
目标是 .NET 8 程序，与 Module 1B（ConfuserEx2 的 `.crproj`，面向 .NET Framework 4.x）对应。

本模块**只生成配置文件**：
- 不运行 Obfuscar（运行与集成是后续模块的事）；
- 不修改输入的 JSON 或目标程序；
- 不实现任何混淆或加密算法。

## 2. 输入

| 项 | 来源 | 说明 |
|---|---|---|
| Module 1A 的 JSON | 命令行第 1 个参数 | 由 `module_1a.exe` 产生，`schemaVersion` 必须为 `"0.1"` |
| 目标程序路径 | JSON 的 `input.path` | 必须是绝对路径，且文件存在 |
| 目标框架 | JSON 的 `input.targetFramework` | 必须是 .NET 8（见决定点 F） |
| 配置输出路径 | 命令行第 2 个参数 | 绝对或相对路径；相对路径按当前目录转换为绝对路径（决定点 I） |

## 3. 输出

一份 UTF-8（无 BOM）的 XML 文件，结构如下（路径为示例）：

```xml
<?xml version="1.0" encoding="utf-8"?>
<Obfuscator>
  <!-- 排除的命名空间（来自 1A 清单中 skip:true 的类型）: Avalonia.Controls, ... -->
  <Var name="InPath" value="C:\build\bin\Release\net8.0" />
  <Var name="OutPath" value="C:\build\protected" />
  <Var name="KeepPublicApi" value="true" />
  <Var name="HidePrivateApi" value="true" />
  <Module file="C:\build\bin\Release\net8.0\YourApp.dll">
    <SkipNamespace name="Avalonia" />
    <SkipNamespace name="Avalonia.*" />
    <SkipNamespace name="CompiledAvaloniaXaml" />
    <SkipNamespace name="CompiledAvaloniaXaml.*" />
  </Module>
</Obfuscator>
```

- `InPath`：目标程序所在目录（`input.path` 的父目录）。Obfuscar 用它解析依赖 DLL。
- `OutPath`：配置文件所在目录下的 `protected` 子目录（决定点 E）。
- `Module file`：目标程序的绝对路径。
- 四条 `SkipNamespace` 是 Avalonia 规则（第 5 节）。
- 两个 `Var`（`KeepPublicApi`、`HidePrivateApi`）的值与 Obfuscar 默认值相同，显式写出是为了让配置自描述（决定点 B）。

## 4. 处理步骤

1. 读取 JSON（`System.Web.Extensions`，与 1A、1B 一致）。
2. 校验：`schemaVersion == "0.1"`；`input.isManaged == true`；`input.targetFramework` 为 .NET 8；`input.path` 为绝对路径且文件存在。任何一项不满足，不生成文件。
3. 遍历 `assemblies → modules → types`，收集 `skip == true` 的命名空间。
4. 一致性检查：每个 `skip:true` 的命名空间都必须被第 5 节的规则（一条正则）覆盖（决定点 D）。
5. 用 `System.Xml.Linq` 生成 XML。不用字符串拼接，路径中的 `&`、引号、空格、中文由 XML 库转义。
6. 先写临时文件，再替换目标文件（与 1B 一致）。
7. 没有任何 `skip:true` 类型时，照常生成，并输出以 `WARNING:` 开头的提示，退出码为 0（决定点 C）。

## 5. Avalonia 规则在 Obfuscar 中的实现

**Obfuscar 的 `SkipNamespace name` 不是正则**，而是通配符：`*` 匹配任意长度字符，`?` 匹配单个字符，并且必须整个字符串匹配。只有以 `^` 开头的值才当作正则（`rx` 属性）。
这一点来自上游源码：`Helper.MatchWithWildCards` 与 `NamespaceTester`（`obfuscar/obfuscar` 仓库，`src/Obfuscar/Helper.cs`、`src/Obfuscar/NamespaceTester.cs`）。

由此得到的语义：
- `Avalonia*` 会匹配 `AvaloniaApp47`。应用自己的命名空间如果以 `Avalonia` 开头，就会被误排除。这与 2026-11-02 的记录一致。
- `Avalonia.*` 只匹配以 `Avalonia.` 开头的命名空间，**不匹配** `Avalonia` 本身，所以还需要单独一条精确规则。

因此采用四条规则：`Avalonia`、`Avalonia.*`、`CompiledAvaloniaXaml`、`CompiledAvaloniaXaml.*`，与 Avalonia 规则（`CLAUDE.md`）一致。
等价的单条正则写法是 `rx="^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z"`（决定点 A）。

**`SkipNamespace` 的效果**：上游源码中，类型的改名判断（`ShouldSkip(TypeKey, …)`）和字符串隐藏判断（`ShouldSkip(method.TypeKey, TypeAffectFlags.AffectString, …)`）都先检查命名空间。因此排除后，该命名空间的类型既不改名，其方法里的字符串也不被隐藏，效果与 1B 的"移除全部保护项"对应。

## 6. 决定点（请逐条确认）

**A. 规则写法：四条通配符，还是一条正则？**
- 推荐：四条通配符。它与上游文档的写法一致，也容易读。
- 备选：`rx="^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z"`。一条即可，但读的人需要懂正则。

**B. 是否显式写出 `KeepPublicApi` 与 `HidePrivateApi`？**
- 推荐：显式写出，值为 `true`（与默认值相同）。
- 理由：配置文件本身说明了保护的边界。基准会验证 Obfuscar 能接受这两个变量名。

**C. 没有 Avalonia 类型时怎么办？**
- 推荐：与 1B 一致。照常生成，输出 `WARNING:`，退出码 0。
- 理由：缺少 Avalonia 类型不代表配置错误。

**D. `skip:true` 的命名空间不被规则覆盖时？**
- 推荐：失败，退出码 65，不生成文件。
- 理由：1A 的分类与 2A 的规则不一致，说明其中一方的假设有问题，不应该静默通过。

**E. 输出目录**
- 推荐：配置文件所在目录下的 `protected` 子目录（与 1B 的决定点 F 一致）。2A 不创建该目录，只把它写进 `OutPath`。
- 待基准验证：Obfuscar 是否会自己创建 `OutPath`。

**F. 目标框架**
- 推荐：只接受 .NET 8，即 `input.targetFramework` 为 `.NETCoreApp,Version=v8.0`（或同一主版本）。其他框架退出码 65，并说明原因。
- 理由：本模块的目标是 .NET 8；.NET Framework 4.x 由 1B 处理。
- 待验证：真实 .NET 8 程序的 1A 输出中 `targetFramework` 的确切字符串。

**G. 命令行参数形式**
- 推荐：与 1B 一致，`module_2a.exe <manifest.json> <obf.xml>`。
- 不设 `--out`：输出目录由配置文件位置决定（决定点 E）。

**H. 语言与依赖**
- 推荐：C#，`csc.exe`（.NET Framework 4.7），`System.Web.Extensions` 解析 JSON，`System.Xml.Linq` 生成 XML。与 1A、1B 相同，不新增依赖。

**I. 相对路径**
- 推荐：配置文件里的路径一律写成绝对路径。命令行给出相对路径时，转换为绝对路径后写入，并在输出中打印转换结果。
- 理由：Obfuscar 3.0 beta 源码中，`InPath`/`OutPath` 不是绝对路径时会直接报错（`must be an absolute path`）。上游文档也说明相对路径已弃用。

## 7. 边界与异常

| 情况 | 行为 | 退出码 |
|---|---|---|
| 参数数量不对 | 打印用法 | 64 |
| JSON 文件不存在 | 报错 | 66 |
| JSON 不是合法 JSON，或结构不对（数组、布尔值类型错误） | 报错，不生成文件 | 65 |
| `schemaVersion` 不是 `"0.1"` | 报错 | 65 |
| `isManaged == false` | 拒绝（目标不是 .NET 程序） | 65 |
| `targetFramework` 缺失或不是 .NET 8 | 拒绝，说明实际值 | 65 |
| `input.path` 不是绝对路径，或文件不存在 | 拒绝 | 65 / 66 |
| 配置输出路径与 JSON 路径相同 | 拒绝，清单不改动 | 64 |
| 配置输出路径与目标程序相同 | 拒绝，目标程序不改动 | 64 |
| 目标程序位于输出目录（`protected\`）内 | 拒绝，目标程序不改动 | 64 |
| 清单中没有与输入文件同名的模块 | 拒绝，提示重新运行 1A | 65 |
| 命名空间格式不合法（含控制字符或换行、以点开头或结尾、含 `..`） | 拒绝 | 65 |
| `skip:false` 的类型被 SkipNamespace 规则覆盖（反向一致性） | 拒绝 | 65 |
| 清单不是合法的 UTF-8（严格解码，不替换字节；开头的 BOM 允许） | 拒绝 | 65 |
| 一致性检查失败（决定点 D） | 拒绝，列出未覆盖的命名空间 | 65 |
| 路径含空格、中文、`&`、引号 | XML 库转义，路径原样还原 | — |
| 同一输入运行两次 | 输出字节完全相同（幂等） | — |
| 配置输出路径已存在 | 覆盖，先写临时文件再替换 | — |
| 写文件失败 | 报错，原文件保持不变 | 73 |

## 8. 验收标准（候选，待确认后写入基准脚本）

1. 生成的配置是合法 XML，根元素为 `Obfuscator`。
2. `InPath`、`OutPath`、`Module file` 都是绝对路径。
3. `OutPath` 等于配置文件所在目录下的 `protected`。
4. 恰好四条 `SkipNamespace`，名字与第 5 节一致。
5. `KeepPublicApi` 与 `HidePrivateApi` 显式存在且值为 `true`（决定点 B）。
6. 含 Avalonia 类型的清单：生成成功，退出码 0。
7. 没有 Avalonia 类型的清单：退出码 0，输出 `WARNING:`（决定点 C）。
8. `skip:true` 的命名空间没有被规则覆盖：退出码 65，不生成文件（决定点 D）。
9. `targetFramework` 为 .NET Framework 4.7：退出码 65（决定点 F）。
10. `isManaged == false`：退出码 65，不生成文件。
11. 输入 JSON 不存在：退出码 66。
12. 路径含空格、中文、`&`：仍是合法 XML，路径原样还原。
13. 同一输入运行两次，输出文件逐字节相同。
14. 配置输出路径与清单相同，或与目标程序相同：退出码 64，相应文件不被修改（基准 A21、A26）。
15. **端到端（可选，需要 Obfuscar 与 .NET 8 SDK）**：用生成的配置对一个 .NET 8 测试程序运行 Obfuscar，退出码 0；输出 DLL 可运行。

## 9. 依赖

- `csc.exe`（.NET Framework 4.7）、`System.Web.Extensions`、`System.Xml.Linq`：与 1A、1B 相同。
- 没有新增依赖。Obfuscar 本身不由本模块调用；端到端验证（第 8 节第 15 条）需要 Obfuscar 3.0.0-beta.22，已在 `dependencies.md` 登记。

## 10. GitHub 初步检查（STEP 3 的初步结果，最终结论在基准确认后补充）

搜索 `obfuscar config` 与 `SkipNamespace`，找到的现成配置生成器：
- `SirLpc/GenerateObfuscarConfigForUnity`：面向 Unity，9 星，2023 年最后推送，无许可证。
- `kiraventom/ObfuscarConfigGenerator`：0 星，2025-12 最后推送，无许可证。
- `hsu-net/obfuscar`：MSBuild 集成，3 星，2026-01 最后推送。

结论：都没有许可证，或规模太小，不适合复用代码。Obfuscar 的配置格式很简单，我们自己写，结构与 Module 1B 一致。
匹配语义直接读上游源码确认（第 5 节）。

## 11. 不在本模块范围

- 运行 Obfuscar，或把它集成进流水线（后续模块）。
- 任何混淆、加密、改名算法。
- 原生二进制（C/C++/Rust）。
- Linux 上运行配置生成器（方案 A：工具只在 Windows 上运行）。
- Obfuscar 的 `SkipType`、`SkipMethod` 等更细的规则（当前只按命名空间排除，与 1B 的粒度一致）。

## 12. 已知风险

- Obfuscar 3.0 仍是 beta，版本之间可能有变化。配置语法以 `3.0.0-beta.22` 为准。
- 2A 只检查 1A 的清单，不检查目标程序本身。清单不准确时，配置也不准确。
- 通配符规则的语义已读源码确认，但只在本版本上验证过。
- Obfuscar 的安全说明提醒：它依赖底层的 PE 读取 API，不适合处理不可信的输入。目标程序必须是我们信任的程序。
- 模块名必须与输入文件名相同（不区分大小写）。目标程序在 1A 之后被改名时，模块名与文件名不一致，2A 以 65 拒绝，需要重新运行 1A。
- 清单中的 `input.sha256` 不被核对，因此 2A 不能证明清单与当前文件的字节一致。只保证模块名、路径和目标框架。清单被人工改写的风险没有处理。
- 路径相同的检查只比较字符串（忽略大小写）。符号链接、硬链接、8.3 短文件名指向同一文件时，检查不到。
- 用法错误的退出码是 64，而 1C 的参数错误仍是 1。两者不一致，1C 本次未改（不在本次范围）。

---

## 请确认的决定点

1. **A** 规则写法：四条通配符（推荐）还是一条正则？
2. **B** 是否显式写出 `KeepPublicApi` / `HidePrivateApi`（推荐：是）？
3. **C** 没有 Avalonia 类型时：WARNING 并退出 0（推荐）？
4. **D** 一致性检查失败时：退出码 65（推荐）？
5. **E** 输出目录：配置文件同级的 `protected`（推荐）？
6. **F** 目标框架只接受 .NET 8（推荐）？
7. **G** 命令行：`module_2a.exe <manifest.json> <obf.xml>`（推荐）？
8. **I** 相对路径：转换为绝对路径后写入（推荐）？

确认后进入 STEP 2：先写基准脚本 `tests/benchmarks/test_module_2a.ps1`，再停下来等确认。

## 13. 实现结果（2026-11-20）

- 代码：`src/dotnet/module_2a/Program.cs`（C#，`csc` / .NET Framework 4.7，`System.Web.Extensions` 解析 JSON，`System.Xml.Linq` 生成 XML）。
- 基准：`tests/benchmarks/test_module_2a.ps1`。P 组（Obfuscar 直接测）15/15；A 组（module_2a.exe 合成清单）25/25；B 组（端到端，保护后的程序输出与未保护版一致）8/8。
- 基准过程中的两处说明：
  - A23 最初传入两个空字符串，这不是"参数太少"，测试写错了。在运行前改为只传一个参数。
  - A24（无盘符的 `\` 开头路径）、A25（配置路径是盘符根）是自检后补的两个用例，对应代码里新增的两处检查。
- B3 确认：Obfuscar 3.0.0-beta.22 会在 OutPath 不存在时自动创建它（决定点 E 的待验证项已确认）。2A 本身不创建该目录。
- 与 1A 的关系：1A 的 `skip` 规则已在同一批修改中加入 `CompiledAvaloniaXaml`（见 `module_1a/spec.md` 第 5 节），两者现在一致。
- 2026-11-20 DeepSeek 交叉审查后的修改（本次只收到以下四条的结论，其他意见未收到，未记录）：
  - 新增检查：配置输出路径与目标程序相同时拒绝，退出码 64（基准 A26）。
  - 用法错误（参数数量不对）的退出码由 1 改为 64，与 1A、1B 一致（基准 A23）。
  - 核实（无需改代码）：`BuildConfig` 的 `SkipNamespace` 只写固定的 `SkipRegex` 常量；`skip:true` 的命名空间只出现在 XML 注释里，注释经过 `SafeComment` 处理。
  - 核实（无需改代码）：`AsList` 对非数组输入（字符串、对象、数字、布尔值、null）返回 null，不返回空列表。
- 2026-11-20 Haiku 5.5 交叉审查后的修改（审查意见的第 2–6 条）。第 1 条的内容没有收到，未处理。
  - 第 2 条（程序集过滤）：已修。只处理模块名与输入文件同名的模块，没有匹配模块时以 65 拒绝。核实：1A 每次只输出一个程序集、一个模块，所以真实流水线的输出不受影响；这一改动防的是人工改写或拼接的清单（基准 A31、A32）。
  - 第 3 条（反向一致性）：已修。被正则覆盖、却是 `skip:false` 的类型，以 65 拒绝（基准 A27）。
  - 第 4 条（正则与命名空间格式）：已修。正则结尾由 `$` 改为 `\z`；命名空间不得含控制字符或换行，不得以点开头或结尾，不得含 `..`（基准 A28、A29）。核实：`$` 确实会匹配 `"Avalonia\n"`（PowerShell 测试）。格式校验已先拒绝换行，`\z` 是第二道防线。
  - 第 5 条（输入位于输出目录内）：已修，退出码 64。目标程序位于 `protected\` 内时，Obfuscar 的输出会覆盖输入（基准 A30）。
  - 第 6 条（严格 UTF-8）：已修。非法字节以 65 拒绝，不替换为 U+FFFD（基准 A33、A33b）；开头的 BOM 允许（基准 A34）。JSON 解析只捕获 `ArgumentException` 与 `InvalidOperationException`。核实：默认解码确实会替换非法字节（PowerShell 测试）。
  - 基准结果：P 15/15、A 35/35、B 8/8。测试夹具的改动：`New-Manifest` 的模块名改为取输入文件名；B 组探针 `CompiledAvaloniaXaml.Sub` 的清单标记改为 `skip:true`（与反向检查一致；Obfuscar 的配置不受影响）。

## 14. 目录输入（2026-12-20 确认，已实现）

> 状态：**已实现（2026-12-20）；复核后有修正，见 14.12**：基准 63/63 PASS：G0 11/11、D 29/29、X 13/13、E 9/9、R 1/1（`tests/benchmarks/test_module_2a_dir.ps1`）。决定点 J1–J7 已确认（见 14.6；J5 已按复核修改）；实现中的决定见 14.11。第 1–13 节的清单模式行为不变。

### 14.1 目标

让 2A 接受一个目录作为输入：对目录顶层的每个 .NET 8 托管 DLL 生成一个 `<Module>`，全部合并进同一份 `obf.xml`。Avalonia 排除规则（第 5 节）保持不变，并且对每一个 `<Module>` 都使用同样的 `SkipNamespace rx` 正则。

动机：2026-12-20 的测试中，`bs.exe protect` 只能处理单个 DLL，结果只保护了 WoWDatabaseEditor 的启动器 DLL（9 个类型）。其余 223 个依赖没有被保护。要覆盖整个应用，2A 需要接受目录。

### 14.2 实测依据

数据来自 WoWDatabaseEditor（BAndysc/WoWDatabaseEditor，MIT）的 Release 构建输出，顶层共 224 个 DLL。每个 DLL 都用 Module 1A 读取了 `targetFramework`。

| 类别（1A 的 `targetFramework`） | 数量 | 说明 |
|---|---|---|
| `.NETCoreApp,Version=v8.0` | 134 | 其中 Avalonia 包 39 个，应用自身（SAMPLE.*、WoWDatabaseEditor、BaseDesktopLoader 等）52 个，其它第三方 43 个 |
| `.NETCoreApp` v2.0–v7.0 | 54 | 不是 .NET 8，不纳入 |
| `.NETStandard` v1.0–v2.1 | 34 | 不是 .NET 8，不纳入 |
| `v4.0.30319`（.NET Framework） | 2 | 不纳入 |
| 非托管 | 0 | 顶层没有原生 DLL |

第三方 .NET 8 库（43 个）包括：ReactiveUI、Splat、DynamicData、Prism.Avalonia、Prism.Unity.Avalonia、CommunityToolkit.Mvvm、Dock.*、DBCD.*、MySqlConnector、Serilog.*、Microsoft.Extensions.*、TheEngine、TheMaths、TheAvaloniaOpenGL、OpenGLBindings、KTrie、Tmds.DBus.Protocol、AsyncAwaitBestPractices.*、Classic.Avalonia.*。

这些第三方库不在 Avalonia 规则里。如果全部纳入，Obfuscar 会改名它们的非公开类型。ReactiveUI 和 Prism 依赖反射和类型名，所以这一点有运行时风险（见 14.7）。

### 14.3 输入

命令行：`module_2a.exe <输入> <obf.xml> [--exclude <glob>]...`

- `<输入>`：
  - 已存在的**文件**：原有的 1A 清单 JSON，行为不变；
  - 已存在的**目录**：新的目录模式；
  - 都不是：退出码 66。
- `--exclude <glob>`：可重复。按文件名（不含目录部分）匹配，不区分大小写，`*` 匹配任意长度，`?` 匹配一个字符。**在运行 1A 之前判断**：被匹配的 DLL 不运行 1A，不生成 `<Module>`，并在输出中列出（原因 `excluded by --exclude`）。
- `module_1a.exe`：与 `module_2a.exe` 位于同一目录。找不到则退出码 66。不提供覆盖选项（决定点 J6）。

### 14.4 处理步骤（目录模式）

1. 列出目录**顶层**的 `*.dll`，不递归进入子目录。按文件名排序（序数比较）。
2. 对每个**未被 `--exclude` 匹配**的 DLL 运行一次 `module_1a.exe <dll> <临时目录>\<name>.json`，每个 DLL 一个进程。1A 非零退出 → 该 DLL 跳过，原因为 `module_1a 失败（退出码 N）: 输出摘要`（单行，最多 300 字符），不阻断整批（见 14.12）。退出码为 0 却没有生成清单 → 退出码 70，不写 `obf.xml`。
3. 对每个清单分类（读取 `input.isManaged` 与 `input.targetFramework`）：
   - `isManaged` 不为 true → 跳过，原因 `native/unmanaged`；
   - `isManaged` 为 true 且框架为 `.NETCoreApp,Version=v8.x` → 纳入；
   - 其它托管框架 → 跳过，原因 `not .NET 8 (实际值)`；
   - 文件名匹配任一 `--exclude` → 跳过，原因 `excluded by --exclude`（步骤 2 之前已判断，未运行 1A）。
   没有任何 DLL 被纳入 → 退出码 65，不写文件。
4. 对每个纳入的 DLL，沿用第 4 节的步骤 3–4：收集 `skip:true` 的命名空间，检查它们是否被第 5 节的规则（一条正则）覆盖。**逐模块**检查。任一模块不一致 → 退出码 65，不写文件（决定点 D 逐模块应用）。
5. 写出一份 `obf.xml`：
   - `InPath` = 输入目录（绝对路径）；
   - `OutPath` = 配置文件同级的 `protected`（决定点 E，不变）；
   - 每个纳入的 DLL 一个 `<Module file="<绝对路径>">`，按文件名排序；
   - 每个 `<Module>` 内都有一条与现有实现相同的 `SkipNamespace rx`（第 5 节，正则不变，决定点 A）；
   - `KeepPublicApi`、`HidePrivateApi` 与原来相同。
6. 标准输出：列出纳入的文件名、跳过的文件名及原因，最后一行为 `included N, skipped M`。有 DLL 因 1A 失败而跳过时，另在标准错误输出一行 `WARNING:`，列出这些 DLL（它们不在 `obf.xml` 中，不会被保护）。此时退出码为 75。不写其它文件。临时清单放在临时目录，结束时删除（成功或失败都删除）。

### 14.5 Avalonia 规则（不变）

- 每个 `<Module>` 内的 `SkipNamespace` 与现有实现相同：一条 `rx` 正则（决定点 A）。规则文本不改。
- 规则按命名空间生效，不按程序集名字生效。它覆盖的是命名空间为 `Avalonia`、`Avalonia.*`、`CompiledAvaloniaXaml`、`CompiledAvaloniaXaml.*` 的类型；嵌套类型按外层类型的命名空间计算。**它不覆盖框架包中的其它类型。**
- **2026-12-20 更正**：原文写“Avalonia 包（39 个）的类型全部被跳过，实际不会被改名”，这是错的。用真实 1A 扫描样例程序的输出（.NET 8，134 个 DLL），13 个 Avalonia 框架包中共有 697 个未被跳过（`skip:false`）的类型不在规则内：Avalonia.Markup.Xaml.Loader 344 个（含 `XamlX.*` 与全局命名空间类型）、Avalonia.FreeDesktop 145 个、Avalonia.Win32 74 个、Avalonia.Win32.Automation 55 个、Avalonia.Base 30 个、Avalonia.Remote.Protocol 28 个，其余各 1–6 个。另有 AvaloniaStyles（样例程序自己的程序集，不是框架）201 个。之前报告的 297 个（5 个包）偏低，因为当时没有计入全局命名空间与嵌套类型。这些类型不被 `SkipNamespace` 跳过，因此会由 Obfuscar 处理；它们对运行时的影响未测试（见 14.10）。
- 决定（用户，2026-12-20）：Avalonia 规则保持不变，不扩大规则，不增加白名单。上面的 697 个类型作为已知限制记录在 14.10，本次不改规则。
- 程序集名字以 `Avalonia` 开头的 DLL 不会因此被自动排除。

### 14.6 决定点（已确认）

**J1. 输入形式**
- 推荐：保留原有的清单输入，并新增目录输入。两者靠路径类型区分（文件或目录）。
- 备选：新增子命令，例如 `module_2a dir <目录> <obf.xml>`。
- 理由：2B（`bs.exe`）调用 2A 时仍传清单，2B 不需要改动。

**J2. 默认纳入哪些 DLL（最重要）**
- 字面要求是目录里所有 .NET 8 托管 DLL。实测会纳入 134 个，其中第三方 43 个（见 14.2）。
- 推荐：默认纳入全部 .NET 8 托管 DLL，与要求一致；提供 `--exclude`。真实运行时，由操作者用 `--exclude` 排除第三方库。2A 只生成配置、不运行 Obfuscar，操作者可以在运行 Obfuscar 之前检查 `obf.xml` 中的 `<Module>` 列表。
- 备选：默认只纳入白名单（例如 `SAMPLE.*.dll` 与 `WoWDatabaseEditor.dll`）。更安全，但每个项目都要维护白名单。
- 理由：默认行为与要求一致，风险由检查步骤和 `--exclude` 控制。

**J3. 非 .NET 8 的托管 DLL（实测 90 个，含 2 个 .NET Framework）**
- 推荐：跳过，并在输出中列出原因。
- 理由：要求是 .NET 8。.NETStandard 库技术上可以被 Obfuscar 处理，但纳入它们需要单独决定。

**J4. 原生与非托管 DLL**
- 推荐：跳过（1A 的 `isManaged == false`），并列出。不修改。
- 理由：Obfuscar 只处理 IL，原生 DLL 无法被它处理。

以下各项按推荐执行，如不同意请指出：

- **J5. 1A 失败**（2026-12-20 复核后修改，经用户确认）：某个 DLL 的 1A 非零退出 → 跳过该 DLL，列出原因，输出 `WARNING:`，其余 DLL 照常处理，仍写出 `obf.xml`，**退出码 75**（外部工具失败；见 14.12）。没有任何 DLL 被纳入时退出码 75，不写文件。1A 退出码为 0 却没有生成清单 → 退出码 70，不写文件。原先的理由（“部分配置会静默漏掉模块”）与此相反：实测中整批失败会使样例程序整个目录无法处理，因此改为跳过并列出，同时用非零退出码让调用方看见。
- **J6. 找不到 `module_1a.exe`**：退出码 66。与 2B 的 `--bin-dir` 默认值一致。
- **J7. 对全部顶层 DLL 运行 1A，而不是只运行候选 DLL**：1A 的 `targetFramework` 是唯一的判断依据，运行前无法判断。代价是 224 次进程启动，耗时待基准测量。

### 14.7 边界与异常

| 情况 | 行为 | 退出码 |
|---|---|---|
| 参数数量不对，或 `--exclude` 缺少参数 | 打印用法 | 64 |
| 输入既不是文件也不是目录 | 报错 | 66 |
| 目录顶层没有 `*.dll` | 报错 | 65 |
| 没有任何 DLL 被纳入（全部跳过或被排除） | 报错，列出跳过原因；不写文件 | 65（若有 1A 失败则为 75） |
| `module_1a.exe` 找不到 | 报错 | 66 |
| 某个 DLL 的 1A 非零退出 | 跳过该 DLL，列出原因，输出 `WARNING:`，仍写出 `obf.xml`；其余照常处理 | 75 |
| 某个 DLL 的 1A 退出码为 0，却没有生成清单 | 报错，不写文件 | 70 |
| 某个纳入模块的 `skip:true` 命名空间未被规则覆盖（决定点 D，逐模块） | 报错，列出模块与命名空间，不写文件 | 65 |
| `--exclude` 没有匹配到任何 DLL | 输出 `WARNING:`，照常生成 | 0 |
| `obf.xml` 路径与某个纳入的 DLL 相同 | 拒绝，DLL 不改动 | 64 |
| 纳入的 DLL 位于 `<配置目录>\protected` 内 | 拒绝，DLL 不改动（与清单模式的规则一致） | 64 |
| 写 `obf.xml` 失败 | 报错，原文件保持不变 | 73 |
| 同一输入运行两次 | 输出逐字节相同 | — |
| 文件名含空格、中文、`&`、引号 | XML 库转义，路径原样还原 | — |
| 清单模式（原有输入） | 行为不变 | 同第 7 节 |

### 14.8 验收标准（已写入基准脚本）

1. 目录模式生成的 `obf.xml` 是合法 XML，根元素为 `Obfuscator`。
2. 每个纳入的 DLL 恰好一个 `<Module>`，按文件名排序。
3. 每个 `<Module>` 都有且只有一条 `SkipNamespace rx`，正则与第 5 节一致（决定点 A）。
4. `InPath` 为输入目录的绝对路径；每个 `Module file` 为绝对路径；`OutPath` 为 `protected`。
5. 子目录中的 .NET 8 DLL 不被纳入。
6. 非 .NET 8 的托管 DLL 与原生 DLL 不被纳入，并在输出中列出原因。
7. `--exclude` 按文件名生效，不区分大小写。
8. 任一纳入模块的 skip 命名空间未被覆盖：退出码 65，不写文件。
9. 1A 非零退出：该 DLL 跳过并列出原因，其余照常，仍写出 `obf.xml`，退出码 75；没有任何 DLL 被纳入时退出码 75，且不写文件。1A 退出码为 0 却没有清单：退出码 70，不写文件（X2–X5、D7）。
10. 没有 .NET 8 DLL：退出码 65；输入不存在：退出码 66；`module_1a.exe` 找不到：退出码 66。
11. `obf.xml` 路径与纳入的 DLL 相同：退出码 64，DLL 不改动。
12. 同一输入运行两次，输出逐字节相同。
13. `Avalonia` 与 `CompiledAvaloniaXaml` 命名空间（含嵌套类型）的类型在被纳入时全部为 `skip:true`，被上述正则覆盖（D8、G0f）。框架包中其它命名空间的类型不在此项内（见 14.5）。
14. 回归：清单模式的 P、A、B 基准仍全部通过（P 15/15、A 35/35、B 8/8）。
15. 端到端：用目录模式生成的配置对一个含两个相互引用的 .NET 8 DLL 的测试程序运行 Obfuscar，退出码 0；保护版的运行输出与未保护版一致。
16. `--exclude` 匹配的 DLL 不运行 1A（X1b、X1c、X4）；输出中列为 `excluded by --exclude`（X1d）。
17. 1A 非零退出的 DLL 出现在跳过列表中，附原因，并输出 `WARNING:`（X2b、X2e、X3）；其余 DLL 照常纳入（X2a、X2d）。

### 14.9 测试夹具（已实现）

- 目录夹具：A.dll 与 B.dll（A 引用 B，都是 .NET 8）；C.dll（独立，.NET 8）；一个 .NET 8 的 Avalonia 命名空间测试 DLL；一个 .NET Framework 4.x DLL（`csc` 编译）；一个 .NETStandard 2.0 DLL（复制现有的 netstandard2.0 库）；一个 MinGW 编译的原生 DLL；子目录 `sub\` 中一个 .NET 8 DLL（应被忽略）。
- 不下载新的 NuGet 包。.NET 6/7 的夹具用 .NET 8 SDK 无法直接生成，所以非 .NET 8 的情况用上面的 .NET Framework 与 .NETStandard 夹具覆盖。
- 端到端的测试程序：一个控制台程序，A 调用 B，输出固定文本。
- 复核后新增（2026-12-20）：`stub1a` 对 `Crash.dll` 返回 -532462766，对 `Broken.dll` 返回 70，对 `NoManifest.dll` 返回 0 且不写清单；对其它文件运行真实 1A（`module_1a_real.exe`）；环境变量 `BS_STUB_LOG` 记录每次被调用的文件名（用于证明 `--exclude` 的 DLL 未运行 1A）。

### 14.10 风险与未覆盖的部分

- **2A 不再只读清单**：目录模式会启动外部进程 `module_1a.exe`。新的失败方式包括 1A 缺失、1A 失败、超时（未设超时，同 2B 的已知限制）。
- **Obfuscar 多模块**：跨模块的引用改名，以及反射（ReactiveUI、Prism、DI）依赖的类型名，只能在真实应用上验证。基准的端到端测试只覆盖小夹具。
- **Avalonia 程序集在多模块配置中的行为**：基准 D8 只检查 1A 的 skip 标记，不检查 Obfuscar 的实际输出。Obfuscar 对它们的改动需要在端到端中确认。
- **Obfuscar 不隐藏 `const` 字符串（2026-12-20 实测；限制来自 Obfuscar，不是 2A 或目录模式）**：Obfuscar 的字符串隐藏只处理 IL 中的 `ldstr`。`const string` 的值存放在元数据的 Constant 表中，不会被隐藏，保护后的 DLL 仍能用字节搜索找到明文。证据：同一个 DLL，`const` 版本的明文仍然存在；改为 `static readonly` 后明文消失；对 `const` 版本加 `HideStrings=true` 或把 `KeepPublicApi` 改为 false，结果都不变；清单模式（未改动的 2A）同样存在。对策：2A 不自己实现字符串加密（CLAUDE.md 禁止）。目标程序中若有敏感的 `const` 字符串，需要单独评估。基准 fixture 因此改用 `static readonly`，E5b 测的是 Obfuscar 实际隐藏的范围。
- **嵌套类型的检查盲区（复核发现，2026-12-23 已修复）**：修复前，1A 对嵌套类型报告 `namespace=""`、`skip=false`，2A 的一致性检查因此不覆盖它们。修复后 1A 取最外层类型的命名空间（见 1A 规格第 11 节），嵌套类型与顶层类型一样参与检查。2A 的代码没有改：对 `skip:true` 且 `namespace` 为空的类型，2A 仍以退出码 65 拒绝。Obfuscar 按外层类型的命名空间处理它们（测试中嵌套于 `Avalonia.Fake.Outer` 的 `InnerSecret` 名字被保留）。
- **`*.exe` 被静默忽略（复核发现，已知限制）**：目录模式只列出 `*.dll`；目录中的 `.exe` 不出现在纳入或跳过列表中（实测：`Tiny.exe` 未被列出）。对 .NET 8 的 apphost 影响小。
- **`--exclude` 模式的回溯（复核发现，已知限制）**：`GlobMatch` 把通配符转成正则，连续的 `*` 会造成指数级回溯。实测：40 字符文件名，5 个 `*` 约 16 ms，6 个约 124 ms，7 个约 690 ms；60 字符文件名，6 个 `*` 约 1.4 s，7 个约 11.4 s。只有操作者传入的模式会触发，结果是变慢，不是输出错误。改为迭代的通配符匹配即可消除，未改。
- **1A 无超时，输出无上限（代码阅读，未测）**：子进程的 stdout 与 stderr 全部缓存在内存中；1A 挂起时 2A 会一直等待。
- **`protected\` 中的旧文件不会清理（2026-12-30 测得）**：2A 只写 `obf.xml`。测试：`protected\` 中放一个旧 DLL，运行 module_2a（退出码 0）和 Obfuscar（退出码 0）后，旧文件仍在，SHA256 不变。经 bs.exe 不会遇到，因为 bs.exe 要求 `--out` 为空（USAGE.md 第 14 节）；直接运行 module_2a 或 Obfuscar 时会遇到。
- **1A 崩溃信息的文字编码（实测）**：子进程的 stderr 按 UTF-8 解码，而 .NET 运行时的崩溃信息用系统代码页输出，因此跳过原因中的部分文字会乱码（SAMPLE.SqlWorkbench.dll 的原因可见乱码）。只影响显示，不影响判断。未改。
- **被跳过的 DLL 不受保护（退出码 75 标明，见 14.12）**：配置仍写出，输出的保护目录缺少该 DLL。2B 的 75 表示“外部工具失败，没有可用的保护结果”；2A 的 75 表示“配置已写出，但有 DLL 未被纳入”。两者含义不完全相同，将来 2B 调用目录模式时必须区分。
- **Avalonia 框架包中 697 个类型不在 `SkipNamespace` 规则内（2026-12-20 复核发现，已知限制；用户决定规则保持不变）**：规则只覆盖 `Avalonia`、`Avalonia.*`、`CompiledAvaloniaXaml`、`CompiledAvaloniaXaml.*` 命名空间。真实样例程序的输出中，13 个 Avalonia 框架包共有 697 个 `skip:false` 的类型不在规则内（数字与分布见 14.5）。Obfuscar 会对它们改名。事实：现有端到端测试没有检查这些类型改名后的运行结果。推测（未验证）：Avalonia.Markup.Xaml.Loader 等包中的类型若被 XAML 或反射按名字查找，改名可能导致运行失败。对策未定：扩大规则或增加白名单都会改变规则，需要单独决定。
- **不在本次范围**：`bs.exe protect` 接受目录（2B 的改动，需要单独的规格）；运行 Obfuscar 本身；1A 的改动；把第三方库的白名单写进 2B。

### 14.11 实现结果（2026-12-20）

- 代码：`src/dotnet/module_2a/Program.cs`。清单模式的逻辑未改，只把解析拆成函数。与改动前的 `module_2a.exe` 对同一批清单比对（A.dll、AvaloniaFake.dll、NetFx、Native、NetStd、Mismatch 的清单，以及不存在的 JSON）：退出码、`obf.xml` 的字节、错误文字全部一致。唯一的文字差异：输入既不是文件也不是目录时，提示改为"找不到输入（清单文件或目录）"，退出码仍为 66。
- 基准：`tests/benchmarks/test_module_2a_dir.ps1`，63/63 PASS（2026-12-20 两次复核修正后；原 50 项，新增 X 组 13 项，D7 期望值改为新行为）。G0 11/11；D 29/29；X 13/13；E 9/9；R 1/1（清单模式 P 15/15、A 35/35、B 8/8）。
- 实现中作出的决定（规格未明确，列在这里供审查）：
  1. `--exclude` 与清单文件一起使用时，退出码 64。
  2. 配置输出路径与输入目录中的任何 DLL 相同（包括会被跳过的 DLL）时，退出码 64。规格只写"纳入的 DLL"，这里更严格，防止覆盖不被处理的 DLL。
  3. `--exclude` 在运行 1A 之前按文件名判断（2026-12-20 修改，见 14.12）：被匹配的 DLL 不运行 1A，原因 `excluded by --exclude`（原生 DLL 也一样）。原生 DLL 在 1A 之后按 `native/unmanaged` 跳过。`--exclude` 没有匹配到任何 DLL 时输出 `WARNING:`（按文件名匹配，不论该 DLL 是否会被纳入）。
  4. 1A 的临时清单放在 `%TEMP%\bs2a_<guid>\<name>.json`，成功或失败后都会删除。
  5. 原生 DLL 的 1A 清单没有 `targetFramework` 字段。目录模式先判断 `isManaged`，不要求该字段存在。
  6. 带结尾反斜杠的目录路径可以使用；`InPath` 原样保留该反斜杠（未做规范化）。
- 基准过程中的修正（检查写法的错误，期望值未变）：G0f 没有排除全局 `<Module>`（它的 namespace 为空，不属于 Avalonia 规则）；D2d 的正则区分大小写（`NetStd.dll` 含小写的 `d.dll`）。
- E5b：fixture 的 `Tag` 从 `const` 改为 `static readonly`，原因见 14.10。
- 未做：STEP 8 交叉审查的 DeepSeek 结果（摘录已准备，待用户转交后记录）；Claude（Opus）审查未做；`bs.exe protect` 接受目录（属于 2B，需要单独规格）；Linux 验证。

### 14.12 复核修正（2026-12-20）

复核发现两个会让目录模式整批失败的问题（均已实测）：

1. `--exclude` 没有阻止 1A 运行：被排除的 DLL 仍被 1A 处理；若它使 1A 失败，整批以退出码 70 结束。修正：`--exclude` 在运行 1A 之前按文件名判断（基准 X1、X4）。
2. 真实样例程序的输出中的 `SAMPLE.SqlWorkbench.dll` 使真实 1A 以退出码 -532462766（0xE0434352，dnlib 的 `DataReaderException`）结束，整批以退出码 70 失败，样例程序整个目录无法处理。修正：1A 非零退出时跳过该 DLL，列出原因（单行，最多 300 字符），输出 `WARNING:`，其余 DLL 照常处理，仍写出 `obf.xml`，退出码 75（基准 X2a、X2f、X3、D7）。1A 退出码为 0 却没有清单仍是 70（基准 X5）。

真实运行（样例程序的 225 个 DLL，真实的 module_1a.exe）：退出码 75；纳入 134，跳过 91；`SAMPLE.SqlWorkbench.dll` 列为 1A 失败，并输出 `WARNING:`。`obf.xml` 已写出（134 个 `<Module>`，不含 `SAMPLE.SqlWorkbench.dll`）；未运行 Obfuscar，未检查保护结果。

决定与风险：
- 退出码 75：有 DLL 因 1A 失败而未被纳入时返回 75（用户决定，2026-12-20）。配置仍写出。2B 中 75 表示外部工具失败，与此处的含义相近但不同，见 14.10。
- 复核中的其它发现（14.5 的覆盖范围、嵌套类型、`*.exe`、通配符回溯、超时与输出缓存、文字编码）记录在 14.10；未改代码。
- 14.5 的覆盖范围问题（697 个类型不在规则内）：规则保持不变（用户决定，2026-12-20），作为已知限制记录在 14.10。它是目前最大的未验证风险：改名后的运行结果未测试。
