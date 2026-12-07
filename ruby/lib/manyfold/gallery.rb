# frozen_string_literal: true
require "digest"
require "fileutils"
require "tempfile"
require_relative "bundle"
require_relative "repositories"

module Manyfold
  module Gallery
    module_function

    def publish(path, bytes)
      return if File.file?(path) && File.binread(path) == bytes.b
      Tempfile.create([".gallery", ".tmp"], File.dirname(path)) do |file|
        file.binmode
        file.write(bytes)
        file.chmod(0o644)
        file.close
        File.rename(file.path, path)
      end
    end

    def build(repositories, output, animation_compiler: nil)
      bundle, cooked = Bundle.cook(repositories.graph, animation_compiler: animation_compiler)
      packages = repositories.packages.sort.map do |id, package|
        { id: id, revision: package.revision, override: repositories.override_state(package),
          exports: package.exports }
      end
      assets = cooked.fetch(:assets).map do |node|
        kind, qualified = node.fetch(:id).split(":", 2)
        package, name = qualified.split("/", 2)
        node.merge(kind: kind, package: package, name: name)
      end
      digest = Digest::SHA256.hexdigest(bundle)
      catalog = { version: 1, bundle: "bundles/#{digest}.mfdb", packages: packages,
                  aliases: repositories.aliases.sort.to_h, assets: assets }
      root = File.expand_path(output)
      FileUtils.mkdir_p(File.join(root, "bundles"))
      publish(File.join(root, catalog.fetch(:bundle)), bundle)
      %w[index.html gallery.js gallery.css renderer.js].each do |name|
        publish(File.join(root, name), File.binread(File.join(__dir__, "gallery", name)))
      end
      # Commit pointer last; old content-addressed bundles remain readable.
      publish(File.join(root, "catalog.json"), JSON.pretty_generate(catalog) + "\n")
      catalog
    end
  end
end
