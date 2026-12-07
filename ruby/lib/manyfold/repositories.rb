# frozen_string_literal: true
require "digest"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "../manyfold"

module Manyfold
  class Repositories
    CONTRACT = "ManyfoldPackage.json"
    TOKEN = /\A[a-z][a-z0-9_]*\z/
    REVISION = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/
    Package = Struct.new(:id, :root, :assets, :exports, :dependencies, :revision, :override, keyword_init: true)

    class Manifest
      attr_reader :sources, :selection

      def initialize
        @sources = {}
      end

      def source(name, git: nil, ref: nil, path: nil, package: nil)
        name = name.to_s
        raise Error, "invalid source alias: #{name}" unless TOKEN.match?(name)
        raise Error, "duplicate source alias: #{name}" if sources.key?(name)
        if path && !git && !ref && TOKEN.match?((package || "project_local").to_s)
          sources[name] = { "path" => path, "package" => (package || "project_local").to_s }
        elsif git && ref && !path && !package
          sources[name] = Repositories.git_source(git, ref)
        else
          raise Error, "source #{name} requires either path or git and ref"
        end
      end

      def select(*references)
        raise Error, "duplicate asset selection" if @selection
        @selection = references.map(&:to_s)
      end
    end

    attr_reader :manifest, :lockfile, :override_file, :packages, :aliases, :selection

    def initialize(manifest)
      @manifest = File.expand_path(manifest)
      standalone = File.basename(@manifest) == CONTRACT
      @lockfile = standalone ? File.join(File.dirname(@manifest), "Manyfoldfile.lock") : "#{@manifest}.lock"
      @override_file = "#{@lockfile.delete_suffix('.lock')}.local.json"
      @cache = File.expand_path(ENV.fetch("MANYFOLD_CACHE") do
        File.join(ENV.fetch("XDG_CACHE_HOME") { File.expand_path("~/.cache") }, "manyfold", "v1")
      end)
      @declaration = Manifest.new
      if standalone
        metadata = read_json(@manifest)
        @declaration.source(:package, path: ".", package: metadata.fetch("id"))
        @declaration.select(*metadata.fetch("exports").map { |id| id.sub(":", ":package:") })
      else
        @declaration.instance_eval(File.read(@manifest), @manifest, 1)
      end
      @selection = @declaration.selection
    rescue Errno::ENOENT
      raise Error, "missing Manyfold manifest: #{@manifest}"
    end

    def self.git_source(url, ref)
      unless url.is_a?(String) && !url.empty? && !url.match?(/[\x00-\x20]/) &&
             ref.is_a?(String) && ref.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_\.\/\-]*\z/) &&
             !ref.include?("..")
        raise Error, "invalid Git source or ref: #{url.inspect} #{ref.inspect}"
      end
      { "git" => url, "ref" => ref }
    end

    def install(update: nil)
      synchronize("#{@lockfile}.guard") do
        resolve(install: true, update: update)
        save_json(lockfile, { "version" => 1, "repositories" => @resolved.sort.to_h, "graph" => dependency_graph }) if @resolved.any? || File.exist?(lockfile)
      end
      self
    end

    def resolve(install: false, update: nil, reproducible: false)
      lock = File.file?(lockfile) ? versioned_json(lockfile) : {}
      @locked = lock.fetch("repositories", {})
      @overrides = !install && File.file?(override_file) ? read_json(override_file) : {}
      @reproducible = reproducible
      @packages, @aliases, @resolved, @remotes, @visiting = {}, {}, {}, {}, []
      sources = @declaration.sources
      if update && !sources.dig(update, "git")
        raise Error, "update requires a direct Git source alias: #{update}"
      end
      # Resolve explicitly selected revisions first, even if also imported transitively.
      @update_key = source_key(sources.fetch(update), File.dirname(manifest)) if update
      @update_key = nil unless update
      sources.sort.each do |name, spec|
        @aliases[name] = if spec.key?("path")
          root = File.expand_path(spec.fetch("path"), File.dirname(manifest))
          load_package(root, install, fallback: spec.fetch("package")).id
        else
          load_remote(spec, File.dirname(manifest), install).id
        end
      end
      if !install && (@locked != @resolved || (lock.key?("graph") && lock["graph"] != dependency_graph))
        raise Error, "lockfile does not match #{manifest}; run manyfold install"
      end
      self
    end

    def graph
      graph = Graph.new
      packages.sort.each do |_, package|
        visible = package.dependencies
        visible = visible.merge(aliases) if package.revision.nil? && package.exports.nil?
        graph.load_package(package, visible, packages)
      end
      graph.finish
      graph.select(selection, aliases) if selection
      graph
    end

    def override(name, path)
      spec = @declaration.sources[name]
      key = if spec&.key?("git")
        source_key(spec, File.dirname(manifest))
      elsif !spec && File.file?(lockfile)
        versioned_json(lockfile).fetch("repositories").find { |_, entry| entry.fetch("package") == name }&.first
      end
      raise Error, "unknown Git source alias or locked package: #{name}" unless key
      synchronize("#{@lockfile}.guard") do
        overrides = File.file?(override_file) ? read_json(override_file) : {}
        if path
          root = File.realpath(path)
          package_metadata(root)
          overrides[key] = root
        else
          overrides.delete(key)
        end
        save_json(override_file, overrides)
      end
    rescue Errno::ENOENT
      raise Error, "missing override directory: #{path}"
    end

    def override_state(package)
      return unless package.override
      head, = Open3.capture2e("git", "-C", package.root, "rev-parse", "HEAD")
      status, ok = Open3.capture2e("git", "-C", package.root, "status", "--porcelain", "--untracked-files=all", "--ignored")
      return "dirty" unless ok.success? && status.empty?
      head.strip == package.revision ? "locked revision" : "different revision"
    end

    private

    def dependency_graph
      packages.sort.to_h.transform_values { |package| package.dependencies.sort.to_h }
    end

    def source_key(spec, base)
      # Relative filesystem remotes are resolved from their declaration. Package
      # dependencies use absolute Git URLs so their locks can travel with consumers.
      url = spec.fetch("git")
      url = File.expand_path(url, base) unless url.include?(":") || url.start_with?("/")
      JSON.generate([url, spec.fetch("ref")])
    end

    def load_remote(spec, base, install)
      key = source_key(spec, base)
      raise Error, "repository dependency cycle: #{(@visiting + [key]).join(' -> ')}" if @visiting.include?(key)
      return @remotes[key] if @remotes.key?(key)
      url, ref = JSON.parse(key)
      locked = @locked[key]
      revision = locked&.fetch("revision")
      if revision && !REVISION.match?(revision)
        raise Error, "invalid locked revision for #{url}: #{revision}"
      end
      unless install || revision
        raise Error, "missing locked dependency #{url} (#{ref}); run manyfold install"
      end
      overridden = @overrides[key]
      if overridden
        root = overridden
      else
        root, revision = materialize(url, ref, revision, install, key == @update_key)
      end
      @visiting.push(key)
      package = load_package(root, install, revision: revision, overridden: !!overridden)
      @visiting.pop
      if locked && package.id != locked.fetch("package")
        raise Error, "package identity for #{url} changed from #{locked.fetch('package')} to #{package.id}"
      end
      if @reproducible && overridden && override_state(package) != "locked revision"
        raise Error, "non-reproducible override for #{package.id}: #{override_state(package)}"
      end
      @resolved[key] = { "git" => url, "ref" => ref, "revision" => revision, "package" => package.id }
      @remotes[key] = package
    end

    def load_package(root, install, fallback: nil, revision: nil, overridden: false)
      root = File.realpath(root)
      if fallback && !File.file?(File.join(root, CONTRACT))
        id, assets, exports, dependencies = fallback, root, nil, {}
      else
        config = package_metadata(root)
        id = config.fetch("id")
        assets = inside(root, config.fetch("assets"), directory: true)
        exports = config.fetch("exports")
        dependencies = config.fetch("dependencies", {})
      end
      if (previous = packages[id])
        prior = @remotes.key(previous) || previous.root
        current = @visiting.last || root
        raise Error, "duplicate canonical package identity: #{id}; conflicting repository requirements " \
                     "#{prior} (#{previous.revision || 'local'}) and #{current} (#{revision || 'local'})"
      end
      package = Package.new(id: id, root: root, assets: assets, exports: exports, dependencies: {},
                            revision: revision, override: overridden)
      packages[id] = package
      dependencies.sort.each do |name, spec|
        raise Error, "invalid dependency alias: #{name}" unless TOKEN.match?(name)
        git = self.class.git_source(spec.fetch("git"), spec.fetch("ref"))
        unless git.fetch("git").include?(":") || git.fetch("git").start_with?("/")
          raise Error, "#{id}/#{name}: repository dependencies require absolute Git URLs"
        end
        package.dependencies[name] = load_remote(git, root, install).id
      end
      package
    rescue Errno::ENOENT
      raise Error, "missing package directory: #{root}"
    end

    def package_metadata(root)
      config = versioned_json(inside(root, CONTRACT))
      raise Error, "invalid package identity in #{root}" unless TOKEN.match?(config.fetch("id"))
      exports = config.fetch("exports")
      unless exports.is_a?(Array) && exports.all? { |id| id.is_a?(String) && Graph::ID.match?(id) } && exports.uniq == exports
        raise Error, "invalid or duplicate exports in #{root}"
      end
      %w[license provenance].each { |field| inside(root, config.fetch(field)) }
      config
    end

    def inside(root, relative, directory: false)
      path = Manyfold.relative_path(root, root, relative)
      valid = directory ? File.directory?(path) : File.file?(path)
      raise Error, "invalid package path: #{relative}" unless valid
      path
    end

    def materialize(url, ref, revision, install, advance)
      dir = File.join(@cache, Digest::SHA256.hexdigest(url))
      cached = revision && File.join(dir, revision)
      return [cached, revision] if !advance && cached && File.directory?(cached)
      unless install
        raise Error, "missing cached revision #{revision} for #{url}; run manyfold install"
      end
      synchronize(File.join(dir, "cache.lock")) do
        return [cached, revision] if !advance && cached && File.directory?(cached)
        git_dir = File.join(dir, "git")
        git("init", "--bare", git_dir) unless File.file?(File.join(git_dir, "HEAD"))
        command = ["--git-dir", git_dir]
        if advance || !revision
          git(*command, "fetch", "--no-tags", "--", url, ref)
          revision = git(*command, "rev-parse", "FETCH_HEAD^{commit}").strip
        elsif !system("git", *command, "cat-file", "-e", "#{revision}^{commit}", out: File::NULL, err: File::NULL)
          git(*command, "fetch", "--no-tags", "--", url, revision)
        end
        cached = File.join(dir, revision)
        unless File.directory?(cached)
          Dir.mktmpdir("checkout-", dir) do |temporary|
            tree = File.join(temporary, "tree")
            FileUtils.mkdir(tree)
            git(*command, "read-tree", revision, env: { "GIT_INDEX_FILE" => File.join(temporary, "index") })
            git(*command, "--work-tree", tree, "checkout-index", "--all", "--prefix=#{tree}/",
                env: { "GIT_INDEX_FILE" => File.join(temporary, "index") })
            File.rename(tree, cached)
          end
        end
        [cached, revision]
      end
    end

    def git(*args, env: {})
      output, status = Open3.capture2e(env, "git", "-c", "protocol.ext.allow=never",
                                      "-c", "core.autocrlf=false", "-c", "core.eol=lf", *args)
      raise Error, "git #{args.first} failed: #{output.strip}" unless status.success?
      output
    end

    def versioned_json(path)
      data = read_json(path)
      raise Error, "unsupported format version in #{path}" unless data["version"] == 1
      data
    end

    def read_json(path)
      JSON.parse(File.read(path))
    rescue JSON::ParserError => e
      raise Error, "invalid JSON in #{path}: #{e.message}"
    end

    def save_json(path, data)
      temporary = "#{path}.#{Process.pid}.tmp"
      contents = JSON.pretty_generate(data) + "\n"
      return if File.file?(path) && File.read(path) == contents
      File.write(temporary, contents)
      File.rename(temporary, path)
    ensure
      FileUtils.rm_f(temporary) if temporary
    end

    def synchronize(path)
      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end
  end
end
