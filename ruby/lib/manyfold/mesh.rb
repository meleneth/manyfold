# frozen_string_literal: true
# Strict static OBJ subset: triangulated positions, UVs and optional normals.
# Normalized local mesh coordinates; no runtime file parsing.
module Manyfold
class MeshCompiler
  def initialize(root)
    @root = root
  end

  def read(name)
    raise ArgumentError, "invalid mesh name" unless name.to_s.match?(/\A[a-z][a-z0-9_]*\z/)
    positions, uvs, normals, vertices = [], [], [], []
    File.foreach(File.join(@root, "#{name}.obj")).with_index(1) do |line, number|
      fields = line.split('#',2).first.to_s.split
      next if fields.empty?
      kind, *values = fields
      case kind
      when 'v', 'vt', 'vn'
        count = kind == 'vt' ? 2 : 3
        raise ArgumentError, "#{name}:#{number}: wrong vector size" unless values.size == count
        vector = values.map { |v| Float(v) }
        raise ArgumentError, "#{name}:#{number}: nonfinite vector" unless vector.all?(&:finite?)
        {'v'=>positions,'vt'=>uvs,'vn'=>normals}.fetch(kind) << vector
      when 'f'
        raise ArgumentError, "#{name}:#{number}: triangle required" unless values.size == 3
        face = values.map do |value|
          p, t, n = value.split('/',-1)
          raise ArgumentError, "#{name}:#{number}: expected position/UV[/normal]" unless p && t && !t.empty?
          [index(positions,p), index(uvs,t), n && !n.empty? ? index(normals,n) : nil]
        end
        a,b,c = face.map(&:first)
        ab = b.zip(a).map { |x,y| x-y }
        ac = c.zip(a).map { |x,y| x-y }
        flat = [ab[1]*ac[2]-ab[2]*ac[1],ab[2]*ac[0]-ab[0]*ac[2],ab[0]*ac[1]-ab[1]*ac[0]]
        length = Math.sqrt(flat.sum { |x| x*x })
        raise ArgumentError, "#{name}:#{number}: degenerate triangle" if length < 1e-9
        face.each do |position,uv,normal|
          direction = normal || flat
          magnitude = Math.sqrt(direction.sum { |x| x*x })
          raise ArgumentError, "#{name}:#{number}: zero normal" if magnitude < 1e-9
          vertices << [position,uv,direction.map { |x| x/magnitude }]
        end
      when 'o', 'g', 's'
        next
      else
        raise ArgumentError, "#{name}:#{number}: unsupported OBJ statement #{kind}"
      end
    end
    raise ArgumentError, "empty mesh #{name}" if vertices.empty?
    vertices
  end

  private

  def index(array,value)
    i = Integer(value,10)
    raise ArgumentError, "invalid OBJ index #{value}" unless i.positive? && i <= array.size
    array.fetch(i-1)
  end
end

end
