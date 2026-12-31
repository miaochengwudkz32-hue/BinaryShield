# Module 4A — .NET 8 IL 虚拟化（方法体改写为自定义解释器）· 规格文档

> 状态：**STEP 4 功能代码完成（2026-12-20），基准无 FAIL（53 项 PASS，0 FAIL，1 NOT RUN：F03）；D 组于 2026-12-21 用 -RunUi 运行（加入 `<Optimize>` 之前），D01–D04 全部 PASS；2026-12-23 在加入之后重跑，D01–D04 全部 PASS。** D1–D11 已按推荐确认；D12 留空；D13 (b) 已确认，`CompareTo` 排除。STEP 4 的偏离与结果见第 15 节。**已提交；STEP 6 自审完成；STEP 8 DeepSeek 完成，Opus 跳过。** 验证结果见第 14 节。
> 编号 `4A` 已确认（D10）。AsmResolver 已确认（D1）。
> 用途：保护目标方自有的 .NET 8 程序。不做反调试、反篡改、反检测（同 Module 3A §1）。

## 0. 两点先说清楚

1. **这是 IL 虚拟化（virtualization），不是"AOT 的逆过程"。** AOT 把 IL 编译成本机代码。本模块做的是：把 IL 方法体替换为本模块自定义的字节码，再由一个 C# 写的解释器执行。业内通常叫"VM 保护"或"IL 虚拟化"。
2. **这是混淆，不是加密，也不是 DRM。** 解释器、字节码和解码所需的密钥都随发布物交付，因此可以被分析。公开工具 OldRod（GPL-3.0，`Washi1337/OldRod`）已能反虚拟化 KoiVM 风格的 VM。交付给目标方时只能说"提高逆向成本"，不能说"无法破解"。

## 1. 目标与范围

**目标**：读取一个 .NET 8 托管程序集，把白名单中的方法体替换为"调用解释器的桩（stub）"。原 IL 被转换为本模块定义的字节码；解释器（`BsVm.Runtime.dll`）执行这些字节码，结果必须与原方法一致。

**做**
- 只处理白名单中的方法（D6）。
- 生成自定义字节码、桩和运行时库。
- 输出报告：每个选中方法是否被改写，未改写的原因。

**不做**
- 不修改输入文件。
- 不支持 .NET Framework（仍走 Module 1C）。
- 第一版不支持 ref、async、迭代器、泛型方法体（第 7 节 D 类）。
- 不做 JIT 或 AOT；运行时只解释。
- 不做反调试、反转储、完整性校验。
- 不接入 `bs.exe`（后续模块决定）。

## 2. 现有方案调研（STEP 3 初步）

依据 CLAUDE.md 的规则"已有合适工具时不自研 IL transformation"，以及全局规则"先查 GitHub"，做了一轮检索（英文与中文关键词，`gh`，2026-12-20）。

| 项目 | 许可证（GitHub 识别） | 最后更新 | 结论 |
|---|---|---|---|
| `yck1509/KoiVM` | GitHub 未识别；README 写 CC0 | 2019-07-19 | 2019 年后无更新，未验证其对 .NET 8 的支持。**仅作设计参考，不复制代码。** |
| `0x25bit/KoiVM-modded`（DarksVM） | GPL-3.0 | 2026-07-30 | GPL，不能并入本项目，不用。 |
| `Washi1337/OldRod` | GPL-3.0 | 2026-11-16 | KoiVM 的**反虚拟化**工具。不用；作为威胁模型依据（§0）。 |
| `AxDSan/Venturi77CallHijacker` | MIT | 2026-05-11 | 针对 KoiVM/EazVM/AgileVM 的 patcher，用途与破解相关。不用。 |
| `cezacs1/DynamicMachine` | 无 | 2025-03-27 | 3★，无许可证，仅供阅读。 |
| 商业保护工具（如 .NET Reactor、Agile.NET） | 闭源 | — | 本次未调研功能、许可与价格。如需比较，另行决定。 |

**结论**：没有找到同时满足"MIT / Apache-2.0 / BSD、支持 .NET 8、仍在维护"的 IL 虚拟化工具。按 CLAUDE.md 的例外规则（2026-11-20 决定：无合适工具时可自研），建议自研（D2）。

**AsmResolver 核实**：MIT；1147★；最后推送 2026-12-20；最新 release v6.1.0（2026-11-06）；README 写明库本身以 .NET 8.0 为目标框架之一，并且单元测试会读取多个 .NET 运行时目标的二进制。**它读取目标方 .NET 8 程序集的实际表现，在 STEP 3 用真实程序集核实。**

## 3. 输入

命令行：

```
module_4a.exe <输入程序集> <vm.json> <输出目录> [--report-only]
```

| 项 | 要求 |
|---|---|
| 输入程序集 | 绝对路径，存在，托管，目标框架为 .NET 8（用 Module 1A 的 `targetFramework` 核对）。只读。 |
| `vm.json` | 显式白名单（D6）。默认无任何条目：没有方法被处理，退出码 65。 |
| 输出目录 | 必须已存在；不得与输入程序集同目录（同目录 → 64）。 |
| `--report-only` | 只做资格检查并写报告，不写 DLL。用于测量目标程序的覆盖率。**退出码（STEP 2 增补）：分析完成即 0；被排除的方法是报告内容，不是错误。规则错误（非 .NET 8、Avalonia 名、白名单选中硬规则排除的类型、`vm.json` 格式错误）仍为 65；输入缺失为 66。** |

`vm.json` 示例：

```json
{
  "schemaVersion": "0.1",
  "methods": [
    { "type": "MyApp.ViewModels.MainViewModel", "method": "Refresh" },
    { "type": "MyApp.Services.*", "method": "Calc*" }
  ]
}
```

`type` 为完整类型名，`method` 为方法名；两者都支持 `*` 和 `?` 通配符。嵌套类型可以写成 1A 的形式（`Outer/Inner`）或 4A 报告里的形式（`Outer+Inner`），两者等价。

**硬规则（`vm.json` 不能覆盖）**
- 命名空间匹配 `^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z` 的类型永远不改写。白名单选中了这些类型 → 退出码 65，不静默忽略。（与 Module 2A、CLAUDE.md 的 Avalonia 规则一致。）
- 程序集名匹配 `^Avalonia(\..*)?$`（即 `Avalonia`、`Avalonia.Controls` 等框架程序集）→ 拒绝，退出码 65。`AvaloniaApp.dll` 不在此列。
- 非 .NET 8、非托管、目标框架不明 → 65。
- `vm.json` 的每条规则都必须至少匹配输入程序集中的一个方法。只要有一条规则匹配不到（例如拼写错误），即使其他规则能匹配，也退出码 65：每条未匹配的规则在标准错误输出一行，不写任何文件（`--report-only` 同样）。（A19 测试。）

## 4. 输出

