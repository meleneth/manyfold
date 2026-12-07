# frozen_string_literal: true
require "webrick"
require "uri"

module Manyfold
  module GalleryServer
    module_function

    def serve(root, port: 12333, browser: true, repositories: nil, compiler: nil)
      server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: port,
        DocumentRoot: File.realpath(root), DirectoryIndex: ["index.html"])
      url = "http://127.0.0.1:#{server.config.fetch(:Port)}/"
      if repositories
        require_relative "source_editor"
        require_relative "gallery"
        mutex = Mutex.new
        server.mount_proc("/api/attachment") do |request, response|
          response["Content-Type"] = "application/json"
          expected = url.delete_suffix("/")
          if request.request_method != "POST" || request["origin"] != expected ||
             request["host"] != URI(expected).authority || request["x-manyfold-edit"] != "1"
            response.status = 403
            response.body = JSON.generate(error: "local gallery origin required")
            next
          end
          begin
            raise Error, "invalid edit request" if request.body.to_s.bytesize > 16_384
            data = JSON.parse(request.body)
            mutex.synchronize do
              SourceEditor.save(repositories, data) { Gallery.build(repositories, root, animation_compiler: compiler) }
            end
            response.body = JSON.generate(ok: true)
          rescue Error, ArgumentError, KeyError, JSON::ParserError, SystemCallError => e
            response.status = 422
            response.body = JSON.generate(error: e.message)
          end
        end
      end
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
