# CLAUDE.md — BinaryShield 工作手册（给 Claude Code 看）

This file is the working manual for Claude Code on this project.
Public-facing description: `README.md`. Detailed usage: `USAGE.md`.

## Project scope

An integration and configuration layer that wraps existing open-source .NET and
native binary processing libraries into a unified, Avalonia-compatible build pipeline.

This project prefers to wrap established open-source tools rather than write its own.
It configures, extends, and glues together established open-source tools — ConfuserEx2 for .NET
(native side: LIEF and Capstone; Module 3A complete) — and adds Avalonia-specific compatibility rules that existing tools lack.
Where no suitable existing tool exists, the project may implement its own algorithm
(decision 2026-11-20).

**Does:**
- Download, configure, and invoke ConfuserEx2 as a subprocess
- Read .NET assemblies using dnlib to classify namespaces
- Generate a ConfuserEx2 config file (.crproj) with Avalonia exclusion rules
- Wrap everything in a single CLI command (`module_1c.exe protect`)
- Self-implement a protection algorithm only when no suitable existing tool is available (e.g. Module 3A native PE string encoding; Module 4A .NET 8 IL virtualization; see their specs, and the tool survey in 4A spec §2)

**Does not:**
- Self-implement a protection algorithm (string encoding, IL transformation, etc.) while a suitable existing tool is available
- Replace ConfuserEx2 — it drives ConfuserEx2 as an external tool
- Modify any input binary
- Run on Linux: protection runs on Windows only (see Linux Deployment Plan)

## Delivery Plan

| Version | Scope                                              | Acceptance Test                                          | Status |
|---------|----------------------------------------------------|----------------------------------------------------------|--------|
| v0.1    | Namespace classifier + ConfuserEx2 config generator | Config file correctly excludes all Avalonia.* namespaces | Done (1A, 1B) |
| v0.2    | CLI wrapper: one command runs full pipeline         | Protected binary runs; Avalonia UI smooth                | Wrapper done (1C); real-app window verified; target program not measured; target program DLL pending |
| v0.3    | PE 字符串保护（Module 3A）                           | Protected PE runs with the same output; plaintext strings not found by static search; Avalonia native DLLs byte-identical | Complete (Module 3A; benchmark 36/36; merged to main; target program not yet verified) |
| v1.0    | Unified CLI for .NET targets (`bs.exe`), test suite | All benchmarks pass; protection on Windows, protected output runs on Linux (see Linux Deployment Plan) | In progress: `bs.exe` (2B) exists and handles .NET programs only; native PE is refused (65) and is handled by `module_3a.exe` on its own (decided 2026-12-24, spec 2B §14); the test app runs on WSLg (not native Linux); target program not verified; 4A in `bs.exe` as `--vm` (default off; spec 2B §18, implemented 2026-12-23); ELF out of v1.0 scope (decided 2026-12-23) |

## Linux Deployment Plan (decided 2026-11-01)

**Decision: Plan A.** Protection stays on Windows. Modules 1A–1C and ConfuserEx2 1.6.0 run on Windows, unchanged. The protected output is then copied to Linux and run there. BinaryShield itself never runs on Linux.

**Precondition (confirmed 2026-11-08):** the target program is an Avalonia program, and it must run on both Windows and Linux. The WPF DLL analyzed on 2026-11-05 is not the target and is void. Avalonia runs on Linux, so this plan applies again. The target framework: Module 1A read `targetFramework` .NET 8 from the metadata; the run directory has not been received, so this is not verified yet (see prerequisite 1).

**Why:**
- ConfuserEx2 keeps its `normal` protection strength for .NET Framework 4.x. For .NET 8, ConfuserEx2 cannot process the assemblies, so **Obfuscar 3.0 beta is the protection engine for .NET 8 targets**. Its protection set is much thinner (mainly renaming and string hiding), so .NET 8 targets get less protection.
- No porting: 1A–1C stay on .NET Framework 4.x. There is no .NET 8 rewrite. Module 2A (Obfuscar config generator) exists since 2026-11-20, but it only writes the config. bs protect --obfuscar 现在可以一键完成单个 .NET 8 文件保护。2A is not connected to 1C.
- Protected managed assemblies are IL, so the same DLLs can run on Linux once the runtime matches.

**Not planned:** porting 1A–1C to Linux; protecting native binaries on Linux (the v0.3 LIEF work stays separate).

