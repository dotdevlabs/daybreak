require "test_helper"
require_relative "../../support/assistant_transport"

class Api::EventsControllerTest < ActionDispatch::IntegrationTest
  include AssistantTransport
  setup do
    @account = Account.create!
    @token = @account.api_tokens.create!.token
  end

  test "GET /api/events without token returns 401" do
    get api_events_url
    assert_response :unauthorized
  end

  test "GET /api/events with invalid token returns 401" do
    get api_events_url, headers: { "Authorization" => "Bearer wrong_token" }
    assert_response :unauthorized
  end

  test "GET /api/events with valid token begins SSE stream" do
    wire = read_agent_stream(api_events_path, @token, after: "connected")
    assert_equal({ "status" => "connected" }, ContractCoverage.decode_sse(wire).first.fetch("data"))
  end
end
