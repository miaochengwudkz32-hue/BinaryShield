/* module_3a.c - PE string protection (Module 3A). Windows x64 EXE only (spec sections 1, 5.3).
 *
 * Usage: module_3a.exe <input PE> <output PE>
 * Writes <output PE>.report.json next to the output. Refuses to overwrite anything.
 *
 * Exit codes (spec section 8): 0 ok; 64 usage or input equals output; 65 input refused;
 * 66 input missing; 70 internal error (nothing written); 73 cannot create output safely.
 */
#include <windows.h>
#include <bcrypt.h>
#include <imagehlp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "bridge.h"
#include "pe_read.h"
#include "scan.h"
#include "stub_code.h"

#define EX_OK 0
#define EX_USAGE 64
#define EX_REFUSED 65
#define EX_NOINPUT 66
#define EX_INTERNAL 70
#define EX_CANTCREATE 73

/* Stub layout (stub_code.s, stub_template.md section 2 and 8). */
#define OFF_P1 0x1Du   /* sub rdi, imm32            -> table RVA            placeholder 0x00006000 */
#define OFF_P2 0x38u   /* call [rip+disp32] #1      -> IAT slot - next ip   placeholder 0x00000100 */
#define OFF_P3 0x93u   /* call [rip+disp32] #2      -> IAT slot - next ip   placeholder 0x00000100 */
#define OFF_P4 0xACu   /* jmp rel32                 -> original entry      placeholder 0x00000000 */
#define NEXT_CALL1 0x3Cu
#define NEXT_CALL2 0x97u
#define NEXT_JMP 0xB0u
#define OFF_TABLE 0xC0u
#define PH_P1 0x00006000u
#define PH_P2 0x00000100u
#define PH_P3 0x00000100u
#define PH_P4 0x00000000u
#define TABLE_HEADER 16u
#define TABLE_ENTRY 16u
#define KEY_LEN 8u
#define PAGE 0x1000u
#define STUB_SECTION ".bs3a"
#define STUB_FLAGS 0x60000020u /* CODE | EXECUTE | READ, no WRITE */
#define IMPORT_DLL "KERNEL32.dll"
#define IMPORT_FUNC "VirtualProtect"

static const wchar_t* kExcludedNames[] = {L"libSkiaSharp.dll", L"libHarfBuzzSharp.dll"};

/* ---------- small helpers ---------- */

static void put32(uint8_t* p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xff);
  p[1] = (uint8_t)((v >> 8) & 0xff);
  p[2] = (uint8_t)((v >> 16) & 0xff);
  p[3] = (uint8_t)((v >> 24) & 0xff);
}

