# Module 1A 规格文档 — .NET IL 解析器与命名空间分类器

> 状态：**已确认并实现**（第 1–9 节）。2026-11-20 修订 Avalonia 规则（加入 `CompiledAvaloniaXaml`，见第 5 节），基准 6/6 通过（`tests/benchmarks/test_module_1a.ps1`）。1B 基准回归通过。
> **第 10 节（D4，损坏文件）：2026-12-21 按推荐确认并已实现。** 损坏文件退出码 65（`isManaged: null`）；原生 PE 退出码 0（`isManaged: false`）；无法读取的文件退出码 66。基准 `tests/benchmarks/test_module_1a.ps1` 的 D4 组全部 PASS。
> **第 11 节（嵌套类型，2026-12-23）：已实现。** 嵌套类型的 `namespace` 取最外层类型的命名空间，`skip` 按它判断。基准 `tests/benchmarks/test_module_1a.ps1` 的 N1、N2 通过（修复前两项失败）。
> **第 12 节（PDB 损坏，2026-12-27）：已确认并实现。** 1A 载入时关闭同名 `.pdb` 的读取（`Program.cs` 第 72 行）。基准 `tests/benchmarks/test_module_1a.ps1` 的 P 组修复前为红（P1、P2、P4 失败，P3 通过），修复后全部通过。
> 对应版本：v0.1 · 日期：2026-11-01

---

## 1. 目标（一句话）

读取一个 .NET 4.7 的 `.exe` / `.dll`，把里面所有程序集、类型、方法、字符串字面量（含 IL 偏移）解析成结构化 JSON，并把所有 `Avalonia.` 命名空间标记为 `"skip": true`。

本模块只**读取和分类**，不做任何转换、编码或写回（那是 module_1b / module_1c 的事）。

---

## 2. 输入（Input）

| 项 | 说明 |
|----|------|
| 文件类型 | 单个 .NET 4.7 托管 PE：`.exe` 或 `.dll`（IL 字节码） |
| 传入方式 | 命令行参数：`module_1a <输入文件路径> [输出json路径]` |
| 前置假设 | 文件存在、可读、是合法托管 PE |

**需要稳妥处理的非理想输入：**
- 文件不存在 / 无读取权限
- 不是托管 PE（纯原生 C/C++/Rust 二进制，没有 .NET 元数据）
- 文件损坏或被加壳/加密，dnlib 抛异常
- 多模块程序集（一个 assembly 含多个 module）

---

## 3. 输出（Output）

UTF-8 编码的合法 JSON。建议结构如下（字段名可在确认阶段调整）：

```json
{
  "tool": "BinaryShield",
  "module": "1a",
  "schemaVersion": "0.1",
  "input": {
    "path": "C:/.../MyApp.dll",
    "fileName": "MyApp.dll",
    "sha256": "……",
    "isManaged": true,
    "targetFramework": ".NETFramework,Version=v4.7"
  },
  "assemblies": [
    {
      "fullName": "MyApp, Version=1.0.0.0, Culture=neutral, PublicKeyToken=null",
      "modules": [
        {
          "name": "MyApp.dll",
          "types": [
            {
              "namespace": "MyApp.Utils",
              "name": "Helper",
              "fullName": "MyApp.Utils.Helper",
              "isNested": false,
              "skip": false,
              "methods": [
                {
                  "name": "Encode",
                  "signature": "System.String Encode(System.String)",
                  "hasBody": true,
                  "stringLiterals": [
                    { "value": "secret-prefix", "ilOffset": 12, "opcode": "ldstr" }
                  ]
                }
              ]
            }
          ]
        }
      ]
    }
  ],
  "summary": {
    "typeCount": 0,
    "methodCount": 0,
    "stringLiteralCount": 0,
    "skippedTypeCount": 0
  }
}
```

**字段要点：**
- `skip`：由命名空间规则决定（见第 5 节）。被跳过的类型仍然列在 JSON 里，只是打上标记，后续模块据此绝不对它做转换。
- `ilOffset`：该 `ldstr` 指令在方法体内的 IL 偏移（`Instruction.Offset`）。
- `stringLiterals`：逐条列出，**同一字符串出现多次就记多条**，各带各自偏移。
- `sha256`：记录输入文件哈希，便于后续"运行时完整性校验"模块对账。

