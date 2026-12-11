require "test_helper"

class ContractCoverageTest < ActionDispatch::IntegrationTest
  test "the public contract over HTTP matches the generated artifact" do
    get "/widget_contract.json"

    assert_response :ok
    assert_equal "application/json", response.media_type
    assert_equal Rails.root.join(ApiContract::Publication::ARTIFACT).binread, response.body.b
  end

  test "the public artifact supports conditional and range requests" do
    get "/widget_contract.json"
    last_modified = response.headers.fetch("Last-Modified")
    bytes = response.body.b
    get "/widget_contract.json", headers: { "If-Modified-Since" => last_modified }
    assert_response :not_modified

    get "/widget_contract.json", headers: { "Range" => "bytes=1-5" }
    assert_response :partial_content
    assert_equal bytes.byteslice(1, 5), response.body.b
    assert_equal "bytes 1-5/#{bytes.bytesize}", response.headers["Content-Range"]

    get "/widget_contract.json", headers: { "Range" => "bytes=1-5,10-15" }
    assert_response :partial_content
    assert_equal "application/json", response.media_type
    assert_includes response.body, "content-range: bytes 10-15/#{bytes.bytesize}"

    get "/widget_contract.json", headers: { "Range" => "bytes=#{bytes.bytesize}-" }
    assert_response :range_not_satisfiable
  end

  test "status reports a null migration version when the schema is unavailable" do
    ApplicationRecord.with_connection do |connection|
      original_search_path = connection.schema_search_path
      connection.transaction(requires_new: true) do
        connection.schema_search_path = "pg_catalog"
        get "/status"

        assert_response :ok
        assert_nil response.parsed_body.dig("data", "attributes", "db_version")
        raise ActiveRecord::Rollback
      end
    ensure
      connection.schema_search_path = original_search_path
    end
  end
end
