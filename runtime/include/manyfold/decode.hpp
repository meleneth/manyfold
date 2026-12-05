#pragma once
#include "manyfold/bundle.hpp"
#include <array>
#include <bit>
#include <limits>
namespace manyfold {
inline std::uint32_t read_u32(std::span<const std::byte> b) {
  if (b.size() < 4) throw std::runtime_error("truncated scalar");
  std::uint32_t n=0;
  for(unsigned i=0;i<4;++i) n |= std::uint32_t(std::to_integer<unsigned>(b[i])) << (i*8);
  return n;
}
struct Vertex { std::array<float,3> position; std::array<float,2> uv; std::array<float,3> normal; };
inline std::vector<Vertex> decode_mesh(const Payload& p) {
  auto b=p.bytes();
  if(b.empty() || b.size()%96) throw std::runtime_error("invalid triangle mesh");
  std::vector<Vertex> result;
  while(!b.empty()) {
    Vertex v{};
    auto read=[&] { auto n=std::bit_cast<float>(read_u32(b)); b=b.subspan(4); return n; };
    for(auto& x:v.position) x=read();
    for(auto& x:v.uv) x=read();
    for(auto& x:v.normal) x=read();
    result.push_back(v);
  }
  return result;
}
struct Image {
  std::uint32_t width,height;
  Payload storage;
  [[nodiscard]] auto pixels() const { return storage.bytes().subspan(8); }
};
inline Image decode_image(Payload p) {
  auto b=p.bytes();
  if(b.size()<8) throw std::runtime_error("truncated texture");
  auto w=read_u32(b), h=read_u32(b.subspan(4));
  if(!w || !h || (b.size()-8)%4 || std::uint64_t(w)*h != (b.size()-8)/4)
    throw std::runtime_error("invalid texture dimensions");
  return {w,h,std::move(p)};
}
}