---

## 4. 方法（Approach）

锁定库：**dnlib**（唯一的 .NET IL 读写库，README 已锁定）。

1. `ModuleDefMD.Load(path)` 载入模块。
2. 读 `TargetFrameworkAttribute` / 元数据，填 `input` 段。
3. 遍历 `module.GetTypes()`（含嵌套类型）。
4. 每个类型：按第 5 节规则算出 `skip`。
5. 每个方法：
   - 无方法体（abstract / extern / P/Invoke）→ `hasBody: false`，无字符串。
   - 有方法体：遍历 `method.Body.Instructions`，筛 `OpCode == OpCodes.Ldstr`，取操作数（字符串）与 `Instruction.Offset`。
6. 汇总 `summary`，序列化为 JSON 写出。

> **为什么只取 `ldstr`：** IL 层面的字符串字面量就是 `ldstr` 指令的操作数；这是后续"字符串编码"模块真正要替换的目标。资源(resources)/字段初始值里的字符串不在 v0.1 范围，避免误伤。

---

## 5. Avalonia 规则（硬约束）

- 命名空间以 `Avalonia.` 开头 → `skip: true`。
- 命名空间正好等于 `Avalonia`（无点）→ 同样 `skip: true`（建议一并覆盖，见第 7 节待确认项）。
- 命名空间正好等于 `CompiledAvaloniaXaml`，或以 `CompiledAvaloniaXaml.` 开头 → `skip: true`（**2026-11-20 修订**：与 CLAUDE.md 的 Avalonia 规则一致。此前 1A 漏了这一条，而 2A 和 1B 都已排除它）。
- 不应被排除的陷阱：`AvaloniaApp`、`CompiledAvaloniaXamlHelper`、`MyApp.Avalonia` 必须 `skip: false`（只匹配精确名字或点分子命名空间，不做前缀匹配）。
- 被跳过的类型：其方法与字符串**照常列出**，但 `skip: true`；后续任何模块在任何情况下都不得对其做转换。
- 嵌套类型（`Outer/Inner`）：元数据中没有自己的命名空间。按第 11 节取最外层类型的命名空间判断 `skip`（2026-12-23 修复）。
- 大小写：命名空间按**精确大小写**匹配 `Avalonia`（.NET 命名空间区分大小写）。

---

## 6. 边界情况（Edge cases）

| 情况 | 处理 |
|------|------|
| 文件不存在 / 不可读 | 报错并以非 0 退出码退出，不产出 JSON |
| 非托管 PE（原生二进制） | 检测后输出 `isManaged: false` 并友好退出（本模块不处理原生，交给 module_3a/3b） |
| 加壳/加密致 dnlib 抛异常 | 捕获，报告失败原因，非 0 退出 |
| 无方法体的方法 | `hasBody: false`，空字符串列表 |
| 全局命名空间（空命名空间） | `namespace: ""`，`skip: false` |
| 嵌套类型 | `fullName` 含外层类型名，`isNested: true`；`namespace` 为最外层类型的命名空间（第 11 节） |
| `<Module>` 全局类型 | 照常列出 |
| 泛型类型 / 方法 | 列出，`signature` 带泛型信息 |
| 多模块程序集 | 遍历全部 module |
| 重复字符串字面量 | 每次出现各记一条（各自偏移） |
| Unicode / 含特殊字符的字符串 | JSON 正确转义，UTF-8 输出 |
| 超大程序集 | v0.1 允许整体载入内存；若后续有内存压力再优化 |

---

## 7. 需要你确认的技术决策（关键）

