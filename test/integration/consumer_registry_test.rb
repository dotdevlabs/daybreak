require "test_helper"
require_relative "../support/assistant_protocol_harness"

class ConsumerRegistryTest < ActionDispatch::IntegrationTest
  test "registered consumers accept this revision's published contract" do
    get "/widget_contract.json"
    assert_response :ok
    producer = ApiContract.metadata.merge(
      revision: ApiContract::GitBaseline.head,
      commit: ApiContract::GitBaseline.committed_spec? ? ApiContract::GitBaseline.head : nil,
      phase: ENV["GITHUB_EVENT_NAME"] == "push" && ENV["GITHUB_REF"] == "refs/heads/main" ? "merged" : "candidate"
    ).except(:producer_commit)
    registry = ApiContract::ConsumerRegistry.new(context: self, artifact: JSON.parse(response.body), producer: producer,
      assertion_error: Minitest::Assertion)
    results = registry.run
    Rails.root.join("tmp/contract/consumer_runs.json").write(JSON.pretty_generate(results) + "\n")
    puts "\nAPI contract consumers #{JSON.generate(results)}"
    assert_includes results.map { |result| result.fetch(:client) }, "assistant-protocol-harness"
    assert_empty results.reject { |result| result.fetch(:result) == "passed" }, JSON.pretty_generate(results)
  end
end
