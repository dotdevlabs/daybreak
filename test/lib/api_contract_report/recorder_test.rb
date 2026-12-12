require "minitest"
require "json"
require "open3"
require "tmpdir"

class ContractReportRecorderTest < Minitest::Test
  def test_records_parallel_test_results_without_assertion_messages
    recorder = File.expand_path("../../support/contract_test_recorder", __dir__)
    source = <<~RUBY
      require "minitest/autorun"
      class ExampleTest < Minitest::Test
        parallelize_me!
        def test_pass
          assert true
        end
        def test_fail
          flunk "PRIVATE_ASSERTION_DETAIL"
        end
        def test_skip
          skip "PRIVATE_ASSERTION_DETAIL"
        end
        def test_error
          raise "PRIVATE_ASSERTION_DETAIL"
        end
      end
    RUBY

    Dir.mktmpdir do |dir|
      output, status = Open3.capture2e(RbConfig.ruby, "-rbundler/setup", "-r", recorder, "-e", source,
        chdir: dir, unsetenv_others: false)
      assert_equal 1, status.exitstatus, output
      bytes = File.read(File.join(dir, "tmp/contract/test_results.json"))
      report = JSON.parse(bytes)
      assert_equal({ "passed" => 1, "failed" => 1, "errored" => 1, "skipped" => 1, "tests" => 4, "assertions" => 2 }, report.fetch("totals"))
      assert_equal %w[test_error test_fail test_pass test_skip], report.fetch("tests").map { |test| test.fetch("name") }
      assert_equal 0, bytes.scan("PRIVATE_ASSERTION_DETAIL").size
    end
  end
end