1. **实现语言冲突。** README 的"锁定技术栈"写 `Tool language: C` / 编译器 GCC/MinGW，但 **dnlib 是 .NET(C#) 库，无法从 C 直接调用**。仓库目录也把 `src/dotnet/`（托管模块）和 `src/native/`（原生模块）分开了。
   - **我的建议：** `src/dotnet/` 下的模块（含本 1A）用 **C# + .NET 4.7 控制台程序 + dnlib** 实现；`src/native/` 下的 C/C++/Rust 处理模块仍用 C。即"C 是原生侧的语言，托管侧用 C#"。
   - 若确认，需要在 `dependencies.md` 里登记：dnlib 版本、.NET 4.7 SDK、JSON 序列化方式（建议 System.Text.Json 或手写，避免引入未锁定的第三方库）。
   - **这条按 README 的"锁定技术栈不得擅改"要求，必须你拍板。**

2. **输出去向：** 写到 `[输出json路径]` 文件，同时可选打到 stdout？还是只写文件？（建议：默认写文件，加 `--stdout` 可选打印。）

3. **Avalonia 精确匹配：** 命名空间正好是 `Avalonia`（无后续点）是否也算 skip？（我的建议：算，见第 5 节。）

---

## 8. 验收标准（来自 README，全部必须 PASS）

- [ ] 能解析一个测试 `.dll` 而不崩溃
- [ ] 输出至少包含一条字符串字面量
- [ ] 所有 `Avalonia.*` 命名空间的条目 `skip: true`
- [ ] 输出是合法、可解析的 JSON
- [ ] （2026-11-20 新增）所有 `CompiledAvaloniaXaml` 与 `CompiledAvaloniaXaml.*` 的条目 `skip = true`（`tests/test_files/sample_xaml.dll`，由 `sample_xaml_src.cs` 编译）
- [ ] （2026-11-20 新增）陷阱命名空间 `AvaloniaApp`、`CompiledAvaloniaXamlHelper`、`MyApp.Avalonia` 的条目 `skip = false`
- [x] （2026-12-23 新增）嵌套类型：嵌套于 `Avalonia.*` 或 `CompiledAvaloniaXaml` 的条目 `skip = true`，`namespace` 为外层类型的命名空间；嵌套于陷阱命名空间的条目 `skip = false`（`tests/test_files/sample_nested_src.cs`，基准 N1、N2）

---

## 9. 不在本模块范围（Out of scope）

- 任何转换 / 编码 / 混淆（module_1b / 1c）
- 任何写回修改二进制
- 原生二进制（module_3a/3b/3c）
- 运行时完整性校验、节区编码（后续版本）

---

## 10. 损坏文件的处理（D4，2026-12-21 决定，已实现）

> 状态：**已实现**（2026-12-21；同日补充两项检查，见 10.2 (f) 与 10.3 第 2 条）。基准 `tests/benchmarks/test_module_1a.ps1` 的 D4 组（D4-1 至 D4-11）全部 PASS（实现前后的结果见 10.4）。来源：2B 目录输入的决定 D4（`src/dotnet/module_2b/spec.md` 第 16.9 节）。第 1–9 节保持不变；`isManaged` 在损坏文件上的取值见 10.2。

### 10.1 实测问题

2026-12-21 用真实的 `module_1a.exe` 测得下列输入。除原生 PE 外，全部返回退出码 0 并写 `isManaged: false`，因此下游（2A 目录模式、2B）会把它们当作原生库跳过：

| 输入 | 退出码 | `error`（实测） |
|---|---|---|
| .NET 8 样本，元数据签名 `BSJB` 被覆盖（CLI 头仍在） | 0 | `BadImageFormatException: Invalid metadata header signature` |
| 以 `MZ` 开头、其余为零的 1024 字节文件 | 0 | `BadImageFormatException: Invalid NT headers offset` |
| 纯文本内容、扩展名为 `.dll` | 0 | `BadImageFormatException: Invalid DOS signature` |
| 原生 PE，没有 CLI 头（`kernel32.dll` 的副本） | 0 | `BadImageFormatException: .NET data directory RVA is 0`（正确，见 10.2 (a)） |

**原因（代码事实）：** `Program.cs` 中 `ModuleDefMD.Load` 外层的 `catch`（第 58–75 行）不区分原生 PE 与损坏文件，一律输出 `isManaged: false` 并返回 0。这与第 6 节表中"加壳/加密致 dnlib 抛异常 → 捕获，报告失败原因，非 0 退出"一行不一致；第 2 节也把"文件损坏"列为这类情况。

### 10.2 决定的行为

| 情况 | 退出码 | JSON |
|---|---|---|
| (a) 有效的 PE，没有 CLI 头（原生） | 0 | `input.isManaged: false`，`assemblies: []`。`error` 可以有，说明为什么不是托管程序 |
| (b) 损坏（判定见 10.3） | **65**（已确认） | `input.isManaged: null`，`assemblies: []`，`error` 写出失败原因 |
| (c) 托管 .NET 程序，读取成功 | 0 | `input.isManaged: true`（不变） |
| (d) 文件不存在 | 66，不写 JSON（不变） | — |
| (e) 参数不足 | 64，不写 JSON（不变） | — |
| (f) 文件存在但不可读（权限不足，或被其它进程独占） | 66，不写 JSON | 第 6 节"不可读"一行的现有规定。已修正（2026-12-21）：`ComputeSha256` 放入 `try`，IO 与权限异常都返回 66；D4-6 用独占锁定的文件验证。同日补充：`ModuleDefMD.Load` 失败后，先尝试打开文件；打不开 → 66，不写 JSON；能打开 → 按 10.3 判定为原生或损坏，不因此改为 66（理由见下文）。`TryOpen` 成功之后、`IsNativePe` 读取之前文件又变得不可读（竞争）→ 66，不写 JSON（`IsNativePe` 不吞掉 IO 异常）。竞争分支基准无法复现，只通过读代码验证 |

**为什么这样定：**
- `isManaged` 有三种取值：`true`（托管）、`false`（原生）、`null`（无法判定，即损坏）。这样只看 JSON 就能分出原生与损坏，不必只依赖退出码。
- 读取失败（66）与损坏（65）要分开判断。不能在 `Load` 外层把所有 IOException 都映射为 66：`EndOfStreamException` 是 IOException 的子类（.NET 类型体系），若这样映射，抛出此类异常的损坏文件会被误报为读取失败。所以 `Load` 失败后先确认文件能否打开。这是防御性设计；本项目的基准中尚未观察到 dnlib 对损坏文件抛出 IOException。
- 退出码 65 与 2B 中"非托管输入 → 65"的含义一致（输入不能被处理）。不用 70：2B 把 70 定义为"内部步骤失败"，而损坏的输入不是工具内部错误。第 1–9 节没有数字形式的退出码表，65 是本节新提出的值。
- 65 不为 0，因此 2A 的 J5 规则（1A 非零退出即跳过该 DLL，并返回 75）直接适用。

### 10.3 损坏文件的判定

判定只看文件结构，不比较 `error` 的文字（文字会随 dnlib 版本变化）。以下规则只在 `Load` 抛出异常后使用；`Load` 成功的文件是托管程序，按 (c) 处理。按顺序判断：

1. 读不到完整的 PE 头与数据目录（开头不是 `MZ`，`PE\0\0` 签名的位置不对，或文件在可选头或数据目录中途结束）→ 损坏 (b)。
2. PE 头正常，但数据目录项数（可选头中的 `NumberOfRvaAndSizes`）少于 15，或可选头（`SizeOfOptionalHeader`）装不下 `NumberOfRvaAndSizes` 声明的全部项 → 损坏 (b)。
   - 项数少于 15：没有第 14 项时无法判断是否为原生，按损坏处理（2026-12-21 用户确认）。
   - 可选头装不下全部项：固定部分（PE32 为 96 字节，PE32+ 为 112 字节）加上 `NumberOfRvaAndSizes` × 8，大于 `SizeOfOptionalHeader` 时，PE 头自相矛盾，按损坏处理（2026-12-21 用户确认收紧；此前只检查第 14 项）。系统 DLL（kernel32、user32、ntdll 的 PE32 与 PE32+）取等号，16 项时 PE32 为 224，PE32+ 为 240。
3. 数据目录第 14 项（从 0 数起，CLI 头 / COM descriptor）的 RVA 为 0 → 原生 (a)。
4. 数据目录第 14 项的 RVA 不为 0，但读取时 dnlib 抛出异常 → 损坏 (b)。

实现方式（先读 PE 头，还是比较异常类型）由改代码时决定，本节只规定结果。第 1–3 条由 `IsNativePe` 完成；第 4 条由 `Load` 失败后的分支完成。

### 10.4 基准（`tests/benchmarks/test_module_1a.ps1`，D4 组）

| 编号 | 输入 | 期望 | 实现 D4 前 | 修正前的代码 |
|---|---|---|---|---|
| D4-1 | `BSJB` 被覆盖的 .NET 8 样本 | (b) | FAIL（退出码 0） | PASS |
| D4-2 | `MZ` + 零（1024 字节） | (b) | FAIL（退出码 0） | PASS |
| D4-3 | 纯文本，扩展名 `.dll` | (b) | FAIL（退出码 0） | PASS |
| D4-4 | `kernel32.dll` 副本（原生 PE） | (a)：退出码 0，`isManaged` 为 false | PASS | PASS |
| D4-5 | 未改动的 .NET 8 样本 | (c)：退出码 0，`isManaged` 为 true | PASS | PASS |
| D4-6 | 被其他进程独占锁定的文件（`FileShare.None`） | 66，不写 JSON | 未单独记录 | PASS |
| D4-7 | 原生 PE（`kernel32.dll` 副本，PE32+），数据目录项数改为 14 | (b)：退出码 65，`isManaged` 为 null | — | FAIL（退出码 0，`isManaged` 为 false） |
| D4-8 | 同 D4-7，可选头大小改为 200（装不下第 14 项） | (b) | — | FAIL（同上） |
| D4-9 | 同 D4-7，数据目录项数改为 15（边界值；第 14 项存在且为 0） | (a)：退出码 0，`isManaged` 为 false | — | PASS |
| D4-10 | `SysWOW64\kernel32.dll` 副本（PE32，未改动） | (a) | — | PASS |
| D4-11 | 同 D4-10，数据目录项数改为 14 | (b) | — | FAIL（同上） |
| D4-12 | 同 D4-7（PE32+），数据目录项数改为 100，可选头大小保持 240（装不下 100 项） | (b)：退出码 65，`isManaged` 为 null | — | — |
| D4-13 | 同 D4-7（PE32+），可选头大小改为 232（能装下 15 项，装不下 16 项；边界值） | (b) | — | — |
| D4-14 | 同 D4-10（PE32），可选头大小改为 216（能装下 15 项，装不下 16 项；边界值） | (b) | — | — |

D4-1 至 D4-3 检查退出码为 65，并检查 `isManaged` 为 null、`error` 非空（2026-12-21 起）。D4-6 检查退出码为 66，且不写 JSON。D4-7 至 D4-14 的输入由基准脚本在临时目录中改写 `kernel32.dll` 副本的 PE 头字段生成，只改项数或可选头大小（字段位置见脚本中的 `Get-PeLayout`）。D4-10、D4-11 与 D4-14 依赖 `%SystemRoot%\SysWOW64\kernel32.dll`；文件缺失时这些项记为 FAIL（`fixture missing`），不会静默跳过。

### 10.5 对下游的影响

- 2A 目录模式：1A 非零退出即跳过该 DLL，返回 75（已实现，不需改）。2A 必须先看退出码；只有退出码为 0 时才读取 `isManaged`，读到 `null` 不能当作 `false`。
- 2B：读取 `isManaged` 时同样要先看退出码，不能把 `null` 当作原生。单文件路由遇到 1A 非零退出时映射为 70（与决定 D2 一致；2B 规格第 6 节）。
- 1C（`module_1c`）：1A 对可选头装不下全部项的文件返回 65，1C 按"1A 非零退出 → 70"映射。原来这类文件是原生 PE（1A 返回 0），1C 映射为 65。正常输入不受影响。已实测（2026-12-21）：项数改为 100 的 `kernel32.dll` 副本，1C 退出码 70，未创建 protected\；未改的原生 `kernel32.dll` 退出码 65。
- `isManaged` 从两种取值变为三种，这是 JSON 格式的变化。`schemaVersion`（现为 `"0.1"`）是否升级，待定。

### 10.6 状态

- 2026-12-21：D4 已确认（按推荐）并实现：`IsNativePe` 判断原生 PE（退出码 0，`isManaged: false`）；无法读取的文件 → 66；其余无法解析的文件 → 65（`isManaged: null`）。
- 2026-12-21（同日修正）：按用户指示做两处修正。（1）`Load` 失败后先确认文件能否打开，打不开 → 66。（2）`IsNativePe` 检查数据目录项数（少于 15 → 65）与可选头大小（装不下第 14 项 → 65）。基准新增 D4-7 至 D4-11；修正前的代码对 D4-7、D4-8、D4-11 失败，修正后全部通过。
- 修正后的结果：`test_module_1a.ps1` 全部 PASS（退出码 0，检查 1–6 与 D4-1 至 D4-11）；`test_module_1c.ps1` 全部 PASS（退出码 0）。
- 未被基准覆盖：`Load` 失败后再次打开也失败的分支（只在读取竞争时出现），只通过读代码验证。
- 2026-12-21：用 `deploy.ps1` 重建 dist 后，重跑 1B（28 项）、2A 清单（58 项）、2A 目录（63 项）、2B 单文件（42 项）、2B 目录（58 项 PASS；DV 界面运行 NOT RUN，退出码 4）。全部无 FAIL。
- 更早的重跑（修正前）：1B（28 项）、2A manifest 与目录（63 项）、2B（单文件与目录）、1C 全部通过。细节见 2B 规格 16.12–16.13。
- 2026-12-21：DeepSeek 审查的结果，逐条对照代码核实。
  - 读取竞争（`TryOpen` 之后文件变得不可读）：成立，已修正（见 10.2 (f)）：`IsNativePe` 不再吞掉 IO 异常，`Main` 返回 66，不写 JSON。
  - 可选头大小与项数不一致：`IsNativePe` 只检查项数不少于 15，以及可选头能装下第 14 项，没有检查可选头能否装下全部 `NumberOfRvaAndSizes` 项。例如 PE32、项数 100、可选头 216 字节、第 14 项 RVA 为 0 的文件，当前规则判为原生（退出码 0）。审查认为应判为损坏。这是规则问题；用户于 2026-12-21 决定收紧（见 10.3 规则 2）。
  - 偏移计算与越界检查（`opt+2`、`countAt+4`、`cli+8`）：逐项核对，无误。
- 竞争修正后重跑：`deploy.ps1` 退出码 0；`test_module_1a.ps1` 全部 PASS（退出码 0）；`test_module_1c.ps1` 全部 PASS（退出码 0）。修正的分支未被基准覆盖（只能靠读代码）。修正在 2026-12-21 的提交中（见 `git log`）。
- 2026-12-21：用户确认收紧 10.3 规则 2：可选头装不下 `NumberOfRvaAndSizes` 声明的全部项 → 损坏（65）。`IsNativePe` 的检查改为：`SizeOfOptionalHeader` ≥ 固定部分（PE32 为 96，PE32+ 为 112）+ 项数 × 8。基准新增 D4-12 至 D4-14（边界值 232 与 216）。红跑（改代码前的构建）：D4-12 至 D4-14 失败（退出码 0，`isManaged` 为 false），其余通过。改代码后：`deploy.ps1` 退出码 0；`test_module_1a.ps1` 全部 PASS（退出码 0，检查 1–6 与 D4-1 至 D4-14）；`test_module_1c.ps1` 全部 PASS（退出码 0）；回归链（1B、2A、2A 目录、2B、2B 目录）全部 PASS，2B 目录退出码 4（DV 界面项 NOT RUN，与之前的运行相同）。1C 的下游变化已实测（见 10.5）。

## 11. 嵌套类型（2026-12-23，已实现）

**问题。** 嵌套类型在元数据里没有自己的命名空间，dnlib 的 `Namespace` 为空。修复前，1A 对嵌套类型记录 `namespace: ""`，所以 `skip` 恒为 `false`。例如 `CompiledAvaloniaXaml.XamlIlContext/Context`1` 没有被排除。问题在运行 2B 的 `vm-candidates`（Avalonia 测试程序）时发现。

**决定（用户于 2026-12-23 确认"修复 1A"，按推荐）。** 嵌套类型的 `namespace` 取最外层类型的命名空间（与 .NET 的 `Type.Namespace` 一致），`skip` 按这个命名空间判断。`fullName`（`Outer/Inner`）与 `isNested` 不变。

**为什么这样定。**
- 只改 `skip`、保留空的 `namespace` 不行：2A 对 `skip: true` 且 `namespace` 为空的类型以退出码 65 拒绝（`src/dotnet/module_2a/Program.cs` 的 `CollectSkipNamespaces`）。
- 1B 收集的排除命名空间不变：嵌套类型所在的命名空间，其外层类型本来就是 `skip: true`，已在集合中。1B 本来就忽略空命名空间。
- 2B 的 n2 检查比较 `skip: true` 类型的全名。输入与输出都用 1A 重新计算，两边按同一规则。
- 2A 规格记录的测试显示 Obfuscar 按外层类型的命名空间处理嵌套类型，与这个规则一致。

**实现。** `src/dotnet/module_1a/Program.cs` 的 `EffectiveNamespace(TypeDef)`：沿 `DeclaringType` 走到最外层，取它的 `Namespace`。循环上限 256 只防御损坏的元数据。

**基准。** `tests/benchmarks/test_module_1a.ps1` 第三组：N1（Avalonia / CompiledAvaloniaXaml 内的嵌套类型，包括两层嵌套）与 N2（陷阱命名空间内的嵌套类型）。样本 `tests/test_files/sample_nested_src.cs` 由 csc 编译到临时目录。修复前 N1、N2 失败（`namespace` 为空，`skip` 为 false）；修复后两项通过，其余 1A 检查不变。

**未覆盖。** 1B 的 ConfuserEx 规则（.NET Framework 路线）按 `namespace` 生成排除规则。ConfuserEx 是否也能按这个规则匹配到嵌套类型，尚未验证。

## 12. 调试符号文件（PDB）损坏的处理（2026-12-27，已确认并实现）

> 状态：**已确认并实现（2026-12-27）。** 改动：`src/dotnet/module_1a/Program.cs` 第 72 行（原第 71 行，前面加了一行注释）。基准 P 组修复前为红，修复后 PASS（见 12.5）。

### 12.1 实测问题

2026-12-27 复现。样本是 `tests/benchmarks/module_2a_fixture/Sample` 用 `dotnet build` 编译得到的 `Sample.dll`；同目录的 `Sample.pdb` 为 10508 字节，以 `BSJB` 开头。每一行只改同目录的 PDB，DLL 不变：

| 同目录的 PDB | 退出码 | 写出 JSON | 说明 |
|---|---|---|---|
| 没有 PDB | 0 | 是 | 对照 |
| 完好 | 0 | 是 | 对照 |
| 前 1 KB 完好，其余为零 | **0xE0434352（-532462766）** | 否 | 程序崩溃；1A 报错时，格式化异常信息也失败（输出"由于 Exception.ToString() 失败，因此无法打印异常字符串"） |
| 0 字节 | 0 | 是 | |
| 截断到一半 | 0 | 是 | |
| 末尾缺 64 字节 | 0 | 是 | |
| 中间 256 字节为 0xFF | 0 | 是 | |
| `BSJB` 之后为伪随机字节 | **65** | 是，`isManaged: null` | 好的 DLL 被判为损坏 |

另一次运行中，一个第三方 Avalonia 应用的构建输出在 1A 处失败（protect 退出码 70）；去掉 DLL 旁边的 PDB 后，1A 通过。PDB 损坏是原因的推断，未单独验证。

**原因（修复前的代码）：** `src/dotnet/module_1a/Program.cs:71` 调用 `ModuleDefMD.Load(input)`，没有传选项。dnlib 的 `ModuleCreationOptions.TryToLoadPdbFromDisk` 默认为 true，所以它会读取同目录的同名 `.pdb`。1A 的输出只用程序集元数据（类型、方法、`ldstr` 字符串），不用调试符号。

同一个 DLL，只有 PDB 不同，结果就不同，所以问题出在 PDB 的读取。导致退出码 65 的异常发生在读取 PDB 时，并被 D4 的损坏判断接收（推断：未单独抓取异常类型）。

### 12.2 决定的行为（2026-12-27，已确认并实现）

**做法：** 1A 载入时关闭同名 PDB 的读取：`ModuleDefMD.Load(input, new ModuleCreationOptions { TryToLoadPdbFromDisk = false })`（`Program.cs:72`）。选项存在且可写，已用 `dnlib.dll` 4.5.0 的反射核对，并已用 csc 编译通过（退出码 0）。

| 情况 | 退出码 | JSON |
|---|---|---|
| DLL 旁边的 `.pdb` 缺失、损坏或为空 | 0（与没有 PDB 时相同） | `input.isManaged: true`；`assemblies` 与 `summary` 与没有 PDB 时相同 |

**为什么这样定：**
- 1A 不需要调试信息，关闭读取不丢功能。
- 关闭读取后，PDB 的内容不会进入结果，所以基准 P4 能直接检查这一点。
- 备选"捕获 PDB 的异常后继续"要判断哪些异常可以忽略，而且坏 PDB 仍然进入处理路径，因此不选。
- 退出码的定义与 JSON 格式不变，`schemaVersion` 仍为 "0.1"。

### 12.3 基准（`tests/benchmarks/test_module_1a.ps1`，P 组）

DLL 相同，只改同目录的 PDB：

| 编号 | PDB | 期望 | 修复前（2026-12-27 复现） |
|---|---|---|---|
| P1 | 前 1 KB 完好，其余为零 | 退出码 0，写出 JSON，`isManaged: true` | FAIL（0xE0434352，无 JSON） |
| P2 | `BSJB` 之后为固定种子的伪随机字节 | 同 P1 | FAIL（退出码 65，`isManaged: null`） |
| P3 | 0 字节 | 同 P1 | PASS（退出码 0） |
| P4 | P1、P2、P3 每一个 | `assemblies` 与 `summary` 与没有 PDB 时的输出完全相同（三个都要） | FAIL（P1 没有 JSON） |
| P5 | 内嵌 PDB（`DebugType=embedded`，符号在 DLL 内，同目录没有 `.pdb`） | 退出码 0，写出 JSON，`isManaged: true`；`assemblies` 与 `summary` 与无 PDB 的便携构建相同 | PASS（2026-12-28 复现；修复前也通过） |
| P6 | 同名 `.pdb` 是目录 | 退出码 0，写出 JSON，`isManaged: true`；`assemblies` 与 `summary` 与没有 PDB 时相同 | PASS（2026-12-28 复现；修复前也通过） |
| P7 | 同名 `.pdb` 是有效的 PDB，但当前用户没有读权限（`Deny Read` 的 ACE；运行前确认读取确实被拒绝，运行后还原权限） | 同 P6 | PASS（2026-12-28 复现；修复前也通过：拒绝读取不会让旧版失败） |

P3 是守卫：修复后仍须通过，防止把"PDB 为空"也改成失败。

P5–P7 是 2026-12-28 加入的。修复前也都通过，所以它们不能证明修复有效；它们确认的是这三种情况下输出与没有 PDB 时相同。修复前的失败只出现在 PDB 可读、内容损坏时（P1、P2、P4）。

### 12.4 未覆盖与待确认

- **内嵌 PDB**（`DebugType=embedded`）：已测（P5）。退出码 0，`assemblies` 与 `summary` 与便携构建相同。1A 的输出不记录是否读取了内嵌符号，所以 dnlib 是否读取它没有直接验证；对输出没有可见影响。
- 重新部署 `dist`（`deploy.ps1`）与 1B、2A、2B、1C 回归：2026-12-27 已做，全部通过。2B 目录的 DV 界面运行：2026-12-28 已做并通过（`test_module_2b_dir.ps1 -RunUi`，DV 15/15）。
- 复现只用了自建样本（`Sample.dll`），没有用第三方应用的原始文件。
- 同名 `.pdb` 是目录（P6）、没有读权限（P7）：已测，修复前后都通过，所以它们不证明修复有效。"关闭读取后 1A 不访问该文件"未直接验证（1A 不记录访问）；P7 只说明拒绝读取时输出不变。

### 12.5 状态

- 2026-12-27：草稿写入，P 组加入基准（修复前 P1、P2、P4 失败，P3 通过）。用户确认后改 `Program.cs` 第 72 行；`test_module_1a.ps1` 全部 PASS（26 项，退出码 0）。
- 2026-12-28：外部代码审查（DeepSeek，不开深度思考）后，核对并修改基准 P 组。P2 改用固定种子的伪随机字节（原来是固定的线性序列）；P1 复制长度取 min(1024, 文件长度)（当前样本 PDB 为 10508 字节，没有实际影响）；P4 改为检查 P1、P2、P3 三个坏 PDB（原来只检查 P1）。`Program.cs` 未改。
- 2026-12-28（补充）：P 组加入 P5–P7（内嵌 PDB、同名 .pdb 是目录、没有读权限）。基准 29 项，全部 PASS，退出码 0。修复前复现（临时副本，只把 Program.cs 第 72 行的 false 改回 true，仓库未改）：P1、P2、P4 失败，P3 通过，与 2026-12-27 相同；P5、P6、P7 也通过。Program.cs 未改。
