# BitMono 评估：能否补上当前保护方案的强度缺口

> 状态：研究报告（2026-11-20）。只做了 GitHub 与网络检索。没有下载、安装或运行 BitMono，没有写代码。
>
> 方法：
> - GitHub：`gh repo view`、`gh release`、`gh issue`、`gh api` 读取仓库元数据、发布说明、issue 正文与评论、README。
> - 官方文档：网络搜索得到的摘要。逐项功能以官方文档为准。本报告标注了未核实的部分。
>
> 术语：我们的历史记录里"虚拟化"有两个意思。一是 VM 保护（本报告的意思）；二是 Avalonia 的 UI 列表虚拟化（见 the progress log 的旧记录）。

---

## 1. 结论

- **BitMono 补不上虚拟化、控制流混淆、反 dump、反篡改的缺口。** 它没有这些功能。
- **它能补上一部分字符串加密和代码混淆的缺口**：StringsEncryption（AES）、LocalVariableEncoding、NoNamespaces、BillionNops 等。但效果有限，而且与 Obfuscar 的改名和字符串隐藏有重复。
- **反调试只有 AntiDebugBreakpoints**（基于计时的检查，文档摘要）。反 dump 没有。
- **BitMono 支持 .NET 8**（README 的框架表格列出 .NET 8.0），有命令行、GitHub Action 和 MSBuild 集成，许可证为 MIT，项目仍在维护（最新发布 v0.45.0，2026-09-13）。
- **但有风险信号。** 2026-11-16 有两个 issue 报告 .NET 8 自包含发布后程序无法启动，都用了 FullRenamer，目前均未有维护者回复。BitMono 的主要用户群是 Unity，桌面 .NET 8 不是重点。
- **与 Avalonia 的兼容性：没有找到报告。** 唯一命中 "avalonia" 的 issue（#254）讨论的是 BitMono 自己的 GUI，与被保护的 Avalonia 程序无关。
- **与 Obfuscar 叠加的已知冲突：没有找到。** 官方文档有一页 "BitMono Combo"，但我们没能读到它的内容。

**推荐（一个优先项）：不把 BitMono 直接作为强度补丁集成进流水线。** 先做一个小实验：在一个 .NET 8 Avalonia 测试程序上，把 BitMono（只开 StringsEncryption）放在 Obfuscar 之后运行，检查三件事：(a) 程序能否启动，(b) Avalonia 界面能否正常显示，(c) 启动时间和渲染是否明显变慢。这一步需要下载 BitMono，需要你的同意。

---

## 2. 保护功能（逐项）

来源：README 的 Features 列表，以及官方文档的摘要（网络搜索）。"与需求的关系"一列是我们的判断。

| 功能 | 作用（来源） | 与需求的关系 | 备注 |
|---|---|---|---|
| StringsEncryption | 用 AES 加密字符串字面量（文档摘要）。Balanced 预设包含 | 字符串加密 | 运行时解密有明显性能代价（文档警告）。密钥与解密代码仍在程序集内，有经验的逆向者可以还原 |
| UnmanagedString | 基于已有保护（文档名称）；具体作用未读到说明 | 字符串加密（原生层） | Maximum 预设包含。在 .NET 8 托管程序上的适用性未核实 |
| BitMethodDotnet | 在方法体中插入无效 IL（文档摘要） | 代码混淆 | 目标是旧版 dnSpy。无效 IL 对运行时的影响需要测试 |
| LocalVariableEncoding | 局部变量编码（0.45.0 新增，README 与发布说明） | 代码混淆 | 新功能，实际效果与稳定性没有资料 |
| NoNamespaces | 去掉命名空间（Minimal 预设） | 代码混淆 | 与我们依赖命名空间的 Avalonia 排除规则有冲突风险，见第 7 节 |
| FullRenamer | 改名（Minimal 预设） | 代码混淆 | 与 Obfuscar 的改名重复。#328、#329 的启动失败都用了它 |
| ObjectReturnType | 改写返回类型（Balanced 预设，一份摘要） | 代码混淆 | 行为未核实 |
| AntiDe4dot / AntiILdasm | 破坏 de4dot、ILDasm 的兼容性（Balanced 预设，一份摘要） | 对抗工具 | 不是让代码难以理解，而是让特定工具失效 |
| BillionNops | 添加一个含 10 万条 nop 的方法（文档摘要） | 代码膨胀 | 增加体积，效果依赖反编译器。IL2CPP 下被跳过 |
| AntiDebugBreakpoints | 在方法体中插入时间检查，监控方法上次执行的时间间隔（文档摘要）。Maximum 预设包含 | 反调试（弱） | 基于计时，可以绕过。官方页面只读到导航文字 |
| AntiDecompiler | 修改 `<Module>` 中嵌套类型的可访问性属性，利用 Mono 对 ECMA 规则的宽松（文档摘要）。Maximum 预设包含 | 对抗特定反编译器 | 文档称可能使 dnSpy 在分析使用加密字符串的类时崩溃。依赖 Mono 的行为，在 .NET 8 CoreCLR 上是否仍有效未核实 |
| CallToCalli、DotNetHook | 预设摘要称它们是运行时钩子类功能（Maximum 预设） | 代码混淆 / 反篡改（推测） | 预设摘要不完整，作用未核实。文档称 DotNetHook 基于已有保护，且在 IL2CPP 上被跳过 |
| BitDotNet、BitDecompiler、BitMono | 打包器（packer），在配置中最后运行（文档）。BitDotNet 文档称只兼容 Mono | 加壳 | BitDotNet 仅 Mono。Maximum 预设包含它，所以对 .NET 8 直接用 Maximum 不合适（需要核实） |

