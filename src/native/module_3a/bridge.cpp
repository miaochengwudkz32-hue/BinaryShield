// bridge.cpp - LIEF 1.0.0 bridge for Module 3A (see bridge.h).
#include "bridge.h"

#include <LIEF/PE.hpp>

#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

extern "C" int bs3a_lief_parses(const uint8_t* buf, size_t len) {
  if (buf == nullptr || len == 0) return 0;
  std::vector<uint8_t> data(buf, buf + len);
  std::unique_ptr<LIEF::PE::Binary> bin = LIEF::PE::Parser::parse(std::move(data));
  return bin ? 1 : 0;
}

extern "C" int bs3a_write(const uint8_t* buf, size_t len, const bs3a_write_plan_t* plan,
                          uint8_t** out_buf, size_t* out_len, bs3a_write_result_t* result) {
  if (buf == nullptr || plan == nullptr || out_buf == nullptr || out_len == nullptr || result == nullptr) {
    return 1;
  }
  *out_buf = nullptr;
  *out_len = 0;

  std::vector<uint8_t> data(buf, buf + len);
  std::unique_ptr<LIEF::PE::Binary> bin = LIEF::PE::Parser::parse(std::move(data));
  if (!bin) return 2;

  if (plan->add_kernel32_virtualprotect) {
    // A separate KERNEL32.dll descriptor: appending to an existing descriptor's IAT
    // corrupts the table (checked experimentally on 2026-11-20, see the progress log).
    LIEF::PE::Import& k32 = bin->add_import("KERNEL32.dll");
    k32.add_entry("VirtualProtect");
  }

  std::vector<uint8_t> content(plan->section_content, plan->section_content + plan->section_content_len);
  LIEF::PE::Section sec(plan->section_name, content);
  sec.characteristics(plan->section_flags);
  LIEF::PE::Section* added = bin->add_section(sec);
  if (added == nullptr) return 3;

  if (plan->set_entry_to_section) {
    bin->optional_header().addressof_entrypoint(static_cast<uint32_t>(added->virtual_address()));
  }
  result->new_section_rva = static_cast<uint32_t>(added->virtual_address());
  result->imagebase = bin->imagebase();

  LIEF::PE::Builder::config_t cfg;
  // Rebuilding the import table moves it into a new .idata section; only do it when adding an import.
  cfg.imports = plan->add_kernel32_virtualprotect != 0;

  std::ostringstream os;
  std::unique_ptr<LIEF::PE::Builder> builder = bin->write(os, cfg);
  (void)builder;
  const std::string s = os.str();
  if (s.empty()) return 4;

  uint8_t* mem = static_cast<uint8_t*>(std::malloc(s.size()));
  if (mem == nullptr) return 5;
  std::memcpy(mem, s.data(), s.size());
  *out_buf = mem;
  *out_len = s.size();
  return 0;
}

extern "C" void bs3a_free(void* p) { std::free(p); }
