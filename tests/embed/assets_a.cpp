#include "payload.hpp"
#include "empty_payload.hpp"

static_assert(sizeof(payload) == 3);

std::span<const unsigned char> small_asset() { return payload; }
std::span<const unsigned char> empty_asset() { return empty_payload; }
