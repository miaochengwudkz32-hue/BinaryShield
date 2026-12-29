# base_member_check — 只读检查：调用非公开嵌套基类成员的调用点 — spec

**状态：2026-12-29，工具代码已写（STEP 4），基准 PASS 40，FAIL 0，NOT RUN 1（B9e），INFO 80，退出码 3（只有 NOT RUN）。按用户确认的 D8 更新（D1 被 D8 取代）：列出所有调用方，标注调用方可见性，按行为分级（第 5 节）。D2 确认：三级加信息，标签为高、中、低、信息。第 11 节的基准预期已按 D8 改写，第一次运行记录保留；2026-12-29 加入 B13（D10），以及 D11 的探针与检查 R6–R8、B14、B15（第 11.5 节）；2026-12-29 补测 B16–B20、R9–R13（第 11.6 节）。D9、D10、D11 已由用户确认（2026-12-29）。GitHub 调研已完成（第 3 节）。**

**名称**：base_member_check（不占模块编号）。**位置**：`src/dotnet/base_member_check/`。**公开仓库**：用户 2026-12-28 要求按公开同步流程发布（见第 12 节 D9）。

## 1. 目的

找出程序中**调用非公开嵌套基类成员**的调用点。调用方不限于公开类：所有调用方都列出，并标注它的可见性。这里的"嵌套基类"是：声明在外层类里面、又被同一程序集里的其它类型当作基类使用的类型。保护后（bs.exe，Obfuscar 3.0.0-beta.22），这类调用在运行到时抛出 `MissingMethodException`（ctor_param_check 的探针，以及本基准的探针中观察到）。

这个工具**只提示**：列出调用点、调用方的可见性和等级（高、中、低、信息），帮助判断要不要处理。它不改任何文件，不改保护规则，不判断程序会不会走到这些调用点。

**名词（给读者看）**
- 派生类：继承另一个类的类型。例如 `class IntDer : IntBase` 里的 `IntDer`。
- 基类：被继承的类型，这里是 `IntBase`。
- 嵌套类型：声明在另一个类型内部的类型。`OuterBaseAccess.IntBase` 是嵌套在外层类 `OuterBaseAccess` 里的类。
- 访问器：属性的 get 或 set 方法。`public string Name { get; }` 的 get 访问器是 `get_Name`。
- 经派生类引用：C# 调用基类的成员时，源代码里可以写派生类的名字（例如 `IntDer` 的对象调用 `Name`），而实际声明在 `IntBase` 里。同一程序集内，IL 只记录声明处（见第 5 节）。

## 2. 背景

### 2.1 探针结果（ctor_param_check 的探针，ctor spec 15.15–15.17）

探针代码：`tests/test_files/ctor_param_check/b/` 中的 `OuterBaseAccess` 和 `OuterS`。

| 调用方（都在外层公开类之内） | 嵌套基类的访问级别 | 被调用的成员 | 保护版结果 |
|---|---|---|---|
| OuterBaseAccess 的方法，经派生类 `IntDer` | internal | get 访问器（BaseGetInternal） | 抛出 MissingMethodException |
| OuterBaseAccess 的方法，经派生类 `IntDer` | internal | 普通方法（BaseMethodInternal） | 抛出 MissingMethodException |
| OuterBaseAccess 的方法，经派生类 `ProtDer` | protected | get 访问器（BaseGetProtected） | 抛出 |
| OuterBaseAccess 的方法，经派生类 `ProtDer` | protected | 普通方法（BaseMethodProtected） | 不抛 |
| OuterBaseAccess 的方法，经派生类 `PIDer` | protected internal | get 访问器（BaseGetProtInternal） | 抛出 |
| OuterBaseAccess 的方法，经派生类 `PIDer` | protected internal | 普通方法（BaseMethodProtInternal） | 不抛 |
| OuterS 的方法，直接调用（S-PI-1、S-P-1、S-I-1） | protected internal、protected、internal | set 访问器 | 抛出 |
| OuterS 的方法，经派生类 `SPIDer`、`SPDer`、`SIDer`（S-PI-2、S-P-2、S-I-2） | protected internal、protected、internal | set 访问器 | 抛出 |
| Main（外层类之外），经派生类（S-PI-4、S-I-4） | protected internal、internal | set 访问器 | 不抛。注意：这两处写在 `ctor_param_check\b\Program.cs` 的 lambda 里；本基准的同类写法在第一次运行中都抛出（第 11 节） |

- 对照（spec 15.17）：关闭 HidePrivateApi 后，内部基类的普通方法变为不抛；get 访问器和 set 访问器仍抛。所以这些崩溃不取决于 HidePrivateApi。
- S 组的 set 崩溃（S-PI-1/2、S-P-1/2、S-I-1/2）在 HidePrivateApi 开启和关闭时都出现（spec 15.17 的对照表）。
- 对照组：OuterBaseAccess 中非基类的嵌套类 get（NestedInternalGet、NestedProtectedGet）正常。所以 get 崩溃与"嵌套基类"有关，与"嵌套类"本身无关。

### 2.2 Mapping 证据（Obfuscar 3.0.0-beta.22，HidePrivateApi 开启）

