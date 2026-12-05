# frozen_string_literal: true
require "json"
require "pathname"
require_relative "manyfold/mesh"
require_relative "manyfold/animation"

module Manyfold
  class Error < StandardError; end

  class Graph
    ID = /\A[a-z][a-z0-9_]*:[a-z][a-z0-9_]*\z/
    def initialize
      @nodes = {}
      @sources = {}
      @rigs = {}
      @clips = {}
    end

    def asset(kind, name, depends_on: [], source: nil)
      id = "#{kind}:#{name}"
      raise Error, "invalid asset ID: #{id}" unless ID.match?(id)
      raise Error, "duplicate asset: #{id}" if @nodes.key?(id)
      deps = depends_on.map(&:to_s).uniq.sort
      @nodes[id] = deps.freeze
      @sources[id] = resolve_source(source) if source
    end

    attr_reader :sources, :rigs, :clips

    def skeleton(name, &block)
      Animation.id(name, "skeleton")
      definition = Animation::Skeleton.new(name, &block)
      asset(:rig, name)
      @rigs[name] = [name, definition.joints, definition.sockets]
      (@skeletons ||= {})[name] = definition
    end

    def animation(name, rig:, role: nil, **settings, &block)
      Animation.id(name, "animation")
      Animation.id(role, "animation role") if role
      definition = (@skeletons || {}).fetch(rig) { raise Error, "unknown rig: #{rig}" }
      raise Error, "duplicate animation: #{name}" if @clips.key?(name)
      @clips[name] = [Animation::Clip.new(name, rig, definition, **settings, &block), role]
    end


    def evaluate(path, root)
      @directory = File.dirname(path)
      @root = root
      instance_eval(File.read(path), path, 1)
    ensure
      @directory = @root = nil
    end

    def resolve_source(source)
      raise Error, "source requires an asset directory" unless @directory
      raise Error, "source must be relative" if Pathname.new(source).absolute?
      path = File.realpath(File.join(@directory, source))
      raise Error, "source escapes asset tree: #{source}" unless path.start_with?(@root + File::SEPARATOR) && File.file?(path)
      path
    rescue Errno::ENOENT, Errno::ENOTDIR
      raise Error, "missing source: #{source}"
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
    directory = File.realpath(directory)
    graph = Graph.new
    Dir.glob(File.join(directory, "**", "asset.rb")).sort.each do |path|
      graph.evaluate(path, directory)
    end
    graph
  end
end
