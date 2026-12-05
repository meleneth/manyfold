# frozen_string_literal: true
require "json"
require_relative "manyfold/mesh"
require_relative "manyfold/animation"

module Manyfold
  class Error < StandardError; end

  class Graph
    ID = /\A[a-z][a-z0-9_]*:[a-z][a-z0-9_]*\z/
    def initialize
      @nodes = {}
    end

    def asset(kind, name, depends_on: [])
      id = "#{kind}:#{name}"
      raise Error, "invalid asset ID: #{id}" unless ID.match?(id)
      raise Error, "duplicate asset: #{id}" if @nodes.key?(id)
      deps = depends_on.map(&:to_s).uniq.sort
      @nodes[id] = deps.freeze
    end

    def asset_set(name, includes: [])
      asset(:set, name, depends_on: includes)
    end

    def manifest
      visiting = {}
      ordered = []
      visit = lambda do |id|
        raise Error, "missing asset: #{id}" unless @nodes.key?(id)
        raise Error, "dependency cycle at #{id}" if visiting[id] == :active
        return if visiting[id] == :done
        visiting[id] = :active
        @nodes.fetch(id).each { |dep| visit.call(dep) }
        visiting[id] = :done
        ordered << { id: id, depends_on: @nodes.fetch(id) }
      end
      @nodes.keys.sort.each { |id| visit.call(id) }
      closures = @nodes.keys.grep(/\Aset:/).sort.to_h do |id|
        seen = {}
        collect = lambda do |node|
          return if seen[node]
          seen[node] = true
          @nodes.fetch(node).each { |dep| collect.call(dep) }
        end
        collect.call(id)
        [id, ordered.filter_map { |node| node[:id] if seen[node[:id]] && !node[:id].start_with?("set:") }]
      end
      { version: 1, assets: ordered, asset_sets: closures }
    end
  end

  def self.load_directory(directory)
    graph = Graph.new
    Dir.glob(File.join(directory, "**", "asset.rb")).sort.each do |path|
      graph.instance_eval(File.read(path), path, 1)
    end
    graph
  end
end
