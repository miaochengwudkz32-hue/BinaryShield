/* scan.c - candidate string scan and reference proof (see scan.h). */
#include "scan.h"

#include <capstone/capstone.h>
#include <capstone/x86.h>

#include <stdlib.h>
#include <string.h>

static int is_print(uint8_t b) { return b >= 0x20 && b <= 0x7e; }

static int push_cand(scan_cand_t** arr, size_t* n, size_t* cap, uint32_t rva, uint32_t len, uint8_t kind) {
  if (*n == *cap) {
    size_t nc = *cap ? *cap * 2 : 128;
    scan_cand_t* p = (scan_cand_t*)realloc(*arr, nc * sizeof(scan_cand_t));
    if (p == NULL) return 1;
    *arr = p;
    *cap = nc;
  }
  memset(&(*arr)[*n], 0, sizeof(scan_cand_t));
  (*arr)[*n].rva = rva;
  (*arr)[*n].len = len;
  (*arr)[*n].kind = kind;
  (*n)++;
  return 0;
}

int scan_find_candidates(const uint8_t* buf, size_t len, const pe_info_t* pi, int rdata,
                         scan_cand_t** out, size_t* n) {
  const pe_sec_t* s;
  const uint8_t* b;
  size_t limit, i, cap = 0;

  *out = NULL;
  *n = 0;
  if (rdata < 0 || (uint32_t)rdata >= pi->nsec) return 1;
  s = &pi->sec[rdata];
  if ((size_t)s->raw_ptr + s->raw_size > len) return 2;
  b = buf + s->raw_ptr;
  limit = s->raw_size;
  if (s->vsize != 0 && s->vsize < limit) limit = s->vsize;

  i = 0;
  while (i < limit) {
    int done = 0;

    /* UTF-16LE: printable character followed by 0x00, repeated; terminated by 00 00. */
    if (i + 1 < limit && is_print(b[i]) && b[i + 1] == 0 &&
        (i < 2 || !(is_print(b[i - 2]) && b[i - 1] == 0))) {
      size_t k = 0;
      while (i + 2 * k + 1 < limit && is_print(b[i + 2 * k]) && b[i + 2 * k + 1] == 0) k++;
      if (k >= SCAN_MIN_CHARS && i + 2 * k + 1 < limit && b[i + 2 * k] == 0 && b[i + 2 * k + 1] == 0) {
        if (push_cand(out, n, &cap, s->va + (uint32_t)i, (uint32_t)(2 * k + 2), SCAN_KIND_UTF16LE) != 0) return 3;
        i += 2 * k + 2;
      } else {
        i += 2 * k;
      }
      done = 1;
    }

    /* ASCII: printable run starting at a boundary, terminated by 0x00. */
    if (!done && is_print(b[i]) && (i == 0 || !is_print(b[i - 1]))) {
      size_t j = i;
      while (j < limit && is_print(b[j])) j++;
      if (j < limit && b[j] == 0 && j - i >= SCAN_MIN_CHARS) {
        if (push_cand(out, n, &cap, s->va + (uint32_t)i, (uint32_t)(j - i + 1), SCAN_KIND_ASCII) != 0) return 3;
        i = j + 1;
      } else {
        i = j;
      }
      done = 1;
    }

    if (!done) i++;
  }
  return 0;
}

/* Collects code-level references: RIP-relative memory operands, absolute memory operands and
 * immediates. Linear sweep that resumes one byte after an undecodable position. */
static int collect_code_targets(const uint8_t* buf, size_t len, const pe_info_t* pi,
                                uint64_t** targets, size_t* nt, size_t* cap) {
  uint32_t si;
  csh h = 0;
  if (cs_open(CS_ARCH_X86, CS_MODE_64, &h) != CS_ERR_OK) return 1;
  cs_option(h, CS_OPT_DETAIL, CS_OPT_ON);

  for (si = 0; si < pi->nsec; si++) {
    const pe_sec_t* s = &pi->sec[si];
    size_t size, pos = 0;
    const uint8_t* code;
    uint64_t base;
    if ((s->chars & PE_SCN_MEM_EXECUTE) == 0 && (s->chars & PE_SCN_CNT_CODE) == 0) continue;
    if ((size_t)s->raw_ptr + s->raw_size > len) { cs_close(&h); return 2; }
    size = s->raw_size;
    if (s->vsize != 0 && s->vsize < size) size = s->vsize;
    code = buf + s->raw_ptr;
    base = pi->imagebase + s->va;

    while (pos < size) {
      cs_insn* insn = NULL;
      size_t count = cs_disasm(h, code + pos, size - pos, base + pos, 0, &insn);
      size_t k;
      if (count == 0) {
        pos += 1;
        continue;
      }
      for (k = 0; k < count; k++) {
        const cs_insn* ins = &insn[k];
        cs_x86* x;
        uint8_t o;
        if (ins->detail == NULL) continue;
        x = &ins->detail->x86;
        for (o = 0; o < x->op_count; o++) {
          const cs_x86_op* op = &x->operands[o];
          uint64_t t = 0;
          int add = 0;
          if (op->type == X86_OP_MEM) {
            if (op->mem.base == X86_REG_RIP) {
              t = ins->address + ins->size + (uint64_t)op->mem.disp;
              add = 1;
            } else if (op->mem.base == X86_REG_INVALID && op->mem.index == X86_REG_INVALID) {
              t = (uint64_t)op->mem.disp;
              add = 1;
            }
          } else if (op->type == X86_OP_IMM) {
            t = (uint64_t)op->imm;
            add = 1;
          }
          if (add) {
            if (*nt == *cap) {
              size_t nc = *cap ? *cap * 2 : 1024;
              uint64_t* p = (uint64_t*)realloc(*targets, nc * sizeof(uint64_t));
              if (p == NULL) { cs_free(insn, count); cs_close(&h); return 3; }
              *targets = p;
              *cap = nc;
            }
            (*targets)[(*nt)++] = t;
          }
        }
      }
      {
        uint64_t last_end = insn[count - 1].address + insn[count - 1].size;
        pos = (size_t)(last_end - base);
      }
      cs_free(insn, count);
    }
  }
  cs_close(&h);
  return 0;
}

