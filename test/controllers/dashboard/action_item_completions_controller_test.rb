require "test_helper"

class Dashboard::ActionItemCompletionsControllerTest < ActionDispatch::IntegrationTest
  def post_completion(params = {})
    post dashboard_action_item_completions_url,
         params: { context: "personal", text: "Call dentist", priority: "high" }.merge(params).to_json,
         headers: { "Content-Type" => "application/json" }
  end

  setup do
    user = users(:alice)
    @account = user.account
    @sink = StringIO.new
    @stream = ActionController::Live::SSE.new(@sink, retry: 5000, event: "action")
    AgentPushRegistry.instance.register(@account.id, @stream)
    sign_in_as(user)
  end

  teardown do
    AgentPushRegistry.instance.unregister(@account.id, @stream)
  end

  test "POST /dashboard/action_item_completions returns 200" do
    post_completion
    assert_response :ok
  end

  test "POST /dashboard/action_item_completions delivers outbound message with correct data" do
    post_completion(context: "work", text: "Review PR", priority: "medium")
    captured = ContractCoverage.decode_sse(@sink.string).first.fetch("data")

    assert_equal "action_items", captured["type"]
    assert_equal "item_completed", captured["action"]
    assert_equal "work", captured.dig("data", "context")
    assert_equal "Review PR", captured.dig("data", "item", "text")
    assert_equal "medium", captured.dig("data", "item", "priority")
  end

  test "POST /dashboard/action_item_completions omits nil priority from item data" do
    post_completion(priority: nil)
    captured = ContractCoverage.decode_sse(@sink.string).first.fetch("data")

    assert_not captured.dig("data", "item").key?("priority")
  end

  test "POST /dashboard/action_item_completions includes link in outbound message when present" do
    post_completion(link: "https://example.com/pr")
    captured = ContractCoverage.decode_sse(@sink.string).first.fetch("data")
    assert_equal "https://example.com/pr", captured.dig("data", "item", "link")
  end

  test "POST /dashboard/action_item_completions omits link from outbound message when absent" do
    post_completion
    captured = ContractCoverage.decode_sse(@sink.string).first.fetch("data")
    assert_not captured.dig("data", "item").key?("link")
  end
end
