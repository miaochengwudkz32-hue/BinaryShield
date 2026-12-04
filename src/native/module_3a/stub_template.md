# Module 3A 解码桩模板（设计草案，待人工复核）

> 状态：**草案，未进入 STEP 4。** 没有注入任何文件，没有运行。
> 验证范围：GNU 汇编器（binutils 2.47，MinGW-W64 r3）汇编；objdump 反汇编核对；注释版与无注释版机器码逐字节相同（208 字节）。
> 未验证：运行时行为（需要 STEP 5 的基准与 IAT 导入门槛，见第 10 节）。

## 1. 作用

解码桩放在新增节 `.bs3a` 中，入口点指向它。它在程序的任何代码（包括 CRT 初始化）运行之前，把加密的字符串原地还原。解码完成后恢复 `.rdata` 相关页的原保护，然后跳转到原入口点。

任何失败（`VirtualProtect` 返回 0）都执行 `ud2`，程序停止，不会带着加密的字符串继续运行（fail closed）。

## 2. 布局

新节 `.bs3a`，节标志 `0x60000020`（CODE | EXECUTE | READ，无写权限，不创建 W+X 节）。

| 偏移 | 内容 |
|---|---|
| 0x00–0xAA | 代码：序言、第一次 `VirtualProtect`、解码循环、第二次 `VirtualProtect`、尾声 |
| 0xAB–0xAF | `E9 rel32`：跳转到原入口点（5 字节） |
| 0xB0–0xB1 | `ud2`：失败出口 |
| 0xB2–0xBF | 对齐填充（NOP） |
| 0xC0 起 | 表：16 字节表头，然后每条 16 字节 |

**表头（0xC0，16 字节）**

| 偏移 | 字段 | 类型 | 说明 |
|---|---|---|---|
| +0 | count | u32 | 条目数 N。N = 0 时不插入桩。 |
| +4 | span_rva | u32 | 需要改页保护的范围起点（RVA，页对齐） |
| +8 | span_size | u32 | 范围长度（页的整数倍） |
| +12 | reserved | u32 | 0 |

**条目 i（16 字节）**

| 偏移 | 字段 | 类型 | 说明 |
|---|---|---|---|
| +16 + 16·i | rva | u32 | 第 i 个字符串第一个字节的 RVA |
| +20 + 16·i | len | u32 | 字节长度（ASCII 为字符数，UTF-16LE 为字节数） |
| +24 + 16·i | key | 8 字节 | 本字符串的密钥，每串独立，由 BCryptGenRandom 生成 |

## 3. 运行时依赖

- **`kernel32!VirtualProtect` 必须在 IAT 中。** 桩通过 `call [rip + IAT]` 调用两次。输入若已导入它则复用；否则需要 LIEF 添加该导入。**这一步尚未门槛验证**（LIEF 1.0.0 的导入添加 API 与写回后的可执行性，见第 10 节）。
- **不使用绝对地址。** 基址由 `rdi = &tbl − TBL_RVA` 得到，重定位（ASLR）安全。

## 4. 寄存器、栈与对齐

- 入口时 RSP ≡ 8 (mod 16)。8 次 push（64 字节）后仍 ≡ 8；`sub rsp, 0x28` 后 ≡ 0，调用前对齐正确。这依赖 Windows x64 的调用约定，需在真实程序上验证。
- 帧 0x28 字节：0x00–0x1F 为 shadow space（Windows x64 要求的 32 字节），0x20 为旧保护值，0x24 为占位。
- 保存与恢复的寄存器：rbx、rbp、rdi、rsi、r12–r15。rbp 不被使用，只为保持对齐。
- **本模板只适用于 EXE 入口。** EXE 入口没有有效参数。DLL 的 `DllMain` 带参数（rcx、rdx、r8），模板会破坏它们，DLL 需要另一个版本（额外保存并恢复 rcx、rdx、r8、r9）。决定 I 已排除含 TLS 回调的 DLL，不含 TLS 的 DLL 仍需要该版本。

## 5. 解码流程（伪代码）

```
rbx = &tbl                                  // absolute address of the table
rdi = &tbl - TBL_RVA                        // = ImageBase
if VirtualProtect(rdi + span_rva, span_size, PAGE_READWRITE, &old) == 0: ud2
for i in 0 .. count-1:
    p = rdi + e[i].rva
    for j in 0 .. e[i].len-1:
        p[j] ^= e[i].key[j & 7]
if VirtualProtect(rdi + span_rva, span_size, old, &dummy) == 0: ud2
restore rbx, rbp, rdi, rsi, r12-r15 and RSP
jmp original_entry
```