**没有的功能**：控制流混淆、反 dump、完整性校验（反篡改）、虚拟化。

- 控制流混淆：issue #58 "Control Flow Obfuscation" 2022 年提出，至今仍是开放状态。
- 另外，BitMono 支持自定义保护（插件目录，README）。

**预设：** Custom（默认，使用 protections.json）、Minimal、Balanced、Maximum。两份预设摘要的成员列表互相矛盾（例如 Balanced 是否包含 BillionNops 与 StringsEncryption），以官方预设页为准。

---

## 3. 是否支持 .NET 8

- **README 的框架表格列出 .NET 8.0**，与 .NET 10、9、7、6、.NET Framework 462、netstandard 2.0/2.1 并列。
- BitMono.Core 0.43.0 的 NuGet 页面也列出 .NET 8.0。
- 示例与 CI 偏向新版本：README 示例使用 `net9.0`；发布说明 0.44.0 写明 "tests now run in a dedicated net10-only job"。
- **没有逐个保护的 .NET 8 兼容性矩阵。** README 与 BitMono.API 页面说明：有些保护只适用于 .NET Framework，有些只适用于 .NET（Core），有些只适用于 Mono；不兼容时 BitMono 会给出提示。
- 版本选择：BitMono 的构建应与目标框架匹配（BitMono.API 页面建议），版本不匹配可能导致兼容性问题。

**.NET 8 相关的 issue：**
- #212（已关闭，2026-06-13）：".net 8.0 Wpf program not working after obfuscation"。关闭原因未读到。
- #328（开放，2026-11-16，0 条评论）：VB.NET WinForms 程序，net8.0-windows，自包含发布，使用 FullRenamer，启动报错。
- #329（开放，2026-11-16，0 条评论）：VB.NET .NET 8 自包含发布的 exe 无法运行，同样使用 FullRenamer。

---

## 4. 命令行接口

- **全局工具**：`bitmono.console -f <dll> --preset Maximum`（README）。也有 `BitMono.CLI` 交互式入口（README）。
- **命令行参数**（README 中 GitHub Action 的输入项，与 CLI 一一对应）：`file`、`output`、`libraries`、`protections`、`preset`、`no-watermark`、`no-logo`、`strong-name-key`、配置文件（protections.json、criticals.json、obfuscation.json）、`version`、`extra-args`。
- **MSBuild 集成**：NuGet 包 `BitMono.Integration`，项目文件中设置 `<BitMonoEnabled>` 与 `<BitMonoFailOnError>`（issue #328、#329 中的项目文件片段）。
- **GitHub Action**：`sunnamed434/BitMono@<版本>`（README）。

**对我们的流水线：** 它有命令行，可以仿照 2B 调用外部工具的方式（路径参数、退出码、报告）包装。输出路径和退出码的行为需要实测。

---

## 5. 维护状态与许可证

- **许可证**：MIT（仓库元数据）。
- **仓库**：bitmono-project/BitMono，579 星，未归档。`pushedAt` 为 2026-11-09。
- **发布节奏**：v0.45.0（2026-09-13，最新）、v0.44.1（2026-07-27）、v0.44.0（2026-07-10）、v0.43.1（2026-07-09）、v0.43.0（2026-06-27）、v0.42.1（2026-06-20）。大约每月一到两次。
- **0.45.0 的发布说明**：新增 LocalVariableEncoding；大部分内容是 dependabot 的依赖更新；修复了 Unity 包缺少 CLI DLL 的问题。
- **0.44.0 的发布说明**：Unity 6.3 LTS 支持；CI 改为 net10 专用任务。
- **项目重心是 Unity。** 发布内容以 Unity 为主，.NET 桌面是次要目标。
- **开放的路线图 issue**（2026-09-13 集中创建）：#311 "Show which protections actually do anything on IL2CPP"、#313 "Runtime guard that survives IL2CPP (anti-debug / integrity as real C#)"、#317 "Verify (and fix) MAUI support - the writeup we have is on an old build"。这些条目说明作者承认：IL2CPP 上保护的实际效果说明不清，反调试没有真正的运行时守卫，MAUI 支持需要重新验证。
- **历史 issue**：#41 与 #197 "Do not use members in protections that were used in the reflection" 已关闭；#141（2023，程序无法启动）已关闭。反射相关问题曾经出现并被修复。
- **对我们的意义**：项目活跃，但在桌面 .NET 8 上有两个未回复的启动失败报告，并且作者的路线图重心在 Unity。

