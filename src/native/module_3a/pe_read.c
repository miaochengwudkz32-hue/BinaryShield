/* pe_read.c - read-only PE reader for Module 3A (see pe_read.h). */
#include "pe_read.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

static uint16_t rd16(const uint8_t* p) { return (uint16_t)(p[0] | ((uint32_t)p[1] << 8)); }

static uint32_t rd32(const uint8_t* p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t rd64(const uint8_t* p) { return (uint64_t)rd32(p) | ((uint64_t)rd32(p + 4) << 32); }

int pe_parse(const uint8_t* buf, size_t len, pe_info_t* pi) {
  size_t e, opt, sec_off, i;
  uint32_t nrva;

  memset(pi, 0, sizeof(*pi));
  if (buf == NULL || len < 0x40 || buf[0] != 'M' || buf[1] != 'Z') return 1;
  e = rd32(buf + 0x3c);
  if (e < 0x40 || e + 24 > len) return 2;
  if (memcmp(buf + e, "PE\0\0", 4) != 0) return 3;

  pi->buf = buf;
  pi->len = len;
  pi->coff_off = (uint32_t)(e + 4);
  pi->machine = rd16(buf + e + 4);
  pi->nsec = rd16(buf + e + 6);
  pi->sym_ptr = rd32(buf + e + 12);
  pi->sym_count = rd32(buf + e + 16);
  pi->opt_size = rd16(buf + e + 20);
  pi->characteristics = rd16(buf + e + 22);

  opt = e + 24;
  pi->opt_off = (uint32_t)opt;
  if (opt + pi->opt_size > len || pi->opt_size < 112) return 4;
  pi->magic = rd16(buf + opt);
  if (pi->magic != 0x20B) return 5; /* PE32+ only */
  pi->entry_rva = rd32(buf + opt + 16);
  pi->imagebase = rd64(buf + opt + 24);
  pi->section_align = rd32(buf + opt + 32);
  pi->file_align = rd32(buf + opt + 36);
  pi->size_of_headers = rd32(buf + opt + 60);
  pi->checksum_off = (uint32_t)(opt + 64);
  pi->checksum = rd32(buf + opt + 64);
  nrva = rd32(buf + opt + 108);
  if (nrva < 16) return 6;
  for (i = 0; i < 16; i++) {
    pi->dir_rva[i] = rd32(buf + opt + 112 + 8 * i);
    pi->dir_size[i] = rd32(buf + opt + 116 + 8 * i);
  }

  if (pi->nsec == 0 || pi->nsec > PE_MAX_SECTIONS) return 7;
  sec_off = opt + pi->opt_size;
  if (sec_off + (size_t)40 * pi->nsec > len) return 8;
  for (i = 0; i < pi->nsec; i++) {
    const uint8_t* s = buf + sec_off + 40 * i;
    pe_sec_t* d = &pi->sec[i];
    memcpy(d->name, s, 8);
    d->name[8] = '\0';
    d->vsize = rd32(s + 8);
    d->va = rd32(s + 12);
    d->raw_size = rd32(s + 16);
    d->raw_ptr = rd32(s + 20);
    d->chars = rd32(s + 36);
    if ((uint64_t)d->raw_ptr + d->raw_size > len) return 9;
  }
  return 0;
}

int pe_rva_to_off(const pe_info_t* pi, uint32_t rva, size_t* off, size_t need) {
  uint32_t i;
  if (rva < pi->size_of_headers) {
    if ((size_t)rva + need > pi->len) return 2;
    *off = rva;
    return 0;
  }
  for (i = 0; i < pi->nsec; i++) {
    const pe_sec_t* s = &pi->sec[i];
    if (rva >= s->va && (uint64_t)rva < (uint64_t)s->va + s->raw_size) {
      size_t o = (size_t)s->raw_ptr + (rva - s->va);
      if (o + need > pi->len) return 2;
      *off = o;
      return 0;
    }
  }
  return 1;
}

int pe_find_section(const pe_info_t* pi, const char* name) {
  uint32_t i;
  for (i = 0; i < pi->nsec; i++) {
    if (strcmp(pi->sec[i].name, name) == 0) return (int)i;
  }
  return -1;
}

/* Reads a NUL-terminated string at 'rva' into dst (max cap-1 chars). Returns the length, or -1. */
static int read_cstr(const pe_info_t* pi, uint32_t rva, char* dst, size_t cap) {
  size_t off, i;
  if (pe_rva_to_off(pi, rva, &off, 1) != 0) return -1;
  for (i = 0; i + 1 < cap; i++) {
    if (off + i >= pi->len) return -1;
    dst[i] = (char)pi->buf[off + i];
    if (dst[i] == '\0') return (int)i;
  }
  dst[cap - 1] = '\0';
  return -1; /* too long */
}

static int iequals(const char* a, const char* b) {
  while (*a && *b) {
    if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
    a++;
    b++;
  }
  return *a == *b;
}

int pe_find_import(const pe_info_t* pi, const char* dll, const char* func,
                   uint32_t* slot_rva, uint32_t* hintname_rva) {
  uint32_t dir = pi->dir_rva[PE_DIR_IMPORT];
  uint32_t dsz = pi->dir_size[PE_DIR_IMPORT];
  uint32_t d;
  char dllname[256];

  if (dir == 0) return 1;
  for (d = 0;; d++) {
    size_t off;
    uint32_t oft, name, ft, i;
    if ((uint64_t)d * 20 + 20 > dsz) break;
    if (pe_rva_to_off(pi, dir + d * 20, &off, 20) != 0) return 2;
    oft = rd32(pi->buf + off);
    name = rd32(pi->buf + off + 12);
    ft = rd32(pi->buf + off + 16);
    if (oft == 0 && name == 0 && ft == 0) break;
    if (read_cstr(pi, name, dllname, sizeof(dllname)) < 0) return 2;
    if (!iequals(dllname, dll)) continue;
    {
      uint32_t ilt = oft != 0 ? oft : ft;
      for (i = 0; i < 65536; i++) {
        size_t toff;
        uint64_t th;
        uint32_t hn;
        char fname[256];
        if (pe_rva_to_off(pi, ilt + 8 * i, &toff, 8) != 0) return 2;
        th = rd64(pi->buf + toff);
        if (th == 0) break;
        if (th & ((uint64_t)1 << 63)) continue; /* import by ordinal */
        hn = (uint32_t)th;
        if (read_cstr(pi, hn + 2, fname, sizeof(fname)) < 0) return 2;
        if (strcmp(fname, func) == 0) {
          *slot_rva = ft + 8 * i;
          *hintname_rva = hn;
          return 0;
        }
      }
    }
  }
  return 1;
}

static int push_range(pe_range_t** arr, size_t* n, size_t* cap, uint32_t rva, uint32_t len) {
  if (*n == *cap) {
    size_t nc = *cap ? *cap * 2 : 64;
    pe_range_t* p = (pe_range_t*)realloc(*arr, nc * sizeof(pe_range_t));
    if (p == NULL) return 1;
    *arr = p;
    *cap = nc;
  }
  (*arr)[*n].rva = rva;
  (*arr)[*n].len = len;
  (*n)++;
  return 0;
}

int pe_import_name_ranges(const pe_info_t* pi, pe_range_t** out, size_t* n) {
  uint32_t dir = pi->dir_rva[PE_DIR_IMPORT];
  uint32_t dsz = pi->dir_size[PE_DIR_IMPORT];
  uint32_t d;
  size_t cap = 0;
  *out = NULL;
  *n = 0;
  if (dir == 0) return 0;
  for (d = 0;; d++) {
    size_t off;
    uint32_t oft, name, ft, i;
    char tmp[256];
    int l;
    if ((uint64_t)d * 20 + 20 > dsz) break;
    if (pe_rva_to_off(pi, dir + d * 20, &off, 20) != 0) return 2;
    oft = rd32(pi->buf + off);
    name = rd32(pi->buf + off + 12);
    ft = rd32(pi->buf + off + 16);
    if (oft == 0 && name == 0 && ft == 0) break;
    l = read_cstr(pi, name, tmp, sizeof(tmp));
    if (l < 0) return 2;
    if (push_range(out, n, &cap, name, (uint32_t)l + 1) != 0) return 1;
    {
      uint32_t ilt = oft != 0 ? oft : ft;
      for (i = 0; i < 65536; i++) {
        size_t toff;
        uint64_t th;
        uint32_t hn;
        if (pe_rva_to_off(pi, ilt + 8 * i, &toff, 8) != 0) return 2;
        th = rd64(pi->buf + toff);
        if (th == 0) break;
        if (th & ((uint64_t)1 << 63)) continue;
        hn = (uint32_t)th;
        l = read_cstr(pi, hn + 2, tmp, sizeof(tmp));
        if (l < 0) return 2;
        if (push_range(out, n, &cap, hn, (uint32_t)l + 3) != 0) return 1;
      }
    }
  }
  return 0;
}

static int push_site(pe_abs_site_t** arr, size_t* n, size_t* cap, uint32_t rva, uint8_t size) {
  if (*n == *cap) {
    size_t nc = *cap ? *cap * 2 : 256;
    pe_abs_site_t* p = (pe_abs_site_t*)realloc(*arr, nc * sizeof(pe_abs_site_t));
    if (p == NULL) return 1;
    *arr = p;
    *cap = nc;
  }
  (*arr)[*n].rva = rva;
  (*arr)[*n].size = size;
  (*n)++;
  return 0;
}

int pe_abs_sites(const pe_info_t* pi, pe_abs_site_t** out, size_t* n) {
  uint32_t dir = pi->dir_rva[PE_DIR_BASERELOC];
  uint32_t dsz = pi->dir_size[PE_DIR_BASERELOC];
  uint32_t off = 0;
  size_t cap = 0;
  *out = NULL;
  *n = 0;
  if (dir == 0) return 0;
  while ((uint64_t)off + 8 <= dsz) {
    size_t boff;
    uint32_t block_va, block_size, k, entries;
    if (pe_rva_to_off(pi, dir + off, &boff, 8) != 0) return 2;
    block_va = rd32(pi->buf + boff);
    block_size = rd32(pi->buf + boff + 4);
    if (block_size < 8 || (uint64_t)off + block_size > dsz) return 2;
    entries = (block_size - 8) / 2;
    for (k = 0; k < entries; k++) {
      size_t eoff;
      uint16_t e;
      uint32_t type, page_off;
      if (pe_rva_to_off(pi, dir + off + 8 + 2 * k, &eoff, 2) != 0) return 2;
      e = rd16(pi->buf + eoff);
      type = e >> 12;
      page_off = e & 0x0fff;
      if (type == 10) { /* IMAGE_REL_BASED_DIR64 */
        if (push_site(out, n, &cap, block_va + page_off, 8) != 0) return 1;
      } else if (type == 3) { /* IMAGE_REL_BASED_HIGHLOW */
        if (push_site(out, n, &cap, block_va + page_off, 4) != 0) return 1;
      }
    }
    off += block_size;
  }
  return 0;
}

int pe_tls_has_callbacks(const pe_info_t* pi) {
  uint32_t dir = pi->dir_rva[PE_DIR_TLS];
  size_t off, cboff;
  uint64_t cb, first;
  uint32_t cb_rva;
  if (dir == 0) return 0;
  if (pe_rva_to_off(pi, dir, &off, 32) != 0) return -1;
  cb = rd64(pi->buf + off + 24); /* AddressOfCallBacks (VA) */
  if (cb == 0) return 0;
  if (cb < pi->imagebase) return -1;
  cb_rva = (uint32_t)(cb - pi->imagebase);
  if (pe_rva_to_off(pi, cb_rva, &cboff, 8) != 0) return -1;
  first = rd64(pi->buf + cboff);
  return first != 0 ? 1 : 0;
}

int pe_read_ptr64(const pe_info_t* pi, uint32_t rva, uint64_t* value) {
  size_t off;
  if (pe_rva_to_off(pi, rva, &off, 8) != 0) return 1;
  *value = rd64(pi->buf + off);
  return 0;
}
