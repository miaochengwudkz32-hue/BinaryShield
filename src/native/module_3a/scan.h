/* scan.h - candidate string scan and reference proof for Module 3A.
 * Candidates are read only from the raw bytes of .rdata. A candidate is encoded only if:
 *   - it is not inside a data directory or an import name,
 *   - it does not overlap another candidate,
 *   - some code instruction or absolute pointer refers to its first byte, and
 *   - no reference lands strictly inside it.
 * Everything else is skipped and reported with a reason. */
#ifndef BS3A_SCAN_H
#define BS3A_SCAN_H

#include <stddef.h>
#include <stdint.h>

#include "pe_read.h"

#define SCAN_KIND_ASCII 0
#define SCAN_KIND_UTF16LE 1
#define SCAN_MIN_CHARS 6

typedef struct {
  uint32_t rva;       /* RVA of the first byte */
  uint32_t len;       /* bytes, including the terminator */
  uint8_t kind;       /* SCAN_KIND_ASCII or SCAN_KIND_UTF16LE */
  uint8_t encode;     /* 1 = encode, 0 = skip */
  const char* reason; /* skip reason (static string); NULL when encode == 1 */
  uint8_t key[8];     /* per-candidate key (filled by the caller) */
} scan_cand_t;

/* Finds candidates in the raw bytes of section 'rdata'. malloc'ed array in *out. 0 on success. */
int scan_find_candidates(const uint8_t* buf, size_t len, const pe_info_t* pi, int rdata,
                         scan_cand_t** out, size_t* n);

/* Decides encode/skip for every candidate. 0 on success, non-zero on internal error. */
int scan_prove(const uint8_t* buf, size_t len, const pe_info_t* pi, scan_cand_t* c, size_t n);

#endif /* BS3A_SCAN_H */