| 文件 | 内容 |
|---|---|
| `<输出目录>\<程序集名>.dll` | 改写后的程序集。选中方法的方法体换成桩；新增一个指向运行时的 AssemblyRef；新增一个嵌入资源保存字节码。 |
| `<输出目录>\BsVm.Runtime.dll` | 解释器运行时（net8.0，纯托管，无第三方依赖）。 |
| `<输出目录>\vm-report.json` | 每个选中方法的状态与原因码，以及统计数（格式见下）。`--report-only` 时只有此文件。 |
| `<输出目录>\<程序集名>.runtimeconfig.json`、`<程序集名>.deps.json` | 从输入目录复制（STEP 2 增补）。`deps.json` 增加一条 `BsVm.Runtime` 条目：有 deps.json 时宿主只探测列出的程序集，缺它则运行失败（A15、A17 测试）。 |

退出码：

| 码 | 含义 |
|---|---|
| 0 | 成功，所有选中方法均已改写 |
| 64 | 参数错误，或输入与输出目录相同 |
| 65 | 输入或规则被拒：非 .NET 8、Avalonia 程序集名、白名单选中硬规则排除的类型、任一选中方法不合格、`vm.json` 格式错误 |
| 66 | 输入或 `vm.json` 不存在 |
| 70 | 内部错误（包括第 5 节第 8 步的重读校验失败） |
| 73 | 输出目录不存在，或目标文件已存在（**不覆盖**，与 Module 3A 一致） |

第一版没有"部分跳过"模式（D8）。

**vm-report.json 格式（STEP 2 增补）**

```json
{
  "methods": [
    { "type": "Fixture.Scenarios", "method": "Consts", "status": "rewritten", "reason": null },
    { "type": "Fixture.Excluded", "method": "AddrLock", "status": "excluded", "reason": "ADDR" }
  ],
  "summary": { "selected": 45, "rewritten": 29, "eligible": 0, "excluded": 16 }
}
```

- `status`：`rewritten`（已改写，普通运行）、`eligible`（合格，仅 `--report-only` 时出现）、`excluded`（不合格，`reason` 为第 7 节的原因码）。
- `summary` 的数与 `methods` 一致：`selected` = 行数，`rewritten + eligible + excluded = selected`。
- 退出码 65 时不写任何文件，包括报告。要看原因，用 `--report-only`。（A07、A08、C01 测试。）

## 5. 处理步骤

1. 检查参数与路径（64 / 66）。计算输入的 SHA-256，供第 8 步使用。
2. 解析 `vm.json`，用 `System.Text.Json`（.NET 8 框架自带，不是新依赖）。格式错 → 65。
3. 用 AsmResolver 只读打开输入。检查 .NET 8、托管、程序集名（第 3 节）。
4. 按白名单展开方法集合。命中硬规则排除的 → 65。
5. 对每个选中方法做资格检查（第 7 节 D 类）。**任何一个不合格 → 65，列出全部不合格项，不写任何文件。**
6. 对合格方法生成字节码（第 8 节）与桩 IL。
7. 写改写副本：替换方法体，新增 AssemblyRef 与嵌入资源。方法签名、特性、参数元数据、方法标志保持不变。复制 `BsVm.Runtime.dll`。
8. 重读输出并校验。参考 Module 1C 的教训：重新编码会改变 IL 字节，所以比较**归一化后的指令序列**，不比较原始字节。
   - 每个选中方法的方法体只含桩；
   - 未选中的方法，归一化指令序列与输入相同；
   - 资源中每个 blob 的 SHA-256 与报告一致；
   - 输入的 SHA-256 不变。
9. 写 `vm-report.json`（先写临时文件，再替换，与 1B、1C 一致）。

## 6. 在管线中的位置

```
1A（读取 targetFramework）→ 2A（Obfuscar 配置）→ Obfuscar 运行 → 4A（最后一步）
```

**4A 必须最后运行。** 字节码与引用表保存的是元数据 token，必须对应最终程序集。4A 之后不得再用任何改写工具（Obfuscar、重命名等），否则 token 失效。这一点列为 D7。

## 7. IL 操作码的处理分类

以下按**第一版是否支持**划分。"排除"指：该方法整体不改写，报告写明原因码。

### A 类：直接映射（第一版支持）

| IL | 说明 |
|---|---|
| `ldc.*`、`ldnull`、`dup`、`pop`、`nop` | 常量与栈操作 |
| `ldloc`、`stloc`、`ldarg`、`starg` | 局部与参数。值类型实例方法整体排除（见 D 类 `VT`）。 |
| `add`、`sub`、`mul`、`div`、`rem`（含 `.un`）、`and`、`or`、`xor`、`not`、`neg`、`shl`、`shr`（含 `.un`） | 算术与位运算。整数除零、溢出必须抛出与原程序相同的异常类型。 |
| `ceq`、`cgt`、`cgt.un`、`clt`、`clt.un` | 比较。浮点 NaN 的 `.un` 语义必须与 CLR 一致。 |
| `conv.*`、`conv.*.ovf*` | 转换。`conv.r4` 必须截断到 float32 精度。 |
| `ckfinite` | 浮点有限性检查。 |
| `br*`、`b<cond>`、`switch`、`ret` | 控制流。分支目标用指令序号（第 8 节）。 |

### B 类：需要元数据解析（第一版支持）

| IL | 说明 |
|---|---|
| `call`、`callvirt`、`newobj` | 目标是 MethodRef / MethodSpec，用 `Module.ResolveMethod(token)` 解析一次并缓存。**调用点用 DynamicMethod 生成委托**，保留 `call` 与 `callvirt` 的区别，并且异常不被 `TargetInvocationException` 包装（具体行为 STEP 3 核实）。 |
| `ldfld`、`stfld`、`ldsfld`、`stsfld` | 字段访问器按需生成并缓存。**实例为 null 时必须抛 `NullReferenceException`**，不能让反射抛别的异常。 |
| `ldstr` | 字面量存入引用表。运行时返回 interned 实例，保持 `ReferenceEquals` 语义。 |
| `ldtoken` | 类型、字段、方法句柄。**必须支持 `ldtoken <field>` + `RuntimeHelpers.InitializeArray`**，这是 C# 数组初始化器的标准写法。 |
| `newarr`、`ldelem.*`、`stelem.*`、`ldlen`、`box`、`unbox`、`unbox.any`、`castclass`、`isinst` | 类型通过类型表解析。`castclass` / `isinst` 行为与 CLR 一致。 |
| `ldftn` + `newobj`（委托构造）、`ldvirtftn` | 只支持**委托构造的标准模式**（lambda、事件处理器）。其他 `ldftn` 用法排除。 |
| `throw`、`rethrow` | 保持异常类型。`rethrow` 需要保存当前异常。 |

### C 类：异常区域（第一版部分支持）

