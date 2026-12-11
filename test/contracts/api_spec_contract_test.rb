require "test_helper"
require_relative "../support/assistant_transport"

class ApiSpecContractTest < ActionDispatch::IntegrationTest
  include AssistantTransport
  setup do
    @account = Account.create!
    @token = @account.api_tokens.create!.token
  end

  def auth_headers
    { "Authorization" => "Bearer #{@token}", "Content-Type" => "application/vnd.api+json" }
  end

  test "the Rails and public routes match the API and browser route inventories" do
    routes = Rails.application.routes.routes.map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      "#{route.verb.presence || 'MOUNT'} #{path}"
    end
    operations = ApiContract.operations.map do |(method, path), (definition, _)|
      if definition["x-boundary"] == "static-artifact"
        assert_equal "GET", method
        assert Rails.public_path.join(path.delete_prefix("/")).file?, "Missing public artifact #{path}"
        routes << "#{method} #{path}"
      end
      "#{method} #{path}"
    end
    inventory = operations + ApiContract.document.fetch("x-browser-routes").values.flatten
    assert_equal inventory.uniq, inventory, "A route is listed more than once"
    assert_equal routes.to_set, inventory.to_set
  end

  test "schemas declare a concrete shape and the inventory covers every operation" do
    inventory = ContractCoverage.inventory
    ApiContract.operations.each_value do |_operation, pointer|
      assert_includes inventory, pointer
    end
    ContractCoverage.inventories.fetch(:schema_nodes).each do |pointer|
      next if pointer.include?("/@")

      node = ApiContract.resolve(pointer)
      next unless node.is_a?(Hash)

      assert node.keys.intersect?(%w[type $ref oneOf anyOf allOf]), "#{pointer} lacks a concrete shape"
      if Array(node["type"]).include?("object")
        assert node["additionalProperties"] == false || node["additionalProperties"].is_a?(Hash), "#{pointer} allows untyped properties"
      end
      if Array(node["type"]).include?("array")
        assert_kind_of Hash, node["items"], "#{pointer} lacks typed items"
      end
    end
  end

  ApiContract.operations.each do |(verb, path), (operation, _)|
    next unless operation.fetch("responses").key?("401")

    test "missing credentials return a JSON API error for #{verb} #{path}" do
      public_send(verb.downcase, path)
      assert_response :unauthorized
      assert_equal "application/vnd.api+json", response.media_type
      assert response.parsed_body.fetch("errors").all? { |error| error.fetch("detail").present? }
    end
  end

  test "GET /status returns 200 JSON:API status resource with deploy attributes" do
    get "/status"
    assert_response :ok
    assert_equal "application/vnd.api+json", response.media_type
    data = response.parsed_body["data"]
    assert_equal "status", data["type"]
    assert_equal "current", data["id"]
    assert_equal %w[db_version sha version], data["attributes"].keys.sort,
      "status attributes must be exactly {version, sha, db_version}, no extras"
    assert(data["attributes"]["db_version"].nil? || data["attributes"]["db_version"].is_a?(String),
           "db_version must be a String or nil")
    assert_equal "/status", data.dig("links", "self"),
      "status resource must carry links.self = /status"
  end

  test "GET /api/catalog returns 200 JSON:API data array of widget_types" do
    get "/api/catalog", headers: auth_headers
    assert_response :ok
    assert_equal "application/vnd.api+json", response.media_type
    data = response.parsed_body["data"]
    assert_kind_of Array, data
    data.each do |resource|
      assert_equal "widget_types", resource["type"]
      assert_kind_of String, resource["id"]
      assert_includes ApiContract.widget_types, resource["id"]
      assert_equal %w[description name schema], resource["attributes"].keys.sort,
        "widget_types attributes must be exactly {name, description, schema}, no extras"
    end
    body  = response.parsed_body
    links = body["links"]
    assert_kind_of Hash, links, "catalog response must have top-level links object"
    assert_equal "/api/catalog", links["self"]
    assert_equal "/api/catalog", links["first"]
    assert_equal "/api/catalog", links["last"]
    assert_nil links["prev"], "prev must be nil for single-page catalog"
    assert_nil links["next"], "next must be nil for single-page catalog"
    meta = body["meta"]
    assert_kind_of Hash, meta, "catalog response must have meta"
    assert_equal ApiContract.widget_types.size, meta["total_count"]
    data.each do |resource|
      assert_not resource.key?("links")
    end
  end

  test "POST /api/widgets with valid weather payload returns 201" do
    post "/api/widgets",
         params: {
           data: {
             type: "widget_messages",
             attributes: {
               widget_type: "weather",
               data: { "location" => "SF", "current_temp" => 68, "unit" => "F", "condition" => "Sunny" }
             }
           }
         }.to_json,
         headers: auth_headers
    assert_response :created
    assert_equal "application/vnd.api+json", response.media_type
    data = response.parsed_body["data"]
    assert_equal "widget_messages", data["type"]
    assert_kind_of String, data["id"]
    assert_equal %w[date widget_type], data["attributes"].keys.sort,
      "widget_messages attributes must be exactly {widget_type, date}, no extras"
    assert_not data.key?("links")
  end

  test "POST /api/widgets with invalid widget type returns 422" do
    post "/api/widgets",
         params: {
           data: { type: "widget_messages", attributes: { widget_type: "nonexistent" } }
         }.to_json,
         headers: auth_headers
    assert_response :unprocessable_entity
    assert_equal "application/vnd.api+json", response.media_type
    assert response.parsed_body.dig("errors", 0, "detail").present?,
      "422 response must include errors[0].detail"
  end

  test "GET /api/events with auth returns 200 SSE stream" do
    wire = read_agent_stream("/api/events", @token, after: "connected")
    assert_equal "connected", ContractCoverage.decode_sse(wire).first.fetch("event")
  end

  test "POST /api/agent/registrations with valid payload returns 201" do
    post "/api/agent/registrations",
         params: {
           data: {
             type: "agent_registrations",
             attributes: { callback_url: "https://agent.example.com/cb" }
           }
         }.to_json,
         headers: auth_headers
    assert_response :created
    assert_equal "application/vnd.api+json", response.media_type
    data = response.parsed_body["data"]
    assert_equal "agent_registrations", data["type"]
    assert_kind_of String, data["id"]
    assert_equal %w[callback_url], data["attributes"].keys.sort,
      "agent_registrations attributes must be exactly {callback_url}, no extras"
    assert_not data.key?("links")
  end

  test "POST /api/agent/registrations with missing callback_url returns 422" do
    post "/api/agent/registrations",
         params: {
           data: { type: "agent_registrations", attributes: { callback_url: "" } }
         }.to_json,
         headers: auth_headers
    assert_response :unprocessable_entity
    assert_equal "application/vnd.api+json", response.media_type
    assert response.parsed_body.dig("errors", 0, "detail").present?,
      "422 response must include errors[0].detail"
  end

  test "POST /api/tokens without browser session returns 401" do
    post "/api/tokens", headers: { "Content-Type" => "application/vnd.api+json" }
    assert_response :unauthorized
    assert_equal "application/vnd.api+json", response.media_type
    errors = response.parsed_body["errors"]
    assert_kind_of Array, errors
    assert errors.all? { |e| e.key?("detail") }
  end

  test "POST /api/registrations without auth returns 201 JSON:API data with token" do
    post "/api/registrations", headers: { "Content-Type" => "application/vnd.api+json" }
    assert_response :created
    assert_equal "application/vnd.api+json", response.media_type
    data = response.parsed_body["data"]
    assert_equal "api_tokens", data["type"]
    assert_kind_of String, data["id"]
    assert_equal %w[token], data["attributes"].keys.sort,
      "api_tokens attributes must be exactly {token}, no extras"
    assert data.dig("attributes", "token").present?, "token must not be blank"
    assert_not data.key?("links")
  end
end
