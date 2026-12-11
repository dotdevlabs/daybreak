class WidgetCatalog
  def self.all
    ApiContract.widget_payload_schemas.map do |widget_type, payload_schema|
      definition = ApiContract.widget_schema(widget_type)
      new(
        id: widget_type,
        name: definition.fetch("title"),
        description: definition.fetch("description"),
        schema: inline_schema(payload_schema).except("title", "description", "examples")
      )
    end
  end

  def self.inline_schema(schema)
    ApiContract.json_schema(schema) do |pointer, siblings|
      referenced = inline_schema(ApiContract.resolve(pointer))
      siblings.empty? ? referenced : siblings.merge("allOf" => [ referenced, *siblings.fetch("allOf", []) ])
    end
  end
  private_class_method :inline_schema

  attr_reader :id, :name, :description, :schema

  def initialize(id:, name:, description:, schema:)
    @id = id
    @name = name
    @description = description
    @schema = schema
  end

  def as_jsonapi
    {
      type: "widget_types",
      id: id,
      attributes: { name: name, description: description, schema: schema }
    }
  end
end
