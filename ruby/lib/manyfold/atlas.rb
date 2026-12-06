# frozen_string_literal: true
# Host-only deterministic atlas builder. No additional gems required.
require 'zlib'
require 'fileutils'

module Manyfold
module Atlas
  SIGNATURE = "\x89PNG\r\n\x1a\n".b.freeze
  LIMIT = 4096
  PADDING = 2
  module_function

  def chunk(type, bytes)
    [bytes.bytesize].pack('N') + type + bytes + [Zlib.crc32(type + bytes)].pack('N')
  end

  def encode(width, height, pixels)
    rows = height.times.map { |y| "\0".b + pixels.byteslice(y * width * 4, width * 4) }.join
    SIGNATURE + chunk('IHDR', [width, height, 8, 6, 0, 0, 0].pack('NNCCCCC')) +
      chunk('IDAT', Zlib::Deflate.deflate(rows, 9)) + chunk('IEND', ''.b)
  end

  def paeth(a, b, c)
    p = a + b - c
    [a, b, c].min_by { |v| (p - v).abs }
  end

  def decode(bytes)
    raise ArgumentError, 'invalid PNG signature' unless bytes.start_with?(SIGNATURE)
    pos = 8
    header = nil
    palette = nil
    transparency = nil
    compressed = ''.b
    ended = false
    while pos + 12 <= bytes.bytesize
      length = bytes.byteslice(pos, 4).unpack1('N')
      raise ArgumentError, 'truncated PNG chunk' if pos + 12 + length > bytes.bytesize
      type = bytes.byteslice(pos + 4, 4)
      data = bytes.byteslice(pos + 8, length)
      crc = bytes.byteslice(pos + 8 + length, 4).unpack1('N')
      raise ArgumentError, 'PNG CRC mismatch' unless Zlib.crc32(type + data) == crc
      pos += length + 12
      case type
      when 'IHDR' then header = data.unpack('NNCCCCC')
      when 'PLTE' then palette = data.bytes.each_slice(3).to_a
      when 'tRNS' then transparency = data.bytes
      when 'IDAT' then compressed << data
      when 'IEND' then ended = true; break
      end
    end
    raise ArgumentError, 'incomplete PNG' unless header && ended
    w, h, depth, color, compression, filter, interlace = header
    channels = {0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4}[color]
    unless w.between?(1, LIMIT) && h.between?(1, LIMIT) && depth == 8 && channels &&
           [compression, filter, interlace] == [0, 0, 0]
      raise ArgumentError, 'expected non-interlaced 8-bit PNG (gray, RGB, indexed, or RGBA)'
    end
    stride = w * channels
    raw = Zlib::Inflate.inflate(compressed)
    raise ArgumentError, 'incorrect PNG data size' unless raw.bytesize == h * (stride + 1)
    prior = Array.new(stride, 0)
    rgba = ''.b
    h.times do |y|
      row = raw.byteslice(y * (stride + 1) + 1, stride).bytes
      mode = raw.getbyte(y * (stride + 1))
      raise ArgumentError, 'invalid PNG filter' unless mode.between?(0, 4)
      row.each_index do |i|
        a = i >= channels ? row[i - channels] : 0
        b = prior[i]
        c = i >= channels ? prior[i - channels] : 0
        predictor = case mode
                    when 0 then 0
                    when 1 then a
                    when 2 then b
                    when 3 then (a + b) / 2
                    when 4 then paeth(a, b, c)
                    end
        row[i] = (row[i] + predictor) & 255
      end
      row.each_slice(channels) do |p|
        pixel = case color
                when 0 then [p[0], p[0], p[0], transparency && p[0] == transparency.pack('C*').unpack1('n') ? 0 : 255]
                when 2 then p + [transparency && p == transparency.pack('C*').unpack('n3') ? 0 : 255]
                when 3 then (palette || []).fetch(p[0]) + [transparency&.fetch(p[0], 255) || 255]
                when 4 then [p[0], p[0], p[0], p[1]]
                when 6 then p
                end
        rgba << pixel.pack('C4')
      end
      prior = row
    end
    [w, h, rgba]
  end

  # Extend RGB into transparent texels without changing source alpha. Each
  # pass reads only the previous frontier; ties resolve in fixed neighbor order.
  # Effects are excluded: transparent effect pixels carry intentional semantics.
  def dilate(width, height, source, radius: PADDING)
    result = source.dup
    known = Array.new(width * height) { |i| source.getbyte(i * 4 + 3) > 0 }
    radius.times do
      additions = []
      known.each_index do |i|
        next if known[i]
        x, y = i % width, i / width
        donor = nil
        [-1, 0, 1].each do |dy|
          [-1, 0, 1].each do |dx|
            next if dx.zero? && dy.zero?
            nx, ny = x + dx, y + dy
            next unless nx.between?(0, width - 1) && ny.between?(0, height - 1)
            j = ny * width + nx
            if known[j]
              donor = j
              break
            end
          end
          break if donor
        end
        additions << [i, donor] if donor
      end
      break if additions.empty?
      additions.each do |i, donor|
        result[i * 4, 3] = result.byteslice(donor * 4, 3)
        known[i] = true
      end
    end
    result
  end

  def power_of_two(value)
    1 << (value - 1).bit_length
  end

  # Deterministic MaxRects (best short side fit), without rotation so the
  # renderer's existing axis-aligned UV transform stays valid.
  def pack_rectangles(images, width, height)
    free = [[0, 0, width, height]]
    entries = []
    images.each do |name, w, h, pixels|
      rw, rh = w + 2 * PADDING, h + 2 * PADDING
      fit = free.select { |_, _, fw, fh| fw >= rw && fh >= rh }
                .min_by { |x, y, fw, fh| [[fw-rw, fh-rh].min, [fw-rw, fh-rh].max, y, x] }
      return nil unless fit
      x, y = fit
      entries << [name, x + PADDING, y + PADDING, w, h, pixels]
      free = free.flat_map do |fx, fy, fw, fh|
        fr, fb = fx + fw, fy + fh
        r, b = x + rw, y + rh
        if x >= fr || r <= fx || y >= fb || b <= fy
          [[fx, fy, fw, fh]]
        else
          pieces = []
          pieces << [fx, fy, x-fx, fh] if x > fx
          pieces << [r, fy, fr-r, fh] if r < fr
          pieces << [fx, fy, fw, y-fy] if y > fy
          pieces << [fx, b, fw, fb-b] if b < fb
          pieces
        end
      end.uniq
      free = free.reject.with_index do |(x1, y1, w1, h1), i|
        free.each_with_index.any? do |(x2, y2, w2, h2), j|
          i != j && x1 >= x2 && y1 >= y2 && x1+w1 <= x2+w2 && y1+h1 <= y2+h2
        end
      end
    end
    entries.sort_by(&:first)
  end

  def layout(images)
    raise ArgumentError, 'no atlas textures' if images.empty?
    sorted = images.sort_by { |name, w, h, _| [-[w,h].max, -w*h, name] }
    area = images.sum { |_, w, h, _| (w+2*PADDING)*(h+2*PADDING) }
    min_w = images.map { |_, w, _, _| w+2*PADDING }.max
    min_h = images.map { |_, _, h, _| h+2*PADDING }.max
    sizes = (0..12).map { |i| 1 << i }
    candidates = sizes.product(sizes).select do |w,h|
      w >= min_w && h >= min_h && w*h >= area
    end.sort_by { |w,h| [w*h, [w,h].max, w, h] }
    candidates.each do |w,h|
      entries = pack_rectangles(sorted,w,h)
      return [w,h,entries] if entries
    end
    raise ArgumentError, 'atlas exceeds maximum dimensions'
  end

  def compile(root, **options)
    textures = Dir.glob(File.join(root, '**', '*.png')).to_h do |path|
      [path.delete_prefix(root + '/').delete_suffix('.png'), path]
    end
    compile_sources(textures, **options)
  end

  def compile_sources(textures, namespace: 'manyfold::atlas', dilate_texture: ->(_name) { true })
    raise ArgumentError, 'invalid C++ namespace' unless namespace.match?(/\A[a-zA-Z_]\w*(?:::[a-zA-Z_]\w*)*\z/)
    raise ArgumentError, 'no atlas textures' if textures.empty?
    images = textures.sort.map do |name, file|
      raise ArgumentError, "invalid texture key #{name}" unless name.match?(/\A[a-z0-9_]+(?:\/[a-z0-9_]+)*\z/)
      w, h, source = decode(File.binread(file))
      source = dilate(w, h, source) if dilate_texture.call(name)
      [name, w, h, source]
    rescue StandardError => e
      raise ArgumentError, "#{file}: #{e.message}"
    end
    width, height, entries = layout(images)
    pixels = "\0".b * (width * height * 4)
    entries.each do |_, x, y, w, h, source|
      (-PADDING...(h + PADDING)).each do |dy|
        sy = dy.clamp(0, h - 1)
        row = source.byteslice(sy * w * 4, w * 4)
        padded = row.byteslice(0, 4) * PADDING + row + row.byteslice(-4, 4) * PADDING
        pixels[( (y + dy) * width + x - PADDING) * 4, padded.bytesize] = padded
      end
    end
    lines = ['// Generated by Manyfold; do not edit.', '#pragma once',
             '#include <array>', '#include <string_view>', "namespace #{namespace} {",
             'struct Region { float u0, v0, u1, v1; };',
             'struct Entry { std::string_view key; Region region; };',
             "inline constexpr std::array<Entry, #{entries.size}> entries{{"]
    entries.each do |name, x, y, w, h, _|
      uv = [(x + 0.5) / width, (y + 0.5) / height, (x + w - 0.5) / width, (y + h - 0.5) / height]
      lines << "  {\"#{name}\", {#{uv.map { |n| format('%.9ff', n) }.join(', ')}}},"
    end
    lines.concat ['}};', 'inline constexpr const Region* find(std::string_view key) {',
                  '  for (const auto& entry : entries) if (entry.key == key) return &entry.region;',
                  '  return nullptr;', '}', '}']
    [encode(width, height, pixels), lines.join("\n") + "\n"]
  end
end

end
