#include "fixture_assets/index.hpp"
#include "embedded_bundle.hpp"
#include <algorithm>
#include <fstream>
#include <iterator>

std::span<const unsigned char> small_asset();
std::span<const unsigned char> large_asset();
std::span<const unsigned char> empty_asset();

bool matches(std::span<const unsigned char> bytes, const char* path) {
  std::ifstream file(path, std::ios::binary);
  const std::vector<unsigned char> source{std::istreambuf_iterator<char>(file), {}};
  return file.is_open() && std::ranges::equal(bytes, source);
}

int main(int argc, char** argv) {
  if (argc != 3 || !matches(small_asset(), argv[1]) || !matches(large_asset(), argv[2])) return 1;
  if (!empty_asset().empty() || !empty_asset().data()) return 2;
  namespace ids = manyfold::generated::fixture_assets;
  const auto bytes = std::as_bytes(std::span(embedded_bundle));
  const auto borrowed = manyfold::Bundle(bytes, ids::index, ids::manifest).resolve(ids::mesh::id_triangle);
  const auto owned = [&] {
    auto storage = std::make_shared<const std::vector<std::byte>>(bytes.begin(), bytes.end());
    return manyfold::Bundle(storage, ids::index, ids::manifest).resolve(ids::mesh::id_triangle);
  }();
  const auto offset = bytes.size() - 3 * 8 * 4;
  if (borrowed.bytes().data() != bytes.data() + offset ||
      !std::ranges::equal(borrowed.bytes(), owned.bytes())) return 3;
}
