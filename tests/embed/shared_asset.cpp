#include "shared_bytes.hpp"

extern "C" const unsigned char* shared_payload() {
  return shared_bytes;
}
