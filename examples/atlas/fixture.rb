require_relative "../../ruby/lib/manyfold/atlas"
data = Manyfold::Atlas.encode(1, 1, [20, 40, 60, 255].pack("C4"))
File.binwrite(ARGV.fetch(0), data) unless File.exist?(ARGV.fetch(0)) && File.binread(ARGV.fetch(0)) == data
