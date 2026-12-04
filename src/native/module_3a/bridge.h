/* bridge.h - C interface to LIEF 1.0.0 (C++) for Module 3A.
 * LIEF is used only for: validating that a buffer is a PE image, and rebuilding the image
 * (add a section, optionally add a KERNEL32.dll import, set the entry point, write).
 * All reads of PE structures used by the protection logic are done in C (pe_read.c).
 * Buffers are passed in memory, so no LIEF path handling is involved (non-ASCII paths are safe). */
#ifndef BS3A_BRIDGE_H
#define BS3A_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Returns 1 if LIEF 1.0.0 parses the buffer as a PE image, otherwise 0. */
int bs3a_lief_parses(const uint8_t* buf, size_t len);

typedef struct {
  int add_kernel32_virtualprotect; /* 1: add a new KERNEL32.dll import descriptor with VirtualProtect */
  const char* section_name;        /* at most 8 characters, e.g. ".bs3a" */
  uint32_t section_flags;          /* e.g. 0x60000020 (CODE | EXECUTE | READ) */
  const uint8_t* section_content;  /* already padded to FileAlignment by the caller */
  size_t section_content_len;
  int set_entry_to_section;        /* 1: AddressOfEntryPoint = start of the new section */
} bs3a_write_plan_t;

typedef struct {
  uint32_t new_section_rva;        /* RVA assigned by LIEF to the new section */
  uint64_t imagebase;
} bs3a_write_result_t;

/* Rebuilds the PE image. Returns 0 on success; *out_buf is malloc'ed (free with bs3a_free). */
int bs3a_write(const uint8_t* buf, size_t len, const bs3a_write_plan_t* plan,
               uint8_t** out_buf, size_t* out_len, bs3a_write_result_t* result);

void bs3a_free(void* p);

#ifdef __cplusplus
}
#endif

#endif /* BS3A_BRIDGE_H */
