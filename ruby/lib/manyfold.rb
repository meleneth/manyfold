# frozen_string_literal: true
require "json"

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
      { version: 1, assets: ordered }
    end
  end

  def self.load_directory(directory)
    graph = Graph.new
    Dir.glob(File.join(directory, "**", "*.rb")).sort.each do |path|
      graph.instance_eval(File.read(path), path, 1)
    end
    graph
  end
end
