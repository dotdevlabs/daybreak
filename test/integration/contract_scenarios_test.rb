require "test_helper"

class ContractScenariosTest < ActionDispatch::IntegrationTest
  DASHBOARD_TEXT = {
    "date_calendar" => [ ".schedule-event__name", "events", 0, "title" ],
    "weather" => [ ".widget__header-caption", "location" ],
    "daily_goals" => [ ".goal-item__name", "steps", "label" ],
    "action_items" => [ ".action-item__text", "personal", 0, "text" ],
    "long_term_goals" => [ ".goal-card__title", 0, "text" ],
    "agent_activity" => [ ".agent-activity-card__title", 0, "text" ]
  }.freeze

  ApiContract.operations.each do |(verb, path), (operation, _)|
    operation.fetch("x-scenarios", []).each do |scenario|
      if scenario["widget_examples"]
        ApiContract.widget_types.each do |type|
          ApiContract.widget_schema(type).fetch("examples").each_with_index do |payload, index|
            test "#{verb} #{path} persists #{type} example #{index + 1} and renders it on the dashboard" do
              user = users(:singleton)
              account = user.account
              other = daily_briefings(:today)
              other_before = other.attributes
              body = ApiContract.widget_request(type, payload).to_json

              assert_difference -> { account.daily_briefings.count }, 1 do
                send_request(verb, path, body, account.api_tokens.create!.token)
              end
              assert_response scenario.fetch("status")
              assert_equal type, response.parsed_body.dig("data", "attributes", "widget_type")
              briefing = account.daily_briefings.find_by!(date: Date.current)
              assert_equal payload, briefing.public_send(ApiContract.briefing_column(type))
              assert_equal other_before, other.reload.attributes

              sign_in_as(user)
              get "/"
              assert_response :ok
              selector, *keys = DASHBOARD_TEXT.fetch(type)
              assert_select selector, text: payload.dig(*keys)
            end
          end
        end
      else
        test "#{verb} #{path} rejects #{scenario.fetch('name')} without a briefing write" do
          account = Account.create!
          token = account.api_tokens.create!.token if scenario.fetch("authenticated", true)
          body = scenario_body(scenario)
          assert_no_difference -> { account.daily_briefings.count } do
            send_request(verb, path, body, token, media_type: scenario["media_type"])
          end
          assert_error_response(scenario.fetch("status"))

          existing = account.daily_briefings.create!(date: Date.current, weather_data: { "location" => "Existing forecast" })
          before = existing.attributes
          send_request(verb, path, body, token, media_type: scenario["media_type"])
          assert_error_response(scenario.fetch("status"))
          assert_equal before, existing.reload.attributes
        end
      end
    end
  end

  private

  def send_request(verb, path, body, token, media_type: nil)
    headers = { "Content-Type" => media_type || "application/vnd.api+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    public_send(verb.downcase, path, params: body, headers: headers)
  end

  def scenario_body(scenario)
    return scenario.fetch("raw") if scenario.key?("raw")
    return scenario.fetch("body").to_json if scenario.key?("body")
    return ApiContract.widget_request(scenario.fetch("widget_type"), scenario.fetch("payload")).to_json if scenario.key?("widget_type")

    ""
  end

  def assert_error_response(status)
    assert_response status
    assert_equal "application/vnd.api+json", response.media_type
    assert response.parsed_body.fetch("errors").all? { |error| error.fetch("detail").present? }
  end
end
