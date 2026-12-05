# frozen_string_literal: true
require_relative 'animation'
module Manyfold
  module RigWriter
    module_function
  def generate_rigs(rigs, clips, signature: 'manyfold_rigs')
    lines = ["#{signature} 1 #{rigs.size}"]
    rigs.sort.each do |id, (family, joints, sockets)|
      family_clips = clips.sort.select { |_, (clip, _)| clip.family == family }
      lines << [id, joints.size, sockets.size, family_clips.size]
      joints.each { |name, (parent, local)| lines << [name, parent || '-', *rig_transform(local)] }
      sockets.each { |name, (joint, local)| lines << [name, joint, *rig_transform(local)] }
      family_clips.each do |name, (clip, role)|
        lines << [name, role || '-', clip.layer, clip.duration / 1000, clip.loop ? 1 : 0,
                  clip.additive? ? 1 : 0, clip.rate, clip.transition / 1000, clip.mask.size, clip.markers.size]
        clip.mask.each { |joint, weight| lines << [joint, weight] }
        clip.markers.sort_by { |marker, time| [time, marker] }.each { |marker, time| lines << [marker, time / 1000] }
        joints.each do |joint, (_, rest)|
          clip.channels(joint, rest).each do |keys|
            lines << [keys.size, *keys.flat_map { |time, key| [time / 1000, *key] }]
          end
        end
      end
    end
    lines.map { |line| Array(line).join(' ') }.join("\n") + "\n"
  end

  def rig_transform(local)
    [*local[:translation], *Animation.quaternion(local[:rotation]), *local[:scale]]
  end

  end
end
