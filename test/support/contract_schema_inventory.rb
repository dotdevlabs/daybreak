module ContractSchemaInventory
  def self.expected(pointer, seen = Set.new)
    return seen unless seen.add?(pointer)

    schema = ApiContract.resolve(pointer)
    if schema.is_a?(Hash)
      seen.merge(type_branches(pointer, schema))
      children(pointer, schema).each { |child| expected(child, seen) }
    end
    seen
  end

  def self.observe(pointer, value, seen = Set.new)
    seen.add(pointer)

    schema = ApiContract.resolve(pointer)
    return seen unless schema.is_a?(Hash)

    if schema["type"].is_a?(Array)
      schema.fetch("type").each do |type|
        seen.add("#{pointer}/@type/#{type}") if JSONSchemer.schema({ "type" => type }).valid?(value)
      end
    end
    if schema["$ref"]
      observe(schema.fetch("$ref"), value, seen)
    end
    schema.fetch("properties", {}).each_key do |key|
      observe(child(pointer, "properties", key), value.fetch(key), seen) if value.is_a?(Hash) && value.key?(key)
    end
    if schema["additionalProperties"].is_a?(Hash) && value.is_a?(Hash)
      (value.keys - schema.fetch("properties", {}).keys).each do |key|
        observe(child(pointer, "additionalProperties"), value.fetch(key), seen)
      end
    end
    if schema.key?("items") && value.is_a?(Array)
      value.each { |item| observe(child(pointer, "items"), item, seen) }
    end
    if schema.key?("propertyNames") && value.is_a?(Hash)
      value.each_key { |name| observe(child(pointer, "propertyNames"), name, seen) }
    end
    seen.add(child(pointer, "not")) if schema.key?("not")
    %w[oneOf anyOf allOf].each do |keyword|
      schema.fetch(keyword, []).each_index do |index|
        branch = child(pointer, keyword, index)
        observe(branch, value, seen) if ApiContract.validator(branch).valid?(value)
      end
    end
    seen
  end

  def self.children(pointer, schema)
    result = []
    result << schema.fetch("$ref") if schema.key?("$ref")
    %w[items additionalProperties not propertyNames].each do |keyword|
      result << child(pointer, keyword) if schema[keyword].is_a?(Hash)
    end
    schema.fetch("properties", {}).each_key { |key| result << child(pointer, "properties", key) }
    %w[oneOf anyOf allOf].each do |keyword|
      schema.fetch(keyword, []).each_index { |index| result << child(pointer, keyword, index) }
    end
    result
  end

  def self.type_branches(pointer, schema)
    schema["type"].is_a?(Array) ? schema.fetch("type").map { |type| "#{pointer}/@type/#{type}" } : []
  end

  def self.child(pointer, *parts)
    pointer + ApiContract.pointer(*parts).delete_prefix("#")
  end
end
