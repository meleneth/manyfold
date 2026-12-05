# frozen_string_literal: true
require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class EmbedTest < Minitest::Test
  SDK = File.realpath("..", __dir__)
  FIXTURE = File.join(__dir__, "embed")

  def run_command(*command, **options)
    output, status = Open3.capture2e(*command, **options)
    assert status.success?, "#{command.join(' ')}\n#{output}"
    output
  end

  def prepare(dir)
    source = File.join(dir, "source directory")
    FileUtils.cp_r(FIXTURE, source)
    FileUtils.mkdir_p(File.join(source, "with space"))
    File.binwrite(File.join(source, "with space/payload.bin"), "x\x00\xff".b)
    File.binwrite(File.join(source, "empty.bin"), "")
    File.binwrite(File.join(source, "unused.bin"), "discard this payload")
    File.binwrite(File.join(source, "large.bin"), Random.new(123).bytes(4 * 1024 * 1024))
    source
  end

  def configure(source, build, *args, generator: "Ninja")
    run_command("cmake", "-G", generator, "-S", source, "-B", build,
                "-DSDK=#{SDK}", "-DCMAKE_BUILD_TYPE=Release", *args)
  end

  def test_makefile_template_dependency
    Dir.mktmpdir do |dir|
      source = prepare(dir)
      build = File.join(dir, "build")
      configure(source, build, generator: "Unix Makefiles")
      run_command("cmake", "--build", build, "--target", "shared_asset", "--parallel", "2")
      inspect_object(asset(build, "shared_asset", "shared_bytes"), File.join(source, "with space/payload.bin"))
    end
  end

  def asset(build, target, name, ext = "o")
    File.join(build, "manyfold/embed", target, "Release", "#{name}.#{ext}")
  end

  def inspect_object(object, input)
    elf = run_command("readelf", "-W", "-h", "-S", "-s", object)
    assert_match(/Type:\s+REL \(Relocatable file\)/, elf)
    section, size = elf.match(/\[\s*(\d+)\] \.rodata\.manyfold\s+PROGBITS\s+\w+\s+\w+\s+(\w+)\s+00\s+A\s+0\s+0\s+16$/).captures
    assert_equal File.size(input), size.to_i(16)
    assert_match(/\.note\.GNU-stack\s+PROGBITS\s+\w+\s+\w+\s+0+\s+00\s+0\s+0\s+1$/, elf)
    refute_match(/^\s*\[.*\]\s+\S+\s+\S+\s+\w+\s+\w+\s+\w+\s+\w+\s+\w*[WX]\w*\s/, elf)
    symbol = elf.match(/0+\s+0\s+OBJECT\s+GLOBAL\s+HIDDEN\s+#{section}\s+(manyfold_\w+)$/)[1]
    assert_equal [symbol], elf.scan(/\bGLOBAL\b.*\s(\S+)$/).flatten
    Dir.mktmpdir do |dir|
      dump = File.join(dir, "dump")
      run_command("llvm-objcopy", "--dump-section=.rodata.manyfold=#{dump}", object, File.join(dir, "copy.o"))
      assert_equal File.binread(input), File.binread(dump)
    end
    [elf[/Machine:\s*(.*)/, 1], symbol]
  end

  def test_linking_determinism_and_incremental_dependencies
    Dir.mktmpdir do |dir|
      source = prepare(dir)
      build = File.join(dir, "build")
      build_all = -> { run_command("cmake", "--build", build) }
      small = File.join(source, "with space/payload.bin")
      large = File.join(source, "large.bin")
      configure(source, build)
      build_all.call
      exe = File.join(build, "check")
      run_command(exe, small, large)

      first = asset(build, "assets-a", "payload")
      second = asset(build, "assets_a", "payload")
      empty = asset(build, "assets-a", "empty_payload")
      unused_direct = asset(build, "check", "unused_direct")
      unused_archive = asset(build, "assets-a", "unused_archive")
      machine, first_symbol = inspect_object(first, small)
      _, second_symbol = inspect_object(second, large)
      _, empty_symbol = inspect_object(empty, File.join(source, "empty.bin"))
      refute_equal first_symbol, second_symbol

      linked = run_command("readelf", "-W", "-h", "-l", "-s", exe)
      assert_equal machine, linked[/Machine:\s*(.*)/, 1]
      assert_match(/GNU_STACK\s+(?:0x\w+\s+){5}RW\s+0x\w+$/, linked)
      [first_symbol, second_symbol, empty_symbol].each { |symbol| assert_includes linked, symbol }
      refute_match(/manyfold_\w+_unused_(archive|direct)$/, linked)
      refute_includes File.binread(exe), File.binread(File.join(source, "unused.bin"))
      shared_object = asset(build, "shared_asset", "shared_bytes")
      _, shared_symbol = inspect_object(shared_object, small)
      library = File.join(build, "libshared_asset.so")
      assert_includes run_command("readelf", "-W", "-s", library), shared_symbol
      refute_includes run_command("readelf", "-W", "--dyn-syms", library), shared_symbol

      other_root = File.join(dir, "relocated")
      FileUtils.mkdir_p(other_root)
      other_source = prepare(other_root)
      other_build = File.join(other_root, "other build")
      configure(other_source, other_build)
      run_command("cmake", "--build", other_build, "--target", "assets-a")
      assert_equal File.binread(first), File.binread(asset(other_build, "assets-a", "payload"))
      assert_equal File.binread(empty), File.binread(asset(other_build, "assets-a", "empty_payload"))

      header = asset(build, "assets_a", "payload", "hpp")
      compiled = Dir.glob(File.join(build, "CMakeFiles/**/*.cpp.o"))
      tracked = [first, second, empty, unused_archive, unused_direct, shared_object, header, *compiled]
      stamps = -> { tracked.to_h { |path| [path, File.mtime(path)] } }
      original = stamps.call
      build_all.call
      assert_equal original, stamps.call
      File.open(large, "r+b") { |file| file.write("ABC") }
      build_all.call
      assert_equal [second], tracked.select { |path| File.mtime(path) != original.fetch(path) }
      run_command(exe, small, large)
      old_stamp = File.mtime(header)
      File.open(large, "ab") { |file| file.write("D") }
      build_all.call
      refute_equal old_stamp, File.mtime(header)
      assert_equal original.fetch(first), File.mtime(first)
      run_command(exe, small, large)

      File.unlink(second)
      build_all.call
      inspect_object(second, large)
      run_command(exe, small, large)

      output, status = Open3.capture2e("cmake", "-S", source, "-B", build, "-DDUPLICATE_NAME=ON")
      refute status.success?
      assert_includes output, "asset payload is already embedded in assets-a"
    end
  end

  def test_android_compiler_targets
    skip "clang++ is required to test Android target objects" unless system("clang++", "--version", out: File::NULL)
    {
      "armv7a-linux-androideabi21" => ["ELF32", "ARM"],
      "aarch64-linux-android21" => ["ELF64", "AArch64"],
      "i686-linux-android21" => ["ELF32", "Intel 80386"],
      "x86_64-linux-android21" => ["ELF64", "Advanced Micro Devices X86-64"]
    }.each do |triple, (elf_class, machine)|
      Dir.mktmpdir do |dir|
        source = prepare(dir)
        build = File.join(dir, "build")
        # A compile-only probe needs no NDK sysroot, Android headers or target linker.
        configure(source, build, "-DCMAKE_SYSTEM_NAME=Linux", "-DCMAKE_CXX_COMPILER=clang++",
                  "-DCMAKE_CXX_COMPILER_TARGET=#{triple}", "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY")
        object = asset(build, "assets-a", "payload")
        run_command("cmake", "--build", build, "--target", File.join("manyfold/embed/assets-a/Release", "payload.o"))
        elf = run_command("readelf", "-W", "-h", object)
        assert_equal elf_class, elf[/Class:\s*(.*)/, 1]
        assert_equal machine, inspect_object(object, File.join(source, "with space/payload.bin")).first
        run_command("clang++", "--target=#{triple}", "-std=c++20", "-fsyntax-only",
                    "-x", "c++", asset(build, "assets-a", "payload", "hpp"))
      end
    end
  end
end