Mapping.txt 把嵌套基类写成**短名**，派生类写成完整名：

- `[CtorCheckB]IntBase -> [CtorCheckB]CtorCheck.Probe.OuterBaseAccess/A`（基类，只有短名 `IntBase`）
- `[CtorCheckB]CtorCheck.Probe.OuterBaseAccess/IntDer -> ...`（派生类，完整名）
- 被改名的成员：`IntBase::get_Name -> A`，`IntBase::Greet -> a`，`ProtBase::get_Name -> A`。`ProtBase::Greet` 写着 `skipped: KeepPublicApi`，没有改名。

这与探针结果一致：被改名的成员被外层类调用时抛出异常；没改名的 `ProtBase.Greet` 不抛。这是推断，不是已经验证的因果关系（未核对 IL，未修改 Obfuscar）。

### 2.3 上游报告（GitHub `obfuscar/obfuscar` issue #626，第 3 节）

上游报告：3.0.1 和 3.0.2 中，作为另一类型基类的嵌套类型，在 Mapping.txt 里丢失外层类名（写成 `[Repro]NestedBase`，应为 `[Repro]Repro.OuterWithDerived/NestedBase`）。外层类的公开方法调用它的成员时，调用处改用新的 MemberRef（父类型是改名后的 `OuterWithDerived/A`），但仍用旧方法名，所以抛出 MissingMethodException。没有 Skip 规则时也会出现。没有被用作基类的嵌套类型（`NestedAlone`）命名正确。另有一个症状：通过 `InternalsVisibleTo` 派生的程序集报 TypeLoadException（我们未测）。

上游的状态：2026-12-11 评论说已在 master 修复（提交 3b87b7f）；2026-12-18 评论说已包含在 v3.0.3 中。

### 2.4 尚未验证的部分

- **3.0.3 或更新版本是否消除我们的结果：没有验证。** 本机 `dotnet --list-runtimes` 只列出 8.0 和 9.0 运行时，而 Obfuscar 3.0.x 工具是 net10.0。运行它需要 .NET 10 运行时，安装属于系统改动，需要你同意（见第 12 节 D5）。
- **上游原因是否就是我们的原因：没有验证。** 只有 Mapping 短名与报告一致。没有在 beta.22 上补丁验证。
- 直接调用的 get 访问器（不经派生类）：没有测过。按 set 的结果（直接调用也抛出），本工具按"高"处理，见第 5 节。
- `base.` 调用、顶层（非嵌套）非公开基类、公开嵌套基类：已在第一次运行中测过（第 11 节）。字段、静态成员、private 成员、事件访问器、构造函数调用：没有测过。字段、静态成员、private 成员、事件访问器记为信息（D3）；构造函数调用不列出（D7）。

## 3. GitHub 调研（2026-12-28 快速版；2026-12-29 完整版）

- 2026-12-28 快速版：`gh search repos "obfuscar nonpublic base member"` 无结果；`gh search issues "MissingMethodException" --repo obfuscar/obfuscar` 共 7 条，与本问题直接相关的是 #626（已修复，见 2.3）。#627（KeepPublicApi 对显式实现接口的访问器无效，3.0.2 已关闭）的关系没有核对；其它结果（#73、#50、#588、#619、#120）与本问题的关系没有逐条核对。
- 2026-12-29 完整版（共 8 次 `gh search repos` 查询，英文与中文各有，外加 2 次仓库检查）：
  - `dnlib access check`、`IL caller analysis .NET assembly`、`obfuscation compatibility check private api reflection`、`dotnet assembly reference analyzer`、`dotnet 程序集 调用 访问权限 检查`：没有结果。
  - `dotnet call graph`：只有 `eduard-tita/dotnet-call-graph-builder`（0 星，无许可证，最近推送 2026-02-04）。没有阅读源码，不作为候选。
  - 搜索 `dnlib`：`0xd4d/dnlib`（MIT，最近推送 2026-12-25）就是我们已锁定的读取库，直接使用，不新增依赖。其它结果是混淆器或反混淆器（LoGiC.NET、MindLated、NETReactorSlayer、eazdevirt 等），功能不同；NETReactorSlayer 与 eazdevirt 为 GPL-3.0，不复制代码。
  - 搜索 `obfuscar`：`obfuscar/obfuscar`（MIT，最近推送 2026-12-25）是保护工具本身，我们锁定的是 3.0.0-beta.22。只作参考（上游问题见 2.3），不复制代码。其它结果（ObfuscarMappingParser、DEObfuscar 等）做的是反混淆或解析映射文件，不是本工具要做的检查。
- 结论：没有找到做"调用非公开嵌套基类成员"检查的现成工具，也没有与本工具功能相同的可用候选。采用自己写的只读检查，读取库用 dnlib 4.5.0（已锁定，与 1A 相同）。不新增依赖。与 ctor_param_check、platform_scan 的做法相同。
- 没有做的部分：没有阅读 Obfuscar 上游源码；2.3 的上游说明只来自 issue 页面。

## 4. 输入

