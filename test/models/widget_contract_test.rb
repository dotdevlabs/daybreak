require "test_helper"

class WidgetContractTest < ActiveSupport::TestCase
  test "committed publications match the current OpenAPI bytes" do
    ApiContract::Publication.new.files.each do |path, expected|
      assert_equal expected.b, Rails.root.join(path).binread, "Run bin/rails api_contract:generate"
    end
  end

  test "the build stamps both publications with the producer commit" do
    revision = "a" * 40
    files = ApiContract::Publication.new(producer_commit: revision).files
    metadata = JSON.parse(files.fetch(ApiContract::Publication::ARTIFACT)).fetch("x-contract")
    assert_equal revision, metadata.fetch("producer_commit")
    assert_equal Digest::SHA256.hexdigest(ApiContract::PATH.binread), metadata.fetch("sha256")
    assert_equal ApiContract.version, metadata.fetch("version")
    assert_includes files.fetch(ApiContract::Publication::REFERENCE), revision
  end

  test "published references resolve and examples validate against the transport envelope" do
    contract = JSON.parse(Rails.root.join(ApiContract::Publication::ARTIFACT).read)
    validator = JSONSchemer.schema(contract)
    assert validator.valid_schema?
    assert_equal ApiContract.widget_types.sort, contract.fetch("x-widgets").keys.sort
    walk(contract) do |node, keys|
      validator.ref(node.fetch("$ref")) if node.key?("$ref")
      node.fetch("examples", []).each do |example|
        assert_schema validator.ref(ApiContract.pointer(*keys)), example
      end
    end
    contract.fetch("x-widgets").each do |type, ref|
      definition = contract.fetch("$defs").fetch(ref.split("/").last)
      examples = definition.fetch("examples")
      assert examples.any?
      examples.each do |example|
        assert_schema validator, ApiContract.widget_request(type, example)
        message = WidgetMessage.new(type: type, data: example)
        assert message.valid?, message.errors.inspect
      end
    end
    contract.dig("x-outbound", "events").each_value { |ref| validator.ref(ref) }
    validator.ref(contract.dig("x-outbound", "callback"))
  end

  test "a widget request constraint beside a reference is published and requires a major bump" do
    properties = ApiContract.resolve(ApiContract.schema_ref("LongTermGoalsMessage")).fetch("properties")
    original = properties.fetch("data")
    example = ApiContract.widget_schema("long_term_goals").fetch("examples").first
    one_goal = ApiContract.widget_request("long_term_goals", example)
    two_goals = ApiContract.widget_request("long_term_goals", example * 2)
    request_ref = ApiContract.schema_ref("WidgetMessageRequest")
    assert JSONSchemer.openapi(ApiContract.document).ref(request_ref).valid?(two_goals)

    properties["data"] = original.merge("maxItems" => 1)
    candidate = ApiContract.document.deep_dup
    candidate.fetch("info").merge!(
      "version" => "2.0.1",
      "x-changelog" => [ { "version" => "2.0.1", "level" => "patch", "summary" => "Limit long-term goals" } ]
    )

    artifact = ApiContract::Publication.new.widget_contract
    runtime = JSONSchemer.openapi(candidate).ref(request_ref)
    published = JSONSchemer.schema(artifact)
    [ runtime, published ].each do |validator|
      assert validator.valid?(one_goal)
      assert_not validator.valid?(two_goals)
    end
    catalog = WidgetCatalog.all.find { |widget| widget.id == "long_term_goals" }
    assert JSONSchemer.schema(catalog.schema).valid?(example)
    assert_not JSONSchemer.schema(catalog.schema).valid?(example * 2)

    report = ApiContract::Compatibility.compare(ApiContract.bytes, YAML.dump(candidate))
    assert_equal "major", report.fetch(:level)
    assert_includes report.fetch(:errors), "Version 2.0.1 must increase from 2.0.0 by at least major"
    assert report.fetch(:changes).any? { |change| change.fetch(:node).include?("reference siblings maxItems") }
  ensure
    properties["data"] = original if original
  end

  test "OpenAPI references resolve and examples match their schemas" do
    openapi = JSONSchemer.openapi(ApiContract.document)
    assert openapi.valid?, openapi.validate.to_a.inspect
    walk(ApiContract.document) do |node, keys|
      openapi.ref(node.fetch("$ref")) if node["$ref"].is_a?(String)
      if node["examples"].is_a?(Array)
        node.fetch("examples").each { |example| assert_schema openapi.ref(ApiContract.pointer(*keys)), example }
      end
      if node.key?("schema") && node.key?("example")
        assert_schema openapi.ref(ApiContract.pointer(*keys, "schema")), node.fetch("example")
      end
      if node.key?("schema") && node["examples"].is_a?(Hash)
        node.fetch("examples").each_value do |example|
          assert_schema openapi.ref(ApiContract.pointer(*keys, "schema")), example.fetch("value")
        end
      end
    end
  end

  private

  def assert_schema(validator, example)
    errors = validator.validate(example).to_a
    assert_empty errors, errors.map { |error| error.fetch("error") }.join("\n")
  end

  def walk(node, keys = [], &block)
    case node
    when Hash
      yield node, keys
      node.each { |key, child| walk(child, [ *keys, key ], &block) unless %w[example examples].include?(key) }
    when Array
      node.each_with_index { |child, index| walk(child, [ *keys, index ], &block) }
    end
  end
end
