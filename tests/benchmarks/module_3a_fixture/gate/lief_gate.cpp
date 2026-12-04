// STEP 3 gate for LIEF 1.0.0 built with MinGW GCC (decision L, 2026-11-20).
// This is a dependency check, not Module 3A code.
//
// Usage: lief_gate <x64 PE file>
//
// Gate 1 (always): parse the PE with LIEF::PE::Parser::parse, check it is x64 and has .text and .rdata.
// Gate 2 (unless built with -DGATE_PARSE_ONLY): disassemble .text with Binary::disassemble(VA, size)
//        and find at least one `lea reg, [rip + disp]` whose target lies inside .rdata and whose
//        bytes start with "BS3A_SECRET_" (the marker used by the 3A fixture).
// Exit code: 0 all run gates PASS; 1 a gate FAILs; 64 usage.

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#include <LIEF/PE.hpp>
#include <LIEF/asm/Instruction.hpp>
#include <LIEF/asm/x86/Instruction.hpp>
#include <LIEF/asm/x86/operands/Memory.hpp>
#include <LIEF/asm/x86/registers.hpp>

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
    std::fprintf(stderr, "usage: lief_gate <pe-file>\n");
    return 64;
  }
  const std::string path = argv[1];

  // ---- gate 1: parse ----
  std::unique_ptr<LIEF::PE::Binary> bin = LIEF::PE::Parser::parse(path);
  if (!bin) {
    std::printf("GATE 1 parse: FAIL (LIEF returned no binary)\n");
    return 1;
  }
  const uint64_t imagebase = bin->imagebase();
  const LIEF::PE::Section* text = bin->get_section(".text");
  const LIEF::PE::Section* rdata = bin->get_section(".rdata");
  const bool x64 = static_cast<uint32_t>(bin->header().machine()) == 0x8664u;
  if (!x64 || text == nullptr || rdata == nullptr) {
    std::printf("GATE 1 parse: FAIL (x64=%d .text=%d .rdata=%d)\n", x64 ? 1 : 0,
                text != nullptr, rdata != nullptr);
    return 1;
  }
  std::printf("GATE 1 parse: PASS  imagebase=0x%llx entry=0x%llx\n",
              static_cast<unsigned long long>(imagebase),
              static_cast<unsigned long long>(bin->entrypoint()));

#ifdef GATE_PARSE_ONLY
  std::printf("GATE 2 lea-rip-rdata: NOT RUN (built with GATE_PARSE_ONLY)\n");
  return 0;
#else
  // ---- gate 2: disassemble .text and find RIP-relative LEA ----
  const uint64_t text_va = imagebase + text->virtual_address();
  const uint64_t text_size = text->virtual_size();
  const uint64_t rdata_lo = imagebase + rdata->virtual_address();
  const uint64_t rdata_hi = rdata_lo + rdata->virtual_size();

  size_t total_insts = 0;
  size_t rip_lea = 0;
  size_t rip_lea_in_rdata = 0;
  size_t marker_hits = 0;
  std::string first_hit;

  auto insts = bin->disassemble(text_va, text_size);
  for (const LIEF::assembly::Instruction& ins : insts) {
    ++total_insts;
    if (ins.mnemonic() != "lea") continue;
    const auto* x = ins.as<LIEF::assembly::x86::Instruction>();
    if (x == nullptr) continue;
    for (const LIEF::assembly::x86::Operand& op : x->operands()) {
      const auto* mem = op.as<LIEF::assembly::x86::operands::Memory>();
      if (mem == nullptr || mem->base() != LIEF::assembly::x86::REG::RIP) continue;
      ++rip_lea;
      // RIP points at the next instruction, so target = address + size + displacement.
      const uint64_t target = ins.address() + ins.size() + static_cast<uint64_t>(mem->displacement());
      if (target < rdata_lo || target >= rdata_hi) continue;
      ++rip_lea_in_rdata;
      const uint64_t off = bin->va_to_offset(target);
      std::vector<uint8_t> bytes;
      if (!read_bytes(path, off, 32, bytes)) continue;
      if (std::memcmp(bytes.data(), "BS3A_SECRET_", 12) == 0) {
        ++marker_hits;
        if (first_hit.empty()) {
          first_hit = ins.to_string() + "   -> target 0x" + std::to_string(target);
        }
      }
    }
  }

  std::printf("        disassembled %zu instructions in .text (VA 0x%llx, %llu bytes)\n",
              total_insts, static_cast<unsigned long long>(text_va),
              static_cast<unsigned long long>(text_size));
  std::printf("        RIP-relative lea: %zu, of which target in .rdata: %zu\n", rip_lea, rip_lea_in_rdata);
  const bool gate2 = marker_hits > 0;
  std::printf("GATE 2 lea-rip-rdata: %s  (lea targets holding BS3A_SECRET_ strings: %zu)\n",
              gate2 ? "PASS" : "FAIL", marker_hits);
  if (!first_hit.empty()) std::printf("        first hit: %s\n", first_hit.c_str());

  return (gate2 ? 0 : 1);
#endif
}