- 命令行：`base_member_check <路径> [--out <报告文件>]`。与 ctor_param_check 相同。
- `<路径>`：一个 DLL 文件，或一个文件夹。文件夹只看第一层的 `.dll`，不递归。
- `--out`：报告文件（UTF-8，无 BOM）。不写则输出到控制台。报告文件不能位于输入文件夹之内（退出码 64）。
- 输入应是**保护前**的 DLL。工具预测保护后会发生什么。

## 5. 输出与等级（D8、D2）

报告每行一组调用点：同一调用方、同一成员只列一行，并记录调用次数。格式示例：

```
[高] 调用方 BmcProbe.OuterBaseAccess::ReadIntBaseGet（调用方可见性：公开）→ get 访问器 get_Name，声明于嵌套类型 BmcProbe.OuterBaseAccess/IntBase（内部）× 1
```

最后一行是汇总：`汇总: 高 N，中 N，低 N，信息 N`。行先按等级排序（高、中、低、信息），同一等级内按调用方类型名、方法名、成员名排序。

**调用方可见性**：调用方方法的访问级别，与它所在类型（含所有外层类型）的有效可见性取交集，标注为：公开、内部、受保护、受保护的内部、私有受保护、私有。

**声明类型**：嵌套类型取自身与所有外层类型的有效可见性的交集，标注方式相同；顶层类型按自身标注。另一个程序集里的类型标注为"无法解析"。

**等级（按行为分级，D8）**。这是依据第 2 节探针的经验规则，**不是对 Obfuscar 改名规则的模拟**。N 指被引用成员的声明类型。等级只看 N 和被引用成员的种类，不看调用方在哪里（D8：外层类之外的调用，第一次运行结果与之相同）。

| 等级 | 条件 | 依据 |
|---|---|---|
| 高 | N 是嵌套类型，有效可见性为内部、受保护或受保护的内部；被引用的是 get 或 set 访问器 | get：BaseGetInternal、BaseGetProtected、BaseGetProtInternal（经派生类）。set：S-PI-1/2、S-P-1/2、S-I-1/2（直接与经派生类）。B4（外层类之外）的 get 与 set。直接引用的 get：泛型基类（用 int 实例化，B17）抛出；非泛型的直接 get 未测，按 set 的结果归入。补测（B16、B17）：覆写的内部基类 get，以及泛型内部基类的 get 与 set 抛出 |
| 中 | N 是嵌套类型，有效可见性为内部；被引用的是普通方法 | BaseMethodInternal（经派生类；关闭 HidePrivateApi 后不抛）。B4（外层类之外）的普通方法（int）抛出。补测（B16、B17）：覆写的内部基类方法，以及泛型内部基类的方法（经派生类与直接引用）抛出 |
| 低 | N 是嵌套类型，有效可见性为受保护或受保护的内部；被引用的是普通方法 | BaseMethodProtected、BaseMethodProtInternal（经派生类）不抛。B4（外层类之外）的普通方法（pi）不抛。补测（B16、B17）：覆写的受保护基类方法、泛型受保护基类的方法不抛。"低"只表示探针中没有崩溃，不等于没有风险 |
| 信息 | 不属于上面三级的情况（见下）。只列出，不判定 | 未测，或第一次运行结果与三级规则不对应 |

信息的情况：
- N 是公开嵌套类型（B6：经派生类的 get 抛出，普通方法不抛；只测过一次）。
- N 是顶层（非嵌套）的非公开类型（B5：get 与普通方法都不抛）。
- N 的有效可见性是私有受保护或私有（未测）。
- 被引用的是字段（ldfld、ldflda、stfld、ldsfld、ldsflda、stsfld）、静态成员、私有成员或事件访问器（add_、remove_）（D3，未测）。
- 调用方在 N 之内：调用方是 N 的嵌套类型，且不是 N 的派生类（补测 B19，第 11.6 节：4 行，都是信息；保护版没有抛出）。
- N 在另一个程序集中（无法解析可见性），例如 Avalonia 类型（B7；见第 8 节）。

不列出的情况：
- 调用方是 N 本身，或 N 的派生类。测过的：`base.` 调用（B3）；派生类内直接引用继承成员（不写 `base.`，三种可见性，普通方法、get、set）；嵌套派生类的同类调用；基类方法体内的自调用（D11，2026-12-29）。这些在保护版都不抛（基准 R6、R7、B14，第 11.5 节）。限制：派生类访问另一个 N 实例的成员时也不列出。其它没有测过的形式见第 10 节。
- 构造函数（`.ctor`、`.cctor`），包括派生类构造函数调用基类构造函数（D7，第一版不检查）。
- 声明类型不是基类（例如非基类的嵌套类；对照组 NestedInternalGet 正常）。
- 公开的顶层类型的成员。

**直接引用与经派生类引用**：同一程序集内，IL 只保存被调用方法的定义（MethodDef），不记录源代码中使用的派生类（第 11 节 B10）。所以报告不区分两者，两者的等级相同。

## 6. 方法

