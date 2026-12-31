# 依赖与版本登记（dependencies.md）

> 本文件登记项目实际使用的库和版本。README 的"锁定技术栈"若有调整，必须在此记录原因。
> 最近更新：2026-12-30（新增 LIEF 与 MinGW 的本地哈希，见下方两节；2026-12-23 登记 WSL 上的 .NET 8 运行时与 Windows 的 dotnet SDK 9.0.320）

## 已确认的技术决策（Module 1A，经人工确认）

1. **托管侧实现语言 = C#**
   - 原因：锁定库 dnlib 是 .NET(C#) 库，无法从 C 直接调用；`src/dotnet/` 模块用 C# + .NET Framework 4.7，`src/native/` 模块仍用 C。README 原本就把两类分在不同目录，此处只是把说明补明确，未更换任何锁定库。
2. **JSON 输出 = .NET Framework 内置方式，不引入未锁定的第三方库**（手写轻量序列化，完全控制结构与 IL 偏移字段）。
3. **Avalonia 匹配**：命名空间以 `Avalonia.` 开头 **或** 正好等于 `Avalonia` → `skip: true`。
4. 输出：默认写入 JSON 文件；可选参数打印到屏幕（stdout）。

## 库清单

| 用途 | 库 / 工具 | 版本 | 来源 | 状态 |
|------|-----------|------|------|------|
| .NET IL 读/写 | dnlib | v4.5.0（GitHub 最新 release） | NuGet 包 `dnlib.4.5.0.nupkg`（GitHub release 无预编译 dll） | ✅ 已下载。`module_1a/dnlib.dll` 的 SHA256 `97EF5328D1D1703924C48D9CD1D45B7227FE3836E116DCDED623B6A0DBD52C23` 与官方 nupkg 的 `lib/net45/dnlib.dll` 一致（2026-12-21 核对） |
| C# 编译器 | csc.exe (.NET Framework) | v4.0.30319 | `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`（系统自带） | ✅ 本机已有 |
| .NET SDK（`deploy.ps1` 的 4A 编译、测试夹具的 `dotnet build`） | dotnet SDK | 9.0.320（默认安装位置；同时装有 .NET 8 运行时 8.0.23、8.0.33） | 系统已安装，2026-12-23 核对。编译目标仍是 net8.0（4A、BsVm.Runtime） | ✅ |
| 目标运行时 | .NET Framework | 4.7 | 系统自带 | ✅ |
| 版本控制 | git | 2.55 | 系统自带 | ✅ |
| GitHub 访问 | gh (GitHub CLI) | 2.98 | 系统自带 | ✅ |
| JSON 解析 | System.Web.Extensions（JavaScriptSerializer） | .NET Framework 4.x 自带 | 框架程序集，本机 GAC 已确认可用 | ✅ 已确认（Module 1B 决定点 D） |
| 保护引擎（外部工具，仅调用，不改写） | ConfuserEx2 | 1.6.0（mkaring/ConfuserEx，release v1.6.0，2022-01-17） | `ConfuserEx-CLI.zip`，GitHub 未提供摘要，本地算得 SHA256 `A00DE7CDDC740F7EDB1BAAB4C6C9073553DCC88F7E873D15B7FD34DDD33753D7`。2026-11-20 重新从 release 下载（1,943,620 字节），SHA256 一致；解压到 `tools\ConfuserEx-1.6.0\`（已加入 `.gitignore`），`Confuser.CLI.exe` 与 `Confuser.Core.dll` 的 SHA256 与 1C 常量一致 | ✅ 已下载、已实测（2026-11-20：F2、F3 基准通过） |
| .NET 8 保护引擎（外部工具，仅调用，不改写） | Obfuscar.GlobalTool | 3.0.0-beta.22（obfuscar/obfuscar，MIT，LeXtudio 维护） | NuGet 包 `obfuscar.globaltool.3.0.0-beta.22.nupkg`，5,596,857 字节，SHA256 `36EA43A84D83642ADEE9ECEE3D370F36687602B24FEDCF98FCDB572A5A873709`，SHA512（base64，与 NuGet v2 API 的 PackageHash 一致）`XEKW1r1xb5FCUbo2LYhRZjIOM817U8KkLZBd3nAAhzEWfOvJh4JyF3fCkOaeULTZFF9/hcn35FrxqzF9KkgwJw==`。下载：`https://api.nuget.org/v3-flatcontainer/obfuscar.globaltool/3.0.0-beta.22/obfuscar.globaltool.3.0.0-beta.22.nupkg` | ✅ 已下载、已实测（.NET 8 Hello World；.NET 8 Avalonia 11 最小程序） |
| 测试程序 DataGrid（仅 `tests/dotnet8_complex`，不进入 BinaryShield 工具本身） | Avalonia.Controls.DataGrid | 11.0.10（与 Avalonia 同版本） | NuGet 包，`PackageReference` 写在 `ComplexDemo.csproj` 中，随 `/restore` 下载 | ✅ 已编译、已在 Windows 和 Linux 运行（2026-11-13） |
| 演示：C++ 编译期字符串加密（仅 `tests/string_encrypt_demo`，不进入 BinaryShield 工具本身） | ADVobfuscator | commit `9058623d0caf1fdf784d16e7f9233d29a5993acb`（2026-10-27），BSD-3-Clause-Clear | `git clone` 到 `tests/string_encrypt_demo/third_party/`（已加入 `.gitignore`，不提交） | ✅ 已编译、已验证（2026-11-14） |
| 演示：Rust 编译期字符串加密（仅 `tests/string_encrypt_demo`） | obfstr | 0.4.6，commit `9e56c1938dfd3bd65fe305fbafcb57394c701356`（2026-07-17），MIT | `rust/Cargo.toml` 从 GitHub 按 rev 拉取 | ✅ 已编译、已验证（2026-11-14） |
| 演示工具链：C++ 编译器 | MinGW-w64 GCC（WinLibs POSIX UCRT） | 16.2.0（r3） | winget `BrechtSanders.WinLibs.POSIX.UCRT`（2026-11-14 经用户授权安装） | ✅ 已安装 |
| 演示工具链：Rust | rustup 1.29.3，rustc 1.100.0，`stable-x86_64-pc-windows-gnu` | 1.100.0 | winget `Rustlang.Rustup`（2026-11-14 经用户授权安装）；GNU 工具链用 `rustup toolchain install` 安装 | ✅ 已安装（默认 MSVC 工具链不可用，缺 `link.exe`） |
| 3A 原生工具链（C 核心与 C++ 包装层，决定 K，2026-11-20） | MinGW-w64 GCC（WinLibs POSIX UCRT） | 16.2.0（r3），同上方演示行 | winget `BrechtSanders.WinLibs.POSIX.UCRT`，已安装；同包含 cmake、ninja、mingw32-make。VC++ 未安装，MSVC 方案取消 | ✅ 已安装 |
| PE 解析（3A 包装层，决定 L） | LIEF | 1.0.0（tag `1.0.0`，tag 对象 `1280d788…`，commit `d05b3499…`，Apache-2.0） | 源码包 `https://codeload.github.com/lief-project/LIEF/tar.gz/refs/tags/1.0.0`，文件 `LIEF-1.0.0.tar.gz`，20,009,137 字节，SHA256 `2CF412695FF739D82E129DB441E5C2025F3BB4873A3D3A1D3DD4CF300B682ABD`（尚未核实上游是否提供源码包的官方哈希；此值为本地计算，用于今后比对）。解压到 `tools\LIEF-1.0.0\src`；`examples/python`、`examples/rust` 两个符号链接在 Windows 上未能创建，不影响 `LIB_LIEF`。构建：MinGW GCC 16.2，`LIEF_ASM=OFF`，PE + COFF，其余模块关闭，结果 291/291 通过。链接需追加 `-lws2_32 -lbcrypt`（放在 `libLIEF.a` 之后）。门槛 1（解析 PE）PASS。 | ✅ 源码已下载并核对；MinGW 构建通过；解析 PE 门槛通过；PE 写回门槛通过（新增节、改入口点，运行结果与原程序一致）。COFF 符号表指针问题已在代码中处理：写回后修正 `PointerToSymbolTable`，并比较符号表（`module_3a.c` 第 596–613、723 行；spec 第 5.2 节第 11 步）。spec 第 2.3 节保留缺陷的原始描述 |
| 反汇编（3A 门槛 2，决定 L） | LIEF Extended（不在公开源码包内） | — | 反汇编与汇编器属于 LIEF Extended（`doc/sphinx/extended/intro.rst`，需用 GitHub 账号登录 `extended.lief.re`）。`LIEF_ASM=ON` 时 `src/asm/asm.cpp` 不编译，链接失败（缺 `demangle` 与扩展版符号）；`LIEF_ASM=OFF` 时运行报 "Assembler/disassembler not available"。**门槛 2 FAIL，与编译器无关，MSVC 也无法解决。** | ❌ 未通过（LIEF 公开源码不含反汇编）；由 Capstone 5.0.9 替代，见下一行 |
| 反汇编（3A 门槛 2，决定 L 的替代） | Capstone | 5.0.9（release 2026-05-28，GitHub 上标为稳定版的最新版；6.0.0-Alpha11 更新但名称含 Alpha，未采用），BSD（`LICENSE.TXT`） | 源码包 `https://github.com/capstone-engine/capstone/releases/download/5.0.9/capstone-5.0.9.tar.xz`，4,916,468 字节，SHA256 `1B70351879F6998998EBCBE09BD5F3C5E27127E985AF14722CBE52C11C35178E`，与上游 `capstone-5.0.9.tar.xz.sha256` 一致（已核对）。解压到 `tools\Capstone-5.0.9\src`，构建目录 `tools\Capstone-5.0.9\build`：MinGW GCC 16.2，静态库，仅 x86（`CAPSTONE_X86_SUPPORT=ON`、`CAPSTONE_ARCHITECTURE_DEFAULT=OFF`），无测试与 cstool。产物 `libcapstone.a`，2,445 KB。使用方编译时需定义 `CAPSTONE_STATIC`。 | ✅ 已下载并核对；MinGW 构建通过；RIP 相对 LEA 门槛 PASS |

## 本地哈希记录（2026-12-30；只计算本机文件，未联网）

说明：下表是本机文件的 SHA256（`Get-FileHash`）。尚未与上游核对（没有查询上游是否提供摘要或校验值），所以它们只能用来发现以后本地副本是否被改动，**不能证明文件与上游一致**。

### LIEF 1.0.0：源码包与 third-party 压缩包（`tools\LIEF-1.0.0\`）

| 文件（相对 `tools\LIEF-1.0.0\`） | 字节 | SHA256（本地计算） |
|---|---|---|
| `LIEF-1.0.0.tar.gz` | 20,009,137 | `2CF412695FF739D82E129DB441E5C2025F3BB4873A3D3A1D3DD4CF300B682ABD`（与上方 LIEF 行一致） |
| `src\third-party\Catch2-3.12.0.zip` | 1,719,426 | `E1E1592DBC971D9196B379AEF1882F7D427CEAF0ECF6CAE40B575D580DD83648` |
| `src\third-party\expected-1.3.1.zip` | 31,393 | `68BBFD81A6D312C4518B5A1831F465FA03811355AF9AA9C7403348545D1D2A56` |
| `src\third-party\frozen-61dce5a.zip` | 220,895 | `C94BA33D5369749E8D8BA12FB87D60DE02DDAC981051383A8D321968ABB6A314` |
| `src\third-party\json-3.12.0.zip` | 137,984 | `6A2249E5D61C2A8351ABFAC218E08E9A43426DDDB493950D30F3B8ACFBBC648D` |
| `src\third-party\mbedtls-4.0.0.r0.gec4044008d.zip` | 4,622,302 | `01AEC4471547DEC5308853FF0D797611A68A521A10496898B626035DFDC07183` |
| `src\third-party\Melkor_ELF_Fuzzer-ac2495b.zip` | 55,251 | `8CCCC4CA5E05E305215CC74761413746B660B76F5869A563F52CEC1F23D79F2E` |
| `src\third-party\nanobind-2.13.0.r18.g4db9ed3f.zip` | 1,174,108 | `E5A4617F3D0DF623C84CDC7D56361CCC61E73D83029A1E006A82E283CAF57C01` |
| `src\third-party\spdlog-1.17.0.zip` | 364,388 | `B11912A82D149792FEF33FABD0503B13D54AEAC25C1464755461D4108EA71FC2` |
| `src\third-party\tcb-span-b70b0ff.zip` | 3,835 | `F3D47ED83507FCE94245A9F3CF97BC433CD1116F94D11AC0DCA1A6F53BBEB239` |
| `src\third-party\utfcpp-4.0.9.zip` | 51,008 | `73802895D0CF7B000CDF8E6EE5D69B963A829D4EA419562AFD8F190ADEF87D5F` |

- 尚未查询上游是否为这 10 个 zip 记录哈希或摘要。以上只是本地计算值，用于今后比对，不是已核实的上游校验值。
- Capstone 5.0.9 源码包的哈希见上方 Capstone 行（与上游 `.sha256` 文件一致）。

### 许可证文件（N4，`deploy.ps1` 把它们复制到 `dist\licenses\`）

| 文件（相对 `tools\`） | 字节 | SHA256（本地计算） |
|---|---|---|
| `LIEF-1.0.0\src\LICENSE`（Apache License 2.0） | 11,381 | `998DC6A9D251B4D9D4274D8A7E121FE20C33B1DFD4300BCA276E87DA23DC582E` |
| `Capstone-5.0.9\src\LICENSE.TXT`（Capstone，BSD） | 1,687 | `65E9ED46A59976EDA8F5BD1EA79A680DEA38DD299C760BC9A8D87A764EF5029B` |
| `Capstone-5.0.9\src\LICENSE_LLVM.TXT`（LLVM 部分的许可证） | 3,331 | `DFDCA2D7FDBABFD937F9DC41B7F61647B0E6CB1F9EE767ECB4520F979EBE91DA` |

## MinGW 本地哈希（2026-12-30；只计算本机文件，未联网）

说明：下表是 WinGet 安装目录中的文件（`<WinGet 包目录>\mingw64\` 下的文件），不是 WinLibs 压缩包。压缩包不在本机，它的哈希尚未记录（见本节末）。

| 文件（相对 `mingw64\`） | 字节 | SHA256（本地计算） |
|---|---|---|
| `bin\gcc.exe` | 2,407,950 | `7E7ED95E0333C76AFA593CBB732A4F22C37A9420B091A66B0EBB27077BF3A9B4` |
| `bin\g++.exe` | 2,411,534 | `9C2577EACB115C305D7A1A0B10AA0B16D0B7B697824E151D190C62B21DD2EB8C` |
| `bin\ld.exe` | 1,823,758 | `10F5A42BF947F20CD635920F82B8DBD57472B0CFCF9B43B26CE34FEC8585311E` |
| `bin\as.exe` | 1,865,742 | `893A5CE7DFA429784DFA074E5E708B0B4BF903CACE736C7FFCE7BF4296B66D54` |
| `bin\ar.exe` | 1,195,534 | `0EBAD98097B358E748D63D4F6D5D9BC2CC32E34648920158DF76378BC759F322` |
| `bin\libstdc++-6.dll` | 2,597,845 | `538F48A3FE22186E144934AB2EE96645C2A87A56373ABFD2C8BEC122318FE598` |
| `bin\libgcc_s_seh-1.dll` | 929,969 | `817EAFCCBB104D1A14FA9E4B894927514C8C502EE80AA1427F57872E55EFDCA8` |
| `bin\libwinpthread-1.dll` | 72,171 | `2512E8E9CEECD1C47D894A3CD38B895E1F40F3D42D0CCEBC2A1521EE2FE496A9` |
| `libexec\gcc\x86_64-w64-mingw32\16.2.0\cc1.exe` | 38,396,942 | `F44B800BED609E324EBABE03F3E92EE47BE6787AB02340D02A24CA2E4098F012` |
| `libexec\gcc\x86_64-w64-mingw32\16.2.0\cc1plus.exe` | 40,913,422 | `D12FAAAB93861A1692BB9C65539E60F109A127B901159D6D3586383608CAEFCD` |
| `libexec\gcc\x86_64-w64-mingw32\16.2.0\collect2.exe` | 1,350,158 | `E868C086629A01E6D290116F894482BAD671EFEBD453550FBE61A1AE121CEE4E` |
| `libexec\gcc\x86_64-w64-mingw32\16.2.0\libgcc_s_seh-1.dll` | 929,969 | `817EAFCCBB104D1A14FA9E4B894927514C8C502EE80AA1427F57872E55EFDCA8`（与 `bin` 的同名文件一致） |
| `libexec\gcc\x86_64-w64-mingw32\16.2.0\libwinpthread-1.dll` | 72,171 | `8A89CA788BEE08F5D2EBE8706BD9E0F752AA9FFB4801789641581966A2116E83` |

- `bin\libwinpthread-1.dll` 与 `libexec` 下的同名文件大小相同（72,171 字节），哈希不同。原因未查明，两个文件都来自同一个 WinLibs 包。
- 压缩包（WinLibs POSIX UCRT 16.2.0）的 SHA256：**未记录**。需要联网下载，或从 winget 清单取得 `InstallerSha256` 后再核对。2026-12-30 用户决定：先不联网，暂不记录。

## dnlib 获取方式（无 nuget/dotnet 时）

（2026-11 的记录，部分已过时：2026-12-23 起本机有 dotnet SDK，见上表。）dnlib 的 NuGet 包本质是 zip，取法：
- 下载：`https://api.nuget.org/v3-flatcontainer/dnlib/4.5.0/dnlib.4.5.0.nupkg`
- 解压后取 .NET Framework 目标（`lib/net45/dnlib.dll`，兼容 4.7）
- 编译时 `csc /reference:dnlib.dll ...` 引用即可

## ConfuserEx2 实测结论（Module 1B 研究）

详细过程与证据见 `src/dotnet/module_1b/spec.md` 第 6 节。要点：
- `startswith(...)`、`namespace-prefix(...)` 不是 ConfuserEx2 1.6.0 的合法函数，CLI 会直接报错。
- `namespace(...)` 按**完整匹配**：`Avalonia(\..*)?` 同时覆盖精确命名空间与子命名空间。
- 只写排除规则（不移除保护）**不起排除作用**；必须对每个保护项写 `<protection id="..." action="remove"/>`。
- 保护 ID 共 12 个，`Ki.Compressor.Protection` 不能作为项目里的保护 ID 移除。

## Obfuscar 3.0 beta 实测结论（2026-11-02）

- 包内的运行入口是 `tools/net8.0/any/GlobalTools.dll`，用 `dotnet GlobalTools.dll <配置.xml>` 运行（命令名 `obfuscar.console`）。本机 .NET 8 运行时 8.0.33 可以运行。
- 配置必须使用绝对路径和明确的值。`$(...)` 变量替换会报错（`Variable substitution via $(...) is not supported`）。
- 引用解析：`System.Runtime` 从 `Microsoft.NETCore.App.Ref\8.0.33` 找到，ConfuserEx 那次的引用解析错误没有出现。
- `SkipNamespace Avalonia*` 与 `SkipNamespace CompiledAvaloniaXaml*` 在 mapping 中确实生效（相关类型被跳过）；但不加这两条规则的对照组同样能启动，所以它们的必要性未证明。
- 测试范围（2026-11-02）：只验证了 .NET 8 Hello World 和最小 Avalonia 11 程序的启动与界面显示。
- 配置需要 `<Var name="InPath" value="...">` 指向包含依赖 DLL 的目录（2026-11-12）。没有它时，Obfuscar 只搜索配置文件所在目录，报 `Unable to resolve dependency: Avalonia.Controls`。
- 2026-11-12：ListBox 10,000 项、数据绑定、按钮点击、滚轮滚动，保护前后在 Windows 上通过（`tests/dotnet8_avalonia`，单次运行，模拟鼠标输入）。未测 Linux、DataGrid、复杂 XAML 和大型程序。
- 运行时会输出 net6.0 参考目录不存在的警告（如 `Microsoft.NETCore.App.Ref\6.0.0`），不影响结果。
- Linux 运行（2026-11-12）：测试程序用 `dotnet publish -r linux-x64 --self-contained`，运行时随程序一起发布，Ubuntu 上不需要安装 .NET。Ubuntu 没有 ICU（libicu），测试用 `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`。X11 运行库（libice6、libsm6、libxi6、libxext6、libxrender1）用 `apt-get download` + `dpkg-deb -x` 解压到 `tests/dotnet8_avalonia/out/linux/syslibs`，不用 sudo。真实 Linux 部署要装 libicu 或保留不变模式，需要写进部署说明。

## 待办 / 开放问题

无。2026-12-21 核对：
- dnlib.dll 已与官方 nupkg 的 `lib/net45` 核对一致（见上表）。
- 测试 DLL：仓库内有 `tests/test_files/sample_src.cs`（源码，含字符串字面量和 `Avalonia` 命名空间）与 `sample.dll`，1A 基准直接使用。

## Module 4A 新增依赖（2026-12-20，IL 虚拟化改写器 `module_4a`）

| 用途 | 库 / 工具 | 版本 | 来源 | 状态 |
|------|-----------|------|------|------|
| .NET IL 读/写（4A 改写器，仅 `src/dotnet/module_4a`） | AsmResolver.DotNet | 6.1.0（MIT；传递依赖 AsmResolver、AsmResolver.PE、AsmResolver.PE.File，同版本） | NuGet 包 `asmresolver.dotnet.6.1.0.nupkg`，`.nupkg.sha512`（base64）`t/gbDlTCj8bd9VRRWyhOhlFC1zL7s43bXNyeE80jiRDkGutrAY8EsqgRo3fKRHEp7kb29dm8cT3xkI+pDtqadg==`；由 `module_4a.csproj` 的 `PackageReference` 拉取 | ✅ 已编译；4A 基准 53 PASS、0 FAIL、1 NOT RUN（2026-12-21，F03 等待目标程序）。用户在 STEP 1 选定（D1）。nupkg 的 sha512 已于 2026-12-21 与本地缓存核对一致 |
| JSON 读写（4A：vm.json、vm-report.json、deps.json） | System.Text.Json | .NET 8 框架自带 | 框架程序集，不是新增包（spec 第 5 节第 2 步） | ✅ |
| 4A 运行时（随改写副本分发） | BsVm.Runtime | 1.0.0.0（本仓库项目，`src/dotnet/module_4a/runtime`，net8.0 类库） | 本仓库源码，无外部包 | ✅ 已编译，由 `module_4a` 复制到输出目录 |

说明：`module_4a` 与 `BsVm.Runtime` 都只用于 .NET 8 程序集。CLAUDE.md 已于 2026-12-21 收录 4A 与 AsmResolver 6.1.0（锁定依赖表与模块列表）；交付计划表未为 4A 分配版本号。

## WSL（Ubuntu 26.04.1）上的 .NET 8 运行时（2026-12-23 登记）

| 用途 | 库 / 工具 | 版本 | 来源 | 状态 |
|------|-----------|------|------|------|
| 测试用运行时（不随交付物分发） | Microsoft.NETCore.App（.NET 8 共享框架） | 8.0.34，安装在 `/usr/share/dotnet` | 2026-12-22 用 sudo 手动安装。安装方法没有记录（2026-12-23 检查：不是 apt 包，没有 `/usr/bin/dotnet`，shell 配置文件里没有相关设置）。 | ✅ 已在用：Linux 框架依赖包的 UI 测试（`test_linux_package.ps1`，P6，2026-12-22）；WSL 上的 `--vm` UI 测试（2026-12-23，设置 `DOTNET_ROOT=/usr/share/dotnet`）；WSL 上的控制台非 UI 检查（2026-12-23） |

说明：
- 交付包不含 .NET 运行时（Linux 决定 L1：框架依赖，见 `src/dotnet/linux_package/spec.md`）。运行包的人需按 `src/dotnet/linux_package/INSTALL_LINUX.template.txt` 自行安装 .NET 8。
- 这是本机 WSL 的系统级改动。撤销前需先确认：撤销后，上面的 P6 测试和 WSL 的 `--vm` UI 测试无法运行，直到重新安装。
- WSL 里只装了运行时，没有 SDK。
