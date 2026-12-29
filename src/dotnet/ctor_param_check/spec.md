# ctor_param_check — 只读检查：非公开类型的带参数构造函数与公开属性 — spec（修订 5；工具已于 2026-12-25 按第 15 节的 D1、D4、D5、D7、D8、D10 实现，见 15.13）

**状态：修订 5（2026-12-25，第 15.4、15.5、15.6、15.13 节）：用户决定 CS0060 漏报改为按有效可见性判断（2026-12-27 已实现，见 15.14）；提示行改为"本段列出的"（2026-12-27 已实现，见 15.14）；AV-1、AV-2 记为已知限制；15.6 写入阶段的失败写成已知限制。本次只改 spec，代码和基准没有改动。修订 1，已确认（2026-12-24）；修订 2（补 E13、R5，已确认）；工具已实现，基准 76/76 PASS。修订 3（第 15 节，6 项边缘情况）已确认（2026-12-25，D1–D9 全部按推荐）；固定装置和基准已写；工具已于 2026-12-25 按 D1、D4、D5、D7、D8、D10 实现（见 15.13）。** 修订原因：红跑时 B 组发现，非公开类型的公开属性在保护后会被 STJ 输出为 `{}`（不报错）。用户选择"扩大范围（推荐）"（第 12 节决定 8），中并入高（决定 4）。STEP 1 原稿于 2026-12-24 按推荐确认；修订 1 由用户确认。没有改任何保护规则。

**名称**：ctor_param_check（不占模块编号）。**位置**：`src/dotnet/ctor_param_check/`。

## 1. 目的

在目标程序的 DLL 里，找出**非公开**、并且满足下面一条或两条的类型：

- (a) 有带参数的构造函数；
- (b) 有公开的实例属性。

保护（bs.exe / Obfuscar）后，两类问题都会影响用 System.Text.Json（STJ）等库做的序列化：

- (a) 构造函数的参数名被清空。STJ 处理这种类型时抛出 NotSupportedException。
- (b) 公开属性的访问器变成非公开。STJ 读不到这些属性，输出 `{}`，**不报错**，数据丢失。(b) 不取决于有没有带参数的构造函数：有无参构造函数的 MidRisk，和只有默认构造函数的 InternalDto，保护后都输出 `{}`。

这个工具**只提示**：列出可能受影响的类型，帮助判断要不要处理。它不改任何文件，不改保护，不改 2A、2B 的规则。

**名词（给读者看）**
- 构造函数（ctor）：创建对象时调用的方法。例如 `new Person("Ann", 3)` 调用的 `Person(string name, int age)`。
- 参数名：构造函数括号里的 `name`、`age`。
- 非公开：类型声明为 `internal` 或 `private`，不是 `public`。
- 公开属性：声明在类型本身上、是实例属性（不是 static，也不是索引器），并且有 `public` 的 get 或 set 访问器。
- 反射：程序在运行时读取自己的类型信息。STJ 通过反射读参数名和属性，用来把 JSON 字段对应到成员。

## 2. 背景（2026-12-24 复现）

用 `dist\bs.exe protect` 保护 STJ 测试程序（目录模式；Obfuscar 3.0.0-beta.22，与 2B 目录模式同一套规则），普通版和保护版分别做 STJ 往返。B 组用例的结果（用例编号见 `tests\test_files\ctor_param_check\b\Program.cs`）：

| 用例 | 保护后 STJ 的结果 |
|---|---|
| 内部类，只有带参数构造函数（H-OnlyParam、H-IntRec、H-Box）；匿名类型（H-AnonProps） | NotSupportedException（参数名被清空，STJ 建立类型信息时抛出） |
| 嵌套类型：公开外层里的内部嵌套类（H-NestedInternal）；内部外层里的公开嵌套类（H-PubInnerInInternal） | NotSupportedException |
| 内部类，有无参构造函数和带参数构造函数，有公开属性（H-MidRisk） | 输出 `{}`，不报错 |
| 内部类，只有默认构造函数，有公开属性（H-InternalPropsOnly） | 输出 `{}`，不报错 |
| 内部类，只有默认构造函数，有公开只读属性（H-GetOnlyProp） | 输出 `{}`，不报错 |
| 内部结构体，有带参数构造函数和公开属性（H-Pt） | 输出 `{}`，不报错 |
| 内部类，没有公开实例属性（NoPublicInstanceProps） | `{}`，与普通版相同（没有可序列化的属性） |
| 内部类，属性声明在公开基类上（PropInheritedFromPublicBase） | 正常 |
| 公开 class、公开 record（PublicTypePublicCtor、PublicRecord）；公开类里的 protected 嵌套类（ProtectedNestedInPublic） | 正常 |
| 公开类型，带非公开的带参数构造函数，没有标记（L-PubLowInternalCtor、L-SealedPubRec） | 正常 |
| 公开类型，带非公开的带参数构造函数，标了 `[JsonConstructor]`（L-AnnotatedInternal） | NotSupportedException |
| 内部类加 `[Obfuscation(Exclude = true)]`（探针，不入库） | 往返正常（同类没有标记的内部类输出 `{}`） |
| 目标程序一侧的替代办法：内部类用源生成的 `JsonSerializerContext`（只在探针中测过） | 往返成功 |

**(b) 的观察范围**：只有带参数构造函数、没有无参构造函数的类型，会先因 (a) 抛出异常，所以在它们身上看不到 (b)。(b) 在能建立类型信息的类型上复现（有无参构造函数的类，或结构体）。

只把 `HidePrivateApi` 改为 false（仅实验，没有用于任何配置）时，没有标记的内部类输出正常，内部类型的名字也保留。实验说明 (b) 与 Obfuscar 的 `HidePrivateApi=true` 有关。保护规则没有因此改动（见第 9 节）。

基准用的测试类型放在 `tests\test_files\ctor_param_check\`（入库，基准要能重复运行）。一次性的探针和反射转储只放在临时文件夹，不入库。

## 3. 输入

- 命令行：`ctor_param_check <路径> [--out <报告文件>]`
- `<路径>`：一个 DLL 文件，或一个文件夹。文件夹只看第一层的 `.dll`，不递归（与 2A 目录模式相同）。
- `--out`：报告文件（UTF-8 文本，无 BOM）。不写则输出到控制台。如果该文件已存在，覆盖它（只写报告文件，不碰输入）。
- 输入应是**保护前**的 DLL。工具预测保护后会发生什么。

## 4. 输出

报告是纯文本，按顺序包含：

1. 说明行：只读，没有修改输入，没有运行输入中的代码，只提示。
2. 每个 DLL 的信息：文件名（不含绝对路径）、SHA256（证明输入没被改动）、目标框架、目录模式下 bs.exe 是否会保护（判断规则见第 6 节）。引用了 Avalonia* 程序集、且文件名不以 Avalonia 开头的 DLL，在"目标框架"行之后有一行提示（15.5，D5）。
3. 风险列表：高、低两组（中已并入高）。每条写类型全名和可见性（写在方括号里）。嵌套在非公开外层里的 public 或 protected 类型，可见性后加"；外层类型非公开"。
   - 每个带参数的构造函数：写参数类型和读到的参数名（参数名为空时显示为"（空）"），并在方括号里写构造函数自己的访问级别，例如 `.ctor(int x) [protected internal]`（15.2，D8）。
   - 有公开实例属性的类型：再写一行"公开属性"，列出属性名（只列名字）。非公开派生类继承了非公开基类的公开属性（15.4 规则 2）：再写一行"继承的公开属性（声明在 X 上）"，每个声明类型一行。
   - 低组的类型是公开的，它的属性不受影响，所以低组不写"公开属性"行。
4. 跳过计数：编译器生成、委托、接口（只计有公开实例属性的接口，15.1）、Avalonia 规则跳过（只计数，不列出）。
5. 汇总和结论：汇总写"高 H，低 L"；结论行原文："结论: 列出的类型可能受影响。是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。"

示例（占位名，不是真实数据）：

```
ctor_param_check 报告（只读：没有修改输入，没有运行输入中的代码；只提示，不改保护）

== Example.dll ==
SHA256: 0000…（占位）
目标框架: .NETCoreApp,Version=v8.0
目录模式下 bs.exe 会保护: 是

[高] 非公开；有带参数的构造函数（保护后 STJ 可能抛异常）或有公开属性（含继承的；保护后 STJ 可能输出 {}，不报错）
  1. Example.Internal.Record1  [internal]
     .ctor(string name, int count) [public]  参数名（保护前）: name, count
     公开属性: Name, Count
  2. Example.Internal.Dto1  [internal]
     公开属性: Id

[低] 公开类型，但带参数的构造函数不是 public、protected 也不是 protected internal
  （无）

跳过（不列出）: 编译器生成 12 个；委托 1 个；接口 0 个；Avalonia 规则跳过 3 个
汇总: 高 2，低 0
结论: 列出的类型可能受影响。是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。
```

## 5. 分类规则

### 5.1 第一道筛选

类型至少满足下面之一，才继续检查。都不满足的类型不检查、不列出，也不计入跳过计数：

- 有带参数的实例构造函数（任何访问级别）；
- 有公开的实例属性（5.2 的定义）；
- 有继承来的公开实例属性，并且这些属性声明在非公开基类上（非公开派生类，15.4 规则 2）。

### 5.2 先排除，以及用语

**先排除**：满足第一道筛选，但不列出，计入"跳过"计数：

- 编译器生成的类型：名字以 `<` 开头（如迭代器的状态机 `<Count3>d__0`、闭包 `<>c__DisplayClass…`）。**例外**：匿名类型（名字以 `<>f__AnonymousType` 开头）不排除，因为它们正是已复现的风险。（透明标识符 `<>h__TransparentIdentifier` 是匿名类型的属性名，不是类型名，所以这里不需要单独处理。）
- 委托类型（继承 `System.MulticastDelegate`）。
- 接口（interface）：不列出，计入"接口"计数（只计有公开实例属性的接口；实现它的类照常检查；15.1，D1）。
- 命名空间符合 2A 的 Avalonia 规则的类型：`^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z`。Obfuscar 的 SkipNamespace 不处理这些类型，所以它们的参数名和属性按 2A 规则推断为不被改动（未单独测）。嵌套类型的命名空间取最外层类型的命名空间（与 1A 规格第 11 节相同）。

**用语**：

- **Obfuscar 视为公开**：访问级别是 `public`、`protected` 或 `protected internal`（D10，2026-12-25 按实测：V-1a、V-1c、NS-4 的保护版参数名和属性都保留，见 15.11）。B 组的 ProtectedNestedInPublic 验证了 protected 嵌套类不受影响。`private protected` 和 `internal` 不算公开，按非公开处理。
- **低组的构造函数判断**：`public`、`protected` 和 `protected internal` 都算公开（D10）；其它访问级别（`private protected`、`internal`、`private`）按非公开。
- **公开属性**：声明在本类型上（继承来的属性按 15.4 规则 2 另计）；实例属性（不含 static）；不是索引器；有 `public` 的 get 或 set 访问器（含 `init`）。`protected internal` 访问器不算（V6、V7 的实测）。字段不计。
- 类型是否"公开"：顶层类型按自身判断；嵌套类型要自身和所有外层类型都是"Obfuscar 视为公开"。

### 5.3 两个类别

| 类别 | 条件 | 含义 |
|---|---|---|
| 高 | 类型非公开，并且至少满足下面之一：有带参数的实例构造函数（任何访问级别）；有公开实例属性；有继承的公开实例属性（15.4 规则 2） | 有构造函数：参数名被清空，STJ 抛出异常（已复现）。有公开属性：访问器变成非公开，STJ 输出 `{}`，不报错（已复现；只有带参数构造函数、没有无参构造函数的类型先抛异常，看不到这一点） |
| 低 | 类型公开；至少有一个带参数的实例构造函数既不是 public、protected 也不是 protected internal（D10） | 参数名被清空，但只在构造函数被特殊标记（如 `[JsonConstructor]`）时才相关。B 组的样例支持这一点：未标记时结果不变，标记时抛出异常 |

- 旧的"中"类别（非公开，有公开无参构造函数，同时有带参数构造函数）已并入"高"（第 12 节决定 4）。B 组验证：这种类型保护后也输出 `{}`。
- 公开类型只在"低"中列出。公开类型的公开属性不受影响，不列。
- 参数计数不含隐含的 `this` 参数和返回值。dnlib 提供对应属性，实现时确认。
- 抽象类（abstract）照常列出，备注"抽象类型通常不直接创建，风险可能较低"。

## 6. 方法

- 用 **dnlib 4.5.0**（已锁定，与 1A 相同）。不新增依赖。构建：`src\dotnet\ctor_param_check\build.ps1`（csc.exe 加 `src\dotnet\module_1a\dnlib.dll`；输出 `ctor_param_check.exe`，并把 dnlib.dll 复制到本文件夹；两个文件都在 .gitignore 中，不入库）。
- 只读元数据。不用 `Assembly.Load` 或反射加载输入程序集，不执行输入中的任何代码。
- 读取前后各算一次 SHA256；两次不一致则退出码 70。
- 目标框架的读取与 1A 相同（`TargetFrameworkAttribute`）。"目录模式下 bs.exe 会保护"的判断与 2B 目录模式相同：目标框架以 `.NETCoreApp,Version=v8.` 开头。单个 .NET Framework 文件由 bs.exe 经 module_1c（ConfuserEx2）保护，本工具的这一标注不针对它（见第 10 节）。
- 公开属性：遍历类型自己声明的属性（`TypeDef.Properties`），取 `GetMethod` 或 `SetMethod` 中访问级别为 public 的；排除 static 属性和有参数（索引器）的属性。
- 报告文件不能位于输入文件夹之内（退出码 64），保证不会写进输入文件夹。

## 7. 退出码

| 码 | 含义 |
|---|---|
| 0 | 检查完成。列出多少风险都是 0 |
| 64 | 用法错误：缺少路径、未知参数、`--out` 位于输入文件夹之内、`--out` 是已存在的文件夹 |
| 65 | 单个输入不是托管 .NET 程序集（包括原生 PE；1A 对原生 PE 返回 0，这里不沿用，因为没有类型可列）；或文件夹里没有任何可读的托管 DLL。损坏的托管 DLL 为 65（与 1A 的 D4 一致） |
| 66 | 输入路径不存在，或文件无法读取（例如被独占锁定），或文件夹无法列出（权限不足；D7，15.6 (a)） |
| 70 | 内部错误：未预料的异常，或读取前后 SHA256 不一致 |
| 73 | 无法写出报告文件：`--out` 的上级文件夹不存在（工具不自动创建文件夹），或写入失败；标准输出写入失败（如管道已关闭；D7，15.6 (a')）也是 73 |

文件夹模式：某个 DLL 损坏或无法读取，报告中写 WARN 行，继续检查其它 DLL，退出码仍为 0。如果文件夹里没有任何可检查的 DLL，返回 65。

## 8. 边界情况

- 输入已经是保护版：参数名显示为"（空）"；非公开类型的公开属性访问器已经变成非公开，所以它们不再被列为"公开属性"。工具不判断输入是否已保护，应对保护前的 DLL 运行。
- 泛型类型：名字带反引号（如 `Foo`1`），按 dnlib 的全名显示。
- 嵌套类型：全名用 `/` 连接（如 `Outer/Inner`），与 1A 的 `fullName` 相同。
- 同一类型有多个带参数的构造函数：逐个列出。
- 没有带参数的构造函数，但有公开属性：只写"公开属性"行。
- 路径含空格：正常处理。

