module Api
  class ApplicationController < ActionController::API
    before_action :authenticate_api_token!
    rescue_from ActionDispatch::Http::Parameters::ParseError, with: :render_invalid_json

    private

    def authenticate_api_token!
      bearer = request.headers["Authorization"]&.match(/\ABearer[ ]+(\S+)\z/i)&.[](1)
      unless bearer.present?
        return render_jsonapi_errors([ "Unauthorized" ], status: :unauthorized)
      end

      token = ApiToken.includes(:account).find_by(token: bearer)
      unless token&.account
        return render_jsonapi_errors([ "Unauthorized" ], status: :unauthorized)
      end

      Current.account = token.account
    end

    def render_jsonapi(data:, status: :ok, links: nil, meta: nil)
      body = { data: data }
      body[:links] = links if links
      body[:meta]  = meta  if meta
      render json: body, status: status, content_type: "application/vnd.api+json"
    end

    def render_jsonapi_errors(messages, status:)
      errors = messages.map { |message| message.is_a?(Hash) ? message : { detail: message } }
      render json: { errors: errors }, status: status,
             content_type: "application/vnd.api+json"
    end

    def render_invalid_json
      render_jsonapi_errors([ "Request body must be valid JSON" ], status: :unprocessable_entity)
    end

    def require_jsonapi_media_type
      return if request.media_type == "application/vnd.api+json"

      render_jsonapi_errors([ "Content-Type must be application/vnd.api+json" ], status: :unsupported_media_type)
    end
  end
end
