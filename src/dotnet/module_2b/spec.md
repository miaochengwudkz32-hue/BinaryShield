# Module 2B — 统一 CLI（bs.exe）· 规格文档

> 状态：**已实现**（2026-12-24 最新：单个 DLL 与无法读取的 runtimeconfig 的拒绝、无法启动映射为 75、其它 DLL 的 WARN、哨兵值改为 long，见 17.1 与 17.2；2026-11-20 首次全部通过；2026-12-21 运行）。`tests/benchmarks/test_module_2b.ps1`：R 19/19、E 13/13、F 10/10（F2、F3 用真实 ConfuserEx2 1.6.0 运行）。`tests/benchmarks/test_module_2b_dir.ps1`：全部 PASS，DV 的 UI 运行 NOT RUN（见 16.12）。`deploy.ps1` 组装扁平的 `dist\`（第 15 节）。2026-12-23 重跑（无 UI）：单文件 R 19、E 13、F 10、T 7 PASS；目录 DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 13 PASS，UI 运行 NOT RUN（退出码 4，预期）；自包含 S 5/5 PASS。`--vm`（第 18 节）见下。
> 已确认的决定（来自用户）：
> - 入口 `bs.exe`，子命令 `analyze` 与 `protect`（决定 1）。
> - 不支持的框架直接以 65 拒绝（决定 2）。
> - `--bin-dir` 默认为 exe 所在目录，启动时检查依赖，缺失以 66 退出（决定 3）。
> - 增加退出码 75，表示外部工具（ConfuserEx2 或 Obfuscar）失败。
>
> N1–N5 已于 2026-11-20 按推荐确认（第 9 节）。确认时另加了两处修正（第 13 节）：运行所需的 runtimeconfig/deps 文件要复制；`bs-report.json` 的字段与写入条件。
> 注意：正文中标注 2026-12-21 的“决定 2、3”指当天用户的第 2、3 项决定（见 16.13）；本节第 5–7 行的“决定 1–3”是 2026-11-20 的决定。

---

## 1. 目标

把现有流水线收成一个入口：`bs protect <输入>` 完成 分析 → 按框架路由 → 保护 → 复核 → 输出。

- **.NET Framework 4.x**：交给 `module_1c`（1A + 1B + ConfuserEx2 + 复核）。1C 的逻辑不改、不重写。
- **.NET 8**：2B 自己编排 1A → 2A → Obfuscar → 复核。这一段目前要人工运行 Obfuscar，是 2B 要补上的缺口。

2B 只调用 1A、1C、2A 和外部工具，不改输入文件，不实现任何保护算法。

## 2. 输入

| 项 | 来源 | 说明 |
|---|---|---|
| 输入程序 | 命令行 | `.exe` 或 `.dll`，必须存在 |
| 工具目录 | `--bin-dir`（默认 exe 所在目录） | 必须含 `module_1a.exe`、`module_1b.exe`、`module_1c.exe`、`module_2a.exe`、`dnlib.dll` |
| ConfuserEx2 | `--confuser`（.NET Framework 路由需要） | `Confuser.CLI.exe` 路径；SHA256 校验由 1C 负责 |
| Obfuscar | `--obfuscar`（.NET 8 路由需要） | `GlobalTools.dll` 路径；通过 `dotnet <dll> <obf.xml>` 调用 |

## 3. 输出

`--out` 指定的目录（不存在或为空）：

```
out\
├── protected\            ← 唯一交付位置（两条路由相同）
│   ├── <程序>.dll/.exe   保护后的主程序
│   └── 依赖、原生库子目录、.config（规则同 1C 的 CopyDependencies）
├── bs-report.json        ← 2B 汇总（字段见下）
└── work\                 ← 中间产物。运行成功（退出码 0）后删除；失败、复核 FAIL（3）或给 --keep-work 时保留（决定 2，见 16.13）
    ├── in\               原输入的工作副本（仅 .NET 8 路由）
    ├── manifest.json     1A 清单（仅 .NET 8 路由）
    ├── obf.xml           2A 配置（仅 .NET 8 路由）
    ├── obfuscar.log      Obfuscar 输出（仅 .NET 8 路由）
    ├── protected\        Obfuscar 原始输出（仅 .NET 8 路由，复制到 out\protected 后保留）
    └── manifest-protected.json   保护后再次分析的清单（仅 .NET 8 路由）
