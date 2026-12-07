# frozen_string_literal: true
module Manyfold
  module Native
    module_function

    def animation_compiler(explicit = nil)
      override = explicit || ENV["MANYFOLD_ANIMATION_COMPILER"]
      return override if override && !override.empty?
      spec = Gem.loaded_specs["manyfold"] if defined?(Gem)
      if spec
        path = File.join(spec.extension_dir, "manyfold_animation_compiler")
        return path if File.file?(path) && File.executable?(path)
      end
      raise Error, "native animation compiler unavailable; reinstall the Manyfold gem or set MANYFOLD_ANIMATION_COMPILER"
    end
  end
end
