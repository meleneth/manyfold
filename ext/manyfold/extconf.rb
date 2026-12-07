# frozen_string_literal: true
require "rbconfig"
# RubyGems invokes make and make install after extconf.rb.
# The native compiler is a standalone executable, not a Ruby shared object.
root = File.expand_path("../..", __dir__)
source = File.join(root, "tools", "animation_compiler")
File.write("Makefile", <<~MAKE)
  .PHONY: all install clean
  all:
  	cmake -S "#{source}" -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
  	cmake --build build
  install: all
  	cmake -E make_directory "$(DESTDIR)$(sitearchdir)"
  	cmake -E copy build/manyfold_animation_compiler "$(DESTDIR)$(sitearchdir)/manyfold_animation_compiler"
  clean:
  	cmake -E rm -rf build
  sitearchdir = #{RbConfig::CONFIG.fetch("sitearchdir")}
MAKE