**Prerequisites not yet verified:**
1. **Target app target framework.** Our test app targets .NET Framework 4.7, which does not run natively on Linux. It would need Mono, and Avalonia on Mono is untested. If the target program targets .NET 6 or later, ConfuserEx2 1.6.0 cannot protect it: it fails even with no protections (`preset="none"`), with `TypeResolveException` for `System.Runtime 8.0.0.0` (tested 2026-11-02). The root cause is inferred and no workaround was tried. Module 1A reports `targetFramework`; check it on the target program DLL first.
2. **Native libraries must be replaced.** 1C copies Windows natives (for example `libSkiaSharp.dll` in `x64\` and `x86\`) into `protected\`. Those do not load on Linux. The Linux package needs the Linux natives (for example `libSkiaSharp.so`). Native files are not IL, so ConfuserEx2 does not touch them. The package step is written: `src/dotnet/linux_package/` (2026-12-22) builds the Linux package from the project and checks it; tested on the test app only. The target program's files are still needed (see W4).
3. **Platform-specific code is not checked.** Windows-only P/Invoke, registry access and backslash paths are not detected by the static checks. They need manual review or a run on Linux. `platform_scan` (2026-12-27; see Current Status) lists these uses for manual review. It does not show whether the program runs on Linux.

**Next steps:**
a. Obtain the target program's files (not received yet; see W4). Module 1A has read the metadata: `targetFramework` .NET 8. If .NET Framework 4.x: protect with ConfuserEx2 via `module_1c`. If .NET 8: protect with Obfuscar 3.0 beta (now done: bs.exe routes .NET 8 to Obfuscar; see Module 2B).
b. Linux runtime decided (L1, 2026-12-22): framework-dependent .NET 8. The target's Linux machine needs the .NET 8 runtime and libicu (L3). `bs.exe` refuses self-contained publish folders (exit 65).
c. Linux test package: done on the test app (`linux_package`, 2026-12-22). The target program still needs its own Linux package (see W4).
d. Start the protected app on Linux; verify the window and that the Avalonia XAML loads. WSL2 Ubuntu (WSLg) is installed and already ran the test app on 2026-12-21 (`run_linux_test.ps1`), so it can host this step. Native Linux has not been tested. The linux_package UI test (`test_linux_package.ps1 -RunUi`) passed 17/17 on WSLg on 2026-12-22, with .NET 8.0.34 installed system-wide in WSL.

## Repository Layout

```
He/
├── README.md              ← public description (for humans)
├── USAGE.md               ← detailed usage (for humans)
├── CLAUDE.md              ← this file (for Claude Code)
├── deploy.ps1             ← builds the tools and assembles dist\ (flat layout for bs.exe; verifies ConfuserEx2 hashes)
├── dependencies.md        ← every library, version, and download method
├── src/
│   ├── dotnet/
│   │   ├── module_1a/     ← namespace classifier (dnlib, read-only)
│   │   ├── module_1b/     ← ConfuserEx2 config generator
│   │   ├── module_1c/     ← CLI wrapper for full .NET pipeline
│   │   ├── module_2a/     ← Obfuscar 3.0 config generator (.NET 8 only; writes obf.xml, does not run Obfuscar)
│   │   ├── module_2b/     ← unified CLI bs.exe (analyze / protect; routes to 1C or to 2A + Obfuscar) — single-file mode complete; directory mode see Current Status (F2 and F3 run with a real ConfuserEx2)
│   │   ├── module_4a/     ← .NET 8 IL virtualization (whitelisted methods → custom interpreter BsVm.Runtime; AsmResolver 6.1.0) — not complete: benchmark 54 PASS, 0 FAIL, 1 NOT RUN (F03)
│   │   ├── ctor_param_check/ ← read-only check (no module number): lists non-public types that System.Text.Json may break after HidePrivateApi; bs.exe does not call it; built by deploy.ps1
│   │   ├── platform_scan/ ← read-only check (no module number): lists P/Invoke into Windows-only libraries, registry types and backslash strings for manual review; bs.exe does not call it; built by deploy.ps1
│   │   ├── base_member_check/ ← read-only check (no module number): lists calls to members of non-public nested base classes (see Current Status); bs.exe does not call it; built by deploy.ps1
│   │   └── linux_package/ ← Linux test package builder: linux-x64 framework-dependent publish, bs.exe directory protection, package and checks P1–P9 (spec.md; no module number)
│   └── native/
│       ├── module_3a/     ← PE string protection (LIEF, Windows x64) — complete; benchmark 36/36
│       └── module_3b/     ← ELF support (future, not in v0.3)
└── tests/
    ├── test_files/        ← sample binaries
    ├── benchmarks/        ← one automated test script per module
    └── dotnet8_avalonia/  ← .NET 8 Avalonia list/binding/click app; Obfuscar end-to-end test (run_test.ps1)
```

## Locked Dependencies (do not change without updating dependencies.md)

| Purpose                        | Tool / Library       | Source                        |
|--------------------------------|----------------------|-------------------------------|
| .NET assembly reading          | dnlib 4.5.0          | NuGet (in repo: module_1a/dnlib.dll) |
| .NET protection engine         | ConfuserEx2 1.6.0    | github.com/mkaring/ConfuserEx (release v1.6.0) |
| .NET 8 protection engine       | Obfuscar 3.0.0-beta.22 | NuGet `Obfuscar.GlobalTool` 3.0.0-beta.22 (MIT) |
| .NET IL read/write (4A rewriter only) | AsmResolver.DotNet 6.1.0 (MIT; transitive AsmResolver, AsmResolver.PE, AsmResolver.PE.File at the same version) | NuGet `asmresolver.dotnet` 6.1.0; sha512 checked; see dependencies.md, section "Module 4A 新增依赖" |
| JSON parsing (.NET FX)         | System.Web.Extensions | .NET Framework 4.x (framework assembly) |
| PE / ELF reading               | LIEF                 | github.com/lief-project/LIEF (1.0.0 PE parse verified with MinGW source build, 2026-11-20; disassembly not available, see dependencies.md) |
| C# compiler                    | csc.exe (.NET FX 4.x) or Visual Studio 2022 MSBuild | system-provided |
| C / C++ compiler (native side, decision K) | MinGW-w64 GCC 16.2 (WinLibs POSIX UCRT) | winget `BrechtSanders.WinLibs.POSIX.UCRT`; see dependencies.md |
| Disassembly (3A gate; LIEF's disassembler is LIEF Extended only) | Capstone 5.0.9 (BSD) | github.com/capstone-engine/capstone (release 5.0.9, SHA256 checked); see dependencies.md |
| Version control                | Git                  | system-provided               |

Details, hashes and download methods: `dependencies.md`.

## Development Workflow (read before every session)

### Session startup (mandatory)
1. Read `CLAUDE.md`
2. Read `Current Status` (below)
3. Confirm current module, then begin

### Per-module order (do not skip any step)

```
STEP 1 — Spec doc
  Write plain-language description: input / output / approach / edge cases
  → STOP and wait for human confirmation before continuing

STEP 2 — Benchmark first
  Write the automated test script before any feature code
  The test must be runnable and report PASS or FAIL for each criterion
  → STOP and wait for human confirmation before continuing

STEP 3 — GitHub research
  Search for existing implementations of this exact feature
  Read the relevant source code and summarize the approach
  Prefer calling an existing library over writing new logic

STEP 4 — Feature code
  Use only locked dependencies (see dependencies.md)
  Prefer configuration and invocation over reimplementation

STEP 5 — Run benchmarks
  All tests must PASS before the module is considered complete
  Do not move on with any failing test

STEP 6 — Self-review
  Switch to "code reviewer" role
  Find and fix problems in the code just written
  Commit only after review is complete

STEP 7 — Git commit
  Commit with a descriptive message
  Every passing module gets its own commit — this is the rollback point

STEP 8 — Cross-review (DeepSeek and Claude)
  Paste a compact excerpt of the module code to BOTH DeepSeek and Claude (Opus 5.5)
  Verify each claim against the code before acting on it
  Fix what is real, then make a second commit if needed

STEP 9 — Update Current Status
  Write: what was completed / what is next / any unresolved issues

STEP 10 — Plain-language decision log
  For every significant technical decision made during this session,
  write one plain sentence explaining why that choice was made
```

### Stuck rule
Same error after 5 attempts → stop immediately → write details down → wait for human input.
Do not retry. Do not try a different approach without human confirmation.

### Avalonia rule
Namespaces `Avalonia` and `Avalonia.*` and `CompiledAvaloniaXaml` and `CompiledAvaloniaXaml.*`
must be classified as excluded. Pass this exclusion to the ConfuserEx2 config generator (1B) and to the Obfuscar config generator (2A).
For Obfuscar, 2A uses one rule: `SkipNamespace rx="^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z"` (`\z`, not `$`: `$` also matches before a trailing newline). The wildcard `Avalonia*` would also skip `AvaloniaApp`, so it is not used (verified in the 2A benchmark, group P).
For excluded namespaces, remove all 12 protections (see `src/dotnet/module_1b/spec.md` §3).
The base rule removes `resources` and `ref proxy` (see `module_1b/spec.md` §6 for why).

**Native libraries (Module 3A, decided 2026-11-20).** The native DLLs that Avalonia and SkiaSharp ship with — `libSkiaSharp.dll`, `libHarfBuzzSharp.dll`, and any other native DLL from those packages — are excluded from native PE string protection. Their output bytes must equal their input bytes (checked by SHA256). Match by exact file name. The full list is finalized before Module 3A STEP 2. Reason: they are third-party libraries called by export name and P/Invoke, so changing their strings or entry point can break loading. (See `src/native/module_3a/spec.md` §6.)

### Git rule
After every module reaches all-PASS: `git add -A && git commit -m "<module>: all benchmarks pass"`
This is the safety net. If a later module breaks something, this is the rollback point.

## Token efficiency rules (follow these to avoid wasting compute)

1. **Benchmark first** — never write feature code without a runnable test already in place
2. **Spec before code** — always write the spec doc and wait for confirmation first
3. **GitHub before writing** — search for existing code before implementing anything new
4. **Locked stack** — never re-evaluate library choices mid-session; they are already decided
5. **Stuck rule** — 5 failures = stop; do not loop; loops waste tokens without progress
6. **One module at a time** — complete and commit one module fully before starting the next
7. **Plain-language summaries** — after each session, write a one-paragraph summary in Current Status so the next session can start without re-reading everything
8. **Cross-review after PASS** — send a compact excerpt (≈5 KB) to DeepSeek and Claude; never paste whole files with deep thinking on (it overflows the other model's context)
9. **Rollback via git** — if a module is fundamentally wrong, revert to the last commit rather than patching on top
10. **No unsolicited library additions** — ask before adding any dependency not in dependencies.md
11. **Check the model label** — when using claude.ai, confirm the model label is Opus 5.5 before trusting a reply; it has been routed to another model

## Session Start Command

Copy this, fill in the module name, and send it to Claude Code:

```
Read CLAUDE.md and Current Status first.

Today's task: [MODULE NAME — e.g. "Module 1C — follow-up"]

Follow every step in the workflow section of CLAUDE.md in order.
Avalonia rule, stuck rule, and git rule apply throughout.
Explain key decisions in plain language as you go.
```

## Current Status

**Module 1A — COMPLETE ✅** — namespace classifier (`module_1a.exe`), read-only, dnlib.

**Module 1B — COMPLETE ✅** — ConfuserEx2 `.crproj` generator (`module_1b.exe`). Changes: initial version; review fixes; CompiledAvaloniaXaml exclusion; `ref proxy` removed from base rule. Benchmark all PASS.

**Module 1C — COMPLETE ✅** — CLI wrapper (`module_1c.exe protect`). Changes: initial version; review fixes (app config and dependency subdirectories copied; checks normalised). Benchmark all PASS.

**Module 2A — COMPLETE ✅** — Obfuscar 3.0 config generator (`module_2a.exe`, .NET 8 only; manifest input and directory input). Changes: initial version; DeepSeek review fixes; directory input (benchmark 50/50); review fixes (benchmark 63/63; spec 14.12).
- Writes `obf.xml`: `InPath`/`OutPath`/`Module` are absolute; `OutPath` = `<config dir>\protected`; one `SkipNamespace rx` (Avalonia rule); `KeepPublicApi`/`HidePrivateApi` = true.
- Benchmarks (`tests/benchmarks/test_module_2a.ps1`): **P 15/15** (Obfuscar 3.0.0-beta.22 accepts the regex rule and skips the right namespaces; control shows the anchors matter), **A 35/35** (module contract: exit codes, XML content, edge cases, incl. the Haiku 5.5 cross-review fixes), **B 8/8** (end to end on a .NET 8 sample; protected output matches the plain output).
- Not done: the pipeline does not run Obfuscar; 2A is not connected to 1C. STEP 8: DeepSeek review done (fixes applied); Opus review skipped because Opus was repeatedly blocked by its safety filter, so the cross-review is one-sided.
- Directory input (2026-12-20; spec `src/dotnet/module_2a/spec.md` section 14): `module_2a.exe <dir> <obf.xml> [--exclude <glob>]...` runs module_1a on each top-level DLL and merges the .NET 8 managed DLLs into one `obf.xml`, one `SkipNamespace rx` per `<Module>` (rule unchanged). Benchmark `tests/benchmarks/test_module_2a_dir.ps1`: **63/63 PASS** (G0 11/11, D 29/29, X 13/13, E 9/9, R 1/1). Manifest mode unchanged. Known limit: Obfuscar does not hide `const` string values (spec 14.10). Review fixes (2026-12-20): `--exclude` now runs before module_1a; a non-zero module_1a exit skips that DLL with a reason and a stderr WARNING, writes obf.xml and exits 75 (spec 14.12). STEP 8 for directory mode: DeepSeek review done (2026-12-20; one real issue, the exit code, now fixed; the other claims were checked against the code and refuted or judged low risk); Claude (Opus) review not done.

**Module 2B — single-file mode COMPLETE ✅; directory mode: COMPLETE (user decision 2026-12-22). All benchmark groups PASS, including the UI run on the bs.exe output with the shipped rule (`test_module_2b_dir.ps1 -RunUi`, exit 0). Limits: only the ListDemo test program was tested; a self-contained publish, or one DLL inside such a folder, is refused with exit 65 (a corrupt `*.runtimeconfig.json` in the folder also gives 65; group S 9/9 PASS, 2026-12-24)** — unified CLI `bs.exe` (`analyze`, `protect`). Source `src/dotnet/module_2b/Program.cs`; spec `src/dotnet/module_2b/spec.md`; deployment `deploy.ps1` (builds into `dist\`). `--vm` (4A, default off) and `vm-candidates` were added 2026-12-23 (spec §18; benchmark `test_module_2b_vm.ps1` V 13/13, CV 5/5, XV 3/3 PASS, 2026-12-24).
- Routes by `targetFramework` from 1A: .NET Framework 4.x → 1C (called unchanged); .NET 8 → 1A → 2A → Obfuscar → checks n1–n6 (2B orchestrates).
- Benchmark `tests/benchmarks/test_module_2b.ps1`: R 19/19, E 13/13, F 10/10, T 12/12, TD 7/7, X 15/15, W 2/2 (2026-12-24, after the sentinel-value change; exit 0; X = tools that cannot start and the exit codes 0x80000000 and 0x80000001, W = WARN for another DLL, spec 17.2; before the sentinel-value change: X 12/12, W 1/1); before that: 2026-12-23, after the 1C-timeout change; T10 = 1C timeout, T11 = single-file review 1A start failure, TD7 = step-10 review 1A start failure; earlier: after the KillTree change and T9; T is the single-file timeout group, T7 = single-file review timeout, T8 = hung taskkill in KillTree, T9 = taskkill fails at once, Kill() fallback; TD the directory-mode timeout group). Self-contained benchmark `tests/benchmarks/test_module_2b_selfcontained.ps1`: S 9/9 PASS (2026-12-24; S5–S7 cover a single DLL in a self-contained folder and a corrupt runtimeconfig; before that S 5/5 on 2026-12-23). `--vm` benchmark `tests/benchmarks/test_module_2b_vm.ps1`: V 13/13, CV 5/5, XV 3/3 PASS (2026-12-24, after the sentinel-value change; V 13/13, CV 5/5, XV 3/3 also after the start-failure change; V 11/11, CV 5/5 on 2026-12-23, after the review-timeout change). Directory benchmark without `-RunUi` after the sentinel-value change (2026-12-24): DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 13 PASS; DV UI run NOT RUN (exit 4, expected). Directory benchmark without `-RunUi` after the review-timeout change (2026-12-23): DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 13 PASS; DV UI run NOT RUN (exit 4). The UI run was not repeated after the review-timeout change, because that change only touches the review-timeout branch. Directory benchmark with `-RunUi` (2026-12-23, exit 0): DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 15 PASS; UI plain 10/10 and protected 10/10. Without `-RunUi` the same run gives DV 13 with the UI run NOT RUN (exit 4, as expected). Directory benchmark `tests/benchmarks/test_module_2b_dir.ps1 -RunUi` (2026-12-22, exit 0): DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 15, all PASS. The DV UI run uses `ui_test.ps1` on the plain publish (10/10) and on the folder `bs.exe` protected with the shipped regex rule (10/10). Without `-RunUi` the UI run is NOT RUN (exit 4), because it moves the mouse. Earlier, `run_test.ps1` passed on 2026-12-21 (plain 9/9, protected 9/9), but it uses the wildcard config `SkipNamespace Avalonia*` / `CompiledAvaloniaXaml*`, not the regex rule, so that run did not cover the exact `bs.exe` config. F2 (full .NET Framework run) and F3 (ConfuserEx2 failure mapped to 75) use the ConfuserEx2 1.6.0 binaries in `tools\ConfuserEx-1.6.0\`, downloaded 2026-11-20 and hash-checked against dependencies.md.
- Process timeouts and tree kill (2026-12-23): single-file 1A, 2A and Obfuscar timeouts map to exit 75 and are tested by group T (12/12 PASS; T10 covers the 1C timeout and T11 the single-file review start failure (the 1C-timeout change); T7 covers the single-file review timeout (the review-timeout change); T8 covers a hung taskkill in KillTree (the KillTree change); T9 covers a taskkill that fails at once, the Kill() fallback); each external call of the directory route is tested by group TD (7/7 PASS; TD7 covers the step-10 review start failure (the 1C-timeout change). Not tested by the benchmark: the default 10-minute timeout (one-off run only, spec 17.2). 1C timeouts map to exit 75 (test T10). Linux packaging (out of scope). `analyze` without an output file is covered by R18 (2026-12-21). Tools that cannot start map to exit 75 (2026-12-24; X1–X12, XV1–XV3, T11, TD7, V12, V13); the 2A-internal 1A start failure stays 70 (D2).

**Module 3A — COMPLETE ✅** — native PE string protection (`module_3a.exe`, Windows x64, MinGW build). Source `src/native/module_3a/`; spec `src/native/module_3a/spec.md`. Work branch `module-3a-spec`, merged to `main` by fast-forward (2026-12-04).
- Benchmark `tests/benchmarks/test_module_3a.ps1`: **36/36 PASS** (A1–A11, B1–B10, G0.01–G0.15).
- Review: DeepSeek cross-review in two rounds; round 1 fixes applied; round 2 found no defects. No Claude (Opus) cross-review is recorded for 3A.
- Not verified: the target program's real code (import additions, stub stack alignment). Accepted limitation: catalog-signed system files are not detected.

**Module 4A — functionally complete; F03 and coverage NOT RUN (target program). Not complete under STEP 5. 2026-12-31: NOT RUN accepted as a known limit, `--vm` default off (spec 15.9)** — .NET 8 IL virtualization (`module_4a.exe`, C#, AsmResolver.DotNet 6.1.0). Spec `src/dotnet/module_4a/spec.md`. It rewrites the whitelisted methods (`vm.json`, schemaVersion "0.1") into calls to a custom interpreter (`BsVm.Runtime.dll`, net8.0). Runs from `bs.exe` only with `--vm` (default off; spec 2B §18, 2026-12-23). Usage: `USAGE.md` section 16.
- Work: functional code and benchmark (STEP 4–6); spec status updates.
- Benchmark `tests/benchmarks/test_module_4a.ps1 -RunUi`: **54 PASS, 0 FAIL, 1 NOT RUN** (F03 needs the target program, not received). The module is not complete while F03 is NOT RUN, because every test must PASS (STEP 5).
- D group (2026-12-21): D01–D04 PASS. ComplexDemo passes 23/23 UI checks before and after protecting `RelayCommand` and `CustomerModel` only. Re-run 2026-12-24 (`test_module_4a.ps1 -RunUi`, 1 min 13.9 s; exit code 3 is the expected NOT RUN): PASS 54, FAIL 0, NOT RUN 1 (F03), INFO 2 (E01 hot-loop ratio 144.72; G02 is a known limit). D01–D04 PASS; D03 (plain) and D04 (protected) each pass 23/23 UI checks. The 2026-12-21 results above predate the runtime `<Optimize>` fix and are superseded by this re-run.
- Hot-loop slowdown: about 170–220x (2026-12-20) and about 723x (2026-12-21). The 723x came from an unoptimized runtime build (`BsVm.Runtime.csproj` had no `<Optimize>`). Fixed 2026-12-21: about 160–180x in the hot loop; re-measured 2026-12-24 (E01): about 145x (ratio 144.72; 1.85 ms plain, 267.734 ms protected). The rest is interpreter design (about 8–9 ns per IL operation; 32-byte stack slots holding object references, copied on every push and pop). A real fix needs a design decision (not protecting hot-path methods, D6, or a different value representation). The performance threshold (D12) is still empty; the E group is INFO only.
- Not done: coverage measurement (needs the target program; `--report-only`). STEP 6 self-review done. STEP 8: DeepSeek done; Claude (Opus) skipped.

**ctor_param_check (read-only check, no module number) — COMPLETE ✅ (2026-12-25)** — `src/dotnet/ctor_param_check/` (`Program.cs`, `build.ps1`, `spec.md`). Built by `deploy.ps1` into `dist\ctor_param_check.exe` (smoke test in `deploy.ps1`: no arguments → 64; `module_2a.exe` → 0). Benchmark `tests/benchmarks/test_ctor_param_check.ps1`: **137 PASS, FAIL 0, NOT RUN 1 (E14)** on 2026-12-28 (after the base-class access probe, spec 15.17; E17 was added on 2026-12-27, and before it the count was 136 PASS on 2026-12-27 after the hint-text change, spec 15.5 and 15.14, X6 added; before that 135 PASS; after the CS0060 fix, spec 15.14; SETUP 4, A 28, I 5, V 8, G 3, C 10, N 8, X 6, B 37, R 5, E 17/18, F 2, T 3, D 1; exit code 1 only because of E14, which is accepted as green under D13). On 2026-12-25 the count was 126 PASS (three identical runs). It lists non-public types that System.Text.Json may break after Obfuscar's `HidePrivateApi` (high: a parameterized constructor or a public property; low: a public type with a non-public parameterized constructor). It only reads and reports. `bs.exe` does not call it, and it does not check whether the target program really uses System.Text.Json. Usage: `USAGE.md` section 17. Not yet run on the target program. The decisions D1, D4, D5, D7, D8 and D10 (`src/dotnet/ctor_param_check/spec.md`, section 15) were implemented on 2026-12-25, and `dist\ctor_param_check.exe` was redeployed the same day (deploy.ps1 exit 0). On 2026-12-27 the CS0060 fix (spec 15.4 item 2 and 15.14) was implemented: `ReadInherited` now judges visibility by the effective visibility of the type and its outer types (`IsObfPublic`). Open decisions are listed in spec section 15.13. The 15.5 hint text now reads "本段列出的" (2026-12-27). The STEP 8 review of the CS0060 fix was done on 2026-12-27 with DeepSeek (deep thinking off): one claim, refuted by compiling its example (CS0060); no code change (spec 15.14).

**platform_scan (read-only check, no module number) — COMPLETE ✅ (2026-12-27)** — `src/dotnet/platform_scan/` (`Program.cs`, `build.ps1`, `spec.md`). Built by `deploy.ps1` into `dist\platform_scan.exe` (smoke test in `deploy.ps1`: no arguments → 64; `module_2a.exe` → 0; deploy 2026-12-27 exit 0). Benchmark `tests/benchmarks/test_platform_scan.ps1`: **69 PASS, FAIL 0, INFO 3** on 2026-12-30 (exit 0; the earlier 66 did not include A-13, A-14 and A-15, which were added on 2026-12-27, group A 12 → 15; R-7 to R-11 added: arrays, ref/out, generics). It lists P/Invoke into Windows-only libraries (high), other P/Invoke (info), registry types (high) and backslash string literals (drive or UNC paths: medium; others: low) for manual review. It only reads metadata; `bs.exe` does not call it. Exit codes: `src/dotnet/platform_scan/spec.md` section 5. Usage: `USAGE.md` section 18. Not yet run on the target program. STEP 8 cross-review (DeepSeek, 2026-12-27): two claims checked, neither a real defect; no code change.

**base_member_check (read-only check, no module number) — tool COMPLETE; benchmark 40 PASS, 0 FAIL, 1 NOT RUN (B9e), 80 INFO on 2026-12-29 (after the B16–B20 and R9–R13 probes)** — `src/dotnet/base_member_check/` (`Program.cs`, `build.ps1`, `spec.md`). Built by `deploy.ps1` into `dist\base_member_check.exe` (smoke test in `deploy.ps1`: no arguments → 64; `module_2a.exe` → 0; deploy 2026-12-29 exit 0). It lists the call sites in an assembly that use members of non-public nested base classes, the pattern behind the `MissingMethodException` in protected builds (see the open risk below). Each row gives the caller and its visibility, the member, the declaring type and a tier 高/中/低/信息 (spec sections 5–7; D8 and D2 confirmed by the user; D11, keep the current rule, confirmed by the user 2026-12-29). Overloads are matched by parameter list (D10: confirmed by the user 2026-12-29; benchmark B13). It only reads metadata; `bs.exe` does not call it. Usage: `USAGE.md` section 19. The benchmark exit code 3 means only NOT RUN: B9e (an internal error with exit 70 when the input changes during the run) is not implemented, accepted like the ctor E14 under D13. Not yet run on the target program. The tool finds call sites; it does not change how the protected output behaves. STEP 8 review done with DeepSeek (2026-12-29: the D9/D10 and D11 excerpts, and the supplementary-probe excerpt for B16–B20 and R9–R13; no code change).

**Linux test package (`linux_package`) — COMPLETE on the test app ✅ (2026-12-22)** — `src/dotnet/linux_package/` (`build_linux_package.ps1`, `INSTALL_LINUX.template.txt`, `spec.md`). It runs `dotnet publish -r linux-x64 --self-contained false` on the project in a work copy (decision L1: framework-dependent), protects the managed DLLs with bs.exe directory mode (2B), copies the other files byte for byte (Linux natives such as `libSkiaSharp.so` included; no `*.pdb`), writes `INSTALL_LINUX.txt`, and runs checks P1–P9. Benchmark `tests/benchmarks/test_linux_package.ps1`: 17/17 PASS with `-RunUi` (2026-12-22; P6 is the WSL2 UI test, plain 10/10 and package 10/10; needs an unlocked desktop). Decisions: L2 X11 libraries go in the install note, not the package; L3 the target's Linux machine installs libicu; L4 name and location `linux_package`, no module number. STEP 8: DeepSeek reviewed an excerpt of the build script ("no real defects"; the excerpt did not cover exit codes 72/73, the cleanup logic, V1 or V3–V7); the Claude (Opus) review was dropped on 2026-12-21. Limits: tested on the test app under WSLg only; native Linux not tested; the script publishes the project itself, so a Windows publish folder cannot be used (its natives are .dll files); the install note asks for `chmod +x` (P8), since copying from Windows drops the executable bit; MSBuild settings outside the project folder could change the output (checked for the test app only). Side effect: a .NET 8.0.34 runtime is installed system-wide in WSL (`/usr/share/dotnet`); removing it needs the user's approval.

**Module 1A rule fix — DONE**: 1A also marks `CompiledAvaloniaXaml` and `CompiledAvaloniaXaml.*` as `skip` (same as the Avalonia rule). Benchmark 6/6; 1B regression passes.

**Module 1A nested-type fix — DONE 2026-12-23**: nested types take the namespace of their outermost type, so the Avalonia rule covers them. Benchmark `tests/benchmarks/test_module_1a.ps1` N1–N2 PASS (1A spec section 11). 1B and 2A code unchanged.

**Module 1A D4 (damaged file) — DONE 2026-12-21 (the read-race fix and the header-size rule were added the same day):** a damaged managed DLL exits 65 (`isManaged: null`); a native PE exits 0 (`isManaged: false`); an unreadable file exits 66 (also when the file cannot be opened after a failed load). A PE with fewer than 15 data directories, or an optional header that cannot hold all `NumberOfRvaAndSizes` entries, exits 65 (user decision 2026-12-21). Benchmark `tests/benchmarks/test_module_1a.ps1`: all PASS (D4-1 to D4-14, 2026-12-21). The read-race branch (file unreadable between the open check and the read) is not covered by a benchmark; it is checked by reading the code only.

**Real-app verification — PASSED** (2026-11-01):
- Test app: Avalonia 11.0.10, FluentTheme, .NET Framework 4.7, built with VS 2022 MSBuild (XAML precompiled).
- Pipeline exit 0; checks a–f PASS; protected exe starts and shows its window.
- Not yet verified: the target program's real DLL (waiting for the target program); UI interaction (scrolling, clicks, data binding).

**.NET 8 + Avalonia list test — PASSED on Windows (2026-11-12; `tests/dotnet8_avalonia/`):**
- Test app: Avalonia 11.0.10, .NET 8, ListBox with 10,000 items, data binding, button click, wheel scroll.
- Obfuscar 3.0.0-beta.22 with `SkipNamespace Avalonia*` and `SkipNamespace CompiledAvaloniaXaml*`: all 8 checks pass on both the plain and the protected build (`run_test.ps1`, exit 0).
- Windows: plain and protected builds both pass 9/9 in the final run (`run_test.ps1`).
- Linux (WSL2 Ubuntu through WSLg): PASSED 2026-12-21 with `run_linux_test.ps1` (plain 9/9, protected 9/9). WSLg sometimes drops a wheel notch (3 or 4 of 5 logged); `ui_test.ps1` re-sends the missing notches (up to 2 rounds) and records the rounds used. Root cause not found. Diagnostic 2026-12-21 (scratch copy; 15 rounds with per-round summaries, not in the repo): in both series checked (WSLg and xdotool), the first round lost 1 or 2 notches and later rounds were 5/5. With xdotool injection, X itself received only 4 of 5 presses, so that loss is before the app. With WSLg injection, X received 4 and the app logged 3; whether the app drops a notch after X is not verified. Next diagnostic, not done: logging inside Avalonia's XI2 code in a patched build. Caveat: on native Linux this was not tested.
- Simulated mouse input. This test app is not the target program.

**Known open risks**
- ConfuserEx2 1.6.0 (2022) — maintenance status unknown; its rule syntax was verified against this version only.
- Protection strength reduced for Avalonia-related code (`ref proxy` and `resources` removed; `CompiledAvaloniaXaml` excluded).
- TOCTOU window between CLI verification and execution (accepted).
- Timeout and process-tree kill: tested for single-file 1A, 2A and Obfuscar (group T) and for each external call in directory mode (group TD, 2026-12-23). A hung taskkill in KillTree is tested (T8: the wait is bounded by DrainTimeoutMs; taskkill is not killed). Not tested by the benchmark: the default 10-minute timeout (one-off run only). 1C timeouts map to exit 75 (test T10). The `Kill()` fallback when taskkill fails at once is tested (T9); after it, the proxy's ping grandchild keeps running (known limit; T9 records it as INFO). A review timeout (exit 75) removes `out\protected` and keeps `out\work` (2026-12-23; spec 17.2). Known limits kept by decision (2026-12-23; spec 17.2; they appear only after a timeout, when the process tree is not fully stopped or an output file is locked): after a taskkill timeout, grandchildren may outlive bs and `out\protected` may be removed while they still run; a failed `RemoveProtected` only prints a WARN (exit 75 either way); a hung taskkill keeps bs's inherited output handle open, so a caller that reads to EOF waits for it. Every tool that cannot start maps to exit 75 (2026-12-24; X1–X12, XV1–XV3, T11, TD7, V12, V13; the 2A-internal 1A start failure stays 70, D2). A review 1A that really exits with -1 is a review FAIL (exit 3; X6, X11, V13). Fixed (2026-12-24): the sentinels are `long` values outside the int range, so a child exit code of 0x80000000 or 0x80000001 is an ordinary exit code (review 1A: exit 3; analyze 1A and 1C: exit 70; tests X13–X15, W2).
- Linux deployment: the target program has not been received, so its Linux package and native libraries are unverified. `linux_package` is tested on the test app under WSLg only (see Linux Deployment Plan).
- ConfuserEx2 1.6.0 cannot process .NET 8 assemblies (tested 2026-11-02). The current toolchain (ConfuserEx2 + 1A–1C) is limited to .NET Framework 4.x.
- .NET 8 with Obfuscar 3.0 beta: the Windows test app (ListBox with 10,000 items, data binding, button click, wheel scroll) passes on Windows (2026-11-12). Linux: passed on WSLg 2026-12-21 (see Current Status; wheel notches re-sent when dropped). ComplexDemo (2026-11-13: three tabs, DataGrid with 500 rows, MVVM bindings, modal dialog) passed 23/23 on Windows and WSLg, plain and protected (the first Windows plain run gave 22/23; one rerun passed). Scope: both apps use Avalonia 11.0.10, whose DLLs are net6.0 builds, so their Avalonia DLLs were copied unchanged: ListDemo's protection report lists them as not .NET 8 (WARN), and ComplexDemo's copies are byte-identical to the plain build. The Avalonia DLLs were therefore not protected, and the SkipNamespace rules were not exercised on Avalonia assemblies. Not tested: frame-rate smoothness, Avalonia virtualization internals, large applications, the target program's real code.
- Avalonia with the locked Obfuscar 3.0.0-beta.22 (tests 2026-12-28 and 2026-12-29; minimal projects unless noted). Avalonia 11.0.10 (net6.0 DLLs): protected with no exclusions, because bs.exe skips its DLLs as not .NET 8; protected self-test 5/5. Avalonia 11.1.5, 11.2.8 and 12.2.2 (net8.0 projects): without exclusions the run aborts with `Inconsistent virtual method obfuscation state` (bs.exe exit 75). Avalonia 11.3.x: the same error (a minimal 11.3.24 project and an 11.3.999 pre-release program; known limit, accepted 2026-12-28). The reported methods are nested types of the strong-named `Avalonia.Base`; cause not found. With 3.0.3 and 3.0.6 the minimal 11.3.24 project did not show that error, but the run stopped at save with `Obfuscating a signed assembly would result in an invalid assembly` unless a key is given (earlier test). 2026-12-31, a test copy of an 11.3.24 XAML app: without exclusions beta.22 stops at the virtual-method check in Avalonia.Base, and 3.0.3 stops at the same kind of check in Avalonia.FreeDesktop (cause not checked). With `--exclude "Avalonia*.dll"` plus `HarfBuzzSharp.dll`, `System.IO.Pipelines.dll` and `Tmds.DBus.Protocol.dll`, both engines protect the app DLL (exit 0) and the self-test output is the same. The signed-assembly error also appeared with beta.22 when those strong-named dependencies were not excluded. Decided 2026-12-31 (user): deliver with only the application DLL protected; the Avalonia framework DLLs ship unchanged. We do not have Avalonia's private key, and a replacement key would change the assembly identity. Workaround for 11.1.5, 11.2.8 and 12.2.2: `bs protect --exclude "Avalonia*.dll"`; 11.2.8 also excludes `System.IO.Pipelines.dll` and `Tmds.DBus.Protocol.dll`; 12.2.2 also excludes those two plus `HarfBuzzSharp.dll` and `MicroCom.Runtime.dll`. Each run exited 0, the protected self-test passed 5/5, and only the app's DLL differs from the plain publish (SHA256 check). Excluded DLLs ship unchanged, so the Avalonia framework is delivered unprotected. The exclusion list must come from the target program's own dependencies.
- bs protect --obfuscar 现在可以一键完成单个 .NET 8 文件保护。`module_1c` still only drives ConfuserEx2.
- Module 2A directory mode: a DLL whose module_1a run fails is skipped; obf.xml is written without it and the run exits 75 (WARNING on stderr). 2B now handles this: when 2A exits 75 in directory mode, 2B fails the whole run with exit 70 and writes no output (decision D2; code at `src/dotnet/module_2b/Program.cs:747-752`). Checked in code on 2026-12-22.
- Avalonia rule coverage (known limit, recorded 2026-12-20): the Avalonia framework packages contain 697 non-skipped types outside the SkipNamespace rule (spec 14.5, 14.10). The user decided to keep the rule unchanged (no widening, no allow-list). Avalonia DLL 按 bs.exe 的处理原样复制（非 .NET 8），不进入 Obfuscar，所以该计数不再适用。
- Module 3A: the "signed" refusal checks only embedded Authenticode signatures; catalog-signed system files are not detected. Accepted limitation (decided 2026-11-20).
- Module 3A: LIEF 1.0.0 (MinGW build, `LIEF_ASM=OFF`) passes the PE-parse gate and the PE-writer gate (new section, entry point, same output when run). The earlier defect (the writer did not update the COFF symbol table pointer) is fixed: the writer updates it, and the final check compares the symbol tables. Disassembly uses Capstone 5.0.9; the RIP-relative LEA gate passes. See `src/native/module_3a/spec.md` section 2.3.
- Module 4A: obfuscation, not encryption. The interpreter and the keys ship with the output, so the output can be analyzed; the spec (§0) cites OldRod as a public tool that can reverse KoiVM-style VMs.
- Module 4A: only whitelisted methods are protected; unselected methods keep plaintext IL. The first version refuses `ref`, `async`, iterator and generic method bodies (spec §1, §7). String XOR only defeats static search.
- Module 4A: hot-loop slowdown about 145x on 2026-12-24 (E01 ratio 144.72); about 160–180x after the 2026-12-21 runtime fix (was about 723x). The rest is interpreter design; a further fix needs a design decision (D6 or value representation). No performance threshold (D12 empty).
- Module 4A: not verified on the target program; coverage on the target program not measured (F03 NOT RUN, accepted 2026-12-31). ComplexDemo plain build, candidate list: 42 of 69 eligible (estimate only, spec 15.9).
- Obfuscar + System.Text.Json (2026-12-24): under HidePrivateApi, a non-public type is affected in two ways. (1) Its constructor parameter names are cleared, so System.Text.Json throws NotSupportedException on a non-public type with a parameterized constructor. (2) The public properties of a non-public type lose their public accessors, so System.Text.Json writes `{}` with no exception (silent data loss), whatever the constructors (benchmark B and a probe, 2026-12-24). Public types are not affected. HidePrivateApi=false avoids (2) in the probe, but it weakens protection and is not decided. Workarounds tested in the application code: a source-generated JsonSerializerContext (tested in one round only), or `[Obfuscation(Exclude = true)]` on the type (tested again 2026-12-24). No rule change is decided; whether the target program is affected is unknown until its files arrive. `ctor_param_check` (see Current Status) lists the non-public types that may be affected; it cannot tell whether the target program uses them.
- Obfuscar + nested non-public base members (2026-12-28; spec `src/dotnet/ctor_param_check/spec.md` 15.15–15.17; USAGE section 17, limit 2): in a protected build, a call from a public class's method to a member of a non-public nested base class throws `MissingMethodException` (observed in the probe at object creation). Seen for the set accessor (called directly on the base, or through a derived class), for the get accessor through a derived class (internal, protected and protected internal bases), and for normal methods through a derived class (internal bases only). Not tested: direct get or method calls on a base object. Cause not found; for the set accessor, the IL check showed the call site still uses the old name. Among these cases, turning `HidePrivateApi` off removes only the internal-base method crash (probe, 2026-12-28). Not decided: whether to report this to Obfuscar. Upstream issue obfuscar/obfuscar#626 describes a similar nested-base symptom; its comments say it is fixed in 3.0.3 (not tested here; the locked version is 3.0.0-beta.22). `ctor_param_check` does not detect it (it reads metadata only). `base_member_check` (2026-12-29) lists the call sites that reach such members; it does not fix them. A second probe set (2026-12-28) also threw for callers outside the outer class: other public classes' methods, internal types and lambdas, via a derived class's get and set. The ctor probe's set from a lambda in Main did not throw; this has not been reproduced (cause unknown). A public nested base's get through a derived class also threw once (same date). 2026-12-31: Obfuscar 3.0.3 (not installed; a .NET 10 runtime from a private work folder) removes the MissingMethodException in the minimal test case (beta.22 still throws). In a XAML test app (the R3 shape is present but masked) and ComplexDemo (no R3 shape), neither engine throws, so these do not separate the engines. The XAML-version trigger is not found. Decided 2026-12-31 (user): keep the locked engine beta.22; 3.0.3 is not adopted.
- Module 4A: Claude (Opus) cross-review not done (STEP 8).
- platform_scan: reads metadata only (2026-12-27). It cannot tell whether a flagged call, registry use or path is reached at run time. It misses reflection, paths built at run time and Windows-only .NET APIs (for example WMI). Its P1 library list is fixed (spec section 4); a Windows library not on the list is reported only as P0 (info). It does not read the content of native libraries. Results are for manual review, not proof of a Linux failure.
- base_member_check: reads metadata only (2026-12-29). It lists the call sites that reach a non-public nested base member; it does not say whether they run, and it cannot see reflection or member names built at run time. Overloads match by parameter list; when no such member exists, a match by name only is used (for example a generic instance; spec section 6, step 3). Calls into base classes from other assemblies are listed as information only. The tiers come from the probe results of Obfuscar 3.0.0-beta.22, not from a model of its renaming. Reports name types of the target program: keep them outside the repository (spec section 9). D11 (2026-12-29): calls from derived classes (inherited members without `base.`), nested derived classes and base-class self-calls did not throw in protected builds in the probe, so the tool does not list them. Covered by the 2026-12-29 probes (spec 11.6): overrides, generic bases, interfaces, and callers nested inside the base that are not derived. Still untested: generic methods, explicit interface implementations, interface default methods, and overrides of protected internal bases (spec sections 5, 10, 11.5, 11.6).

**Next task:**
**Waiting for the target program** (cannot start until it arrives):
W1. Module 4A: functionally complete. Benchmark 56 PASS, 0 FAIL, 1 NOT RUN (F03, 2026-12-30). When the target program arrives: run F03 and the coverage report (`--report-only`) and re-run the benchmark. The NOT RUN was accepted as a known limit on 2026-12-31 (spec 15.9). D12 performance threshold stays empty until the target program's requirements are given. External wording must not say "4A complete" while F03 is NOT RUN; say "functionally complete; F03 and coverage not run".
W2. Module 4A in `bs.exe`: decided 2026-12-23 — 4A runs only with `bs.exe protect --vm` (default off; spec 2B §18). Benchmark `test_module_2b_vm.ps1` V 13/13, CV 5/5, XV 3/3 PASS (2026-12-24, after the start-failure change). W1 (F03 and coverage) is still open.
W3. Module 3A: check on the target program (import additions, stub stack alignment).
W4. Target program: receive the full Avalonia run directory (not yet received). Module 1A has read only its metadata (`targetFramework` .NET 8). When it arrives: run Module 1A; decide whether it goes through `bs protect --obfuscar` (1A → 2A → Obfuscar → checks n1–n6) or the same SkipNamespace rules by hand; test on Windows and Linux. `linux_package` runs `dotnet publish -r linux-x64` on the project itself, so the target's project (csproj and sources) is needed, not only this run directory (see W5). Also run `platform_scan` on it (read-only; see Current Status).
W5. Linux delivery: runtime decided (L1, framework-dependent .NET 8, 2026-12-22); `linux_package` is complete on the test app (17/17 on WSLg). Still open: the target's Linux package (see W4); the platform-specific code check (not started); a run on native Linux (not tested; WSLg only, see Current Status).
W6. Report phase-1 completion only after the user confirms the scope. The test app passing is not the same as the target program passing.

**Non-waiting open items:**
0. `bs.exe protect` accepts a directory (Module 2B; v1 implemented 2026-12-21; spec `src/dotnet/module_2b/spec.md` section 16). Directory benchmark `tests/benchmarks/test_module_2b_dir.ps1 -RunUi` (2026-12-22, exit 0): DR 11/11, DA 18/18, DX 4/4, DK 3/3, DB 4/4, DS 3/3, DF 2/2, DV 15/15 PASS (UI run of the bs.exe output: plain 10/10, protected 10/10). `ui_test.ps1` changed 2026-12-22: in both modes it brings the window to the front and checks the click and wheel points; it sends no input if ListDemo is not in front or a point is over another window. After that change, `run_test.ps1` (Windows) and `run_linux_test.ps1` (WSL2 + WSLg) were re-run on 2026-12-22: both exit 0; plain 10/10 and protected 10/10 on both. The Linux plain run needed one wheel re-send round (5/5 after it); the protected run needed none. `run_test.ps1` uses the wildcard rule `Avalonia*`; the shipped regex rule is covered by the UI run of `test_module_2b_dir.ps1 -RunUi` above. Single-file benchmark `test_module_2b.ps1` (exit 0): R 19/19, E 13/13, F 10/10. Committed locally 2026-12-22 (branch module-2b-decisions-2026-12-21, merged into main). Decided and implemented 2026-12-21: D4 (spec 16.9) — 1A exits 65 for a corrupt DLL (spec 1A section 10); `out\work` is deleted after success unless `--keep-work`; `*.pdb` is not copied to output (spec 16.13). Without directory input, a target run directory is protected only in its main DLL (see 2B section 16.1). 2A directory mode is done (see Module 2A above).
0a. Module 2A directory mode: DeepSeek review done (2026-12-20; exit-code issue fixed). Manifest mode: DeepSeek review done, four findings handled. Claude (Opus) review dropped (see Decided below).
0b. Module 2B (`bs.exe`): single-file mode complete 2026-11-20 (benchmarks re-run 2026-12-21: R 19/19, E 13/13, F 10/10); directory mode: see Current Status; `deploy.ps1` assembles `dist\` (also builds `ctor_param_check.exe` since 2026-12-24; deploy 2026-12-27 after the hint-text change: exit 0, `dist\ctor_param_check.exe` SHA256 prefix 5833BE2F…, `dist\bs.exe` SHA256 prefix 6D2CC4FD…, manifest 82 files; deploy 2026-12-27 after the CS0060 fix: exit 0, `dist\ctor_param_check.exe` SHA256 prefix 5191EB58…, manifest 82 files; deploy 2026-12-25: exit 0, `dist\bs.exe` SHA256 prefix D3DFE805…, `dist\ctor_param_check.exe` SHA256 prefix 8E8B8EF7…; `dist\deploy-manifest.txt` (81 files) is the reference for the current hashes; rebuilt 2026-12-24 after the sentinel-value change; `dist\bs.exe` SHA256 C877BE49… at that build. The SHA changes with every build because csc output is not byte-reproducible (2026-12-24: two builds of the same source gave different bytes); the deploy after the ctor_param_check change gave 15D90772…, and `dist\deploy-manifest.txt` lists the current hashes; re-run 2026-12-24: single R 19, E 13, F 10, T 12, TD 7, X 15, W 2 PASS (after the test fix; the first run had X13 and W2 failing); VM V 13/13, CV 5/5, XV 3/3 PASS; self-contained S 9/9 PASS; directory DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 13 PASS (DV UI NOT RUN, exit 4 expected); earlier: build 2026-12-24 (start-failure change), SHA256 4F940300…; rebuilt 2026-12-23 after the 1C-timeout change; SHA256 8CF72D74…; re-run 2026-12-23: single R 19, E 13, F 10, T 12, TD 7 PASS; VM V 12/12, CV 5/5 PASS; self-contained S 5/5 PASS; directory DR 11, DA 18, DX 4, DK 3, DB 4, DS 3, DF 2, DV 13 PASS (UI run not repeated, exit 4 as expected); earlier, before the 1C-timeout change (SHA 343A6868…): single T 10, TD 6; directory DV UI run PASS with `-RunUi` (15/15; UI plain 10/10, protected 10/10)).

**Linux test of the test app: PASSED on WSLg (2026-12-21).** `tests/dotnet8_avalonia/run_linux_test.ps1`: plain 9/9, protected 9/9. The wheel-notch loss is worked around by re-sending missing notches (logged); its root cause is not found. Native Linux is not tested. The `linux_package` UI test passed on WSLg on 2026-12-22 (17/17; see Current Status).
**Decided 2026-12-21:** Claude (Opus) cross-review (STEP 8) is dropped for now, because Opus is blocked by its safety filter. DeepSeek reviews are done for 2A (both modes) and 4A. Reopen only if the user asks.
3A is complete (v0.3 check on the target program: see W3). 3B (ELF) is not started.