| IL | 说明 |
|---|---|
| `try/catch`、`try/finally`、`leave`、`endfinally` | 支持。解释器按异常表查找处理器，执行 `finally` 链。 |
| `try/filter`、`try/fault` | **排除**。filter 的第一遍（过滤）语义与"捕获后重新抛出"不同，第一版不模拟。 |

### D 类：第一版排除（方法整体不改写）

| 原因码 | 涉及的 IL | 原因 |
|---|---|---|
| `ADDR` 取地址 | `ldloca`、`ldarga`、`ldflda`、`ldsflda`、`ldelema`；`ref` / `out` 参数；`ref` 返回值 | 托管指针不能保存在解释器的堆对象中。**注意：`lock` 语句生成 `ldloca`（`lockTaken`），`default(T)` 与值类型调方法也常用取址，排除面可能很大，需测量（第 11 节 F）。** **STEP 2 增补：C# 的字符串拼接与 `x.ToString()` 作用于值类型局部变量时，编译为 `ldloca` 加实例调用；`foreach` 遍历结构体枚举器（如 `List<T>`）通常也会生成 `ldloca`（**未测，STEP 3 核实**）。前一条已由夹具 IL 确认；两者若成立，都会排除方法，影响面大，见 D13。** |
| `PTR` 指针 | `ldind.*`、`stind.*`、`localloc`、`cpblk`、`initblk`、`calli`、`jmp` | 非托管内存与间接调用。 |
| `VT` 值类型 | `constrained.`、`initobj`、`mkrefany`、`refanyval`、`refanytype`；值类型的实例方法 | 需要地址。 |
| `GEN` 泛型 | 方法体引用 `!0` / `!!0`；declaring type 为泛型类型 | 需要泛型上下文。**调用泛型方法（MethodSpec）是支持的，不在此列。** |
| `ASYNC` | `async` 方法的入口（把状态机以 `ref` 交给 builder）；状态机的 `MoveNext` | 使用 `ref` 结构体与字段地址。**Avalonia 客户端代码中 async 较多，覆盖率影响需测量。** |
| `ITER` 迭代器 | `yield` 生成的状态机 | 第一版保守排除，STEP 3 再评估。 |
| `CCTOR` | 静态构造函数 `.cctor` | 触发时机敏感（beforefieldinit 语义），第一版排除。 |
| `NATIVE` 原生边界 | P/Invoke、`extern`、`InternalCall`、`UnmanagedCallersOnly`、无方法体（抽象、接口） | 没有 IL 方法体，或由原生侧调用。 |
| `PREFIX` 前缀 | `no.`（排除）；`tail.`（忽略，见第 12 节）；`unaligned.`、`volatile.`（按普通指令处理） | — |
| `ARGS` | `arglist`、变参 | 不支持。 |
| `EH` 异常过滤器 | `catch ... when` 的 filter 块；`fault` 处理程序 | 第一版不支持（STEP 2 增补）。C# 只为 `catch when` 生成 filter。夹具 `Fixture.Excluded.EhFilter` 覆盖 filter（原因码 EH）；`fault` 没有 C# 写法，未测（第 12 节）。 |
| `CGEN` 编译器生成 | 类型或其外层类型带 `CompilerGeneratedAttribute` 的所有方法（C# 编译器生成的 `<>c` 闭包、显示类、状态机等） | 不是用户写的代码（2026-12-30 增补，见第 15.8 节）。Obfuscar 改名后该属性仍保留，保护后的程序也能识别。 |
| `XAML` XAML 生成 | 方法体引用 `CompiledAvaloniaXaml.*` 或 `Avalonia.Markup.Xaml.XamlIl.Runtime.*` 的类型或成员（例如 `!XamlIlPopulate`、`!XamlIlPopulateTrampoline`），以及嵌套在这类 XAML 类中的类型的方法（例如 `DynamicSetters_N`） | XAML 编译器在构建时生成，不是用户写的代码（2026-12-30 增补，见第 15.8 节）。这两个命名空间不被 Obfuscar 改名（SkipNamespace 规则）。字段引用不检查（已知限制）。 |

实例构造函数 `.ctor` 第一版允许，由 STEP 2 的测试确认。

## 8. 自定义指令集定义

### 8.1 执行模型

- **基于栈的解释器**：求值栈、局部数组、参数数组、异常表。每次方法调用建立一个帧。
- **栈槽带类型标签**：`I4`、`I8`、`R4`、`R8`、`NATIVE`、`OBJ`、`VALUE`（装箱的值类型）。标签决定算术语义（例如 `add` 在 I4 与 I8 上的溢出行为不同）。
- **不做完整的类型验证**：输入 IL 已由编译器生成，类型正确。改写器只做**栈深度分析**，保证每个基本块入口的栈深一致；不一致则拒绝（65）。
- **值类型的值**以装箱对象保存在栈上；**取址不支持**（D 类 `ADDR`、`VT`）。
- **引用表**的首次解析必须线程安全（加锁或 `Lazy<T>`）。
- **调用深度**：每次 VM 调用占用多层 .NET 栈帧（解释循环加调用点委托）。深递归可能先耗尽栈，需测量最大深度。

### 8.2 字节码 blob 格式

每个选中方法一个 blob。所有 blob 放在程序集的**一个**嵌入资源中，按方法 ID 索引。

```
表头：
  magic "BSVM" | 格式版本 | 方法 ID | 最大栈深 | 局部数 | 参数数
  返回类型标签 | 操作码置换表（由种子生成） | 引用表偏移 | 异常表偏移
  指令流长度 | blob 的 SHA-256
引用表：{ kind: field | method | type | string | token, metadataToken }
        字符串内容做 XOR 编码（密钥在运行时可得，只挡静态搜索）
指令流：每条 = 1 字节操作码（经置换表映射）+ 变长整数（LEB128）操作数
分支目标：指令序号（不是字节偏移），便于改写器修补
异常表：{ tryStart, tryEnd, handlerStart, handlerEnd, kind: catch | finally, catchTypeRef }
```

运行时遇到**未知格式版本**或 **SHA-256 不符**，直接拒绝执行（fail closed），抛出异常。

**token 的稳定性（STEP 3 实测）**：AsmResolver 写回时，`MemberRef`、`TypeRef`、`StandAloneSig` 的 token 会改变；8/57 个 Avalonia DLL 的 `MethodDef` 行序也会改变（这 8 个都含 `CompiledAvaloniaXaml`）。因此 blob 中的引用 token 必须取自**最终写出的**程序集。写两次结果稳定（已测）。加入新引用与新资源后是否稳定，未测（STEP 4 第一项）。

### 8.3 操作码族

约 70–90 个操作码（估计，STEP 4 定稿）。按族定义：每个 IL 指令映射到一个族，变体用操作数或条件码表示。