1. 用 dnlib 4.5.0 读取输入（只读；不用 `Assembly.Load`，不执行输入中的任何代码）。读取前后各算一次 SHA256；不一致则退出码 70。
2. **基类集合**：输入中每个类型的 BaseType。能解析为输入中类型的，记入基类集合 B；不能解析的，记入外部基类集合 E。E 排除 `System.` 和 `Microsoft.` 开头的类型（运行库类型都是公开的）。
3. **被引用的成员**：方法体中的 call、callvirt、ldftn、ldvirtftn（方法），以及 ldfld、ldflda、stfld、ldsfld、ldsflda、stsfld（字段）。构造函数跳过。找到真正声明该成员的类型 D：
   - 成员在输入中（MethodDef、FieldDef，或 MemberRef 能解析）：D 为成员的声明类型。
   - 成员不在输入中（MemberRef 的父类型是外部类型，或是输入中的派生类型而成员声明在外部基类）：沿派生链向上找，按下面的顺序取第一个符合的（D10，2026-12-29）：（a）输入类型里同名且参数相同的成员（重载按参数区分；字段只按名字）；（b）派生链上的第一个外部基类；（c）输入类型里只有同名（参数不同）的成员，只在链上没有外部基类时使用（例如泛型实例，参数名不同）。原文只写"同名"，没有区分重载：派生类自己的重载会挡住外部基类的成员，造成漏报（见 B13）。
   - D 在 B 中，且 D 是嵌套类型或有效可见性不是公开：进入第 4 步。D 是外部类型且在 E 中：直接记为信息（跨程序集基类）。
4. **调用方**：引用该成员的指令所在的方法（必须有方法体），它所在的类型记为 C。
   - C 是 D，或 C 派生自 D（直接或间接）：不列出。
   - C 嵌套在 D 之内，但不是 D 的派生类：记为信息。
   - 其它调用方（任何可见性）：列出，标注调用方可见性。
5. **等级**：按第 5 节的表。成员的种类：名字以 `get_` 或 `set_` 开头、IsSpecialName，且能对应到输入中的 PropertyDef：访问器；字段：字段；静态成员：静态成员；私有成员：私有成员；名字以 `add_`、`remove_` 开头：事件访问器；其它：普通方法。外部成员只能按名字判断 get_ 和 set_，但外部成员一律记为信息。
6. **去重**：同一调用方方法、同一成员（完整签名）只列一行，记录次数。
7. **排序**：先按等级，再按调用方类型名、方法名、成员名。
8. **文件夹模式**：每个 DLL 先输出一行文件名标题，再输出它的行。读取失败的 DLL 写一行 WARN，继续检查其它 DLL（第 7 节）。

## 7. 退出码

与 ctor_param_check 相同（D6，第 12 节）：

| 码 | 含义 |
|---|---|
| 0 | 检查完成。列出多少调用点都是 0 |
| 64 | 用法错误：缺少路径、未知参数、`--out` 位于输入文件夹之内、`--out` 是已存在的文件夹 |
| 65 | 单个输入不是托管 .NET 程序集；或文件夹里没有任何可读的托管 DLL；损坏的托管 DLL 为 65 |
| 66 | 输入路径不存在，或文件无法读取（例如被独占锁定） |
| 70 | 内部错误：未预料的异常，或读取前后 SHA256 不一致 |
| 73 | 无法写出报告文件：`--out` 的上级文件夹不存在，或写入失败；标准输出写入失败也是 73 |

文件夹模式：某个 DLL 损坏或无法读取，报告中写 WARN 行，继续检查其它 DLL，退出码仍为 0。

## 8. 边界情况

- 输入已经是保护版：成员已经改名，检查结果没有意义。工具应对保护前的 DLL 运行。
- 基类在另一个 DLL（如 Avalonia）：无法解析可见性，记为信息（第 5 节）。这会让所有调用该外部基类成员的调用方出现在报告中，等级为信息。
- 泛型类型：按 dnlib 的全名显示；TypeSpec 解析到 TypeDef 后再判断。
- 嵌套类型的全名用 `/` 连接（如 `OuterBaseAccess/IntBase`），与 1A 的 `fullName` 相同。
- 调用方在非公开类型中：列出，并标注可见性（D8）。
- 接口的显式实现：不在范围内（接口不是基类）。通过接口引用调用实现类的成员（补测 B18，第 11.6 节）：保护版正常返回，工具不列出。显式接口实现没有测过。
- 扩展方法：不在范围内（静态方法，所在的静态类不是基类）。

## 9. 不做的事

- 不修改任何输入文件，不在输入文件夹里生成文件。
- 不修改 bs.exe、2A、2B 或 Obfuscar 的配置、规则和版本。**不升级 Obfuscar**（锁定依赖；见 D5）。
- 不判断目标程序是否真的会走到这些调用点（那要看运行）。
- 不模拟 Obfuscar 的改名规则。等级是按探针结果定的经验规则。
- 不做运行时测试。报告里有目标程序的类型名，建议放在仓库外。

## 10. 限制

