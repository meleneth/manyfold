# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "../ruby/lib/manyfold/bundle"

class BundleTest < Minitest::Test
  def test_cooks_and_deduplicates_sources
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "a.png"), Manyfold::Atlas.encode(1, 1, [1,2,3,255].pack("C4")))
      File.write(File.join(dir, "asset.rb"), <<~RUBY)
        asset :texture, :a, source: "a.png"
        asset :texture, :b, source: "a.png"
        asset_set :level, includes: ["texture:a", "texture:b"]
      RUBY
      graph = Manyfold.load_directory(dir)
      bytes, manifest = Manyfold::Bundle.cook(graph)
      assert_equal bytes, Manyfold::Bundle.cook(graph).first
      assert_equal "MFDB", bytes.byteslice(0,4)
      version, length = bytes.byteslice(4,12).unpack("VQ<")
      assert_equal 1, version
      assert_equal 12, bytes.bytesize - 16 - length
      artifacts = manifest[:assets].filter_map { |n| n[:artifact] }
      assert_equal artifacts.first, artifacts.last
      assert_equal [1,1].pack("V2") + [1,2,3,255].pack("C4"), bytes.byteslice(16+length,12)
    end
  end

  def test_missing_source
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "asset.rb"), 'asset :texture, :a, source: "missing.png"')
      assert_raises(Manyfold::Error) { Manyfold.load_directory(dir) }
    end
  end
end
