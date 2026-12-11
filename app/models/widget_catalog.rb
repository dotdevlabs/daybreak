class WidgetCatalog
  def self.all
    ApiContract.widget_types.map do |widget_type|
      definition = ApiContract.widget_schema(widget_type)
      new(
        id: widget_type,
        name: definition.fetch("title"),
        description: definition.fetch("description"),
        schema: inline_schema(definition.except("title", "description", "examples"))
      )
    end
  end

  def self.inline_schema(schema)
    ApiContract.json_schema(schema) { |pointer| inline_schema(ApiContract.resolve(pointer)) }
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
