# frozen_string_literal: true
require "minitest/autorun"
require_relative "../ruby/lib/manyfold/source_editor"

class SourceEditorTest < Minitest::Test
  VALUES = { attach_to: :hand, space: :socket, offset: { translation: [1, 2, 3] } }.freeze
  def rewrite(source)
    Manyfold::SourceEditor.rewrite(source, model: "hero", part: "blade", line: 2, values: VALUES)
  end

  def test_preserves_unrelated_source
    source = "model :hero do\n  part :blade, mesh: :sword, attach_to: :root # keep\nend\n"
    result = rewrite(source)
    assert_includes result, "mesh: :sword, attach_to: :hand"
    assert_includes result, "# keep"
    assert Prism.parse(result).success?
    assert_equal result, rewrite(result)
  end

  def test_rejects_generated_and_computed_declarations
    assert_raises(Manyfold::Error) { rewrite("model :hero do\n  parts.each { |p| part p, mesh: :sword }\nend\n") }
    assert_raises(Manyfold::Error) { rewrite("model :hero do\n  part :blade, mesh: :sword, offset: calculate_offset\nend\n") }
    assert_raises(Manyfold::Error) { rewrite("model :hero do\n  part :blade, **settings\nend\n") }
  end
end
