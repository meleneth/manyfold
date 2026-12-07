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
      @model_locations, @pending_models = {}, {}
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

    def skeleton(name, family: name, &block)
      name = name.to_sym
      Animation.id(name, "skeleton")
      definition = Animation::Skeleton.new(name, &block)
      id = asset(:rig, name)
      @skeletons[id] = definition
      @rigs[id] = [Animation.id(family.to_sym, "rig family"), definition.joints, definition.sockets]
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

    def model(name, require_mesh: false, require_texture: false, animations: [], &block)
      id = asset(:model, name)
      definition = Model.new
      definition.instance_eval(&block)
      @pending_models[id] = [definition, @package, @aliases || {}, require_mesh, require_texture, animations]
      id
    end

    def configure_model(name, &block)
      id = canonical("model", name, @package)
      definition, = @pending_models.fetch(id) { raise Error, "unknown model: #{id}" }
      definition.instance_eval(&block)
    end

    class Model
      attr_reader :rig, :entries, :transforms

      def initialize
        @entries, @transforms = [], []
      end

      def skeleton(reference)
        raise Error, "duplicate model skeleton" if @rig
        @rig = reference
      end

      def part(name, **fields)
        location = caller_locations(1, 1).first
        @entries << [:part, name, fields, { path: location.absolute_path || location.path, line: location.lineno }]
      end

      # The optional block returns field overrides per imported part.
      def include_model(reference, prefix: nil, &block)
        @entries << [:model, reference, prefix, block]
      end

      # Apply fields after composition. Return a hash of changed fields.
      def map_parts(&block)
        @transforms << block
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
      @pending_models.each_key { |id| finish_model(id, []) }
      @pending_models.clear
      @models.each do |id, model|
        rig_id = model[:rig]
        rig = @skeletons.fetch(rig_id) { raise Error, "#{id}: missing rig #{rig_id}" } if rig_id
        model[:parts].each do |name, fields|
          joint = fields[:attach_to]
          where = "#{id}/#{name}"
          if rig
            unless rig.joints.key?(joint) || rig.sockets.key?(joint)
              raise Error, "#{where}: unknown rig joint or socket #{joint.inspect}"
            end
          elsif joint || fields.key?(:offset) || fields[:space] == :socket
            raise Error, "#{where}: attachment requires a rig"
          end
          Animation.transform(fields.fetch(:offset), "#{where}/offset") if fields.key?(:offset)
          if fields.key?(:space) && !%i[model socket].include?(fields[:space])
            raise Error, "#{where}: invalid attachment space #{fields[:space].inspect}"
          end
        end
      end
      self
    end

    def asset_ids = @nodes.keys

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

    def finish_model(id, active)
      return @models.fetch(id) if @models.key?(id)
      raise Error, "model composition cycle: #{(active + [id]).join(' -> ')}" if active.include?(id)
      definition, package, aliases, require_mesh, require_texture, animations = @pending_models.fetch(id) do
        raise Error, "missing model definition: #{id} (#{active.join(' -> ')})"
      end
      rig = resolve(definition.rig, package: package, aliases: aliases, kind: :rig) if definition.rig
      parts, locations = {}, {}
      add = lambda do |name, fields, location|
        raise Error, "#{id}/#{name}: duplicate model part" if parts.key?(name)
        definition.transforms.each do |transform|
          fields = fields.merge(resolve_part(transform.call(name, fields), id, name, package, aliases))
        end
        { mesh: require_mesh, texture: require_texture }.each do |kind, required|
          reference = fields[kind]
          raise Error, "#{id}/#{name}: missing required #{kind} reference" if required && !reference
          if reference && !@sources.key?(reference)
            raise Error, "#{id}/#{name}: missing #{kind} source for #{reference}"
          end
        end
        parts[name] = fields
        locations[name] = location if location
      end
      definition.entries.each do |entry, first, second, third|
        if entry == :part
          add.call(first, resolve_part(second, id, first, package, aliases), third)
        else
          base_id = resolve(first, package: package, aliases: aliases, kind: :model)
          base = finish_model(base_id, active + [id])
          if rig && base[:rig] && rig != base[:rig]
            raise Error, "#{id}: incompatible rig #{rig} for included model #{base_id} (#{base[:rig]})"
          end
          rig ||= base[:rig]
          base.fetch(:parts).each do |name, fields|
            imported = second ? :"#{second}_#{name}" : name
            overrides = third ? resolve_part(third.call(name, fields), id, imported, package, aliases) : {}
            location = !third && definition.transforms.empty? ? @model_locations.fetch(base_id)[name] : nil
            add.call(imported, fields.merge(overrides), location)
          end
        end
      end
      raise Error, "#{id}: missing renderable parts" if parts.empty? && (require_mesh || require_texture)
      clips = animations.map do |reference|
        clip = resolve(reference, package: package, aliases: aliases, kind: :animation)
        unless rig && @clip_rigs[clip] == rig
          raise Error, "#{id}: animation #{clip} does not target model rig #{rig.inspect}"
        end
        clip
      end
      dependencies = [rig, *clips, *parts.values.flat_map { |fields| fields.values_at(:mesh, :texture) }]
      @nodes[id] = dependencies.compact.uniq.sort
      @model_locations[id] = locations
      @models[id] = { rig: rig, parts: parts.to_a }
    end

    def resolve_part(fields, model, part, package, aliases)
      fields.to_h do |key, value|
        if value && %i[mesh texture].include?(key)
          value = resolve(value, package: package, aliases: aliases, kind: key)
        end
        [key, value]
      end
    rescue Error => e
      raise Error, "#{model}/#{part}: #{e.message}"
    end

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
