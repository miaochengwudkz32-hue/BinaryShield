# .NET 虚拟化保护：开源工具与商业候选调研

> 状态：调研报告（2026-11-20）。只做了 GitHub 与网络检索。没有下载、克隆、安装或运行任何工具，没有写代码。
>
> 方法：
> - GitHub：`gh search repos` 搜索；`gh repo view` 读取 `pushedAt`、许可证、归档状态；`gh api .../readme` 读取 README 文本。
> - 商业产品：网络搜索摘要。功能与版本信息没有逐页核实。
>
> 注意：GitHub 搜索结果里的 `updatedAt` 会被 issue、fork 等活动刷新，不代表代码最后推送的时间。本报告使用的是 `pushedAt`。

---

## 1. 结论

- **没有合适的现成开源工具可以包装。** 开源的 .NET 虚拟化保护工具（KoiVM 系列）都是 ConfuserEx 的插件，最后推送在 2018–2019 年，只面向 .NET Framework 时代的程序，没有证据表明它对 .NET 8 有效。AstroNet 声称有虚拟化，但最后推送在 2021 年，README 写明 "Not stable for now"。
- **维护中的开源项目（BitMono、ProwlynxNET）支持 .NET 8，但都没有虚拟化保护。**
- **有虚拟化功能的商业工具**（.NET Reactor、VMProtect、Eazfuscator.NET、Babel、Agile.NET、ArmDot）大多有命令行或可脚本化的构建集成，但都需要付费许可证。在公开资料中，它们对 .NET 8 与 Avalonia 的兼容性都没有得到确认。
- **Themida 不适用。** 它对 .NET 只支持 EXE，不支持 DLL，并且 VM 宏不能用于 .NET 代码。

**推荐（一个优先项）：暂不集成任何虚拟化工具。**

如果目标方确实需要虚拟化，下一步是在你确认预算和许可证条款之后，评估一个商业工具的试用版。优先顺序：.NET Reactor。理由：它有明确的命令行参数文档，2025 年仍在发布，并且修过裁剪过的 .NET 9 应用上的虚拟化问题。

需要注意：.NET Reactor 的未授权副本从命令行运行时不会保护任何文件，退出码为 101。因此，命令行集成的实测需要正式许可证，或者先用图形界面生成命令行参数，再手动验证。

**理由：** 虚拟化会明显降低运行速度（各商业工具的文档都有此警告），对 Avalonia 的界面线程尤其有影响。必须先用目标方程序测性能，而目标方程序还没有收到。在拿到这个数据之前，购买许可证或做集成都为时过早。

---

## 2. 开源候选（GitHub）

| 项目 | 许可证 | 最后推送 (pushedAt) | ★ | 虚拟化 | 形态 | .NET 8 | 结论 |
|---|---|---|---|---|---|---|---|
| yck1509/KoiVM | README 写 CC0；仓库没有许可证字段 | 2019-07-19 | 119 | 是（ConfuserEx 插件） | 已归档，README 写 "No support will be provided" | 未支持（依赖 ConfuserEx 1.x） | 不采用 |
| TheProxyRE/KoiVM | GPL-3.0 | 2018-08-29 | 32 | 是（插件） | 同上 | 否 | 不采用 |
| 0x25bit/KoiVM-modded（DarksVM） | GPL-3.0 | 2019-09-14 | 40 | 是（修改版插件） | 只支持 Windows | 否 | 不采用 |
| justinhachemeister/KoiVM-Virtualization | Other | 2018-08-29 | 4 | 是（插件） | 同上 | 否 | 不采用 |
| lckt0/AstroNet | GPL-3.0 | 2021-10-24 | 26 | 声称有（"Virtualization"，解密部分用改版 KoiVM） | 没有 CLI 说明；README 写 "Not stable for now" | 未说明 | 不采用 |
| Washi1337/OldRod | GPL-3.0 | 2023-09-19 | 389 | 否（是 KoiVM 的反虚拟化工具） | 命令行 | — | 不用于集成；可作为"KoiVM 保护可被还原"的证据 |
| bitmono-project/BitMono | MIT | 2026-11-09 | 579 | 否（保护列表中没有虚拟化） | 命令行与全局工具（`bitmono.console`） | 示例为 net9.0；支持矩阵未逐行核实 | 维护活跃，有参考价值，但不提供虚拟化 |
| prowlynx/ProwlynxNET | MIT | 2024-11-30 | 24 | 否 | 源码引擎，不提供可执行文件 | 自称 .NET 8 obfuscation engine | 不采用（早期，没有虚拟化） |
| DestroyerDarkNess/Hydra | MIT | 2025-09-06 | 53 | 否（Renamer 等） | 需要从源码构建 | 表格中标注支持 .NET Core | 不采用 |
| 其他：Noisette（2018）、Aura（2023）、Z00bfuscator（2024） | GPL-3 / BSD-3 / MIT | 2018–2024 | 20–60 | README 中没有提到虚拟化 | — | — | 不采用 |

