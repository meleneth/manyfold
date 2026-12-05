#include "atlas.hpp"
#include "atlas_bytes.hpp"
static_assert(example::atlas::find("body") != nullptr);
static_assert(atlas_bytes[0] == 0x89);
int main() { return 0; }