| 族 | 操作码（示例） |
|---|---|
| 常量与栈 | `PUSH_I4`、`PUSH_I8`、`PUSH_R4`、`PUSH_R8`、`PUSH_NULL`、`PUSH_STR`、`DUP`、`POP` |
| 变量 | `LDLOC`、`STLOC`、`LDARG`、`STARG` |
| 算术与比较 | `ADD`、`SUB`、`MUL`、`DIV`、`REM`、`AND`、`OR`、`XOR`、`NOT`、`NEG`、`SHL`、`SHR`、`CMP`（条件码：eq / gt / lt 等，含 `.un`）、`CONV`（目标类型 + 是否溢出检查） |
| 控制 | `BR`、`BRIF`（条件码）、`SWITCH`、`RET`、`LEAVE`、`END_FINALLY`、`THROW`、`RETHROW` |
| 对象与数组 | `NEWARR`、`LDLEN`、`LDELEM`、`STELEM`、`LDFLD`、`STFLD`、`LDSFLD`、`STSFLD`、`BOX`、`UNBOX`、`UNBOX_ANY`、`CASTCLASS`、`ISINST`、`LDTOKEN` |
| 调用 | `CALL`、`CALLVIRT`、`NEWOBJ`（委托构造时接受 `LDFTN` 的结果）、`LDFTN`、`LDVIRTFTN` |

**定义的唯一来源**：操作码表写在 `src/dotnet/module_4a/Shared/VmOpcodes.cs`。改写器与运行时都引用这一个文件（csproj 中 `Compile Include`），避免两边不一致。

**操作码置换**：每次构建用种子生成置换表，写入 blob 表头。种子不是秘密，置换只增加逆向成本，不是安全边界。

### 8.4 映射示例

IL：

```
ldloc.0
ldc.i4.1
add
stloc.0
```

VM：

```
LDLOC 0
PUSH_I4 1
ADD
STLOC 0
```

### 8.5 桩（stub）

**STEP 4 修订（见第 15.1 节）：** 桩先压入所属类型的句柄，`Execute` 多一个参数。下面的是修订后的形式。

被改写的方法体替换为（概念上）：

```
ldtoken     <声明类型>          // STEP 4 增补：RuntimeTypeHandle，用于找到该程序集的嵌入资源
ldc.i4      <方法 ID>
ldc.i4      <参数数（实例方法再 +1 表示 this）>
newarr      object              // 参数数组
  对每个参数：dup; ldc.i4 i; ldarg i; box T; stelem.ref
call        BsVm.Runtime.Vm.Execute(RuntimeTypeHandle, int32, object[]) : object
unbox.any   <返回类型>          // void 则 pop
ret
```

- 桩只替换方法体。方法签名、特性、参数元数据、方法标志保持不变。
- 异常：`Execute` 内部用 `ExceptionDispatchInfo` 重新抛出原异常，保持**类型与消息**；堆栈追踪会改变（第 12 节）。
- 每次调用都要装箱参数、分配数组，**性能代价大**。这也是 D6 默认不选热路径的原因。

**被拒绝的方法（STEP 2 增补）**：blob 的版本不认识、哈希不符或结构错误时，运行时在该方法入口抛出 `BsVm.Runtime.VmRefusedException`，不执行任何指令（失败即关闭）。异常经第 8.5 节的桩向上传递。

## 9. 决定点（请逐条确认）

| 编号 | 问题 | 推荐 | 理由 |
|---|---|---|---|
| D1 | 库：AsmResolver（你指定）还是 dnlib（已锁定） | **AsmResolver** | 你指定；MIT；仍在维护（2026-12-20 推送，v6.1.0）。代价：项目里有两个 IL 库，需更新 `dependencies.md`（CLAUDE.md 规则 10）。dnlib 也能写回，但**本项目尚未验证过写回**；若只想避免第二个库，可改用 dnlib。 |
| D2 | 自研还是复用 | **自研**，借鉴 KoiVM 的设计思路，不复制代码 | 第 2 节未找到合适工具，按 2026-11-20 的例外规则可自研。**这是 CLAUDE.md "不自研 IL transformation" 的范围决定，需要你确认。** |
| D3 | 目标框架 | **仅 .NET 8** | 与 Module 2A 一致；.NET Framework 继续走 1C。 |
| D4 | 运行时形式 | **独立 `BsVm.Runtime.dll`** | 便于单独测试。代价：多一个要交付的文件。注入同一程序集更难测试，不推荐。 |
| D5 | 改写器的宿主 | **.NET 8**（`dotnet build`，NuGet 版本锁定，记录 SHA-512） | AsmResolver 由多个程序集组成（具体清单 STEP 3 核实），csc 手工复制 DLL 不可靠；1A 的 dnlib 只有一个 DLL。`dotnet` SDK 9.0.320 已安装，可构建 net8.0。NuGet 只在构建时使用。 |
| D6 | 选择方法的方式 | **显式白名单，默认空** | 避免整体拖慢热路径（渲染、布局、绑定转换器）和破坏 Avalonia 相关代码。全选只用于 `--report-only` 测量。 |
| D7 | 管线位置 | **4A 最后运行** | 元数据 token 必须与最终程序集一致；之后不再改写。 |
| D8 | 选中方法不合格时 | **整批失败（65）** | 静默跳过 = 以为受保护，实际没有。需要部分跳过时再加参数。 |
| D9 | 第一版指令范围 | **按第 7 节 A、B、C 类支持，D 类排除** | 覆盖率必须用目标程序（或 ComplexDemo）测量后再调整。 |
| D10 | 模块编号与交付版本 | **`module_4a`；在 CLAUDE.md 交付计划中新增 v0.4 行** | 当前交付计划没有这一项。也可并入 v1.0，需你定。 |
| D11 | Avalonia 硬规则 | **沿用 2A 的正则；`vm.json` 不能覆盖** | CLAUDE.md 规则。 |
| D12 | 性能验收阈值 | **待定（留空）** | 没有阈值无法判定"UI 流畅"，需要你或目标方给出，例如允许的帧时间上升幅度。STEP 2 中 E 组只输出 INFO，直到给出 `-PerfMaxRatio`。 |
| D13 | 值类型的取址调用（STEP 2 发现） | **已确认 (b)** | 这是覆盖率的主要风险。(a) 保持现规则：字符串拼接、`x.ToString()`、`foreach` 遍历结构体枚举器都会排除方法，目标程序的覆盖率可能很低，先用 F 组测量再决定。(b) 增加窄规则：`ldloca`、`ldarga`、`ldflda`、`ldsflda`、`ldelema` 紧跟对基元类型（`int`、`long`、`uint`、`bool`、`float`、`double` 等）的无副作用实例方法（`ToString`、`GetHashCode`、`Equals`、`CompareTo`）时，改写为按值调用，语义不变，因为这些方法不保存也不修改地址。(b) 需在 STEP 3 核实，写入第 7 节后再进入 STEP 4；基准需为其补充夹具。STEP 2 的夹具为避开此问题改用 `Helpers.S(...)`（按值传参），因此基准目前不测这条路径。**确认范围（STEP 3 核对）**：只含 `ToString()`、`GetHashCode()`、`Equals(object)` 三个 Object 虚方法在基元类型上的调用；装箱后的结果与直接调用一致（0 处不一致）。`CompareTo(int)`、`Equals(int)` 等非虚重载装箱后不能直接调用，仍按 ADDR 排除。**用户已确认（2026-12-20，STEP 4 前）：`CompareTo` 排除，不加入。** 实现状态：STEP 4 已实现并通过基准 I 组（见第 15.4 节）。 |

