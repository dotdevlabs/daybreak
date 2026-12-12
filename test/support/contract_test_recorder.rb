require "fileutils"
require "json"
require "minitest"

module ContractTestRecorder
  OUTCOMES = { "." => "passed", "F" => "failed", "E" => "errored", "S" => "skipped" }.freeze

  def self.minitest_plugin_init(_options)
    Minitest.reporter << Reporter.new
  end

  class Reporter < Minitest::AbstractReporter
    def start
      @root = Dir.pwd
      @tests = []
    end

    def record(result)
      path, line = result.source_location
      # Assertion messages can contain request headers, response bodies and credentials.
      entry = {
        class: result.class_name, name: result.name, outcome: OUTCOMES.fetch(result.result_code),
        assertions: result.assertions, seconds: result.time,
        file: path&.start_with?("#{@root}/") ? path.delete_prefix("#{@root}/") : nil,
        line: line, failure_types: result.failures.map { |failure| failure.error.class.name }
      }
      synchronize { @tests << entry }
    end

    def report
      totals = OUTCOMES.values.to_h { |outcome| [ outcome, @tests.count { |test| test[:outcome] == outcome } ] }
      totals.merge!(tests: @tests.size, assertions: @tests.sum { |test| test[:assertions] })
      destination = File.join(@root, "tmp/contract")
      FileUtils.mkdir_p(destination)
      File.write(File.join(destination, "test_results.json"), JSON.pretty_generate(
        totals: totals, tests: @tests.sort_by { |test| test.values_at(:class, :name) }
      ) + "\n")
    end
  end
end

Minitest.register_plugin(ContractTestRecorder)
