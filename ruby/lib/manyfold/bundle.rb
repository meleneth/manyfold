# frozen_string_literal: true
require "digest"
require "tmpdir"
require_relative "rig_writer"
require_relative "../manyfold"
require_relative "atlas"

module Manyfold
  # Fixed-output development bundle. No dependency on the executable or GPU.
  # Header: MFDB, version (u32 LE), manifest size (u64 LE).
  # Payload offsets in the manifest are relative to the payload start.
  module Bundle
    module_function

    def compile_rig(graph, name, compiler)
      Dir.mktmpdir("manyfold-rig") do |dir|
        input = File.join(dir, "rig.txt")
        output = File.join(dir, "rig.ozz")
        File.write(input, RigWriter.generate_rigs({name => graph.rigs.fetch(name)}, graph.clips))
        raise Error, "animation compiler failed for #{name}" unless system(compiler, input, output)
        File.binread(output)
      end
    end

    def cook(graph, animation_compiler: nil)
      manifest = graph.manifest
      payload = "".b
      locations = {}
      manifest[:assets].each do |node|
        id = node.fetch(:id)
        source = graph.sources[id]
        rig_name = id.start_with?('rig:') ? id.delete_prefix('rig:').to_sym : nil
        rig = graph.rigs[rig_name]
        next unless source || rig
        kind = id.split(":", 2).first
        bytes, format = case kind
                        when "rig"
                          raise Error, "rig requires native animation compiler" unless animation_compiler
                          [compile_rig(graph, rig_name, animation_compiler), "ozz_rig_v1"]
                        when "mesh"
                          raise Error, "expected OBJ: #{source}" unless File.extname(source) == ".obj"
                          mesh = MeshCompiler.new(File.dirname(source)).read(File.basename(source, ".obj"))
                          [mesh.flatten.pack("e*"), "mesh_f32le_p3_uv2_n3"]
                        when "texture"
                          raise Error, "expected PNG: #{source}" unless File.extname(source) == ".png"
                          w, h, pixels = Atlas.decode(File.binread(source))
                          [[w, h].pack("V2") + pixels, "rgba8"]
                        else
                          raise Error, "no source compiler for #{id}"
                        end
        digest = Digest::SHA256.hexdigest(bytes)
        key = [format, digest]
        offset = locations.fetch(key) do
          locations[key] = payload.bytesize
          payload << bytes
          locations[key]
        end
        node[:artifact] = { format: format, sha256: digest, offset: offset, size: bytes.bytesize }
      end
      json = JSON.generate(manifest).b
      ["MFDB".b + [1, json.bytesize].pack("VQ<") + json + payload, manifest]
    end
  end
end
