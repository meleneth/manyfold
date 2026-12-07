# frozen_string_literal: true
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require "rubygems"

class PackagingTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def run_command(*args, cwd:, env: {})
    output, status = Open3.capture2e(env, *args, chdir: cwd)
    assert status.success?, output
    output
  end

  def test_installed_wrappers_and_gallery
    Dir.mktmpdir("manyfold-package") do |dir|
      gem_path = File.join(dir, "manyfold.gem")
      home = File.join(dir, "gems")
      bin = File.join(dir, "bin")
      env = {
        "GEM_HOME" => home,
        "GEM_PATH" => ([home] + Gem.path).uniq.join(File::PATH_SEPARATOR),
        "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil
      }
      run_command(RbConfig.ruby, "-S", "gem", "build", "manyfold.gemspec",
                  "--output", gem_path, cwd: ROOT, env: env)
      run_command(RbConfig.ruby, "-S", "gem", "install", "--local", "--no-document",
                  "--bindir", bin, gem_path, cwd: dir, env: env)
      %w[manyfold manyfold-atlas manyfold-index].each do |name|
        assert File.executable?(File.join(bin, name)), name
      end
      cli = File.join(bin, "manyfold")
      run_command(cli, "new", "demo", cwd: dir, env: env)
      project = File.join(dir, "demo")
      run_command(cli, "generate", "model", "wolf", cwd: project, env: env)
      run_command(cli, "generate", "skeleton", "wolf_rig", cwd: project, env: env)
      run_command(cli, "gallery", "--build-only", cwd: project, env: env)
      gallery = File.join(project, "gallery")
      %w[index.html gallery.js gallery.css catalog.json].each do |name|
        assert File.file?(File.join(gallery, name)), name
      end
      catalog = JSON.parse(File.read(File.join(gallery, "catalog.json")))
      assert_includes catalog.fetch("assets").map { |asset| asset.fetch("id") }, "model:demo/wolf"
      assert File.file?(File.join(gallery, catalog.fetch("bundle")))
      rig = catalog.fetch("assets").find { |asset| asset.fetch("id") == "rig:demo/wolf_rig" }
      assert_equal "ozz_rig_v1", rig.fetch("artifact").fetch("format")
    end
  end
end
