# frozen_string_literal: true
require "webrick"
require "uri"

module Manyfold
  module GalleryServer
    module_function

    def serve(root, port: 12333, browser: true)
      server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: port,
        DocumentRoot: File.realpath(root), DirectoryIndex: ["index.html"])
      url = "http://127.0.0.1:#{server.config.fetch(:Port)}/"
      previous = Signal.trap("INT") { server.shutdown }
      previous_term = Signal.trap("TERM") { server.shutdown }
      puts "Gallery: #{url} (Ctrl+C to stop)"
      $stdout.flush
      if browser
        begin
          Process.detach(Process.spawn("xdg-open", url, out: File::NULL, err: File::NULL))
        rescue SystemCallError => e
          warn "Could not open browser: #{e.message}. Open #{url} manually."
        end
      end
      server.start
    ensure
      Signal.trap("INT", previous) if previous
      Signal.trap("TERM", previous_term) if previous_term
      server&.shutdown
    end
  end
end