## 10. Avalonia 兼容风险

| 风险 | 说明 | 第一版处理 | 验证（第 11 节） |
|---|---|---|---|
| 编译后 XAML 与绑定 | `CompiledAvaloniaXaml.*` 使用大量取址、泛型、`ldtoken` | 硬规则排除，不可覆盖 | A |
| 框架程序集误入 | 框架 DLL 不是目标方代码，改写会破坏加载 | 拒绝 `Avalonia*` 程序集名（65） | A |
| async 与迭代器 | UI 代码中 async 常见；状态机使用 ref 与字段地址 | D 类排除，覆盖率下降 | F |
| `lock` 与 `default(T)` 的取址 | 生成 `ldloca` | D 类排除，可能排除较多方法 | F |
| 委托与事件 | lambda 与事件处理器是 Avalonia 常见模式（`ldftn` + `newobj`） | B 类支持标准模式 | D |
| 按名字的反射 | Avalonia 按名字访问属性、`x:Name` 字段 | 不改签名、属性、字段名 | D |
| 改名顺序 | VM 若在改名之前运行，token 或名字会不一致 | D7：VM 最后运行 | B |
| 热路径性能 | `Measure`、`Arrange`、`Render`、转换器、指针事件每帧调用；每次调用装箱 | D6 默认不选；帧时间测量 | E（阈值 D12） |
| 异常堆栈与类型 | 重新抛出会改变堆栈；filter 语义不同 | 保持类型与消息；不支持 filter | B |
| 反射 Invoke 包装异常 | `TargetInvocationException` 会改变异常类型 | 调用点用 DynamicMethod，不用 `MethodInfo.Invoke`（STEP 3 核实） | B |
| 递归深度 | 每次 VM 调用占用多层 .NET 栈帧；`tail.` 被忽略 | 测量最大深度，记为限制 | B（深递归用例） |
| 回调进入原生代码 | `UnmanagedCallersOnly`、函数指针、SkiaSharp 回调 | 排除 `UnmanagedCallersOnly`；普通委托回调可改写 | D（SkiaSharp 渲染） |
| 静态构造顺序 | `.cctor` 排除；字段访问器可能改变初始化时机 | `.cctor` 排除；测试触发顺序 | B |
| 杀毒误报 | VM 化的程序集可能被启发式规则标记。2026-11-05 的一个目标程序 DLL 曾被 Defender 标记（未证实是误报） | 交付前本机 Defender 扫描，并告知目标方（同 3A） | H |
| Linux | 运行时纯托管；但 Linux 上已有未解决的 wheel 计数抖动（2026-11-12） | 用 ComplexDemo（无 wheel 检查）在 Linux 运行 | D |

## 11. 测试计划（STEP 2，已写）

脚本：`tests/benchmarks/test_module_4a.ps1`。夹具：`tests/benchmarks/module_4a_fixture/`（`Fixture/` 为 .NET 8 程序；`golden_output.txt` 为复核过的原版输出；`negative/passthrough.cs` 为阴性对照，只复制文件，用来证明检查会失败；`fxlib/` 为 .NET Framework 库）。退出码：0 无 FAIL 且无 NOT RUN；1 有 FAIL；3 无 FAIL 但有 NOT RUN。INFO 不影响退出码。`-RunUi` 运行 D 组，会移动鼠标，运行期间不要碰鼠标。未给 `-PerfMaxRatio` 时 E 组只输出 INFO（D12）。

- **G0 夹具**：.NET 8 控制台程序，每个 A/B/C 类操作码族至少一个方法，期望输出固定。
- **A 契约**：退出码；报告内容；硬规则排除；拒绝 Avalonia 程序集名；输入 SHA-256 不变；输出已存在 → 73；未选中方法的归一化指令序列不变。
- **B 语义（差分测试）**：原版与改写版输出一致。覆盖：整数溢出与除零的异常类型、空引用异常、`ldstr` 引用相等、`try/finally` 与 `leave`、lambda 与事件委托、`InitializeArray`、装箱与拆箱、泛型类中的非泛型方法、调用泛型方法、深递归。
- **C 负面**：不合格方法 → 65 且不写 DLL；篡改 blob → 运行时拒绝执行。
- **D Avalonia**：`tests/dotnet8_complex`（ComplexDemo，23 项 UI 检查）选中若干典型方法（ViewModel 命令、转换器、事件处理）。Windows 与 Linux 运行。
- **E 性能**：选中方法的执行时间与帧时间，对比原版。阈值见 D12。
- **F 覆盖率报告**：在目标程序（或 ComplexDemo）上统计 D 类各原因码的方法数。**这是判断第一版是否可用的关键数据。**
- **G 静态检查**（STEP 2 修订）：G01 检查 blob 存在（`BSVM`），且字面量的 ASCII 形式不出现在任何受保护的 DLL 中。UTF-16 形式不检查，因为 .NET 的字符串堆总是 UTF-16，普通构建也有（见第 12 节）。G02 报告 UTF-16 残留（INFO）。
- **H 杀毒**：输出用本机 Defender 扫描（`MpCmdRun.exe`，同 3A），不上传第三方。

## 12. 已知限制与后续候选

- **混淆，不是加密**（§0）。解释器与密钥都在发布物中。
- 字符串 XOR 编码只挡静态搜索，与 2026-11-14 的演示结论相同。
- 第一版排除较多（D 类）。受保护方法的比例可能很低，**需要用覆盖率报告向目标方说明。**
- 调用深度与性能：未测量，不做数字承诺。
- `tail.` 被忽略：尾递归可能栈溢出。
- 堆栈追踪会改变。
- 第二版候选（第一版不做）：对只在调用期间有效的 `ref` 参数做复制进 / 复制出（copy-in/copy-out）。**不能用于 `Interlocked` 等需要原子性的字段取址。**
- 不处理 native 代码（Module 3A 的范围）。
- 目标程序尚未到手，其完整目录未收到，覆盖率在此之前只能用 ComplexDemo 估计。
- **#US 残留（STEP 3 实测，更正）**：AsmResolver 写回时只保留仍被引用的用户字符串。只被改写方法引用的字面量会从 #US 消失。残留只来自仍被未选中方法引用的字面量：夹具的 `STR_ALPHA_7731` 同时被未选中的 `Helpers.LiteralAgain()` 引用，所以 G02 会在受保护输出中报告残留。这是选择性保护的固有限制：未选中方法里的字符串仍是明文（IL 与 #US）。**更正**：此前写的"改写后仍有副本（G02 测得）"不对。G02 只在直通副本上测过，改写输出尚未产生。字符串 XOR 编码只保护 blob 中的副本。
- `no.` 前缀与 `fault` 处理程序：C# 不生成，夹具未覆盖，未测。
- 值类型取址（D13 (b)）：夹具只用不触发 ADDR 的写法（`Helpers.S`），因此基准不测 (b) 的 `ToString` 路径。补充夹具是 STEP 4 之前的工作。

