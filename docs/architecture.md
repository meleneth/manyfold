# Architecture

## Contract

The Ruby frontend lowers declarations to a typed, versioned asset graph. A logical ID is a (namespace, kind, name) tuple; a recipe fingerprint identifies inputs and tool versions; an artifact digest identifies actual output bytes. These are separate concepts. References must resolve and dependency cycles are errors. Game-specific declarations belong to consumer extensions, not the generic compiler.

An asset directory owns one authoritative asset.rb and arbitrary independent artwork inputs (PNG, XCF, or other supported formats). XCF is optional; never consolidate artwork solely to satisfy a file-count convention. XCF layers carry stable names; operations and variant recipes live in Ruby. A canonical mask is applied after composition; notes never export. Imported meshes are explicit source exceptions. Generated OBJ, PNG, Ozz and atlas files remain in the build tree.

## Boundaries

- Frontend: Ruby declaration evaluation, typed IR, validation and dependency discovery.
- Offline backends: geometry, texture extraction/transforms, Ozz compilation, packing. Host executables only.
- Runtime: typed logical handles and lifetime-safe artifact views; no SDL, EnTT, game events or global registry requirement.
- CMake: source discovery, explicit outputs and dependencies, native host tools during cross-compilation, target runtime linking.
- Packaging: disposable development bundles initially. Release generation manifests and append-only immutable segments later; compaction is transactional.

## Public integration target

`manyfold_add_library(TARGET game_assets SOURCE_DIR assets)` is the intended entry point. The initial implementation emits a validated manifest and fixed-output development bundle for source-backed OBJ meshes and PNG textures. Animation integration, runtime decoding and generated C++ IDs are subsequent milestones. Support add_subdirectory/FetchContent and installed CONFIG packages without changing the consumer API. Namespace asset IDs across libraries before enabling library dependencies.

## Migration

1. Extract existing Fairlanes geometry and animation DSL/backends with parity fixtures; do not redesign playback.
2. Move native host Ozz compilation and packing; pin dependencies and preserve Android host/target separation.
3. Replace Fairlanes bespoke build integration, verify generated artifacts and gameplay.
4. Integrate Vectorburn without forks or duplicate implementations.
5. Add XCF extraction, mask validation and deterministic Ruby-defined texture recipes.
6. Implement release storage independently of development packing.

## Required regression gates

Deterministic manifests; missing references; cycles; duplicate IDs; no-op builds; source additions/removals; missing generated artifacts; parallel builds; host/target separation; parity with existing Fairlanes assets. GitLab CI only. Never commit generated artifacts.

## Platform and workbench

Linux-only authoring and build host; Linux and Android runtime targets. No Windows support. The optional workbench consumes the same compiler API as CMake. Editor adapters launch GIMP/Krita externally initially; embedding is optional and compositor-dependent. Linux inotify watches directory changes, including atomic saves, and emits invalidation events. The compiler resolves dependencies; successful artifact publication drives preview updates. No editor dependency in the runtime.

## Storage and residency

Cooked artifacts have logical identities independent of their physical storage. Embedded C++ data remains the initial packaging backend; external packs and append-only release generations must be replaceable without changing resource consumers. Asset sets declare transitive dependencies; the compiler emits deterministic closures. Availability, CPU decoding and GPU residency are separate responsibilities. Runtime leases and event-driven loading are future work, not implemented by the graph manifest. Multiple atlas pages must remain possible. The workbench is not required to cook assets.

See [deferred goals](future.md) for scope deliberately excluded from the initial migration.
