# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "../ruby/lib/manyfold/atlas"
require_relative "../ruby/lib/manyfold/rig_writer"

class CookerTest < Minitest::Test
  def test_atlas
    Dir.mktmpdir do |dir|
      bytes = [12, 34, 56, 255].pack("C4")
      File.binwrite(File.join(dir, "body.png"), Manyfold::Atlas.encode(1, 1, bytes))
      a = Manyfold::Atlas.compile(dir)
      assert_equal a, Manyfold::Atlas.compile(dir)
      assert_includes a.last, "namespace manyfold::atlas"
      w, h, pixels = Manyfold::Atlas.decode(a.first)
      assert_equal w * h * 4, pixels.bytesize
      assert_includes pixels, bytes
    end
  end

  def test_rig_writer
    animation = Manyfold::Animation
    skeleton = animation::Skeleton.new(:rig) { bone :root }
    clip = animation::Clip.new(:idle, :rig, skeleton, duration: 1000) do
      track(:root) { keyframe 0, translation: [0, 0, 0] }
    end
    rigs = { rig: [:rig, skeleton.joints, skeleton.sockets] }
    clips = { idle: [clip, :idle] }
    text = Manyfold::RigWriter.generate_rigs(rigs, clips)
    assert_match(/^manyfold_rigs 1 1$/, text)
    assert_match(/^idle idle base 1.0 /, text)
    assert_equal text, Manyfold::RigWriter.generate_rigs(rigs, clips)
  end
end
