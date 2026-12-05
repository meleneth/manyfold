# frozen_string_literal: true
require "json"
module Manyfold
  module IndexWriter
    module_function
    def generate(manifest, namespace)
      raise ArgumentError, "invalid index namespace" unless /\A[a-z][a-z0-9_]*\z/.match?(namespace)
      entries = manifest.fetch(:assets).select { |node| node[:artifact] }
      json = JSON.generate(manifest)
      lines = ["#pragma once", "#include <array>", '#include "manyfold/bundle.hpp"', "namespace manyfold::generated::#{namespace} {"]
      lines << "inline constexpr std::string_view manifest = #{json.dump};"
      lines << "inline constexpr std::array<manyfold::Entry, #{entries.size}> index{{"
      entries.each do |node|
        a = node.fetch(:artifact)
        lines << "  {#{node.fetch(:id).dump}, manyfold::Format::#{a.fetch(:format)}, #{a.fetch(:offset)}ULL, #{a.fetch(:size)}ULL},"
      end
      lines << "}};"
      entries.group_by { |n| n[:id].split(":").first }.sort.each do |kind, nodes|
        lines << "namespace #{kind} {"
        nodes.each do |node|
          name = node[:id].split(":").last
          lines << "inline constexpr manyfold::AssetId<manyfold::Format::#{node[:artifact][:format]}> id_#{name}{#{node[:id].dump}};"
        end
        lines << "}"
      end
      lines << "}"
      lines.join("\n") + "\n"
    end
  end
end
