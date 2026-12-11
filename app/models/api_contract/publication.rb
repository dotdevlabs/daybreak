class ApiContract::Publication
  ARTIFACT = "public/widget_contract.json"
  REFERENCE = "docs/api_reference.md"

  def initialize(producer_commit: nil)
    @metadata = ApiContract.metadata.merge(producer_commit: producer_commit)
  end

  def files
    { ARTIFACT => JSON.pretty_generate(widget_contract) + "\n", REFERENCE => reference }
  end

  def widget_contract
    widget_endpoint, widget_operation = operation("createWidgetMessage")
    events_endpoint, events_operation = operation("streamAgentEvents")
    registration_endpoint, = operation("createAgentRegistration")
    widget_schema = widget_operation.dig("requestBody", "content", "application/vnd.api+json", "schema")
    frames = events_operation.dig("responses", "200", "x-sse-frames").transform_values { |schema| schema.fetch("$ref") }
    callback = ApiContract.document.dig("webhooks", "actionCallback", "post", "requestBody", "content", "application/json", "schema", "$ref")
    definitions = {}

    request_schema = publish_schema(widget_schema, definitions)
    [ callback, *frames.values ].each { |ref| add_definition(ref, definitions) }

    {
      "$schema" => "https://json-schema.org/draft/2020-12/schema",
      "$id" => "/widget_contract.json",
      **request_schema,
      "$defs" => definitions,
      "description" => widget_operation.fetch("description"),
      "x-contract" => @metadata,
      "x-widget-endpoint" => widget_endpoint,
      "x-widgets" => ApiContract.widget_definitions.transform_values { |ref| published_ref(ref) },
      "x-outbound" => {
        "events_endpoint" => events_endpoint,
        "registration_endpoint" => registration_endpoint,
        "events" => frames.transform_values { |ref| published_ref(ref) },
        "callback" => published_ref(callback)
      }
    }
  end

  private

  def add_definition(ref, definitions)
    name = ref.delete_prefix(ApiContract::SCHEMAS).split("/").first
    return if definitions.key?(name)

    definitions[name] = nil
    definitions[name] = publish_schema(ApiContract.resolve(ApiContract.schema_ref(name)), definitions)
  end

  def publish_schema(schema, definitions)
    ApiContract.json_schema(schema) do |nested_ref, siblings|
      add_definition(nested_ref, definitions)
      { "$ref" => published_ref(nested_ref) }.merge(siblings)
    end
  end

  def published_ref(ref)
    ref.sub(ApiContract::SCHEMAS, "#/$defs/")
  end

  def operation(id)
    (verb, path), (entry, _) = ApiContract.operations.find { |_endpoint, (entry, _)| entry["operationId"] == id }
    [ "#{verb} #{path}", entry ]
  end

  def reference
    info = ApiContract.document.fetch("info")
    lines = [
      "# Daybreak Assistant API",
      "",
      "<!-- Generated from docs/api_spec.yaml by bin/rails api_contract:generate. -->",
      "",
      info.fetch("description"),
      "",
      "- Contract version `#{@metadata.fetch(:version)}`",
      "- Contract SHA-256 `#{@metadata.fetch(:sha256)}`",
      "- Producer commit `#{@metadata[:producer_commit] || 'stamped at image build'}`",
      "",
      "The [OpenAPI contract](api_spec.yaml) defines inputs, media types and responses. The [published JSON Schema](../public/widget_contract.json) validates the complete widget request.",
      "",
      "## HTTP operations",
      ""
    ]
    ApiContract.operations.each do |(verb, path), (entry, _)|
      lines.concat(operation_reference(verb, path, entry))
    end

    lines.concat([ "## Widget requests", "", operation("createWidgetMessage").last.fetch("description"), "" ])
    ApiContract.widget_types.each do |type|
      schema = ApiContract.widget_schema(type)
      lines.concat([ "### `#{type}`", "", schema.fetch("description"), "" ])
      schema.fetch("examples").each { |example| lines.concat(json_example(ApiContract.widget_request(type, example))) }
    end

    lines.concat([ "## Outbound actions", "" ])
    frames = operation("streamAgentEvents").last.dig("responses", "200", "x-sse-frames")
    frames.each do |event, schema|
      lines << "- SSE event `#{event}` uses `#{schema.fetch('$ref').split('/').last}`."
    end
    callback = ApiContract.document.dig("webhooks", "actionCallback", "post")
    lines.concat([ "", "#{callback.fetch('summary')}. Daybreak sends a JSON POST and ignores the response.", "" ])
    ApiContract.resolve(ApiContract.schema_ref("OutboundAction")).fetch("examples").each do |example|
      lines.concat(json_example(example))
    end

    lines.concat([ "## Migration notes", "" ])
    info.fetch("x-changelog").each do |change|
      lines.concat([ "### #{change.fetch('version')}", "", change.fetch("summary"), "" ])
      lines.concat(change.fetch("migration").map { |step| "- #{step}" })
      lines << ""
    end
    lines.join("\n")
  end

  def operation_reference(verb, path, entry)
    security = entry.fetch("security", ApiContract.document.fetch("security"))
    lines = [ "### `#{verb} #{path}`", "", entry.fetch("summary"), "" ]
    lines.concat([ entry["description"], "" ]) if entry["description"]
    lines << "- Authentication #{security.empty? ? 'is optional for this operation.' : "uses `#{security.flat_map(&:keys).join(', ')}`."}"
    entry.fetch("parameters", []).each do |parameter|
      lines << "- #{parameter.fetch('required', false) ? 'Required' : 'Optional'} #{parameter.fetch('in')} `#{parameter.fetch('name')}`."
    end
    entry.dig("requestBody", "content")&.each do |media, body|
      lines << "- Request `#{media}` with `#{body.dig('schema', '$ref').split('/').last}`."
    end
    entry.fetch("responses").each do |status, response|
      content = response.fetch("content", {}).keys.map { |media| "`#{media}`" }.join(", ")
      headers = response.fetch("headers", {}).keys.map { |header| "`#{header}`" }.join(", ")
      lines << [ "- `#{status}` #{response.fetch('description')}.", content.presence, headers.presence ].compact.join(" ")
    end
    lines << ""
  end

  def json_example(example)
    [ "```json", JSON.pretty_generate(example), "```", "" ]
  end
end
