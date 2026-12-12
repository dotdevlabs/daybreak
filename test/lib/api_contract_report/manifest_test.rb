require "minitest"
require "fileutils"
require "tmpdir"
require_relative "../../../lib/api_contract_report/manifest"

class ContractReportManifestTest < Minitest::Test
  def test_labels_regenerated_partial_failure_and_redacts_runtime_details
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "docs"))
      File.write(File.join(root, "docs/api_spec.yaml"), "version: &version '2.0.0'\ninfo: { version: *version }\n")
      report_dir = File.join(root, "tmp/contract")
      FileUtils.mkdir_p(report_dir)
      File.write(File.join(report_dir, "coverage_partial_report.json"), JSON.generate(
        full_suite: false, mismatches: [ "showThing: self link has no documented GET: /secret" ]
      ))
      File.write(File.join(report_dir, "test_results.json"), JSON.generate(note: "Bearer fake-token private-value"))
      tested, base, overlay = %w[a b c].map { |character| character * 40 }
      manifest = ApiContractReport::Manifest.new(root: root, env: {
        "TESTED_SHA" => tested, "OVERLAY_SHA" => overlay, "CONTRACT_BASE_REF" => base, "REPORT_PHASE" => "merged",
        "REPORT_SUITE" => "partial", "TEST_EXIT_STATUS" => "7", "DRIFT_EXIT_STATUS" => "0", "GITHUB_TOKEN" => "private-value"
      })
      assert_equal [ tested, base, overlay, "regenerated", "merged", false, 7 ],
        manifest.metadata.values_at(:tested_sha, :baseline_sha, :overlay_sha, :evidence, :phase, :full_suite, :test_exit_status)
      assert_equal %w[semver_report.json consumer_runs.json], manifest.metadata.fetch(:missing)
      refute_match(/Bearer|private-value|\/secret/, manifest.reports.values.join)
      refute manifest.successful?
    end
  end
end
