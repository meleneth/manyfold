# Asset repositories

A Manyfold asset repository is a Git repository containing `ManyfoldPackage.json`,
an asset tree, and artwork licensing and provenance documents. The package
identity is stable across releases and independent of its Git URL, checkout
location, and the consumer's alias. Choose a globally distinctive lowercase
identifier and keep it on subsequent tags and branches.

Create a package with `manyfold new PATH [PACKAGE_ID]`. The destination must
not exist. The default identity is the directory basename with hyphens replaced
by underscores; supply an explicit identity if necessary. The generator initializes
Git on `main`, writes the package contract, an empty asset declaration, licensing
and provenance placeholders, and ignore rules. It does not choose an artwork
license or create a commit. From the generated directory, `manyfold check` uses
`ManyfoldPackage.json` automatically when no `Manyfoldfile` exists.

```json
{
  "version": 1,
  "id": "example_forest",
  "assets": "assets",
  "exports": ["mesh:woodland/oak"],
  "dependencies": {},
  "license": "LICENSE.md",
  "provenance": "PROVENANCE.md"
}
```

Place `asset.rb` declarations anywhere in the asset tree. For example, put this
declaration and `oak.obj` in `assets/woodland/`.

```ruby
asset :mesh, "woodland/oak", source: "oak.obj"
```

Paths are relative to the declaring file. Manyfold rejects absolute paths and
paths that resolve outside the package, including escaping symbolic links.
Keep any required inputs inside the repository. The export list exposes
specific typed identities. An exported model or set can depend on private
assets inside its own package. `model` can declare a skeleton and named parts
with mesh and texture references. Manyfold records the part data and its typed
dependencies in the cooked manifest. A consumer supplies its own presentation.

Run `manyfold --manifest ManyfoldPackage.json check` before publishing. To test
the cooked artifacts, run `manyfold --manifest ManyfoldPackage.json cook
manifest.json assets.mfdb`. Append the native Manyfold animation compiler path
if your assets include rigs. Standalone packages with dependencies first run
`install` with the same manifest option and may commit their own
`Manyfoldfile.lock` for repository-local checks. The consumer owns its complete
transitive lock, including its resolved package-to-package edges. Publish tested Git commits and tag releases where appropriate.
Preserve artwork bytes and original provenance records when importing or
moving art. Record copyright, licensing terms, source, and review status.

## Consumer example

```ruby
# Manyfoldfile
source :forest, git: "https://git.example.org/art/forest.git", ref: "v1.0"
source :chibi, git: "https://github.com/meleneth/manyfold-chibi-fantasy.git", ref: "main"
source :local, path: "assets", package: :my_game
select "local:opening"
```

```ruby
# assets/asset.rb
asset_set :opening, includes: ["forest:woodland/oak", "model:chibi:chibi", "texture:banner"]
asset :texture, :banner, source: "banner.png"
```

`forest:woodland/oak` names an exported asset through the project's alias.
`mesh:forest:woodland/oak` also specifies its type, which is required to resolve
names shared by several types. Inside a package, `mesh:woodland/oak` denotes
a mesh owned by that package. The cooked ID for this example is
`mesh:example_forest/woodland/oak`. The generated C++ index exposes it as
`mesh::package_example_forest::id_woodland_soak` inside the target namespace.
For package index constants, an underscore encodes as `_u` and a slash as
`_s`. Use `select` to cook only the reachable closure. Without it, a consumer manifest cooks the complete graph and a standalone
package cooks the closure of its exports. Manyfold validates the entire graph.

From a standalone package, run `manyfold depend ALIAS GIT REF` to declare
a dependency. A package can refer to another package using the alias in its metadata,
such as `"dependencies": {"forest": {"git": "https://git.example.org/art/forest.git",
"ref": "v1.0"}}`. Use absolute Git URLs for repository dependencies. Aliases in
this scope can resolve only declared dependencies. A consumer can expose a
transitive package under its own alias by declaring the same Git URL and ref.
Manyfold rejects duplicate package identities, duplicate aliases in a scope,
unexported or ambiguous references, and dependency cycles.

```sh
manyfold install
manyfold list
manyfold inspect chibi:humanoid
manyfold update chibi
manyfold override chibi ../my-chibi-checkout
manyfold override chibi
```

