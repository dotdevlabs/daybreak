require "net/http"
require "timeout"

module AssistantTransport
  module LiveRackPeer
    private

    def new_controller_thread(&block)
      if Thread.current[:daybreak_streaming_peer]
        original_new_controller_thread(&block)
      else
        super
      end
    end

    def clean_up_thread_locals(locals, thread)
      if Thread.current[:daybreak_streaming_peer]
        original_clean_up_thread_locals(locals, thread)
      else
        super
      end
    end
  end
  Api::EventsController.prepend(LiveRackPeer)

  module CallbackCapture
    def request(message, *)
      capture = Thread.current[:daybreak_callback_capture]
      capture ? capture.call(self, message) : super
    end
  end
  Net::HTTP.prepend(CallbackCapture)

  def capture_callbacks
    callbacks = []
    Thread.current[:daybreak_callback_capture] = lambda do |http, request|
      reply = Net::HTTPOK.new("1.1", "200", "OK")
      callbacks << [ http.address, request, reply ]
      reply
    end
    yield callbacks
  ensure
    Thread.current[:daybreak_callback_capture] = nil
  end

  # A streaming Rack peer reads complete SSE packets and then disconnects.
  def read_agent_stream(path, token, after: "ping", &after_first)
    env = Rack::MockRequest.env_for(path, "HTTP_HOST" => "www.example.com",
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "HTTP_ACCEPT" => "text/event-stream")
    wire = +""
    status = headers = body = nil
    Thread.current[:daybreak_streaming_peer] = true
    Timeout.timeout(25, Timeout::Error) do
      status, headers, body = Rails.application.call(env)
      raise "SSE request returned #{status}" unless status == 200

      body.each do |chunk|
        wire << chunk
        next unless chunk.lines.any? { |line| line.chomp == "event: #{after}" }

        break unless after_first

        after_first.call
        after_first = nil
        after = "action"
      end
    end
    request = ActionDispatch::Request.new(env)
    response = ActionDispatch::TestResponse.new(status, headers, [ wire ])
    ContractCoverage.observe_http(request, response)
    wire
  rescue Timeout::Error => error
    raise error, "Timed out reading #{path} (status #{status.inspect}, #{wire.lines.grep(/^event:/).map(&:strip).join(', ')})"
  ensure
    body&.close
    Thread.current[:daybreak_streaming_peer] = nil
  end
end
