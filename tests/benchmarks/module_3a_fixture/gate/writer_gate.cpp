// STEP 3 gate (2026-11-20): LIEF 1.0.0 PE writer.
// 1. adds a code section ".bs3a" (LIEF assigns its virtual address)
// 2. writes a 5-byte stub there: jmp <original entry point>  (E9 rel32)
// 3. points AddressOfEntryPoint at the stub
// 4. writes the file, re-parses it, and checks the new section and the new entry point.
// Running the output (stdout and exit code) is checked by the calling script.
// Dependency check, not Module 3A code.
//
// Usage: writer_gate <input PE> <output PE>
// Exit: 0 all checks PASS; 1 a check FAILs; 64 usage.

#include <LIEF/PE.hpp>

#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <string>
#include <vector>

namespace {
constexpr uint32_t kCharCode = 0x00000020u;     // IMAGE_SCN_CNT_CODE
constexpr uint32_t kCharExec = 0x20000000u;     // IMAGE_SCN_MEM_EXECUTE
constexpr uint32_t kCharRead = 0x40000000u;     // IMAGE_SCN_MEM_READ
}  // namespace

int main(int argc, char** argv) {
  if (argc < 3) {
    std::fprintf(stderr, "usage: writer_gate <input-pe> <output-pe>\n");
    return 64;
  }
  const std::string in_path = argv[1];
  const std::string out_path = argv[2];

  std::unique_ptr<LIEF::PE::Binary> bin = LIEF::PE::Parser::parse(in_path);
  if (!bin) {
    std::printf("W0 parse input: FAIL\n");
    return 1;
  }
  const uint64_t imagebase = bin->imagebase();
  const uint64_t orig_entry_va = bin->entrypoint();
  const size_t sections_before = bin->sections().size();
  std::printf("input: imagebase=0x%" PRIx64 " entry=0x%" PRIx64 " sections=%zu\n", imagebase,
              orig_entry_va, sections_before);

  // 1. add the section. The 5-byte placeholder has the same size as the final stub, so the
  //    section size and virtual address stay the same when the content is replaced below.
  LIEF::PE::Section sec(".bs3a", std::vector<uint8_t>(5, 0xCC));
  sec.characteristics(kCharCode | kCharExec | kCharRead);
  LIEF::PE::Section* added = bin->add_section(sec);
  if (added == nullptr) {
    std::printf("W1 add section: FAIL (add_section returned null)\n");
    return 1;
  }
  const uint64_t stub_va = imagebase + added->virtual_address();

  // 2. stub: jmp rel32 to the original entry point (rel = target - (stub + 5)).
  const int64_t rel = static_cast<int64_t>(orig_entry_va) - static_cast<int64_t>(stub_va + 5);
  if (rel < INT32_MIN || rel > INT32_MAX) {
    std::printf("W2 stub: FAIL (jump out of rel32 range)\n");
    return 1;
  }
  const uint32_t rel32 = static_cast<uint32_t>(static_cast<int32_t>(rel));
  std::vector<uint8_t> stub = {0xE9,
                               static_cast<uint8_t>(rel32 & 0xFF),
                               static_cast<uint8_t>((rel32 >> 8) & 0xFF),
                               static_cast<uint8_t>((rel32 >> 16) & 0xFF),
                               static_cast<uint8_t>((rel32 >> 24) & 0xFF)};
  added->content(stub);

  // 3. point the entry point at the stub (AddressOfEntryPoint is an RVA).
  bin->optional_header().addressof_entrypoint(static_cast<uint32_t>(added->virtual_address()));

  // 4. write.
  auto builder = bin->write(out_path);
  (void)builder;
  std::printf("W1 add section: PASS  .bs3a VA=0x%" PRIx64 " size=%u raw_ptr=0x%" PRIx64 "\n",
              stub_va, added->virtual_size(), static_cast<uint64_t>(added->offset()));
  std::printf("W2 stub: PASS  E9 rel32=0x%08X  (jumps to original entry 0x%" PRIx64 ")\n", rel32,
              orig_entry_va);

  // ---- re-parse the output and check it ----
  std::unique_ptr<LIEF::PE::Binary> out = LIEF::PE::Parser::parse(out_path);
  if (!out) {
    std::printf("W3 re-parse output: FAIL (LIEF cannot parse the written file)\n");
    return 1;
  }
  const LIEF::PE::Section* s2 = out->get_section(".bs3a");
  const size_t sections_after = out->sections().size();
  const bool section_ok = (s2 != nullptr) && (sections_after == sections_before + 1);
  std::printf("W3 re-parse section: %s  sections %zu -> %zu, .bs3a %s\n",
              section_ok ? "PASS" : "FAIL", sections_before, sections_after,
              s2 != nullptr ? "found" : "missing");

  const uint64_t new_entry = out->entrypoint();
  const bool entry_ok = (new_entry == stub_va) && (s2 != nullptr) &&
                        (new_entry >= out->imagebase() + s2->virtual_address()) &&
                        (new_entry < out->imagebase() + s2->virtual_address() + s2->virtual_size());
  std::printf("W4 entry point: %s  entry=0x%" PRIx64 " (expected stub 0x%" PRIx64 ")\n",
              entry_ok ? "PASS" : "FAIL", new_entry, stub_va);

  // The first stub byte in the output file must still be E9.
  bool stub_bytes_ok = false;
  if (s2 != nullptr) {
    const auto content = s2->content();
    stub_bytes_ok = content.size() >= 5 && content[0] == 0xE9;
  }
  std::printf("W5 stub bytes in output: %s\n", stub_bytes_ok ? "PASS" : "FAIL");

  const bool all = section_ok && entry_ok && stub_bytes_ok;
  std::printf("RESULT writer: %s (run the output to confirm behaviour)\n", all ? "PASS" : "FAIL");
  return all ? 0 : 1;
}