**构建块（不是保护工具）：** OldRod 的 README 把 AsmResolver 列为依赖，并标注 MIT 许可证。如果要自研虚拟机，它是可选的底层库。但自研的工程量大，需要独立的安全评审，不建议作为近期方案。

### 2.1 KoiVM 的具体限制

来源：TheProxyRE/KoiVM 与 justinhachemeister/KoiVM-Virtualization 的 README（两者内容相同）。

- 它是 ConfuserEx 的插件。使用时需要在 `.crproj` 中加入 `<plugin>` 元素，并启用保护项。
- README 列出的限制：
  - 内存泄漏：长时间运行会最终崩溃。
  - 不支持 `calli`、`jmp` 等 opcode。
  - 控制流混淆（cflow）与虚拟化叠加时可能出问题。
  - 只支持 Windows。
  - "Other runtimes rather than .Net Framework and CoreCLR are not supported"。这句话描述的是旧版本的 .NET Core 支持，不能推出它对 .NET 8 有效。
- 在 KoiVM 的四个仓库中搜索 issue 关键词 "avalonia"，结果均为 0 条。这只说明没有人报告，不代表兼容。
- 如果将来要用，集成方式是复用 1C 的 Confuser.CLI 路线：1B 需要增加 `plugin` 元素和保护项。它只适用于 .NET Framework 程序，因为 ConfuserEx 1.6.0 不处理 .NET 8（见 the progress log 2026-11-02）。

### 2.2 OldRod 的意义

OldRod 能自动反虚拟化 KoiVM 保护的程序（GPL-3，最后推送 2023-09）。这说明 KoiVM 的保护已经有公开的破解工具。DarksVM 的 README 称 OldRod 已经不能反虚拟化它，但这是 2019 年的修改版。没有资料能确认它现在的强度。

---

## 3. 商业候选（不在 GitHub）

来源：网络搜索摘要（来源链接见第 7 节）。功能与版本信息没有逐页核实。商业工具需要付费许可证，本报告不替你购买或承诺。

