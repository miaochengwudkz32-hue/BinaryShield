# BinaryShield

BinaryShield 是用于保护 .NET 程序的工具，统一入口是 `bs.exe`。
对 .NET 8 程序，它调用 Obfuscar 做重命名和字符串保护；另有可选的 IL 虚拟化（4A，默认关闭，需要 `--vm` 才启用）。

**当前版本**：v0.1-interim（初步版，预发布），供评估使用。下载、测试结果和已知限制见 Release 页面：
https://github.com/miaochengwudkz32-hue/BinaryShield/releases/tag/v0.1-interim

**使用方法**：见 [USAGE.md](USAGE.md) 第 14 节。

**注意**：
- 本仓库早期版本使用 ConfuserEx2（`module_1c.exe`）。v0.1-interim 不含 ConfuserEx，`module_1c.exe` 在该版本中不可用。USAGE.md 第 1–12 节主要描述 ConfuserEx2 流程，不适用于该版本。
- 不支持原生 PE/ELF 程序。.NET Framework 4.x 程序在本版本中不支持。
- 保护不是加密，详见 Release 页面的限制。

**仓库内容**：`src/` 源代码与规格；`tests/` 基准测试与示例程序；`docs/research/` 调研笔记；`USAGE.md` 使用说明；`LICENSE`（MIT）。
