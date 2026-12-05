#pragma once
#include "demo_assets/index.hpp"
#include "demo_bytes.hpp"
#include <manyfold/decode.hpp>
#include <manyfold/rig.hpp>
#include <fstream>
#include <iterator>
#include <cstring>
namespace fixture {
namespace ids = manyfold::generated::demo_assets;
inline auto embedded() {
  return manyfold::Bundle(std::as_bytes(std::span(demo_bytes)),ids::index,ids::manifest);
}
inline auto external(const char* path) {
  std::ifstream file(path,std::ios::binary);
  if(!file) throw std::runtime_error("cannot open external bundle");
  std::vector<char> b{std::istreambuf_iterator<char>(file),{}};
  std::vector<std::byte> bytes(b.size());
  if(!b.empty()) std::memcpy(bytes.data(),b.data(),b.size());
  auto storage=std::make_shared<const std::vector<std::byte>>(std::move(bytes));
  return manyfold::Bundle(std::move(storage),ids::index,ids::manifest);
}
}
