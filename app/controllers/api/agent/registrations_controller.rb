module Api
  module Agent
    class RegistrationsController < Api::ApplicationController
      before_action :require_jsonapi_media_type

      def create
        document = ApiContract.decode_json(request.raw_post)
        errors = ApiContract.errors("AgentRegistrationRequest", document)
        return render_jsonapi_errors(errors, status: :unprocessable_entity) if errors.any?

        attrs = document.fetch("data").fetch("attributes")
        @endpoint = Current.account.agent_endpoints.build(callback_url: attrs.fetch("callback_url"))

        if @endpoint.save
          render_jsonapi(
            data: {
              type: "agent_registrations",
              id: @endpoint.id.to_s,
              attributes: { callback_url: @endpoint.callback_url }
            },
            status: :created
          )
        else
          render_jsonapi_errors(@endpoint.errors.full_messages,
                                status: :unprocessable_entity)
        end
      rescue JSON::ParserError
        render_invalid_json
      end
    end
  end
end
