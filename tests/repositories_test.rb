# frozen_string_literal: true
require "minitest/autorun"
require "open3"
require_relative "../ruby/lib/manyfold/bundle"
require_relative "../ruby/lib/manyfold/repositories"

class RepositoriesTest < Minitest::Test
  SDK = File.expand_path("..", __dir__)

  def setup
    @root = Dir.mktmpdir("manyfold-repositories")
    @old_cache = ENV["MANYFOLD_CACHE"]
    ENV["MANYFOLD_CACHE"] = File.join(@root, "cache")
    @consumer = File.join(@root, "consumer")
    @manifest = File.join(@consumer, "Manyfoldfile")
    @a = package("animals", exports: %w[mesh:body model:mouse])
    @b = package("props", exports: %w[mesh:body mesh:spare model:tree], dependencies: {
      "animals" => { "git" => @a, "ref" => "main" }
    })
    declaration(@a, <<~DSL)
      asset :mesh, :body, source: "body.obj"
      model :mouse do
        part :body, mesh: :body
      end
    DSL
    declaration(@b, <<~DSL)
      asset :mesh, :body, source: "body.obj"
      asset :mesh, :spare, source: "body.obj"
      asset :model, :tree, depends_on: ["mesh:body", "animals:mouse"]
    DSL
    write(File.join(@a, "assets/body.obj"), triangle(1))
    write(File.join(@b, "assets/body.obj"), triangle(2))
    @first = commit(@a)
    commit(@b)
    consumer
  end

  def teardown
    ENV["MANYFOLD_CACHE"] = @old_cache
    FileUtils.remove_entry(@root)
  end

  def test_locked_offline_selection_and_revision_update
    resolver.install
    bytes, initial = Manyfold::Bundle.cook(resolver.resolve.graph)
    ids = initial[:assets].map { |entry| entry[:id] }
    assert_includes ids, "mesh:animals/body"
    assert_includes ids, "mesh:props/body"
    assert_includes ids, "texture:game/paint"
    refute_includes ids, "mesh:props/spare"
    write(File.join(@a, "assets/body.obj"), triangle(4))
    second = commit(@a)
    resolver.install
    assert_equal bytes, Manyfold::Bundle.cook(resolver.resolve.graph).first
    assert_includes File.read("#{@manifest}.lock"), @first
    resolver.install(update: "a")
    advanced = Manyfold::Bundle.cook(resolver.resolve.graph).first
    refute_equal bytes, advanced
    assert_includes File.read("#{@manifest}.lock"), second
    File.rename(@a, "#{@a}-offline")
    File.rename(@b, "#{@b}-offline")
    assert_equal advanced, Manyfold::Bundle.cook(resolver.resolve.graph).first
    cache = Dir.glob(File.join(ENV.fetch("MANYFOLD_CACHE"), "*", second)).fetch(0)
    FileUtils.remove_entry(cache)
    error = assert_raises(Manyfold::Error) { resolver.resolve }
    assert_match(/missing cached revision .*run manyfold install/, error.message)
  end

  def test_diamond_locks_and_overrides_shared_transitive_package
    other = package("other", exports: %w[set:other])
    cli = File.join(SDK, "ruby/bin/manyfold")
    run_cmd(RbConfig.ruby, cli, "--manifest", File.join(other, "ManyfoldPackage.json"),
            "depend", "shared", @a, "main")
    declaration(other, 'asset_set :other, includes: ["shared:mouse"]')
    commit(other)
    consumer(include_animals: false)
    File.open(@manifest, "a") { |file| file.puts "source :other, git: #{other.dump}, ref: 'main'" }
    declaration(@consumer, 'asset_set :level, includes: ["b:tree", "other:other"]')
    resolver.install
    lock = File.binread("#{@manifest}.lock")
    data = JSON.parse(lock)
    assert_equal 3, data.fetch("repositories").size
    assert_equal({ "shared" => "animals" }, data.dig("graph", "other"))
    assert_equal({ "animals" => "animals" }, data.dig("graph", "props"))
    bytes, manifest = Manyfold::Bundle.cook(resolver.resolve(reproducible: true).graph)
    ids = manifest[:assets].map { |entry| entry[:id] }
    assert_equal 1, ids.count("mesh:animals/body")
    refute_includes ids, "mesh:props/spare"
    write(File.join(@a, "assets/body.obj"), triangle(4))
    commit(@a)
    resolver.install
    assert_equal lock, File.binread("#{@manifest}.lock")
    assert_equal bytes, Manyfold::Bundle.cook(resolver.resolve(reproducible: true).graph).first
    resolver.override("animals", @a)
    refute_equal bytes, Manyfold::Bundle.cook(resolver.resolve.graph).first
    assert_match(/non-reproducible override for animals/,
                 assert_raises(Manyfold::Error) { resolver.resolve(reproducible: true) }.message)
    resolver.override("animals", nil)
    assert_equal bytes, Manyfold::Bundle.cook(resolver.resolve.graph).first
  end

  def test_transitive_conflicting_revisions_identify_both_requirements
    git(@a, "branch", "older")
    write(File.join(@a, "assets/body.obj"), triangle(4))
    second = commit(@a)
    package_metadata(@b) { |config| config["dependencies"]["animals"]["ref"] = "older" }
    commit(@b)
    error = assert_raises(Manyfold::Error) { resolver.install }
    assert_match(/animals.*conflicting repository requirements/, error.message)
    [@first, second, "older", "main"].each { |value| assert_includes error.message, value }
  end

  def test_cross_package_composition_and_animations_keep_original_identity
    package_metadata(@a) { |config| config["exports"].concat(%w[rig:mouse texture:paint]) }
    File.open(File.join(@a, "assets/asset.rb"), "a") do |file|
      file.puts <<~DSL
        asset :texture, :paint, source: "paint.png"
        skeleton :mouse do
          bone :root
          socket :item, bone: :root
        end
      DSL
    end
    declaration(@a, File.read(File.join(@a, "assets/asset.rb")).sub('part :body, mesh: :body',
      'skeleton :mouse; part :body, mesh: :body, texture: :paint, attach_to: :item'))
    write(File.join(@a, "assets/paint.png"), Manyfold::Atlas.encode(1, 1, "\x01\x02\x03\xff".b))
    declaration(@b, <<~DSL)
      asset :mesh, :body, source: "body.obj"
      asset :mesh, :spare, source: "body.obj"
      asset :texture, :paint, source: "paint.png"
      model :tree, require_mesh: true, require_texture: true, animations: [:wave] do
        include_model "animals:mouse", prefix: :inherited do |name, _|
          { texture: :paint } if name == :body
        end
      end
      animation :wave, rig: "animals:mouse", duration: 1000, additive: true, layer: :motion, mask: { root: 1 } do
        track(:root) { keyframe 500, rotation: [1, 2, 3] }
      end
    DSL
    write(File.join(@b, "assets/paint.png"), Manyfold::Atlas.encode(1, 1, "\x04\x05\x06\xff".b))
    commit(@a)
    commit(@b)
    consumer(include_animals: false)
    graph = resolver.install.resolve.graph
    id = "model:props/tree"
    assert_equal "rig:animals/mouse", graph.models.fetch(id).fetch(:rig)
    fields = graph.models.fetch(id).fetch(:parts).to_h.fetch(:inherited_body)
    assert_equal({ mesh: "mesh:animals/body", texture: "texture:props/paint", attach_to: :item }, fields)
    assert_equal ["rig:animals/mouse", :wave], graph.clip_identity("animation:props/wave")
    assert_equal({ root: 1 }, graph.clips_for("rig:animals/mouse").fetch(:wave).first.mask)
    selection = graph.manifest[:assets].map { |node| node[:id] }
    assert_includes selection, "animation:props/wave"
    refute_includes selection, "texture:animals/paint"
    refute_includes selection, "mesh:props/spare"
    compiler = ENV["MANYFOLD_TEST_ANIMATION_COMPILER"]
    if compiler
      bundle, cooked = Manyfold::Bundle.cook(graph, animation_compiler: compiler)
      assert_equal bundle, Manyfold::Bundle.cook(graph, animation_compiler: compiler).first
      rig = cooked[:assets].find { |node| node[:id] == "rig:animals/mouse" }
      assert_equal "ozz_rig_v1", rig.dig(:artifact, :format)
    end
  end

  def test_renderable_parts_require_mesh_texture_and_real_inputs
    resolver.install
    declaration(@consumer, 'model(:ghost, require_mesh: true) { part :face, shape: :oval }')
    error = assert_raises(Manyfold::Error) { resolver.resolve.graph }
    assert_match(%r{model:game/ghost/face: missing required mesh}, error.message)
    declaration(@consumer, 'asset(:mesh, :ghost); model(:ghost) { part :face, mesh: :ghost }')
    error = assert_raises(Manyfold::Error) { resolver.resolve.graph }
    assert_match(%r{model:game/ghost/face: missing mesh source for mesh:game/ghost}, error.message)
    declaration(@consumer, <<~DSL)
      asset :mesh, :body, source: "body.obj"
      model(:ghost, require_texture: true) { part :face, mesh: :body }
      asset_set :level, includes: ["model:ghost"]
    DSL
    write(File.join(@consumer, "assets/body.obj"), "invalid OBJ")
    error = assert_raises(Manyfold::Error) { resolver.resolve.graph }
    assert_match(%r{model:game/ghost/face: missing required texture}, error.message)
    path = File.join(@consumer, "assets/asset.rb")
    write(path, File.read(path).sub(", require_texture: true", ""))
    error = assert_raises(Manyfold::Error) { Manyfold::Bundle.cook(resolver.resolve.graph) }
    assert_match(%r{mesh:game/body \(model:game/ghost/face\).*unsupported OBJ}, error.message)
  end

  def test_canonical_identity_is_independent_of_alias_order_and_checkout
    resolver.install
    initial = resolver.resolve.graph.manifest
    consumer(reverse: true)
    assert_equal initial, resolver.resolve.graph.manifest
    consumer(animal_alias: "critters")
    assert_equal initial, resolver.resolve.graph.manifest
    moved = File.join(@root, "another_checkout")
    FileUtils.cp_r(@consumer, moved)
    assert_equal initial, Manyfold::Repositories.new(File.join(moved, "Manyfoldfile")).resolve.graph.manifest
  end

  def test_transitive_sources_are_locked_and_private_to_the_importer
    consumer(include_animals: false)
    resolver.install
    rs = resolver.resolve
    assert_equal %w[animals game props], rs.packages.keys.sort
    assert_equal 2, JSON.parse(File.read(rs.lockfile)).fetch("repositories").size
    assert_includes rs.graph.manifest[:assets].map { |entry| entry[:id] }, "model:animals/mouse"
    declaration(@consumer, 'asset_set :level, includes: ["mesh:animals:body"]')
    error = assert_raises(Manyfold::Error) { resolver.resolve.graph }
    assert_match(/unknown dependency alias animals/, error.message)
  end

  def test_duplicate_alias_package_and_ambiguous_name
    write(@manifest, 'source :a, path: "assets"; source :a, path: "other"')
    assert_match(/duplicate source alias/, assert_raises(Manyfold::Error) { resolver }.message)
    consumer
    other = File.join(@root, "second-animals")
    git(@root, "clone", "--quiet", @a, other)
    File.open(@manifest, "a") { |file| file.puts "source :other, git: #{other.dump}, ref: 'main'" }
    assert_match(/duplicate canonical package identity/, assert_raises(Manyfold::Error) { resolver.install }.message)
    consumer
    declaration(@a, 'asset :mesh, :body; asset :model, :mouse; asset :model, :body')
    package_metadata(@a) { |config| config["exports"] << "model:body" }
    commit(@a)
    resolver.install
    rs = resolver.resolve
    assert_match(/ambiguous asset/, assert_raises(Manyfold::Error) { rs.graph.find("a:body", aliases: rs.aliases) }.message)
  end

  def test_missing_reference_asset_cycle_repository_cycle_and_escaping_path
    declaration(@a, 'asset :mesh, :body; asset :model, :mouse, depends_on: ["mesh:ghost"]')
    commit(@a)
    resolver.install
    assert_match(/missing asset: mesh:animals\/ghost/, assert_raises(Manyfold::Error) { resolver.resolve.graph.manifest }.message)
    resolver.override("a", @a)
    declaration(@a, 'asset :mesh, :body, depends_on: ["model:mouse"]; asset :model, :mouse, depends_on: ["mesh:body"]')
    assert_match(/dependency cycle:.*animals\/body.*animals\/mouse/, assert_raises(Manyfold::Error) { resolver.resolve.graph.manifest }.message)
    File.symlink(File.join(@b, "assets/body.obj"), File.join(@a, "assets/outside.obj"))
    declaration(@a, 'asset :mesh, :body, source: "outside.obj"; asset :model, :mouse')
    assert_match(/path escapes asset tree/, assert_raises(Manyfold::Error) { resolver.resolve.graph }.message)
    package_metadata(@a) { |config| config["dependencies"] = { "props" => { "git" => @b, "ref" => "main" } } }
    commit(@a)
    assert_match(/repository dependency cycle/, assert_raises(Manyfold::Error) { resolver.install(update: "a") }.message)
  end

  def test_override_changes_artwork_without_touching_lock
    resolver.install
    bytes = Manyfold::Bundle.cook(resolver.resolve.graph).first
    lock = File.read("#{@manifest}.lock")
    resolver.override("a", @a)
    assert_equal "locked revision", resolver.resolve.override_state(resolver.resolve.packages.fetch("animals"))
    assert_equal bytes, Manyfold::Bundle.cook(resolver.resolve(reproducible: true).graph).first
    write(File.join(@a, "assets/body.obj"), triangle(8))
    rs = resolver.resolve
    assert_equal "dirty", rs.override_state(rs.packages.fetch("animals"))
    refute_equal bytes, Manyfold::Bundle.cook(rs.graph).first
    assert_match(/non-reproducible override/, assert_raises(Manyfold::Error) { resolver.resolve(reproducible: true) }.message)
    assert_equal lock, File.read("#{@manifest}.lock")
    resolver.override("a", nil)
    assert_equal bytes, Manyfold::Bundle.cook(resolver.resolve.graph).first
  end

  def test_concurrent_installs_share_complete_revision_checkouts
    second = File.join(@root, "other_consumer")
    FileUtils.cp_r(@consumer, second)
    files = [@manifest, File.join(second, "Manyfoldfile")]
    cli = File.join(SDK, "ruby/bin/manyfold")
    processes = files.map { |file| Process.spawn(RbConfig.ruby, cli, "--manifest", file, "install") }
    processes.each do |pid|
      _, status = Process.wait2(pid)
      assert status.success?
    end
    assert_equal File.read("#{files.first}.lock"), File.read("#{files.last}.lock")
    assert_equal Manyfold::Bundle.cook(resolver.resolve.graph).first,
                 Manyfold::Bundle.cook(Manyfold::Repositories.new(files.last).resolve.graph).first
  end

  def test_cmake_offline_embedded_consumer_and_incremental_inputs
    resolver.install
    resolver.override("a", @a)
    File.rename(@b, "#{@b}-offline")
    write(File.join(@consumer, "CMakeLists.txt"), <<~CMAKE)
      cmake_minimum_required(VERSION 3.24)
      project(ManyfoldRepositoriesFixture LANGUAGES CXX)
      add_subdirectory("#{SDK}" manyfold-sdk)
      manyfold_add_library(TARGET game_assets MANIFEST Manyfoldfile)
      add_executable(fixture main.cpp)
      target_link_libraries(fixture PRIVATE game_assets)
      get_target_property(bundle game_assets MANYFOLD_BUNDLE)
      manyfold_embed(TARGET fixture INPUT "${bundle}" NAME payload PRODUCER game_assets_cook)
    CMAKE
    write(File.join(@consumer, "main.cpp"), <<~CPP)
      #include "game_assets/index.hpp"
      #include "payload.hpp"
      int main() {
        namespace assets = manyfold::generated::game_assets;
        manyfold::Bundle bundle(std::as_bytes(std::span(payload)), assets::index, assets::manifest);
        return !(bundle.resolve(assets::mesh::package_animals::id_body).bytes().size() == 96 &&
                 bundle.resolve(assets::mesh::package_props::id_body).bytes().size() == 96 &&
                 bundle.resolve(assets::texture::package_game::id_paint).bytes().size() == 12);
      }
    CPP
    build = File.join(@root, "build")
    run_cmd("cmake", "-S", @consumer, "-B", build, "-G", "Ninja", "-DMANYFOLD_BUILD_TESTS=OFF")
    run_cmd("cmake", "--build", build)
    run_cmd(File.join(build, "fixture"))
    bundle = File.join(build, "manyfold/game_assets/assets.mfdb")
    initial = File.binread(bundle)
    before = File.mtime(bundle)
    run_cmd("cmake", "--build", build)
    assert_equal before, File.mtime(bundle)
    write(File.join(@a, "assets/body.obj"), triangle(7))
    run_cmd("cmake", "--build", build)
    refute_equal initial, File.binread(bundle)
    added = File.join(@consumer, "assets/addition/asset.rb")
    write(added, 'asset :model, :temporary')
    run_cmd("cmake", "--build", build)
    before = File.mtime(bundle)
    File.rename(File.dirname(added), File.join(@consumer, "assets/renamed"))
    run_cmd("cmake", "--build", build)
    assert_operator File.mtime(bundle), :>, before
    FileUtils.remove_entry(File.join(@consumer, "assets/renamed"))
    before = File.mtime(bundle)
    run_cmd("cmake", "--build", build)
    assert_operator File.mtime(bundle), :>, before
    run_cmd(File.join(build, "fixture"))
  end

  def test_new_package_cli_and_collision
    cli = File.join(SDK, "ruby/bin/manyfold")
    path = File.join(@root, "new-package")
    run_cmd(RbConfig.ruby, cli, "new", path)
    contract = File.join(path, "ManyfoldPackage.json")
    original = File.read(contract)
    assert_equal "new_package", JSON.parse(original).fetch("id")
    assert_equal "main", git(path, "symbolic-ref", "--short", "HEAD").strip
    output, status = Open3.capture2e(RbConfig.ruby, cli, "check", chdir: path)
    assert status.success?, output
    output, status = Open3.capture2e(RbConfig.ruby, cli, "new", path)
    refute status.success?
    assert_match(/already exists/, output)
    assert_equal original, File.read(contract)
    invalid = File.join(@root, "invalid")
    _, status = Open3.capture2e(RbConfig.ruby, cli, "new", invalid, "BAD")
    refute status.success?
    refute File.exist?(invalid)
  end

  def test_generate_assets_through_cli
    cli = File.join(SDK, "ruby/bin/manyfold")
    path = File.join(@root, "generated")
    run_cmd(RbConfig.ruby, cli, "new", path)
    manifest = File.join(path, "ManyfoldPackage.json")
    commands = [%w[mesh scenery/tree], %w[texture scenery/tree], %w[model creatures/wolf],
                %w[skeleton humanoid], %w[animation idle humanoid], %w[set woodland]]
    commands.each { |args| run_cmd(RbConfig.ruby, cli, "--manifest", manifest, "generate", *args) }
    graph = Manyfold::Repositories.new(manifest).resolve.graph
    ids = graph.manifest.fetch(:assets).map { |node| node.fetch(:id) }
    assert_includes ids, "model:generated/creatures/wolf"
    assert_includes ids, "animation:generated/idle"
    assert_includes ids, "texture:generated/scenery/tree"
    original = File.binread(manifest)
    declaration = File.join(path, "assets/model/creatures/wolf/asset.rb")
    source = File.binread(declaration)
    [%w[model creatures/wolf], %w[mesh ../escape], %w[animation broken nonexistent]].each do |args|
      _, status = Open3.capture2e(RbConfig.ruby, cli, "--manifest", manifest, "generate", *args)
      refute status.success?
      assert_equal original, File.binread(manifest)
      assert_equal source, File.binread(declaration)
    end
    refute File.exist?(File.join(path, "assets/animation/broken"))
  end

  private

  def consumer(reverse: false, animal_alias: "a", include_animals: true)
    sources = ["source :local, path: 'assets', package: :game", "source :b, git: #{@b.dump}, ref: 'main'"]
    sources << "source :#{animal_alias}, git: #{@a.dump}, ref: 'main'" if include_animals
    sources.reverse! if reverse
    write(@manifest, (sources + ['select "local:level"']).join("\n") + "\n")
    declaration(@consumer, <<~DSL)
      asset :texture, :paint, source: "paint.png"
      asset_set :level, includes: ["b:tree", "texture:paint"]
    DSL
    write(File.join(@consumer, "assets/paint.png"), Manyfold::Atlas.encode(1, 1, "\x01\x02\x03\xff".b))
  end

  def resolver = Manyfold::Repositories.new(@manifest)

  def package(id, exports:, dependencies: {})
    dir = File.join(@root, id)
    run_cmd(RbConfig.ruby, File.join(SDK, "ruby/bin/manyfold"), "new", dir)
    package_metadata(dir) do |config|
      config["exports"] = exports
      config["dependencies"] = dependencies
    end
    dir
  end

  def package_metadata(dir)
    path = File.join(dir, "ManyfoldPackage.json")
    config = JSON.parse(File.read(path))
    yield config
    write(path, JSON.generate(config))
  end

  def declaration(dir, source) = write(File.join(dir, "assets/asset.rb"), source)

  def triangle(size)
    "v 0 0 0\nv #{size} 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n"
  end

  def write(path, bytes)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, bytes)
  end

  def commit(dir)
    git(dir, "add", "--all")
    git(dir, "-c", "user.email=test@example.invalid", "-c", "user.name=Manyfold", "commit", "--quiet", "-m", "Fixture")
    git(dir, "rev-parse", "HEAD").strip
  end

  def git(dir, *args) = run_cmd("git", "-C", dir, *args)

  def run_cmd(*args)
    output, status = Open3.capture2e(*args)
    assert status.success?, "#{args.join(' ')} failed:\n#{output}"
    output
  end
end
