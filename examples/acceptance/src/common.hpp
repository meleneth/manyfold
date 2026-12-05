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
  auto b=std::as_bytes(std::span(demo_bytes));
  return std::make_shared<const std::vector<std::byte>>(b.begin(),b.end());
}
inline auto external(const char* path) {
  std::ifstream file(path,std::ios::binary);
  if(!file) throw std::runtime_error("cannot open external bundle");
  std::vector<char> b{std::istreambuf_iterator<char>(file),{}};
  std::vector<std::byte> bytes(b.size());
  if(!b.empty()) std::memcpy(bytes.data(),b.data(),b.size());
  return std::make_shared<const std::vector<std::byte>>(std::move(bytes));
}
inline auto bundle(std::shared_ptr<const std::vector<std::byte>> bytes) {
  return manyfold::Bundle(std::move(bytes),ids::index,ids::manifest);
}
}
