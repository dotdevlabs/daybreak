module Api
  class WidgetsController < Api::ApplicationController
    before_action :require_jsonapi_media_type

    def create
      message = WidgetMessage.parse(request.raw_post)

      if message.invalid?
        return render_jsonapi_errors(message.errors,
                                     status: :unprocessable_entity)
      end

      briefing = message.save_to(Current.account)

      if briefing.errors.empty?
        render_jsonapi(
          data: {
            type: "widget_messages",
            id: briefing.date.iso8601,
            attributes: { widget_type: message.type, date: briefing.date.iso8601 }
          },
          status: :created
        )
      else
        render_jsonapi_errors(briefing.errors.full_messages, status: :unprocessable_entity)
      end
    end
  end
end