- 等级来自 ctor_param_check 的探针（set、get 和普通方法）和本基准的探针（B1–B7 与对照组），全部是 Obfuscar 3.0.0-beta.22 的结果。样本小，只适用于这个工具链版本。
- 字段、静态成员、私有成员、事件访问器没有测过（记为信息）。构造函数调用不列出（D7）。
- 直接引用的普通方法和 get：泛型基类（用 int 实例化，B17，第 11.6 节）已测，都抛出；非泛型基类实例的直接引用没有测过（按同类规则归入）。
- 公开嵌套基类只测过一次（B6）；顶层非公开基类只测过一次（B5）。
- `base.` 调用不列出。派生类访问另一个 N 实例的成员也不列出（已知限制）。
- 调用方是 N 的派生类或 N 本身时不列出（第 6 节第 4 步、第 5 节）。这些形式已测（第 5 节，D11，第 11.5 节）：`base.` 调用、派生类内直接引用继承成员、嵌套派生类、基类方法体内的自调用，在本探针中都不抛。覆写（override）、泛型基类、接口，以及调用方嵌套在 N 之内但不是派生类的情形，已在补测中测过（B16–B19，第 11.6 节）。仍没有测过的：泛型方法、显式接口实现、接口默认方法、protected internal 基类的覆写。
- 原因是上游 #626 的推断，没有在 beta.22 上验证。
- 不覆盖反射访问、运行时拼接成员名、动态代理。工具只看 IL 中的引用，看不到运行时才决定的调用。
- 没有判断 3.0.3 及以上版本是否消除这些结果（未测）。
- 外部基类（另一个程序集，且不是 System 或 Microsoft）的成员调用都记为信息，报告可能较长，但不计入等级。
- 重载和泛型（D10）：同名方法按参数区分。泛型实例（参数名不同）只靠第 6 节第 3 步的规则（c）找到，没有用基准测过。基准 B13 只覆盖外部基类的重载。补测 B17 覆盖了泛型基类本身（属性 T 的 get 与 set、无参方法），但没有覆盖带参数的泛型方法。

## 11. 核对项（基准：`tests/benchmarks/test_base_member_check.ps1`）

### 11.1 D8 之前的预期（2026-12-28 第一次运行前写定，保留作记录）

- B1：OuterBaseAccess 的输入 → 6 行：BaseGetInternal（高）、BaseMethodInternal（中）、BaseGetProtected（高）、BaseMethodProtected（低）、BaseGetProtInternal（高）、BaseMethodProtInternal（低）。
- B2：OuterBaseSet 的输入 → 高：set 调用共 6 行（直接与经派生类各一）。
- B3：`base.` 调用 → 不列出。
- B4：外层类之外的调用方 → 信息。**（D8 后改写，见 11.2。）**
- B5：顶层非公开基类 → 信息。
- B6：公开嵌套基类 → 信息。
- B7：跨程序集基类 → 信息，无法解析。
- B8：读取前后 SHA256 不变；输入文件夹没有新文件。
- B9：退出码 64、65、66、70、73 的情形。
- B10：IL 检查：确认 12 个调用点真正声明的类型是嵌套基类。

### 11.2 D8 确认后的预期（2026-12-28）

| 用例 | 预期 |
|---|---|
| B1 OuterBaseAccess | 6 行：ReadIntBaseGet 高、CallIntBaseGreet 中、ReadProtBaseGet 高、CallProtBaseGreet 低、ReadPIBaseGet 高、CallPIBaseGreet 低 |
| B2 OuterBaseSet | 6 行，全部高（直接与经派生类各一） |
| B3 base. 调用 | 不列出（OuterBaseCall 的调用方 0 行） |
| B4 外层类之外（MainSide，公开） | 6 行：GetIntDerName 高、CallIntDerGreet 中、GetPIDerName 高、CallPIDerGreet 低、SetIntDer 高、SetPIDer 高 |
| B5 顶层非公开基类 | 2 行，信息 |
| B6 公开嵌套基类 | 2 行，信息 |
| B7 跨程序集基类（Avalonia.Stub.dll） | 2 行，信息；退出码 0 |
| B8 SHA256 与文件列表不变 | 通过 |
| B9 退出码 64、65、66、73 | 通过。70 未实现（NOT RUN，与 ctor 的 E14 相同的理由，D13） |
| B10 IL（12 个调用点的声明类型） | 通过（不依赖工具） |
| B11 对照组的调用方（D8） | Program（公开，3 行，高）；InternalSide（内部，3 行，高）；Program 的 lambda 类（私有，3 行，高）。调用方都列出，可见性标注正确 |
| B12 文件夹模式（D8） | 退出码 0；行数与文件模式相同 |
| B13 外部基类的重载（D10，2026-12-29 加入） | OuterOverload 中 CallNoArg、CallInt 各 1 行，都是信息；CallStr（派生类自己的重载 Greet(string)）不列出 |
| R5 保护版判定（14 个） | B4-main-set-int-der、B4-main-set-pi-der 的预期改为抛出 MissingMethodException（观察值，见 11.3） |
| B14 派生类内的调用与基类自己的方法体（D11，2026-12-29 加入） | 不列出：0 行（调用方是 IDer、PDer、PIDer、INest、PNest、PINest，以及 IBase、PBase、PIBase 自己的方法） |
| B15 外层类直接调用嵌套基类（D11 对照） | OuterSelf 的 9 行：IBase 的 3 个为中，PBase 与 PIBase 的 6 个为低 |
| R6–R8 D11（探针观察值，见 11.5） | R6 派生类内调用继承成员与嵌套派生类（18 个）两版都正常返回；R7 基类方法体内的自调用（9 个）两版都正常返回；R8 外层类直接调用内部基类（3 个）普通版正常，保护版抛 MissingMethodException |