## 13. 下一步（等待确认）

1. D13 已确认为 (b)（`CompareTo` 的范围待你确认）。D12 仍留空。
2. STEP 2 基准已确认。当时结果：G0 全部 PASS（12 项）；A–H 为 NOT RUN（模块未实现，退出码 3）；阴性对照（直通工具）有 26 项 FAIL，G01 在内。
3. STEP 3 已完成（第 14 节）。覆盖率测量仍需目标程序，未做。
4. 更新 `dependencies.md`（AsmResolver、`System.Text.Json` 说明）与 `CLAUDE.md`（Locked Dependencies、交付计划）需你确认后再改。

## 14. STEP 3 验证结果（2026-12-20）

研究代码在 scratchpad（`asmres_probe`，不在仓库）。AsmResolver 版本 6.1.0（NuGet，MIT）。

### 14.1 AsmResolver 在 .NET 8 程序集上（已测）

| 项 | 结果 |
|---|---|
| 夹具 `Fixture.dll`（.NET 8） | TargetFramework `.NETCoreApp,Version=v8.0`；读写后结构相同（27 类型、148 方法、145 方法体）；重写后的程序集运行输出与 golden 42 行逐行相同 |
| Avalonia 11.1.0-beta1 / 11.2.6 / 11.3.999 的 `lib/net8.0`，共 57 个托管 DLL | 全部读写成功，结构相同。TFM：51 个 `.NETCoreApp,Version=v8.0`；3 个 `.NETStandard,Version=v2.0`（Avalonia.MicroCom）；3 个无 `TargetFrameworkAttribute`（Avalonia.dll 门面） |
| 指令级对比（按类型名 + 方法名配对，80,476 个方法体） | 36,501 字节相同；43,975 只在 token 操作数上不同；其它操作码或操作数差异 0；指令布局差异 0 |
| 写回时的 token 变化（夹具） | `MemberRef`（0x0A）254 处、`TypeRef`（0x01）35 处、`StandAloneSig`（0x11）1 处改变；字符串（0x70）、Field、MethodSpec、TypeDef 未变。另有 2 处高字节为 0x00 的操作数未查明，不影响上述结论 |
| 写回时的 `MethodDef` 行序 | 57 个 Avalonia DLL 中 8 个改变，全部含 `CompiledAvaloniaXaml` 字符串，其余 49 个不变 |
| 写两次 | 第二次写入后 token 与行序稳定（Avalonia.Themes.Simple 已测） |
| 未测 | 加入新 `MemberRef` 或新资源后，两遍法是否稳定；跨程序集的完整运行（只测了结构与夹具的运行） |

### 14.2 DynamicMethod 调用点的异常行为（已测，同程序集）

| 情况 | 结果 |
|---|---|
| DynamicMethod 用 `call` 调用会抛异常的方法 | 异常类型与消息原样保留，不包装 |
| 同上，目标为 private 方法（`skipVisibility = true`） | 原样保留 |
| `MethodInfo.Invoke`、`Delegate.DynamicInvoke` | 包装为 `TargetInvocationException`，原异常在 `InnerException` |
| IL 指令本身抛出（`div`、`add.ovf`、`ldfld`/`callvirt` 于 null、`ldelem` 越界、`castclass`、`throw`） | 类型与消息与 C# 等价写法完全相同 |
| 静态构造函数抛异常 | `TypeInitializationException`，内层异常保留，与 C# 相同 |
| `ExceptionDispatchInfo` 重抛 | 类型与消息保留 |
| `callvirt` 虚分派、`MakeGenericMethod`、`ResolveMethod`（MethodSpec token 与 MethodDef token） | 正确 |

**结论**：`BsVm.Runtime` 的调用点必须用 DynamicMethod 直接调用（或 `call` 指令），不能用反射 `Invoke`，否则异常被包装。
**未测**：堆栈追踪；跨程序集的 `skipVisibility`（文档规定跳过可见性检查，但本次只测了同一程序集）；解释器对 IL `catch` 类型的匹配；每个调用点的 JIT 开销。

### 14.3 #US 残留（已测）

- 只被改写方法引用的字面量：写回后从 #US 消失（UTF-16 出现次数 1 → 0）。对照组（不改动、只写回）保留（1）。
- 仍被未选中方法引用的字面量：保留（1）。
- 结论：残留来自仍被引用的字面量，写回本身不保留死条目。选择性保护下，未选中方法的字符串仍是明文。
- 更正：第 12 节此前的说法已修正。

### 14.4 D13 (b) 的前提（已测）

- 12 个基元类型（`bool`、`char`、`sbyte` … `double`，含 NaN、-0.0、极值）：`x.ToString()`、`x.GetHashCode()`、`x.Equals((object)x)` 与装箱后调用的结果全部一致（0 处不一致）。
- 范围未包含 `CompareTo(int)`、`Equals(int)` 与 `ToString(IFormatProvider)`：它们非虚或带参，装箱后不能直接调用。

### 14.5 需要你决定的事

1. **D13 范围**：是否接受 `ToString`、`GetHashCode`、`Equals(object)`，并把 `CompareTo` 留在 ADDR 排除中。
2. **blob 的引用方式**（STEP 4 前必须定）：
   - (i) 存 token，两遍法（先写、读回、按最终 token 再写）；快，但依赖写回后的 token 稳定性，需先验证加入引用后的稳定性。
   - (ii) 存"类型全名 + 成员名 + 签名"，运行时反射解析；不依赖 token，但慢，且每个调用点要多一次解析（可缓存）。
   - 推荐 (i)，并在运行时用成员名与签名做校验。

## 15. STEP 4 结果（2026-12-20）

### 15.1 相对第 8 节的偏离（每条都是为了让实现能跑）
- **`Execute` 多一个参数**：签名为 `Execute(RuntimeTypeHandle, int32, object[])`，桩先 `ldtoken <声明类型>`。原因：运行时要从所属程序集读取嵌入资源 `BsVm.Blobs.bin`，只有类型句柄能指向它。第 8.5 节已修订。
- **blob 增加参数类型引用块**：入口时按类型转换参数。原因：`ref` 类参数可能持有装箱后的基元值，不转换会类型不符。
- **引用表第 0 项固定为返回类型**（`void` 时为 `System.Void`）；header[15] = 1 表示有返回值。
- **引用 token 用两遍法**：pass 1 写占位 token 0，从输出中读出持有类型 `BsVmRefs`（方法 `Refs`，每个引用一条 `ldtoken; pop`）的 token，pass 2 用这些 token 写最终输出。`Verify` 检查 holder 的 token 与 blob 内的引用 token 一致。两遍法成立的前提：blob 内 token 为定长 U32，改变 token 值不改变元数据布局。
- **名字引用的检查**：运行时按名字与参数个数（泛型参数个数）确认引用，不比较完整签名。这是有意的简化，依据是 token 已在改写时确定，名字检查只用于发现损坏。