| 产品 | 虚拟化 | 命令行 / 构建集成 | .NET 8 | 近期公开信息 | 备注 |
|---|---|---|---|---|---|
| **.NET Reactor**（Eziriz） | 是，"code virtualization"，内置虚拟机 | 有命令行参数文档；Linux/macOS 命令行版自 6.9.0.0 起提供；图形界面有 "Generate Command-line"。未授权时命令行返回退出码 101，不保护文件 | 没有明确声明。7.3.0.0（2025-05）修复了裁剪的 .NET 9 应用上的虚拟化问题 | 最新 7.5.0.0（2025-11-12） | 首选评估对象。摘要中没有确认具体的虚拟化开关名称 |
| **VMProtect**（VMProtect Software） | 是。.NET 虚拟化在 2024–2025 年持续改进（MKREFANY、REFANYVAL 等） | 摘要中未确认 | 3.9.4 版写 "improved .NET 9.0 support"；.NET 8 没有明确说明 | 摘要中最新为 3.10.3（2025-12-11） | 以原生保护为主。.NET 支持范围需看官方文档 |
| **Eazfuscator.NET**（Gapotchenko） | 是。按方法的 Obfuscation 特性开启，也可整个程序集开启。作者明确警告会显著降速 | 通过 NuGet 分发（`Gapotchenko.Eazfuscator.NET`）；命令行未确认 | 没有 .NET 8 的明确说明；摘要中有 .NET 7 和预览版 .NET 9 支持 | 摘要中最新为 2025 年的 beta 版 | 按方法开启便于只虚拟化少数方法 |
| **Babel Obfuscator**（Babel，经销商为 Linksoft） | 是，加密并虚拟化方法的字节码 | 未确认 | 更新日志写 10.5.0.0（2024-01）改进了 .NET 8 兼容性 | 摘要中为 10.6.0.0 | 经销商页面列出的支持包括 .NET 7 之前的版本；请以厂商文档为准 |
| **Agile.NET**（SecureTeam） | 是，"code virtualization" 在价格页中列为功能 | 有命令行参考：`AgileDotNet.Console`，`/Project` 读取项目文件，`/Secure` 保护 IL，可用于构建流水线 | 未确认。能查到的框架兼容说明停在 2016 年（.NET 4.6） | 摘要中没有近期版本信息 | 公开资料最陈旧，需要联系厂商确认 |
| **ArmDot**（Softanics） | 是（"virtualizes code to encrypt original instructions"） | 未确认 | 有 .NET 8 相关文章 | — | 有 Avalonia 混淆教程，内容未核实 |
| **Themida**（Oreans） | 对 .NET 没有 VM 宏。官方 FAQ：EXE 可以保护，DLL 不能保护 | — | — | 3.2.6.0（2026-08-11） | 不适合 |

---

## 4. 与我们流水线的关系

- **集成模式。** 我们对 ConfuserEx2 的做法（外部工具、SHA256 校验、报告）适用于任何有命令行的工具。商业工具可以用同样的方式包装，但需要：许可证由用户自备；二进制不进入公开仓库；命令行语法要在正式许可证下实测。
- **.NET 8 路线。** 目前是 1A → 2A → Obfuscar 3（beta，没有虚拟化）。如果以后要加虚拟化，应该作为新的一段（类似 2A 的适配器），而不是放进 1C，因为 ConfuserEx 1.6.0 不处理 .NET 8。
- **.NET Framework 路线。** KoiVM 可以作为 1C 的插件接入（需要 1B 增加 `plugin` 与保护项），但只适用于 .NET Framework，并且已经停更。

---

## 5. Avalonia 兼容性

### 5.1 已知（来源见第 7 节）

- Avalonia 的 XAML 绑定分两种：反射绑定（运行时按字符串查找属性）与编译绑定（构建时解析）。官方文档说反射较慢；编译绑定在 Avalonia 12 中是默认选项。
- 一份非官方的 TRIMMING.md 摘要提到，Avalonia 11.x 的编译绑定在某些情况下会回退到反射，并发出 IL2026 警告。这一点未核实。
- 我们的测试程序使用 Avalonia 11.0.10。目标方程序使用的版本未知。

### 5.2 未找到的

- 没有找到任何 KoiVM、AstroNet 或商业工具的 Avalonia 兼容性报告。
- 没有找到 Avalonia 官方对混淆器的说明。只找到 ByteHide 的营销页，称 Avalonia 推荐其产品，这一点没有核实。

### 5.3 推断（需要实测，不来自任何来源）