### 11.3 为什么 R5 的两项预期改了

第一次运行中，B4-main-set-int-der 与 B4-main-set-pi-der 预测正常返回，实际抛出 MissingMethodException。预期原本来自 ctor 探针的 S-I-4、S-PI-4（lambda 中的 set，不抛）；对照组 B4c、B4d、B4e 显示同类 set 在外层类之外也抛出。D8 要求按行为分级，所以等级依据观察值，预期也改为观察值。第一次运行记录（11.4）保留。这一改动已由用户确认（第 12 节 D9，2026-12-29）。

### 11.4 第一次运行结果（2026-12-28，保留）

运行 `tests\benchmarks\test_base_member_check.ps1`（第一次运行，23 个用例）：PASS 9，FAIL 13，NOT RUN 1，INFO 21，退出码 1。加入对照组后（32 个用例）：INFO 30，其它结果相同。

- FAIL 13 = R5 的 2 项（第 1 条）+ T 组 12 项（工具未编译，STEP 4 未做，按设计记为 FAIL）。NOT RUN 1 = B9e（未实现）。
- 第一次运行有 23 个用例（B1 至 B6 各组）。之后加入 9 个对照用例（B4c、B4d、B4e，只记录，不判定）。R5 的结果在加入前后相同。

1. **R5 不符（2 项）**：B4-main-set-int-der、B4-main-set-pi-der 预测 OK，实际抛出 MissingMethodException。B1、B2 的 12 项与预测一致。预测依据是 ctor 探针的 S-I-4、S-PI-4。那两处是 `tests\test_files\ctor_param_check\b\Program.cs` 第 79、85 行的 lambda（`() => new OuterS.SIDer { Name = "ann" }`），set 写在 lambda 里，不是 Main 的普通代码。
2. **对照组（信息）**：
   - B4c：调用方是 Program 的公开静态方法。经派生类的 get（int）和 set（int、pi）全部抛出。
   - B4d：调用方是 internal 顶层类型 InternalSide 的公开方法。get（int）和 set（int、pi）全部抛出。
   - B4e：与 ctor 的 S-I-4、S-PI-4 相同写法（set 写在 Main 的 lambda 里）。get（int）和 set（int、pi）全部抛出。
   - 结论：在本探针中，调用方是公开方法、internal 类型还是 lambda，结果都一样（都抛）。所以 ctor 那两处不抛，不能用调用方的位置或可见性解释。原因未查明；下一步是比对两边保护版的 IL（未做）。
3. **原有信息项**：
   - B3（base. 调用）：不抛。
   - B4 经派生类：get（int）抛出，普通方法（int）抛出，get（pi）抛出，普通方法（pi）不抛。
   - B5（顶层非公开基类）：get 和普通方法都不抛。
   - B6（公开嵌套基类）：get 抛出，普通方法不抛。这是新发现：公开嵌套基类的 get 也会出错，与 D8 之前的信息规则不符。
4. **IL（B10）**：12 个调用点的声明类型全部正确（嵌套基类）。但它们的引用种类是 MethodDef（同一程序集的方法定义），不是 MemberRef。所以 B10 原文"MemberRef 的父类型"的假设不成立；基准只检查声明类型。
5. **B7 输入**：实际用的是 `Avalonia.Stub.dll`（命名空间为 Avalonia 的小假程序集），不是 Avalonia 包。B7 的 T 组检查尚未运行（工具未编译）。
6. **对 spec 的影响**：D8 之前的信息规则（外层类之外的调用方记为信息）与 D1（只列公开调用方）都与第一次运行结果不符，因此改为第 5 节的规则。

### 11.5 D11 第一次运行结果（2026-12-29，保留）

探针新增 D11 组的 30 个 INFO 用例：D11-der 9 个（派生类内直接引用继承成员，三种可见性，普通方法、get、set）、D11-nest 9 个（嵌套派生类，同样三种）、D11-self 9 个（外层类直接调用基类的方法、get、set，基类分内部、受保护、protected internal 三种）。第一次运行的 27 个用例之后加入 D11-selfvia 3 个：从内部派生类 IDer 的方法进入，使基类方法体内的自调用与外层直接调用分开。

- 普通版：全部正常返回（hi、ann、ok）。
- 保护版（bs.exe 目录模式，Obfuscar 3.0.0-beta.22）：
  - D11-der、D11-nest（18 个）：全部正常返回。
  - D11-self-prot、D11-self-pi（受保护与 protected internal 基类，6 个）：全部正常返回。返回值证明基类方法体内的调用执行了，例如 SelfMethod 返回 hi，说明它内部的 Greet() 成功。
  - D11-selfvia-int（从内部派生类 IDer 进入，基类方法体内调用 Greet 与 Name，3 个）：全部正常返回。
  - D11-self-int（外层类直接调用内部基类的方法、get、set，3 个）：全部抛出 MissingMethodException，与 B1、B2 相同。因为 D11-selfvia-int 正常，这三个失败来自外层的直接调用，不来自基类方法体内的自调用。
