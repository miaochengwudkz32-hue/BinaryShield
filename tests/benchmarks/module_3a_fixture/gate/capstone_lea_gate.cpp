// STEP 3 gate (2026-11-20), replaces the LIEF-disassembly attempt in lief_gate.cpp.
// LIEF 1.0.0 parses the PE; Capstone 5.0.9 disassembles .text; we look for a
// `lea reg, [rip + disp]` whose target lies in .rdata and starts with "BS3A_SECRET_".
// Dependency check, not Module 3A code.
//
// Usage: capstone_lea_gate <x64 PE file>
// Exit: 0 both gates PASS; 1 a gate FAILs; 64 usage.

#include <capstone/capstone.h>
#include <capstone/x86.h>

#include <LIEF/PE.hpp>

#include <cinttypes>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace {

bool read_bytes(const std::string& path, uint64_t offset, size_t n, std::vector<uint8_t>& out) {
  std::ifstream f(path, std::ios::binary);
  if (!f) return false;
  f.seekg(static_cast<std::streamoff>(offset));
  out.assign(n, 0);
  f.read(reinterpret_cast<char*>(out.data()), static_cast<std::streamsize>(n));
  return f.gcount() > 0;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) {
    std::fprintf(stderr, "usage: capstone_lea_gate <pe-file>\n");
    return 64;
  }
  const std::string path = argv[1];

  // ---- gate 1: parse with LIEF ----
  std::unique_ptr<LIEF::PE::Binary> bin = LIEF::PE::Parser::parse(path);
  if (!bin) {
    std::printf("GATE 1 parse (LIEF): FAIL (no binary)\n");
    return 1;
  }
  const LIEF::PE::Section* text = bin->get_section(".text");
  const LIEF::PE::Section* rdata = bin->get_section(".rdata");
  const bool x64 = static_cast<uint32_t>(bin->header().machine()) == 0x8664u;
  if (!x64 || text == nullptr || rdata == nullptr) {
    std::printf("GATE 1 parse (LIEF): FAIL (x64=%d .text=%d .rdata=%d)\n", x64 ? 1 : 0,
                text != nullptr, rdata != nullptr);
    return 1;
  }
  const uint64_t imagebase = bin->imagebase();
  std::printf("GATE 1 parse (LIEF 1.0.0): PASS  imagebase=0x%" PRIx64 " entry=0x%" PRIx64 "\n",
              imagebase, bin->entrypoint());

  // ---- gate 2: disassemble .text with Capstone, find RIP-relative LEA ----
  const auto span = text->content();
  std::vector<uint8_t> code(span.begin(), span.end());
  const uint64_t text_va = imagebase + text->virtual_address();
  const uint64_t rdata_lo = imagebase + rdata->virtual_address();
  const uint64_t rdata_hi = rdata_lo + rdata->virtual_size();

  csh handle = 0;
  if (cs_open(CS_ARCH_X86, CS_MODE_64, &handle) != CS_ERR_OK) {
    std::printf("GATE 2 lea-rip-rdata (Capstone): FAIL (cs_open)\n");
    return 1;
  }
  cs_option(handle, CS_OPT_DETAIL, CS_OPT_ON);

  cs_insn* insn = nullptr;
  const size_t count = cs_disasm(handle, code.data(), code.size(), text_va, 0, &insn);

  size_t rip_lea = 0;
  size_t rip_lea_in_rdata = 0;
  size_t marker_hits = 0;
  std::string first_hit;
  for (size_t i = 0; i < count; ++i) {
    const cs_insn& ins = insn[i];
    if (std::strcmp(ins.mnemonic, "lea") != 0 || ins.detail == nullptr) continue;
    const cs_x86& x = ins.detail->x86;
    for (uint8_t k = 0; k < x.op_count; ++k) {
      const cs_x86_op& op = x.operands[k];
      if (op.type != X86_OP_MEM || op.mem.base != X86_REG_RIP) continue;
      ++rip_lea;
      // RIP holds the address of the next instruction: target = address + size + disp.
      const uint64_t target = ins.address + ins.size + static_cast<uint64_t>(op.mem.disp);
      if (target < rdata_lo || target >= rdata_hi) continue;
      ++rip_lea_in_rdata;
      std::vector<uint8_t> bytes;
      if (!read_bytes(path, bin->va_to_offset(target), 32, bytes)) continue;
      if (std::memcmp(bytes.data(), "BS3A_SECRET_", 12) == 0) {
        ++marker_hits;
        if (first_hit.empty()) {
          char buf[160];
          std::snprintf(buf, sizeof(buf), "%s %s   -> target 0x%" PRIx64 " at 0x%" PRIx64,
                        ins.mnemonic, ins.op_str, target, ins.address);
          first_hit = buf;
        }
      }
    }
  }
  cs_free(insn, count);
  cs_close(&handle);

  std::printf("        Capstone disassembled %zu instructions in .text (VA 0x%" PRIx64 ", %zu bytes)\n",
              count, text_va, code.size());
  std::printf("        RIP-relative lea: %zu, of which target in .rdata: %zu\n", rip_lea, rip_lea_in_rdata);
  const bool gate2 = marker_hits > 0;
  std::printf("GATE 2 lea-rip-rdata (Capstone): %s  (lea targets holding BS3A_SECRET_ strings: %zu)\n",
              gate2 ? "PASS" : "FAIL", marker_hits);
  if (!first_hit.empty()) std::printf("        first hit: %s\n", first_hit.c_str());
  return gate2 ? 0 : 1;
}