```

- .NET Framework 路由下，1C 会在 `out\` 直接写 `report.json` 和 `work\`。2B 的汇总名为 `bs-report.json`，两者不冲突。
- 2A 的 `OutPath` 由 `obf.xml` 所在目录决定，即 `out\work\protected`。Obfuscar 成功后，2B 把它复制到 `out\protected`。
- **`bs-report.json` 字段**（新增，基准需要）：
  - `route`：`"net8"` 或 `"netfx"`（拒绝的情况不写报告，见下）。
  - `steps`：各子步骤的退出码，键为 `module_1a`、`module_2a`、`obfuscar`（仅 .NET 8）或 `module_1c`（仅 .NET Framework）。
  - `checks`：数组，每项为 `{ "id", "status", "detail" }`（FX 路由沿用 1C 的条目，还带 `name`），`status` 为 `PASS`、`WARN` 或 `FAIL`。
  - `exitCode`：最终退出码，与进程退出码相同。
- **何时写 `bs-report.json`**：只在 `out` 已经由本次运行创建时才写。例如 1C 因 ConfuserEx2 版本不符而在创建 `out` 之前返回 2，此时 `out` 不存在，2B 不写报告，只返回 2。

## 4. 命令行

```
bs analyze <输入.dll|exe> [输出.json]
bs protect <输入.dll|exe> --out <输出目录> [--confuser <Confuser.CLI.exe>] [--obfuscar <GlobalTools.dll>] [--bin-dir <目录>] [--keep-work]
```

**`analyze`**：原样转发给 `module_1a.exe`，退出码照传（0、64、66）。

**`protect`**：
- `--out` 必填。目录不存在或为空。非空，或与输入目录相同或互相包含，以 64 拒绝（与 1C 的规则相同）。
- `--confuser`：仅 .NET Framework 路由需要。路由确定后缺少，以 64 拒绝。
- `--obfuscar`：仅 .NET 8 路由需要。路由确定后缺少，以 64 拒绝。
- `--bin-dir`：默认为 `bs.exe` 所在目录（决定 3）。

**无参数或参数错误**：打印用法，退出码 64。与 1A、1B、2A 一致。1C 仍是 1（见第 12 节）。

**`--keep-work`（N4 已由决定 2 取代，2026-12-21）**：可选，无值。运行成功（退出码 0）后保留 `out\work`；默认删除（决定 2，见 16.13）。失败、复核 FAIL 时无论如何保留。2B 自己删除 `out\work`，不把该选项传给 1C（1C 的 `--keep-work` 仍是空操作，修正属于另一项任务，见第 14 节）。

## 5. 路由规则

路由依据是 1A 清单中的两个字段。1A 只读输入，2B 直接在原输入上运行它（写到临时目录，不写 `--out`）。

| 条件 | 路由 | 失败处理 |
|---|---|---|
| `input.isManaged == false` | 拒绝 | 65 |
| `input.targetFramework` 以 `.NETFramework,Version=v4.` 开头 | .NET Framework → 1C | — |
| `input.targetFramework` 以 `.NETCoreApp,Version=v8.` 开头 | .NET 8 → 2B 编排 | — |
| 其他（.NET 6/7/9、`.NETStandard`、字段缺失） | 拒绝 | 65，并打印实际值 |

注意：1A 对非托管 PE 返回退出码 0，并写 `isManaged: false`。2B 必须自己检查该字段，不能只看退出码。

## 6. 处理步骤

### 公共步骤

1. 解析命令行。检查 `--out`（64）：非空，或与输入重叠。
2. 检查 `--bin-dir` 中的必需文件（66）。检查输入存在（66）。
3. 在 `%TEMP%\bs_<随机>` 运行 `module_1a.exe <输入> <temp>\route.json`。非 0 → 70。
4. 读取 `route.json`，按第 5 节路由。路由失败 → 65。
5. 检查路由需要的参数（缺少 → 64）和文件（`--confuser` 或 `--obfuscar` 指向的文件不存在 → 66）。

### .NET Framework 路由（沿用 1C）

6. 运行 `module_1c.exe protect <原输入> --out <out> --confuser <path>`。此时 `out` 必须不存在或为空，所以 2B 在这一步之前不得写 `out` 中的任何文件。
7. 读取 1C 生成的 `out\report.json`，映射退出码（见第 7 节）。
8. 写 `out\bs-report.json`。
9. 退出码为 0 时删除 `out\work`（2026-12-21 决定 2；`--keep-work` 时保留）。失败或复核 FAIL 时不删除，供排查。

### .NET 8 路由（2B 编排）

6. 创建 `out\work\in\`，把原输入及同目录的 `*.dll`、`*.deps.json`、`*.runtimeconfig.json` 复制进去。原文件不动（N1）。`*.runtimeconfig.json` 缺失时 `dotnet <程序>.dll` 无法启动，所以必须复制（这是编写基准时发现的遗漏）。
7. 在副本上运行 `module_1a.exe out\work\in\<name> out\work\manifest.json`。非 0 → 70。
8. 运行 `module_2a.exe out\work\manifest.json out\work\obf.xml`。退出码 64、65、66、73 照传；其他非 0 → 70。
9. 运行 `dotnet <GlobalTools.dll> out\work\obf.xml`，日志写到 `out\work\obfuscar.log`，超时 10 分钟（测试可用环境变量 `BS_TOOL_TIMEOUT_MS` 缩短，见 17.2）。非 0、超时、或无法启动 `dotnet` → 75。
10. 把 `out\work\protected\*` 复制到 `out\protected\`。再从原输入目录按 `CopyDependencies` 的规则复制依赖（子目录、原生库、`.config`、`*.deps.json`、`*.runtimeconfig.json`），跳过主程序名，与 1C 相同（N2）。不复制 `*.pdb`（决定 3）。
11. 在 `out\protected\<name>` 上运行 `module_1a.exe`，输出 `out\work\manifest-protected.json`，用于第 8 节的复核。超时 → 75，并删除 `out\protected`（复核超时时的处理决定，见 17.2）。
12. 执行第 8 节的复核，写 `out\bs-report.json`。
13. 退出码为 0 时删除 `out\work`（2026-12-21 决定 2；`--keep-work` 时保留）。失败或复核 FAIL 时不删除，供排查。

## 7. 退出码

| 码 | 含义 | 来源 |
|---|---|---|
| 0 | 成功，全部复核通过 | — |
| 2 | ConfuserEx2 版本不符（`Confuser.Core.dll` 的 SHA256 与 1.6.0 不符） | 1C 的 2，原样传出 |
| 3 | 复核有 FAIL | 1C 的 3，或 2B 的第 8 节检查 |
| 64 | 用法错误；`--out` 非空或与输入重叠；缺少路由所需的参数 | 2B；1C 的 64 原样传出 |
| 65 | 输入不是托管程序；目标框架不受支持；目录输入是自包含发布（顶层 `*.runtimeconfig.json` 含 `includedFrameworks`，2026-12-23 实现）；单个 DLL 位于自包含目录中（2026-12-24 实现）；顶层 `*.runtimeconfig.json` 无法读取或解析（2026-12-24 实现） | 2B；1C 的 65 原样传出；2A 的 65 原样传出 |
| 66 | 输入不存在；`--bin-dir` 缺少必需文件；`--confuser` 或 `--obfuscar` 文件不存在 | 2B；1C 的 66 原样传出 |
| 70 | 内部步骤失败（1A、2A 的非工具错误；清单无法读取） | 2B；1C 的 70 且其 `steps` 中 `module_1a`/`module_1b` 失败 |
| 73 | 无法写入输出 | 2B；1C 的 73 原样传出；2A 的 73 原样传出 |
| 75 | **外部工具失败**：ConfuserEx2 或 Obfuscar 无法运行、超时、或返回非 0；1A、2A 超时（2026-12-23 实现）；1C 超时（2026-12-23 实现）；复核的 1A 超时或无法启动，同时删除 `out\protected`（2026-12-23 实现）；所有子工具（路由与步骤的 1A、2A、1C、4A、Obfuscar，以及 `analyze`、`vm-candidates`）超时或**无法启动**都映射为 75（2026-12-24 实现）。复核的 1A 以非零退出码结束（包括 -1）不是启动失败，按复核 FAIL 处理，退出码 3 | 2B；1C 的 70 且 `steps.confuser.exit` 非 0 时映射为 75 |

退出码 2 与 75 的区别：2 是路径或版本问题（我们可以判断），75 是工具运行失败（需要查看日志）。超时与无法启动由 `RunTool` 的哨兵值判断（`ToolTimedOut`、`ToolStartFailed`；类型为 `long`，值在 `int` 范围之外），子进程自己的退出码（包括 -1、-2、0x80000000、0x80000001）是普通退出码；目录模式中 2A 的退出码 75 仍按 D2 映射为 70（见第 16 节）。

## 8. 复核

### .NET Framework 路由

沿用 1C 的复核 a–f，不改。2B 把 1C 的 `report.json` 摘要写入 `bs-report.json`。

### .NET 8 路由

| 编号 | 检查 | 失败时 |
|---|---|---|
| n1 | `out\protected\<name>` 存在，且再次分析的 `isManaged == true` | FAIL |
| n2 | `skip == true` 的类型（Avalonia、CompiledAvaloniaXaml 及其子命名空间）的 `fullName` 集合，与输入清单中的完全一致 | FAIL |
| n3 | 至少一个 `skip == false` 的类型名称被改变（输出中不存在于输入的 `fullName`）。**只作信息**，不判失败（N5） | WARN |
| n4 | 输入文件 SHA256 运行前后相同 | FAIL |
| n5 | 保护后的主程序 SHA256 与输入不同 | FAIL |
| n6 | 保护后的 `targetFramework` 与输入相同（`.NETCoreApp,Version=v8.`） | FAIL |

存在 FAIL 时退出码为 3。

## 9. 待确认的新决定（N1–N5）

- **N1**：.NET 8 路由是否在工作副本 `out\work\in\` 上运行 1A、2A 和 Obfuscar，原输入不动。
  - 推荐：是。路由阶段只在原输入上做只读分析；`out` 直到路由确定后才创建，因此 1C 的"输出目录必须为空"规则不受影响。
- **N2**：.NET 8 路由的依赖复制是否沿用 1C 的 `CopyDependencies` 规则。
  - 推荐：是。Obfuscar 是否会把未处理的 DLL 复制到 `OutPath`，未核实，在基准 B 组中核实。若它不复制，2B 的复制步骤是必需的。
- **N3**：2B 是否复制 1C 的 `RunStep`（子进程、超时、结束进程树）与 `CopyDependencies` 代码，不做共享库。
  - 推荐：是。2B 自包含，不改动 1C。代价是两份代码，需要在 1C 修正时同步。
- **N4**：（2026-11-20）不提供 `--keep-work`。2026-12-21 被决定 2 取代，见第 4 节与 16.13。
  - 原推荐（2026-11-20）：是。2026-12-21 起 2B 提供自己的 `--keep-work`（见 16.13），1C 的该选项仍是空操作。
- **N5**：n3 只作信息，不判失败。
  - 推荐：是。`KeepPublicApi=true` 时公开类型保持名字，若程序的非 Avalonia 类型都是公开的，n3 会误判。

## 10. 验收标准（候选，待确认后写入基准脚本）

1. `analyze` 的退出码与直接运行 `module_1a.exe` 相同（0、64、66）。
2. 用法错误（参数数量不对）→ 64。`--out` 非空 → 64。`--out` 与输入重叠 → 64。
3. 非托管输入 → 65，且不创建 `--out`。
4. `targetFramework` 为 `.NETCoreApp,Version=v6.0` 或 `v9.0`、`.NETStandard2.0` → 65，打印实际值，且不创建 `--out`。
5. `--bin-dir` 缺少 `module_2a.exe` → 66，且不创建 `--out`。
6. 输入不存在 → 66。
7. .NET 8 路由（Avalonia 测试样本）：退出码 0；`out\protected` 中的主程序运行输出与未保护版一致（沿用 2A 的 B 组方法）。
8. 复核 n2：Avalonia 类型名称不变。
9. 用一个不是有效程序集的 `stub.dll` 作为 `--obfuscar` → 75。
10. 退出码映射：1C 的 70 且 `steps.confuser` 失败 → 2B 的 75。**本机无法验证**（见第 12 节）。
11. `bs-report.json` 是合法 JSON，包含路由、子步骤退出码、复核结果和最终退出码。

## 11. 依赖

- 无新依赖。C#（`csc`，.NET Framework 4.7，C# 5 语法），`System.Web.Extensions`（解析 1A、2A、1C 的 JSON），`System.Diagnostics`（子进程）。
- 运行 .NET 8 路由需要 `dotnet` 命令。Obfuscar 3.0.0-beta.22 已登记 `dependencies.md`。
- GitHub 检索（STEP 3）尚未做，按全局规则在写代码前进行。

## 12. 已知风险与局限

- **FX 路由已用真实 ConfuserEx2 1.6.0 验证**（二进制在 `tools\ConfuserEx-1.6.0\`，2026-12-30 核实；`dist\ConfuserEx-1.6.0\` 也有一份；见下一条）。目标方的 .NET Framework 程序尚未测试。
- **.NET 8 路由只在 Avalonia 测试程序上验证。** 目标方的 .NET 8 程序尚未收到。
- **1C 的 `--keep-work` 是空操作**（已核实）。修正属于另一项任务。
- **1C 的参数错误退出码是 1**，与 1A、1B、2A 的 64 不一致。2B 用 64；1C 未改。
- **`--bin-dir` 应指向专用的扁平目录。** 1C 的 `ResolveTool` 先查找 `..\module_1a\`，再查找同目录。若 `bin-dir` 的上级目录恰好有另一份 `module_1a`，1C 会使用它。2B 启动时只检查 `bin-dir` 内的文件。
- **Obfuscar 3.0 仍是 beta**。2B 只调用它，不解释它的内部行为。
- **只支持 Windows**（方案 A）。2B 不做 Linux 打包：原生库替换、运行时准备属于 Linux 部署计划的后续步骤。
- **退出码 75 依赖 1C 的 `report.json` 结构。** 若 1C 的报告格式变化，映射会出错，需要同步。
- **1A 对没有 `TargetFrameworkAttribute` 的程序集，`targetFramework` 回退为运行时版本**（如 `v4.0.30319`）。2B 把它当作不受支持的框架，以 65 拒绝（基准 R17）。VS 构建的 .NET Framework 程序都带该属性，不受影响。`tests/test_files/sample.dll` 由 csc 编译、没有该属性，所以 FX 基准样本改为生成带 `.NETFramework,Version=v4.7` 属性的程序集。
- **F2、F3 已在本机用真实 ConfuserEx2 1.6.0 验证。** F3 的输入是一个 .NET Framework 程序集，它引用的 DLL 没有放进输入目录，ConfuserEx2 因此报 `Could not resolve assembly`；1C 返回 70，2B 映射为 75。映射规则：先看 1A、1B 是否成功（`NotRun()` 的退出码是 -1），再看 ConfuserEx2 步骤的退出码。
- **FX 路由的 `checks` 沿用 1C 报告的条目。** 字段为 `id`、`name`、`status`、`detail`，已在 F2 中核对。
- **超时与进程树结束（`KillTree`）：单文件路线的 1A、2A、Obfuscar 超时，以及单文件复核超时，有自动化测试（组 T，见 17.2）；目录路线的每个外部调用超时也有自动化测试（组 TD，见 17.2，2026-12-23）。** 没有自动测试的部分：默认 10 分钟（自动化基准只能用 `BS_TOOL_TIMEOUT_MS` 缩短；一次性运行的结果见 17.2）；工具无法启动（2026-12-24）：所有调用的无法启动都映射为 75，由 T11、TD7、V12、X1–X12、XV1–XV3 覆盖；1C 超时由 T10 覆盖。同目录其它 DLL 的 1A 检查（`WarnOtherManagedDlls`）超时或无法启动时写 WARN，不影响退出码（2026-12-24；由 W1 覆盖）。
- **`analyze` 不带输出文件时，JSON 直接打印到终端**：2026-12-21 起由基准 R18 覆盖（退出码 0，标准输出为可解析的 JSON，含 .NET Framework 目标）。

## 13. 确认时的修正（2026-11-20）

- N1–N5 按推荐确认。
- 运行所需文件：`*.deps.json` 与 `*.runtimeconfig.json` 也要复制，并放进 `out\protected`。只复制 `*.dll` 时，保护后的程序无法用 `dotnet` 启动。这是编写基准时发现的，原 spec 没有覆盖。
- `bs-report.json` 的字段与写入条件已在第 3 节写明。

## 14. 不在本模块范围

- 原生程序（3A/3B/3C）。`bs.exe` 对原生 PE 返回 65；原生 PE 由 `module_3a.exe` 单独处理。决定（2026-12-24，用户委托）：不把 3A 接入 `bs.exe`；v1.0 的“所有目标”指 .NET 程序。目标程序若有自己的原生 PE，再重新评估（CLAUDE.md 的 W3）。
- Linux 打包与运行。
- 目标程序的测试。
- Obfuscar 的 `SkipType`、`SkipMethod` 等细粒度规则。
- 图形界面。
- 修正 1C 的 `--keep-work` 与退出码 1。

## 15. 部署（`deploy.ps1`，2026-11-20）

- 在仓库根目录运行。编译 1A、1B、1C、2A、2B（输出写回 `src\dotnet\<模块>\`），再把 `bs.exe` 与子模块放进扁平的 `dist\`（`bs.exe` 默认在自己所在目录找子模块）。
- 复制 ConfuserEx2（`tools\ConfuserEx-1.6.0\`）到 `dist\ConfuserEx-1.6.0\`，复制前核对 `Confuser.CLI.exe`、`Confuser.Core.dll` 的 SHA256（与 1C 中的常量一致）。
- 给出 `-ObfuscarNupkg` 时，核对 nupkg 的 SHA256（与 dependencies.md 一致），解压 `tools/net8.0/any/` 到 `dist\obfuscar\`。
- 冒烟测试：`bs.exe` 无参数退出码 64，`analyze` 对 `module_2a.exe` 退出码 0。
- 写 `dist\deploy-manifest.txt`（每个文件的 SHA256）。
- 不联网，不下载。

## 16. 目录输入（D1–D3 已于 2026-12-21 按推荐确认；v1 已实现）

> 状态（2026-12-21）：**v1 已实现**（`src/dotnet/module_2b/Program.cs`），按 16.4 的步骤运行。目录基准 `tests/benchmarks/test_module_2b_dir.ps1` 的结果见 16.12：全部 PASS，但 DV 的 UI 测试 NOT RUN（按用户要求未运行）。**D4 已确认并在 1A 中实现**（见 16.9）。单文件路由的输出与之前相同，但不再包含 `Mapping.txt`（见 16.4 第 9 步）。

### 16.1 为什么要做

- 2026-12-20 的测试（一个第三方桌面程序的运行目录，顶层 224 个 DLL）：`bs protect` 只能处理单个 DLL，只保护了启动器 DLL（9 个类型），其余 223 个依赖原样复制，没有被保护（2A 第 14.1–14.2 节）。
- 目标程序是完整的 Avalonia 运行目录（CLAUDE.md 的 W4）。没有目录输入，`bs protect` 无法保护它的大部分 DLL。

### 16.2 输入

```
bs protect <输入目录> --out <输出目录> [--exclude <glob>]... [--obfuscar <GlobalTools.dll>] [--bin-dir <目录>]
```

- `<输入目录>` 必须已存在。只看顶层的 `*.dll`，不递归（与 2A 相同）。
- `--exclude` 与 2A 第 14.3 节相同：按文件名匹配，不区分大小写，在运行 1A 之前判断。
- 子目录、原生库、配置文件（`*.json`、`*.config` 等）和被排除的 DLL，原样复制到输出（规则同 1C 的 CopyDependencies）。
- 输入是单个文件时，行为与第 4–6 节相同。

### 16.3 路由

- 目录输入只走 .NET 8 路由：2B 编排 2A 目录模式 → Obfuscar。不调用 1C。
- 顶层 DLL 的分类沿用 2A 第 14.4 节第 3 步：
  - 非托管（有效的 PE，但没有 CLI 头）→ 原样复制，列入报告（`native/unmanaged`）。损坏或无法解析的文件不属于此类，见 16.9 D4。
  - `.NETCoreApp,Version=v8.x` → 纳入保护。
  - 其它托管框架 → 原样复制，列入报告，记 WARN（决定 D1）。
  - 匹配 `--exclude` → 原样复制，列入报告（`excluded by --exclude`）。
- 没有任何 DLL 被纳入 → 退出码 65，不创建 `--out`。
- 若目标程序是 .NET Framework，目录输入不适用，只能用单文件路由（1C）处理主程序 DLL。交付时需要写明这一限制。

### 16.4 处理步骤（目录，.NET 8 路由）

1. 解析命令行。`--out` 检查同第 6 节第 1 步。检查 `--bin-dir` 中的 `module_1a.exe`、`module_2a.exe`、`dnlib.dll`（缺失 → 66）。输入目录不存在 → 66。
2. **路由（只读）**：在 `%TEMP%\bs_<随机>` 运行 `module_2a.exe <输入目录> <临时>\obf.xml [--exclude …]`。2A 对每个顶层 DLL 运行 1A，并列出纳入与跳过的文件。
3. 根据第 2 步的退出码决定是否继续（见 16.6）。不继续时不创建 `--out`。
4. 检查 `--obfuscar`：缺少 → 64；文件不存在 → 66。
5. 创建 `out\work\in\`，复制整个输入目录（含子目录，包括 `*.pdb`：工作副本与输入保持一致，Obfuscar 对 pdb 的处理未单独验证）。原输入不动（N1）。磁盘占用约为输入目录的两倍。
6. 在副本上对每个纳入的 DLL 运行 1A，写入 `out\work\manifests-in\<name>.json`。这些清单用于复核 n2、n6。
7. 在副本上运行 `module_2a.exe out\work\in\ out\work\obf.xml [--exclude …]`，`InPath` 指向副本，`OutPath` 为 `out\work\protected`。它的纳入列表必须与第 2 步相同，否则退出码 70。
8. 运行 `dotnet <GlobalTools.dll> out\work\obf.xml`，日志写到 `out\work\obfuscar.log`。超时、非 0 或无法启动 `dotnet` → 75。超时暂沿用 10 分钟，完整目录的耗时在基准中测量后再定（见 16.10）。
9. 只把纳入的、被保护的 DLL 从 `out\work\protected\` 复制到 `out\protected\`。Obfuscar 写出的 `Mapping.txt`（新旧名称对照表）留在 `out\work\protected\`，不进入输出：它能还原原名，发布它等于公开映射。再把输入目录中其余文件按 CopyDependencies 规则复制过去（不含 `*.pdb`，决定 3），已存在的不覆盖。
10. 复核（16.5）：对 `out\protected` 中每个纳入的 DLL 运行 1A，写入 `out\work\manifests-out\<name>.json`。复核的 1A 超时 → 75，并删除 `out\protected`（复核超时时的处理决定，见 17.2）。
11. 写 `out\bs-report.json`（16.7），返回退出码。

### 16.5 复核（目录模式）

| 编号 | 检查 | 失败时 |
|---|---|---|
| n1 | 每个纳入的 DLL 在 `out\protected` 中存在，且为托管程序 | FAIL |
| n2 | 每个纳入的 DLL：`skip == true` 的类型名集合与它的输入清单一致（逐模块） | FAIL |
| n3 | 每个纳入的 DLL 至少有一个非 Avalonia 类型被改名。只作信息（同单文件的 N5） | WARN |
| n4 | 输入目录中每个文件的 SHA256 运行前后相同 | FAIL |
| n5 | 每个纳入的 DLL 的保护后 SHA256 与输入不同 | FAIL |
| n6 | 每个纳入的 DLL 的 `targetFramework` 与输入相同 | FAIL |
| n7（新） | 未纳入的文件（原生库、其它框架、被排除的 DLL、配置、子目录）在 `out\protected` 中与输入逐字节相同（不含 `*.pdb`，决定 3） | FAIL |
| n8（新） | `out\protected` 的文件清单 = 输入目录的文件清单（纳入的 DLL 由保护版替换），没有遗漏；`out\protected` 中不含 `*.pdb`（决定 3） | FAIL |
| n9 | 列出未保护的托管 DLL（第 16.3 节的"其它托管框架"） | WARN |

存在 FAIL 时退出码为 3。

### 16.6 退出码（目录模式）

| 码 | 含义 |
|---|---|
| 0 | 全部复核通过（可以有 WARN） |
| 3 | 复核有 FAIL |
| 64 | 用法错误；`--out` 非空或与输入重叠；`--exclude` 缺参数；缺少 `--obfuscar` |
| 65 | 输入目录顶层没有 `*.dll`；没有任何 .NET 8 DLL 被纳入（2A 的 65 原样传出）；目录是自包含发布；顶层 `*.runtimeconfig.json` 无法读取或解析 |
| 66 | 输入不存在；`--bin-dir` 缺文件；`--obfuscar` 文件不存在 |
| 70 | 2A 退出码 75（有 DLL 的 1A 失败，决定 D2）；第 7 步两遍的纳入列表不一致；其它内部失败 |
| 73 | 无法写入 `--out` |
| 75 | Obfuscar 失败、超时或无法启动；列出 2A、第 6 步 1A、第 7 步 2A、第 8 步 Obfuscar、第 10 步复核 1A 超时或无法启动（2026-12-24）；复核的 1A 超时或无法启动（此时删除 `out\protected`） |

注意：目录模式下，2A 的退出码 75 表示"1A 失败"，不是"外部工具失败"。2B 必须把它映射为 70。否则调用方会误以为 Obfuscar 出错（CLAUDE.md 的已知风险）。

### 16.7 `bs-report.json`（目录模式）

- `route`：`"net8"`；`mode`：`"directory"`。
- `included`：纳入保护的文件名。
- `skipped`：数组，每项 `{ "file", "reason" }`，原因为 `native/unmanaged`、`not .NET 8 (实际值)` 或 `excluded by --exclude`。
- `steps`：`module_2a`、`obfuscar` 的退出码。
- `checks`：第 16.5 节的结果，每项 `{ "id", "status", "detail" }`。
- `exitCode`。
- 与第 3 节相同：只在 `--out` 由本次运行创建时写入。

### 16.8 验收标准（基准 `tests/benchmarks/test_module_2b_dir.ps1` 已写；结果见 16.12）

> 对应关系：criterion 1 → DA、DV；2 → DX；3 → DR；4 → DB（依赖 D4）；5 → DF；6 → `test_module_2b.ps1`；7 → DA；8 → INFO 行。criterion 1 中的 n3 只作信息（16.5），不计入 PASS。

1. 目录输入：`tests/dotnet8_avalonia` 的 Release 发布目录（完整运行目录，不只是主 DLL）→ 退出码 0；n1–n8 全部 PASS；运行结果与未保护版一致（沿用 `run_test.ps1` 的 UI 测试）。
2. `--exclude` 排除的 DLL 与输入逐字节相同（n7）。
3. 目录里没有 DLL，或没有 .NET 8 DLL → 65，且不创建 `--out`。
4. 目录里有损坏的 DLL（1A 失败）→ 70，且不创建 `out\protected`。
5. `--obfuscar` 指向 `stub.dll` → 75（沿用单文件的 F 组）。
6. 单文件模式的既有基准（R、E、F 组）仍全部通过。
7. `bs-report.json` 是合法 JSON；`included` 与 `skipped` 和输出目录一致。
8. 记录完整目录的耗时（1A 调用次数、Obfuscar 时长），用于确定超时。

### 16.9 决定（D1–D4 已确认：按推荐，2026-12-21）

- **D1 非 .NET 8 的托管 DLL**（例如 .NETStandard 或 .NET 6 的库）。推荐：原样复制，列入报告，记 WARN，退出码 0（与 2A 的决定 J3 一致）。备选：拒绝（65），直到每一个都用 `--exclude` 明确排除。
- **D2 1A 失败**（损坏或无法解析的 DLL）。推荐：整次运行失败，退出码 70，不写 `out\protected`。备选：与 2A 一样跳过该 DLL 并继续，退出码 75，产出部分保护的目录。不推荐：这会静默留下未保护的应用 DLL。
- **D3 单文件输入时，同目录还有其它托管 DLL**。推荐：控制台打印 WARN，写明未保护的数量；其它行为不变。备选：不提示。
- **D4 1A 对损坏的 DLL 的分类（2026-12-21 实测；已确认并实现）**。事实：1A 对元数据签名被破坏的托管 DLL、头部被破坏的 PE、不是 PE 的 `.dll`，都返回退出码 0，并写 `isManaged: false` 与 `error`。2A 把它们标为 `native/unmanaged` 并跳过，退出码 0（用真实 1A、2A 复现）。1A 自己的 spec 第 128 行规定：dnlib 抛异常时捕获、报告失败原因、非 0 退出（第 27 行把文件损坏列为这类情况）；代码与之不符，原因未查。这影响已完成的 2A 目录模式（J5 的退出码 75 对这类文件不会触发），也影响 D2 的机制。推荐：按 1A spec 第 128 行修正 1A：损坏或解析失败时非 0 退出；无 CLI 头的合法 PE（如 `kernel32.dll`）保持 `isManaged: false`、退出码 0。修正后不需要在 2A 或 2B 新增分类逻辑，D2 的退出码 70 与 2A 的 J5 即按设计生效。备选：在 2A/2B 按 `error` 文本判断（字符串匹配，脆弱，不推荐）。1A 的 spec 第 10 节与基准 D4-1..5 已于 2026-12-21 写好（`src/dotnet/module_1a/spec.md`、`tests/benchmarks/test_module_1a.ps1`），用户于 2026-12-21 确认，1A 已按此修改（见 1A 规格第 10 节）。修改前的基准：D4-1..3 FAIL（退出码 0），D4-4、D4-5 PASS；修改后 D4 组全部 PASS。

### 16.10 风险与注意

- 目录模式默认保护第三方 .NET 8 库（2A 决定 J2）。这些库的非公开类型会被改名。依赖反射或类型名的库（例如 ReactiveUI、Prism）有运行时风险（2A 第 14.2、14.10 节）。
- Avalonia 框架 DLL 中有 697 个类型不在 Avalonia 跳过规则之内，会被改名（2A 第 14.5 节，已知限制，规则不改）。收到目标程序后，可以用 `--exclude` 排除 Avalonia 框架 DLL。这是保护范围的决定，本草案不替用户决定。
- 调试符号（`*.pdb`）不进入输出（决定 3，2026-12-21）。改名之后它们与保护后的 DLL 不再对应，而且会暴露原始名称和源代码位置。工作副本 `out\work\in\` 中保留 pdb。代价：保护后的堆栈信息没有源代码行号，这是已接受的。
- 耗时：1A 对每个纳入的 DLL 运行 4 遍（16.4 第 2、6、7、10 步）。Obfuscar 的时长未知。224 个 DLL 的完整目录需要在基准中测量。
- 只在 Windows 上运行（方案 A）。Linux 包（W5）不在本节范围。

### 16.11 依赖与检索

- 无新依赖：2A 目录模式、Obfuscar 3.0.0-beta.22（已登记）、1A。
- GitHub 检索：未做。本节只组合本仓库已有的 2A 目录模式和 Obfuscar 的多模块配置，不引入外部工具。
- 不包括：Linux 打包；1C 的 `--keep-work` 空操作修正（见第 14 节）。2B 自己的 `--keep-work` 见 16.13。

### 16.12 结果（2026-12-21）

- 最新运行（2026-12-21，1A 修正、决定 2 与 3 实现之后）：
  - 目录基准 `test_module_2b_dir.ps1 -ObfuscarDll <GlobalTools.dll>`：退出码 4，只有 DV 的 UI 测试 NOT RUN（按用户要求未运行）。DR 11/11、DA 18/18、DX 4/4、DK 3/3、DB 4/4、DS 3/3、DF 2/2、DV 13/13 PASS。
  - 单文件基准 `test_module_2b.ps1`：退出码 0。R 19/19、E 13/13、F 10/10 PASS。
- 修正前的一次运行（历史记录）：目录基准 `test_module_2b_dir.ps1 -ObfuscarDll <GlobalTools.dll> -KeepWork`：退出码 1（4 项 FAIL，1 项 NOT RUN）。
  - DR 11/11、DA 16/16、DX 4/4、DS 3/3、DF 1/1、DV 10/10 PASS。
  - DB 0/4 FAIL：两个损坏的 DLL 都返回退出码 0（应为 70）。1A 对它们返回 `isManaged: false` 且退出码 0，2A 按 `native/unmanaged` 跳过，2B 照常完成。这是 16.9 D4 的问题，修正 1A 之前不会 PASS。
  - DV 的 UI 测试 NOT RUN（`run_test.ps1` 会移动鼠标，需用户同意）。
  - 耗时（准则 8，仅信息）：DA 6.7 s（2 个 DLL）；DV 56.3 s（1 个 DLL）。
- 修正前的单文件基准 `test_module_2b.ps1`：R 18/18、E 10/10、F 8/8，退出码 0（准则 6 通过）。
- 基准新增 SETUP 组（诊断）：每个组开始前检查工具目录与原生库夹具。缺失时记 FAIL、从源复制回去、继续运行。本次所有检查通过。上一次运行中出现的工具文件消失没有复现，原因未找到。

### 16.13 用户决定 2、3（2026-12-21）：`out\work` 与 `*.pdb`

> 本节的“决定 2、3”指 2026-12-21 用户的第 2、3 项决定；第 5–7 行的“决定 1–3”是 2026-11-20 的决定。

- **决定 2：`out\work` 运行后默认删除。** 退出码为 0 时删除（`RouteNetFx`、`RouteNet8`、`ProtectDirectory` 调用 `RemoveWork`）。失败（任何非 0 退出码）和复核 FAIL（3）时不删除，供排查。
- **`--keep-work`（这是我在决定 2 之外加的选项）。** 决定 2 只说“默认删除”，没有说要不要保留开关。成功后保留 `out\work` 的选项是我加的；用户于 2026-12-21 确认保留。1C 的 `--keep-work` 仍是空操作：1C 自己不删 `work`，由 2B 在 1C 成功后删除。
- **后果：`Mapping.txt` 也随之删除。** Obfuscar 写出的原名对照表在 `out\work\protected\` 中。需要对照混淆后的名字时（例如分析崩溃信息），加 `--keep-work`。
- **决定 3：原始 `*.pdb` 不进入输出。** 单文件、目录两条路线，以及 1C 的依赖复制，都跳过 `*.pdb`（1C 见其规格 D7）。工作副本 `out\work\in\` 保留 pdb，与输入一致。
- **复核：** n7 不比较 pdb；n8 要求 `out\protected` 的文件清单（不含 pdb）与输入一致，并且其中没有 `*.pdb`。
- **基准（2026-12-21）：** 单文件 E11（成功后 work 删除）、E12（失败保留 work）、E13（输出无 pdb）、F2（成功后 work 删除）、F3（失败保留 work）；目录 DA（n8、无 pdb、work 删除）、DK（`--keep-work`）、DF（失败保留）、DV（发布目录含 pdb，输出无 pdb）；1C 第 15 项（pdb）。
- **基准改动（需要说明）：**
  - R5 改为使用真实的 `kernel32.dll` 副本（期望 65）。原来的“MZ + 零”文件在 D4 之后会得到 70，因此它成为 R5b（期望 70，D2）。
  - 1C 第 6 项的夹具改为原生 PE（期望 65，6a）；新增 6c（损坏的 `.dll` → 70）和 6d（不生成 `protected/`）。
  - “不存在”类检查（如“`out\work` 已删除”“无 pdb”）只在退出码为 0 时判定。在旧代码上的红色运行中发现：运行提前失败时，这些检查会误判为 PASS。
- **未做：** DV 的 UI 运行（`run_test.ps1` 会移动鼠标）按用户要求未运行。

## 17. 测试规范（已确认，2026-12-22）

> 2026-12-22 已确认：自包含发布选项 C（拒绝）；超时相关的三项决定按推荐。基准脚本已写（见各小节的“基准”），功能代码未写。两项都是 12 节列出的未覆盖项。

### 17.1 自包含发布

- **问题。** 16 节的目录模式把输入目录里的每个顶层 DLL 当作 .NET 8 托管程序集：对每个 DLL 运行 1A，再由 2A 把它们写进同一个 `obf.xml`。自包含发布的目录里带着整套 .NET 运行时。`tests\dotnet8_avalonia\out\linux\build`（2026-12-22 的 linux-x64 自包含发布）共 214 个文件、193 个 DLL：165 个是 `System.*` / `Microsoft.*`，另有 `mscorlib.dll`、`netstandard.dll`、`WindowsBase.dll`，其余 25 个是应用、Avalonia、SkiaSharp 等。运行时程序集被 Obfuscar 改名后，运行时可能无法启动。现有基准没有覆盖这种输入。
- **识别依据。** 这份发布的 `ListDemo.runtimeconfig.json` 含 `includedFrameworks`（`Microsoft.NETCore.App` 8.0.33）。实现前要核实框架依赖发布不含这个字段（基准 S0 已检查）。
- **决定（自包含发布，2026-12-22）：选项 C，拒绝。** 发现 `includedFrameworks` 时以 65 退出，提示“自包含发布不受支持，请用框架依赖发布”，不写输出。理由：linux_package 规范的决定 L1 已定为框架依赖发布（目标程序在 Linux 上依赖已安装的 .NET 8 运行时）。目前没有自包含的需求依据，拒绝最安全。**已实现（2026-12-23）：** 组 S 5/5 PASS（S0–S4，退出码 0）。S2 能通过，是因为 `--out` 在路由和创建目录之前就被拒绝。
  - 选项 B（支持，排除运行时程序集，需附加验收 B1–B6）和选项 A（不改，2A 处理全部 DLL，会改动运行时程序集）未采用。B1–B6 保留在下面作为记录。
- **验收（选项 C）：**
  - S1：退出码 65，标准错误包含原因。
  - S2：`--out` 目录不生成。
  - S3：输入目录的 SHA256 清单前后不变。
  - S4：框架依赖发布的既有基准仍通过（DV 组；linux_package 基准）。
- **基准：** `tests\benchmarks\test_module_2b_selfcontained.ps1`，组 S（S0 前置条件，S1–S3，S4 回归）。
- **单个 `.dll` 位于自包含目录中时也以 65 拒绝（2026-12-24，已实现）。** 检查位置与自包含发布的拒绝相同：在创建 `--out` 和运行任何工具之前，检查输入所在目录的顶层 `*.runtimeconfig.json`。理由：单文件路线只改主 DLL，其余文件原样复制，会把自包含目录里的运行时程序集带进输出。代价：同一目录里有其它自包含程序时，单个 DLL 也会被拒绝；这是保守的选择，没有另设例外。测试：S5。
- **无法读取或解析的 `*.runtimeconfig.json` 以 65 拒绝（2026-12-24，已实现）。** 检查自包含发布和单个 DLL 时，如果某个 `*.runtimeconfig.json` 不是有效的 JSON 对象，就不能判断它是否为自包含发布，因此以 65 退出，消息写出文件名（单文件与目录模式相同）。原来这种文件被静默跳过。测试：S6、S7。
- **`RunTool` 的哨兵值改为 `long`（2026-12-24，已实现）。** 原来的哨兵值是 `int.MinValue` 与 `int.MinValue + 1`，与子进程的退出码 0x80000000、0x80000001 相同，真实的退出码会被误判为无法启动或超时（都是退出码 75，失败关闭，只是消息不准确）。现在哨兵值是 `long.MinValue` 与 `long.MinValue + 1`，超出 `int` 范围，子进程的退出码（`int`）不可能与之相等。其它退出码的映射不变。测试：X13（复核的 1A 返回 0x80000001：退出码 3，输出保留）、X14（`analyze` 的 1A 返回 0x80000000：退出码 70）、X15（1C 返回 0x80000001：退出码 70）、W2（同目录其它 DLL 的 1A 返回 0x80000001：退出码 0，没有 WARN）。
- **验收（选项 B，未采用，记录）：**
  - B1：退出码 0。
  - B2：所有运行时程序集与输入逐字节相同（SHA256 清单）。
  - B3：应用程序集通过 n1–n8 复核。
  - B4：UI 运行（`ui_test.ps1`，需解锁桌面，会移动鼠标）plain 与 protected 各 10/10。
  - B5：输出中没有 `*.pdb`（16.13）。
  - B6：记录 Obfuscar 步骤耗时。若触发 10 分钟工具超时，按 17.2 处理。
- **风险。** 193 个程序集的 Obfuscar 耗时未测（16.10 也说明耗时未知），可能触发 10 分钟的工具超时。这一风险只适用于选项 B；选项 C 下不运行 Obfuscar。

### 17.2 超时与进程树结束

- **问题。** `RunTool` 的超时分支（返回 -2）、`KillTree`（先 `taskkill /T /F /PID`，失败再 `Kill()`）、`DrainAsyncOutput`（5 秒上限）没有自动测试（12 节）。超时常量 `ToolTimeoutMs = 10 * 60 * 1000` 是 `const`（`src/dotnet/module_2b/Program.cs:47`），测试无法缩短它。
- **决定（2026-12-22）：测试用环境变量 `BS_TOOL_TIMEOUT_MS`。** 未设置时仍为 10 分钟，设置后用于 `RunTool`。已实现（2026-12-23）。
- **测试替身。** 用 `--bin-dir` 指向临时目录：复制真实工具，只替换要挂起的那个（1A 或 2A）。`--obfuscar` 指向一个挂起的小程序集，由 `dotnet` 运行。替身启动一个子进程（孙进程），把它的 PID 写入文件，然后不退出。1A 的第二次调用（.NET 8 路线的 1A 步骤）用代理程序测试：路由调用运行真实的 1A，只有参数含 `manifest` 时才挂起。
- **用例。**
  - T1：Obfuscar 超时：退出码 75；耗时不超过超时加 10 秒（`KillTree` 与 `DrainAsyncOutput` 各最多 5 秒），基准再加 1 秒启动余量；日志写明超时。
  - T2：T1 之后，孙进程的 PID 已不存在。
  - T3：1A 超时（路由调用，即单文件路线的第一次调用）：退出码 75（见 1A、2A 超时的规则）。
  - T3b：1A 超时（.NET 8 路线的 1A 步骤，即第二次调用）：退出码 75（见 1A、2A 超时的规则）。
  - T4：2A 超时：退出码 75（见 1A、2A 超时的规则）。
  - T5：T1、T3、T3b、T4 之后，输出目录没有成功结果；`out\work` 按 16.13 保留供排查（T3 例外，见下方状态）。代码核实：只有成功时才删除 `out\work`。
  - T6：`--obfuscar` 文件不存在：退出码 66（已有行为，回归）。
  - 不作为必过项：无（无法启动的调用，2026-12-24 起映射为 75，由 T11、TD7、V12、X 组、XV 组覆盖）。`taskkill` 失败后的 `Kill()` 回退由 T9 覆盖（2026-12-23）。
- **决定。**
  - **1A、2A 超时映射为 75（2026-12-22）。** 按现有代码，超时（-2）→ 70。7 节写的 75 是“外部工具失败：ConfuserEx2 或 Obfuscar 无法运行、超时”，70 是“内部步骤失败（非工具错误）”。超时统一为 75（已于 2026-12-23 实现）。实现时要按 `RunTool` 的返回值 -2 判断超时，不能按退出码 75 判断：目录模式中 2A 的退出码 75 表示某个 DLL 的 1A 失败，按 D2 映射为 70。
  - **超时测试加入基准（2026-12-22）。** 组 T（T1–T6，另有 T3b）在 `test_module_2b.ps1` 中，时长由环境变量控制（3000 ms）。
- **基准：** `tests\benchmarks\test_module_2b.ps1` 组 T。每次 bs 运行有 60 秒看门狗：未实现时 10 分钟超时不生效，看门狗会结束运行并判 FAIL。
- **风险。** `taskkill` 只在 Windows 可用，与方案 A 一致。5 秒上限是否足够，要在测试中观察。
- **状态（2026-12-23）：已实现，组 T 7/7 PASS**（`test_module_2b.ps1`，退出码 0）。T1 耗时 3.5 秒（上限 14 秒），T3、T3b、T4 各 3.4 秒（超时 3 秒加结束进程树），5 秒上限在这次运行中足够。T1、T3、T3b、T4 的孙进程运行结束后都已不存在。**T5 的修正（2026-12-23）：** 原 T5 要求 T3 的输出目录有 `out\work`，但 T3 在路由调用时就超时，代码从不创建它。修正后，T3 只检查没有已发布的 DLL，其余三项（T1、T3b、T4）仍要求 `out\work`。这是对已确认基准的一处修改，理由如上。
- **组 TD（目录模式，2026-12-23）。** 每个用例挂起目录路线（16.4）的一次外部调用。输入是一个含 .NET 8 样例的目录；超时 3000 ms，看门狗 60 秒。TD1：路由调用（2A）挂起，`--out` 未创建。TD2：路由时 2A 启动的 1A 挂起，进程树结束要到达这个孙进程。TD3：第 6 步（工作副本上的 1A）挂起，代理只在参数含 `manifests-in` 时挂起。TD4：第 7 步（工作副本上的 2A）挂起，代理只在参数含 `\work\` 时挂起。TD5：第 8 步 Obfuscar 挂起。TD6：第 10 步（复核的 1A）挂起，前面的 Obfuscar 是真实的，代理只在参数含 `manifests-out` 时挂起；另检查 `out\protected` 已删除、`work\protected\Sample.dll` 保留。每个用例检查：退出码 75；耗时不超过 14 秒；超时文字（TD3、TD4、TD6 还检查它指向的步骤）；孙进程已不存在；输出目录的状态。**结果：6/6 PASS**（`test_module_2b.ps1` 的同一次运行，退出码 0：R 19、E 13、F 10、T 7、TD 6；每个 TD 用例 3.1–3.5 秒）。
- **测试替身的改动（2026-12-23）。** 代理程序读取环境变量 `BS_PROXY_MARKER`（未设置时为 `manifest`），并把未挂起的调用转给 `<自身名称>_real.exe`，因此同一个代理可以替代 1A 或 2A。组 T 的 T3b 仍用默认值，7/7 PASS。
- **测试的输出解码（2026-12-23）。** `test_module_2b.ps1` 的 `Invoke-Bounded` 原来按调用方控制台的代码页读取 bs.exe 的输出。从 PowerShell 工具启动时代码页是 65001，而 bs.exe 写的是系统 OEM 代码页（936，GBK），超时文字无法匹配，TD1–TD6 全部判 FAIL（bs.exe 没有问题）。现在按 936 读取，与 `test_module_2b_selfcontained.ps1` 相同。这是测试代码的修正，没有改 bs.exe。
- **组 T 的 T7（2026-12-23）。** 单文件路线的复核（保护后程序上的 1A）挂起。代理只在参数含 `manifest-protected` 时挂起（`BS_PROXY_MARKER`），前面的 1A 调用原样通过。检查：退出码 75；耗时不超过 14 秒；超时文字指向复核（`复核时`）；孙进程已不存在；`out\protected` 已删除；`out\work\protected\Sample.dll` 保留。
- **决定（2026-12-23）：复核超时（退出码 75）时删除 `out\protected`，保留 `out\work`。** 目录路线的第 9 步，以及单文件路线的第 10 步，已把保护后的程序复制到 `out\protected`。之后的复核 1A 超时说明复核没有完成，输出不应留在发布位置。删除不丢数据：Obfuscar 的输出仍在 `out\work\protected\`，输入副本在 `out\work\in\`。`out\work` 保留供排查。复核 FAIL（退出码 3）的行为不变：输出保留在原处。4A 的复核超时（单文件路线，`--vm`）原本就把输出移到 `out\work\obfuscar-only\`，行为不变。
- **结果（2026-12-23）。** 修复前的红色运行（旧的 bs.exe，解码已修正）：T7 和 TD6 FAIL，都是 `out\protected` 仍然存在；其余检查全部 PASS（T 7/8，TD 5/6）。修复后（重建 `dist\bs.exe`，SHA256 C281F60E…）：`test_module_2b.ps1` 退出码 0，R 19、E 13、F 10、T 8、TD 6，T7 与 TD6 显示 `out\protected` 已删除。`test_module_2b_dir.ps1`（不带 `-RunUi`）：DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 13，退出码 4，唯一的 NOT RUN 是 DV 的 UI 运行。`test_module_2b_selfcontained.ps1`：S 5/5。`test_module_2b_vm.ps1`：V 11/11、CV 5/5。UI 部分没有重跑（会移动鼠标，需要用户同意）。
- **决定（2026-12-23，用户确认“都改”）：1C 超时映射为 75；复核的 1A 无法启动映射为 75。**
  - (a) 1C 超时（`RunTool` 返回 -2）：与 1A、2A、Obfuscar 超时一致，退出码 75。FX 路线同时删除 `out\protected`（1C 没有完成，不留下未经验证的输出，同复核超时的规则）；`out\work` 保留。原来 -2 落到 70。
  - (b) 复核的 1A 无法启动（`RunTool` 返回 -1）：单文件复核和目录第 10 步与复核超时相同（删除 `out\protected`，保留 `out\work`，退出码 75）。`--vm` 复核与 `--vm` 复核超时相同（输出移到 `out\work\obfuscar-only\`，退出码 75）。原来的结果是退出码 3，输出保留（T11、TD7 的红色运行）。
  - (c) 限制：`RunTool` 对“启动失败”和“子进程自己以 -1 结束”都返回 -1，两者无法区分。1A 不会以 -1 结束，所以按启动失败处理。这是由代码推断的，未单独验证。
  - (d) 已由无法启动的映射规则解决（2026-12-24）：路由调用的无法启动现在映射为 75（见下）。
  - **无法启动与超时统一映射为 75（2026-12-24；以下决定由 Claude 作出，请审阅）。** `RunTool` 的返回值分三类：子进程的退出码（包括 -1、-2，按原来的映射）；`ToolTimedOut`（超时，进程树已结束）；`ToolStartFailed`（只有 `Process.Start` 抛出异常时，即路径不存在、不是可执行文件、系统拒绝启动等）。两个哨兵值是 `int.MinValue` 与 `int.MinValue + 1`。规则：工具没有完成（超时或无法启动）→ 75；工具完成但返回非零 → 原映射。复核的 1A 以真正的 -1 结束时，按复核 FAIL 处理（退出码 3，输出保留）。覆盖的调用：`analyze`、路由 1A、1C、单文件步骤 1A、2A、Obfuscar、复核 1A；目录模式的列出 2A、第 6 步 1A、第 7 步 2A、第 8 步 Obfuscar、第 10 步复核 1A；`--vm` 的 4A 与虚拟化后的复核 1A；`vm-candidates` 的 1A 与 4A。报告中的步骤值：超时写 `"timed-out"`，无法启动写 `"start-failed"`，其它为退出码。已接受的例外：2A 内部的 1A 无法启动时，2A 只报告“1A 失败”（退出码 75），2B 按 D2 映射为 70（未改）。
  - **同目录其它 DLL 的 1A 检查超时或无法启动只写 WARN（2026-12-24）。** `WarnOtherManagedDlls` 对每个其它 DLL 运行 1A。超时或无法启动时写 `WARN: 无法检查 <文件名>（1A 超时/无法启动）`，不影响保护结果和退出码，因为这些 DLL 本来就不被保护。测试：W1。
  - **组 X（2026-12-24，`test_module_2b.ps1`）：无法启动。** 替身 `sab.exe` 运行真实的工具；改名后，下一次启动失败。X1 路由 1A（退出码 75，`--out` 不创建）；X2 步骤 1A；X3 单文件 2A；X4 Obfuscar（PATH 清空，`dotnet` 找不到）；X5 1C（FX 路线）；X6 复核 1A 返回真正的 -1（退出码 3，输出保留）；X7 目录列出 2A；X8 目录第 6 步 1A；X9 目录第 7 步 2A；X10 目录 Obfuscar；X11 目录第 10 步复核返回真正的 -1（退出码 3）；X12 `analyze` 的 1A；X13 复核的 1A 返回 0x80000001（真正的退出码）：退出码 3，输出保留；X14 `analyze` 的 1A 返回 0x80000000：退出码 70；X15 1C 返回 0x80000001：退出码 70（X13、W2 用 `New-SabBin` 替身，`proxy.exe` 只认 `exit-1`）。
  - **组 W（2026-12-24）：** W1，同目录的 Extra.dll 的 1A 挂起：退出码 0，stderr 含 `无法检查 Extra.dll`，保护结果写出，孙进程已不存在；W2，同一目录的 Extra.dll 的 1A 返回 0x80000001：退出码 0，没有 `无法检查` 的 WARN。
  - **结果（2026-12-24，上述修改之后）：** 红色运行（修改前的 bs.exe）：2B 14 项失败（X1–X12、W1、TD7），VM 4 项（V13、XV1–XV3），自包含 3 项（S5–S7）；S8 通过（回归）。TD7 的第一版是测试错误，见上。绿色运行（bs.exe SHA256 `4F940300…`）：`test_module_2b.ps1` 退出码 0，R 19/19、E 13/13、F 10/10、T 12/12、TD 7/7、X 12/12、W 1/1，`SUMMARY: PASS - all checks`；`test_module_2b_vm.ps1` 退出码 0，V 13/13、CV 5/5、XV 3/3；`test_module_2b_selfcontained.ps1` 退出码 0，S 9/9；`test_module_2b_dir.ps1`（不带 `-RunUi`）退出码 4（预期），DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 13 PASS，DV 的 UI 运行 NOT RUN。UI 没有重跑（会移动鼠标，需要用户同意）。
  - **已知限制（2026-12-24）：** 哨兵值与子进程退出码碰撞的问题已修复（2026-12-24）：`RunTool` 的哨兵值改为 `long`（`long.MinValue` 与 `long.MinValue + 1`），超出 `int` 范围，子进程的退出码（`int`）不可能与之相等。真实的 0x80000001（Windows 的 STATUS_GUARD_PAGE_VIOLATION）与 0x80000000 现在按普通退出码处理（测试 X13–X15、W2）。2A 内部的 1A 无法启动仍映射为 70（D2，已接受）。WARN 的“无法启动”分支没有单独测试（与超时共用同一条件，W1 覆盖超时）。
  - 代码：`src\dotnet\module_2b\Program.cs`（`MapNetFxExit`、`RouteNetFx`、单文件复核、目录第 10 步、`--vm` 复核）。
  - **结果（2026-12-24）。** 第一次红色运行（哨兵值修改前的 bs.exe）：X13、X14、X15、W2 FAIL。X14、X15 的原因正确（旧的 int 哨兵把 0x80000000、0x80000001 当成启动失败或超时，退出码 75）；X13、W2 的原因错误：当时它们用的替身 `proxy.exe` 只认 `exit-1`，遇到 `exit-minint1` 会挂起，因此被当成真正的超时。第一次完整运行（新的 bs.exe，SHA256 `C877BE49…`）：单文件组只剩 X13、W2 FAIL（同一个替身问题）；`test_module_2b_vm.ps1` V 13/13、CV 5/5、XV 3/3 PASS；`test_module_2b_selfcontained.ps1` S 9/9 PASS；`test_module_2b_dir.ps1`（不带 `-RunUi`）DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 13 PASS，DV 的 UI 运行 NOT RUN，退出码 4（预期）。测试修正：X13、W2 改用 `New-SabBin`（与 X14、X15 相同的 sab 替身）。正确原因的红色对照（手动，HEAD 的 bs.exe，整数哨兵）：X13 退出码 75、输出未保留；W2 出现 `WARN: 无法检查 Extra.dll（1A 超时）`。新的 bs.exe：X13 退出码 3、输出保留；W2 退出码 0、无 WARN。第二次完整运行（修正后的测试）：`test_module_2b.ps1` 退出码 0，R 19/19、E 13/13、F 10/10、T 12/12、TD 7/7、X 15/15、W 2/2，`SUMMARY: PASS - all checks`。UI 没有重跑（会移动鼠标，需要用户同意）。
- **结果（2026-12-23）。** 红色（改代码之前的 bs.exe，SHA256 343A6868…）：T10 FAIL（退出码 70）、T11 FAIL（退出码 3，`out\protected` 仍在）、TD7 FAIL（退出码 3，`out\protected` 仍在）、V12 FAIL（退出码 3）；其余检查全部 PASS（`test_module_2b.ps1` 为 T 10/12、TD 6/7；`test_module_2b_vm.ps1` 为 V 11/12、CV 5/5）。绿色（新 bs.exe，SHA256 8CF72D74…）：`test_module_2b.ps1` 退出码 0，R 19/19、E 13/13、F 10/10、T 12/12（T10 耗时 3.4 秒，T11 与 TD7 通过）、TD 7/7，`SUMMARY: PASS - all checks`。`test_module_2b_vm.ps1`：V 12/12、CV 5/5，退出码 0（V12 的第一次绿色运行失败，原因是测试的解码，见下一条，修正后通过）。`test_module_2b_dir.ps1`（不带 `-RunUi`）：DR 11/11、DA 18/18、DX 4/4、DK 3/3、DB 4/4、DS 3/3、DF 2/2、DV 13/13 PASS；DV 的 UI 运行 NOT RUN（退出码 4，符合预期，按用户要求未运行）。`test_module_2b_selfcontained.ps1`：S 5/5 PASS。
- **测试的输出解码（V 组，2026-12-23）。** `test_module_2b_vm.ps1` 的 `Invoke-Bounded` 原来没有指定编码，bs.exe 的中文输出按调用方的代码页读取，所以 V12 的中文匹配失败（bs.exe 的输出是正确的：退出码 75、没有 `out\protected`、Obfuscar 的输出在 `work\obfuscar-only`）。现在与 `test_module_2b.ps1` 一样按 936 读取。这是测试代码的修正，没有改 bs.exe。
- **DeepSeek 审查（2026-12-23，1C 超时的改动，摘录 6402 字节，深度思考关闭）。** 逐条对照代码核实：(1) `-1` 的歧义：属实，但当前工具链没有会以 -1 结束的程序（1A、1B、2A 的源码中没有 `return -1`；1C 的 `return -1` 在辅助函数 `ReadManagedFlag` 中，2B 的在 `IntOf` 中，4A 的在辅助函数中）。保留，记为限制（上面的 (c)）。要彻底分开，需要能模拟真正启动失败的测试替身，目前没有。(2) “已发布位置”：不成立。`out\protected` 是唯一的发布位置；`vmDir` 是 `work\vm`，在工作目录下，不会发布。(3) 分支顺序（-2 在 75 之前）：正确。(4) 1C 无法启动：结果不是 -1，也不是未定义；`MapNetFxExit` 最后返回 70，且 1C 没有运行，所以没有 `out\protected` 需要删除。路由调用的 1A、1C、4A 的 -1 仍映射为 70，没有测试，列为待定。
- **决定（2026-12-23）：`KillTree` 的等待有上限。** 原来的 `KillTree` 在 `WaitForExit` 之前同步 `ReadToEnd` 读取 taskkill 的输出；taskkill 挂住时 `ReadToEnd` 没有上限，超时可能远超 `DrainTimeoutMs`（5 秒）。现在 taskkill 的输出异步读取并丢弃，等待最多 `DrainTimeoutMs`；超时后不再等，也不结束 taskkill（结束它只会留下一半的进程树）。代码：`src\dotnet\module_2b\Program.cs` 的 `KillTree`（1363–1391 行）。
- **用例 T8（KillTree 的等待有上限）。** 与 T7 相同（单文件复核的 1A 挂起，`out\protected` 应被删除），另加一个挂起的假 taskkill（启动后记录自己的 PID 和参数，然后不退出）。检查：taskkill 以 `/T /F /PID <代理的 PID>` 被调用；看门狗没有结束 bs.exe；退出码 75；耗时不超过 14 秒（3 秒超时、5 秒 taskkill 等待、5 秒输出等待，加 1 秒余量）；代理已不存在；`out\protected` 已删除；`out\work\protected\Sample.dll` 保留。`taskkill` 立即失败时的 `Kill()` 回退见用例 T9。
- **T8 的测试修正（2026-12-23，两次）。** 第一次绿色运行：耗时按输出等待之后的时刻计算，多算了两次 10 秒的输出等待（33.3 秒），T8 判 FAIL。修正：bs.exe 退出后立即记录时间。第二次：耗时 13.2 秒，但输出没有通过匹配，T8 仍判 FAIL（当时没有记录输出长度）。原因：假 taskkill 仍占着 bs.exe 的输出管道（它是 bs.exe 启动的子进程，最可能是继承了句柄；这是由结果推断的，未单独验证），读取输出要等到 10 秒上限，然后放弃。修正：bs.exe 退出后，先结束孙进程 ping 和假 taskkill（都只在 PID 仍是原来的进程时），再读取输出。修正后输出为 62 个字符，T8 PASS。
- **用例 T9（2026-12-23）。** 与 T8 相同，但假 taskkill 启动后立即以退出码 1 结束（环境变量 `BS_FAKE_TASKKILL_MODE=fail`）。于是 `KillTree` 调用 `Kill()`，只结束直接子进程（代理）。检查：taskkill 以 `/T /F /PID <代理的 PID>` 被调用；看门狗没有结束 bs.exe；退出码 75；耗时不超过 14 秒；代理已不存在；`out\protected` 已删除；`out\work\protected\Sample.dll` 保留。另记一行 INFO（不计入 PASS/FAIL）：bs.exe 退出时孙进程 ping 是否仍在运行。`Kill()` 不结束孙进程，所以预计仍在运行；这是已知限制，测试在 bs.exe 退出后将其结束，与 T8 相同。代理本身不会自行退出，所以“代理已不存在”依赖 `Kill()` 回退：没有这个回退，该项会 FAIL（由代码推断，未用故意破坏的版本验证）。
- **用例 T10（1C 超时，2026-12-23）。** 1C 挂起（FX 路线）。代理只在参数含 `--confuser` 时挂起（`BS_PROXY_MARKER`）。检查：退出码 75；耗时不超过 14 秒；超时文字；孙进程已不存在；没有 `out\protected`。
- **用例 T11（2026-12-23；2026-12-24 改为改名方式）。** 单文件复核的 1A 无法启动：替身 `module_1a.exe` 在参数含 `manifest.json`（第 1A 调用）之后改名，所以复核调用的启动失败（真正的启动失败）。检查：退出码 75；输出含 `复核时`；`out\protected` 已删除；`out\work\protected\Sample.dll` 保留。
- **用例 TD7（2026-12-23；2026-12-24 改为改名方式）。** 目录路线第 10 步的复核 1A 无法启动：替身在 2A 第 7 步的嵌套 1A 调用（参数含 `work\in\Sample.dll`）之后改名；`BS_PROXY_UNLESS=manifests-in` 跳过第 6 步的调用。第一版在第 6 步改名，2A 的嵌套调用也找不到 1A，结果是 70；那是测试的错误，不是 bs.exe 的问题。检查同 T11。
- **用例 V12（2026-12-23，`test_module_2b_vm.ps1`）。** 见 18.9。
- **已知限制（2026-12-23 决定：保留，不改代码）。** 这些负面作用只在超时之后出现（进程树没有完全结束，或输出文件被占用），正常运行不受影响。 (a) taskkill 超过 5 秒才返回时，bs.exe 已继续删除 `out\protected`；之后 taskkill 可能仍在结束进程树，孙进程可能在删除期间还在写文件。只调用 `tk.Kill()` 不能解决（它只结束 taskkill）。(b) `RemoveProtected` 删除失败只打印 WARN，退出码仍是 75，与删除成功无法区分。(c) 同一原因的另一个影响：挂住的 taskkill 占着 bs.exe 的输出句柄，读取 bs.exe 输出直到 EOF 的调用方，要等到 taskkill 结束；bs.exe 自己的退出时间有上限，EOF 没有（推断，未单独验证）。根治要枚举并结束子进程，或阻止子进程继承句柄；两者都需要新代码，本次不做。
- **结果（2026-12-23）。** 修复后，`test_module_2b.ps1` 退出码 0：R 19/19、E 13/13、F 10/10、T 9/9（T8：退出码 75，耗时 13.2 秒，上限 14 秒，输出 62 个字符，taskkill 以 `/T /F /PID <代理的 PID>` 被调用）、TD 6/6，`SUMMARY: PASS - all checks`。`test_module_2b_selfcontained.ps1`：S 5/5。`test_module_2b_vm.ps1`：V 11/11、CV 5/5。`test_module_2b_dir.ps1`（不带 `-RunUi`）：DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 13，DV 的 UI 运行 NOT RUN（退出码 4，预期）。这些运行用的是修复后重建的 `dist\bs.exe`（SHA256 343A6868…）。`-RunUi`（经用户同意，桌面已解锁）：退出码 0，DR 11、DA 18、DX 4、DK 3、DB 4、DS 3、DF 2、DV 15，0 FAIL；UI 普通发布 10/10，bs.exe 保护版 10/10。
- **结果（T9，2026-12-23）。** `test_module_2b.ps1` 退出码 0：R 19/19、E 13/13、F 10/10、T 10/10（T9：退出码 75，耗时 8 秒，taskkill 以 `/T /F /PID <代理的 PID>` 被调用，代理已不存在，`out\protected` 已删除；INFO：bs.exe 退出时孙进程 ping 仍在运行，即上面的已知限制）、TD 6/6，`SUMMARY: PASS - all checks`。T8 耗时 13.2 秒，余量约 0.8 秒，与上次相同。
- **默认 10 分钟（一次性运行，2026-12-23，不在基准中）。** 没有设置 `BS_TOOL_TIMEOUT_MS`，`--bin-dir` 指向一个 `module_2a.exe` 替身（挂起并带孙进程）的 `dist` 副本，输入为一个目录。结果：退出码 75，耗时 602.5 秒；输出 `超时：module_2a.exe 超过 600000 毫秒，已结束进程树。`，随后 `错误: 2A 超时（列出输入目录）。`；孙进程（ping）已不存在。这证明默认常量（600000 毫秒）在路由调用上生效。这次一次性检查的脚本和日志不在仓库中。

## 18. 4A 接入 bs.exe（已确认，已实现）

> 状态：**已实现（2026-12-23）。** 用户按推荐确认：Q1 = A，Q2 = 推荐，以及本节其余内容。基准 `tests\benchmarks\test_module_2b_vm.ps1`：V 12/12、CV 5/5 PASS（2026-12-23，1C 超时的改动之后），退出码 0（验收标准见 18.9）。4A 的 Q2 改动（白名单条目匹配不到方法即拒绝）由 4A 基准 A19 验证。Avalonia 程序的 `--vm`：Windows 上已做 UI 测试（2026-12-23，ListDemo，`ui_test.ps1` 10/10 PASS，单文件路线，候选名单全部使用）。WSL（WSLg）上 UI 测试 10/10 PASS（2026-12-23，框架依赖的 linux-x64 发布，因为 `bs protect` 拒绝自包含发布；滚轮补发 1 轮）。未做：原生 Linux。4A 的 F03 与覆盖率仍未运行（4A 规格）。
> 决定来源：2026-12-23，用户按推荐确认：4A 接入 bs.exe 且默认关闭；4A 热循环暂时接受（性能阈值 D12 等目标程序给出要求）；v1.0 不含 ELF。

### 18.1 要解决什么

4A 现在只能单独运行（`module_4a.exe`），交付时容易漏掉。需求中有“虚拟化”一项（见 4A 规格第 1 节）。目标：`bs protect` 一条命令完成 .NET 8 的保护和虚拟化；另加一个子命令生成候选名单（18.8）。

### 18.2 输入

- `--vm <vm.json>`：可选，默认关闭。不给时流程与现在完全相同。`vm.json` 格式见 4A 规格第 3 节。
- 只用于 .NET 8 单文件路由：.NET Framework 输入加 `--vm` → 65；目录输入加 `--vm` → 64（v1 不支持）；`--vm` 指向的文件不存在 → 66。
- 给出 `--vm` 时，`--bin-dir` 必须包含 4A 的运行文件，缺少任何一个 → 66：`module_4a.exe`、`module_4a.dll`、`module_4a.runtimeconfig.json`、`module_4a.deps.json`、`BsVm.Runtime.dll`、`AsmResolver.dll`、`AsmResolver.DotNet.dll`、`AsmResolver.PE.dll`、`AsmResolver.PE.File.dll`。
- 以上检查都在创建 `--out` 之前完成。

### 18.3 输出

- 成功：`out\protected\<程序>.dll` 换成虚拟化版本；`out\protected\` 多出 `BsVm.Runtime.dll`；`out\protected\<程序>.deps.json` 含 `BsVm.Runtime`；`out\vm-report.json` 是 4A 的报告；`out\bs-report.json` 增加 `steps.module_4a` 和 v1、v2 检查项。
- 失败（4A 退出码非 0，或 v1、v2 有 FAIL）：`out\protected\`（Obfuscar 的输出）移到 `out\work\obfuscar-only\`。交付目录里不能出现“看起来保护了、其实没有虚拟化”的程序。4A 的输出保留在 `out\work\vm\` 供诊断；4A 的日志写入 `out\work\module_4a.log`（成功时与 `out\work` 一起按第 13 步删除）。`bs-report.json` 照常写出，记录失败的步骤。

### 18.4 处理步骤（.NET 8 路由，给出 `--vm` 时）

在现有步骤 10（复制到 `out\protected\`）之后、步骤 11（1A 再分析）之前插入：

- 10a. 创建 `out\work\vm\`（必须为空）。运行 `module_4a.exe out\protected\<程序>.dll <vm.json> out\work\vm`。超时规则与 Obfuscar 相同（10 分钟，`BS_TOOL_TIMEOUT_MS` 可缩短）。
- 10b. 4A 退出码非 0：按 18.6 映射，移动输出（18.3），失败退出。
- 10c. 在 `out\work\vm\` 上做 v1、v2（18.5）。任一 FAIL：移动输出（18.3），退出码 3。
- 10d. 两项都通过：`out\work\vm\<程序>.dll` 覆盖 `out\protected\<程序>.dll`；`BsVm.Runtime.dll` 和 `<程序>.deps.json` 复制到 `out\protected\`；`vm-report.json` 复制到 `out\`。

之后的步骤不变，但针对最终输出：

- 11. 对 `out\protected\<程序>.dll` 运行 1A，更新 `manifest-protected.json`。
- 12. 执行 n1–n6，写 `bs-report.json`。
- 13. 退出码为 0 时删除 `out\work`（`--keep-work` 时保留）。

**顺序的理由**：4A 必须最后运行（4A 规格第 6 节，决定 D7）。字节码保存的是元数据 token，之后再改名会使 token 失效。v1、v2 在复制进交付目录之前完成，未通过验证的虚拟化版本不会进入 `out\protected\`。

### 18.5 复核（新增，仅 `--vm`）

| 编号 | 检查 | 失败时 |
|---|---|---|
| v1 | 4A 退出码为 0；`vm-report.json` 的 `summary.selected` > 0，且 `rewritten` 等于 `selected` | FAIL |
| v2 | 虚拟化后的程序仍是托管程序集，`targetFramework` 以 `.NETCoreApp,Version=v8.` 开头 | FAIL |

存在 FAIL 时退出码为 3，并按 18.3 处理输出。

### 18.6 退出码映射（新增）

| 4A 退出码 | bs.exe 退出码 | 含义 |
|---|---|---|
| 0 | 继续 | 成功 |
| 64 | 70 | bs 传错了参数（内部错误） |
| 65 | 65 | 规则拒绝：白名单为空、选中 Avalonia 类型、选中被排除的方法、有规则匹配不到、`vm.json` 格式错误等 |
| 66 | 66 | 输入或 `vm.json` 不存在 |
| 70 | 70 | 4A 内部错误（包括写出后的校验失败） |
| 73 | 73 | 无法写入输出 |
| 超时 | 75 | 外部工具超时 |
| 无法启动（`ToolStartFailed`） | 75 | 决定（2026-12-24）：与超时一致 |

### 18.7 已确认的决定（2026-12-23）

**Q1 = A：`vm.json` 用最终输出里的名字。** bs 生成候选名单（18.8），用户据此写 `vm.json`，再运行一次。

- 已核对（2026-12-23，同一个 `Sample` 夹具运行两次 protect）：用户类型与方法的改名结果相同。只有编译器生成的 `<PrivateImplementationDetails>{GUID}` 类型及其 GUID 名字每次不同。因此候选名单跳过名字中含 `<` 或 `{` 的类型，以及以 `<` 开头的方法。
- 两次运行的 DLL 哈希不同（PE 中的 MVID 等每次不同）。判断名字是否一致时比较名字，不比较哈希。
- 备选 B（用 Obfuscar 的名字映射）未采用：需要先确认 Obfuscar 3.0.0-beta.22 能输出映射，并可能要改 2A。

**Q2 = 推荐：白名单每条规则至少匹配一个方法。** 4A 修改（测试 A19，4A 规格第 3 节）。任一规则匹配不到 → 65，并在标准错误输出每条未匹配的规则。

### 18.8 候选名单：`bs vm-candidates`（新增子命令）

```
bs vm-candidates <受保护.dll> --out <输出目录> [--bin-dir <目录>]
```

- 输入：.NET 8 托管 DLL，通常是某次 `bs protect` 生成的 `out\protected\<程序>.dll`。名字必须是最终名字。
- `--out` 必须不存在或为空（否则 64）；由工具创建。
- 流程：1A 读取清单 → 对每个非 Avalonia（1A 的 `skip` 为假，且嵌套类型的最外层命名空间不是 Avalonia 或 CompiledAvaloniaXaml；嵌套类型的 `skip` 由其最外层类型的命名空间决定（2026-12-23 已修复，见 1A 规格第 11 节））、非泛型的类型，列出清单中每个不以 `<` 开头的方法名 → 4A `--report-only`（临时目录）→ 只保留状态为 `eligible` 的（类型, 方法）。同名方法只要有一行不合格，整个名字不列入。
- 编译器生成的成员（原因码 `CGEN`）与 XAML 编译器生成的成员（原因码 `XAML`）由 4A 排除（4A 规格第 7 节与第 15.8 节，2026-12-30 增补）。本规格原先写为“非编译器生成”，但 2B 只有名字规则，保护后会漏掉。2B 的名字规则（`<`、`{`、反引号、以 `<` 开头的方法）不变。
- 输出：
  - `vm-candidates.json`：vm.json 格式，只含合格的规则，按类型名与方法名排序。
  - `vm-candidates-report.json`：4A 的报告，包含全部行（不合格的带原因码）。
  - 标准输出：合格数、排除数（按原因码统计）。
- 合格数为 0：仍退出 0，并打印 WARN（用这个文件跑 `--vm` 会因白名单为空而 65）。
- 退出码：0 成功 | 64 用法错误或输出目录非空 | 65 不是 .NET 8 托管程序，或 4A 硬规则拒绝 | 66 输入缺失，或 `--bin-dir` 缺少工具 | 70 内部错误 | 73 无法写入 | 75 1A 或 4A 超时。
- 不用 `*` 通配符生成候选：`*` 会选中 `CompiledAvaloniaXaml` 类型，4A 会因 Avalonia 硬规则拒绝（65）。

### 18.9 验收标准（写入 `tests/benchmarks/test_module_2b_vm.ps1`）

- V1：不给 `--vm` 时，输出中没有 `vm-report.json`，`out\protected\` 中没有 `BsVm.Runtime.dll`，报告中没有 `steps.module_4a`。
- V2：`--vm` 指向不存在的文件 → 66，不创建 `out`。
- V3：.NET Framework 输入加 `--vm` → 65，不创建 `out`。
- V4：目录输入加 `--vm` → 64，不创建 `out`。
- V5：白名单选中 Avalonia 类型（`CompiledAvaloniaXaml.Sub.SkipProbeQux::Run`）→ 65；`out\protected\` 已移到 `out\work\obfuscar-only\`；报告 `steps.module_4a` = 65。
- V6：候选名单 → `--vm` 运行成功（退出码 0）；虚拟化后的程序输出与普通版相同（`dotnet` 运行）；`vm-report.json` 中 `rewritten` = `selected` > 0；`BsVm.Runtime.dll` 存在，`deps.json` 含 `BsVm.Runtime`。
- V7：4A 超时 → 75（用一个挂起的 `module_4a.exe` 替身，`BS_TOOL_TIMEOUT_MS` = 30000）；`out\protected\` 已移走。
- V8：成功后 `out\work` 被删除；`--keep-work` 时保留，且 `out\work\vm\` 存在。
- V9：`bs-report.json`：退出码 0，`steps.module_4a` = 0，检查项 v1、v2 为 PASS。
- V10：白名单有一条规则匹配不到（拼错的方法名）→ 65；`out\protected\` 已移走。
- V11：同一输入运行两次 protect（不带 `--vm`），两次生成的 `vm-candidates.json` 内容相同。
- V12（2026-12-23）：复核的 1A 无法启动（`--vm` 路线）。替身 `module_1a.exe`（真实 1A 的副本）在参数含 `manifest.json`（第 1A 调用）之后改名，复核调用无法启动（2026-12-24 改为启动失败）；其它调用运行真实的 1A。检查：退出码 75；输出含 `复核时 1A 无法启动`；没有 `out\protected`；`out\work\obfuscar-only\Sample.dll` 存在。
- CV1：`vm-candidates` 成功：退出码 0；`vm-candidates.json` 是合法 JSON，`schemaVersion` 为 "0.1"，`methods` 非空。
- CV2：候选名单中没有 Avalonia 或 `CompiledAvaloniaXaml` 命名空间的类型；名字中没有 `<` 和 `{`。
- CV3：候选名单的每一条都在 `vm-candidates-report.json` 中为 `eligible`。
- CV4：`--out` 已存在且非空 → 64；输入缺失 → 66；.NET Framework 输入 → 65。
- V13（2026-12-24）：复核的 1A 返回真正的 -1（`--vm` 路线，`BS_PROXY_MODE=exit-1`）。检查：退出码 3；没有 `out\protected`；`out\work\obfuscar-only\Sample.dll` 存在。
- XV1–XV3（2026-12-24）：`--vm` 的 4A 无法启动（退出码 75，输出含“无法启动”，`out\protected` 移到 `out\work\obfuscar-only`）；`vm-candidates` 的 1A 无法启动（退出码 75）；`vm-candidates` 的 4A 无法启动（退出码 75）。
- CV5（2026-12-23 增补）：嵌套类型在候选名单中写成 4A 的形式（`NestedLib.Holder+Inner`，与 4A 报告一致），候选名单列出它（退出码 0）；Avalonia 命名空间（含嵌套类型，例如 `Avalonia.Fake.Shell/Hidden`）的类型不列出；4A 的 `--report-only` 接受 1A 的写法（`NestedLib.Holder/Inner`），该方法为 eligible。
- CV6（2026-12-30 增补）：`protect` 生成的保护版 ComplexDemo 经 `vm-candidates` 处理后，`vm-candidates-report.json` 中原因码为 `XAML` 的行恰好 7 行（3 个 `!XamlIlPopulate`、3 个 `!XamlIlPopulateTrampoline`、1 个 `DynamicSetter_1`），且这些方法都不在 `vm-candidates.json` 中。需要 `tests\dotnet8_complex\ComplexDemo` 的普通版（先运行 `run_test.ps1`），否则 NOT RUN。
- CV7（2026-12-30 增补）：同一个保护版中，原因码为 `CGEN` 的行至少 1 行（改名后仍带 `CompilerGeneratedAttribute` 的类型，例如 `<>c` 闭包），且这些方法都不在候选名单中。

### 18.10 不做的事（v1 范围外）

- 目录输入的虚拟化；.NET Framework（ConfuserEx2）路由的虚拟化；ELF 与原生代码（v1.0 不含 ELF）。
- 4A 自身的限制不变：不支持 `ref`、`async`、迭代器、泛型方法体（选中会 65）；字符串只做 XOR；未选中的方法保持明文 IL。

### 18.11 风险与注意

- 4A 仍是“功能完成”：F03（目标程序覆盖率）未运行。接入 bs.exe 不改变这一点。
- 热循环慢约 145–180 倍（已接受，暂定）。只有选中的方法变慢，所以候选名单不应全选。
- 字节码和解释器随程序交付，可以被分析（4A 规格第 0 节）。
- 名字稳定性只在 `Sample` 夹具上核对过（V11 会再核对）。Avalonia 测试应用上的核对留待后续。
- `deploy.ps1` 要增加 4A 的构建（`dotnet build`，不是 csc）和复制清单（18.2）。

### 18.12 后续顺序

1. （已完成）确认本节，选定 Q1 = A、Q2 = 推荐。
2. 写基准 `tests/benchmarks/test_module_2b_vm.ps1`（STEP 2，验收标准 18.9）。
3. 4A 的 Q2 修改与测试 A19（进行中，单独基准）。
4. 写 2B 代码（18.4、18.8），运行全部基准（STEP 5）。
5. 更新 `deploy.ps1`、USAGE.md、CLAUDE.md。
