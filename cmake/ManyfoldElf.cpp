// llvm-objcopy replaces the empty section with the cooked payload.
asm(".pushsection .rodata.manyfold,\"a\",%progbits\n"
    ".balign 16\n"
    ".popsection\n"
    ".pushsection .note.GNU-stack,\"\",%progbits\n"
    ".popsection\n");
