# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "../ruby/lib/manyfold"

class ExtractionTest < Minitest::Test
  def test_triangle
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "triangle.obj"), "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n")
      vertices = Manyfold::MeshCompiler.new(dir).read(:triangle)
      assert_equal 3, vertices.length
      assert_equal [0.0, 0.0, 1.0], vertices.first.last
    end
  end

  def test_bind_relative_clip
    skeleton = Manyfold::Animation::Skeleton.new(:rig) do
      bone :root
      bone :child, parent: :root, translation: [1, 0, 0]
      socket :tool, bone: :child
    end
    clip = Manyfold::Animation::Clip.new(:move, :rig, skeleton, duration: 1000) do
      track :child do
        keyframe 500, translation: [2, 0, 0]
      end
    end
    assert_equal [[0, [1.0, 0.0, 0.0]], [500.0, [3.0, 0.0, 0.0]]], clip.channels(:child, skeleton.joints.fetch(:child).last).first
  end

  def test_shared_asset_set_closure
    graph = Manyfold::Graph.new
    graph.asset :mesh, :body
    graph.asset :model, :wolf, depends_on: ["mesh:body"]
    graph.asset_set :shared, includes: ["mesh:body"]
    graph.asset_set :woodland, includes: ["set:shared", "model:wolf"]
    assert_equal ["mesh:body", "model:wolf"], graph.manifest[:asset_sets]["set:woodland"]
  end

  def test_directory_entry_point
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "asset.rb"), "asset :mesh, :body")
      File.write(File.join(dir, "notes.rb"), "raise 'not a declaration'")
      assert_equal ["mesh:body"], Manyfold.load_directory(dir).manifest[:assets].map { |node| node[:id] }
    end
  end
end