1. **性能。** 虚拟化后的方法在解释器中执行。如果 Avalonia 应用的渲染、测量、布局或绑定回调被虚拟化，界面会明显变慢。这是最可能的问题，各商业工具的文档也都提醒了。建议只虚拟化业务逻辑方法，不虚拟化 UI 路径。
2. **排除规则。** 我们对 ConfuserEx 和 Obfuscar 的 Avalonia 排除规则是命名空间级的。VM 工具是否能以同样方式排除，未核实。KoiVM 通过 attribute 或模块级设置；商业工具的规则语法需要读文档。
3. **反射与改名。** 反射绑定按字符串查找成员。如果 VM 工具改名了这些成员，绑定会失败。Obfuscar 通过 `SkipNamespace` 避免了这一点，VM 工具也需要同样的排除。
4. **opcode 支持。** KoiVM 不支持 `calli` 和 `jmp`。Avalonia 应用的代码中是否使用这些指令，需要检查 IL。

---

## 6. 许可证与合规

- **GPL-3.0 项目**（KoiVM 分支、AstroNet、OldRod）：如果把它们的二进制放进我们发布的产物，GPL-3.0 的义务会适用。在用户本机调用一个已经安装的外部程序，与把它打包分发，在法律上是不同的。这里不给出法律结论，需要你或法务判断。
- **yck1509/KoiVM**：README 写 CC0，但仓库没有许可证字段。需要查看 LICENSE 文件核实。
- **商业工具**：许可证条款通常限制再分发和转售。公开仓库只能放调用方式与配置，二进制由用户自备。条款需要逐条阅读，本报告没有核实。

---

## 7. 来源

**GitHub**（元数据与 README，通过 `gh` 读取，仓库地址为 `https://github.com/<所有者>/<名称>`）：
- yck1509/KoiVM、TheProxyRE/KoiVM、0x25bit/KoiVM-modded、justinhachemeister/KoiVM-Virtualization、lckt0/AstroNet、Washi1337/OldRod、bitmono-project/BitMono、prowlynx/ProwlynxNET、DestroyerDarkNess/Hydra

**网络搜索**（摘要）：
- Agile.NET 命令行参考：https://secureteam.net/docs/command-line-reference
- Agile.NET 价格页：https://secureteam.net/acode-pricing
- Agile.NET 2016 版本说明：https://www.componentsource.com/news/feature-releases/2016/06/03/agile-net-code-protection
- VMProtect 用户手册：https://vmpsoft.com/vmprotect/user-manual
- VMProtect 新闻页：https://vmpsoft.com/news/page/2/
- Themida .NET FAQ：https://oreans.com/help/tm/hm_faq_can-i-protect-my-_net-applicat.htm
- Themida 更新日志：https://oreans.com/ThemidaWhatsNew.php
- .NET Reactor 命令行参数：https://eziriz.com/help/command_line_parameters/index.html
- .NET Reactor 版本历史：https://eziriz.com/reactor_history.htm
- Eazfuscator.NET 虚拟化文档（第三方镜像）：https://documentation.help/Eazfuscator.NET/ch06s02.html
- Eazfuscator.NET 2024.1 更新摘要：https://www.softpedia.com/progChangelog/Eazfuscator-NET-Changelog-206424.html
- Babel Obfuscator 10.6.0.0 更新摘要：https://www.softpedia.com/progChangelog/Babel-Obfuscator-Changelog-138865.html
- Babel 经销商页面：https://www.linksoft.com.tw/product/babel_obfuscator
- Softanics ArmDot .NET 8 文章：https://www.softanics.com/blog/armdot/obfuscator-for-net-8
- Softanics Avalonia 混淆教程：https://www.softanics.com/blog/armdot/how-to-obfuscate-avalonia-applications
- Avalonia 编译绑定文档：https://docs.avaloniaui.net/docs/data-binding/compiled-bindings
- Avalonia XAML 编译文档：https://docs.avaloniaui.net/docs/xaml/compilation
- ByteHide 营销页（未核实）：https://www.bytehide.com/products/shield-obfuscator/dotnet/avalonia

---

## 8. 未做的事

- 没有下载、运行或反编译任何工具。
- 商业工具的命令行开关、.NET 8 支持、Avalonia 兼容性都没有实测。
- GitHub 搜索工具对多词查询经常返回空结果。本次主要用单词查询，可能遗漏了一些项目。
- 本报告没有提交到仓库。
