# frozen_string_literal: true
require "digest"
require_relative "../manyfold"
require_relative "atlas"

module Manyfold
  # Fixed-output development bundle. No dependency on the executable or GPU.
  # Header: MFDB, version (u32 LE), manifest size (u64 LE).
  # Payload offsets in the manifest are relative to the payload start.
  module Bundle
    module_function

    def cook(graph)
      manifest = graph.manifest
      payload = "".b
      locations = {}
      manifest[:assets].each do |node|
        id = node.fetch(:id)
        source = graph.sources[id]
        next unless source
        kind = id.split(":", 2).first
        bytes, format = case kind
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
