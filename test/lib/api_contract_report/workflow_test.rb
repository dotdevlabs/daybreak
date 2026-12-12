require "minitest"
require "yaml"

class ContractReportWorkflowTest < Minitest::Test
  def test_publishes_after_test_failure_and_preserves_original_exit_status
    workflow = YAML.safe_load_file(File.expand_path("../../../.github/workflows/contract-report.yml", __dir__))
    assert_equal({ "contents" => "read", "checks" => "write" }, workflow.fetch("permissions"))
    steps = workflow.dig("jobs", "report", "steps")
    test_step = steps.find { |step| step.fetch("name").include?("full Rails suite") }
    assert_includes test_step.fetch("run"), 'echo "TEST_EXIT_STATUS=$test_status"'
    publish = steps.find { |step| step.fetch("name").start_with?("Publish reports") }
    assert_includes publish.fetch("if"), "always()"
    assert_includes steps.last.fetch("run"), 'exit "${TEST_EXIT_STATUS:-1}"'
  end
end