## 6. 汇编源码（注释版）

以下源码与第 7 节的机器码对应。注释版与无注释版汇编结果逐字节相同。

```asm
# Module 3A decode stub - DESIGN TEMPLATE, commented copy.
# Comments do not change the encoding; check: assembled bytes equal stub_template.s.
#
# Entry state (Windows x64 EXE entry point, called by the loader):
#   RSP = 16n + 8 (return address on top), no meaningful arguments.
# Stub duties:
#   1. save the registers it uses (callee-saved ones must survive, and the
#      original entry point must see the same stack as before)
#   2. VirtualProtect the span that holds the encoded strings to PAGE_READWRITE
#   3. XOR-decode every table entry in place (key = 8 bytes, repeated)
#   4. VirtualProtect the span back to its original protection
#   5. restore the registers and jump to the original entry point
# Any failure: ud2 (fail closed; the program stops, it never runs with encoded strings).
#
# Placeholders filled by the generator after layout is final:
#   TBL_RVA       "sub rdi, 0x6000"          -> RVA of tbl (imm32)
#   IAT disp      "call [rip + 0x100]" (x2)  -> IAT slot RVA of kernel32!VirtualProtect minus next-ip RVA
#   ORIG rel32    "e9 00 00 00 00"           -> original entry VA minus next-ip VA
.intel_syntax noprefix
.text
.globl stub_entry
stub_entry:
    # --- save callee-saved registers used below (8 pushes: keeps RSP 16-byte aligned for the calls) ---
    push rbx
    push rbp
    push rdi
    push rsi
    push r12
    push r13
    push r14
    push r15
    # --- frame: 0x28 bytes = 0x20 shadow space + 8 bytes local
    #     [rsp+0x20] old protection (DWORD), [rsp+0x24] dummy old protection (DWORD)
    sub  rsp, 0x28
    # --- rbx = absolute address of tbl; rdi = ImageBase (= tbl address - tbl RVA), so the
    #     stub works after ASLR relocation without any absolute addresses in the code.
    lea  rbx, [rip + tbl]
    mov  rdi, rbx
    sub  rdi, 0x6000                  # TBL_RVA placeholder
    # --- step 2: VirtualProtect(ImageBase + span_rva, span_size, PAGE_READWRITE, &old)
    mov  eax, dword ptr [rbx+4]       # span_rva
    lea  rcx, [rdi+rax]               # lpAddress
    mov  edx, dword ptr [rbx+8]       # dwSize
    mov  r8d, 4                       # flNewProtect = PAGE_READWRITE
    lea  r9, [rsp+0x20]               # lpflOldProtect
    call qword ptr [rip + 0x100]      # IAT placeholder (kernel32!VirtualProtect)
    test eax, eax
    jz   fail                         # VirtualProtect returned 0 -> fail closed
    # --- step 3: decode loop
    mov  r12d, dword ptr [rbx]        # r12d = entry count
    lea  r13, [rbx+16]                # r13 = first entry (16 bytes each)
dec_loop:
    test r12d, r12d
    jz   dec_done                     # no entries left
    mov  eax, dword ptr [r13]         # entry.rva
    lea  rsi, [rdi+rax]               # rsi = ImageBase + rva (first byte of the string)
    mov  ecx, dword ptr [r13+4]       # ecx = entry.len
    lea  r14, [r13+8]                 # r14 = entry.key (8 bytes)
    xor  edx, edx                     # rdx = j = 0
dec_byte:
    cmp  edx, ecx
    jae  dec_next                     # j >= len: next entry
    mov  r15, rdx                     # r15 = j
    and  r15, 7                       # key index = j mod 8
    mov  al, byte ptr [r14+r15]       # al = key[j mod 8]
    xor  byte ptr [rsi+rdx], al       # data[j] ^= key[j mod 8]
    inc  edx
    jmp  dec_byte
dec_next:
    add  r13, 16                      # next entry
    dec  r12d
    jmp  dec_loop
dec_done:
    # --- step 4: restore the original protection of the span
    mov  eax, dword ptr [rbx+4]       # span_rva
    lea  rcx, [rdi+rax]               # lpAddress
    mov  edx, dword ptr [rbx+8]       # dwSize
    mov  r8d, dword ptr [rsp+0x20]    # flNewProtect = original protection
    lea  r9, [rsp+0x24]               # lpflOldProtect (ignored value)
    call qword ptr [rip + 0x100]      # IAT placeholder (kernel32!VirtualProtect)
    test eax, eax
    jz   fail                         # restore failed -> fail closed
    # --- step 5: restore registers and stack, jump to the original entry point
    add  rsp, 0x28
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rsi
    pop  rdi
    pop  rbp
    pop  rbx
    .byte 0xE9                        # jmp rel32 (opcode)
    .long 0x0                         # rel32 placeholder: original entry VA - (next-ip VA)
fail:
    ud2                               # illegal instruction: the process stops
.align 16
tbl:
    # header (16 bytes): count, span_rva, span_size, reserved (0)
    # entries (16 bytes each): rva, len, key[8]
    .long 0, 0, 0, 0
```