## 9. 不做的事

- 不修改任何输入文件，不在输入文件夹里生成文件。
- 不修改 bs.exe、2A、2B 或 Obfuscar 的配置和规则（包括 `HidePrivateApi`）。
- 不判断目标程序是否真的会序列化这些类型（那要看代码或运行）。
- 不覆盖 Newtonsoft.Json 等其它库的规则（未验证）。
- 不加 `--exclude`（需要时再加）。
- 报告不入库，不提交。报告里有目标程序的类型名，建议放在仓库外。

## 10. 限制

- 规则只基于 Obfuscar 3.0.0-beta.22 和 .NET 8 上 STJ 的复现。版本变了，结果可能变。
- (b) 在只有带参数构造函数、没有无参构造函数的类型上没有直接测到（STJ 先抛异常）。这不影响列出，但这些类型上的 (b) 是推断。
- 非公开类型上只有 protected 带参数构造函数（没有其它高条件）的情况没有单独测试。按规则归入高，属于偏保守的做法；实际是否受影响未知。
- "低"的假设只有 B 组的几个样例支持。只测了 STJ 一种序列化器。
- 不查字段。STJ 默认不序列化字段，所以字段不计；Newtonsoft.Json 等库默认会序列化公开字段，未测。
- 继承来的属性只计一种情况：非公开派生类继承非公开基类的公开实例属性（15.4 规则 2，D4 确认）。声明在公开基类上的属性，保护后仍然公开（B 组 PropInheritedFromPublicBase 验证），不计。派生类覆盖（override 或 new）的属性以派生类为准，不计；`new` 隐藏的情况未测，可能漏报。基类在 Avalonia 规则的命名空间里，它的属性不计。公开的嵌套类派生自非公开基类（只在非公开外层里可以编译，CS0060 的例外）：2026-12-27 之前按类型自己的声明判断，会漏报；之后按有效可见性判断（15.4 第 2 条，15.14）。
- 不检查特性（如 `[JsonIgnore]`、`[Obfuscation]`），所以列出的类型可能比实际需要处理的多。
- 单个 .NET Framework 4.x 文件经 module_1c（ConfuserEx2）保护，不在"目录模式下 bs.exe 会保护"的标注范围内；目录模式只保护 .NET 8。
- Avalonia 的数据绑定也可能通过反射读取属性；这一点未测。提示行（15.5，D5）只说明这种可能；工具不读取 XAML，不判断哪些类型被绑定。
- 静态检查：可能误报（列出了但实际不用 STJ 序列化），也可能漏报（其它库的风险）。
- 接口（interface）不列出（D1，15.1）：计入"接口"计数，只计有公开实例属性的接口。探针 I-1（只做序列化）与预测一致（15.10）。
- protected internal 按公开处理（D10）：参数名和属性在保护后保留（V-1a、V-1c、NS-4 实测；只针对 STJ）。但 bs.exe 的保护版在外层类里设置非公开嵌套类的 set 访问器时会崩溃（15.11 第 2 点），本工具看不到这一点。
- 泛型参数在参数类型里显示为 `T0`、`M0` 等序号，只是显示，不影响判断。
- 覆盖已存在的报告文件（R5）、报告文件写入失败（73，E13）、标准输出写入失败（73，E17）：基准覆盖。内部错误（70）：按设计实现；E14 尝试触发，条件没有出现（NOT RUN，D13），所以基准没有覆盖。

## 11. 核对项（STEP 2 基准：`tests/benchmarks/test_ctor_param_check.ps1`）

| 组 | 检查内容 |
|---|---|
| A 分类 | 用 C# 源码编译一组测试程序集（`tests\test_files\ctor_param_check\a\Types.cs`），检查每种类型的类别、参数名、公开属性名，以及跳过计数和汇总。覆盖：内部类（只有带参构造；带参加无参；只有默认构造，有公开属性；只有默认构造，有公开只读属性；只有默认构造，只有静态属性、索引器、字段、私有属性（不列出）；属性声明在公开基类上（不列出））、匿名类型（4 个，都有属性；空的匿名类型不列出）、公开类（内部带参构造）、公开 record、内部 record、protected 嵌套类、内部嵌套类、内部类里的公开嵌套类、泛型、结构体、抽象类、异步方法的状态机（不列出）、迭代器（跳过）、委托（跳过）、Avalonia 命名空间的类型（跳过）、名字像 Avalonia 但不在规则内的类型（列出） |
| B 与 STJ 对照 | 对 A 组的高、低和不列出类型，分别用 bs.exe 保护，并用 STJ 做往返序列化。期望：高 → 保护版失败（抛异常，或输出 `{}`）、普通版成功；低（未标记）→ 保护版结果与普通版相同；低（标记 `[JsonConstructor]`）→ 普通版成功、保护版失败；不列出 → 保护版成功。判断：往返结果相同，且 JSON 的属性个数等于期望。属性名不比较，因为 Obfuscar 可能改名 |
| R 只读 | 读取前后输入的 SHA256 相同；`--out` 位于输入文件夹之内 → 64，且不写文件 |
| E 退出码 | 路径不存在 → 66；空文件夹 → 65；原生 DLL（单个）→ 65；截断的托管 DLL（单个）→ 65；文件夹里一个损坏 DLL、一个正常 DLL → 0 且有 WARN；`--out` 是已存在的文件夹 → 64；`--out` 的上级文件夹不存在 → 73，且工具不自动创建文件夹；无参数 → 64；未知参数 → 64；文件被独占锁定 → 66；文件夹无法列出 → 66（E15）；报告被独占锁定 → 73（E13）；E14–E16（15.6；E14 为 NOT RUN，D13）；标准输出的管道已关闭 → 73（E17）|
| F 文件夹 | 只检查第一层的 DLL，子文件夹里的 DLL 不检查；路径含空格时正常 |
| T 目标框架 | .NET 8 的 DLL 标注"目录模式下 bs.exe 会保护：是"；非 .NET 8（如 net6.0、netstandard2.0）标注"否" |
| I 接口（15.1） | 内部接口和公开接口（有公开属性）不列出，跳过行写"接口 2 个"；没有属性的接口不计；实现类照常检查 |
| V protected internal 与 private protected（15.2） | protected internal 的类型和构造函数不列出（D10）；构造函数行写访问级别（D8）；内部类上的 protected internal 构造函数所在类型为 [高]；private protected 嵌套类为 [高]；只有 protected internal 属性的类型不列出 |
| G 字段（15.3） | 字段不列出、不计数；报告里没有字段相关的行 |
| C 继承（15.4） | protected internal 基类的派生类不列出（D10）；非公开派生类继承非公开基类的公开属性为 [高]，并写继承行（D4 规则 2）；覆盖的属性和 Avalonia 命名空间的基类不计 |
| N 嵌套类的有效可见性（15.4 第 2 条，2026-12-27） | internal 外层里的公开嵌套类（及派生类）按有效可见性计入规则 2：N1–N4、N6、N7；派生自公开基类、或基类没有公开属性的不计：N5；工具退出码 0：N8 |
| X Avalonia 提示行（15.5） | 只在引用了 Avalonia* 程序集、且文件名不以 Avalonia 开头的 DLL 的段落里有提示行（D5）；文件夹里不串到别的段落 |
| D 确定性 | 同一输入运行两次，报告逐字节相同 |

B 组会用到 bs.exe 和 STJ 探针，但不动鼠标、不用界面、不访问网络。

## 12. 决定

1. **位置和名称**：`src/dotnet/ctor_param_check/`，不占模块编号。已确认（2026-12-24，按推荐）。
2. **退出码**：有风险也返回 0，只提示。已确认（2026-12-24，按推荐）。
3. **非 .NET 8 的 DLL**：仍列出，标注"目录模式下 bs.exe 会保护：否"。已确认（2026-12-24，按推荐）。修订 1 中，标注文字从"会被 bs.exe 保护"改为"目录模式下 bs.exe 会保护"：单个 .NET Framework 文件会经 1C 保护，原文字会误导。
4. **"中"类别**：原决定：单独列出，由 B 组验证；如果 B 组发现 STJ 也会在"中"类型上失败，就并入"高"。执行（修订 1，2026-12-24）：B 组的中样例（H-MidRisk：有无参构造函数，也有公开属性）保护后输出 `{}`，条件满足，并入高。
5. **Avalonia 规则跳过的类型**：只计数，不列出。已确认（2026-12-24，按推荐）。
6. **GitHub 搜索**：这次没有做新的搜索。理由：工具只用已锁定的 dnlib，读取方式与 1A 相同；这是 STEP 1 中用户已确认的决定。已确认（2026-12-24，按推荐确认）。
7. **报告位置**：放在仓库外，例如目标程序文件夹旁边。已确认（2026-12-24，按推荐）。
8. **扩大范围**（修订 1，2026-12-24，用户选择"扩大范围（推荐）"）：第一道筛选加上"有公开实例属性"；非公开类型只要有公开属性就列出，即使没有带参数的构造函数。没有采用的替代方案"保持现状"（只列带参数的构造函数，缺口记为已知限制）。

## 13. 之后的步骤

修订 1 已确认。工具代码已写（STEP 4），基准 74/74 PASS（修订 1 的 STEP 5）；修订 2 补 E13、R5 后，基准 76/76 PASS（2026-12-24）；自审已做（STEP 6，靠推理，没有外部审查者）。本地提交：2026-12-24 按用户要求提交（STEP 7）。STEP 8 DeepSeek 交叉审查已做（2026-12-24）：审查意见逐条对照代码和本 spec 核实，没有需要修复的缺陷，没有改代码；Opus 审查按 2026-12-21 的决定放弃。工具已加入 deploy.ps1 和 dist\（2026-12-24，用户要求）：deploy.ps1 编译它，复制到 dist\（与 dnlib.dll 同目录），冒烟测试检查无参数时退出码 64、检查 module_2a.exe 时退出码 0。

## 14. 修订 2：补两项未测情况（已确认，2026-12-24）

状态：**已确认（2026-12-24）**。基准脚本已补 E13 和 R5（STEP 2、STEP 5）；工具代码没有改动。

背景：规格里有几处标了"未测"。下面两项可以直接用基准测到，不需要改工具代码，所以先补这两项。其余未测项这次不处理：内部错误（退出码 70）、接口、protected internal、字段、非公开基类派生的类、Avalonia 数据绑定反射。

### 14.1 E13：写报告失败（退出码 73，写入失败那一支）

- 与 E9 的区别：E9 测的是 `--out` 的上级文件夹不存在；工具在分析前就检查这一点，不写文件。E13 的文件夹存在，只是写入失败，这一支目前没有测。
- 输入：E 组其它项用的同一个正常 DLL（`$dllA`）。
- 做法（与 E12 的锁定方法相同）：在临时工作目录里先写一个报告文件，内容为一段已知文字；用独占方式打开它（`FileShare.None`）；运行工具，`--out` 指向这个文件；运行结束后释放锁，再读回内容。
- 通过条件（四项都要满足）：
  1. 退出码为 73；
  2. 错误输出（stderr）含"无法写出报告文件"（与 `Program.cs` 中 `Err` 的文字一致）；
  3. 被锁定的文件内容与运行前一致（写入失败时不改它）；
  4. 输入文件的 SHA256 不变。

### 14.2 R5：覆盖已有报告

- 输入：同一个正常 DLL（`$dllA`）。
- 做法：
  1. 用全新的路径 A 运行工具，得到报告 A；
  2. 建路径 B，写入一段可识别的旧文字（例如 `OLD-REPORT-MARKER`）；
  3. 用 `--out B` 再运行一次。
