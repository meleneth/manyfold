# frozen_string_literal: true
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require "digest"

class GalleryTest < Minitest::Test
  CLI = File.expand_path("../ruby/bin/manyfold", __dir__)

  def run_cli(*args, cwd:)
    output, status = Open3.capture2e(RbConfig.ruby, CLI, *args, chdir: cwd)
    assert status.success?, output
  end

  def test_cli_generated_package_and_atomic_catalog
    Dir.mktmpdir("manyfold-gallery") do |root|
      run_cli("new", "demo", cwd: root)
      project = File.join(root, "demo")
      run_cli("generate", "model", "wolf", cwd: project)
      run_cli("generate", "texture", "paint", cwd: project)
      run_cli("gallery", "--build-only", cwd: project)
      gallery = File.join(project, "gallery")
      catalog_path = File.join(gallery, "catalog.json")
      original = File.binread(catalog_path)
      catalog = JSON.parse(original)
      assert_equal ["demo"], catalog.fetch("packages").map { |pkg| pkg.fetch("id") }
      assert_includes catalog.fetch("assets").map { |asset| asset.fetch("id") }, "model:demo/wolf"
      model = catalog.fetch("assets").find { |asset| asset.fetch("id") == "model:demo/wolf" }
      assert_equal "assets/model/wolf/asset.rb", model.fetch("part_sources").fetch("body").fetch("path")
      bundle = File.binread(File.join(gallery, catalog.fetch("bundle")))
      assert_equal "MFDB", bundle[0, 4]
      assert_equal Digest::SHA256.hexdigest(bundle), File.basename(catalog.fetch("bundle"), ".mfdb")
      %w[index.html gallery.js gallery.css renderer.js pose.js inspector.js].each { |name| assert File.file?(File.join(gallery, name)) }
      before = File.mtime(catalog_path)
      run_cli("gallery", "--build-only", cwd: project)
      assert_equal before, File.mtime(catalog_path)
      run_cli("generate", "mesh", "extra", cwd: project)
      run_cli("gallery", "--build-only", cwd: project)
      refute_equal original, File.binread(catalog_path)
      assert File.file?(File.join(gallery, catalog.fetch("bundle")))
      current = File.binread(catalog_path)
      File.write(File.join(project, "assets/mesh/extra/mesh.obj"), "invalid")
      File.write(File.join(project, "assets/asset.rb"), "asset :mesh, :missing, source: 'missing.obj'")
      _, status = Open3.capture2e(RbConfig.ruby, CLI, "gallery", "--build-only", chdir: project)
      refute status.success?
      assert_equal current, File.binread(catalog_path)
    end
  end
end
