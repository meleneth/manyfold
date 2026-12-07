# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "manyfold"
  spec.version = "0.1.4"
  spec.authors = ["Manyfold contributors"]
  spec.summary = "Declarative asset compilation for C++ games"
  spec.homepage = "https://github.com/meleneth/manyfold"
  spec.platform = Gem::Platform::RUBY
  spec.required_ruby_version = ">= 3.1"
  spec.files = Dir.chdir(__dir__) do
    Dir.glob(["ruby/bin/*", "ruby/lib/**/*", "README.md", "ext/manyfold/extconf.rb", "tools/animation_compiler/**/*", "runtime/include/**/*"]).select { |path| File.file?(path) }.sort
  end
  spec.extensions = ["ext/manyfold/extconf.rb"]
  spec.add_dependency "prism", ">= 0.19", "< 2"
  spec.add_dependency "webrick", "~> 1.9"
  spec.bindir = "ruby/bin"
  spec.executables = %w[manyfold manyfold-atlas manyfold-index]
  spec.require_paths = ["ruby/lib"]
  %w[json zlib optparse fileutils tempfile tmpdir open3 digest].each do |dependency|
    spec.add_dependency dependency
  end
  spec.add_development_dependency "rake"
  spec.add_development_dependency "minitest"
end
