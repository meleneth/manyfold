file(SIZE "${INPUT}" size)
execute_process(
  COMMAND "${OBJCOPY}"
    --only-section=.rodata.manyfold --only-section=.note.GNU-stack
    --only-section=.symtab --only-section=.strtab
    --only-section=.ARM.attributes --only-section=.riscv.attributes
    --strip-all-gnu --keep-section=.note.GNU-stack
    "--update-section=.rodata.manyfold=${INPUT}"
    "--add-symbol=${SYMBOL}=.rodata.manyfold:0,global,hidden,object"
    "${TEMPLATE}" "${OBJECT}.tmp"
  COMMAND_ERROR_IS_FATAL ANY)
file(RENAME "${OBJECT}.tmp" "${OBJECT}")

# Size metadata supports C++ array decay, sizeof and fixed-extent spans.
# Retain the header timestamp when a payload is replaced with same-size bytes.
if(size EQUAL 0)
  set(binding "#include <span>
extern const unsigned char ${SYMBOL}[] [[gnu::visibility(\"hidden\")]];
inline constexpr std::span<const unsigned char, 0> ${NAME}{${SYMBOL}, 0};
")
else()
  set(binding "[[gnu::visibility(\"hidden\")]] alignas(16)
extern const unsigned char ${NAME}[${size}] __asm__(\"${SYMBOL}\");
")
endif()
file(CONFIGURE OUTPUT "${HEADER}" CONTENT "#pragma once\n${binding}" @ONLY)
