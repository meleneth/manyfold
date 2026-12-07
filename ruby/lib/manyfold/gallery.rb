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
      graph = repositories.graph
      bundle, cooked = Bundle.cook(graph, animation_compiler: animation_compiler)
      selected = cooked.fetch(:assets).map { |node| node.fetch(:id) }
      rigs = graph.rigs.select { |id, _| selected.include?(id) }.transform_values do |family, joints, sockets|
        { joints: joints, sockets: sockets }
      end
      rigs.each do |id, rig|
        rig[:clips] = graph.clips_for(id, selected).map do |name, (clip, role)|
          { name: name, role: role, duration: clip.duration, loop: clip.loop, rate: clip.rate,
            additive: clip.additive?, mask: clip.mask,
            channels: rig[:joints].transform_keys(&:to_s).to_h do |joint, (_, rest)|
              [joint, clip.channels(joint.to_sym, rest)]
            end }
        end
      end
      packages = repositories.packages.sort.map do |id, package|
        { id: id, revision: package.revision, override: repositories.override_state(package),
          exports: package.exports }
      end
      assets = cooked.fetch(:assets).map do |node|
        kind, qualified = node.fetch(:id).split(":", 2)
        package, name = qualified.split("/", 2)
        entry = node.merge(kind: kind, package: package, name: name)
        if kind == "animation"
          rig_id, clip_name = graph.clip_identity(node.fetch(:id))
          entry[:animation] = { rig: rig_id, clip: clip_name }
        end
        if kind == "model"
          owner = repositories.packages.fetch(package)
          entry[:part_sources] = graph.model_locations.fetch(node.fetch(:id), {}).transform_values do |location|
            path = location.fetch(:path)
            relative = path.start_with?(owner.root + File::SEPARATOR) ? path.delete_prefix(owner.root + File::SEPARATOR) : nil
            { path: relative, line: location.fetch(:line), editable: !!relative && (owner.revision.nil? || owner.override),
              digest: relative && Digest::SHA256.file(path).hexdigest }
          end
        end
        entry
      end
      digest = Digest::SHA256.hexdigest(bundle)
      catalog = { version: 1, bundle: "bundles/#{digest}.mfdb", packages: packages,
                  aliases: repositories.aliases.sort.to_h, assets: assets, rigs: rigs }
      root = File.expand_path(output)
      FileUtils.mkdir_p(File.join(root, "bundles"))
      publish(File.join(root, catalog.fetch(:bundle)), bundle)
      %w[index.html gallery.js gallery.css renderer.js pose.js inspector.js].each do |name|
        publish(File.join(root, name), File.binread(File.join(__dir__, "gallery", name)))
      end
      # Commit pointer last; old content-addressed bundles remain readable.
      publish(File.join(root, "catalog.json"), JSON.pretty_generate(catalog) + "\n")
      catalog
    end
  end
end
