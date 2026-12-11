require "test_helper"

class ContractSemverTest < ActiveSupport::TestCase
  test "published contract changes use a sufficient semantic version against main" do
    base_revision, bytes = ApiContract::GitBaseline.read
    report = ApiContract::Compatibility.compare(bytes, ApiContract.bytes)
    evidence = report.merge(base_revision: base_revision, candidate_revision: ApiContract::GitBaseline.head)
    Rails.root.join("tmp/contract/semver_report.json").write(JSON.pretty_generate(evidence) + "\n")
    puts "\nAPI contract SemVer #{evidence.values_at(:base_version, :candidate_version).join(' → ')} (#{evidence.fetch(:level)})"
    assert_empty report.fetch(:errors), JSON.pretty_generate(evidence)
  end

  test "documentation changes require a patch bump" do
    before = contract("1.2.3")
    candidate = contract("1.2.4", "patch")
    candidate["info"]["description"] = "New wording"
    assert_level "patch", before, candidate
  end

  test "adding a route or an optional field to a closed request requires a minor bump" do
    before = contract("1.2.3")
    candidate = contract("1.3.0", "minor")
    candidate.fetch("paths")["/added"] = { "get" => { "responses" => { "200" => {} } } }
    candidate.dig("components", "schemas", "Payload", "properties")["unit"] = { "type" => "string" }
    assert_level "minor", before, candidate
  end

  test "tightening a referenced request requires a major bump and normalizes the historical version" do
    before = contract("1")
    candidate = contract("2.0.0", "major")
    candidate.dig("components", "schemas", "Payload", "required") << "label"
    report = assert_level "major", before, candidate
    assert_equal "1.0.0", report.fetch(:base_version)
    assert report.fetch(:changes).any? { |change| change.fetch(:node).include?("required fields") }
  end

  test "status removal and output nullability and header changes are breaking" do
    before = contract("1.2.3")
    after = contract("2.0.0", "major")
    response = before.dig("paths", "/items", "post", "responses", "201")
    response["headers"] = { "X-Receipt" => { "required" => true, "schema" => { "type" => "string" } } }
    before.dig("paths", "/items", "post", "responses")["422"] = {}
    [ before, after ].each do |spec|
      spec.dig("paths", "/items", "post", "responses", "201")["content"] = {
        "application/json" => { "schema" => { "type" => "string" } }
      }
    end
    after.dig("paths", "/items", "post", "responses", "201", "content", "application/json", "schema")["type"] = %w[string null]
    report = assert_level "major", before, after
    assert_equal 3, report.fetch(:changes).count { |change| change.fetch(:level) == "major" }
  end

  test "missing, invalid, unchanged, regressed and insufficient versions fail" do
    before = YAML.dump(contract("1.2.3"))
    [ nil, "01.2.3", "1.2.3", "1.2.2", "1.3.0", "1.2.3+build.2" ].each do |version|
      after = contract(version, "major")
      after.dig("components", "schemas", "Payload", "properties", "label")["minLength"] = 1
      report = ApiContract::Compatibility.compare(before, YAML.dump(after))
      assert_equal "major", report.fetch(:level)
      assert_not_empty report.fetch(:errors), "Accepted #{version.inspect}"
    end
  end

  test "identical bytes need no bump and a spec byte change cannot reuse the version" do
    before = YAML.dump(contract("1.2.3"))
    assert_equal "none", ApiContract::Compatibility.compare(before, before).fetch(:level)
    report = ApiContract::Compatibility.compare(before, before + "# Documentation comment\n")
    assert_equal "patch", report.fetch(:level)
    assert_not_empty report.fetch(:errors)
  end

  private

  def assert_level(level, before, after)
    report = ApiContract::Compatibility.compare(YAML.dump(before), YAML.dump(after))
    assert_equal level, report.fetch(:level)
    assert_empty report.fetch(:errors)
    report
  end

  def contract(version, level = nil)
    {
      "openapi" => "3.1.0",
      "info" => {
        "version" => version,
        "x-changelog" => [ { "version" => version, "level" => level, "summary" => "Sample", "migration" => [ "Update the client." ] } ]
      },
      "paths" => {
        "/items" => {
          "post" => {
            "requestBody" => { "required" => true, "content" => { "application/json" => { "schema" => { "$ref" => "#/components/schemas/Payload" } } } },
            "responses" => { "201" => {} }
          }
        }
      },
      "components" => {
        "schemas" => { "Payload" => { "type" => "object", "additionalProperties" => false, "properties" => { "label" => { "type" => "string" } }, "required" => [] } }
      }
    }
  end
end