- 结论：在本探针中，派生类内的调用、嵌套派生类和基类方法体内的自调用都不抛。第 5 节的排除规则（这些调用方不列出）与结果一致，工具代码没有改。
- 限制：类很简单（方法返回常量，属性是常量 get 和空 set）；没有测覆写、泛型基类、接口；调用方嵌套在 N 之内但不是派生类的情形没有测。只测了 Obfuscar 3.0.0-beta.22。
- 基准：加入 R6–R8（探针观察值，探针运行后写定，不是事先的预测；处理方式与 D9 相同）、B14（派生类与基类自调用不列出，0 行）、B15（外层类的 9 行：内部基类 3 个为中，受保护与 protected internal 6 个为低）。运行结果：PASS 30，FAIL 0，NOT RUN 1（B9e），INFO 60，退出码 3。

### 11.6 补测结果（2026-12-29，保留）

补测在探针中加入五个外层类，共 20 个 INFO 用例：OuterOverride（覆写，OV，5 个）、OuterGeneric（泛型，GN，6 个）、OuterInterface（接口，IF，3 个）、OuterNonDerived（嵌套在基类之内、不是派生类的调用方，NC，4 个）。另加 OuterVirtual 对照（VC，2 个：非基类内部类型的虚方法与虚属性）。检查 R9–R13 与 B16–B20 的值是第一次运行后写定的观察值（与 D9、R6–R8 的处理相同）。

- **覆写（R9，B16）**：普通版返回 bob、hey、bob、hey、yo。保护版：经派生类与经基类引用的 get、方法共 4 个抛出 MissingMethodException；受保护基类的覆写返回 yo。工具：5 行。经基类引用的 get 与经派生类的 get 都是高，两种方法都是中，受保护基类的覆写是低。IL 中的声明类型都是基类，所以经派生类的写法也被列出。
- **泛型（R10，B17）**：普通版全部正常返回。保护版：内部泛型基类的 get、set 与方法共 5 个抛出（经派生类与直接引用用 int 实例化的基类）；受保护泛型基类的方法返回 hi。工具：6 行。GnGetDer、GnGetDirect、GnSetDer 为高；GnMethodDer、GnMethodDirect 为中；GnMethodProtDer 为低。
- **接口（R11，B18）**：普通版与保护版都正常返回。工具：0 行（接口不是基类，不在基类集合内）。
- **嵌套的非派生调用方（R12，B19）**：普通版与保护版都正常返回。工具：4 行，都是信息（调用方是 NBase 与 PNBase 之内的嵌套类型 Helper、PHelper，不是派生类）。
- **对照（R13，B20）**：非基类的虚方法与虚属性在普通版与保护版都正常返回，所以保护版的抛出与虚成员本身无关。工具：0 行。

**结论**：观察值与第 5 节的规则一致。抛出的调用都被列出；不抛出的受保护覆写与受保护泛型方法列为低；接口与非基类的虚成员不列出；嵌套非派生调用方列为信息。工具代码没有改，没有新的决定。

**限制**：类很简单（方法返回常量，属性是常量 get 和空 set）；只测了 Obfuscar 3.0.0-beta.22。未测：泛型方法、显式接口实现、接口默认方法、protected internal 基类的覆写、非泛型基类的直接 get。

**成员名**：B16–B20 核对的是调用方方法名与等级，不核对工具报告的成员名（B1–B15 的写法相同）。成员名按探针源码人工核对：OvGetBase、OvGetDer、GnGetDer、GnGetDirect 为 get_Name；GnSetDer 为 set_Value；OvMethodBase、OvMethodDer、OvMethodProtBase、GnMethodDer、GnMethodDirect、GnMethodProtDer 为 Greet。

**探针的写法**：同一外层类中，若派生嵌套类写在它的基类之前，bs protect 在写入阶段退出码为 1，报 `Unexpected handle kind: TypeDefinition`。把派生类移到基类之后即可通过。只观察了一次，原因未查。PNDer 因此放在 PNBase 之后。

**基准修正（R3）**：补测时发现 R3 原来在输出文件夹里取第一个同名的 BmcProbe.dll，可能取到未保护的副本。现在只读取 `protected\BmcProbe.dll`，bs 退出码不是 0 时不运行保护版。

**运行结果**：PASS 40，FAIL 0，NOT RUN 1（B9e），INFO 80，退出码 3（只有 NOT RUN）。

## 12. 需要你决定的事项