Commit the generated lockfile. Install preserves all still-applicable
revisions in an existing lock and fills in new sources. Update advances only
the selected direct source, reuses other locked revisions, and locks any new
dependencies in the resulting graph. Commit lockfile changes along with source
selection changes. Normal resolution uses a revision checkout in
`$MANYFOLD_CACHE`, or `$XDG_CACHE_HOME/manyfold/v1` (default
`~/.cache/manyfold/v1`). Git data and checkouts are shared by URL and immutable
commit. After install the asset sources work offline. A missing checkout reports
the required revision and the install command. SDK and toolchain dependencies
such as Ozz have their own provisioning.

Overrides use a live checkout and preserve the lock. Pass the consumer alias
for a direct source or the locked canonical package ID for a transitive source.
Direct aliases take precedence. Add
`Manyfoldfile.local.json` and `Manyfoldfile.lock.guard` to your ignore list.
`manyfold list` distinguishes dirty overrides, different revisions, and clean
overrides at the locked revision. Use `--reproducible` before the CLI subcommand
or `-DMANYFOLD_REPRODUCIBLE=ON` with CMake to reject modified or different
overrides.

## CMake

```cmake
find_package(Manyfold CONFIG REQUIRED)
manyfold_add_library(
  TARGET game_assets
  MANIFEST "${CMAKE_CURRENT_SOURCE_DIR}/Manyfoldfile"
  ANIMATION
)
target_link_libraries(my_game PRIVATE game_assets)
get_target_property(bundle game_assets MANYFOLD_BUNDLE)
manyfold_embed(TARGET my_game INPUT "${bundle}" NAME game_asset_bytes
  PRODUCER game_assets_cook)
```

Run install before configuring. The CMake asset target resolves the installed
repositories before constructing its dependency list. File edits rerun the
affected producer, and an inventory change triggers reconfiguration for
additions, removals and renames. An unchanged build does not recook. One bundle
is one producer. Projects can use separate manifests and asset selections for
independent bundle granularity. Atlas and native animation archive producers
can also be used independently for projects with their own composition
formats. The existing `SOURCE_DIR` entry point still uses the single-directory
graph and legacy IDs.

## Model composition

Use `include_model` inside a model to reuse a local or exported model. The
optional prefix namespaces its part names. Its optional block receives each
original part name and resolved fields and returns field overrides. Unchanged
references retain their original package identity. New references resolve in
the declaring model's package. The cooked dependencies contain the resulting
parts and rig, so replacing a texture does not pull in the old texture.

```ruby
model :ice_guard, require_mesh: true, require_texture: true do
  include_model "chibi:chibi" do |name, _|
    { texture: "ice_guard/torso" } if name == :torso
  end
end
```

Composed models inherit the rig and reject incompatible rig references. Use
`map_parts` to supply field overrides after composition, such as procedural
attachment assignments. `configure_model` adds declarations to a model owned
by the same package. `animations:` on a model adds explicit clips for its rig,
including clips authored in another package. Clip references, track joints,
masks, and part attachments are validated. The mesh and texture requirements
are opt-in for models used with custom renderers. When a part names a mesh or
texture, regardless of these options, its declaration must identify a real
source file. Cooking validates the contents.

## Build-time trust

Both the consumer manifest and asset declarations execute Ruby with the
build user's privileges. Use repositories and revisions you trust. Package
path validation governs declared file inputs. Ruby code can use the full host
process environment, filesystem permissions, and process APIs.

## Asset generators

From a standalone package, run `manyfold generate TYPE NAME [RIG]`.
Supported types are `mesh`, `texture`, `model`, `skeleton`, `animation`, and
`set`. Meshes and models start with a triangle, textures with a white pixel,
skeletons with a root bone, and animations with a one-second rest clip for
an existing rig. Skeleton and animation names are flat DSL identifiers.
Generated assets are exported automatically; a model's starter mesh remains
private. Existing declarations are never overwritten. Generation validates the
resulting graph and rolls back the new declaration and export on failure.

## Gallery

Run `manyfold gallery --output gallery` in a package or consuming project.
The static catalog uses the resolved graph and normal cooked MFDB bundle,
including the consumer's asset selection. For rigs supply
`--animation-compiler PATH` or `MANYFOLD_ANIMATION_COMPILER`. Serve the output
with a static HTTP server. The catalog is published last and references a
content-addressed bundle; old bundles are retained for readers of older catalogs.
The browser renders cooked meshes and textured models and previews compatible
skeletal clips.
