#include "game_assets/index.hpp"
#include "asset_bytes.hpp"
int main() {
  namespace generated = manyfold::generated::game_assets;
  auto bytes = std::as_bytes(std::span(asset_bytes));
  auto view = [&] {
    manyfold::Bundle bundle(bytes, generated::index, generated::manifest);
    return bundle.resolve(generated::mesh::id_triangle);
  }();
  return view.bytes().size() != 3 * 8 * 4;
}