## 7. 机器码（objdump 反汇编）

偏移为相对于 `stub_entry` 的字节偏移。占位符的值为 0 或示例值，由生成器填写（第 8 节）。

```
0000000000000000 <stub_entry>:
   0:	53                   	push   rbx
   1:	55                   	push   rbp
   2:	57                   	push   rdi
   3:	56                   	push   rsi
   4:	41 54                	push   r12
   6:	41 55                	push   r13
   8:	41 56                	push   r14
   a:	41 57                	push   r15
   c:	48 83 ec 28          	sub    rsp,0x28
  10:	48 8d 1d a9 00 00 00 	lea    rbx,[rip+0xa9]        # c0 <tbl>
  17:	48 89 df             	mov    rdi,rbx
  1a:	48 81 ef 00 60 00 00 	sub    rdi,0x6000
  21:	8b 43 04             	mov    eax,DWORD PTR [rbx+0x4]
  24:	48 8d 0c 07          	lea    rcx,[rdi+rax*1]
  28:	8b 53 08             	mov    edx,DWORD PTR [rbx+0x8]
  2b:	41 b8 04 00 00 00    	mov    r8d,0x4
  31:	4c 8d 4c 24 20       	lea    r9,[rsp+0x20]
  36:	ff 15 00 01 00 00    	call   QWORD PTR [rip+0x100]        # 13c <tbl+0x7c>
  3c:	85 c0                	test   eax,eax
  3e:	74 70                	je     b0 <fail>
  40:	44 8b 23             	mov    r12d,DWORD PTR [rbx]
  43:	4c 8d 6b 10          	lea    r13,[rbx+0x10]

0000000000000047 <dec_loop>:
  47:	45 85 e4             	test   r12d,r12d
  4a:	74 31                	je     7d <dec_done>
  4c:	41 8b 45 00          	mov    eax,DWORD PTR [r13+0x0]
  50:	48 8d 34 07          	lea    rsi,[rdi+rax*1]
  54:	41 8b 4d 04          	mov    ecx,DWORD PTR [r13+0x4]
  58:	4d 8d 75 08          	lea    r14,[r13+0x8]
  5c:	31 d2                	xor    edx,edx

000000000000005e <dec_byte>:
  5e:	39 ca                	cmp    edx,ecx
  60:	73 12                	jae    74 <dec_next>
  62:	49 89 d7             	mov    r15,rdx
  65:	49 83 e7 07          	and    r15,0x7
  69:	43 8a 04 3e          	mov    al,BYTE PTR [r14+r15*1]
  6d:	30 04 16             	xor    BYTE PTR [rsi+rdx*1],al
  70:	ff c2                	inc    edx
  72:	eb ea                	jmp    5e <dec_byte>

0000000000000074 <dec_next>:
  74:	49 83 c5 10          	add    r13,0x10
  78:	41 ff cc             	dec    r12d
  7b:	eb ca                	jmp    47 <dec_loop>

000000000000007d <dec_done>:
  7d:	8b 43 04             	mov    eax,DWORD PTR [rbx+0x4]
  80:	48 8d 0c 07          	lea    rcx,[rdi+rax*1]
  84:	8b 53 08             	mov    edx,DWORD PTR [rbx+0x8]
  87:	44 8b 44 24 20       	mov    r8d,DWORD PTR [rsp+0x20]
  8c:	4c 8d 4c 24 24       	lea    r9,[rsp+0x24]
  91:	ff 15 00 01 00 00    	call   QWORD PTR [rip+0x100]        # 197 <tbl+0xd7>
  97:	85 c0                	test   eax,eax
  99:	74 15                	je     b0 <fail>
  9b:	48 83 c4 28          	add    rsp,0x28
  9f:	41 5f                	pop    r15
  a1:	41 5e                	pop    r14
  a3:	41 5d                	pop    r13
  a5:	41 5c                	pop    r12
  a7:	5e                   	pop    rsi
  a8:	5f                   	pop    rdi
  a9:	5d                   	pop    rbp
  aa:	5b                   	pop    rbx
  ab:	e9 00 00 00 00       	jmp    b0 <fail>

00000000000000b0 <fail>:
  b0:	0f 0b                	ud2
  b2:	0f 1f 00             	nop    DWORD PTR [rax]
  b5:	66 66 2e 0f 1f 84 00 	data16 cs nop WORD PTR [rax+rax*1+0x0]
  bc:	00 00 00 00 

00000000000000c0 <tbl>:
	...
```