### 15.2 原因码与 IL 映射
- 新增原因码 `OP`（不支持的操作码）与 `STACK`（栈深不一致）；`PREFIX` 用于 `no.` 前缀。优先级：NATIVE > CCTOR > GEN > ARGS > ASYNC > ITER > ADDR > PTR > EH > VT > PREFIX > OP > STACK > CGEN > XAML（2026-12-30 增补，两者最低）。
- `ldftn` / `ldvirtftn` 只在委托构造模式下允许（紧跟 `newobj`，构造函数为 `(object, native int)`），否则 PTR。
- `unbox T; ldobj T` 合并为 `unbox.any T`。`tail.`、`unaligned.`、`volatile.`、`readonly.` 前缀丢弃，并把跳转索引映射到下一条指令。
- `conv.r.un` 是无符号转换，不是 `.un` 后缀；`conv.ovf.X.un` 才有后缀（STEP 4 基准 G0 时发现的错误，已修）。

### 15.3 其它实现决定
- 字符串表：XOR 密钥由 seed 与绝对字节位置派生（`VmFormat.XorKey`）。
- 异常处理：catch 栈改为按子句的 `HandlerExc` 数组；finally 经嵌套 `Run` 执行；`leave` 穿过 finally 时，若某个 finally 抛出，从其后的子句继续搜索。`rethrow` 使用覆盖当前指令的第一个 catch 子句的异常。
- `castclass` 失败的消息与 CLR 一致（`Unable to cast object of type 'X' to type 'Y'.`）；值类型 `unbox.any` 失败保持 `Specified cast is not valid.`。基准 B01 发现原来的消息不同，已修。
- 输出：`<stem>` 取输入文件名（不是程序集名），因为宿主按文件名找 `<stem>.runtimeconfig.json` 与 `<stem>.deps.json`。`<stem>.deps.json` 加入 `BsVm.Runtime`（type `project`）；`BsVm.Runtime.dll` 由 `module_4a` 复制到输出目录。
- 失败清理：任何一步失败（包括第 8 步校验），本次写出的文件全部删除，退出 70。

### 15.4 D13 窄规则（用户确认范围后实现）
- **范围**：`ldloca`、`ldarga`、`ldflda`、`ldsflda`、`ldelema` 紧跟对 12 个基元类型之一的 `ToString()`、`GetHashCode()` 或 `Equals(object)` 调用。接受的形式：`addr; call`；`addr; push; call Equals`；`addr; push; box; call Equals`。`push` 限于单条指令（`ldc.*`、`ldloc*`、`ldarg*`、`ldnull`、`ldstr`）。
- **改写**：地址指令换成同一位置的值加载（`ldloc`、`ldarg`、`ldfld`、`ldsfld`、`ldelem T`），紧跟 `box <基元类型>`，调用换成 `callvirt Object::<同名方法>`。栈效果不变。
- **仍为 ADDR**：`CompareTo`、`Equals(int)` 等非虚重载；参数为多指令表达式（例如 `(object)(a + 2)`）的调用；`ldelema` 元素类型与调用类型不同的情形。
- **夹具**：`tests/benchmarks/module_4a_fixture/Fixture/Primitives.cs`（正例 5 个方法，反例 `CompareOnly`、`EqualsInt`）。基准 I 组：I01–I05。
- **未覆盖**：`ldflda` 作用于结构体实例字段（运行时 `ldfld` 作用于装箱副本，只读，理论上等价，未测）；`foreach` 遍历结构体枚举器（仍未测，见 15.6）。

### 15.5 基准结果（`test_module_4a.ps1`，不带 `-RunUi`，2026-12-20）
- **47 PASS，0 FAIL，5 NOT RUN，2 INFO**。NOT RUN：D01–D04（需 `-RunUi`，会移动鼠标）、F03（目标程序未收到）。INFO：E01（计时）、G02（UTF-16 残留）。脚本退出码 3 是 NOT RUN 造成的，设计如此。
- 脚本改动（都是修正测试本身，判定条件未放宽）：
  1. `$stubOps` 增加 `^ldtoken$`，对应第 8.5 节的修订。
  2. A07–A13 的输出目录由 `Ensure-Dir` 改为 `New-Dir`（每次清空）。原来的目录残留上一次运行的 `Fixture.dll`，工具正确地返回 73（不覆盖），但测试期望 65。
  3. 增加 I 组（D13 窄规则）。
  4. `golden_output.txt` 增加 5 行 `prim-*`（逐行核对过值：例如 `Hashes` 中 `-95L` 的 `GetHashCode` 为 94，`2.5` 为 1074003968）。

### 15.6 已知限制（本步新增或确认）
- **性能**：`HotLoop` 受保护版比原版慢。2026-12-20 两次运行约 170–220 倍（plain 3.4 ms；protected 580–760 ms）；2026-12-21 一次运行约 723 倍。2026-12-21 复查：723 倍的主因是运行时未优化（`BsVm.Runtime.csproj` 没有 `<Optimize>`，默认 Debug 构建使 JIT 采用 MinOpts）。已加入 `<Optimize>true</Optimize>`，同一基准中热循环约 160–180 倍（E01 当次 181.6 倍；plain 1.98 ms，protected 360 ms）。剩余开销在解释器设计：每条 IL 约 8–9 ns，槽位为 32 字节且含对象引用，每次 push/pop 都复制并触发 GC 写屏障。热循环所用的 Ops 常规路径没有装箱或分配；装箱与数组分配发生在每次调用边界。D12 的性能阈值仍为空，本步不设阈值。热路径方法仍不适合保护（D6）。
- **G02**：未改写方法仍引用的字面量，其 UTF-16 副本保留在元数据堆中（第 12 节已知限制）。
- **未运行**：F03（目标程序未收到）。
- **D 组的运行时**：2026-12-21 的 D 组 PASS 是在加入 `<Optimize>true</Optimize>` 之前得到的。2026-12-23 在加入之后重跑（经用户同意，`-RunUi`，0 FAIL，只剩 F03 未运行），D01–D04 全部 PASS。
- **未做**：STEP 8 中的 Claude（Opus）交叉审查（2026-12-21 起暂不做）。STEP 6 自审与 STEP 8 的 DeepSeek 审查已完成。
- **未覆盖**：实例方法带参数时的 `ldarg` 索引（夹具只有无参的实例方法 `InstanceField`，`ArgIndex` 的实例方法分支只被 `this` 覆盖）；跨程序集的 `skipVisibility`；fault 处理器；`no.` 前缀；`foreach` 结构体枚举器；Avalonia 目标程序。
- **两遍法 token 稳定性**：加入新引用与资源后，基准 A15–A17、B 组、I 组都通过，即 pass 2 的 holder token 与 blob 内 token 一致（第 8 步校验同时检查）。
- **Verify 对 TypeSpecification 不检查名字**：`BlobEncoder.NameOf` 与 `Verify.CheckRef` 对 TypeSpecification 都固定返回空串，所以类型规格的名字和泛型参数个数不被检查。Verify 只检查它是否解析为 TypeSpecification、token 是否在持有者集合内。运行时 `Blob.ResolveRef` 对空名字跳过名字比较（`name.Length != 0`），所以 TypeSpecification 在两侧都没有名字检查。风险低（引用由本程序生成，且 token 由两遍法固定），但它是检查上的缺口，记为已知限制。

