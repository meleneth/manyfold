# Manyfold

A Linux-native declarative asset compilation toolchain for C++ games. Linux and Android runtime targets. Ruby authoring, native offline compilation, typed asset graphs and CMake-native integration.

## Current implementation

Graph manifests, asset-set dependency closures and a development bundle for source-backed OBJ meshes and PNG textures; extracted strict OBJ reader, skeleton/clip DSL, rig serializer, native Ozz compiler and deterministic PNG atlas packer. Asset directories contain an asset.rb and independently versioned source artwork. XCF extraction, renderer-specific decoding and resource residency are not yet implemented.

## Install the CLI

From a Manyfold checkout:

```sh
bundle install
bundle exec rake install
rbenv rehash # when using rbenv
```

RubyGems installs the command wrappers for `manyfold`, `manyfold-atlas`, and
`manyfold-index`. Reinstall after changing the Ruby sources. For live source
development, run `bundle exec manyfold` from the Manyfold checkout.

From a consuming project with a resolved Manyfold manifest:

```sh
manyfold gallery
```

The gallery starts a loopback-only server on port 12333 and opens your browser.
Use Ctrl+C to stop it, `--build-only` to generate files without serving, or
`--no-browser` to serve without opening a browser. `--port` selects another port.
Gem installation builds the native animation compiler with CMake, Ninja, a C++20
compiler and Git (required on the host). Ozz is fetched at its pinned revision.
`--animation-compiler PATH` and `MANYFOLD_ANIMATION_COMPILER` remain overrides.
The game runtime remains CMake-managed.

## CMake integration

```cmake
add_subdirectory(path/to/manyfold)
manyfold_add_library(TARGET game_assets SOURCE_DIR assets)
manyfold_add_atlas(TARGET game_textures SOURCE_DIR assets/textures NAMESPACE game::textures)
manyfold_add_animation_archive(TARGET game_rigs DEFINITIONS "${rig_definitions}")
```

The library target exposes `MANYFOLD_BUNDLE`, `MANYFOLD_MANIFEST` and `MANYFOLD_INDEX`. Enable `ANIMATION` for skeletal declarations. Linking the asset target exposes its generated `<target>/index.hpp` and the development bundle reader. The reader checks manifest identity and payload bounds. The atlas target exposes `MANYFOLD_ATLAS_PNG` and `MANYFOLD_ATLAS_HEADER`. The rig target exposes `MANYFOLD_ANIMATION_ARCHIVE`. The caller links its Ozz runtime when consuming archives.

To embed a cooked file, use `manyfold_embed(TARGET game INPUT <path> NAME <identifier> PRODUCER <cook-target>)`. Supply `PRODUCER` for a separate cooking target. Packaging requires `llvm-objcopy` from the host or Android NDK. You can override the executable with `MANYFOLD_LLVM_OBJCOPY`.

Include `<identifier>.hpp` to access the immutable byte array. The binding supports array decay and `sizeof` for nonempty files and provides an empty span for zero-byte files. `std::as_bytes(std::span(identifier))` works for both. See [the bundle example](examples/bundle/main.cpp) for passing linked bytes directly to the reader.

Ruby import paths: ruby/lib/manyfold/mesh.rb, animation.rb, rig_writer.rb, atlas.rb. Legacy Fairlanes rig signatures and archive magic are supported for migration. The atlas accepts NO_DILATE_PREFIX to preserve effects-specific alpha semantics. Consumer-specific model composition and combat action coverage remain in the game.

## Tests

```sh
cmake -S . -B build -G Ninja
ctest --test-dir build --output-on-failure
cmake -S examples/minimal -B build-example -G Ninja
cmake --build build-example
```

Run `python3 tools/benchmark_embed.py --mib 4` on Linux to compare the former C++ payload generation with direct ELF packaging. The benchmark reports wall time, peak RSS, intermediate file sizes, and final object sizes. It measures the reusable ELF template separately.

See [architecture](docs/architecture.md) and [migration](docs/migration.md) and [deferred goals](docs/future.md). GitLab CI only.

See [Asset repositories](docs/asset-repositories.md) for package creation,
locked imports, local overrides, and a manifest-driven CMake consumer.
