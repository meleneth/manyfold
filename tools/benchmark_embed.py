#!/usr/bin/env python3
"""Compare asset packaging costs on Linux using a reproducible binary payload."""

import argparse
import os
from pathlib import Path
import random
import subprocess
import tempfile
import time


def measure(label, *command, cwd):
    start = time.monotonic()
    with subprocess.Popen(command, cwd=cwd) as process:
        _, status, usage = os.wait4(process.pid, 0)
        process.returncode = os.waitstatus_to_exitcode(status)
        if process.returncode:
            raise subprocess.CalledProcessError(process.returncode, command)
    print(f"{label:<25} {time.monotonic() - start:9.3f} s {usage.ru_maxrss:12,} KiB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=4, help="payload size in MiB")
    parser.add_argument("--cxx", default=os.environ.get("CXX", "c++"))
    parser.add_argument("--objcopy", default="llvm-objcopy")
    args = parser.parse_args()
    if args.mib < 1:
        parser.error("--mib must be positive")
    cmake_dir = Path(__file__).resolve().parents[1] / "cmake"
    with tempfile.TemporaryDirectory(prefix="manyfold-bench-") as scratch:
        directory = Path(scratch)
        (directory / "payload.bin").write_bytes(random.Random(123).randbytes(args.mib * 1024 * 1024))
        # The retired ManyfoldEmbed.cmake implementation, kept here for comparison.
        (directory / "old.cmake").write_text(
            r'''file(READ payload.bin bytes HEX)
string(REGEX REPLACE "(..)" "0x\\1," bytes "${bytes}")
file(WRITE old.hpp "alignas(4) inline constexpr unsigned char asset[] = {${bytes}};\n")
'''
        )
        (directory / "old.cpp").write_text(
            '#include "old.hpp"\nextern "C" const unsigned char* benchmark_asset() { return asset; }\n'
        )
        print(f"Payload {args.mib} MiB\n{'Phase':<25} {'Wall time':>11} {'Peak RSS':>16}")
        measure("Old header generation", "cmake", "-P", "old.cmake", cwd=directory)
        measure("Old payload compilation", args.cxx, "-O2", "-c", "old.cpp", "-o", "old.o", cwd=directory)
        measure(
            "New template (once)", args.cxx, "-O2", "-fno-lto", "-c", cmake_dir / "ManyfoldElf.cpp",
            "-o", "template.o", cwd=directory,
        )
        measure(
            "New object generation", "cmake", "-DINPUT=payload.bin", "-DOBJECT=direct.o",
            f"-DHEADER={directory / 'direct.hpp'}", "-DNAME=asset", "-DSYMBOL=manyfold_benchmark_asset",
            "-DTEMPLATE=template.o", f"-DOBJCOPY={args.objcopy}", "-P",
            cmake_dir / "ManyfoldEmbed.cmake", cwd=directory,
        )
        print("New payload compilation   0 (no compiler invocation)")
        print("\nOn-disk file sizes in bytes, excluding the common input payload")
        for label, files in (
            ("Old intermediate", ["old.hpp", "old.cpp"]),
            ("New intermediate", ["direct.hpp", "template.o"]),
            ("Old object", ["old.o"]),
            ("New object", ["direct.o"]),
        ):
            size = sum((directory / name).stat().st_size for name in files)
            print(f"{label:<25} {size:12,}")


if __name__ == "__main__":
    main()
