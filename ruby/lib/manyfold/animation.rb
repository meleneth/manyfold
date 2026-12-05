# frozen_string_literal: true

module Manyfold
module Animation
  ID = /\A[a-z][a-z0-9_]*\z/
  LIMIT = 3.4028234e38
  IDENTITY = { translation: [0, 0, 0], rotation: [0, 0, 0], scale: [1, 1, 1] }.freeze

  def self.id(value, where)
    raise ArgumentError, "#{where}: invalid identifier #{value.inspect}" unless value.is_a?(Symbol) && ID.match?(value)
    value
  end

  def self.scalar(value, where)
    unless value.is_a?(Numeric) && !value.is_a?(Complex) && value.finite? && value.abs <= LIMIT
      raise ArgumentError, "#{where}: expected finite float"
    end
    value.to_f
  end

  def self.transform(values, where, defaults: IDENTITY)
    extra = values.keys - IDENTITY.keys
    raise ArgumentError, "#{where}: unknown transform fields #{extra.join(', ')}" unless extra.empty?
    defaults.merge(values).to_h do |key, vector|
      raise ArgumentError, "#{where}/#{key}: expected vec3" unless vector.is_a?(Array) && vector.size == 3
      components = vector.map { |value| scalar(value, "#{where}/#{key}") }
      if key == :scale && components.any? { |value| value < 1e-6 || value > 1e6 }
        raise ArgumentError, "#{where}/scale: expected values in [1e-6, 1e6]"
      end
      [key, components]
    end
  end

  # Active X then Y then Z on column vectors. The returned quaternion is xyzw.
  def self.quaternion(degrees)
    x, y, z = degrees.map { |angle| angle.remainder(360) * Math::PI / 360 }
    sx, cx = Math.sin(x), Math.cos(x)
    sy, cy = Math.sin(y), Math.cos(y)
    sz, cz = Math.sin(z), Math.cos(z)
    [sx*cy*cz - cx*sy*sz, cx*sy*cz + sx*cy*sz, cx*cy*sz - sx*sy*cz, cx*cy*cz + sx*sy*sz]
  end

  class Skeleton
    attr_reader :joints, :sockets

    def initialize(name, &block)
      @name = name
      @joints = {}
      @sockets = {}
      instance_eval(&block)
      validate
    end

    def bone(name, parent: nil, **values)
      if @mirroring
        Animation.id(name, "skeleton #{@name}/mirror")
        @mirroring << [name, parent, values]
        return
      end
      where = "skeleton #{@name}/#{name}"
      Animation.id(name, where)
      raise ArgumentError, "#{where}: duplicate joint" if @joints.key?(name)
      @joints[name] = [parent, Animation.transform(values, where)]
    end

    def mirror(first, reflected, &block)
      where = "skeleton #{@name}/mirror"
      raise ArgumentError, "#{where}: nested mirror" if @mirroring
      [first, reflected].each { |side| Animation.id(side, where) }
      raise ArgumentError, "#{where}: duplicate side" if first == reflected
      @mirroring = []
      instance_eval(&block)
      definitions, @mirroring = @mirroring, nil
      names = definitions.map(&:first)
      [first, reflected].each do |side|
        definitions.each do |name, parent, values|
          transform = Animation.transform(values, "#{where}/#{name}")
          if side == reflected
            x, y, z = transform[:translation]
            pitch, yaw, roll = transform[:rotation]
            transform = transform.merge(translation: [-x, y, z], rotation: [pitch, -yaw, -roll])
          end
          parent = :"#{side}_#{parent}" if names.include?(parent)
          bone(:"#{side}_#{name}", parent: parent, **transform)
        end
      end
    end

    def socket(name, bone:, **values)
      where = "skeleton #{@name}/socket #{name}"
      Animation.id(name, where)
      raise ArgumentError, "#{where}: nested socket in mirror" if @mirroring
      raise ArgumentError, "#{where}: duplicate joint or socket" if @sockets.key?(name)
      @sockets[name] = [bone, Animation.transform(values, where)]
    end

    def validate
      @joints.each do |name, (parent, _)|
        if !parent.nil? && !@joints.key?(parent)
          raise ArgumentError, "skeleton #{@name}/#{name}: missing parent #{parent}"
        end
        seen = {}
        node = name
        while node && @joints.key?(node)
          raise ArgumentError, "skeleton #{@name}/#{name}: cyclic hierarchy at #{node}" if seen[node]
          seen[node] = true
          node = @joints.fetch(node).first
        end
      end
      unless @joints.count { |_, (parent, _)| parent.nil? } == 1 && @joints.size <= 1024
        raise ArgumentError, "skeleton #{@name}: expected one root and at most 1024 joints"
      end
      @sockets.each do |name, (bone, _)|
        if !@joints.key?(bone) || @joints.key?(name)
          raise ArgumentError, "skeleton #{@name}/socket #{name}: invalid socket joint #{bone} or ambiguous name"
        end
      end
    end
  end

  class Clip
    attr_reader :family, :duration, :loop, :layer, :rate, :transition, :mask, :markers, :tracks

    def initialize(name, family, skeleton, duration:, loop: false, layer: :base,
                   additive: false, rate: 1, transition: 0, mask: {}, &block)
      @where = "animation #{name}"
      @family, @skeleton, @loop, @layer, @additive = family, skeleton, loop, layer, additive
      @duration, @rate, @transition = [duration, rate, transition].map { |n| Animation.scalar(n, @where) }
      unless seconds(@duration).positive? && float(@rate).positive? && @transition >= 0 &&
             [loop, additive].all? { |value| [true, false].include?(value) } &&
             (additive ? layer != :base : layer == :base)
        raise ArgumentError, "#{@where}: invalid duration, playback or layer"
      end
      Animation.id(layer, @where)
      @mask = mask.to_h do |joint, weight|
        validate_joint(joint)
        weight = Animation.scalar(weight, "#{@where}/mask #{joint}")
        raise ArgumentError, "#{@where}/mask #{joint}: expected weight in [0, 1]" unless (0..1).cover?(weight)
        [joint, weight]
      end
      raise ArgumentError, "#{@where}: masks require an additive layer" if !additive && !@mask.empty?
      @tracks, @markers = {}, {}
      instance_eval(&block)
    end

    def additive? = @additive

    def track(joint, &block)
      validate_joint(joint)
      raise ArgumentError, "#{@where}/#{joint}: duplicate or nested track" if @tracks.key?(joint) || @joint
      @joint = joint
      @tracks[joint] = []
      instance_eval(&block)
      raise ArgumentError, "#{@where}/#{joint}: empty track" if @tracks[joint].empty?
      @joint = nil
    end

    def keyframe(time, **values)
      raise ArgumentError, "#{@where}: keyframe outside track" unless @joint
      where = "#{@where}/#{@joint}"
      time = time_in_clip(time, where)
      keys = @tracks.fetch(@joint)
      raise ArgumentError, "#{where}: non-monotonic keyframe #{time}" if keys.last && seconds(keys.last.first) >= seconds(time)
      raise ArgumentError, "#{where}: empty keyframe" if values.empty?
      keys << [time, Animation.transform(values, where, defaults: {})]
    end

    def marker(name, time)
      Animation.id(name, @where)
      raise ArgumentError, "#{@where}/#{name}: duplicate marker" if @markers.key?(name)
      @markers[name] = time_in_clip(time, "#{@where}/#{name}")
    end

    def channels(joint, rest)
      # Base translations and rotations are offsets from the variant's bind pose.
      # The compiler composes the rotation offset with the bind quaternion.
      defaults = additive? ? IDENTITY : rest
      IDENTITY.keys.map do |channel|
        keys = @tracks.fetch(joint, []).filter_map do |time, values|
          next unless values.key?(channel)
          value = values.fetch(channel)
          unless additive?
            value = case channel
                    when :translation then rest[channel].zip(value).map { |a, b| a + b }
                    when :scale then rest[channel].zip(value).map { |a, b| a * b }
                    when :rotation then compose(Animation.quaternion(rest[channel]), Animation.quaternion(value))
                    end
          end
          value = Animation.quaternion(value) if channel == :rotation && additive?
          if channel == :translation || channel == :scale
            value = Animation.transform({channel => value}, "#{@where}/#{joint}", defaults: {}).fetch(channel)
          end
          [time, value]
        end
        value = defaults.fetch(channel)
        value = Animation.quaternion(value) if channel == :rotation
        keys.unshift([0, value]) unless keys.first&.first == 0
        keys
      end
    end

    private

    def compose(a, b)
      x, y, z, w = a
      i, j, k, r = b
      [w*i+x*r+y*k-z*j, w*j-x*k+y*r+z*i, w*k+x*j-y*i+z*r, w*r-x*i-y*j-z*k]
    end

    def validate_joint(joint)
      raise ArgumentError, "#{@where}: invalid track or mask joint #{joint}" unless @skeleton.joints.key?(joint)
    end

    def float(value) = [value].pack('f').unpack1('f')
    def seconds(ms) = float(ms / 1000)

    def time_in_clip(time, where)
      time = Animation.scalar(time, where)
      raise ArgumentError, "#{where}: time #{time} outside clip [0, #{@duration}]" unless (0..@duration).cover?(time)
      raise ArgumentError, "#{where}: time #{time} rounds to zero seconds" if time.positive? && seconds(time).zero?
      time
    end
  end
end

end