---

## 6. Avalonia 兼容性

**已找到的：**
- 没有找到 BitMono 与 Avalonia 兼容性的报告。
- 搜索 issue 关键词 "avalonia"，只命中 #254，它是 BitMono 自己的 GUI 讨论（"not sure Avalonia is the best choice for this"）。与被保护的 Avalonia 程序无关。
- 代码搜索 "Avalonia" 在仓库中没有结果。这个搜索工具对部分查询不可靠，不能据此断言仓库中不存在相关内容。

**相关风险（以下是推断，需要实测）：**
1. **反射。** 历史上 BitMono 修复过"保护了反射使用的成员"的问题（#41、#197）。Avalonia 大量依赖反射：属性注册、XAML 加载、绑定。
2. **改名与启动。** 当前两个启动失败报告都与 FullRenamer 有关，且不是 Avalonia 程序。但如果 Avalonia 应用的类型被改名，通过类型名加载的 XAML 路径会受影响。这与 Obfuscar 的 SkipNamespace 规则面临的问题相同。
3. **编译绑定。** Avalonia 的编译绑定在构建时解析成员名。一份非官方摘要称 Avalonia 11.x 在某些情况下会回退到反射（未核实；见 Avalonia 文档）。
4. **AntiDecompiler 与加密字符串。** 文档称会使 dnSpy 崩溃。这不影响运行，但会影响人工检查。我们的 1A、2A 依赖 dnlib，不依赖 dnSpy。

**结论：** 没有证据表明兼容，也没有证据表明不兼容。需要实测。

---

## 7. 与 Obfuscar 叠加

**已找到的：**
- BitMono 仓库的 issue 中搜索 "obfuscar"，结果为 0 条。
- 文档有 "BitMono Combo" 最佳实践页，但我们没能读到内容。
- 文档有 "Obfuscation Engine Execution Order" 页，说明 BitMono 内部的保护执行顺序，模仿 ConfuserEx。

**推断的冲突点（需要实测）：**
1. **双重改名。** Obfuscar 与 BitMono 的 FullRenamer 都会改名。映射关系必须一致，否则 Avalonia 的 XAML 加载会失败。
2. **双重字符串保护。** Obfuscar 的字符串隐藏与 BitMono 的 StringsEncryption 叠加，可能增加运行时开销。我们的 2A 基准 B 组检查过"重命名的字面量被隐藏"，叠加后这套检查需要重做。
3. **排除规则格式不同。** Obfuscar 用 `SkipNamespace` 按命名空间排除。BitMono 用 criticals.json，其中有 CriticalMethods、CriticalInterfaces、CriticalBaseTypes，条目是 Namespace/Name 对（文档摘要）。需要把 Avalonia 的排除规则翻译过去，并核实 CriticalBaseTypes 能否按命名空间整体排除。
4. **顺序。** BitMono 的打包器在配置中最后运行。BitMono 的 BitMethodDotnet 会插入无效 IL。需要确认它在 Obfuscar 的输出上仍然有效。
5. **框架版本匹配。** BitMono 的构建要与目标框架匹配（BitMono.API 页面）。

**结论：** 叠加在理论上可行，需要实测。最大的不确定性是排除规则的翻译，以及字符串保护的叠加。

---

## 8. 差距评估

**需求**（你在研究任务中给出的目标方原始需求）：代码混淆、字符串加密、虚拟化。

**当前方案（.NET 8 路线）**：1A → 2A → Obfuscar 3.0.0-beta.22。保护项：改名（SkipNamespace 排除 Avalonia），字符串隐藏（Obfuscar 默认 HideStrings）。CLAUDE.md 的 Linux 部署计划记录：Obfuscar 的"protection set is much thinner (mainly renaming and string hiding), so .NET 8 targets get less protection"。

（.NET Framework 路线使用 ConfuserEx 1.6.0 的完整保护，但目标程序是 .NET 8，这条路线不适用。）

