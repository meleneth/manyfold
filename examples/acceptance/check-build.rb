# frozen_string_literal: true
require "fileutils"
require "tmpdir"
require "json"
require "digest"

sdk = File.realpath(ARGV.fetch(0, File.join(__dir__, "../..")))
def run(*args)
  raise "command failed: #{args.join(' ')}" unless system(*args)
end
Dir.mktmpdir("manyfold-acceptance") do |dir|
  source = File.join(dir, "consumer")
  FileUtils.cp_r(__dir__, source)
  build = File.join(dir, "build")
  run("cmake", "-S", source, "-B", build, "-G", "Ninja", "-DMANYFOLD_SDK=#{sdk}", "-DMANYFOLD_DEMO=OFF")
  compile = -> { run("cmake", "--build", build) }
  check = -> { run("ctest", "--test-dir", build, "--output-on-failure") }
  bundle = File.join(build, "manyfold/demo_assets/assets.mfdb")
  manifest = File.join(File.dirname(bundle), "manifest.json")
  digest = -> { Digest::SHA256.file(bundle).hexdigest }
  compile.call
  check.call
  initial = digest.call
  stamp = File.stat(bundle).mtime
  compile.call
  raise "no-op build recooked bundle" unless File.stat(bundle).mtime == stamp
  creature = File.join(source, "assets/creature")
  original = File.binread(File.join(creature, "grey.png"))
  FileUtils.cp(File.join(creature, "red.png"), File.join(creature, "grey.png"))
  compile.call
  raise "texture change ignored" if digest.call == initial
  File.binwrite(File.join(creature, "grey.png"), original)
  declaration = File.join(creature, "asset.rb")
  original = File.read(declaration)
  File.write(declaration, original.sub("rotation: [0,0,100]", "rotation: [0,0,75]"))
  compile.call
  raise "animation change ignored" if digest.call == initial
  File.write(declaration, original)
  compile.call
  raise "restored sources differ" unless digest.call == initial
  extra = File.join(source, "assets/extra")
  FileUtils.mkdir_p(extra)
  File.write(File.join(extra, "asset.rb"), 'asset_set :extra, includes: ["mesh:body"]')
  compile.call
  raise "addition ignored" unless JSON.parse(File.read(manifest)).fetch("asset_sets").key?("set:extra")
  FileUtils.rm_rf(extra)
  compile.call
  raise "removal ignored" unless digest.call == initial
  File.unlink(bundle)
  compile.call
  raise "missing artifact not restored" unless digest.call == initial
  check.call
  File.write(declaration, original + "\nasset_set :broken, includes: ['mesh:missing']\n")
  raise "invalid graph accepted" if system("cmake", "--build", build)
  File.write(declaration, original)
  compile.call
  check.call
end
puts "Build lifecycle acceptance passed"