- **D1 调用方范围**：被 D8 取代（所有调用方都列出，并标注可见性）。
- **D2 风险分级**：用户 2026-12-28 确认：三级加信息，标签为 高、中、低、信息（第 5 节）。
- **D3 静态成员、私有成员、字段和事件访问器**：用户确认，记为信息，不计风险（第 5 节）。
- **D4 新增探针**（B3–B6，对照组 B4c–B4e）：用户确认（第 11 节）。
- **D5 Obfuscar 版本**：未做。上游说 3.0.3 已修复嵌套基类的名字问题（第 2.3 节），我们没有验证。要用一次性探针测 3.0.3，需要安装 .NET 10 运行时，这是系统改动，需要你同意。未经同意，不改锁定版本，也不安装运行时。
- **D6 退出码**：用户确认，沿用 ctor_param_check（第 7 节）。
- **D7 构造函数调用**：用户确认：第一版不检查构造函数，列为已知缺口。
- **D8 调用方范围**（取代 D1）：用户确认：全部列出调用方，标注调用方可见性，按行为分级（第 5 节）。等级依据第一次运行观察。
- **D9 R5 两项预期改为观察值**（第 11.3 节）：用户确认（2026-12-29）：是，按观察值。理由：等级按行为分级，观察值就是现有行为的记录；第一次运行记录保留在第 11.4 节，改动可以追溯。
- **D10 同名方法按参数区分**（第 6 节第 3 步，2026-12-29）：用户确认（2026-12-29）：是，同名重载按参数区分。理由：只按名字时，派生类自己的重载会挡住外部基类的成员，造成漏报；B13 覆盖这一情况。
- **D11 派生类内的调用**（第 5、10 节，2026-12-29 STEP 8 审查指出）：**用户 2026-12-29 确认：保留现行规则（第 5 节）。** 范围（探针结果，第 11.5、11.6 节）：派生类内直接引用继承成员、嵌套派生类、基类方法体内的自调用，在保护版都不抛，因此不列出。探针中抛出的调用都被列出：外层类直接调用内部基类（D11-self-int）、外层类经派生类调用（第 11.6 节的覆写与泛型探针）、外层类之外的调用方（B4，第 5 节）。注意：不能概括为“只有外层类直接调用内部基类会抛”，外层类之外的调用方也会抛。未测的形式见第 10 节。

## 13. 之后的步骤（项目 STEP）

1. STEP 1 规格：本 spec 按 D8 更新（2026-12-28）。
2. STEP 2 基准：按 D8 改写期望，并新增 B11、B12（2026-12-28）；D2 的标签改写在基准中同步（见 11.2 与基准的提交）。
3. STEP 3 GitHub 调研：补完整版，结果写在第 3 节。
4. STEP 4 工具代码：dnlib，只读。2026-12-29 完成：`Program.cs`、`build.ps1`；`deploy.ps1` 已加入（dist 下生成 `base_member_check.exe`）。
5. STEP 5 基准：全部 PASS 才算完成。B9e 未实现，与 ctor 的 E14 同样按 D13 处理。2026-12-29：PASS 25，FAIL 0，NOT RUN 1（B9e），INFO 30，退出码 3；加入 D11 后：PASS 30，FAIL 0，NOT RUN 1（B9e），INFO 60，退出码 3；加入补测后：PASS 40，FAIL 0，NOT RUN 1（B9e），INFO 80，退出码 3（第 11.6 节）。
6. STEP 6–7：自审，提交。
7. STEP 8 交叉审查（2026-12-29，DeepSeek，深度思考与智能搜索均关闭）：摘录约 6,500 字。逐条核对后：未发现需要改代码的缺陷；两条说法不成立（r.Name 为 null 会 NRE；IsNestedWithin(d, d) 为真）；462 行排除派生类调用是第 5、6 节的设计；当时只有 base. 调用测过（B3），其它派生类调用没有测过，已写入第 10 节；D11 之后已测（第 11.5 节）。TypeMask 与 EffMask 不在摘录里，由我自己读代码确认。Claude 审查已停用。
8. D5 另行处理：Obfuscar 3.0.3 的一次性探针，需要你同意安装 .NET 10 运行时。
9. D11 探针（2026-12-29）：STEP 2 基准（R6–R8、B14、B15，以及 30 个 INFO 用例）已写；STEP 5 运行结果见第 11.5 节。STEP 6 自审中修正了基准的一处写法：Expected-Value 只识别中间的 -get-、-method-，末尾的编号（如 D11-der-int-get）预期值错；修正后 R2、R5 的结果不变。STEP 7 提交到本地 main。STEP 8 交叉审查：D11 摘录已于 2026-12-29 发给 DeepSeek（深度思考与智能搜索关闭）；三条意见逐条核对后未发现需要改代码的缺陷（第 12 节 D11）。
10. 补测（2026-12-29）：STEP 1 规格见第 11.6 节；STEP 2 基准 B16–B20、R9–R13 已写；STEP 5 运行：PASS 40，FAIL 0，NOT RUN 1（B9e），INFO 80，退出码 3；STEP 6 自审中修正了 R3 取保护版文件的方式（第 11.6 节）。STEP 7 提交到本地 main。补测的 STEP 8 已于 2026-12-29 完成（DeepSeek，深度思考与智能搜索均关闭；摘录约 11,800 个字符）。逐条核对后未发现需要改代码的缺陷。提出的疑问：B16、B17 不核对成员名（属实，已人工核对并记入第 11.6 节的限制）；B19 的调用方分隔符（运行结果是 /，疑问不成立）；$tNames 的索引（运行输出的检查名与内容一致，疑问不成立）。其它 PowerShell 写法与探针代码的核对没有发现问题。Claude 审查已停用。
