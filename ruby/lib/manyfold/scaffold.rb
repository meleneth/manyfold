# frozen_string_literal: true
require "fileutils"
require "json"
require "open3"
require_relative "repositories"

module Manyfold
  module Scaffold
    def self.create(path, id: nil)
      root = File.expand_path(path)
      id ||= File.basename(root).tr("-", "_")
      raise Error, "invalid package identity: #{id}" unless Repositories::TOKEN.match?(id)
      raise Error, "destination already exists: #{root}" if File.exist?(root) || File.symlink?(root)
      Dir.mkdir(root)
      begin
        output, status = Open3.capture2e("git", "-C", root, "init", "--quiet", "-b", "main")
        raise Error, "git init failed: #{output}" unless status.success?
        FileUtils.mkdir_p(File.join(root, "assets"))
        files = {
          Repositories::CONTRACT => JSON.pretty_generate(version: 1, id: id, assets: "assets",
            exports: [], dependencies: {}, license: "LICENSE.md", provenance: "PROVENANCE.md") + "\n",
          "assets/asset.rb" => "# frozen_string_literal: true\n# Declare package assets here or in nested asset.rb files.\n",
          "README.md" => "# #{id}\n\nRun `manyfold check` to validate the package.\n",
          "LICENSE.md" => "# License\n\nNo license has been selected. Specify applicable terms before publishing.\n",
          "PROVENANCE.md" => "# Artwork provenance\n\nRecord the source, author, license and review status of each asset.\n",
          ".gitignore" => "/build/\n/gallery/\n/Manyfoldfile.local.json\n/Manyfoldfile.lock.guard\n"
        }
        files.each { |name, content| File.write(File.join(root, name), content) }
      rescue StandardError
        FileUtils.remove_entry(root)
        raise
      end
      root
    end
  end
end
