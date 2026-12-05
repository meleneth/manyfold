# frozen_string_literal: true
require "minitest/autorun"
require_relative "../ruby/lib/manyfold/bundle"

class RigBundleTest < Minitest::Test
  def graph
    graph = Manyfold::Graph.new
    graph.skeleton(:body) { bone :root }
    graph.animation(:idle, rig: :body, role: :idle, duration: 1000) do
      track(:root) { keyframe 0, translation: [0,0,0] }
    end
    graph.asset_set(:level, includes: ["rig:body"])
    graph
  end

  def test_requires_native_compiler
    assert_raises(Manyfold::Error) { Manyfold::Bundle.cook(graph) }
  end

  def test_native_compiler
    compiler = ENV["MANYFOLD_TEST_ANIMATION_COMPILER"]
    skip "native compiler not configured" unless compiler
    bytes, manifest = Manyfold::Bundle.cook(graph, animation_compiler: compiler)
    assert_equal bytes, Manyfold::Bundle.cook(graph, animation_compiler: compiler).first
    entry = manifest[:assets].find { |node| node[:id] == "rig:body" }
    assert_equal "ozz_rig_v1", entry[:artifact][:format]
    assert_operator entry[:artifact][:size], :>, 0
  end
end
