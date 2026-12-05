file(READ "${INPUT}" bytes HEX)
string(REGEX REPLACE "(..)" "0x\\1," bytes "${bytes}")
file(WRITE "${OUTPUT}" "#pragma once\nalignas(4) inline constexpr unsigned char ${NAME}[] = {${bytes}};\n")
