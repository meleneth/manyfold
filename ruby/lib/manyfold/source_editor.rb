# frozen_string_literal: true
require "prism"
require "digest"
require "tempfile"
require_relative "repositories"

module Manyfold
  module SourceEditor
    module_function
    KEYS = %i[attach_to space offset].freeze

    def literal?(node)
      case node
      when Prism::SymbolNode, Prism::StringNode, Prism::IntegerNode, Prism::FloatNode, Prism::NilNode
        true
      when Prism::ArrayNode
        node.elements.all? { |element| literal?(element) }
      when Prism::HashNode, Prism::KeywordHashNode
        node.elements.all? { |element| element.is_a?(Prism::AssocNode) && literal?(element.key) && literal?(element.value) }
      else
        false
      end
    end

    def name_of(node)
      case node
      when Prism::SymbolNode, Prism::StringNode then node.unescaped
      end
    end

    # Only direct, literal model/part calls qualify. Loops, helpers, splats,
    # computed identities and computed attachment values are not rewritten.
    def candidate(source, model, part, line)
      parsed = Prism.parse(source)
      raise Error, "invalid Ruby source" unless parsed.success?
      models = parsed.value.statements.body.select do |node|
        node.is_a?(Prism::CallNode) && !node.receiver && node.name == :model &&
          node.arguments&.arguments&.size == 1 && name_of(node.arguments.arguments.first) == model &&
          node.block.is_a?(Prism::BlockNode)
      end
      raise Error, "generated or ambiguous model declaration" unless models.size == 1
      calls = models.first.block.body
      raise Error, "generated model body" unless calls.is_a?(Prism::StatementsNode)
      matches = calls.body.select do |node|
        node.is_a?(Prism::CallNode) && !node.receiver && !node.block && node.name == :part &&
          name_of(node.arguments&.arguments&.first) == part && node.location.start_line == line
      end
      raise Error, "generated or ambiguous part declaration" unless matches.size == 1
      call = matches.first
      args = call.arguments.arguments
      raise Error, "unsupported part arguments" unless args.size.between?(1, 2)
      hash = args[1]
      raise Error, "computed part arguments" if hash && !hash.is_a?(Prism::KeywordHashNode)
      entries = {}
      (hash&.elements || []).each do |entry|
        raise Error, "computed keyword or splat" unless entry.is_a?(Prism::AssocNode) && entry.key.is_a?(Prism::SymbolNode)
        key = entry.key.unescaped.to_sym
        raise Error, "duplicate keyword" if entries.key?(key)
        entries[key] = entry.value
        raise Error, "computed attachment value" if KEYS.include?(key) && !literal?(entry.value)
      end
      [call, entries]
    end

    def rewrite(source, model:, part:, line:, values:)
      call, entries = candidate(source, model, part, line)
      edits = []
      missing = []
      KEYS.each do |key|
        value = values.fetch(key).inspect
        if (node = entries[key])
          edits << [node.location.start_offset, node.location.end_offset, value]
        else
          missing << "#{key}: #{value}"
        end
      end
      unless missing.empty?
        at = call.arguments.arguments.last.location.end_offset
        edits << [at, at, ", " + missing.join(", ")]
      end
      result = source.b.dup
      edits.sort_by { |start, finish, _| [start, finish] }.reverse_each do |start, finish, value|
        result[start...finish] = value.b
      end
      result.force_encoding(source.encoding)
    end

    def values_from(data, rig)
      raise Error, "invalid attachment target" unless data["attach_to"].is_a?(String) && Animation::ID.match?(data["attach_to"])
      target = data["attach_to"].to_sym
      raise Error, "unknown attachment target" unless rig.joints.key?(target) || rig.sockets.key?(target)
      space = data.fetch("space")
      raise Error, "invalid attachment space" unless %w[model socket].include?(space)
      offset = data.fetch("offset")
      raise Error, "invalid offset" unless offset.is_a?(Hash)
      { attach_to: target, space: space.to_sym, offset: Animation.transform(offset.transform_keys(&:to_sym), "attachment") }
    end

    def replace(path, contents)
      Tempfile.create([".manyfold-edit", ".rb"], File.dirname(path)) do |file|
        file.binmode
        file.write(contents)
        file.chmod(File.stat(path).mode & 0o777)
        file.flush
        file.fsync
        file.close
        File.rename(file.path, path)
      end
    end

    def save(repositories, data)
      graph = repositories.graph
      id, part = data.values_at("model", "part")
      model = graph.models.fetch(id) { raise Error, "unknown model" }
      owner_id = id.split(":", 2).last.split("/", 2).first
      owner = repositories.packages.fetch(owner_id)
      raise Error, "locked repository; configure a local override first" if owner.revision && !owner.override
      key = model.fetch(:parts).find { |name, _| name.to_s == part }&.first
      raise Error, "unknown part" unless key
      location = graph.model_locations.fetch(id).fetch(key)
      path = File.realpath(location.fetch(:path))
      raise Error, "source outside package" unless path.start_with?(owner.root + File::SEPARATOR)
      original = File.read(path)
      raise Error, "source changed; reload gallery" unless Digest::SHA256.hexdigest(original) == data["digest"]
      occurrences = graph.model_locations.values.flat_map(&:values).count { |loc| loc == location }
      raise Error, "generated declaration shared by multiple parts" unless occurrences == 1
      rig = graph.skeletons.fetch(model.fetch(:rig)) { raise Error, "model has no rig" }
      values = values_from(data, rig)
      desired = Marshal.load(Marshal.dump(graph.models))
      desired.fetch(id).fetch(:parts).find { |name, _| name == key }.last.merge!(values)
      revised = rewrite(original, model: id.split("/", 2).last, part: part, line: location.fetch(:line), values: values)
      return false if revised == original
      raise Error, "source changed during edit" unless File.read(path) == original
      replace(path, revised)
      begin
        actual = repositories.graph
        raise Error, "edit changes unrelated model declarations" unless actual.models == desired
        actual.manifest
        yield if block_given?
      rescue Exception
        replace(path, original) if File.read(path) == revised
        raise
      end
      true
    end
  end
end
