require "json_schemer"
require "yaml"

class ApiContract
  PATH = Rails.root.join("docs/api_spec.yaml")
  HTTP_METHODS = %w[get post put patch delete head options trace].freeze
  SCHEMAS = "#/components/schemas/".freeze

  class << self
    def bytes
      @bytes ||= PATH.binread.freeze
    end

    def document
      @document ||= YAML.safe_load(bytes, aliases: true)
    end

    def version
      document.fetch("info").fetch("version")
    end

    def decode_json(raw_body)
      JSON.parse(raw_body).tap { |instance| JSON.generate(instance) }
    rescue JSON::GeneratorError => error
      raise JSON::ParserError, error.message
    end

    def metadata
      { version: version, sha256: Digest::SHA256.hexdigest(bytes), producer_commit: AppStatus.producer_commit }
    end

    def schema_ref(name)
      "#{SCHEMAS}#{name}"
    end

    def resolve(pointer)
      pointer.delete_prefix("#/").split("/").reduce(document) do |node, key|
        node.fetch(node.is_a?(Array) ? Integer(key, 10) : unescape(key))
      end
    end

    def pointer(*keys)
      "#/" + keys.map { |key| URI.encode_uri_component(key.to_s.gsub("~", "~0").gsub("/", "~1")) }.join("/")
    end

    def widget_definitions
      widget_payload_schemas.transform_values { |schema| schema.fetch("$ref") }
    end

    def widget_payload_schemas
      resolve(schema_ref("WidgetMessageAttributes")).fetch("discriminator").fetch("mapping").transform_values do |message_ref|
        resolve(message_ref).fetch("properties").fetch("data")
      end
    end

    def widget_types
      widget_definitions.keys
    end

    def widget_schema(type)
      resolve(widget_definitions.fetch(type))
    end

    def briefing_column(type)
      widget_schema(type).fetch("x-briefing-column")
    end

    def json_schema(schema, &reference)
      return schema unless schema.is_a?(Hash)

      result = schema.except("$ref", "x-briefing-column", "discriminator")
      %w[items additionalProperties not propertyNames].each do |key|
        result[key] = json_schema(result[key], &reference) if result[key].is_a?(Hash)
      end
      if result.key?("properties")
        result["properties"] = result.fetch("properties").transform_values { |property| json_schema(property, &reference) }
      end
      %w[oneOf anyOf allOf].each do |key|
        result[key] = result.fetch(key).map { |entry| json_schema(entry, &reference) } if result.key?(key)
      end
      return result unless schema.key?("$ref")

      reference.call(schema.fetch("$ref"), result)
    end

    def widget_request(type, data)
      resource_type = resolve(schema_ref("WidgetMessageRequest")).dig("properties", "data", "properties", "type", "const")
      { "data" => { "type" => resource_type, "attributes" => { "widget_type" => type, "data" => data } } }
    end

    def operations
      @operations ||= document.fetch("paths").each_with_object({}) do |(path, item), operations|
        item.slice(*HTTP_METHODS).each do |verb, operation|
          servers = operation["servers"] || item["servers"] || document.fetch("servers")
          operations[[ verb.upcase, servers.first.fetch("url").chomp("/") + path ]] = [ operation, pointer("paths", path, verb) ]
        end
      end.freeze
    end

    def validator(pointer)
      (@validator ||= JSONSchemer.openapi(document)).ref(pointer)
    end

    def errors(schema, instance)
      validator(schema_ref(schema)).validate(instance).map do |error|
        detail = error.fetch("error")
        location = error.fetch("data_pointer")
        { detail: detail, source: { pointer: location } }
      end.uniq
    end

    private

    def unescape(key)
      URI.decode_uri_component(key).gsub("~1", "/").gsub("~0", "~")
    end
  end
end
