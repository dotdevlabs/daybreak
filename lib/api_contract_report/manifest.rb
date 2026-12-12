require "date"
require "json"
require "yaml"
require_relative "partitioner"

module ApiContractReport
  class Manifest
    REPORTS = %w[coverage_report.json coverage_partial_report.json semver_report.json consumer_runs.json test_results.json].freeze
    SHA = /\A[0-9a-f]{40}\z/

    attr_reader :metadata, :reports

    def initialize(root: Dir.pwd, env: ENV)
      @root = root
      @env = env
      @secrets = env.filter_map do |key, value|
        value if key.match?(/(?:TOKEN|SECRET|PASSWORD|KEY)\z/) && value.length >= 8
      end.uniq.sort_by { |value| -value.length }
      @reports = {}
      @invalid = []
      spec = File.read(File.join(root, "docs/api_spec.yaml"))
      contract = { "version" => YAML.safe_load(spec, permitted_classes: [ Date ], aliases: true).dig("info", "version").to_s,
                   "sha256" => Digest::SHA256.hexdigest(spec) }
      metadata_from_execution(contract)
      REPORTS.each { |name| read_report(name) }
      validate_identity
      identify_local_replay if overlay_snapshot?
      coverage = @reports.fetch("coverage_report.json", nil)
      @metadata[:full_suite] = !!(coverage && JSON.parse(coverage)["full_suite"] == true)
      @metadata[:required] = %w[test_results.json semver_report.json consumer_runs.json] +
        [ @env["REPORT_SUITE"] == "partial" ? "coverage_partial_report.json" : "coverage_report.json" ]
      @metadata[:missing] = @metadata.fetch(:required) - @reports.keys
      @invalid << "coverage suite scope mismatch" if coverage && (!@metadata[:full_suite] || @env["REPORT_SUITE"] == "partial")
      @metadata[:invalid] = @invalid
    end

    def successful?
      metadata[:test_exit_status] == 0 && metadata[:drift_exit_status] == 0 &&
        metadata[:missing].empty? && metadata[:invalid].empty?
    end

    private

    def overlay_snapshot?
      @metadata[:overlay_kind] == "recorder_git_blob" && @metadata.dig(:run, :id).nil?
    end

    def identify_local_replay
      bytes = @reports["consumer_runs.json"]
      return unless bytes

      started = JSON.parse(bytes).first&.fetch("ran_at", nil)
      @metadata[:run] = { id: "#{@metadata[:tested_sha]}@#{started}", attempt: 1, workflow: "Local historical replay", job: "Rails" }
    end

    def metadata_from_execution(contract)
      event = @env["GITHUB_EVENT_PATH"] ? JSON.parse(File.read(@env.fetch("GITHUB_EVENT_PATH"))) : {}
      tested = revision("TESTED_SHA")
      baseline = revision("CONTRACT_BASE_REF")
      overlay = revision("OVERLAY_SHA")
      phase = @env.fetch("REPORT_PHASE")
      raise ArgumentError, "Invalid report phase" unless %w[candidate merged].include?(phase)

      @metadata = {
        evidence: overlay ? "regenerated" : "ci",
        tested_sha: tested, overlay_sha: overlay, baseline_sha: baseline,
        overlay_kind: overlay && (@env["OVERLAY_KIND"] == "git_blob" ? "recorder_git_blob" : "commit"),
        pull_request_head_sha: event.dig("pull_request", "head", "sha"),
        contract: contract, phase: phase, event: @env["GITHUB_EVENT_NAME"],
        run: { id: @env["GITHUB_RUN_ID"], attempt: @env["GITHUB_RUN_ATTEMPT"],
               workflow: @env["GITHUB_WORKFLOW"], job: @env["GITHUB_JOB"] },
        test_exit_status: Integer(@env["TEST_EXIT_STATUS"], exception: false),
        drift_exit_status: Integer(@env["DRIFT_EXIT_STATUS"], exception: false)
      }
      @invalid << "missing exact tested or baseline revision" unless tested && baseline
    end

    def revision(key)
      value = @env[key]
      return if value.nil? || value.empty?

      raise ArgumentError, "Invalid revision in #{key}" unless SHA.match?(value)

      value
    end

    def read_report(name)
      path = File.join(@root, "tmp/contract", name)
      return unless File.file?(path)

      bytes = File.read(path, encoding: "UTF-8")
      data = JSON.parse(bytes)
      expected_type = name == "consumer_runs.json" ? Array : Hash
      raise TypeError unless data.is_a?(expected_type)

      sanitized = scrub(sanitize(name, data))
      @reports[name] = data == sanitized ? bytes : JSON.pretty_generate(sanitized) + "\n"
    rescue JSON::ParserError, TypeError, NoMethodError
      @invalid << name
    end

    def scrub(value)
      case value
      when String
        @secrets.reduce(value) { |text, secret| text.gsub(secret, "[redacted]") }
          .gsub(/\b(?:Bearer\s+[^\s"',]+|gh[pousr]_[A-Za-z0-9_]+|github_pat_[A-Za-z0-9_]+)/i, "[redacted]")
      when Hash
        value.to_h { |key, entry| [ scrub(key), scrub(entry) ] }
      when Array
        value.map { |entry| scrub(entry) }
      else
        value
      end
    end

    def sanitize(name, data)
      case name
      when "consumer_runs.json"
        data.map { |entry| entry.key?("error") ? entry.merge("error" => "[runtime diagnostic withheld]") : entry }
      when "coverage_report.json", "coverage_partial_report.json"
        return data unless data.key?("mismatches")

        data.merge("mismatches" => data.fetch("mismatches").map do |message|
          label, detail = message.split(": ", 2)
          pointer = detail.to_s[/\A(\#\/\S+) /, 1]
          [ label, pointer, "[runtime diagnostic withheld]" ].compact.join(" ")
        end)
      else
        data
      end
    end

    def validate_identity
      if (bytes = @reports["semver_report.json"])
        report = JSON.parse(bytes)
        unless report.values_at("candidate_revision", "base_revision") == @metadata.values_at(:tested_sha, :baseline_sha)
          @invalid << "semver report revision mismatch"
        end
      end

      if (bytes = @reports["consumer_runs.json"])
        entries = JSON.parse(bytes)
        unless entries.any? && entries.all? { |entry| matching_producer?(entry.fetch("producer", {})) }
          @invalid << "consumer report producer mismatch"
        end
      end
    end

    def matching_producer?(producer)
      producer.values_at("revision", "commit", "phase") == [ @metadata[:tested_sha], @metadata[:tested_sha], @metadata[:phase] ] &&
        producer.slice("version", "sha256") == @metadata[:contract]
    end
  end
end
