# Manyfold

A declarative, deterministic asset compilation toolchain for C++ games. Ruby authoring, offline compilation, typed asset graphs, CMake-native integration.

Initial scaffold: graph validation and manifest generation only. Geometry, texture, Ozz and runtime extraction are pending. Intended first consumers: Fairlanes and Vectorburn.

```sh
cmake -S . -B build -G Ninja
ctest --test-dir build --output-on-failure
cmake -S examples/minimal -B build-example -G Ninja
cmake --build build-example
```

See [architecture](docs/architecture.md). GitLab CI only.
