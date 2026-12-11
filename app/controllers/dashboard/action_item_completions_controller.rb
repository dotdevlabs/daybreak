module Dashboard
  class ActionItemCompletionsController < ApplicationController
    rescue_from ActionController::InvalidAuthenticityToken, ActionDispatch::Http::Parameters::ParseError do
      head :unprocessable_entity
    end

    def create
      return head :unprocessable_entity unless request.media_type == "application/json"

      message = OutboundMessage.from_completion(request.raw_post, account: Current.user.account)
      return head :unprocessable_entity unless message

      message.deliver
      head :ok
    end
  end
end