- 通过条件（四项都要满足）：
  1. 两次运行的退出码都是 0；
  2. 报告 B 与报告 A 的 SHA256 相同（输出是确定的，D1 已验证）；
  3. 报告 B 里不再含 `OLD-REPORT-MARKER`；
  4. 输入文件的 SHA256 不变。

### 14.3 预期结果

- 新增 2 项，全部 PASS 时：E 组 13/13，R 组 5/5，其它组不变；总数 74 → 76。
- 两项都只用已有的输入，不新增样本。
- 实际运行（2026-12-24）：76 PASS，0 FAIL；E13、R5 都 PASS。

### 14.4 已确认的决定（2026-12-24，用户确认第 14 节）

1. 写入失败用"独占锁定"（与 E12 相同）。另一个办法是把报告文件设为只读，我没有试过，不推荐。
2. 覆盖测试放在 R 组（R5），不放在 D 组。
3. 除了退出码，还要检查错误输出里的文字（"无法写出报告文件"）。

## 15. 修订 3（已确认，2026-12-25）：6 项边缘情况的预期分类和输出

**状态：修订 3 已确认（2026-12-25，D1–D9 全部按推荐）；修订 4：D10–D13 已确认（2026-12-25，按推荐，见 15.11）；D4 已确认（2026-12-25，保留规则 2，撤销 [高·继承] 组，见 15.4 和 15.12）。** 固定装置（`edge\`、`x\`）、B 探针和基准（I、V、G、C、X 组，以及 E14–E16）已写；工具（`Program.cs`）已于 2026-12-25 按 D1、D4、D5、D7、D8、D10 实现（结果见 15.13）。红跑结果与本节预测不符时，先改本节，再停下来等确认（修订 1 就是这样产生的）。

**范围**：第 10 节列出的未测项：接口、protected internal、字段、非公开基类派生的类、Avalonia 数据绑定反射，以及内部错误（70）。

**写法**：每项先写现状（2026-12-25 读 `Program.cs` 核对），再写预期分类和预期输出。标 **待探针** 的预测还没有实测；实测结果不同，分类按实测改。

### 15.1 接口

**现状**：接口没有构造函数，但它的抽象属性是公开的。`ReadType` 只看 `PublicProps`，不看类型种类，所以非公开接口会被列为 **高**（`Program.cs` 第 293–297 行）。

**预期分类**：**不列出**。有公开属性的接口计入"跳过（不列出）"的接口计数；没有属性的接口不计数（与第 5.1 节相同）。
- 接口本身不会被创建。
- 实现它的类照常检查：非公开的实现类有公开属性 → 高；公开的实现类 → 不列。

**预期输出**：报告里没有接口的条目；跳过行多一项"接口 N 个"，顺序为：编译器生成、委托、接口、Avalonia 规则跳过；汇总的高、低数不变（继承行不计数，见 15.4）。

**依据（推断）**：接口的抽象成员没有访问修饰符，C# 规定它们是公开的。Obfuscar 是否会改它们的访问级别，未测。STJ 按接口声明的类型序列化时读哪些属性，未测。

**待探针 I-1**（B 组新增，只做序列化；固定装置在 `edge\Edge.cs`：`IFoo`、`FooPub`、`Holder<T>`）：
- 内部接口 `IFoo { string Name { get; } }`；公开类 `FooPub : IFoo`。
- 公开泛型容器 `Holder<T> { public T Item { get; set; } }`，用 `Holder<IFoo>` 序列化。属性的声明类型是接口，STJ 按接口读属性。
- 根对象只有 `Item` 一个属性，所以要检查**内层**对象的属性个数（期望 1）。只数根对象的话，`{"Item":{}}` 会被误判为通过。
- 只做序列化，不做反序列化：我记得 STJ 不能反序列化接口（未核实）。普通版也会失败，所以不能用现有的 `Run`（它会反序列化），需要单独的检查。
- 预测：普通版和保护版内层都有 1 个属性（属性名可能被改，不比较名字）。
- 若保护版内层为 `{}`：接口改为 **高**，回到本节修订。
- 若保护版运行时加载失败（如 TypeLoadException）：记为另一类风险（程序无法运行），写进测试结果，不归入本工具的分类。

### 15.2 protected internal

**现状**（`Program.cs`）：
- 类型：`IsPublicLike` 不含 `protected internal`（第 431 行），所以按非公开处理，列为 **高**，标签为 `[protected internal]`。
- 构造函数：`IsPublicOrFamily` 只认 public 和 protected（第 434–438 行），所以公开类型上的 `protected internal` 带参构造函数列为 **低**。
- 属性访问器：只有 public 算公开（`IsPublicAccessor`，第 440–443 行）。`protected internal` 的 get 和 set 都不计；如果另一个访问器是 public，属性照常计入。
- 构造函数行目前不写访问级别，所以低组的读者分不清 internal 和 protected internal（见 D8）。

**预期分类（按现行规则）**：
- protected internal 嵌套类（外层公开或非公开）→ **高**。
- 公开类型上的 protected internal 带参构造函数 → **低**。
- protected internal 属性（两个访问器都不是 public）→ 不计。
- private protected 同理按非公开处理，与 protected internal 一起测。

**预期输出**：格式与现有相同；构造函数行按 D8 增加访问级别，格式为 `.ctor(int x) [protected internal]  参数名（保护前）: x`。方括号里是构造函数自己声明的访问级别（public、protected、internal、protected internal、private protected），不是类型的。只列出带参数的构造函数（与现行相同）。

**待探针 V-1**（B 组新增）：
- V-1a：`public class OuterV { protected internal class PI { public PI(int x) {...} public int X { get; } } }`，`MakePI()` 返回 `new PI(3)`（`edge\Edge.cs`）。预测：普通版 OK，保护版 FAIL（与 H-NestedInternal 相同）。
- V-1b：`public class PubLowPI { public PubLowPI() {} protected internal PubLowPI(int x) {...} public int X { get; set; } }`，不加标记。预测：保护版与普通版结果相同（L 组的假设）。
- V-1c：`PubLowPIAnn`，与 `PubLowPI` 相同，但 protected internal 构造函数加了 `[JsonConstructor]`。预测：普通版 OK，保护版 FAIL。
- 若 V-1a 的保护版是 OK：说明 Obfuscar 没有隐藏 protected internal（当作公开处理）。那么现行规则偏保守（会多报）。这次不改，另行决定。
- **实测（修订 4，2026-12-25 红跑）**：V-1a 和 V-1c 的保护版都是 OK，与预测相反。保护版的 CtorCheckB 报告里，`OuterV/PI` 的构造函数参数名 `x` 和属性 `X` 都还在。所以上面这条分支已经发生：现行规则偏保守。按 D10，protected internal 不列出（见 15.11）。

### 15.3 字段

**现状**：工具不读字段（不访问 `TypeDef.Fields`）。A 组 `PropEdge` 已测：只有公开字段的内部类不列出。

**预期分类**：字段**不分类**：不列出，不计数，报告不变。
- 理由：STJ 默认 `IncludeFields = false`（我记得的，未核实）。字段不参与默认序列化，所以不会因保护变成 `{}`。
- 与第 5.2 节"字段不计"一致。

**预期输出**：报告不变。

**待探针 G-1**（只用 STJ 自带选项，不新增依赖；固定装置 `edge\Edge.cs` 的 `OnlyFieldsDto { public int F = 2; }`）：`IncludeFields = true`，普通版与保护版各序列化一次。B 组把两次输出记为 INFO：只记录，不计通过或失败。
- 预测：普通版 `{"F":2}`。保护版未测（推断：字段也可能被隐藏，输出 `{}`）。
- 若保护版是 `{}`：开启 IncludeFields 的程序有风险，需要你决定（D3）。
- **实测（修订 4）**：基准里保护版在 G-1 之前已经崩溃，所以基准没有 G-1 的保护版输出。临时诊断（副本，未入库）得到保护版输出 `{"A":2}`：字段被改名，不是 `{}`。`OnlyFieldsDto` 是内部类（`edge\Edge.cs`），所以这是 HidePrivateApi 对内部类成员改名的结果。见 15.10。

**工具没有覆盖的字段风险**：
- Avalonia 的 x:Name 字段（见 15.5 的 AV-2）。
- Newtonsoft.Json 默认序列化公开字段（我记得的，未核实）。测它需要新依赖，先征得同意。
- 目标程序到手后，先搜索源码里的 `IncludeFields` 和 Newtonsoft 引用，再决定要不要做字段检查。

### 15.4 非公开基类派生的类

**现状**：工具只看类型自己声明的属性（`t.Properties`，第 293 行）。
- `B` 是 internal 且有公开属性：`B` 被列为高。工具只看 `T` 自己声明的属性，所以 `T` 本身没有属性时不被列出。
- `T` 继承了 `B` 的公开属性。若 `B` 的访问器被隐藏（第 2 节的 (b)），`T` 的 STJ 输出也会是 `{}`。NS-3 的保护版实测如此（`T` 没有自己的属性；见 15.11 第 3 点）。

**预期分类（D4，2026-12-25 用户确认）**：
1. **规则 2（保留）**：非公开派生类（声明为 internal、private protected 或 private）继承了非公开基类（同样三种声明）的公开实例属性 → 留在 **高** 组，不论派生类自己有没有属性，并多写一行"继承的公开属性"。protected internal 基类按公开处理（D10，见 15.11 第 1 点），不属于这一条。
2. **规则 1（撤销，不新增 [高·继承] 组）**：在公开的顶层类或公开的外层类里，声明为 public、protected 或 protected internal 的类不能派生自非公开基类（CS0060，已编译验证）。例外：嵌套在**非公开**外层类里的类可以这样做（已编译验证，2026-12-25）。工具只看类型自己的声明，会把这种公开类当作公开而不列出。**决定（2026-12-25，用户确认）：工具改为按有效可见性判断。** 类型的有效可见性是它自己和所有外层类型的可见性的组合：只要它或任一外层类型声明为 internal、private protected 或 private，它就是非公开的（与 `IsObfPublic` 的口径相同）。规则 2 中的"非公开派生类"和"非公开基类"都按这个口径判断，因此 internal 外层里的公开嵌套类也会计入规则 2。**2026-12-27 已实现**：`ReadInherited` 改为按有效可见性判断（派生类用 `IsObfPublic(t)`，每个基类用 `!IsObfPublic(cur)`；Avalonia 命名空间的判断不变）。实现前先补了 N 组基准：修复前 N1–N4、N6、N7 FAIL，N5 和 N8 PASS；修复后全部 PASS（见 15.14）。
3. 沿继承链向上找：`T : Mid : B`，只要 `B` 是非公开基类、声明了公开属性，并且 `T` 经由 `Mid` 继承了它 → 按第 1 条计入。
4. 基类在 Avalonia 规则的命名空间里 → 该基类的属性不计（它不被改名，同第 5.2 节）；继续向上找。
5. 基类在其它 DLL 里 → 不查。工具不解析其它程序集，只读本 DLL 的元数据。
6. 派生类覆盖了基类的属性（override 或 new）→ 不计这一项，以派生类的声明为准。`new` 隐藏的情况未测，可能漏报。

**不变的情况**：
- 公开基类的属性：不列（A 组 `InheritedOnly`；B 组 PropInheritedFromPublicBase）。
- 非公开派生类，基类没有公开属性：不列。

**预期输出**（不新增组，不新增类别）：规则 2 的类留在高组，条目下多写一行"继承的公开属性"（声明在基类上）。例如 `InhDerivedInt`（基准 C10）：

```text
  2. CtorCheck.Edge.InhDerivedInt  [internal]
     继承的公开属性（声明在 CtorCheck.Edge.InhBaseInt 上）: Name
