require "test_helper"

class Api::CatalogControllerTest < ActionDispatch::IntegrationTest
  setup do
    @account = Account.create!
    @token = @account.api_tokens.create!.token
  end

  def auth_headers
    { "Authorization" => "Bearer #{@token}" }
  end

  test "GET /api/catalog returns 200 with JSON:API content type" do
    get api_catalog_index_url, headers: auth_headers
    assert_response :ok
    assert_equal "application/vnd.api+json", response.media_type
  end

  test "GET /api/catalog returns all 6 widget types" do
    get api_catalog_index_url, headers: auth_headers
    data = response.parsed_body["data"]
    assert_equal 6, data.size
    ids = data.map { |r| r["id"] }
    assert_equal ApiContract.widget_types.sort, ids.sort
    assert_equal ApiContract.metadata.stringify_keys, response.parsed_body.dig("meta", "contract")
  end

  test "GET /api/catalog returns widget_types resources with correct structure" do
    get api_catalog_index_url, headers: auth_headers
    data = response.parsed_body["data"]
    data.each do |resource|
      assert_equal "widget_types", resource["type"]
      assert_kind_of String, resource["id"]
      assert resource["attributes"].key?("name"), "missing name attribute"
      assert resource["attributes"].key?("description"), "missing description attribute"
      assert resource["attributes"].key?("schema"), "missing schema attribute"
      assert_equal %w[description name schema], resource["attributes"].keys.sort
      assert_not resource.key?("links")
    end
  end

  test "GET /api/catalog returns weather widget with correct name" do
    get api_catalog_index_url, headers: auth_headers
    data = response.parsed_body["data"]
    weather = data.find { |r| r["id"] == "weather" }
    assert_not_nil weather
    assert_equal "Weather Widget", weather.dig("attributes", "name")
  end

  test "GET /api/catalog reports the image producer commit" do
    previous = ENV["APP_SHA"]
    ENV["APP_SHA"] = "a" * 40
    get api_catalog_index_url, headers: auth_headers
    assert_response :ok
    assert_equal ENV["APP_SHA"], response.parsed_body.dig("meta", "contract", "producer_commit")
  ensure
    ENV["APP_SHA"] = previous
  end

  test "GET /api/catalog without token returns 401" do
    get api_catalog_index_url
    assert_response :unauthorized
    assert_equal "application/vnd.api+json", response.media_type
    assert_equal "Unauthorized", response.parsed_body.dig("errors", 0, "detail")
  end
end
