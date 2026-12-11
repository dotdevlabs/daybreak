class WidgetMessage
  attr_reader :type, :data, :errors

  def self.parse(raw_body)
    document = ApiContract.decode_json(raw_body)
    errors = ApiContract.errors("WidgetMessageRequest", document)
    return new(errors: errors) if errors.any?

    attributes = document.fetch("data").fetch("attributes")
    new(type: attributes.fetch("widget_type"), data: attributes.fetch("data"), errors: [])
  rescue JSON::ParserError
    new(errors: [ { detail: "Request body must be valid JSON" } ])
  end

  def initialize(type: nil, data: nil, errors: nil)
    @type = type
    @data = data
    @errors = errors || ApiContract.errors("WidgetMessageRequest", ApiContract.widget_request(type, data))
  end

  def valid?
    errors.empty?
  end

  def invalid?
    !valid?
  end

  def apply_to(briefing)
    briefing.public_send(:"#{ApiContract.briefing_column(type)}=", data)
  end

  def save_to(account)
    account.with_lock do
      briefing = account.daily_briefings.find_or_initialize_by(date: Date.current)
      apply_to(briefing)
      briefing.save
      briefing
    end
  end
end