```

基类 `InhBaseInt` 照常列为高，它的条目格式不变。汇总不变：`汇总: 高 H，低 L`，继承行不单独计数。

（嵌套类的名字用 `/` 分隔，与现行报告相同，例如 `CtorCheck.Edge.OuterC/IntDerivedC`。）

**待探针 C-1**（B 组新增；固定装置在 `edge\Edge.cs` 的 `OuterC` 和 `OuterAv`）。C# 规定派生类的可访问性不能比基类窄（CS0060），所以原来的写法（公开类派生自内部基类，如 `public class PubFromInt : IntBase`）编译不过（2026-12-25 编译时报过这个错误）。改用嵌套类，按可访问性选修饰符（以下预测写于修订 4 之前；撤回条件和规则编号是旧版的，D4 确认后不再适用）：
- C-1a `DerivedC`（protected，继承 protected internal 的 `BaseC`）。预测：普通版 OK，保护版 FAIL（属性个数 0，即 `{}`）。若保护版 OK，撤回第 1–3 条。
- C-1b `DeepC`（protected，继承 `DerivedC`）。预测：与 C-1a 相同。
- C-1c `IntDerivedC`（internal，继承 `BaseC`，没有自己的属性）。预测：保护版 FAIL。（D10 之后 `BaseC` 按公开处理，不属于 D4 规则 2，所以不列出，也不带继承行。）
- C-1d `OverC`（protected，override 了 protected internal 的 virtual 属性 `BaseV.Name`）。预测：保护版 OK（被覆盖，不计）。
- C-1e `DerivedAv`（internal，继承 `Avalonia.Fake.AvOuter.AvBase`，该命名空间在 Avalonia 规则内）。预测：保护版 OK（规则 4：基类不被改动，属性不计）。新增。
- `DerivedAv` 不能写成 protected：protected 嵌套类的访问域包括其它程序集里从 OuterAv 派生的类型，比 AvBase（protected internal）的访问域大，会报 CS0060。
- **实测（修订 4）**：C-1a–e 的保护版在创建对象时就抛 MissingMethodException，没有走到 STJ。C-1a 的消息是找不到 `BaseC.set_Name`；C-1b–e 只记录了异常类型名。所以 STJ 对这些属性会怎样仍未测。规则 2 的 STJ 行为由 NS-3 测到（NS-5 是同一个内部类型但不继承，结果相同；见 15.11 第 3 点）。D4 原来的撤回条件（C-1a 保护版 OK）不再适用（见 15.4 第 2 条）。见 15.10。

### 15.5 Avalonia 数据绑定反射

**现状**：
- Avalonia 规则只跳过 `Avalonia.*` 和 `CompiledAvaloniaXaml.*` 命名空间（第 5.2 节）。其它类型照常检查。
- 目录模式会分析 Avalonia 的 DLL。其中不在 2A 规则内的类型会照常列出；2A 规格第 14.5 和 14.10 节记录了这个缺口（约 697 个类型）。

**预期分类**：
- 绑定反射依赖公开访问器，与 STJ 的前提相同（推断，未查 Avalonia 源码）。所以非公开类型上的公开属性仍为 **高**，不另设类别。
- 工具不读 XAML，不知道哪些类型被绑定。所以所有符合条件的类型都列出，不因为"可能不被绑定"而排除。
- Avalonia 程序集中不在规则内的类型：照常列出，不排除。列出它们正是这个工具的用途：把 2A 的已知缺口变成可见的列表。不新增排除规则（与 2A 的决定一致）。

**预期输出**（D5）：
- 如果 DLL 引用了名字以 `Avalonia` 开头的程序集，并且 DLL 本身的文件名不以 `Avalonia` 开头（按文件名判断），在该 DLL 的段落里（"目标框架"行之后）加一行：

```text
提示: 本程序集引用了 Avalonia。Avalonia 的数据绑定可能用反射读取公开属性；本工具不读取 XAML，无法判断哪些类型被绑定。本段列出的非公开类型若被绑定，同样可能受影响（未测）。
```

- 提示行的文字（2026-12-25 决定）：改为"本段列出的"。提示行位于"目标框架"行之后、列表之前，所以"上面"不准确。**2026-12-27 已实现**：输出改为"本段列出的"，基准 X6 先红后绿（见 15.14）。
- Avalonia 自己的 DLL 不加这一行。
- 测试（X 组）：`x\Avalonia.Stub.cs` 编译为 `Avalonia.Stub.dll`（文件名以 Avalonia 开头，本身不引用 Avalonia，应没有提示行）；`x\UsesAvalonia.cs` 引用它，编译为 `UsesAvalonia.dll`（应有提示行）；同一份源码再编译为 `Avalonia.UsesStub.dll`（引用它，但文件名以 Avalonia 开头，应没有提示行）。

**依据**：2026-11-01 的 ConfuserEx 测试中，rename 改掉了 `CompiledAvaloniaXaml` 里按名字反射访问的字段，运行时抛出 MissingFieldException。这说明 Avalonia 确实有按名字的反射。绑定反射在 Obfuscar 下的效果未测。

**已知限制（D5，2026-12-25 决定：本次不做）**：AV-1 和 AV-2 先不做，记为已知限制。
- AV-1：.NET 8 Avalonia 测试程序，视图模型是非公开类、有公开属性，绑定到界面。保护后界面显示是否正确。需要界面才能检查值（读取文字或截图）。
- AV-2：私有 x:Name 字段。早先的 .NET 8 Avalonia 测试程序（不在仓库内）里，`Greeting` 字段被 KeepPublicApi 保留，所以私有字段被改名的情况没有覆盖。
- 两项都需要界面运行；只检查窗口出现，可以不动鼠标。如果用 Avalonia.Headless，那是新依赖，需要你同意。

### 15.6 内部错误（退出码 70）

**现状**（`Program.cs`）：
- `Main` 捕获所有未预料的异常，输出"内部错误（类型名）"，返回 70（第 39–47 行）。
- `AnalyzeFile` 中，分析阶段的异常，或复核读取（检查前后 SHA256 是否一致）时的异常，返回 70（第 198–213 行）。SHA256 不一致时输出"检查期间输入文件被改动，结果作废"。
- 文件夹模式下，70 立即结束整个运行，不写报告，已检查过的 DLL 的结果也丢弃。
- 读取阶段（dnlib 解析，`ReadModel`）的任何异常都记为 65，包括内存不足。

**预期分类与输出**：

| 情况 | 退出码 | stderr | 报告 | 与现状 |
|---|---|---|---|---|
| (c) 检查期间输入被改动（前后 SHA256 不同） | 70 | `检查期间输入文件被改动，结果作废: <文件名>` | 不写 | 相同 |
| (c') 复核读取失败（如被锁定） | 70 | `内部错误（IOException）` | 不写 | 相同（第 7 节的 70） |
| (b) 分析阶段异常（代码中输入不会触发） | 70 | `内部错误（<类型名>）` | 不写 | 相同 |
| (a) 目录无法列出（权限不足） | **66** | `无法读取文件夹（<类型名>）` | 不写 | 现状为 70（D7） |
| (a') 标准输出写入失败（如管道提前关闭） | **73** | `无法写出报告` | 不写 | 现状为 70（D7） |
| (a'') 错误输出本身写入失败 | 70 | 无（错误输出不可用） | — | 现状：未处理异常，退出码不是 70（D7） |
| (a''') `--out` 文件写入失败（写入中途） | 73 | `无法写出报告文件（<类型名>）` | 可能已被截断或只写了一部分（已知限制） | 相同（见 15.6 的已知限制） |
| 读取阶段异常（dnlib 解析，含内存不足） | 65 | `不是可读的托管 .NET 程序集（…）` | — | 相同；内存不足按 70 更合理，记为已知限制，不改 |

**失败时的已有报告（D9）**：`--out` 指向已存在的文件时，分析阶段的任何失败（退出码 64、65、66、70 的情况）都不删除、不改动它，因为它可能是用户的文件。写入阶段有一个已知限制，见下。stderr 写出原因。使用者必须看退出码，不能只看文件是否存在。

**已知限制（写入阶段，2026-12-25 决定：记为已知限制，不改代码）**：报告用 `File.WriteAllText` 写出，它在打开文件时就会截断已有文件。如果写入中途失败（例如磁盘已满），`--out` 指向的旧文件可能已经被截断或只写了一部分，工具仍返回 73。本工具不做临时文件加原子替换，所以这种情况不满足"任何失败都不改动已有文件"。这是代码阅读的推断，没有测试（测试需要磁盘写满或中断写入）。

**测试（E 组新增 E14–E16）**：
- **E14 输入被改动（情况 c）**：不确定性测试。两个版本只有 PE 头里的 TimeDateStamp 一个字节不同（长度相同，都是合法的托管程序集）。先各运行一次，都必须退出码 0（E14-pre）。后台作业用临时文件加原子替换（`File.Replace`）在两个版本之间反复切换。运行 20 次，每次用新的 `--out` 路径，记录退出码、stdout、stderr 和报告是否存在。（方法从"末尾多一个字节"改为"TimeDateStamp 一个字节"：末尾字节是否被 dnlib 接受未测；改时间戳不影响解析，所以改用它。）
  - 通过条件：(1) 至少 1 次退出码为 70，且退出码 70 的运行都没有报告、stdout 为空、stderr 为"检查期间输入文件被改动"（情况 c）或"内部错误（IOException）"（情况 c'），并且至少一次是情况 c；(2) 退出码为 0 的运行，报告中的 SHA256 与两个版本之一相同；(3) 退出码只能是 0、65、66 或 70（原子替换不会读到写了一半的文件；允许 65 只是以防万一）。
  - 20 次都没有触发 70：记为 **NOT RUN**，不记为 PASS。
  - **实测（修订 4）**：E14-pre 通过（基准的两处缺陷已修，见 15.10）。E14 本次：退出码 70 一次（情况 c′），情况 c 为零，按"条件没有出现"记为 NOT RUN。
- **E15 目录无法列出（情况 a）**：用 icacls 拒绝当前用户读取基准临时目录里的一个文件夹（不需要管理员权限；先用 `Directory.GetFiles` 确认确实被拒绝，确认不了就记 NOT RUN）。预期 66。现状为 70，所以红跑时 E15 会失败；这是要修的缺陷（D7）。
- **E16 失败时不删旧报告**：`--out` 指向一个已有的、带标记文字的文件；输入用与 E5 相同的截断 DLL（退出码 65）。通过条件：退出码 65，旧文件内容不变。
- **不写测试**：情况 (b)、(a') 和 (a'')。要稳定制造它们，需要测试钩子或被关闭的管道；只靠代码审查覆盖（D6）。

### 15.7 需要你决定的事项（2026-12-25 用户确认：D1、D3、D5–D9 按推荐；D2 按 D10 改定，D4 按改定执行，见下表）

| 编号 | 事项 | 推荐 | 备选 |
|---|---|---|---|
| D1 | 接口 | 不列出，计入跳过；若 I-1 探针失败，改为高 | 继续列出（噪声多，但不漏报） |
| D2 | protected internal | 维持非公开（高/低）；V-1 探针后再定。2026-12-25 改定为不列出（见 15.10 的 D10） | 改为公开（需要探针结果支持） |
| D3 | 字段 | 不列出（与现行规则一致）；G-1 探针后再定 | 新增 INFO 计数行（只数，不列名） |
| D4 | 继承的公开属性 | 2026-12-25 改定（用户确认，见 15.4）：非公开派生类留在高组，多写一行“继承的公开属性”；撤销 [高·继承] 组 | 原推荐（已撤销）：新增 [高·继承] 组 |
| D5 | Avalonia | 不新增排除；加提示行；AV-1、AV-2 先不做，记为已知限制（2026-12-25） | 现在就做 AV-1、AV-2（需要界面，可能需要新依赖） |
| D6 | 70 的 (b)、(a')、(a'') 分支 | 不加测试钩子，靠代码审查 | 加只在测试时生效的钩子（产品代码会多出测试分支） |
| D7 | 现状偏差：(a) 应为 66，(a') 应为 73，(a'') 应有 try | 修正（小改动；E15 会红跑） | 保持 70，记为已知限制 |
| D8 | 构造函数行写访问级别 | 写，例如 `.ctor(int x) [protected internal]` | 不写 |
| D9 | 失败时的已有报告 | 不删不改 | 失败时删除（不推荐：可能删掉用户的文件） |

### 15.8 对前文的影响（写代码时一并修改；本次红跑前没有改动前文）
- §4 输出：继承行（规则 2；不新增组，汇总不变）、跳过行的接口计数、Avalonia 提示行、构造函数访问级别（D8）。
- §5.1：第一道筛选加上"继承的公开属性（非公开基类）"。
- §5.2：公开属性的定义改为"声明在本类型上，或继承自同一 DLL 中的非公开基类"（15.4）；接口排除。
- §5.3：不新增 [高·继承] 类别（D4 撤销）。
- §7：66、73、70 的条件（D7）。
- §8：接口、覆盖、基类在 Avalonia 命名空间的边界。
- §10：删去已解决的未测项（接口、字段、继承）；protected internal（V-1）和 Avalonia（AV-1、AV-2）保留。
- §11：新增组 I（接口）、V（protected internal）、G（字段）、C（继承链）、X（Avalonia 提示），以及 E14–E16。

### 15.9 本修订不做的事
- 2026-12-25 确认后只写了固定装置、B 探针和基准，没有改工具（`Program.cs`）。工具代码等红跑结果确认后再写。
- 不加新依赖（Newtonsoft.Json、Avalonia.Headless 都需要你同意）。
- 不改保护规则（HidePrivateApi 等），不改 2A、2B。
- STEP 3（GitHub 搜索）在确认后做；这次没有做。
- 没有提交。

### 15.10 修订 4：红跑结果（2026-12-25）和待你确认的事项

**状态：D10–D13 已确认（2026-12-25，按推荐）。** 本节记录的是第一次红跑（退出码 1）：21 项 FAIL，1 项 NOT RUN（E14），其余通过。当时工具（`Program.cs`）和基准预期都没有改。之后按 D10–D13 改了预期和探针，结果见 15.11。D4 于 2026-12-25 确认，见 15.4 和 15.12。下面的表格保留原文。

**1. 按预期失败的工具检查（13 项，工具尚未实现）**
- 接口：I1、I4（D1）。
- 构造函数访问级别：V2、V4、V5（D8）。
- 继承组：C2、C3、C4、C8、C9（D4）。
- Avalonia 提示行：X1、X4（D5）。
- 目录无法列出：E15，现为 70，应为 66（D7）。

**2. 探针与预测不符（8 项）**

| 编号 | 预测 | 实测 |
|---|---|---|
| V-1a（protected internal 嵌套类） | 保护版 FAIL | 保护版 OK。报告里参数名 `x` 和属性 `X` 都保留 |
| V-1c（protected internal 构造函数，加 [JsonConstructor]） | 保护版 FAIL | 保护版 OK |
| C-1a–e（继承的公开属性，5 项） | C-1a/b/c 保护版 FAIL（STJ）；C-1d/e OK | 保护版在创建对象时抛 MissingMethodException，没有走到 STJ |
| B0-4（保护版整体运行） | 退出码 0，输出 28 行 | 退出码 -532462766（未处理异常），22 行。原因是 C-1a 的崩溃 |

I-1（接口的内层属性）、V-1b、H/N/L 组与预测一致。G-1 只记录，基准里保护版没有输出（见 3）。

**3. 新发现**
- **保护版的 set 访问器崩溃（C-1）**：`OuterC` 的工厂方法给派生类对象设置 `Name`，`Name` 声明在 `protected internal` 嵌套基类 `BaseC` 里。保护版抛 `MissingMethodException: Method not found: 'Void BaseC.set_Name(System.String)'`。C-1b–e 也抛 MissingMethodException（只记录了类型名）。原因未查明，推测是 Obfuscar 改了 set 访问器的名字，而调用处没有同步（此推测后来被 C-1e 的结果否定，见 15.11 第 2 点）。范围未知：被调用的 set 都声明在 protected internal 基类上，调用都在外层类的工厂方法里；internal、protected 基类，以及其它位置的调用都没测。这影响的是 `bs.exe` 的保护输出本身，不只是本工具的分类。
- **基准探针的结构问题**：`tests\test_files\ctor_param_check\b\Program.cs` 的 `Main` 先调用工厂方法（如 `OuterC.MakeDerivedC()`），再把结果传给 `Run`。工厂抛异常时发生在 `Run` 的 try 之外，进程被终止，后面的用例没有输出。
- **临时诊断（副本，未入库）**：把工厂调用放进 try 后，C-1a–e 都是 `create:MissingMethodException`；G-1 的保护版输出 `{"A":2}`。

**4. 基准的两处缺陷（已修，预期没有改）**
- E14 的变体 DLL 和报告放在同一文件夹，`--out` 位于输入文件夹之内，工具返回 64（R3）。现在变体放在 `e14_var\` 子文件夹。
- 后台替换用 `File.Replace(…, $null)`：Windows PowerShell 5.1 把 `$null` 传成空路径，3758 次都失败，而 `catch { }` 把错误吞掉了。现在给了真实的备份路径，并记录成功和失败次数。修后：成功 22 次，失败 0 次。

**5. E14 结果**：工具退出码 66 共 19 次，70 共 1 次（情况 c′，读取失败），情况 c 为 0 次。按"条件没有出现"记为 NOT RUN。20 次的方法测不到情况 c。

**6. 决定（D10–D13 已确认，按推荐；D4 另见下）**

| 编号 | 事项 | 推荐 | 备选 |
|---|---|---|---|
| D10 | protected internal 的 STJ 风险 | 按实测当作不受影响，和 protected 一样不列出（参数名和属性都没有被隐藏）。这只针对 STJ，不包括 D11 的崩溃 | 维持现行规则（保守，多报） |
| D11 | set 访问器崩溃的范围 | 先加 V-2 探针再动工具：protected internal、protected、internal 嵌套基类，分别测外层类、派生类、Main 中的 set 调用；红跑后再定 | 不查，在 USAGE 里写"保护版在某些继承结构下可能崩溃" |
| D12 | B 探针的结构 | 工厂调用放进 try，每个用例都有结果；C-1 的 FAIL 写明原因（如 create:MissingMethodException），避免换了原因也通过；另加一组不用 setter 的基类（构造函数给私有字段赋值，公开属性只读），单独测 STJ 的继承行为 | 保持现状（在 C-1a 处终止） |
| D13 | E14 情况 c | 保持 NOT RUN，靠代码审查（同 D6） | 增加次数或换方法（需要工具内钩子，违反 D6） |

- **D4（继承组）暂缓（未经你确认）**：C-1 没有测到 STJ 的继承行为。D4 的撤回条件（C-1a 保护版 OK）没有出现，也没有证明它会出错。由 D12 的 NS 组结果决定，见 15.11 第 4 点。
- **D3（字段）推荐不变**（不列出）。但诊断显示开启 IncludeFields 后 JSON 键名会变（`F` → `A`）。如果目标程序用 IncludeFields，这一点需要你知道。

**7. 本节没有改动的内容**：工具代码、基准的预期、第 11 节的基准清单。等你确认后再改。（以上是第一次红跑时的记录；之后的改动见 15.11。）

### 15.11 修订 4 的结果：D10–D13 按推荐执行后的基准（2026-12-25）

**状态：D10–D13 已确认（按推荐，2026-12-25）。** 基准已按 D10–D13 改写并重跑：FAIL 13 项（全部是工具尚未实现的检查），NOT RUN 1 项（E14），B 组全部 PASS，INFO 11 行（G-1 和 V-2）。工具（`Program.cs`）没有改。**D4 已确认（2026-12-25，见 15.4 和 15.12）。**

**1. D10：protected internal 不列出**
- 类型和构造函数上的 protected internal 按公开处理，不列出。依据：V-1a、V-1c、NS-4 的保护版都是 OK（参数名和属性保留）。这只针对 STJ 的参数名和属性隐藏，不包括第 2 点的 set 崩溃。
- 基准改动：V1、V3 改为不列出；V2 检查新增的内部类 `InternalPICtor`（`edge\Edge.cs`）的构造函数行写 `[protected internal]`（D8）；V4 检查它为 [高]、标签 [internal]；C1–C4、C7 改为不列出；C8 的集合为高 {FieldAndProp、FooInt、InternalPICtor、OuterPP/PP、PIMixed}、低 {}、继承 {}；C9 的汇总行为 `汇总: 高 5，低 0`。
- 派生的结论：第 15.4 节的规则 1 在一般代码里不会出现（CS0060：派生类的可访问性不能比基类宽，而 protected internal 现在按公开处理）；嵌套类的例外见 15.4 第 2 条。

**2. D11：set 访问器的崩溃范围（V-2 探针，`b\Probes.cs` 的 `OuterS`）**

| 调用位置 | 嵌套类（各有 `Name {get;set;}`） | 保护版结果 |
|---|---|---|
| 外层类的工厂方法（S-PI-1/2、S-P-1/2、S-I-1/2） | protected internal、protected、internal，包括派生类 | 全部 FAIL：`create:MissingMethodException` |
| Main（S-PI-3/4） | protected internal，包括派生类 | OK，JSON 正确 |
| Main（S-I-3/4） | internal，包括派生类 | OK，但 JSON 为 `{}`（属性被隐藏，静默丢失，与 H-InternalPropsOnly 相同） |

- 结论：只有"外层类里设置非公开嵌套类的 set 访问器"会崩溃（protected internal、protected、internal 三种都崩溃）。与是否派生无关。从 Main 调用不崩溃。外层类里的构造函数调用（NS 组的 `new`）也不崩溃。公开嵌套类在外层类里设置也不崩溃（V-3，见 15.12 第 5 点），所以原先的"与嵌套类的访问级别无关"不成立。
- 第 15.10 节第 3 点的推测（Obfuscar 改了 set 访问器的名字，调用处没有同步）已被否定：C-1e 的基类在 Avalonia 规则的命名空间里，按规则不改名，它的保护版也崩溃。原因未查明。
- V-3 已测（见 15.12 第 5 点）：顶层类的 set、类自己的 set、公开嵌套类的 set、公开嵌套类的 get 和普通方法。未测：外层类读取或调用非公开嵌套类的成员。

**3. D12：B 探针的结构和 NS 组**
- 所有创建对象的表达式都放进 `Func<object>`，由 `TryMake` 在 try 中调用。创建时的异常记为 `FAIL|create:<异常类型名>`，之后的用例照常运行。B0-4 现在退出码 0、输出 43 行 CASE（之前在 C-1a 处终止）。
- C-1a–e 的保护版 FAIL，原因检查为 `create:MissingMethodException`（基准的 ProtReason）。
- NS 组（`Probes.cs` 的 `OuterN`，判定）：基类只有 get，没有 set；在外层类里创建对象，只做序列化，检查根对象的属性个数（期望 1）。

| 编号 | 类型 | 普通版 | 保护版 |
|---|---|---|---|
| NS-1 | protected 派生类，基类 protected internal（只读） | OK | OK |
| NS-2 | internal 派生类，基类 protected internal（只读） | OK | OK |
| NS-3 | internal 派生类，基类 internal（只读） | OK | FAIL，PropCount0Expected1 |
| NS-4 | protected internal 类型本身（只读） | OK | OK |
| NS-5 | internal 类型本身（只读） | OK | FAIL，PropCount0Expected1 |

- 结论：没有 set 调用时没有崩溃，所以第 2 点的崩溃与 set 调用有关，与继承、与外层类创建对象无关。STJ 的属性丢失只出现在只读属性声明在 internal 类型上的情况（NS-3、NS-5）。

**4. D4 的结论（2026-12-25 用户确认）**
- 规则 1（公开或受保护的派生类继承非公开基类的属性）：一般代码里不会出现（CS0060，见 15.11 第 1 点）；嵌套类的例外见 15.4 第 2 条。
- 规则 2（非公开派生类继承非公开基类的公开属性）：保留。NS-3 的保护版输出 `{}`，有实测支持。
- 改定：非公开派生类留在高组，多写一行"继承的公开属性"；撤销 [高·继承] 组。第 15.4 节已按此更新。
- 基准：规则 2 的工具级检查（C8、C9、C10，`InhDerivedInt`）见 15.12。工具还没有实现，所以这三项现在会失败。

**5. 下一步**
- 第 2 点的影响范围未定。它是 bs.exe 保护输出的问题，不是工具分类的问题，工具检查不到它。推荐先加 V-3 探针（顶层类的 set 调用，包括从另一个类调用和 `this.X = …`；嵌套类的 get 访问器和普通方法），再决定是否报告给 Obfuscar，以及 USAGE 是否写限制。V-3 已加（见 15.12）；结果确认前工具代码不改。

**6. D13**：E14 情况 c 保持 NOT RUN。E14 的判定已按此实现：只有情况 c′（退出码 70，读取失败）而没有情况 c 时，记为 NOT RUN，不记为 PASS。本次：退出码 70 一次（情况 c′），66 共 19 次，情况 c 为 0 次。

**7. 本次基准结果（退出码 1，失败合计 14，其中 NOT RUN 1）**
- FAIL 13 项，都是工具尚未实现的检查：I1、I4（D1）；V1、V2、V3、V5（D8、D10）；C1、C7、C8、C9（D10）；X1、X4（D5）；E15（D7：现为 70，应为 66）。V4 通过（当前工具已正确列出 InternalPICtor）。
- NOT RUN 1 项：E14（D13）。
- B 组全部 PASS：B0-1 至 B0-4、B-tool、H、N、L、I-1、V-1a 至 V-1c、C-1a 至 C-1e（原因检查）、NS-1 至 NS-5。
- INFO 11 行：G-1（普通版 `{"F":2}`，保护版 `{"A":2}`）和 V-2 的 10 行（第 2 点）。

**8. 没有改动的内容**：工具代码（`Program.cs`）、保护规则（HidePrivateApi 等）、2A、2B。没有提交。

### 15.12 D4 确认、CS0060 核对和 V-3 探针（第二轮，2026-12-25）

**状态：D4 已确认（2026-12-25）。V-3 探针已加，基准已改并运行（2026-12-25，结果见第 5 点）。工具（`Program.cs`）没有改。**

**1. D4 规则 2 的固定装置和检查**
- `edge\Edge.cs` 新增 `InhBaseInt`（internal，`public string Name { get; set; }`）和 `InhDerivedInt : InhBaseInt`（internal，没有自己的属性）。
- 基准 C8：高组集合增加这两项，共 7 项。C9：`汇总: 高 7，低 0`（继承行不计数）。
- 新增 C10：`InhDerivedInt` 为 [高]，标签 [internal]，有一行"继承的公开属性（声明在 CtorCheck.Edge.InhBaseInt 上）: Name"。
- 当前工具不写继承行，也不列出 `InhDerivedInt`（它没有自己的属性），所以 C8、C9、C10 预计失败。这些是工具未实现的检查，不是探针结果。

**2. CS0060 的核对（已编译验证，2026-12-25）**
- 临时项目（不入库）的编译结果：
  - 公开顶层类派生自 internal 基类：CS0060。
  - 公开外层类里的公开、受保护、受保护内部的嵌套类派生自 internal 基类：CS0060。
  - 公开外层类里的 private protected 或 internal 嵌套类：可以编译。
  - internal 外层类里的 public、protected、protected internal、private protected 嵌套类：都可以编译。
- 结论已写进 15.4 第 2 条。工具按类型自己的声明判断，所以 internal 外层里的公开嵌套类（派生自 internal 基类）会被当作公开而漏报。当时是已知的漏报，没有为它加测试；2026-12-25 决定改为按有效可见性判断，2026-12-27 已实现并加 N 组测试（见 15.4 第 2 条、15.14）。

**3. V-3 探针：set 访问器崩溃的范围（第二轮）**
- 15.11 第 2 点的结论没有覆盖：顶层类的 set、类自己的 set（`this.X = …`）、嵌套类的 get 和普通方法。V-3 逐项测它们。
- `b\Probes.cs` 新增 `V3TopPub`（公开顶层类）、`V3TopInt`（内部顶层类）、`V3Caller`（另一个顶层类，工厂方法）、`V3Outer`（外层类，公开嵌套类 `V3Nested`）、`V3GetOuter`（嵌套类 `V3GetNested`，只读）、`V3MethOuter`（嵌套类 `V3MethNested`，普通方法）。`b\Program.cs` 的 V3 行用 `RunInfoF` 调用：只记录（INFO），不计 PASS 或 FAIL。

| 编号 | 调用方 | 被访问的成员 | 预测（推断，未测） |
|---|---|---|---|
| TopPublicSetByOtherClass | 另一个顶层类 `V3Caller` 设置 | 公开顶层类 `V3TopPub.Name` | OK，`{"Name":"ann"}` |
| TopPublicSetByMain | Main 设置 | 公开顶层类 | OK |
| TopInternalSetByOtherClass | 另一个顶层类设置 | 内部顶层类 `V3TopInt.Name` | OK，`{}`（同 S-I-3/4） |
| TopPublicSetSelfByMain | Main 调用 `SetSelf`，其中 `this.Name = v` | 公开顶层类 | OK |
| TopPublicMakeSelfStatic | 类自己的静态方法 `MakeSelf` 设置 | 公开顶层类 | OK |
| NestedPublicSetByOuter | 外层类 `V3Outer.MakeSet()` 设置 | 公开嵌套类 `V3Nested.Name` | FAIL（MissingMethodException）。理由：三种非公开嵌套类都崩溃，与访问级别无关；公开嵌套类未测 |
| NestedPublicSetByMain | Main 设置 | 公开嵌套类 | OK |
| NestedPublicSetSelfByMain | Main 调用 `SetSelf`，其中 `this.Name = v` | 公开嵌套类 | OK |
| NestedPublicGetByOuter | 外层类 `V3GetOuter.ReadNested()` 读取 | 公开嵌套类 `V3GetNested.Name`（只读） | OK，`"ann"` |
| NestedPublicMethodByOuter | 外层类 `V3MethOuter.CallNested()` 调用 | 公开嵌套类 `V3MethNested.Greet()` | OK，`"hi"` |

判读（运行前写定）：
- NestedPublicSetByOuter FAIL 且 TopPublicSetByOtherClass OK：崩溃限于外层类设置嵌套类的 set，与顶层类无关。
- TopPublicSetByOtherClass FAIL：崩溃不限于嵌套类；另一个类设置 set 也会崩溃。
- NestedPublicSetByOuter OK：公开嵌套类不受影响；崩溃只限非公开嵌套类。
- TopPublicSetSelfByMain 或 TopPublicMakeSelfStatic FAIL：类自己的 set（`this.X = …`）也会崩溃。
- NestedPublicSetSelfByMain OK 而 NestedPublicSetByOuter FAIL：崩溃只出现在外层类的调用里；嵌套类内部的 set 不崩溃。
- NestedPublicGetByOuter 或 NestedPublicMethodByOuter FAIL：崩溃不限于 set 访问器。
- TopInternalSetByOtherClass 的输出不是 `{}`：内部顶层类在另一个类里设置时的行为与 S-I-3/4 不同，需要单独看。

**4. 基准改动**
- C8、C9、C10（第 1 点）。
- B 组用例总数 43 → 53（V-3 的 10 行 INFO），"含 21 个 INFO"。
- V-3 INFO 循环（TopPublicSetByOtherClass、TopPublicSetByMain、TopInternalSetByOtherClass、TopPublicSetSelfByMain、TopPublicMakeSelfStatic、NestedPublicSetByOuter、NestedPublicSetByMain、NestedPublicSetSelfByMain、NestedPublicGetByOuter、NestedPublicMethodByOuter）：只记录，不计 PASS 或 FAIL。

**5. 结果（2026-12-25 运行，退出码 1）**

- 基准：失败合计 15，其中 FAIL 14、NOT RUN 1。FAIL 14 项全部是工具尚未实现的检查：I1、I4、V1、V2、V3、V5、C1、C7、C8、C9、C10、X1、X4、E15。NOT RUN 是 E14（按 D13 保持）。C10 是新增的规则 2 检查，失败的原因是工具不写继承行。
- B 组全部 PASS，37/37（含 B0-3、B0-4 各 53 行输出，其中 21 行 INFO）。其它组没有新的失败。
- V-3 结果（保护版；普通版 10 项全部 OK）：

| 编号 | 预测（保护版） | 实测（保护版） | 符合 |
|---|---|---|---|
| TopPublicSetByOtherClass | OK | OK，`{"Name":"ann"}` | 是 |
| TopPublicSetByMain | OK | OK，`{"Name":"ann"}` | 是 |
| TopInternalSetByOtherClass | OK，`{}` | OK，`{}` | 是 |
| TopPublicSetSelfByMain | OK | OK，`{"Name":"ann"}` | 是 |
| TopPublicMakeSelfStatic | OK | OK，`{"Name":"ann"}` | 是 |
| NestedPublicSetByOuter | FAIL（MissingMethodException） | OK，`{"Name":"ann"}` | 否 |
| NestedPublicSetByMain | OK | OK，`{"Name":"ann"}` | 是 |
| NestedPublicSetSelfByMain | OK | OK，`{"Name":"ann"}` | 是 |
| NestedPublicGetByOuter | OK，`"ann"` | OK，`"ann"` | 是 |
| NestedPublicMethodByOuter | OK，`"hi"` | OK，`"hi"` | 是 |

- 判读（按第 3 点运行前写定的规则）：
  - NestedPublicSetByOuter 为 OK，所以"公开嵌套类不受影响；崩溃只限非公开嵌套类"成立。这与预测相反。
  - TopPublicSetByOtherClass、TopPublicSetSelfByMain、TopPublicMakeSelfStatic 都为 OK：顶层类的 set 和类自己的 set 都不崩溃。
  - NestedPublicGetByOuter、NestedPublicMethodByOuter 为 OK（都是公开嵌套类）。
  - TopInternalSetByOtherClass 为 OK 但输出 `{}`：另一个类设置内部顶层类时没有崩溃，但 STJ 输出丢失了属性（与 H-InternalPropsOnly 相同，静默丢失）。
- 崩溃的条件（只限已测的情况）：保护版中，外层类设置非公开嵌套类的 set 访问器时，创建对象抛出 MissingMethodException（S-PI-1/2、S-P-1/2、S-I-1/2，以及 C-1a–e 的工厂方法）。已测且没有崩溃的情况：Main 设置非公开嵌套类（S-PI-3/4、S-I-3/4）；另一个顶层类设置内部顶层类（TopInternalSetByOtherClass）；外层类设置公开嵌套类（NestedPublicSetByOuter）；类自己的 set（TopPublicSetSelfByMain、TopPublicMakeSelfStatic、NestedPublicSetSelfByMain）；外层类读取或调用公开嵌套类的成员（NestedPublicGetByOuter、NestedPublicMethodByOuter）。
- 未测：外层类读取或调用非公开嵌套类的成员。NestedPublicGetByOuter 和 NestedPublicMethodByOuter 用的都是公开嵌套类，所以非公开嵌套类的 get 访问器和普通方法是否崩溃，目前不知道。
- 对工具：没有影响。崩溃出现在 bs.exe 的保护输出里，只读检查工具看不到它。工具代码（`Program.cs`）没有改。根本原因仍未查明。
- **更正（2026-12-27，见第 15.15、15.16 节）：崩溃的范围。** 上面的"崩溃只限非公开嵌套类"、第 5 点的"崩溃的条件"，以及第 15.11 节结论中的"与是否派生无关"写宽了，以下面为准：
  - 崩溃限于**嵌套基类**的访问器。set 访问器的情形：外层公开类的工厂方法设置它时抛出 MissingMethodException，原因是调用处没有被改写（第 15.15 节第 4 点列出的用例）。get 访问器，以及内部嵌套基类的普通方法，也抛出 MissingMethodException；受保护和 protected internal 基类的普通方法没有崩溃（第 15.17 节）。
  - 外层公开类调用**非基类**的非公开嵌套类的成员时没有崩溃：set（NestedInternalSet 内部、NestedProtectedSet 受保护）、get（NestedInternalGet 内部、NestedProtectedGet 受保护）和普通方法（NestedInternalMethod、NestedProtectedMethod）都正常（第 15.16 节）。
  - 非基类的内部嵌套类，它的公开属性在保护版序列化后输出 `{}`，没有异常（NestedInternalSet，静默丢失）。这一点不受本更正影响。
  - 嵌套基类的 get 访问器和普通方法已测，结果见第 15.17 节。
  - 原有的实测记录不改；本更正只修正结论的范围。

### 15.13 工具实现（2026-12-25）

**状态：D1、D4、D5、D7、D8、D10 已按确认的决定实现；基准结果见下。** D5 和 D7 也一并实现：它们已确认，而且基准的 X 组和 E15 必须靠它们才能通过。

**基准结果（`tests\benchmarks\test_ctor_param_check.ps1`，2026-12-25，三次运行结果相同；最后一次在最终代码上）**：
- FAIL 0；NOT RUN 1（E14，按 D13 保持，不算通过）；退出码 1，原因只有 E14 的 NOT RUN。
- 各组：SETUP 3/3、A 28/28、I 5/5、V 8/8、G 3/3、C 10/10、X 5/5、B 37/37（另有 21 行 INFO）、R 5/5、E 16/17（E14 为 NOT RUN）、F 2/2、T 3/3、D 1/1。
- 手工复核 E15：`icacls` 拒绝读取后，标准错误为"无法读取文件夹（UnauthorizedAccessException）"，退出码 66，没有报告（与第 15.6 节 (a) 一致）。

**实现要点（对应的决定）**：
1. D1（接口）：接口不列出。有公开实例属性的接口计入跳过行的"接口 N 个"；跳过行顺序为：编译器生成、委托、接口、Avalonia 规则跳过。
2. D10（protected internal）：类型和构造函数上的 protected internal 按公开处理，不列出。公开属性的判断不变：只有 public 访问器算公开。
3. D8（访问级别）：构造函数行写访问级别，例如 `.ctor(int x) [protected internal]`。
4. D4（规则 2）：非公开派生类（internal、private protected、private）继承的公开实例属性，如果声明在非公开基类上，则留在高组，并写"继承的公开属性（声明在 X 上）"一行。沿继承链向上找；基类在 Avalonia 规则的命名空间里则不计；派生类或较近的类声明了同名属性则不计；基类不在本 DLL 里则停止。第一道筛选同时计入这种类型。
5. D5（提示行）：DLL 引用了名字以 Avalonia 开头的程序集，并且 DLL 文件名不以 Avalonia 开头，就在"目标框架"行之后加第 15.5 节的提示行。
6. D7（退出码）：文件夹无法列出 → 66，stderr 为"无法读取文件夹（类型名）"；标准输出写入失败 → 73；错误输出写不出去时不再崩溃，退出码仍为 70。（a'）和（a''）没有测试，只靠代码审查（D6）。

**未做、待决定，或已知限制**：
- E14 保持 NOT RUN（D13）。2026-12-25 用户接受 NOT RUN 算作绿（见 D13）。
- 第 15.4 节第 2 条的漏报（CS0060 的嵌套例外：公开的嵌套类派生自非公开基类，外层非公开）：已决定（2026-12-25）：按有效可见性判断（见 15.4 第 2 条）。2026-12-27 已实现，并补了 N 组基准（见 15.14）。
- 提示行的文字写"上面列出的非公开类型"，但提示行位于"目标框架"行之后，列表在它的下方。本次按第 15.5 节原文保留；2026-12-25 决定改为"本段列出的"（见 15.5），2026-12-27 已实现（见 15.14）。
- 第 8 步交叉审查（2026-12-25，DeepSeek，不开深度思考）：找出 1 条真实缺陷，就是第 15.4 节第 2 条的 CS0060 漏报（`ReadInherited` 的两处判断：源码第 555 行和第 563 行）。其余条目经核对后撤回或不是缺陷。Claude 审查按 2026-12-21 的决定未做。第 6 步的自查已做。

### 15.14 CS0060 有效可见性修复（2026-12-27）

**改动**（`src\dotnet\ctor_param_check\Program.cs`，只改 `ReadInherited` 和它用到的判断）：
- 派生类的判断：`IsNonPublicDeclared(t.Attributes)` 改为 `IsObfPublic(t)`。类型或任一外层类型不是 public、protected 或 protected internal 时，才继续往下找继承的属性。
- 基类的判断：`IsNonPublicDeclared(cur.Attributes)` 改为 `!IsObfPublic(cur)`。Avalonia 命名空间的判断不变（规则 4）。
- 删除不再使用的 `IsNonPublicDeclared`。
- 不变：公开属性的定义（5.2）、覆盖（规则 6）、基类不在本 DLL 里（规则 5）、接口和委托的排除、报告格式。

**基准**（`tests\benchmarks\test_ctor_param_check.ps1` 的 SETUP-4 和 N 组；固定装置 `tests\test_files\ctor_param_check\n\Nested.cs`，用 csc 编译，C# 5）：
- 顺序：先补基准（STEP 2），确认它在修复前失败，再改代码。
- 红跑（改代码前，2026-12-27）：SETUP 4/4；N 2/8，N5 和 N8 PASS，N1、N2、N3、N4、N6、N7 FAIL（与预测一致）；其它组与 2026-12-25 相同（E14 NOT RUN）。
- 绿跑（`build.ps1` 重编译后，2026-12-27）：SETUP 4/4，A 28/28，I 5/5，V 8/8，G 3/3，C 10/10，N 8/8，X 5/5，B 37/37，R 5/5，E 16/17（NOT RUN 1，即 E14，按 D13），F 2/2，T 3/3，D 1/1。合计 135 PASS，0 FAIL，1 NOT RUN。

**自查（第 6 步）**：
- 派生类和基类两处都改为有效可见性。`IsObfPublic` 与 15.4 第 2 条的口径相同：类型和所有外层类型都是 public、protected 或 protected internal。
- 公开的派生类不会派生自非公开基类（CS0060），所以派生类为公开时直接返回，不会漏掉合法的情况。
- C 组（Edge.cs）的结果没有变化：C8、C9 仍是高 7、低 0。

**提示行改字（15.5，2026-12-27）**：
- 改动：`Program.cs` 第 32 行，`AvaloniaHint` 里的"上面列出的非公开类型"改为"本段列出的非公开类型"。其它文字不变。
- 基准：X 组新增 X6（`tests\benchmarks\test_ctor_param_check.ps1`）：提示行含"本段列出的非公开类型若被绑定"，且不含"上面列出的"。
- 顺序：先补 X6（STEP 2），改代码前红跑（2026-12-27）：135 PASS，1 FAIL（X6），1 NOT RUN（E14）。
- 绿跑（`build.ps1` 重编译后，2026-12-27）：136 PASS，0 FAIL，1 NOT RUN（E14，按 D13）。X6 PASS。

**STEP 8 复审（DeepSeek，2026-12-27，不开深度思考）**：
- 发送的内容：`Program.cs` 中 CS0060 修复涉及的几段（`AvaloniaRule` 行、`row.ObfPublic`、`ReadInherited` 调用处、`IsObfPublic`、`OuterOf`、`IsPublicInstanceProperty`、`BaseTypeDefOf`、`ReadInherited`），加上 `n\Nested.cs` 的类型声明。提示语要求只找真实缺陷，并给出行号、理由和具体的 C# 输入。
- 结论：提出 1 条：第 543 行 `if (IsObfPublic(t)) return result;` 可能漏报。核对后不成立，没有改代码：
  - 复审的例子是 `public class TopDerived : Outer.MidBase`（`Outer` 为 internal）。用 csc 编译，报 CS0060（"基类 Outer.MidBase 比类 TopDerived 的可访问性低"），所以它不是合法的 C#。
  - CS0060 要求基类的可访问范围不小于派生类。有效公开的类型，其可访问范围超出本程序集，所以它的基类也必须有效公开。因此这个早返回不会跳过任何会被计入的基类。
  - 非公开基类上的公开属性，仍由基类自己的一行列出（例如 `NBaseTop.Name`）。
- 同一回复的其它条目：遮蔽的判断（复审者撤回，认为正确）；`OuterOf` 的命名空间判断（复审者认为是边缘情形，不算缺陷；与 1A 的嵌套类规则一致）；循环保护（复审者认为正确）。
- 第一次发送时"深度思考"是开着的（回复里有"已思考"的推理段），不符合"不开深度思考"。上面的结论以第二次发送为准：发送前两个开关都已关闭，回复里没有推理段。

**未覆盖或未做**：
- protected 嵌套类放在 internal 外层里：代码路径与公开嵌套类相同（`IsObfPublic` 对所有外层生效），但没有单独的固定装置。

### 15.15 SkipType 探针（2026-12-27）

**状态：探针已完成并记录。工具代码（`Program.cs`）、module_2a 和 B 组的判定没有改动。** 脚本：`tests\benchmarks\probe_skiptype.ps1`（只输出，不判定 PASS/FAIL；退出码 0 = 探针已运行）。

**问题**：Obfuscar 的 `SkipType` 能否让非公开类型不受 `HidePrivateApi` 的影响，从而修复 STJ 往返失败？如果能，它可以作为 2A 的配置级替代，而不必改规则。

**方法**（不改工具代码）：B 组 STJ 程序（与基准相同的源文件）发布后，用 module_2a 生成配置（与 bs.exe 相同），再手工加入 `<SkipType>` 元素，用同一个 Obfuscar 3.0.0-beta.22 运行，然后逐行比较 53 个 CASE 与普通版的输出。`SkipType` 的属性名（`skipFields`、`skipMethods`、`skipProperties`、`skipEvents`）取自 `dist\obfuscar\Obfuscar.dll` 的字符串表（该文件含 `SkipType`；`GlobalTools.dll` 只是启动器，不含这些字符串）。

**结果**（53 个用例。"原名保留"：53 个非公开类型中，保护版仍用原名的数量。"相同"：与普通版输出逐字相同的用例数）：

| 变体 | 原名保留 | 相同 |
|---|---|---|
| 对照：2A 配置，无 SkipType | 3 / 53 | 25 / 53 |
| name-only：每个非有效公开类型一条 `name="全名"` | 51 / 53 | 25 / 53 |
| flags4：name-only + skipFields、skipMethods、skipProperties、skipEvents 都为 true | 51 / 53 | 37 / 53 |
| 只加 skipMethods = true | 51 / 53 | 25 / 53 |
| 只加 skipProperties = true | 51 / 53 | 30 / 53 |
| flags4 + 嵌套基类的短名 | 53 / 53 | 41 / 53 |
| 上一行 + 受保护（family）嵌套类的全名和短名 + 公开类 `CtorCheck.Fixture.AnnotatedInternal` | 53 / 53 | 42 / 53 |

**发现**：
1. name-only 能阻止改名（51/53），但没有修好任何一个 STJ 用例。`HidePrivateApi` 对成员的改动（访问器的可见性和名字）仍然生效。
2. 成员属性只对**全名**匹配的类型生效。Mapping.txt（Obfuscar 的改名对照表）中，`CtorCheck.Fixture.Pt`、`CtorCheck.Edge.OuterPP/PP`、`CtorCheck.Fixture.OuterInt2/PubInner` 的访问器都标为 `skipped: skip by property`。加上四个成员属性后，12 个用例恢复为普通版结果：H 类中的 10 个（H-OnlyParam、H-AnonProps、H-IntRec、H-Box、H-Pt、H-NestedInternal、H-PubInnerInInternal、H-MidRisk、H-InternalPropsOnly、H-GetOnlyProp）、G-1（字段名）和 TopInternalSetByOtherClass。
3. 被其它类型当作基类的嵌套类，在 Mapping.txt 中只以**短名**出现（已核对 SI、NBaseI、BaseC、AvBase）。用全名写 SkipType 时它们不匹配（Mapping.txt 中没有以全名出现的跳过行）；它们的访问器仍被改名为 `A`，成员属性也不生效。加入短名后，它们被 `skipped: type rule` 跳过，S-I-3、S-I-4、NS-3、NS-5 恢复。Obfuscar 为什么对基类使用短名，未查源码。
4. 剩下 11 个用例没有修好：C-1a 至 C-1e（5 个，FAIL）和 S-PI-1/2、S-P-1/2、S-I-1/2（6 个，INFO）。全部是 `create:MissingMethodException`，发生在**公开外层类**的工厂方法里（`new X { Name = ... }`，调用的是嵌套基类的 set 访问器）。用 dnlib 读取保护版的 IL 证实：`CtorCheck.Probe.OuterS::MakeSI` 中的 `callvirt CtorCheck.Probe.OuterS/SI::set_Name` 仍引用旧名 `set_Name`，而 `SI` 的访问器在保护版中已改名为 `A`。即调用处没有被改写。同一个 `SI` 在 `Main` 中被设置时（S-I-3、S-I-4）结果正常。C-1a（`BaseC::set_Name`）、C-1d（`BaseV::set_Name`）、C-1e（`AvBase::set_Name`）的调用处也都引用旧名。C-1b、C-1c 只看了失败的异常类型，没有逐个核对 IL。
5. 与已知限制一致（`src\dotnet\module_2a\spec.md` 第 14.5 和 14.10 节，Avalonia 规则的覆盖范围）：`AvBase` 位于 `Avalonia.Fake` 命名空间，但 Mapping.txt 中它的跳过原因是 KeepPublicApi，不是 SkipNamespace 规则，它的访问器被改名。即 Avalonia 规则没有覆盖这个嵌套类的成员。原因（Obfuscar 对嵌套类如何应用 SkipNamespace）未查源码。
6. 保护的代价：最好的变体保留了全部 53 个非公开类型的名字，它们的成员名（访问器、字段、构造函数参数名）也不再被改动。改名保护在这些类型上不再生效（字符串隐藏没有单独测量）。

**结论**：不建议把 `SkipType` 写进 2A。name-only 没有用。成员属性只对全名匹配的类型有效，而基类只能靠短名匹配，成员属性对它们不生效。剩下的 11 个失败来自公开外层类的调用处没有被改写，`SkipType` 的配置项改不了这一点。若要解决，需要在 Obfuscar 层面处理（例如调用处改写，或改用 `[Obfuscation]` 特性）。这需要单独决定，不属于本探针的范围。

**未做**：没有测试 `[Obfuscation]` 特性；没有查 Obfuscar 源码（短名匹配、调用处不改写的原因）；没有改 B 组程序和基准的判定（第 15.16 节的探针另行记录）。

### 15.16 STJ 未测项探针（2026-12-27）

**状态：预测已写定（运行前）；探针已加入 B 组（只记录，INFO，不判定）；已运行（2026-12-27），结果见下文。** 工具代码（`Program.cs`）没有改。

**问题**：第 15.13 节和第 15.12 节第 3 点列出的未测项：
- (a) 非公开嵌套类的 get 访问器和普通方法，从外层类调用时是否崩溃；
- (b) 外层类直接读取或调用非公开嵌套类的成员（不经反射）；
- (c) 字段：`JsonSerializerOptions.IncludeFields = true` 时，公开字段在普通版和保护版中的 JSON 名字。
不引入 Newtonsoft.Json（它不在 dependencies.md 中，需要你确认）。

**新增的测试输入**（`b\Probes.cs` 的 `OuterW2`，与 `b\Program.cs` 的嵌套类访问行、G-2、G-3 行）：

| 编号 | 调用方 | 被访问的成员 | 普通版预测 | 保护版预测（推断，未测） |
|---|---|---|---|---|
| NestedInternalGet | 公开外层类的方法 | 内部嵌套类 `IntGet.Name`（get） | OK `"ann"` | FAIL `create:MissingMethodException` |
| NestedInternalMethod | 公开外层类的方法 | 内部嵌套类 `IntGet.Greet()`（普通方法） | OK `"hi"` | FAIL `create:MissingMethodException` |
| NestedProtectedGet | 公开外层类的方法 | 受保护嵌套类 `ProtGet.Name`（get） | OK `"ann"` | FAIL `create:MissingMethodException` |
| NestedProtectedMethod | 公开外层类的方法 | 受保护嵌套类 `ProtGet.Greet()` | OK `"hi"` | FAIL `create:MissingMethodException` |
| NestedInternalSet | 公开外层类的方法 | 内部嵌套类 `IntSet.Name`（set，非基类） | OK `{"Name":"ann"}` | FAIL `create:MissingMethodException` |
| NestedProtectedSet | 公开外层类的方法 | 受保护嵌套类 `ProtSet.Name`（set，非基类） | OK `{"Name":"ann"}` | FAIL `create:MissingMethodException` |
| NestedInternalGetOnlyDto | Main（序列化，不反序列化） | 内部嵌套类 `IntGetOnly.Name`（只读公开属性） | OK `{"Name":"ann"}` | OK `{}`（静默丢失，同 H-GetOnlyProp） |
| G-2-PubField | Main（`IncludeFields = true`） | 公开类 `PubFieldDto.F`（公开字段） | OK `{"F":2}` | OK `{"F":2}`（KeepPublicApi 保留公开成员名） |
| G-3-IntNestedField | Main（`IncludeFields = true`） | 内部嵌套类 `IntNestedFieldDto.F`（公开字段） | OK `{"F":2}` | OK `{"A":2}`（字段改名，同 G-1） |

判读（运行前写定）：
- NestedInternalSet 或 NestedProtectedSet 为 OK：只有基类的 set 会崩溃（15.12 的假设成立），外层类调用非基类的 set 不崩溃。
- NestedInternalSet、NestedProtectedSet、NestedInternalGet、NestedInternalMethod 都是 FAIL：问题在公开外层类的调用处，与是否为基类无关（与 15.15 第 4 点的解释一致）。
- NestedInternalGet 或 NestedInternalMethod 为 OK 而 NestedInternalSet 为 FAIL：get 和普通方法不受影响，只有 set 会崩溃。
- G-3 的保护版不是 `{"A":2}`：内部嵌套类的字段不被改名，与顶层内部类（G-1）不同。

**结果**（2026-12-27 运行，`tests\benchmarks\test_ctor_param_check.ps1`）：B0-3、B0-4 PASS（各 62 行 CASE，含 30 个 INFO）；整个基准 FAIL 0，NOT RUN 1（E14，与以前相同；退出码 1 只来自 E14）。B 组 37/37 PASS，与以前相同。

| 编号 | 普通版（实测） | 保护版（实测） | 预测（保护版） | 符合 |
|---|---|---|---|---|
| NestedInternalGet | OK `"ann"` | OK `"ann"` | FAIL | 否 |
| NestedInternalMethod | OK `"hi"` | OK `"hi"` | FAIL | 否 |
| NestedProtectedGet | OK `"ann"` | OK `"ann"` | FAIL | 否 |
| NestedProtectedMethod | OK `"hi"` | OK `"hi"` | FAIL | 否 |
| NestedInternalSet | OK `{"Name":"ann"}` | OK `{}`（没有崩溃，但属性丢失） | FAIL | 否 |
| NestedProtectedSet | OK `{"Name":"ann"}` | OK `{"Name":"ann"}` | FAIL | 否 |
| NestedInternalGetOnlyDto | OK `{"Name":"ann"}` | FAIL `NotSupportedException`（创建成功，序列化时抛出） | OK `{}` | 否 |
| G-2-PubField | OK `{"F":2}` | OK `{"F":2}` | 同普通版 | 是 |
| G-3-IntNestedField | OK `{"F":2}` | OK `{"A":2}` | `{"A":2}` | 是 |

判读（按运行前写定的规则）：
- 规则 1（NestedInternalSet 或 NestedProtectedSet 为 OK）：成立，两者都为 OK。外层类调用非基类的 set 不崩溃。崩溃限于基类的 set（与 15.15 第 4 点一致）。15.12 第 5 点的"崩溃的条件"写的是"非公开嵌套类"，没有区分基类；本节结果说明它需要限定为基类。预测时写的"15.12 的假设"指的也是这个限定。
- 规则 2（NestedInternalSet、NestedProtectedSet、NestedInternalGet、NestedInternalMethod 都为 FAIL）：不成立。
- 规则 3（NestedInternalGet 或 NestedInternalMethod 为 OK，而 NestedInternalSet 为 FAIL）：条件不成立，NestedInternalSet 为 OK。但 NestedInternalSet 的保护版输出是 `{}`，即 set 没有崩溃，属性却丢了。
- 规则 4（G-3 的保护版不是 `{"A":2}`）：不成立。内部嵌套类的公开字段也被改名，与顶层内部类（G-1）相同。

预测的失误（7 项中的 7 项）：(a) 把 15.15 第 4 点的失败（基类的 set 调用处没有改写）推广到了所有非公开嵌套类，没有区分基类；(b) NestedInternalGetOnlyDto 的预测漏掉了 `IntGetOnly` 有参数构造函数这一点。G-2、G-3 的预测对。

新发现（只写已测的内容）：
1. 外层公开类直接调用非基类嵌套类的 get 访问器、普通方法和 set 访问器，不论嵌套类是内部的还是受保护的，保护版都没有崩溃（NestedInternalGet、NestedInternalMethod、NestedProtectedGet、NestedProtectedMethod、NestedInternalSet、NestedProtectedSet）。基类的 get 和普通方法已测，见第 15.17 节。
2. 非基类的内部嵌套类，它的公开属性在保护版序列化后变成 `{}`（NestedInternalSet）。没有异常，所以是静默丢失，与 15.12 第 5 点的 TopInternalSetByOtherClass 相同（STJ 输出丢失属性）。
3. 内部嵌套类带参数构造函数、只做序列化时，保护版抛出 `NotSupportedException`（NestedInternalGetOnlyDto）。H 组的用例都是往返测试，之前没有单独看到序列化时抛出。异常信息没有读取，原因未核对。推断是本工具检查的情形（非公开类型的带参数构造函数，参数名被清除），但没有验证。
4. 内部嵌套类的公开字段被改名（G-3，`F` 变成 `A`），数据保留，但 JSON 字段名变了；与顶层内部类（G-1）相同。公开类的公开字段不改名（G-2）。
5. 受保护（family）嵌套类的成员没有被隐藏或改名（NestedProtectedSet 的输出与普通版相同）。

对工具和 2A：没有改。工具代码（`Program.cs`）没有改。NestedInternalGetOnlyDto 说明"有参数构造函数的非公开类型"的风险也可能出现在只序列化的情况；`ctor_param_check` 的说明目前是否只写了反序列化，没有检查。2A 的配置没有新的解决办法，15.15 的结论不变。

**未做**（基类的 get 访问器和普通方法已在第 15.17 节测过）：NestedInternalGetOnlyDto 的异常信息没有读取，原因没有核对；没有测 Newtonsoft.Json（不在 dependencies.md 中，需要你确认）；没有单独做红跑（探针只增加 INFO 行和用例计数，B0-3 和 B0-4 的计数从 53 改为 62）。

### 15.17 基类的 get 访问器和普通方法探针（2026-12-28）

**状态：已运行（2026-12-28）；结果见下文。探针已加入 B 组（只记录，INFO，不判定）。** 工具代码（`Program.cs`）没有改。

**问题**：15.16 的"未做"项：嵌套基类（被其它嵌套类派生的非公开嵌套类）的 get 访问器和普通方法，由外层公开类调用时，保护版是否崩溃。15.15 第 4 点只确认了基类的 set。

**新增的测试输入**（`b\Probes.cs` 的 `OuterW3`，与 `b\Program.cs` 的基类访问行）：每种访问级别各一个基类（只读公开属性 `Name` 与普通方法 `Greet()`）和一个派生类（没有自己的成员）。外层公开类的方法通过派生类对象读取或调用，不经反射。

| 编号 | 基类的访问级别 | 调用方 | 被访问的成员 | 普通版预测 | 保护版预测（推断，未测） |
|---|---|---|---|---|---|
| BaseGetInternal | 内部 | 公开外层类的方法 | `IntDer.Name`（get，声明在内部基类 `IntBase`） | OK `"ann"` | FAIL `create:MissingMethodException` |
| BaseMethodInternal | 内部 | 公开外层类的方法 | `IntDer.Greet()`（声明在 `IntBase`） | OK `"hi"` | FAIL `create:MissingMethodException` |
| BaseGetProtected | 受保护 | 公开外层类的方法 | `ProtDer.Name`（get，声明在 `ProtBase`） | OK `"ann"` | FAIL `create:MissingMethodException` |
| BaseMethodProtected | 受保护 | 公开外层类的方法 | `ProtDer.Greet()`（声明在 `ProtBase`） | OK `"hi"` | FAIL `create:MissingMethodException` |
| BaseGetProtInternal | protected internal | 公开外层类的方法 | `PIDer.Name`（get，声明在 `PIBase`） | OK `"ann"` | FAIL `create:MissingMethodException` |
| BaseMethodProtInternal | protected internal | 公开外层类的方法 | `PIDer.Greet()`（声明在 `PIBase`） | OK `"hi"` | FAIL `create:MissingMethodException` |

预测的理由（推断，未核实）：15.15 第 4 点的 set 崩溃，调用处引用的是基类的旧名（`BaseC::set_Name`），Mapping.txt 中基类只以短名出现。get 和普通方法的调用同样引用声明它们的基类；如果是同一机制，它们也会崩溃。这只是推断，以运行结果为准。

判读（运行前写定）：
- 6 项都为 FAIL（MissingMethodException）：基类的 get 和普通方法与 set 一样崩溃。15.15 第 4 点的范围要扩大到所有基类成员，USAGE 要写限制。
- 只有 get 为 FAIL、普通方法为 OK（或反过来）：分别记录实际崩溃的成员类别，不推广到另一类。
- 6 项都为 OK：基类的 get 和普通方法不受影响，崩溃只限基类的 set（15.15 第 4 点不变）。
- 预测错误时不改预测，只记录（与 15.16 相同）。

**结果**（2026-12-28 运行，`tests\benchmarks\test_ctor_param_check.ps1`）：B0-3、B0-4 PASS（各 68 行 CASE，含 36 个 INFO）；整个基准 137 PASS，FAIL 0，NOT RUN 1（E14，与以前相同；退出码 1 只来自 E14）。B 组 37/37 PASS，与以前相同。

| 编号 | 普通版（实测） | 保护版（实测） | 预测（保护版） | 符合 |
|---|---|---|---|---|
| BaseGetInternal | OK `"ann"` | FAIL `create:MissingMethodException` | FAIL | 是 |
| BaseMethodInternal | OK `"hi"` | FAIL `create:MissingMethodException` | FAIL | 是 |
| BaseGetProtected | OK `"ann"` | FAIL `create:MissingMethodException` | FAIL | 是 |
| BaseMethodProtected | OK `"hi"` | OK `"hi"` | FAIL | 否 |
| BaseGetProtInternal | OK `"ann"` | FAIL `create:MissingMethodException` | FAIL | 是 |
| BaseMethodProtInternal | OK `"hi"` | OK `"hi"` | FAIL | 否 |

判读（按运行前写定的规则）：结果不属于"全部 FAIL""全部 OK"，也不是"只有 get 与普通方法之一不同"的情形，所以按成员记录：
- **get 访问器**：三种访问级别的嵌套基类，保护版都抛出 MissingMethodException（BaseGetInternal、BaseGetProtected、BaseGetProtInternal）。对照：非基类的 get 正常（NestedInternalGet、NestedProtectedGet）。
- **普通方法**：只有内部嵌套基类的方法崩溃（BaseMethodInternal）。受保护和 protected internal 基类的方法正常（BaseMethodProtected、BaseMethodProtInternal）。
- **预测**：6 项中 4 项符合，2 项不符合（BaseMethodProtected、BaseMethodProtInternal）。预测时假设 get 访问器与普通方法的机制相同，结果不同。原因未查明，这里只记录结果。

对工具和 2A：没有改。崩溃出现在 bs.exe 的保护输出里，只读检查工具看不到它（同 15.16）。

新发现（只写已测的内容）：
1. 外层公开类通过派生类读取非公开嵌套基类的 get 访问器时，保护版抛出 MissingMethodException（三种访问级别）。与 15.15 第 4 点的 set 崩溃属于同一类情形（嵌套基类的访问器）；两者的机制都没有核对。
2. 外层公开类调用非公开嵌套基类的普通方法：只有内部基类崩溃。protected 和 protected internal 基类的方法没有崩溃。
3. 在本探针中，异常发生在创建对象时（调用处被 JIT 编译时），记为 create 失败。在真实程序中，它会在运行到该调用时抛出（推断，未测）。

未做：
- 没有查原因（未核对 IL，未查 Obfuscar 源码）。15.15 第 4 点推断的"调用处没有被改写"可能也适用于 get 访问器；普通方法按访问级别的差异没有解释。
- 没有测 `[Obfuscation]` 特性。HidePrivateApi=false 的结果见下一小节。
- USAGE 第 17 节的限制 ② 已按本节结果写入（直接调用的情形在 2026-12-28 补上）。是否把这一结果报告给 Obfuscar，需要你决定。
- NestedInternalGetOnlyDto 的异常信息仍没有读取（见第 15.16 节）。

### 关闭 HidePrivateApi 的对照（2026-12-28）

**方法**：同一个 `b` 探针，用 `dotnet publish` 发布普通版。对照保护版用 `bs.exe protect --keep-work` 生成，与基准的调用相同。取出它的 `obf.xml`，只改两处：`HidePrivateApi` 从 `true` 改为 `false`，`OutPath` 改到新目录（逐行比较，只有这两行不同）。然后用同一个 `dist\obfuscar\GlobalTools.dll` 运行。两份保护版各运行一次。对照组的基类访问探针结果与上面的基准记录相同，所以这个手动流程与 `bs.exe` 一致。

**基类访问探针结果**：

| 编号 | HidePrivateApi=true（对照） | HidePrivateApi=false |
|---|---|---|
| BaseGetInternal | FAIL `create:MissingMethodException` | FAIL `create:MissingMethodException`（不变） |
| BaseMethodInternal | FAIL `create:MissingMethodException` | OK `"hi"`（变了） |
| BaseGetProtected | FAIL `create:MissingMethodException` | FAIL（不变） |
| BaseMethodProtected | OK `"hi"` | OK（不变） |
| BaseGetProtInternal | FAIL `create:MissingMethodException` | FAIL（不变） |
| BaseMethodProtInternal | OK `"hi"` | OK（不变） |

**全部 68 行 CASE**：关闭 HidePrivateApi 后，与普通版不同的只有 14 行，都是 `MissingMethodException`：C-1a 至 C-1e（5 行）、S-PI-1、S-PI-2、S-P-1、S-P-2、S-I-1、S-I-2（6 行）、BaseGetInternal 至 BaseGetProtInternal（3 行）。这 14 行在开启时也崩溃，所以关闭 HidePrivateApi 不能解决它们。

开启时与普通版不同的有 35 行。关闭后其中 21 行与普通版相同：

- STJ 相关（USAGE 第 17 节的限制 ①）：H-OnlyParam、H-AnonProps、H-IntRec、H-Box、H-Pt、H-NestedInternal、H-PubInnerInInternal、H-MidRisk、H-InternalPropsOnly、H-GetOnlyProp、L-AnnotatedInternal、NS-3-DerII、NS-5-BaseI、NestedInternalGetOnlyDto（开启时是 `NotSupportedException` 或 `PropCount0Expected`）；S-I-3、S-I-4、TopInternalSetByOtherClass、NestedInternalSet（开启时输出 `{}`，关闭后输出 `{"Name":"ann"}`）。
- 内部基类的普通方法：BaseMethodInternal（限制 ②，见上表）。
- JSON 字段名：G-1、G-3 中内部类的公开字段。开启时 `F` 被改为 `A`，关闭后保持 `F`（数据相同）。

**结论**（只写数据能支持的）：

1. 限制 ① 在本探针中随 HidePrivateApi 关闭而消失：关闭后，STJ 的失败和 `{}` 都不再出现。只在这个探针里测过。
2. 内部基类普通方法的崩溃（BaseMethodInternal）只在 HidePrivateApi 开启时出现。
3. 基类的 get 访问器（BaseGetInternal 至 BaseGetProtInternal）、C-1a 至 C-1e，以及 S-* 的 set 访问器崩溃，与 HidePrivateApi 无关，两种设置下都发生。所以限制 ② 中 get 和 set 访问器的情形，不依赖这个开关。
4. 没有量化关闭后的保护强度（有多少非公开成员不再被隐藏）。这是保持开启的另一侧代价，这里没有测。

**未做**：没有查原因（未核对 IL）；没有测关闭后的保护强度；NestedInternalGetOnlyDto 的异常信息仍没有读取（探针只输出异常的类型名）。