## 8. 生成器需要填写的占位符

| 编号 | 位置（偏移） | 字段 | 值 |
|---|---|---|---|
| P1 | 0x1D，4 字节 | `sub rdi, imm32` 的立即数 | TBL_RVA = stub_RVA + 0xC0 |
| P2 | 0x38，4 字节 | 第一次 `call [rip + disp32]` 的位移 | IAT_RVA − (stub_RVA + 0x3C) |
| P3 | 0x93，4 字节 | 第二次 `call [rip + disp32]` 的位移 | IAT_RVA − (stub_RVA + 0x97) |
| P4 | 0xAC，4 字节 | 最后的 `jmp rel32` 的位移 | ORIG_VA − (stub_VA + 0xB0) |
| P5 | 0xC0 起 | 表头与条目 | 第 2 节的字段 |

- stub_RVA 是桩在新节中的 RVA，stub_VA = ImageBase + stub_RVA。
- `lea rbx, [rip + tbl]` 的位移是代码内部的固定值（0xA9），不需要填写；但代码长度改变时它也要改变，生成器必须从汇编结果得到。

## 9. 复核请点（给评审者）

1. **导入方式（推荐：LIEF 添加导入，已存在则复用）。** 备选是运行时解析 PEB 与导出表。**不推荐备选**：这种动态解析的写法与恶意代码的常见写法相似，会显著增加杀软启发式误报（安全评审 S4b）。
2. **失败策略：全部失败路径执行 `ud2`。** 包括恢复保护失败（此时页仍为可写，程序停止，不继续运行）。
3. **密钥：每条字符串 8 字节随机密钥，循环使用。** 由 BCryptGenRandom 生成（系统 CSPRNG），不用 `rand()`。密钥不写入报告（S2）。
4. **页保护范围：一个覆盖全部候选的页对齐跨度。** 备选是按页分段，减少无关页的保护改动时间，代价是代码更复杂（S1b）。
5. **适用范围：只用于 EXE。** DLL 需要另一个版本，进入 STEP 4 前单独设计并复核（第 4 节）。
6. **对齐假设：入口 RSP ≡ 8 (mod 16)。** 这是 Windows x64 的惯例，实现后必须在真实程序上验证（否则 `VirtualProtect` 调用可能在对齐敏感的指令上崩溃）。
7. **单字节循环 XOR。** 数据量很小，性能不是问题。安全上限与决定 C 相同（解码后明文在内存中，密钥在二进制中）。

## 10. 未验证项（进入 STEP 4 与 STEP 5 前必须完成）

- **运行时行为：** 注入后在真实程序上运行，比较输出与退出码（基准 B3、B6、B7）。
- **解码正确性：** 每个条目解码后，与原文件中的字节逐字节相同。
- **导入添加：** LIEF 1.0.0 的导入添加 API，以及写回后程序能否正常加载（新的门槛）。
- **页保护失败路径：** 注入一次失败，确认程序以 `ud2` 停止，且输出文件不被替换（当前基准缺口）。
- **栈对齐：** 入口时 RSP 的实际值。
- **多线程：** EXE 入口时只有一个线程。DLL 的 `DllMain` 可能在其他线程中调用，需另行分析。
