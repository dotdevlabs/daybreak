require "test_helper"
require_relative "../support/assistant_transport"

class OutboundContractTest < ActionDispatch::IntegrationTest
  include AssistantTransport

  setup do
    @user = users(:singleton)
    @other_account = users(:alice).account
    @account = @user.account
    @token = @account.api_tokens.create!.token
  end

  test "browser completion sends a real SSE action and falls back to the account callback on disconnect" do
    register_callback
    sign_in_as(@user)
    other_sink = StringIO.new
    other_stream = ActionController::Live::SSE.new(other_sink, retry: 5000, event: "action")
    AgentPushRegistry.instance.register(@other_account.id, other_stream)

    capture_callbacks do |callbacks|
      wire = read_agent_stream("/api/events", @token) { post_completion(valid_completion) }
      assert_empty callbacks
      frames = ContractCoverage.decode_sse(wire)
      assert_equal %w[connected ping action], frames.map { |frame| frame.fetch("event") }
      assert_action frames.last.fetch("data")

      post_completion(valid_completion)
      assert_equal 1, callbacks.size
      host, callback, reply = callbacks.first
      assert_equal "agent.example.com", host
      assert_equal "/daybreak/callback", callback.path
      ContractCoverage.observe_webhook("actionCallback", callback, reply)
      assert_action JSON.parse(callback.body)
    end
    assert_empty other_sink.string
  ensure
    AgentPushRegistry.instance.unregister(@other_account.id, other_stream) if other_stream
  end

  test "dashboard completion requires a browser session" do
    post "/dashboard/action_item_completions", params: valid_completion, as: :json
    assert_redirected_to root_url
  end

  test "the browser's CSRF token authorizes a completion and missing or invalid input does not deliver" do
    previous = ApplicationController.allow_forgery_protection
    ApplicationController.allow_forgery_protection = true
    register_callback
    sign_in_as(@user)
    get "/"
    csrf = Nokogiri::HTML(response.body).at_css('meta[name="csrf-token"]')["content"]

    capture_callbacks do |callbacks|
      post_completion({ context: "personal", text: "Read report", priority: nil, link: nil }, csrf: csrf)
      assert_equal 1, callbacks.size
      assert_equal({ "text" => "Read report" }, JSON.parse(callbacks.first[1].body).dig("data", "item"))

      post "/dashboard/action_item_completions", params: valid_completion, as: :json
      assert_response :unprocessable_entity
      post "/dashboard/action_item_completions", params: { context: "invalid", text: "Read report" }, as: :json,
        headers: { "X-CSRF-Token" => csrf }
      assert_response :unprocessable_entity
      assert_equal 1, callbacks.size
    end
  ensure
    ApplicationController.allow_forgery_protection = previous
  end

  private

  def register_callback
    post "/api/agent/registrations",
      params: { data: { type: "agent_registrations", attributes: { callback_url: "https://agent.example.com/daybreak/callback" } } },
      as: :jsonapi, headers: { "Authorization" => "Bearer #{@token}" }
    assert_response :created
  end

  def valid_completion
    { context: "work", text: "Read report", priority: "high", link: "https://example.com/report" }
  end

  def post_completion(input, csrf: nil)
    headers = csrf ? { "X-CSRF-Token" => csrf } : {}
    post "/dashboard/action_item_completions", params: input, as: :json, headers: headers
    assert_response :ok
  end

  def assert_action(action)
    assert_equal "action_items", action.fetch("type")
    assert_equal "item_completed", action.fetch("action")
    assert_equal "work", action.dig("data", "context")
    assert_equal valid_completion.except(:context).stringify_keys, action.dig("data", "item")
  end
end
