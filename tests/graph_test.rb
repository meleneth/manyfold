# frozen_string_literal: true
require "minitest/autorun"
require_relative "../ruby/lib/manyfold"

class GraphTest < Minitest::Test
  def test_dependency_order_and_determinism
    a = Manyfold::Graph.new
    b = Manyfold::Graph.new
    a.asset :model, :wolf, depends_on: ["mesh:body"]
    a.asset :mesh, :body
    b.asset :mesh, :body
    b.asset :model, :wolf, depends_on: ["mesh:body"]
    assert_equal a.manifest, b.manifest
    assert_equal ["mesh:body", "model:wolf"], a.manifest[:assets].map { |node| node[:id] }
  end
  def test_duplicate
    graph = Manyfold::Graph.new
    graph.asset :mesh, :body
    assert_raises(Manyfold::Error) { graph.asset :mesh, :body }
  end
  def test_missing_reference
    graph = Manyfold::Graph.new
    graph.asset :model, :wolf, depends_on: ["mesh:missing"]
    assert_raises(Manyfold::Error) { graph.manifest }
  end
  def test_cycle
    graph = Manyfold::Graph.new
    graph.asset :model, :a, depends_on: ["model:b"]
    graph.asset :model, :b, depends_on: ["model:a"]
    assert_raises(Manyfold::Error) { graph.manifest }
  end
  def test_invalid_id
    assert_raises(Manyfold::Error) { Manyfold::Graph.new.asset :mesh, "../body" }
  end
end
