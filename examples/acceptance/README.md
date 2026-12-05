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

## Build lifecycle acceptance

Run `ruby examples/acceptance/check-build.rb` from the SDK checkout. It uses a disposable consumer copy, checks clean and no-op builds, texture and animation invalidation, source additions/removals, deleted output recovery and invalid dependency rejection. No source checkout is mutated. Android and installed-package acceptance remain separate verification tasks.
