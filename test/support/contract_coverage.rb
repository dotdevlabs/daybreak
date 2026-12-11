require "fileutils"
require "tmpdir"
require_relative "contract_schema_inventory"

module ContractCoverage
  JSON_MEDIA = /(?:\/json|\+json)\z/
  ROOT = Rails.root.join("tmp/contract")
  FileUtils.mkdir_p(ROOT)
  OBSERVATIONS = Dir.mktmpdir("observations-", ROOT)
  PARENT_PID = Process.pid

  module IntegrationRequests
    def process(*, **)
      super.tap { ContractCoverage.observe_http(request, response) }
    end
  end

  class << self
    def observe_http(request, response)
      path = request.path.delete_suffix(".json")
      endpoint = [ request.request_method, path ]
      operation, pointer = ApiContract.operations[endpoint] || ApiContract.operations[[ endpoint.first, request.path ]]
      return unless operation

      collect(operation.fetch("operationId")) do |hits, errors|
        response_pointer = observe_response(operation, pointer, response, hits, errors)
        success = response.status.in?(200..299)
        observe_request(operation, pointer, request.media_type, request.raw_post, hits, errors, required: success)
        observe_inputs(operation, pointer, request, hits, errors, required: success)
        observe_security(operation, pointer, request, hits, errors) if success
        if response_pointer && response.media_type == "text/event-stream"
          record_frames(response.body, response_pointer, hits, errors)
        end
      end
    end

    def observe_frames(wire)
      pointer = events_response
      collect(pointer) { |hits, errors| record_frames(wire, pointer, hits, errors) }
    end

    def observe_webhook(name, request, response)
      pointer = ApiContract.pointer("webhooks", name, request.method.downcase)
      operation = ApiContract.resolve(pointer)
      collect(operation.fetch("operationId")) do |hits, errors|
        hits.add(pointer)
        status = response.code
        status = "default" if operation.fetch("responses").key?("default") && !operation.fetch("responses").key?(status)
        status_pointer = child(pointer, "responses", status)
        if operation.fetch("responses").key?(status)
          hits.add(status_pointer)
        else
          errors << "undocumented callback status #{status}"
        end
        observe_request(operation, pointer, request["Content-Type"], request.body, hits, errors, required: true)
      end
    end

    def decode_sse(wire)
      wire.split(/\r?\n\r?\n/).reject(&:blank?).map do |message|
        fields = message.lines(chomp: true).reject { |line| line.start_with?(":") }.map do |line|
          key, _, value = line.partition(":")
          [ key, value.delete_prefix(" ") ]
        end
        fields.each_with_object({}) do |(key, value), frame|
          case key
          when "data" then frame[key] = [ frame[key], value ].compact.join("\n")
          when "retry" then frame[key] = Integer(value, 10)
          else frame[key] = value
          end
        end.tap { |frame| frame["data"] = JSON.parse(frame.fetch("data")) }
      end
    end

    def report
      observed = Set.new
      mismatches = Set.new
      Dir.glob(File.join(OBSERVATIONS, "*.jsonl")).each do |file|
        File.foreach(file) do |line|
          entry = JSON.parse(line)
          observed.merge(entry.fetch("observed"))
          mismatches.merge(entry.fetch("mismatches"))
        end
      end
      inventories = self.inventories
      expected = inventories.values.reduce(Set.new, :|)
      uncovered = expected - observed
      full_suite = full_suite?
      report = {
        full_suite: full_suite,
        expected: expected.size,
        observed: (expected & observed).size,
        operations: ApiContract.operations.size,
        statuses: expected.count { |pointer| pointer.match?(%r{/responses/[^/]+\z}) },
        inventories: inventories.transform_values { |nodes| { expected: nodes.size, observed: (nodes & observed).size } },
        uncovered: uncovered.sort,
        mismatches: mismatches.sort
      }
      report_name = full_suite ? "coverage_report.json" : "coverage_partial_report.json"
      ROOT.join(report_name).write(JSON.pretty_generate(report) + "\n")
      FileUtils.remove_entry(OBSERVATIONS)
      puts "\nAPI contract coverage #{JSON.generate(report.except(:uncovered, :mismatches))}" if full_suite
      return unless full_suite && (uncovered.any? || mismatches.any?)

      abort "API contract coverage failed\n#{(uncovered.sort.map { |pointer| "Uncovered #{pointer}" } + mismatches.sort).join("\n")}"
    end

    def inventory
      inventories.values.reduce(Set.new, :|)
    end

    def inventories
      groups = %i[operations statuses inputs response_headers schema_nodes].index_with { Set.new }
      schemas = groups.fetch(:schema_nodes)
      operations = ApiContract.operations.values + ApiContract.document.fetch("webhooks", {}).flat_map do |name, methods|
        methods.map { |verb, operation| [ operation, ApiContract.pointer("webhooks", name, verb) ] }
      end
      operations.each do |operation, pointer|
        groups.fetch(:operations).add(pointer)
        body_expectations(operation.fetch("requestBody", {}), child(pointer, "requestBody"), schemas)
        operation.fetch("parameters", []).each_index do |index|
          schema = child(pointer, "parameters", index, "schema")
          groups.fetch(:inputs).add(schema)
          ContractSchemaInventory.expected(schema, schemas)
        end
        security(operation).flat_map(&:keys).each do |name|
          groups.fetch(:inputs).add(child(pointer, "@security", name))
        end
        operation.fetch("responses").each do |status, response|
          status_pointer = child(pointer, "responses", status)
          groups.fetch(:statuses).add(status_pointer)
          body_expectations(response, status_pointer, schemas)
          response.fetch("headers", {}).each_key do |name|
            schema = child(status_pointer, "headers", name, "schema")
            groups.fetch(:response_headers).add(schema)
            ContractSchemaInventory.expected(schema, schemas)
          end
          response.fetch("x-sse-frames", {}).each_key do |event|
            ContractSchemaInventory.expected(child(status_pointer, "x-sse-frames", event), schemas)
          end
        end
      end
      ApiContract.document.dig("components", "schemas").each_key do |schema|
        ContractSchemaInventory.expected(ApiContract.schema_ref(schema), schemas)
      end
      groups
    end

    private

    def full_suite?
      return false unless Rails::TestUnit::Runner.filters.empty?
      return false if ARGV.any? { |arg| arg.match?(/\A(?:-n|-e|--name|--exclude)/) }
      return false if ENV["DEFAULT_TEST"] || ENV["DEFAULT_TEST_EXCLUDE"]

      required = Dir.glob(Rails.root.join("test/**/*_test.rb")) -
        Dir.glob(Rails.root.join("test/{system,dummy,fixtures}/**/*_test.rb"))
      required.all? { |path| $LOADED_FEATURES.include?(path) }
    end

    def body_expectations(message, pointer, expected)
      message.fetch("content", {}).each_key do |media|
        ContractSchemaInventory.expected(child(pointer, "content", media, "schema"), expected)
      end
    end

    def child(...)
      ContractSchemaInventory.child(...)
    end

    def collect(label)
      hits = Set.new
      errors = []
      yield hits, errors
      errors.map! { |error| "#{label}: #{error}" }
      File.open(File.join(OBSERVATIONS, "#{Process.pid}.jsonl"), "a") do |file|
        file.puts(JSON.generate(observed: hits.to_a, mismatches: errors))
      end
      raise Minitest::Assertion, errors.join("\n") if errors.any?
    end

    def observe_response(operation, pointer, response, hits, errors)
      hits.add(pointer)
      status = response.status.to_s
      definition = operation.fetch("responses")[status]
      unless definition
        errors << "undocumented response status #{status}"
        return
      end

      status_pointer = child(pointer, "responses", status)
      hits.add(status_pointer)
      content = definition.fetch("content", {})
      if content.empty?
        errors << "unexpected response body for #{status}" unless response.body.empty?
      elsif content.key?(response.media_type)
        schema = child(status_pointer, "content", response.media_type, "schema")
        structured = response.media_type.match?(JSON_MEDIA) && content.dig(response.media_type, "x-body-encoding") != "raw"
        value = structured ? JSON.parse(response.body) : response.body
        validate(schema, value, hits, errors)
        observe_self_links(value, errors) if response.media_type == "application/vnd.api+json"
      else
        errors << "unexpected response media type #{response.media_type.inspect} for #{status}"
      end
      definition.fetch("headers", {}).each do |name, header|
        value = response.headers[name]
        if value
          validate(child(status_pointer, "headers", name, "schema"), value, hits, errors)
        elsif header["required"]
          errors << "missing response header #{name} for #{status}"
        end
      end
      status_pointer
    rescue JSON::ParserError
      errors << "invalid JSON response for #{status}"
      nil
    end

    def observe_request(operation, pointer, media, body, hits, errors, required:)
      definition = operation["requestBody"]
      return unless definition

      if definition.fetch("content").key?(media)
        schema = child(pointer, "requestBody", "content", media, "schema")
        value = media.match?(JSON_MEDIA) ? JSON.parse(body) : body
        validate(schema, value, hits, required ? errors : [])
      elsif required && (definition["required"] || body.present?)
        errors << "unexpected request media type #{media.inspect}"
      end
    rescue JSON::ParserError
      errors << "accepted malformed JSON request" if required
    end

    def observe_inputs(operation, pointer, request, hits, errors, required:)
      operation.fetch("parameters", []).each_with_index do |parameter, index|
        name = parameter.fetch("name")
        source = parameter.fetch("in")
        value = case source
        when "header" then request.headers[name]
        when "query" then request.query_parameters[name]
        when "path" then request.path_parameters[name.to_sym]
        when "cookie" then request.cookies[name]
        end
        if value
          validate(child(pointer, "parameters", index, "schema"), value, hits, required ? errors : [])
        elsif required && parameter["required"] && enforce_parameter?(name, request)
          errors << "missing required request #{source} #{name}"
        end
      end
    end

    def enforce_parameter?(name, request)
      # Rails disables forgery protection in ordinary tests. The contract suite
      # also makes a browser request with protection enabled and a real token.
      name != "X-CSRF-Token" || request.controller_instance.allow_forgery_protection
    end

    def security(operation)
      operation.fetch("security", ApiContract.document.fetch("security", []))
    end

    def observe_security(operation, pointer, request, hits, errors)
      alternatives = security(operation)
      return if alternatives.empty?

      matched = alternatives.select do |alternative|
        alternative.keys.all? do |name|
          scheme = ApiContract.document.dig("components", "securitySchemes", name)
          case scheme.values_at("type", "in")
          when [ "http", nil ]
            request.headers["Authorization"]&.match?(/\A#{Regexp.escape(scheme.fetch('scheme'))} +\S+\z/i)
          when [ "apiKey", "cookie" ]
            request.cookies[scheme.fetch("name")].present?
          when [ "apiKey", "header" ]
            request.headers[scheme.fetch("name")].present?
          when [ "apiKey", "query" ]
            request.query_parameters[scheme.fetch("name")].present?
          else
            false
          end
        end
      end
      errors << "successful request lacked documented credentials" if matched.empty?
      matched.flat_map(&:keys).each { |name| hits.add(child(pointer, "@security", name)) }
    end

    def events_response
      ApiContract.operations.values.each do |operation, pointer|
        operation.fetch("responses").each do |status, response|
          return child(pointer, "responses", status) if response.key?("x-sse-frames")
        end
      end
      raise "No SSE response is documented"
    end

    def record_frames(wire, pointer, hits, errors)
      expected_frames = ApiContract.resolve(pointer).fetch("x-sse-frames")
      decode_sse(wire).each do |frame|
        name = frame["event"]
        if expected_frames.key?(name)
          validate(child(pointer, "x-sse-frames", name), frame, hits, errors)
        else
          errors << "undocumented SSE event #{name.inspect}"
        end
      end
    rescue JSON::ParserError, KeyError, ArgumentError
      errors << "invalid SSE fields or JSON data"
    end

    def validate(pointer, value, hits, errors)
      violations = ApiContract.validator(pointer).validate(value).to_a
      if violations.empty?
        hits.merge(ContractSchemaInventory.observe(pointer, value))
      else
        errors.concat(violations.map { |violation| "#{pointer} #{violation.fetch('error')}" })
      end
    end

    def observe_self_links(value, errors)
      return unless value.is_a?(Hash)

      resources = value["data"].is_a?(Array) ? value["data"] : [ value["data"] ].compact
      [ value, *resources ].each do |node|
        link = node.dig("links", "self")
        errors << "self link has no documented GET: #{link}" if link && !ApiContract.operations.key?([ "GET", link ])
      end
    end
  end
end

ActionDispatch::Integration::Session.prepend(ContractCoverage::IntegrationRequests)
Minitest.after_run { ContractCoverage.report if Process.pid == ContractCoverage::PARENT_PID }
