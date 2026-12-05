#include "game_assets/index.hpp"
#include "asset_bytes.hpp"
#include <cassert>
int main() {
  namespace generated = manyfold::generated::game_assets;
  auto bytes = std::as_bytes(std::span(asset_bytes));
  auto storage = std::make_shared<const std::vector<std::byte>>(bytes.begin(), bytes.end());
  auto view = [&] {
    manyfold::Bundle bundle(storage, generated::index, generated::manifest);
    return bundle.resolve(generated::mesh::id_triangle);
  }();
  storage.reset();
  assert(view.bytes().size() == 3 * 8 * 4);
}
