# frozen_string_literal: true
require "fileutils"
require "json"
require "open3"
require "tempfile"
require_relative "atlas"
require_relative "repositories"

module Manyfold
  module Scaffold
    # Generate real, cookable starter assets rather than dangling source paths.
    def self.generate(manifest, kind, name, rig: nil)
      raise Error, "generate requires a standalone package" unless File.basename(manifest) == Repositories::CONTRACT
      raise Error, "invalid asset name: #{name}" unless Graph::NAME.match?(name)
      raise Error, "unsupported generator: #{kind}" unless %w[mesh texture model skeleton animation set].include?(kind)
      if %w[skeleton animation].include?(kind)
        Animation.id(name.to_sym, kind)
      end
      raise Error, "animation requires a rig name" if kind == "animation" && !rig
      raise Error, "unexpected rig argument" if kind != "animation" && rig
      manifest = File.realpath(manifest)
      root = File.dirname(manifest)
      config = JSON.parse(File.read(manifest))
      assets = Manyfold.relative_path(root, root, config.fetch("assets"))
      raise Error, "asset root is not a directory" unless File.directory?(assets)
      type = kind == "skeleton" ? "rig" : kind
      id = "#{type}:#{name}"
      graph = Repositories.new(manifest).resolve.graph
      existing = graph.asset_ids
      raise Error, "duplicate asset: #{id}" if existing.include?("#{type}:#{config.fetch('id')}/#{name}")
      # Type-separated directories permit mesh and texture to share an identity.
      parent = assets
      segments = [type, *name.split("/")]
      segments[0...-1].each do |segment|
        parent = File.join(parent, segment)
        if File.exist?(parent) || File.symlink?(parent)
          raise Error, "unsafe generator directory: #{parent}" if File.symlink?(parent) || !File.directory?(parent)
        end
      end
      dir = File.join(assets, *segments)
      raise Error, "destination already exists: #{dir}" if File.exist?(dir) || File.symlink?(dir)
      files = {}
      declaration = case kind
                    when "mesh"
                      files["mesh.obj"] = "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n"
                      "asset :mesh, #{name.dump}, source: 'mesh.obj'"
                    when "texture"
                      files["texture.png"] = Atlas.encode(1, 1, [255, 255, 255, 255].pack("C*"))
                      "asset :texture, #{name.dump}, source: 'texture.png'"
                    when "model"
                      files["mesh.obj"] = "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n"
                      raise Error, "duplicate starter mesh: #{name}" if existing.include?("mesh:#{config.fetch('id')}/#{name}")
                      "asset :mesh, #{name.dump}, source: 'mesh.obj'\nmodel #{name.dump} do\n  part :body, mesh: #{name.dump}\nend"
                    when "skeleton"
                      "skeleton #{name.to_sym.inspect} do\n  bone :root\nend"
                    when "animation"
                      "animation #{name.to_sym.inspect}, rig: #{rig.dump}, duration: 1000 do\nend"
                    when "set"
                      "asset_set #{name.dump}, includes: []"
                    end
      files["asset.rb"] = "# frozen_string_literal: true\n#{declaration}\n"
      original = File.binread(manifest)
      FileUtils.mkdir_p(File.dirname(dir))
      Dir.mkdir(dir)
      begin
        files.each { |filename, bytes| File.binwrite(File.join(dir, filename), bytes) }
        config.fetch("exports") << id
        config["exports"].sort!
        replace_manifest(manifest, JSON.pretty_generate(config) + "\n")
        Repositories.new(manifest).resolve.graph.manifest
      rescue StandardError
        FileUtils.remove_entry(dir)
        replace_manifest(manifest, original)
        raise
      end
      dir
    end

    def self.depend(manifest, name, url, ref)
      raise Error, "depend requires a standalone package" unless File.basename(manifest) == Repositories::CONTRACT
      raise Error, "invalid dependency alias: #{name}" unless Repositories::TOKEN.match?(name)
      spec = Repositories.git_source(url, ref)
      unless url.include?(":") || url.start_with?("/")
        raise Error, "repository dependencies require absolute Git URLs"
      end
      config = JSON.parse(File.read(manifest))
      dependencies = config.fetch("dependencies", {})
      if dependencies.key?(name) && dependencies[name] != spec
        raise Error, "dependency alias already declared: #{name}"
      end
      config["dependencies"] = dependencies.merge(name => spec).sort.to_h
      replace_manifest(manifest, JSON.pretty_generate(config) + "\n")
    end

    def self.replace_manifest(path, bytes)
      Tempfile.create([".manyfold", ".json"], File.dirname(path)) do |file|
        file.binmode
        file.chmod(File.stat(path).mode & 0o777)
        file.write(bytes)
        file.close
        File.rename(file.path, path)
      end
    end

    def self.create(path, id: nil)
      root = File.expand_path(path)
      id ||= File.basename(root).tr("-", "_")
      raise Error, "invalid package identity: #{id}" unless Repositories::TOKEN.match?(id)
      raise Error, "destination already exists: #{root}" if File.exist?(root) || File.symlink?(root)
      Dir.mkdir(root)
      begin
        output, status = Open3.capture2e("git", "-C", root, "init", "--quiet", "-b", "main")
        raise Error, "git init failed: #{output}" unless status.success?
        FileUtils.mkdir_p(File.join(root, "assets"))
        files = {
          Repositories::CONTRACT => JSON.pretty_generate(version: 1, id: id, assets: "assets",
            exports: [], dependencies: {}, license: "LICENSE.md", provenance: "PROVENANCE.md") + "\n",
          "assets/asset.rb" => "# frozen_string_literal: true\n# Declare package assets here or in nested asset.rb files.\n",
          "README.md" => "# #{id}\n\nRun `manyfold check` to validate the package.\n",
          "LICENSE.md" => "# License\n\nNo license has been selected. Specify applicable terms before publishing.\n",
          "PROVENANCE.md" => "# Artwork provenance\n\nRecord the source, author, license and review status of each asset.\n",
          ".gitignore" => "/build/\n/gallery/\n/Manyfoldfile.local.json\n/Manyfoldfile.lock.guard\n"
        }
        files.each { |name, content| File.write(File.join(root, name), content) }
      rescue StandardError
        FileUtils.remove_entry(root)
        raise
      end
      root
    end
  end
end
