require "test_helper"

class Api::WidgetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @account = Account.create!
    @token = @account.api_tokens.create!.token
    @account_b = Account.create!
    @token_b = @account_b.api_tokens.create!.token
  end

  def post_widget(type:, data:, token: @token)
    post api_widgets_url,
         params: { data: { type: "widget_messages", attributes: { widget_type: type, data: data } } }.to_json,
         headers: {
           "Content-Type" => "application/vnd.api+json",
           "Authorization" => "Bearer #{token}"
         }
  end

  # --- valid widget messages ---

  test "valid weather message returns 201" do
    post_widget(
      type: "weather",
      data: { "location" => "NYC", "current_temp" => 72, "unit" => "F", "condition" => "Sunny" }
    )
    assert_response :created
    assert_equal "application/vnd.api+json", response.media_type
    assert_equal "weather", response.parsed_body.dig("data", "attributes", "widget_type")
  end

  test "valid date_calendar message creates briefing and returns 201" do
    assert_difference "DailyBriefing.count", 1 do
      post_widget(
        type: "date_calendar",
        data: { "events" => [ { "title" => "Standup", "time" => "09:00" } ] }
      )
    end
    assert_response :created
  end

  test "valid long_term_goals message with array data returns 201" do
    post_widget(
      type: "long_term_goals",
      data: [ { "text" => "Read 24 books", "progress" => 9, "target" => 24, "unit" => "books" } ]
    )
    assert_response :created
  end

  test "valid agent_activity message with array data returns 201" do
    post_widget(
      type: "agent_activity",
      data: [ { "text" => "Fetched weather", "timestamp" => "2026-08-09T09:00:00Z", "icon" => "cloud" } ]
    )
    assert_response :created
  end

  test "valid daily_goals message returns 201" do
    post_widget(
      type: "daily_goals",
      data: { "steps" => { "label" => "Steps", "current" => 5000, "target" => 10000, "unit" => "steps" } }
    )
    assert_response :created
  end

  test "valid action_items message returns 201" do
    post_widget(
      type: "action_items",
      data: {
        "personal" => [ { "text" => "Call dentist", "priority" => "high" } ],
        "work" => [ { "text" => "Review PR", "priority" => "medium" } ]
      }
    )
    assert_response :created
  end

  test "valid action_items message with done and link fields returns 201" do
    post_widget(
      type: "action_items",
      data: {
        "personal" => [ { "text" => "Call dentist", "done" => true, "link" => "https://example.com/dentist" } ],
        "work" => [ { "text" => "Review PR", "done" => false } ]
      }
    )
    assert_response :created
    briefing = @account.daily_briefings.for_today
    assert_equal true, briefing.action_items_data.dig("personal", 0, "done")
    assert_equal "https://example.com/dentist", briefing.action_items_data.dig("personal", 0, "link")
  end

  test "action_items with non-boolean done returns 422 with error" do
    post_widget(
      type: "action_items",
      data: { "work" => [ { "text" => "Review PR", "done" => "yes" } ] }
    )
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"].map { |e| e["detail"] }
    assert_includes errors.join, "not a boolean"
    assert_equal "/data/attributes/data/work/0/done", response.parsed_body.dig("errors", 0, "source", "pointer")
  end

  test "action_items with non-string link returns 422 with error" do
    post_widget(
      type: "action_items",
      data: { "personal" => [ { "text" => "Call dentist", "link" => 99 } ] }
    )
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"].map { |e| e["detail"] }
    assert_includes errors.join, "not a string"
    assert_equal "/data/attributes/data/personal/0/link", response.parsed_body.dig("errors", 0, "source", "pointer")
  end

  # --- authentication ---

  test "missing Authorization header returns 401" do
    post api_widgets_url,
         params: { data: { type: "widget_messages", attributes: { widget_type: "weather", data: {} } } }.to_json,
         headers: { "Content-Type" => "application/vnd.api+json" }
    assert_response :unauthorized
    assert_equal "application/vnd.api+json", response.media_type
    assert_equal "Unauthorized", response.parsed_body.dig("errors", 0, "detail")
  end

  test "wrong token returns 401" do
    post_widget(type: "weather", data: {}, token: "wrong_token")
    assert_response :unauthorized
    assert_equal "Unauthorized", response.parsed_body.dig("errors", 0, "detail")
  end

  test "empty token returns 401" do
    post_widget(type: "weather", data: {}, token: "")
    assert_response :unauthorized
  end

  # --- validation errors ---

  test "unknown widget type returns 422 with clear error" do
    post_widget(type: "unknown_type", data: {})
    assert_response :unprocessable_entity
    error = response.parsed_body.dig("errors", 0, "detail")
    assert_includes error, "discriminator"
    assert_equal "/data/attributes", response.parsed_body.dig("errors", 0, "source", "pointer")
  end

  test "missing required field returns 422 with field error" do
    post_widget(type: "date_calendar", data: { "events" => [ { "time" => "09:00" } ] })
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"].map { |e| e["detail"] }
    assert_includes errors.join, "title"
    assert_equal "/data/attributes/data/events/0", response.parsed_body.dig("errors", 0, "source", "pointer")
  end

  test "wrong data shape for array type returns 422" do
    post_widget(type: "long_term_goals", data: { "not" => "an array" })
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"].map { |e| e["detail"] }
    assert_includes errors.join, "not an array"
  end

  test "wrong data shape for object type returns 422" do
    post_widget(type: "weather", data: [])
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"].map { |e| e["detail"] }
    assert_includes errors.join, "not an object"
  end

  # --- upsert behavior ---

  test "widget update creates briefing when none exists" do
    assert_difference "DailyBriefing.count", 1 do
      post_widget(
        type: "weather",
        data: { "location" => "NYC", "current_temp" => 72, "unit" => "F", "condition" => "Sunny" }
      )
    end
    assert_response :created
    assert_equal "NYC", @account.daily_briefings.for_today.weather_current["location"]
  end

  test "widget update modifies existing briefing without creating a duplicate" do
    @account.daily_briefings.create!(date: Date.current)
    assert_no_difference "DailyBriefing.count" do
      post_widget(
        type: "weather",
        data: { "location" => "LA", "current_temp" => 80, "unit" => "F", "condition" => "Clear" }
      )
    end
    assert_response :created
    assert_equal "LA", @account.daily_briefings.for_today.weather_current["location"]
  end

  test "response includes date in iso8601 format" do
    post_widget(type: "weather", data: { "location" => "Boston" })
    assert_response :created
    assert_equal Date.current.iso8601, response.parsed_body.dig("data", "attributes", "date")
  end

  test "successive widget messages update independently" do
    post_widget(
      type: "weather",
      data: { "location" => "NYC", "current_temp" => 72, "unit" => "F", "condition" => "Sunny" }
    )
    post_widget(
      type: "daily_goals",
      data: { "steps" => { "label" => "Steps", "current" => 3000, "target" => 10000, "unit" => "steps" } }
    )
    briefing = @account.daily_briefings.for_today
    assert_equal "NYC", briefing.weather_current["location"]
    assert_equal 3000, briefing.goals.dig("steps", "current")
  end

  # --- account isolation ---

  test "account A posting widget does not affect account B briefing" do
    post_widget(
      type: "weather",
      data: { "location" => "NYC", "current_temp" => 72, "unit" => "F", "condition" => "Sunny" },
      token: @token
    )
    assert_response :created
    assert_nil @account_b.daily_briefings.for_today
  end

  test "account B posting widget does not affect account A briefing" do
    @account.daily_briefings.create!(date: Date.current, weather_data: { "location" => "NYC" })
    post_widget(
      type: "weather",
      data: { "location" => "LA", "current_temp" => 80, "unit" => "F", "condition" => "Clear" },
      token: @token_b
    )
    assert_response :created
    assert_equal "NYC", @account.daily_briefings.for_today.weather_current["location"]
  end
end
