require_relative "assistant_transport"

class AssistantProtocolHarness
  include AssistantTransport

  def initialize(context:, artifact:, producer:)
    @client = context
    @artifact = artifact
    @producer = producer
    @validator = JSONSchemer.schema(@artifact)
  end

  def run
    check_publication
    user = User.create!(email_address: "protocol-harness@example.com", verified_at: Time.current)
    token = user.account.api_tokens.create!.token
    widget_updates = send_widgets(token)
    frames = exercise_delivery(user, token)
    { widget_updates: widget_updates, sse_events: frames.map { |frame| frame.fetch("event") }, callbacks: 1 }
  end

  private

  def check_publication
    metadata = @artifact.fetch("x-contract")
    check(metadata.values_at("version", "sha256") == @producer.values_at(:version, :sha256), "Published contract identity differs from the producer")
    build_commit = metadata["producer_commit"]
    check(!build_commit || build_commit == @producer[:commit], "Published contract was stamped with a different commit")
  end

  def send_widgets(token)
    envelope = definition(@artifact.fetch("$ref"))
    resource_type = envelope.dig("properties", "data", "properties", "type", "const")
    @artifact.fetch("x-widgets").map do |type, ref|
      payload = definition(ref).fetch("examples").first
      body = { "data" => { "type" => resource_type, "attributes" => { "widget_type" => type, "data" => payload } } }
      check(@validator.valid?(body), "Published example does not validate for #{type}")
      request(@artifact.fetch("x-widget-endpoint"), body, token)
      check(@client.response.status == 201, "Widget #{type} returned #{@client.response.status}")
      check(@client.response.parsed_body.dig("data", "attributes", "widget_type") == type, "Wrong resource returned for #{type}")
      type
    end
  end

  def exercise_delivery(user, token)
    outbound = @artifact.fetch("x-outbound")
    callback_url = "https://protocol-harness.example.com/actions"
    request(outbound.fetch("registration_endpoint"), {
      "data" => { "type" => "agent_registrations", "attributes" => { "callback_url" => callback_url } }
    }, token)
    check(@client.response.status == 201, "Callback registration returned #{@client.response.status}")

    @client.sign_in_as(user)
    item_ref = @artifact.dig("x-widgets", "action_items")
    item = definition(item_ref).fetch("examples").first.fetch("personal").first
    completion = item.slice("text", "priority", "link").merge("context" => "personal")
    events_path = outbound.fetch("events_endpoint").split(" ", 2).last
    capture_callbacks do |callbacks|
      frames = decode_frames(read_agent_stream(events_path, token) { complete(completion) }, outbound.fetch("events"))
      check(callbacks.empty?, "Callback ran while the stream was active")
      complete(completion)
      check(callbacks.one?, "Expected one callback after stream disconnect")
      host, message, response = callbacks.first
      check(host == URI(callback_url).host && message.path == URI(callback_url).path, "Callback went to the wrong endpoint")
      ContractCoverage.observe_webhook("actionCallback", message, response)
      action = JSON.parse(message.body)
      check(@validator.ref(outbound.fetch("callback")).valid?(action), "Callback action does not match the published schema")
      check(action == frames.last.fetch("data"), "Callback and SSE actions differ")
      check(action.dig("data", "item") == completion.except("context"), "Action does not describe the completed item")
      frames
    end
  end

  def decode_frames(wire, definitions)
    frames = ContractCoverage.decode_sse(wire)
    check(frames.map { |frame| frame["event"] } == %w[connected ping action], "Unexpected SSE frame sequence")
    frames.each do |frame|
      event = frame.fetch("event")
      check(@validator.ref(definitions.fetch(event)).valid?(frame), "SSE #{event} frame does not match the published schema")
    end
    frames
  end

  def request(endpoint, body, token)
    verb, path = endpoint.split(" ", 2)
    @client.public_send(verb.downcase, path, params: body, as: :jsonapi, headers: { "Authorization" => "Bearer #{token}" })
  end

  def complete(input)
    @client.post("/dashboard/action_item_completions", params: input, as: :json)
    check(@client.response.status == 200, "Browser completion returned #{@client.response.status}")
  end

  def definition(pointer)
    @artifact.fetch("$defs").fetch(pointer.delete_prefix("#/$defs/"))
  end

  def check(condition, message)
    raise message unless condition
  end
end