| 需求 | 当前（Obfuscar） | 加上 BitMono | 剩余差距 | 评估 |
|---|---|---|---|---|
| 代码混淆：改名 | 有 | 有（重复） | 小 | BitMono 在这一项没有增量价值 |
| 代码混淆：控制流 | 无 | 无 | **大** | 两者都没有。ConfuserEx 有，但不支持 .NET 8 |
| 代码混淆：其他（局部变量、返回类型、无效 IL、膨胀） | 无 | 有，效果未量化 | 中 | 有一些增量，需要实测效果与稳定性 |
| 字符串加密 | 字符串隐藏（弱） | StringsEncryption（AES，密钥在程序集内） | 中 | 实质改进，但仍可被还原，且有性能代价 |
| 反调试 | 无 | AntiDebugBreakpoints（计时，弱） | **大** | 弱，可绕过 |
| 反 dump | 无 | 无 | **大** | BitMono 没有 |
| 反篡改 / 完整性 | 无 | 无 | **大** | BitMono 没有完整性校验 |
| 虚拟化 | 无 | 无 | **全部** | BitMono 没有。需要商业 VM 工具，见 docs/research/dotnet_virtualization_protection.md |

**总体评估**：BitMono 能补上一部分字符串加密和代码混淆的强度，但补不上虚拟化、控制流、反 dump 和反篡改。以"强度缺口"衡量，剩余差距仍然很大。最大的缺口是虚拟化和控制流，BitMono 对这两项都没有帮助。

---

## 9. 推荐与下一步

1. **不把 BitMono 当作整体的强度补丁。** 它能补的是字符串加密和部分混淆，这些都容易被还原，并且有已知的启动风险。
2. **如果要做实验**（需要下载 BitMono，需要你同意）：在一个 .NET 8 Avalonia 测试程序上，Obfuscar 之后再运行 BitMono（只开 StringsEncryption），测三件事：能否启动、Avalonia 界面是否正常、启动与渲染时间的变化。这个结果决定 BitMono 是否值得进入流水线。
3. **如果目标方需求包括虚拟化和控制流**，需要和目标方确认：是否接受"商业工具加许可证"的方案，或者降低要求。这个决定不是技术问题。
4. **实验之前**，先读完 "BitMono Combo" 页、criticals.json 的完整格式（当前只读到摘要）、AntiDebugBreakpoints 的完整页面。

---

## 10. 来源

**GitHub**（通过 `gh` 读取，没有下载）：
- bitmono-project/BitMono 的仓库元数据、发布说明（0.44.0、0.45.0）、最近提交列表。
- issue #41、#57、#58、#141、#197、#212、#254、#311、#313、#315、#317、#328、#329 的正文与评论。
- README（main 分支）：功能列表、框架表格、命令行与 GitHub Action 用法。

**网络搜索**（摘要，未逐页核实）：
- [BitMono 文档：保护列表概览](https://bitmono.readthedocs.io/en/latest/_sources/protection-list/overview.rst.txt)
- [BitMono 文档：预设](https://bitmono.readthedocs.io/en/latest/configuration/presets.html)
- [BitMono 文档：第三方问题与 criticals.json](https://bitmono.readthedocs.io/en/dev/configuration/third-party-issues.html)
- [BitMono 文档：执行顺序](https://bitmono.readthedocs.io/en/dev/developers/obfuscation-execution-order.html)
- [BitMono 文档：AntiDecompiler](https://bitmono.readthedocs.io/en/stable/protections/antidecompiler.html)
- [BitMono 文档：BillionNops](https://bitmono.readthedocs.io/en/stable/protections/billionnops.html)
- [BitMono 文档：BitDotNet](https://bitmono.readthedocs.io/en/stable/protections/bitdotnet.html)
- [BitMono 文档：BitMethodDotnet](https://bitmono.readthedocs.io/en/stable/_sources/protections/bitmethoddotnet.rst.txt)
- [BitMono 文档：AntiDebugBreakpoints](https://bitmono.readthedocs.io/en/dev/protections/antidebugbreakpoints.html)（页面只读到导航文字）
- [BitMono 文档：使用方法](https://bitmono.readthedocs.io/en/stable/usage/how-to-use.html)
- [BitMono.Core 0.43.0（NuGet）](https://www.nuget.org/packages/BitMono.Core/0.43.0)
- [Avalonia 编译绑定文档](https://docs.avaloniaui.net/docs/data-binding/compiled-bindings)
- [Obfuscar 仓库](https://github.com/obfuscar/obfuscar)

---

## 11. 未做的事

- 没有下载、安装或运行 BitMono。
- 没有读到 "BitMono Combo" 页、criticals.json 的完整格式、AntiDebugBreakpoints 的完整页面。
- 没有对 Avalonia 或 Obfuscar 做任何实测。
- 各保护项的强度与性能影响只来自文档摘要，没有量化数据。
- 本报告没有提交到仓库。