static int cmp_u64(const void* a, const void* b) {
  uint64_t x = *(const uint64_t*)a, y = *(const uint64_t*)b;
  return x < y ? -1 : (x > y ? 1 : 0);
}

/* Index of the first element >= v in a sorted array. */
static size_t lower_bound(const uint64_t* a, size_t n, uint64_t v) {
  size_t lo = 0, hi = n;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (a[mid] < v) lo = mid + 1; else hi = mid;
  }
  return lo;
}

int scan_prove(const uint8_t* buf, size_t len, const pe_info_t* pi, scan_cand_t* c, size_t n) {
  uint64_t* targets = NULL;
  size_t nt = 0, cap = 0;
  pe_abs_site_t* sites = NULL;
  size_t nsites = 0, si;
  pe_range_t* names = NULL;
  size_t nnames = 0, i, j;
  int rc;
  static const uint32_t dirs[] = {0, 1, 2, 3, 6, 9, 10, 11, 12, 13, 14};

  rc = collect_code_targets(buf, len, pi, &targets, &nt, &cap);
  if (rc != 0) { free(targets); return 10 + rc; }

  rc = pe_abs_sites(pi, &sites, &nsites);
  if (rc != 0) { free(targets); free(sites); return 20 + rc; }
  for (si = 0; si < nsites; si++) {
    uint64_t v = 0;
    size_t off;
    if (pe_rva_to_off(pi, sites[si].rva, &off, sites[si].size) != 0) continue;
    if (sites[si].size == 8) {
      v = (uint64_t)buf[off] | ((uint64_t)buf[off + 1] << 8) | ((uint64_t)buf[off + 2] << 16) |
          ((uint64_t)buf[off + 3] << 24) | ((uint64_t)buf[off + 4] << 32) | ((uint64_t)buf[off + 5] << 40) |
          ((uint64_t)buf[off + 6] << 48) | ((uint64_t)buf[off + 7] << 56);
    } else {
      v = (uint64_t)buf[off] | ((uint64_t)buf[off + 1] << 8) | ((uint64_t)buf[off + 2] << 16) |
          ((uint64_t)buf[off + 3] << 24);
    }
    if (nt == cap) {
      size_t nc = cap ? cap * 2 : 1024;
      uint64_t* p = (uint64_t*)realloc(targets, nc * sizeof(uint64_t));
      if (p == NULL) { free(targets); free(sites); return 3; }
      targets = p;
      cap = nc;
    }
    targets[nt++] = v;
  }
  free(sites);

  if (nt > 0) qsort(targets, nt, sizeof(uint64_t), cmp_u64);

  if (pe_import_name_ranges(pi, &names, &nnames) != 0) { free(targets); free(names); return 30; }

  for (i = 0; i < n; i++) {
    scan_cand_t* k = &c[i];
    uint64_t start = pi->imagebase + k->rva;
    uint64_t end = start + k->len;
    size_t d, lb;
    k->encode = 0;
    k->reason = NULL;

    for (d = 0; d < sizeof(dirs) / sizeof(dirs[0]) && k->reason == NULL; d++) {
      uint32_t dv = dirs[d];
      uint32_t drva = pi->dir_rva[dv], dsz = pi->dir_size[dv];
      if (drva != 0 && dsz != 0 && (uint64_t)k->rva < (uint64_t)drva + dsz && drva < (uint64_t)k->rva + k->len) {
        k->reason = "inside a data directory";
      }
    }
    for (j = 0; j < nnames && k->reason == NULL; j++) {
      if (k->rva < names[j].rva + names[j].len && names[j].rva < (uint64_t)k->rva + k->len) {
        k->reason = "import name";
      }
    }
    if (k->reason != NULL) continue;

    lb = lower_bound(targets, nt, start);
    {
      int at_start = 0, interior = 0;
      size_t t;
      for (t = lb; t < nt && targets[t] < end; t++) {
        if (targets[t] == start) at_start = 1; else interior = 1;
      }
      if (interior) k->reason = "reference inside the string";
      else if (!at_start) k->reason = "no proven reference";
    }
  }

  /* Overlap between candidates (for example tail merging): skip every overlapping pair. */
  for (i = 0; i < n; i++) {
    if (c[i].reason != NULL) continue;
    for (j = i + 1; j < n && c[j].rva < (uint64_t)c[i].rva + c[i].len; j++) {
      if (c[j].reason == NULL) {
        c[i].reason = "overlaps another candidate";
        c[j].reason = "overlaps another candidate";
      }
    }
  }

  for (i = 0; i < n; i++) c[i].encode = (c[i].reason == NULL) ? 1 : 0;

  free(targets);
  free(names);
  return 0;
}