### 15.7 STEP 6 自审后的修改（ldvirtftn 泛型修复）

- **ldvirtftn 指向泛型方法**（`runtime/Sites.cs`，`ResolveVirtual`）：原实现接口分支用实例化的方法去比较接口映射中的开放定义，误报“未实现”；类分支返回开放的泛型定义，创建委托时失败（`ArgumentException`）。现在两个分支都按泛型定义比较，并用 `MakeGenericMethod` 把选中的实现实例化为同一组类型参数。
- **基准**：`Fixture.Dispatch`（`GenericVirtual`：类覆盖与继承的基类实现；`GenericInterface`：接口方法）；golden 行 `dispatch-virtual: 25`、`dispatch-interface: 28`；I06（两个方法被改写）、I07（protected 输出与 plain 相同）。修复前 I07 失败，修复后通过。
- **其它自审修改**（已按 DeepSeek 摘录与自审逐条核对，多数意见不成立）：异常分发按 CLR 两遍顺序（`runtime/Interp.cs`，`Handle`）；D13 窄规则增加地址类型检查，窗口 (i, call] 内不得有分支目标或 try/handler 边界（`Narrow.cs`）；两遍法引用表按对象身份去重（`Encode.cs`）；Verify 检查每个引用的 token 在输出中可解析，且种类、名字、泛型参数个数一致（`Verify.cs`）；输入已含 `BsVmRefs` 类型或 `BsVm.Blobs.bin` 资源时拒绝（退出码 65，`Program.cs`）。
- **未覆盖**：输入保留名拒绝、D13 的类型与窗口检查没有专门的基准用例（只有正例 I01–I03 与负例 I04–I05 间接覆盖）。Claude Opus 5.5 的交叉审查未做。

### 15.8 生成代码的候选过滤（2026-12-30）

- **问题**：ComplexDemo 的候选名单中，XAML 编译器生成的 7 个成员（`!XamlIlPopulate`、`!XamlIlPopulateTrampoline`、`DynamicSetter_1`）和 C# 编译器生成的 `<>c` 闭包方法都被列为 eligible。保护后 Obfuscar 会改名，2B 的名字规则（`<`、`{`、反引号）识别不了它们，所以过滤放在 4A 的静态检查里。
- **新增原因码**（优先级见第 15.2 节）：
  - `CGEN`：类型或其外层类型带 `CompilerGeneratedAttribute`。改名后该属性仍保留（在旧的保护版上核实过：改名后的类型仍带该属性）。
  - `XAML`：方法体引用 `CompiledAvaloniaXaml.*` 或 `Avalonia.Markup.Xaml.XamlIl.Runtime.*` 的类型或成员；或方法所在类型嵌套在一个 XAML 类中。`XamlClassNames` 先扫描整个模块，找出方法体用到 XAML 运行时的类型。这两个命名空间不被改名（SkipNamespace 规则），所以保护后仍能识别。
- **白名单**：改写模式下，白名单选中的 `CGEN` 或 `XAML` 方法被拒绝：退出码 65，标准错误输出 `(CGEN)` 或 `(XAML)`，不写任何文件。这是行为变化：之前这类方法可以被改写（基准 X02）。
- **2B**：`bs vm-candidates` 的代码不改。它只保留 4A 报告为 eligible 的方法，所以这些成员自动不列入。2B 的名字规则不变。
- **已知限制**：
  1. 嵌套在 XAML 类中的用户类型，其方法也被排除。这是偏保守的误排除，这些方法因此不被虚拟化。
  2. `XAML` 只检查方法体中的类型与成员引用，不检查字段。只访问 XAML 运行时字段的方法不会被识别。
  3. 其它生成器（源生成器、带 `GeneratedCodeAttribute` 的代码）不在本次范围内。
  4. 只在 ComplexDemo（Avalonia 11.0.10，.NET 8）上测过；目标程序未收到。
- **基准**：`test_module_4a.ps1` 的 X01、X02；`test_module_2b_vm.ps1` 的 CV6、CV7（2B 规格第 18.9 节）。
- **基准结果（2026-12-30）**：`test_module_4a.ps1 -RunUi`：PASS 56、FAIL 0、NOT RUN 1（F03，目标程序未收到）、INFO 2，退出码 3（只因 F03）。X01、X02、D01–D04、G0.06–G0.08、F01、A18 通过（X01 的名字比较改为区分大小写后重跑，结果相同）。2B VM 第二次运行（CV3、CV6 的名字比较也改为区分大小写）：V 13/13、CV 7/7、XV 3/3。

### 15.9 状态决定（2026-12-31，用户决定）

- **状态**：功能完成，但按 STEP 5 还不算完成：F03（目标程序上的覆盖率）仍为 NOT RUN。与 `ctor_param_check` 的 D13 一样：保持 NOT RUN，不用替代项冒充通过。`--vm` 默认关闭（2B 规格第 18 节）。
- **覆盖率估计**（ComplexDemo 普通版，`bs vm-candidates`，只读，2026-12-31）：候选 69 个，可保护 42 个（约 61%），排除 27 个（ADDR 17、XAML 7、CCTOR 2、GEN 1）。候选里没有 ASYNC 与 ITER 行。这是候选名单的数字，不是程序的全部方法。普通版的 `<` 开头闭包方法被候选规则跳过，所以没有 CGEN 行；保护版的数字未测。**这只是估计，不能代替 F03。**
- **性能**：热循环约 145–180 倍（见 15.6）。D12 阈值仍为空，等目标程序的要求。不改解释器设计：没有目标方数据，无法判断改动值不值得。
- **交付写法**：“功能完成；F03 与覆盖率未运行；`--vm` 默认关闭；热循环慢约 145–180 倍。”不写“4A 完成”。
- **何时重新评估**：目标程序到手后：(1) 跑 F03 和覆盖率（`--report-only`）；(2) 用目标方的热路径定 D12；(3) 覆盖率很低时，决定是否保留 `--vm`。
