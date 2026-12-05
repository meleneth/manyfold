#pragma once

#include <cstdint>

namespace manyfold::animation::archive {
inline constexpr std::uint32_t magic = 0x464c5247; // FLRG
inline constexpr std::uint32_t version = 1;
}
