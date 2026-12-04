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