static uint32_t get32(const uint8_t* p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint32_t align_up(uint32_t v, uint32_t a) { return (uint32_t)(((uint64_t)v + a - 1) / a * a); }
static uint32_t align_down(uint32_t v, uint32_t a) { return v / a * a; }

static void msg(const wchar_t* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vfwprintf(stderr, fmt, ap);
  va_end(ap);
  fputwc(L'\n', stderr);
}

/* ---------- identity (volume serial + file index) ---------- */

typedef struct {
  DWORD vol;
  DWORD hi;
  DWORD lo;
  ULONGLONG size;
} ident_t;

static int ident_handle(HANDLE h, ident_t* id) {
  BY_HANDLE_FILE_INFORMATION fi;
  if (!GetFileInformationByHandle(h, &fi)) return 0;
  id->vol = fi.dwVolumeSerialNumber;
  id->hi = fi.nFileIndexHigh;
  id->lo = fi.nFileIndexLow;
  id->size = ((ULONGLONG)fi.nFileSizeHigh << 32) | fi.nFileSizeLow;
  return 1;
}

static int ident_equal(const ident_t* a, const ident_t* b) {
  return a->vol == b->vol && a->hi == b->hi && a->lo == b->lo && a->size == b->size;
}

static HANDLE open_read(const wchar_t* p) {
  return CreateFileW(p, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                     OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
}

static int read_all(HANDLE h, uint8_t** buf, size_t* len) {
  LARGE_INTEGER sz;
  size_t total = 0, cap;
  uint8_t* p;
  if (!GetFileSizeEx(h, &sz) || sz.QuadPart <= 0 || sz.QuadPart > (LONGLONG)(1024LL * 1024 * 1024)) return 1;
  cap = (size_t)sz.QuadPart;
  p = (uint8_t*)malloc(cap);
  if (p == NULL) return 2;
  if (SetFilePointer(h, 0, NULL, FILE_BEGIN) == INVALID_SET_FILE_POINTER) { free(p); return 3; }
  while (total < cap) {
    DWORD got = 0;
    DWORD want = (DWORD)((cap - total) > 0x40000000 ? 0x40000000 : (cap - total));
    if (!ReadFile(h, p + total, want, &got, NULL) || got == 0) { free(p); return 4; }
    total += got;
  }
  *buf = p;
  *len = total;
  return 0;
}

/* ---------- paths ---------- */

static int path_exists(const wchar_t* p) { return GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES; }

static int path_is_dir(const wchar_t* p) {
  DWORD a = GetFileAttributesW(p);
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

/* 1 if any directory component or the path itself is a reparse point (symlink, junction). */
static int path_has_reparse(const wchar_t* full) {
  size_t n = wcslen(full), i;
  wchar_t* tmp = (wchar_t*)malloc((n + 1) * sizeof(wchar_t));
  int found = 0;
  if (tmp == NULL) return 1;
  for (i = 3; i < n && !found; i++) {
    if (full[i] == L'\\') {
      DWORD a;
      memcpy(tmp, full, i * sizeof(wchar_t));
      tmp[i] = L'\0';
      a = GetFileAttributesW(tmp);
      if (a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_REPARSE_POINT)) found = 1;
    }
  }
  if (!found) {
    DWORD a = GetFileAttributesW(full);
    if (a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_REPARSE_POINT)) found = 1;
  }
  free(tmp);
  return found;
}

static const wchar_t* basename_of(const wchar_t* full) {
  const wchar_t* s = wcsrchr(full, L'\\');
  return s ? s + 1 : full;
}

static int is_excluded_name(const wchar_t* full_in) {
  size_t i;
  const wchar_t* b = basename_of(full_in);
  for (i = 0; i < sizeof(kExcludedNames) / sizeof(kExcludedNames[0]); i++) {
    if (_wcsicmp(b, kExcludedNames[i]) == 0) return 1;
  }
  return 0;
}

/* ---------- writing temporary files and publishing without overwrite ---------- */

static int write_new_file(const wchar_t* path, const uint8_t* data, size_t len) {
  HANDLE h = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
  size_t done = 0;
  if (h == INVALID_HANDLE_VALUE) return 1;
  while (done < len) {
    DWORD put = 0;
    DWORD want = (DWORD)((len - done) > 0x40000000 ? 0x40000000 : (len - done));
    if (!WriteFile(h, data + done, want, &put, NULL) || put == 0) {
      CloseHandle(h);
      DeleteFileW(path);
      return 2;
    }
    done += put;
  }
  FlushFileBuffers(h);
  CloseHandle(h);
  return 0;
}

static int make_temp_name(const wchar_t* dir, const wchar_t* tag, wchar_t* out, size_t cap) {
  _snwprintf(out, cap, L"%s\\.module_3a.%lu.%s.tmp", dir, (unsigned long)GetCurrentProcessId(), tag);
  out[cap - 1] = L'\0';
  return 0;
}

/* MoveFileEx without MOVEFILE_REPLACE_EXISTING: fails if the destination exists. */
static int publish(const wchar_t* tmp, const wchar_t* final) { return MoveFileExW(tmp, final, 0) ? 0 : 1; }

/* ---------- report (JSON, no plaintext) ---------- */

typedef struct {
  char* p;
  size_t n, cap;
} sb_t;

static int sb_add(sb_t* sb, const char* fmt, ...) {
  va_list ap;
  int need;
  va_start(ap, fmt);
  need = vsnprintf(NULL, 0, fmt, ap);
  va_end(ap);
  if (need < 0) return 1;
  if (sb->n + (size_t)need + 1 > sb->cap) {
    size_t nc = (sb->cap ? sb->cap : 4096);
    char* np;
    while (sb->n + (size_t)need + 1 > nc) nc *= 2;
    np = (char*)realloc(sb->p, nc);
    if (np == NULL) return 1;
    sb->p = np;
    sb->cap = nc;
  }
  va_start(ap, fmt);
  vsnprintf(sb->p + sb->n, (size_t)need + 1, fmt, ap);
  va_end(ap);
  sb->n += (size_t)need;
  return 0;
}

/* Writes a wide string as JSON (UTF-8, escaping quotes, backslashes and control characters). */
static int sb_add_json_wstr(sb_t* sb, const wchar_t* w) {
  int need = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
  char* u;
  int i, rc = 0;
  if (need <= 0) return 1;
  u = (char*)malloc((size_t)need);
  if (u == NULL) return 1;
  WideCharToMultiByte(CP_UTF8, 0, w, -1, u, need, NULL, NULL);
  if (sb_add(sb, "\"") != 0) rc = 1;
  for (i = 0; !rc && u[i] != '\0'; i++) {
    unsigned char c = (unsigned char)u[i];
    if (c == '"' || c == '\\') rc = sb_add(sb, "\\%c", c);
    else if (c < 0x20) rc = sb_add(sb, "\\u%04x", c);
    else rc = sb_add(sb, "%c", c);
  }
  if (!rc) rc = sb_add(sb, "\"");
  free(u);
  return rc;
}

/* ---------- the protection pipeline ---------- */

typedef struct {
  int excluded;
  wchar_t excluded_name[MAX_PATH];
  size_t n_cand, n_enc, n_skip;
  scan_cand_t* cand;
  int add_import;
  int import_reused;
  uint32_t stub_rva;
  uint32_t stub_size;
  uint32_t table_rva;
  uint32_t span_rva, span_size;
  uint32_t slot_rva;
  uint32_t coff_in, coff_out, coff_syms;
  uint32_t checksum;
  uint8_t key_store[1];
} run_state_t;

static int check_input_class(const pe_info_t* pi, const uint8_t* buf, size_t len, const wchar_t** reason) {
  int tls;
  (void)buf;
  (void)len;
  if (pi->machine != PE_MACHINE_AMD64) { *reason = L"not x64"; return EX_REFUSED; }
  if (pi->characteristics & PE_FILE_DLL) { *reason = L"DLL (only EXE entry points are supported)"; return EX_REFUSED; }
  if (pi->dir_size[PE_DIR_CLR] != 0) { *reason = L".NET assembly (use module 1B/2A)"; return EX_REFUSED; }
  if (pi->dir_size[PE_DIR_SECURITY] != 0) { *reason = L"signed PE (embedded signature)"; return EX_REFUSED; }
  tls = pe_tls_has_callbacks(pi);
  if (tls != 0) { *reason = tls > 0 ? L"TLS callbacks run before the entry point" : L"malformed TLS directory"; return EX_REFUSED; }
  if (pe_find_section(pi, ".rdata") < 0) { *reason = L"no .rdata section"; return EX_REFUSED; }
  return EX_OK;
}

/* Writes the report next to the output. Does not contain any plaintext or key bytes. */
static int build_report(const run_state_t* st, const wchar_t* in_name, const wchar_t* out_name,
                        sb_t* sb, size_t enc_count) {
  size_t i, k = 0;
  if (sb_add(sb, "{\n  \"tool\": \"module_3a\",\n  \"input\": ") != 0) return 1;
  if (sb_add_json_wstr(sb, in_name) != 0) return 1;
  if (sb_add(sb, ",\n  \"output\": ") != 0) return 1;
  if (sb_add_json_wstr(sb, out_name) != 0) return 1;
  if (sb_add(sb, ",\n  \"candidates\": %zu,\n  \"encoded\": %zu,\n  \"skipped\": %zu,\n", st->n_cand, enc_count,
             st->n_cand - enc_count) != 0) return 1;
  if (sb_add(sb, "  \"excluded\": [") != 0) return 1;
  if (st->excluded) {
    if (sb_add_json_wstr(sb, st->excluded_name) != 0) return 1;
  }
  if (sb_add(sb, "],\n  \"encoded_details\": [") != 0) return 1;
  for (i = 0; i < st->n_cand; i++) {
    const scan_cand_t* c = &st->cand[i];
    if (!c->encode) continue;
    if (sb_add(sb, "%s\n    {\"rva\": \"0x%08X\", \"len\": %u, \"kind\": \"%s\", \"key_index\": %zu}",
               k ? "," : "", c->rva, c->len, c->kind == SCAN_KIND_UTF16LE ? "utf16le" : "ascii", k) != 0) return 1;
    k++;
  }
  if (sb_add(sb, "\n  ],\n  \"skipped_details\": [") != 0) return 1;
  k = 0;
  for (i = 0; i < st->n_cand; i++) {
    const scan_cand_t* c = &st->cand[i];
    if (c->encode) continue;
    if (sb_add(sb, "%s\n    {\"rva\": \"0x%08X\", \"len\": %u, \"reason\": \"%s\"}", k ? "," : "", c->rva, c->len,
               c->reason ? c->reason : "") != 0) return 1;
    k++;
  }
  if (sb_add(sb, "\n  ],\n") != 0) return 1;
  if (enc_count > 0) {
    if (sb_add(sb,
               "  \"stub\": {\"section\": \"%s\", \"rva\": \"0x%08X\", \"size\": %u, \"table_rva\": \"0x%08X\"},\n"
               "  \"imports\": {\"virtualprotect\": \"%s\", \"iat_slot_rva\": \"0x%08X\", \"added_descriptor\": %s},\n"
               "  \"coff\": {\"input_pointer\": \"0x%08X\", \"output_pointer\": \"0x%08X\", \"symbols\": %u},\n"
               "  \"checksum\": \"0x%08X\",\n",
               STUB_SECTION, st->stub_rva, st->stub_size, st->table_rva,
               st->import_reused ? "reused" : "added", st->slot_rva, st->add_import ? "true" : "false",
               st->coff_in, st->coff_out, st->coff_syms, st->checksum) != 0) return 1;
  }
  if (sb_add(sb, "  \"exit\": 0\n}\n") != 0) return 1;
  return 0;
}

static int run(const wchar_t* in_arg, const wchar_t* out_arg) {
  wchar_t full_in[MAX_PATH * 4], full_out[MAX_PATH * 4], out_dir[MAX_PATH * 4], report_path[MAX_PATH * 4];
  wchar_t tmp_out[MAX_PATH * 4], tmp_rep[MAX_PATH * 4], tmp_chk[MAX_PATH * 4];
  HANDLE h_in = INVALID_HANDLE_VALUE, h_chk;
  ident_t id_in, id_now;
  uint8_t *in_buf = NULL, *fin = NULL, *out1 = NULL, *enc = NULL, *content = NULL;
  size_t in_len = 0, fin_len = 0, out1_len = 0;
  pe_info_t pi, po, pf;
  run_state_t st;
  sb_t report = {NULL, 0, 0};
  const wchar_t* reason = NULL;
  int rc = EX_INTERNAL;
  size_t i, count = 0;
  uint32_t min_rva = 0xffffffffu, max_end = 0;
  int rdata;
  uint32_t rdata_limit;
  uint8_t* table = NULL;
  size_t table_len, padded_len;
  bs3a_write_result_t wres;
  bs3a_write_plan_t plan;

  memset(&st, 0, sizeof(st));

  if (GetFullPathNameW(in_arg, MAX_PATH * 4, full_in, NULL) == 0 || GetFullPathNameW(out_arg, MAX_PATH * 4, full_out, NULL) == 0) {
    msg(L"error: cannot resolve paths");
    return EX_NOINPUT;
  }

  /* --- input --- */
  if (path_is_dir(full_in)) { msg(L"error: input is a directory"); return EX_NOINPUT; }
  h_in = open_read(full_in);
  if (h_in == INVALID_HANDLE_VALUE) { msg(L"error: input not found: %s", full_in); return EX_NOINPUT; }
  if (!ident_handle(h_in, &id_in) || read_all(h_in, &in_buf, &in_len) != 0) {
    msg(L"error: cannot read input");
    CloseHandle(h_in);
    return EX_NOINPUT;
  }

  /* --- output checks: never overwrite, never follow links, identical files are a usage error --- */
  if (path_exists(full_out)) {
    HANDLE ho = open_read(full_out);
    ident_t id_out;
    int same = 0;
    if (ho != INVALID_HANDLE_VALUE && ident_handle(ho, &id_out)) same = ident_equal(&id_out, &id_in);
    if (ho != INVALID_HANDLE_VALUE) CloseHandle(ho);
    msg(same ? L"error: input and output are the same file" : L"error: output already exists (not overwritten)");
    rc = same ? EX_USAGE : EX_CANTCREATE;
    goto done;
  }
  wcsncpy(out_dir, full_out, MAX_PATH * 4 - 1);
  out_dir[MAX_PATH * 4 - 1] = L'\0';
  {
    wchar_t* sl = wcsrchr(out_dir, L'\\');
    if (sl == NULL) { msg(L"error: output path has no directory"); rc = EX_CANTCREATE; goto done; }
    *sl = L'\0';
  }
  if (!path_is_dir(out_dir)) { msg(L"error: output directory does not exist"); rc = EX_CANTCREATE; goto done; }
  if (path_has_reparse(full_out)) { msg(L"error: output path contains a symbolic link or junction"); rc = EX_CANTCREATE; goto done; }
  _snwprintf(report_path, MAX_PATH * 4, L"%s.report.json", full_out);
  report_path[MAX_PATH * 4 - 1] = L'\0';
  if (path_exists(report_path)) { msg(L"error: report already exists (not overwritten)"); rc = EX_CANTCREATE; goto done; }

  /* --- excluded native libraries: copied unchanged (spec section 6) --- */
  if (is_excluded_name(full_in)) {
    st.excluded = 1;
    wcsncpy(st.excluded_name, basename_of(full_in), MAX_PATH - 1);
    fin = in_buf;
    fin_len = in_len;
    in_buf = NULL;
    st.n_cand = 0;
    goto write_output;
  }

  /* --- validation --- */
  if (pe_parse(in_buf, in_len, &pi) != 0 || !bs3a_lief_parses(in_buf, in_len)) {
    msg(L"refused: input is not a readable PE image");
    rc = EX_REFUSED;
    goto done;
  }
  if (check_input_class(&pi, in_buf, in_len, &reason) != EX_OK) {
    msg(L"refused: %s", reason);
    rc = EX_REFUSED;
    goto done;
  }
  rdata = pe_find_section(&pi, ".rdata");

  /* --- candidates and references --- */
  if (scan_find_candidates(in_buf, in_len, &pi, rdata, &st.cand, &st.n_cand) != 0) { msg(L"internal: scan failed"); goto done; }
  if (scan_prove(in_buf, in_len, &pi, st.cand, st.n_cand) != 0) { msg(L"internal: reference proof failed"); goto done; }

  for (i = 0; i < st.n_cand; i++) {
    if (st.cand[i].encode) {
      uint32_t e = st.cand[i].rva + st.cand[i].len;
      count++;
      if (st.cand[i].rva < min_rva) min_rva = st.cand[i].rva;
      if (e > max_end) max_end = e;
    }
  }
  st.n_enc = count;
  st.n_skip = st.n_cand - count;

  if (count == 0) {
    /* no encodable candidate: spec section 4 step 7 / N = 0, no stub is inserted */
    fin = in_buf;
    fin_len = in_len;
    in_buf = NULL;
    goto write_output;
  }

  /* --- keys: one random 8-byte key per candidate (BCryptGenRandom, system CSPRNG) --- */
  for (i = 0; i < st.n_cand; i++) {
    if (!st.cand[i].encode) continue;
    if (BCryptGenRandom(NULL, st.cand[i].key, KEY_LEN, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
      msg(L"internal: random key generation failed");
      goto done;
    }
  }

  /* --- span (page aligned, inside .rdata, never over the import or IAT directories) --- */
  st.span_rva = align_down(min_rva, PAGE);
  {
    uint32_t span_end = align_up(max_end, PAGE);
    uint32_t dv = pi.sec[rdata].vsize ? pi.sec[rdata].vsize : pi.sec[rdata].raw_size;
    rdata_limit = pi.sec[rdata].va + align_up(dv, PAGE);
    st.span_size = span_end - st.span_rva;
    if (st.span_rva < pi.sec[rdata].va || span_end > rdata_limit) { msg(L"internal: span leaves .rdata"); goto done; }
    {
      static const uint32_t forbidden[] = {PE_DIR_IMPORT, PE_DIR_IAT};
      size_t f;
      for (f = 0; f < 2; f++) {
        uint32_t drva = pi.dir_rva[forbidden[f]], dsz = pi.dir_size[forbidden[f]];
        if (drva != 0 && dsz != 0 && (uint64_t)st.span_rva < (uint64_t)drva + dsz && drva < span_end) {
          msg(L"internal: span overlaps the import or IAT directory (spec 5.3 rule 3)");
          goto done;
        }
      }
    }
  }

  /* --- VirtualProtect: reuse the input's IAT slot, or add a KERNEL32.dll descriptor --- */
  {
    uint32_t slot = 0, hn = 0;
    int r = pe_find_import(&pi, IMPORT_DLL, IMPORT_FUNC, &slot, &hn);
    if (r == 0) {
      st.import_reused = 1;
      st.add_import = 0;
      st.slot_rva = slot;
    } else if (r == 1) {
      st.import_reused = 0;
      st.add_import = 1;
    } else {
      msg(L"refused: malformed import table");
      rc = EX_REFUSED;
      goto done;
    }
  }

  /* --- stub template checks (spec 5.3 rule 4) --- */
  if (get32(kStubCode + OFF_P1) != PH_P1 || get32(kStubCode + OFF_P2) != PH_P2 ||
      get32(kStubCode + OFF_P3) != PH_P3 || get32(kStubCode + OFF_P4) != PH_P4 ||
      kStubCode[0xAB] != 0xE9 || kStubCode[0xB0] != 0x0F || kStubCode[0xB1] != 0x0B) {
    msg(L"internal: stub template does not match the placeholder layout");
    goto done;
  }

  /* --- section content: stub code, table, padding to FileAlignment --- */
  table_len = TABLE_HEADER + TABLE_ENTRY * count;
  padded_len = align_up((uint32_t)(STUB_CODE_LEN + table_len), pi.file_align);
  content = (uint8_t*)calloc(padded_len, 1);
  table = content + OFF_TABLE;
  if (content == NULL) { msg(L"internal: out of memory"); goto done; }
  memcpy(content, kStubCode, STUB_CODE_LEN);
  {
    size_t k = 0;
    put32(table + 0, (uint32_t)count);
    put32(table + 4, st.span_rva);
    put32(table + 8, st.span_size);
    put32(table + 12, 0);
    for (i = 0; i < st.n_cand; i++) {
      const scan_cand_t* c = &st.cand[i];
      uint8_t* e;
      if (!c->encode) continue;
      e = table + TABLE_HEADER + TABLE_ENTRY * k;
      put32(e + 0, c->rva);
      put32(e + 4, c->len);
      memcpy(e + 8, c->key, KEY_LEN);
      k++;
    }
  }
  st.table_rva = 0; /* set after the section is placed */
  st.stub_size = (uint32_t)padded_len;

  /* --- encode a copy of the input (the original stays untouched) --- */
  enc = (uint8_t*)malloc(in_len);
  if (enc == NULL) { msg(L"internal: out of memory"); goto done; }
  memcpy(enc, in_buf, in_len);
  {
    size_t k = 0;
    for (i = 0; i < st.n_cand; i++) {
      const scan_cand_t* c = &st.cand[i];
      size_t off;
      uint32_t j;
      if (!c->encode) continue;
      if (pe_rva_to_off(&pi, c->rva, &off, c->len) != 0) { msg(L"internal: candidate not mapped"); goto done; }
      for (j = 0; j < c->len; j++) enc[off + j] ^= c->key[j & (KEY_LEN - 1)];
      k++;
    }
    (void)k;
  }

  /* --- pass 1: LIEF rebuilds the image with the new section (and the import if needed) --- */
  plan.add_kernel32_virtualprotect = st.add_import;
  plan.section_name = STUB_SECTION;
  plan.section_flags = STUB_FLAGS;
  plan.section_content = content;
  plan.section_content_len = padded_len;
  plan.set_entry_to_section = 1;
  if (bs3a_write(enc, in_len, &plan, &out1, &out1_len, &wres) != 0) { msg(L"internal: LIEF write failed"); goto done; }

  /* --- pass 2 (on the rebuilt image): find the section and the IAT slot, patch the stub --- */
  if (pe_parse(out1, out1_len, &po) != 0) { msg(L"internal: rebuilt image does not parse"); goto done; }
  {
    int s_idx = -1;
    uint32_t si;
    uint32_t stub_rva, stub_raw;
    uint32_t slot2 = 0, hn2 = 0;
    int64_t p2, p3, p4;
    uint32_t orig_entry_rva = pi.entry_rva;

    for (si = 0; si < po.nsec; si++) if (strcmp(po.sec[si].name, STUB_SECTION) == 0) s_idx = (int)si;
    if (s_idx < 0) { msg(L"internal: stub section missing after write"); goto done; }
    stub_rva = po.sec[s_idx].va;
    stub_raw = po.sec[s_idx].raw_ptr;
    if (stub_rva != wres.new_section_rva) { msg(L"internal: stub RVA differs from LIEF result"); goto done; }
    if (po.sec[s_idx].raw_size < padded_len) { msg(L"internal: stub section too small"); goto done; }
    st.stub_rva = stub_rva;
    st.table_rva = stub_rva + OFF_TABLE;

    if (pe_find_import(&po, IMPORT_DLL, IMPORT_FUNC, &slot2, &hn2) != 0) { msg(L"internal: VirtualProtect not imported after write"); goto done; }
    if (st.import_reused && slot2 != st.slot_rva) { msg(L"internal: IAT slot moved although the import was reused"); goto done; }
    st.slot_rva = slot2;

    /* P1..P4 are computed by separate statements (spec 5.3 rule 2). */
    {
      int64_t p1 = (int64_t)stub_rva + OFF_TABLE;                              /* TBL_RVA */
      p2 = (int64_t)slot2 - ((int64_t)stub_rva + NEXT_CALL1);                  /* call #1 disp */
      p3 = (int64_t)slot2 - ((int64_t)stub_rva + NEXT_CALL2);                  /* call #2 disp, independent */
      p4 = (int64_t)orig_entry_rva - ((int64_t)stub_rva + NEXT_JMP);           /* jmp rel32 */
      if (p1 < 0 || p1 > 0x7fffffff || p2 < INT32_MIN || p2 > INT32_MAX || p3 < INT32_MIN || p3 > INT32_MAX ||
          p4 < INT32_MIN || p4 > INT32_MAX) {
        msg(L"internal: displacement out of range");
        goto done;
      }
      /* write, checking that each placeholder is still the template value */
      if (get32(out1 + stub_raw + OFF_P1) != PH_P1) goto done;
      put32(out1 + stub_raw + OFF_P1, (uint32_t)p1);
      if (get32(out1 + stub_raw + OFF_P2) != PH_P2) goto done;
      put32(out1 + stub_raw + OFF_P2, (uint32_t)(int32_t)p2);
      if (get32(out1 + stub_raw + OFF_P3) != PH_P3) goto done;
      put32(out1 + stub_raw + OFF_P3, (uint32_t)(int32_t)p3);
      if (get32(out1 + stub_raw + OFF_P4) != PH_P4) goto done;
      put32(out1 + stub_raw + OFF_P4, (uint32_t)(int32_t)p4);
    }

    /* COFF symbol table pointer (spec 5.2 step 11): find the moved table, compare bytes. */
    if (pi.sym_ptr != 0) {
      size_t symlen = (size_t)pi.sym_count * 18;
      size_t strlen_b;
      size_t pos, found = (size_t)-1;
      /* bounds before any read: pe_parse does not check the symbol table, and the input is not trusted */
      if ((size_t)pi.sym_ptr > in_len || symlen > in_len - (size_t)pi.sym_ptr || in_len - (size_t)pi.sym_ptr - symlen < 4) {
        msg(L"refused: COFF symbol table lies outside the file"); rc = EX_REFUSED; goto done;
      }
      strlen_b = get32(in_buf + pi.sym_ptr + symlen);
      if (strlen_b < 4 || strlen_b > in_len - (size_t)pi.sym_ptr - symlen) {
        msg(L"refused: COFF string table size is invalid"); rc = EX_REFUSED; goto done;
      }
      for (pos = 0; pos + symlen + strlen_b <= out1_len; pos++) {
        if (out1[pos] != in_buf[pi.sym_ptr]) continue;
        if (memcmp(out1 + pos, in_buf + pi.sym_ptr, symlen + strlen_b) == 0) { found = pos; break; }
      }
      if (found == (size_t)-1) { msg(L"internal: moved COFF symbol table not found"); goto done; }
      put32(out1 + po.coff_off + 8, (uint32_t)found);
      st.coff_in = pi.sym_ptr;
      st.coff_out = (uint32_t)found;
      st.coff_syms = pi.sym_count;
    } else {
      st.coff_in = 0;
      st.coff_out = 0;
      st.coff_syms = 0;
    }

    /* checksum: recompute with imagehlp on a temporary file, then store it in the header */
    {
      wchar_t tag[64];
      DWORD hdr_sum = 0, calc = 0;
      _snwprintf(tag, 64, L"chk");
      make_temp_name(out_dir, tag, tmp_chk, MAX_PATH * 4);
      if (write_new_file(tmp_chk, out1, out1_len) != 0) { msg(L"internal: cannot write temporary file"); goto done; }
      if (MapFileAndCheckSumW(tmp_chk, &hdr_sum, &calc) != CHECKSUM_SUCCESS) { DeleteFileW(tmp_chk); msg(L"internal: checksum failed"); goto done; }
      DeleteFileW(tmp_chk);
      put32(out1 + po.checksum_off, calc);
      st.checksum = calc;
    }
  }

  /* --- verification of the final image (nothing is published unless every check passes) --- */
  fin = out1;
  fin_len = out1_len;
  out1 = NULL;
  if (!bs3a_lief_parses(fin, fin_len)) { msg(L"internal: final image does not parse"); goto done; }
  if (pe_parse(fin, fin_len, &pf) != 0) { msg(L"internal: final image is not readable"); goto done; }
  if (pf.nsec != pi.nsec + 1 + (uint32_t)st.add_import) { msg(L"internal: unexpected section count"); goto done; }
  {
    /* every input section except .rdata keeps its raw bytes */
    uint32_t si;
    for (si = 0; si < pi.nsec; si++) {
      int fi_idx = pe_find_section(&pf, pi.sec[si].name);
      size_t a = pi.sec[si].raw_ptr, b = 0;
      if (fi_idx < 0) { msg(L"internal: section missing in final image"); goto done; }
      b = pf.sec[fi_idx].raw_ptr;
      if (strcmp(pi.sec[si].name, ".rdata") == 0) continue;
      if (pi.sec[si].raw_size != pf.sec[fi_idx].raw_size || memcmp(in_buf + a, fin + b, pi.sec[si].raw_size) != 0) {
        msg(L"internal: section %hs changed", pi.sec[si].name);
        goto done;
      }
    }
  }
  {
    /* .rdata: encoded bytes as expected, and decoding with the table restores the input */
    int rf = pe_find_section(&pf, ".rdata");
    uint32_t tab_rva;
    size_t tab_off;
    uint32_t k2;
    if (rf < 0) goto done;
    for (i = 0; i < st.n_cand; i++) {
      const scan_cand_t* c = &st.cand[i];
      size_t off_in, off_fin;
      uint32_t j;
      if (!c->encode) continue;
      if (pe_rva_to_off(&pi, c->rva, &off_in, c->len) != 0) goto done;
      if (pe_rva_to_off(&pf, c->rva, &off_fin, c->len) != 0) goto done;
      for (j = 0; j < c->len; j++) {
        if ((uint8_t)(fin[off_fin + j] ^ c->key[j & (KEY_LEN - 1)]) != in_buf[off_in + j]) {
          msg(L"internal: round trip failed");
          goto done;
        }
      }
    }
    /* table as written in the final image, and the stub code with patched placeholders */
    {
      int sidx = -1;
      uint32_t si;
      for (si = 0; si < pf.nsec; si++) if (strcmp(pf.sec[si].name, STUB_SECTION) == 0) sidx = (int)si;
      if (sidx < 0) goto done;
      /* the fixed offsets read below lie in this section: it must hold everything we wrote */
      if (pf.sec[sidx].raw_size < padded_len) { msg(L"internal: stub section smaller than written"); goto done; }
      tab_rva = pf.sec[sidx].va;
      tab_off = pf.sec[sidx].raw_ptr;
      if (tab_rva != st.stub_rva) { msg(L"internal: stub RVA changed"); goto done; }
      if (pf.entry_rva != st.stub_rva) { msg(L"internal: entry point does not point to the stub"); goto done; }
      if (memcmp(fin + tab_off + OFF_TABLE, content + OFF_TABLE, table_len) != 0) { msg(L"internal: table differs"); goto done; }
      {
        uint32_t slot_f = 0, hn_f = 0;
        size_t slot_off;
        if (pe_find_import(&pf, IMPORT_DLL, IMPORT_FUNC, &slot_f, &hn_f) != 0) goto done;
        if (slot_f != st.slot_rva) { msg(L"internal: IAT slot differs in final image"); goto done; }
        if (pe_rva_to_off(&pf, slot_f, &slot_off, 8) != 0) goto done;
        if (get32(fin + slot_off) != hn_f || get32(fin + slot_off + 4) != 0) {
          msg(L"internal: IAT slot does not hold the VirtualProtect hint/name RVA");
          goto done;
        }
        /* placeholders now hold the expected values */
        if (get32(fin + tab_off + OFF_P1) != (uint32_t)(tab_rva + OFF_TABLE)) goto done;
        if (get32(fin + tab_off + OFF_P2) != (uint32_t)((int64_t)slot_f - ((int64_t)tab_rva + NEXT_CALL1))) goto done;
        if (get32(fin + tab_off + OFF_P3) != (uint32_t)((int64_t)slot_f - ((int64_t)tab_rva + NEXT_CALL2))) goto done;
        if (get32(fin + tab_off + OFF_P4) != (uint32_t)((int64_t)pi.entry_rva - ((int64_t)tab_rva + NEXT_JMP))) goto done;
        if (fin[tab_off + 0xAB] != 0xE9) goto done;
      }
      (void)k2;
    }
    if (pf.sym_ptr != st.coff_out) { msg(L"internal: COFF pointer not stored"); goto done; }
    if (pi.sym_ptr != 0) {
      size_t symlen = (size_t)pi.sym_count * 18;
      size_t strlen_b;
      /* checked again here so that this block does not depend on the write-path checks above */
      if ((size_t)pi.sym_ptr > in_len || symlen > in_len - (size_t)pi.sym_ptr || in_len - (size_t)pi.sym_ptr - symlen < 4) {
        msg(L"internal: input COFF table bounds"); goto done;
      }
      strlen_b = get32(in_buf + pi.sym_ptr + symlen);
      if (strlen_b < 4 || strlen_b > in_len - (size_t)pi.sym_ptr - symlen) { msg(L"internal: input COFF string table bounds"); goto done; }
      if (pf.sym_count != st.coff_syms) { msg(L"internal: COFF symbol count changed"); goto done; }
      if ((size_t)pf.sym_ptr > fin_len || symlen + strlen_b > fin_len - (size_t)pf.sym_ptr) {
        msg(L"internal: final COFF table lies outside the file"); goto done;
      }
      if (memcmp(fin + pf.sym_ptr, in_buf + pi.sym_ptr, symlen + strlen_b) != 0) { msg(L"internal: COFF tables differ"); goto done; }
    }
  }

write_output:
  /* --- identity: the input must not have changed while we worked --- */
  h_chk = open_read(full_in);
  if (h_chk == INVALID_HANDLE_VALUE) { msg(L"internal: input disappeared"); goto done; }
  if (!ident_handle(h_chk, &id_now) || !ident_equal(&id_now, &id_in)) {
    CloseHandle(h_chk);
    msg(L"internal: input changed during processing");
    goto done;
  }
  CloseHandle(h_chk);

  if (!st.excluded && count > 0 && fin != NULL) {
    /* verified above */
  }
  {
    const wchar_t* out_name = basename_of(full_out);
    const wchar_t* in_name = basename_of(full_in);
    size_t enc_count = st.excluded ? 0 : count;
    if (build_report(&st, in_name, out_name, &report, enc_count) != 0) { msg(L"internal: report failed"); goto done; }
  }

  make_temp_name(out_dir, L"out", tmp_out, MAX_PATH * 4);
  make_temp_name(out_dir, L"rep", tmp_rep, MAX_PATH * 4);
  if (write_new_file(tmp_out, fin, fin_len) != 0) { msg(L"error: cannot write output"); rc = EX_CANTCREATE; goto done; }
  if (write_new_file(tmp_rep, (const uint8_t*)report.p, report.n) != 0) {
    DeleteFileW(tmp_out);
    msg(L"error: cannot write report");
    rc = EX_CANTCREATE;
    goto done;
  }
  if (publish(tmp_rep, report_path) != 0) {
    DeleteFileW(tmp_out);
    DeleteFileW(tmp_rep);
    msg(L"error: report already exists (not overwritten)");
    rc = EX_CANTCREATE;
    goto done;
  }
  if (publish(tmp_out, full_out) != 0) {
    DeleteFileW(tmp_out);
    DeleteFileW(report_path);
    msg(L"error: output already exists (not overwritten)");
    rc = EX_CANTCREATE;
    goto done;
  }
  rc = EX_OK;
  fwprintf(stdout, L"ok: %s  candidates=%zu encoded=%zu skipped=%zu%s\n", full_out, st.n_cand, count, st.n_cand - count,
           st.excluded ? L" (excluded: copied unchanged)" : (count == 0 ? L" (nothing to encode: copied unchanged)" : L""));
  rc = EX_OK;

done:
  if (h_in != INVALID_HANDLE_VALUE) CloseHandle(h_in);
  free(in_buf);
  free(fin == in_buf ? NULL : fin);
  free(out1);
  free(enc);
  free(content);
  free(st.cand);
  free(report.p);
  return rc;
}

int wmain(int argc, wchar_t** argv) {
  if (argc != 3) {
    msg(L"usage: module_3a.exe <input PE> <output PE>");
    return EX_USAGE;
  }
  return run(argv[1], argv[2]);
}
