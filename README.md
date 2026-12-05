# Manyfold

A declarative, deterministic asset compilation toolchain for C++ games. One Ruby frontend, specialized offline compilers, typed runtime assets, and CMake-native integration.

Manyfold is under initial development. Fairlanes and Vectorburn are the intended first consumers.

## Design

- Ruby owns geometry, composition, rig and texture recipes. XCF owns authored pixels, named layers and production notes. Layer names are identifiers, not a second DSL.
- OBJ, PNG, generated headers, Ozz archives and packed assets are derived artifacts, never authoritative sources for procedurally authored assets.
- Typed asset graph, explicit dependencies, stable logical IDs independent of physical offsets.
- Native host tools compile assets even when the consumer cross-compiles for Android. Runtime is independent of SDL, EnTT and game-specific semantics.
- Development packing remains disposable. Future release packing retains immutable chunks within a storage generation and compacts transactionally between generations.
- GitLab CI only. No GitHub Actions.

See [architecture](docs/architecture.md) for the planned boundaries.
