/* pe_read.h - read-only PE reader for Module 3A (no LIEF dependency).
 * Supports PE32+ (x64) images only. All offsets are checked against the buffer length. */
#ifndef BS3A_PE_READ_H
#define BS3A_PE_READ_H

#include <stddef.h>
#include <stdint.h>

#define PE_MAX_SECTIONS 96

#define PE_DIR_EXPORT 0
#define PE_DIR_IMPORT 1
#define PE_DIR_RESOURCE 2
#define PE_DIR_EXCEPTION 3
#define PE_DIR_SECURITY 4
#define PE_DIR_BASERELOC 5
#define PE_DIR_DEBUG 6
#define PE_DIR_TLS 9
#define PE_DIR_LOADCONFIG 10
#define PE_DIR_BOUNDIMPORT 11
#define PE_DIR_IAT 12
#define PE_DIR_DELAYIMPORT 13
#define PE_DIR_CLR 14

#define PE_SCN_CNT_CODE 0x00000020u
#define PE_SCN_MEM_EXECUTE 0x20000000u
#define PE_FILE_DLL 0x2000u
#define PE_MACHINE_AMD64 0x8664u

typedef struct {
  char name[9];
  uint32_t va;
  uint32_t vsize;
  uint32_t raw_ptr;
  uint32_t raw_size;
  uint32_t chars;
} pe_sec_t;

typedef struct {
  const uint8_t* buf;
  size_t len;
  uint16_t machine;
  uint16_t characteristics;
  uint16_t nsec;
  uint16_t opt_size;
  uint16_t magic;
  uint64_t imagebase;
  uint32_t entry_rva;
  uint32_t section_align;
  uint32_t file_align;
  uint32_t size_of_headers;
  uint32_t coff_off;      /* file offset of the COFF file header */
  uint32_t opt_off;       /* file offset of the optional header */
  uint32_t checksum_off;  /* file offset of OptionalHeader.CheckSum */
  uint32_t checksum;
  uint32_t sym_ptr;       /* COFF PointerToSymbolTable (0 if none) */
  uint32_t sym_count;     /* COFF NumberOfSymbols */
  uint32_t dir_rva[16];
  uint32_t dir_size[16];
  pe_sec_t sec[PE_MAX_SECTIONS];
} pe_info_t;

typedef struct {
  uint32_t rva;   /* location of an absolute pointer (8 bytes DIR64 or 4 bytes HIGHLOW) */
  uint8_t size;
} pe_abs_site_t;

typedef struct {
  uint32_t rva;
  uint32_t len;
} pe_range_t;

/* 0 on success. Non-zero means "not a PE32+ image we can read". */
int pe_parse(const uint8_t* buf, size_t len, pe_info_t* pi);

/* Maps an RVA to a file offset; 'need' bytes must be readable. 0 on success. */
int pe_rva_to_off(const pe_info_t* pi, uint32_t rva, size_t* off, size_t need);

/* Index of the first section with this name, or -1. */
int pe_find_section(const pe_info_t* pi, const char* name);

/* Finds KERNEL32.dll!VirtualProtect (or any dll/func pair) in the import table.
 * Returns 0 found (slot_rva = IAT slot RVA, hintname_rva = RVA of the hint/name entry),
 * 1 not found, 2 malformed table. */
int pe_find_import(const pe_info_t* pi, const char* dll, const char* func,
                   uint32_t* slot_rva, uint32_t* hintname_rva);

/* RVA ranges occupied by import names (DLL names and hint/name entries). malloc'ed. */
int pe_import_name_ranges(const pe_info_t* pi, pe_range_t** out, size_t* n);

/* Every DIR64 and HIGHLOW relocation site. malloc'ed. */
int pe_abs_sites(const pe_info_t* pi, pe_abs_site_t** out, size_t* n);

/* 1 if the TLS directory lists at least one callback, 0 if not, negative on malformed data. */
int pe_tls_has_callbacks(const pe_info_t* pi);

/* Reads an absolute pointer at 'rva' (8 bytes), returns 0 on success. */
int pe_read_ptr64(const pe_info_t* pi, uint32_t rva, uint64_t* value);

#endif /* BS3A_PE_READ_H */
