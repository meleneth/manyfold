# frozen_string_literal: true
require "json"
require "pathname"
require_relative "manyfold/mesh"
require_relative "manyfold/animation"

module Manyfold
  class Error < StandardError; end

  def self.relative_path(root, directory, relative)
    raise Error, "path must be relative: #{relative}" if Pathname.new(relative).absolute?
    path = File.realpath(File.join(directory, relative))
    unless path == root || path.start_with?(root + File::SEPARATOR)
      raise Error, "path escapes asset tree: #{relative}"
    end
    path
  rescue Errno::ENOENT, Errno::ENOTDIR
    raise Error, "missing source: #{relative}"
  end

  class Graph
    KIND = /\A[a-z][a-z0-9_]*\z/
    NAME = /\A[a-z0-9_]+(?:\/[a-z0-9_]+)*\z/
    ID = /\A[a-z][a-z0-9_]*:[a-z0-9_]+(?:\/[a-z0-9_]+)*\z/

    attr_reader :sources, :rigs, :clips, :models, :skeletons, :model_locations

    def initialize
      @nodes, @sources, @rigs, @clips, @models, @skeletons, @pending_clips = {}, {}, {}, {}, {}, {}, {}
      @exports, @clip_rigs, @clip_names, @pending_dependencies = {}, {}, {}, {}
      @model_locations = {}
    end

    def asset(kind, name, depends_on: [], source: nil)
      kind, name = kind.to_s, name.to_s
      raise Error, "invalid asset ID: #{kind}:#{name}" unless KIND.match?(kind) && NAME.match?(name)
      id = canonical(kind, name, @package)
      raise Error, "duplicate asset: #{id}" if @nodes.key?(id)
      @nodes[id] = []
      @pending_dependencies[id] = [depends_on, @package, @aliases || {}] unless depends_on.empty?
      @sources[id] = resolve_source(source) if source
      id
    end

    def asset_tree(kind, directory, extension:)
      root = Manyfold.relative_path(@root, @directory, directory)
      Dir.glob(File.join(root, "**", "*#{extension}")).sort.map do |path|
        relative = Pathname.new(path).relative_path_from(Pathname.new(@directory)).to_s
        name = path.delete_prefix(root + "/").delete_suffix(extension)
        asset(kind, name, source: relative)
        "#{kind}:#{name}"
      end
    end

    def asset_set(name, includes: [])
      asset(:set, name, depends_on: includes)
    end

    def skeleton(name, &block)
      name = name.to_sym
      Animation.id(name, "skeleton")
      definition = Animation::Skeleton.new(name, &block)
      id = asset(:rig, name)
      @skeletons[id] = definition
      @rigs[id] = [name, definition.joints, definition.sockets]
    end

    def animation(name, rig:, role: nil, **settings, &block)
      name = name.to_sym
      Animation.id(name, "animation")
      Animation.id(role, "animation role") if role
      rig_reference = rig.to_s.include?(":") ? rig : "rig:#{rig}"
      rig_id = resolve(rig_reference, package: @package, aliases: @aliases || {}, kind: :rig)
      id = asset(:animation, name)
      @pending_clips[id] = [name, role, rig_id, @package&.id, settings, block]
    end

    def model(name, &block)
      definition = Model.new
      definition.instance_eval(&block)
      refs = {}
      rig = definition.rig
      refs[:rig] = resolve(rig, package: @package, aliases: @aliases || {}, kind: :rig) if rig
      parts = definition.parts.map do |part, fields|
        part_refs = {}
        %i[mesh texture].each do |kind|
          next unless fields[kind]
          part_refs[kind] = resolve(fields.fetch(kind), package: @package, aliases: @aliases || {}, kind: kind)
        end
        [part, fields.merge(part_refs)]
      end
      deps = [refs[:rig], *parts.flat_map { |_, fields| fields.values_at(:mesh, :texture) }].compact
      id = asset(:model, name)
      @nodes[id] = deps.uniq.sort
      @models[id] = { rig: refs[:rig], parts: parts }
      @model_locations[id] = definition.locations.transform_values do |path, line|
        { path: path, line: line }
      end
    end

    class Model
      attr_reader :rig, :parts, :locations
      def initialize
        @parts = {}
        @locations = {}
      end

      def skeleton(reference)
        raise Error, "duplicate model skeleton" if @rig
        @rig = reference
      end

      def part(name, **fields)
        raise Error, "duplicate model part: #{name}" if parts.key?(name)
        parts[name] = fields
        location = caller_locations(1, 1).first
        @locations[name] = [location.absolute_path || location.path, location.lineno]
      end
    end

    def evaluate(path, root, package: nil, aliases: {})
      @directory, @root, @package, @aliases = File.dirname(path), root, package, aliases
      instance_eval(File.read(path), path, 1)
    ensure
      @directory = @root = @package = @aliases = nil
    end

    def load_package(package, aliases, packages)
      @exports = packages.transform_values(&:exports)
      load_declarations(package.assets, package: package, aliases: aliases)
      package.exports&.each do |id|
        kind, name = id.split(":", 2)
        require_node(canonical(kind, name, package))
      end
    end

    def load_declarations(root, package: nil, aliases: {})
      Dir.glob(File.join(root, "**", "asset.rb")).sort.each do |path|
        safe = Manyfold.relative_path(root, root, path.delete_prefix(root + "/"))
        raise Error, "invalid asset declaration: #{path}" unless File.file?(safe)
        evaluate(path, package&.root || root, package: package, aliases: aliases)
      end
    end

    def finish
      @pending_dependencies.each do |id, (references, package, aliases)|
        @nodes[id] = references.map { |reference| resolve(reference, package: package, aliases: aliases) }.uniq.sort
      end
      @pending_dependencies.clear
      @pending_clips.sort.each do |id, (name, role, rig_id, owner, settings, block)|
        rig = @skeletons.fetch(rig_id) { raise Error, "#{id}: unknown rig #{rig_id}" }
        @clip_names[id] = name
        @clips[id] = [Animation::Clip.new(name, @rigs.fetch(rig_id).first, rig, **settings, &block), role]
        # A rig includes its own clips. An exported clip can also be selected
        # directly, including a clip authored for an imported rig.
        if (owner && rig_id.start_with?("rig:#{owner}/")) || (!owner && !rig_id.include?("/"))
          @nodes.fetch(rig_id) << id
        else
          @nodes.fetch(id) << rig_id
        end
      end
      @pending_clips.each { |id, (_, _, rig, *)| @clip_rigs[id] = rig }
      @pending_clips.clear
      @models.each do |id, model|
        next unless model[:rig]
        rig = @skeletons.fetch(model[:rig]) { raise Error, "#{id}: missing rig #{model[:rig]}" }
        model[:parts].each do |name, fields|
          joint = fields[:attach_to]
          unless rig.joints.key?(joint) || rig.sockets.key?(joint)
            raise Error, "#{id}/#{name}: unknown rig joint or socket #{joint.inspect}"
          end
        end
      end
      self
    end

    def clip_identity(id)
      [@clip_rigs.fetch(id), @clip_names.fetch(id)]
    end

    def clips_for(rig, selected = @nodes.keys)
      @clips.each_with_object({}) do |(id, clip), clips|
        next unless selected.include?(id) && @clip_rigs[id] == rig
        name = @clip_names.fetch(id)
        raise Error, "#{rig}: duplicate compiled clip name #{name}" if clips.key?(name)
        clips[name] = clip
      end
    end

    def resolve(reference, package: nil, aliases: {}, kind: nil)
      text = reference.to_s
      segments = text.split(":", -1)
      name = segments.pop
      prefixes = segments
      if prefixes.empty? && kind
        prefixes = [kind.to_s]
      elsif prefixes.length == 1 && aliases.key?(prefixes.first) && (!kind || kind.to_s != prefixes.first)
        aliases_for_name = prefixes.first
        if kind
          prefixes = [kind.to_s, aliases_for_name]
        else
          matches = exported_matches(aliases.fetch(aliases_for_name), name)
          raise Error, "missing asset: #{text}" if matches.empty?
          raise Error, "ambiguous asset: #{text} (#{matches.join(', ')})" if matches.size > 1
          return matches.first
        end
      end
      type, namespace = prefixes
      unless prefixes.length.between?(1, 2) && KIND.match?(type) && NAME.match?(name.to_s) &&
             (!kind || kind.to_s == type)
        raise Error, "invalid asset reference: #{text}"
      end
      return canonical(type, name, package) unless namespace
      owner = aliases.fetch(namespace) { raise Error, "unknown dependency alias #{namespace} in #{text}" }
      exports = @exports.fetch(owner)
      if exports && !exports.include?("#{type}:#{name}")
        raise Error, "asset is not exported: #{text} (#{owner})"
      end
      "#{type}:#{owner}/#{name}"
    end

    def find(reference, aliases:, kind: nil)
      id = resolve(reference, aliases: aliases, kind: kind)
      require_node(id)
      id
    end

    def select(references, aliases)
      @selection = references.map { |reference| find(reference, aliases: aliases) }
    end

    def closure(*ids)
      finish
      ordered = order(ids)
      order(ids + ordered.filter_map { |id| @clip_rigs[id] })
    end

    def manifest
      finish
      order(@nodes.keys)
      ordered = closure(*(@selection || @nodes.keys))
      closures = ordered.grep(/\Aset:/).to_h do |id|
        [id, closure(id).reject { |entry| entry.start_with?("set:") }]
      end
      assets = ordered.map do |id|
        node = { id: id, depends_on: @nodes.fetch(id).sort }
        node[:model] = @models.fetch(id) if @models.key?(id)
        node
      end
      { version: 1, assets: assets, asset_sets: closures }
    end

    private

    def require_node(id)
      raise Error, "missing asset: #{id}" unless @nodes.key?(id)
    end

    def order(roots)
      done = {}
      active = []
      ordered = []
      visit = lambda do |id|
        raise Error, "dependency cycle: #{(active + [id]).join(' -> ')}" if active.include?(id)
        raise Error, "missing asset: #{id} (#{active.join(' -> ')})" unless @nodes.key?(id)
        return if done[id]
        active << id
        @nodes.fetch(id).sort.each { |dependency| visit.call(dependency) }
        active.pop
        done[id] = true
        ordered << id
      end
      roots.sort.each { |id| visit.call(id) }
      ordered
    end

    def exported_matches(owner, name)
      exports = @exports.fetch(owner)
      if exports
        exports.filter_map do |id|
          kind, local = id.split(":", 2)
          "#{kind}:#{owner}/#{local}" if local == name
        end.sort
      else
        @nodes.keys.grep(/\A[a-z][a-z0-9_]*:#{Regexp.escape(owner)}\/#{Regexp.escape(name.to_s)}\z/).sort
      end
    end

    def canonical(kind, name, package)
      "#{kind}:#{package ? "#{package.id}/" : ""}#{name}"
    end

    def resolve_source(source)
      raise Error, "source requires an asset directory" unless @directory
      path = Manyfold.relative_path(@root, @directory, source)
      raise Error, "invalid source file: #{source}" unless File.file?(path)
      path
    end
  end

  def self.load_directory(directory)
    graph = Graph.new
    graph.load_declarations(File.realpath(directory))
    graph.finish
  end
end
