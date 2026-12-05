#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>
#include <stdexcept>
#include <string_view>
#include <vector>
#include <utility>

namespace manyfold {
enum class Format { mesh_f32le_p3_uv2_n3, rgba8, ozz_rig_v1 };
template<Format F> struct AssetId { std::string_view value; };
struct Entry {
  std::string_view id;
  Format format;
  std::uint64_t offset, size;
};
struct Payload {
  std::shared_ptr<const void> owner;
  std::span<const std::byte> view;
  [[nodiscard]] std::span<const std::byte> bytes() const { return view; }
};
// Development reader. The generated index must accompany its cooked bundle.
// No GPU ownership, global registry or renderer dependency.
class Bundle {
  std::span<const std::byte> data_;
  std::shared_ptr<const void> owner_;
  std::vector<Entry> entries_;
  std::size_t payload_;
  static std::uint64_t little(std::span<const std::byte> b) {
    std::uint64_t n = 0;
    for (std::size_t i = 0; i < b.size(); ++i)
      n |= std::uint64_t(std::to_integer<unsigned>(b[i])) << (8 * i);
    return n;
  }
public:
  Bundle(std::shared_ptr<const std::vector<std::byte>> data,
         std::span<const Entry> index, std::string_view expected_manifest)
      : Bundle(data ? std::span<const std::byte>(*data) : std::span<const std::byte>{},
               index, expected_manifest, data) {}

  // A borrowed backing span must outlive the bundle and its resolved payloads.
  Bundle(std::span<const std::byte> b, std::span<const Entry> index,
         std::string_view expected_manifest, std::shared_ptr<const void> owner = {})
      : data_(b), owner_(std::move(owner)), entries_(index.begin(), index.end()), payload_(0) {
    if (b.size() < 16) throw std::runtime_error("truncated Manyfold bundle");
    if (std::string_view(reinterpret_cast<const char*>(b.data()), 4) != "MFDB" ||
        little(b.subspan(4, 4)) != 1) throw std::runtime_error("unsupported Manyfold bundle");
    const auto len = little(b.subspan(8, 8));
    if (len > b.size() - 16 || len != expected_manifest.size() ||
        std::string_view(reinterpret_cast<const char*>(b.data()+16), static_cast<std::size_t>(len)) != expected_manifest)
      throw std::runtime_error("Manyfold index and bundle mismatch");
    payload_ = 16 + static_cast<std::size_t>(len);
    for (const auto& e : entries_) {
      const auto available = b.size() - payload_;
      if (e.offset > available || e.size > available - e.offset)
        throw std::runtime_error("Manyfold artifact outside bundle");
    }
  }
  template<Format F> [[nodiscard]] Payload resolve(AssetId<F> id) const {
    for (const auto& e : entries_) {
      if (e.id != id.value) continue;
      if (e.format != F) throw std::runtime_error("Manyfold artifact type mismatch");
      return {owner_, data_.subspan(payload_ + static_cast<std::size_t>(e.offset), static_cast<std::size_t>(e.size))};
    }
    throw std::runtime_error("unknown Manyfold artifact");
  }
};
}
