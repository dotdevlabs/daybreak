require "minitest"
require "stringio"
require "tmpdir"
require_relative "../../../lib/api_contract_report/cli"

class ContractReportCLITest < Minitest::Test
  def test_missing_required_reports_still_publish_available_evidence_and_a_failed_index
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "docs"))
      File.write(File.join(root, "docs/api_spec.yaml"), "info: { version: '2.0.0' }\n")
      report_dir = File.join(root, "tmp/contract")
      FileUtils.mkdir_p(report_dir)
      File.write(File.join(report_dir, "test_results.json"), "{}\n")
      out = File.join(root, "checks")
      output = StringIO.new
      env = { "TESTED_SHA" => "a" * 40, "CONTRACT_BASE_REF" => "b" * 40, "REPORT_PHASE" => "candidate",
              "TEST_EXIT_STATUS" => "0", "DRIFT_EXIT_STATUS" => "0" }

      assert_equal 1, ApiContractReport::CLI.run([ "--dry-run", "--out", out ], env: env, root: root, output: output)
      index = JSON.parse(File.read(File.join(out, output.string.strip)))
      assert_equal "failure", index.fetch("conclusion")
      manifest_parts = JSON.parse(index.dig("output", "text")).dig("manifest", "parts")
      part = JSON.parse(File.read(File.join(out, manifest_parts.fetch(0))))
      manifest = JSON.parse(JSON.parse(part.dig("output", "text")).fetch("content"))
      assert_includes manifest.fetch("missing"), "semver_report.json"
      assert_equal [ "test_results.json" ], manifest.fetch("files").map { |file| file.fetch("name") }
    end
  end
end
