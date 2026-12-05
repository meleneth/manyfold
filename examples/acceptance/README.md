# Acceptance consumer

Build from a local SDK checkout:
```sh
cmake -S examples/acceptance -B build-acceptance -G Ninja -DMANYFOLD_SDK="$PWD"
cmake --build build-acceptance
ctest --test-dir build-acceptance --output-on-failure
./build-acceptance/demo
./build-acceptance/demo build-acceptance/manyfold/demo_assets/assets.mfdb
```

Requires Linux, C++20, Ruby, CMake, Ninja, Git, and SDL2 development headers (SDL 2.0.18+). Set MANYFOLD_DEMO=OFF for headless operation. Alternatively install Manyfold and set CMAKE_PREFIX_PATH instead of MANYFOLD_SDK.

Controls: T changes texture, E toggles equipment, Space blends idle and wave, left/right rotate, Escape quits. The deliberately simple articulated sprite uses actual compiled mesh/texture/rig data. No game-specific asset compilation scripts. Asset-set declarations are present; this demo does not yet exercise runtime residency or set switching.
