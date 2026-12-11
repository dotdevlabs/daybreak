class ApiContract::Compatibility
  LEVELS = %w[none patch minor major].freeze
  ANNOTATIONS = %w[title summary description example examples externalDocs deprecated $comment].freeze
  SCHEMA_KEYS = %w[$ref type nullable const enum required properties additionalProperties propertyNames items not anyOf oneOf allOf discriminator minimum maximum exclusiveMinimum exclusiveMaximum minLength maxLength minItems maxItems minProperties maxProperties format pattern uniqueItems].freeze
  MINIMUMS = %w[minimum exclusiveMinimum minLength minItems minProperties].freeze
  MAXIMUMS = %w[maximum exclusiveMaximum maxLength maxItems maxProperties].freeze
  VERSION = /\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z/

  def self.compare(base_bytes, candidate_bytes)
    new(base_bytes, candidate_bytes).report
  end

  def initialize(base_bytes, candidate_bytes)
    @same_bytes = base_bytes == candidate_bytes
    @base = YAML.safe_load(base_bytes, aliases: true)
    @candidate = YAML.safe_load(candidate_bytes, aliases: true)
    @documents = [ @base, @candidate ]
    @changes = []
    @active_schemas = Set.new
  end

  def report
    base_version = @base.dig("info", "version")
    base_version = "1.0.0" if base_version == "1"
    candidate_version = @candidate.dig("info", "version")
    base = version_order(base_version)
    candidate = version_order(candidate_version)
    compare_documents unless @same_bytes
    level = LEVELS.fetch(@changes.map { |change| LEVELS.index(change.fetch(:level)) }.max || (@same_bytes ? 0 : 1))
    errors = []
    errors << "Invalid baseline Semantic Version #{base_version.inspect}" unless base
    errors << "Invalid candidate Semantic Version #{candidate_version.inspect}" unless candidate
    if !@same_bytes && base && candidate
      bump = release_bump(base.first, candidate.first)
      if (candidate <=> base) <= 0 || LEVELS.index(bump) < LEVELS.index(level)
        errors << "Version #{candidate_version} must increase from #{base_version} by at least #{level}"
      end
      entry = @candidate.dig("info", "x-changelog", 0)
      if entry.nil? || entry.values_at("version", "level") != [ candidate_version, level ] || entry["summary"].blank? ||
          (level == "major" && entry["migration"].blank?)
        errors << "Changelog needs a #{level} entry for #{candidate_version} with a summary and migration steps for a major change"
      end
    end
    { base_version: base_version, candidate_version: candidate_version, level: level, changes: @changes.uniq, errors: errors }
  end

  private

  def version_order(value)
    return unless value.is_a?(String) && (match = VERSION.match(value))

    release = match.captures.first(3).map(&:to_i)
    prerel = match[4]
    identifiers = prerel.to_s.split(".").map { |segment| segment.match?(/\A\d+\z/) ? [ 0, segment.to_i ] : [ 1, segment ] }
    [ release, prerel ? 0 : 1, identifiers ]
  end

  def release_bump(base, candidate)
    return "major" if candidate[0] > base[0]
    return "minor" if candidate[1] > base[1]

    "patch"
  end

  def compare_documents
    change("major", "OpenAPI dialect changed") if @base["openapi"] != @candidate["openapi"]
    keyed(operations(@base), operations(@candidate), "operation") do |before, after, label|
      compare_operation(before, after, label)
    end
  end

  def operations(document)
    default_servers = document.fetch("servers", [ { "url" => "/" } ])
    default_security = document.fetch("security", [])
    result = {}
    document.fetch("paths", {}).each do |path, item|
      item.slice(*ApiContract::HTTP_METHODS).each do |verb, operation|
        servers = operation["servers"] || item["servers"] || default_servers
        servers.each do |server|
          location = server.fetch("url").chomp("/") + path
          result["#{verb.upcase} #{location}"] = effective_operation(document, operation, default_security, item)
        end
      end
    end
    document.fetch("webhooks", {}).each do |name, item|
      item.slice(*ApiContract::HTTP_METHODS).each do |verb, operation|
        result["webhook #{verb.upcase} #{name}"] = effective_operation(document, operation, default_security, item)
      end
    end
    result
  end

  def effective_operation(document, operation, default_security, item)
    schemes = document.dig("components", "securitySchemes") || {}
    security = operation.fetch("security", default_security).map do |alternative|
      alternative.transform_keys { |name| target(document, schemes.fetch(name)).except(*ANNOTATIONS) }
    end
    parameters = (item.fetch("parameters", []) + operation.fetch("parameters", [])).to_h do |parameter|
      resolved = target(document, parameter)
      [ resolved.values_at("in", "name").join(" "), resolved ]
    end
    operation.merge("security" => security, "parameters" => parameters)
  end

  def compare_operation(before, after, label)
    if before["security"].to_set != after["security"].to_set
      unrestricted = after["security"].empty? || after["security"].include?({})
      change(unrestricted || before["security"].to_set.subset?(after["security"].to_set) && before["security"].any? ? "minor" : "major", "#{label} security changed")
    end
    keyed(before.fetch("parameters"), after.fetch("parameters"), "#{label} parameter", required_addition: true) do |old, candidate, location|
      compare_header(old, candidate, location, :input)
    end
    compare_request(before["requestBody"], after["requestBody"], "#{label} request")
    keyed(before.fetch("responses"), after.fetch("responses"), "#{label} response") do |old, candidate, location|
      compare_response(old, candidate, location)
    end
    unsupported_change(before, after, label, %w[operationId tags security parameters requestBody responses servers x-scenarios])
  end

  def compare_request(before, after, label)
    return if before.nil? && after.nil?

    old, candidate = @documents.zip([ before, after ]).map { |document, body| body && target(document, body) }
    old = nil if old && !old["required"] && old.fetch("content", {}).empty?
    candidate = nil if candidate && !candidate["required"] && candidate.fetch("content", {}).empty?
    return if old.nil? && candidate.nil?

    if old && candidate
      compare_required(old, candidate, label, :input)
      compare_content(old, candidate, label, :input)
    else
      change(candidate && !candidate["required"] ? "minor" : "major", "#{label} body #{old ? 'removed' : 'added'}")
    end
  end

  def compare_response(before, after, label)
    old, candidate = @documents.zip([ before, after ]).map { |document, response| target(document, response) }
    compare_content(old, candidate, label, :output)
    keyed(old.fetch("headers", {}), candidate.fetch("headers", {}), "#{label} header") do |old_header, new_header, location|
      compare_header(old_header, new_header, location, :output)
    end
    keyed(old.fetch("x-sse-frames", {}), candidate.fetch("x-sse-frames", {}), "#{label} SSE event") do |old_frame, new_frame, location|
      compare_schema(old_frame, new_frame, location, :output)
    end
    unsupported_change(old, candidate, label, %w[headers content x-sse-frames])
  end

  def compare_header(before, after, label, direction)
    old, candidate = @documents.zip([ before, after ]).map { |document, header| target(document, header) }
    compare_required(old, candidate, label, direction)
    if old.key?("schema") || candidate.key?("schema")
      compare_schema(old.fetch("schema", true), candidate.fetch("schema", true), "#{label} schema", direction)
    end
    compare_content(old, candidate, label, direction)
    unsupported_change(old, candidate, label, %w[name in required schema content])
  end

  def compare_required(before, after, label, direction)
    return if !!before["required"] == !!after["required"]

    bound_change(after["required"], label, direction, "presence requirement changed")
  end

  def compare_content(before, after, label, direction)
    keyed(before.fetch("content", {}), after.fetch("content", {}), "#{label} media") do |old, candidate, location|
      compare_schema(old.fetch("schema", true), candidate.fetch("schema", true), location, direction)
      unsupported_change(old, candidate, location, %w[schema])
    end
  end

  def compare_schema(before, after, label, direction)
    old, *old_siblings = schema_target(@base, before)
    candidate, *new_siblings = schema_target(@candidate, after)
    pair = [ old.object_id, candidate.object_id, direction, *old_siblings, *new_siblings ]
    entered = @active_schemas.add?(pair)
    return unless entered

    compare_shape(old, candidate, label, direction)
    [ old_siblings.size, new_siblings.size ].max.times do |index|
      compare_shape(old_siblings.fetch(index, {}), new_siblings.fetch(index, {}), "#{label} reference siblings", direction)
    end
  ensure
    @active_schemas.delete(pair) if entered
  end

  def schema_target(document, schema)
    siblings = []
    resolved = target(document, schema) do |reference|
      if document.fetch("openapi").start_with?("3.1.")
        constraints = reference.except("$ref", *ANNOTATIONS)
        siblings << constraints unless constraints.empty?
      end
    end
    [ resolved, *siblings ]
  end

  def compare_shape(old, candidate, label, direction)
    unless old.is_a?(Hash) && candidate.is_a?(Hash)
      return if old == candidate
      return bound_change(old == true || candidate == false, label, direction, "schema availability changed")
    end

    compare_set(types(old), types(candidate), label, direction, "type or nullability")
    compare_set(literals(old), literals(candidate), label, direction, "permitted values")

    old_required = old.fetch("required", []).to_set
    new_required = candidate.fetch("required", []).to_set
    compare_set(new_required, old_required, label, direction, "required fields")
    compare_properties(old, candidate, label, direction)
    compare_schema(old.fetch("additionalProperties", true), candidate.fetch("additionalProperties", true), "#{label} additionalProperties", direction)
    %w[items propertyNames].each do |keyword|
      if old.key?(keyword) || candidate.key?(keyword)
        compare_schema(old.fetch(keyword, true), candidate.fetch(keyword, true), "#{label} #{keyword}", direction)
      end
    end
    if old.key?("not") || candidate.key?("not")
      compare_schema(old.fetch("not", false), candidate.fetch("not", false), "#{label} exclusion", direction == :input ? :output : :input)
    end

    compare_bounds(old, candidate, label, direction)
    compare_alternatives(old, candidate, label, direction)
    unsupported_change(old, candidate, label, SCHEMA_KEYS + [ "x-briefing-column" ])
  end

  def compare_properties(before, after, label, direction)
    old = before.fetch("properties", {})
    candidate = after.fetch("properties", {})
    (old.keys - candidate.keys).each { |key| change("major", "#{label} property #{key} removed") }
    (candidate.keys - old.keys).each do |key|
      extra = before.fetch("additionalProperties", true)
      location = "#{label} property #{key}"
      if (direction == :output && extra == false) || (direction == :input && after.fetch("required", []).include?(key))
        change("major", "#{location} added outside the previous accepted shape")
      else
        change("minor", "#{location} added")
        compare_schema(extra, candidate.fetch(key), location, direction) if extra != false
      end
    end
    (old.keys & candidate.keys).each { |key| compare_schema(old.fetch(key), candidate.fetch(key), "#{label} property #{key}", direction) }
  end

  def compare_bounds(old, candidate, label, direction)
    MINIMUMS.each do |keyword|
      before, after = [ old, candidate ].map { |schema| schema.fetch(keyword, -Float::INFINITY) }
      bound_change(after > before, label, direction, "#{keyword} changed") if before != after
    rescue ArgumentError
      change("major", "#{label} #{keyword} changed across schema dialects")
    end
    MAXIMUMS.each do |keyword|
      before, after = [ old, candidate ].map { |schema| schema.fetch(keyword, Float::INFINITY) }
      bound_change(after < before, label, direction, "#{keyword} changed") if before != after
    rescue ArgumentError
      change("major", "#{label} #{keyword} changed across schema dialects")
    end
    %w[pattern format uniqueItems].each do |keyword|
      before, after = old[keyword], candidate[keyword]
      next if before == after

      if before && after
        change("major", "#{label} #{keyword} changed")
      else
        bound_change(after.present?, label, direction, "#{keyword} changed")
      end
    end
  end

  def compare_alternatives(old, candidate, label, direction)
    old_mapping = old.dig("discriminator", "mapping")
    candidate_mapping = candidate.dig("discriminator", "mapping")
    if old_mapping && candidate_mapping && old.dig("discriminator", "propertyName") == candidate.dig("discriminator", "propertyName")
      (old_mapping.keys - candidate_mapping.keys).each { |key| change("major", "#{label} alternative #{key} removed") }
      (candidate_mapping.keys - old_mapping.keys).each do |key|
        change(direction == :input ? "minor" : "major", "#{label} alternative #{key} added")
      end
      (old_mapping.keys & candidate_mapping.keys).each do |key|
        compare_schema({ "$ref" => old_mapping.fetch(key) }, { "$ref" => candidate_mapping.fetch(key) }, "#{label} alternative #{key}", direction)
      end
    elsif old["discriminator"] != candidate["discriminator"]
      change("major", "#{label} discriminator changed")
    end
    %w[anyOf oneOf allOf].each do |keyword|
      next if keyword == "oneOf" && old_mapping && candidate_mapping &&
        mapping_covers_alternatives?(old, old_mapping) &&
        mapping_covers_alternatives?(candidate, candidate_mapping)

      before, after = old.fetch(keyword, []), candidate.fetch(keyword, [])
      if before.size != after.size
        change("major", "#{label} #{keyword} alternatives changed")
      else
        before.zip(after).each_with_index { |(a, b), index| compare_schema(a, b, "#{label} #{keyword}[#{index}]", direction) }
      end
    end
  end

  def mapping_covers_alternatives?(schema, mapping)
    branches = schema.fetch("oneOf", [])
    branches.all? { |branch| branch.is_a?(Hash) && branch.except(*ANNOTATIONS).keys == [ "$ref" ] } &&
      branches.map { |branch| branch.fetch("$ref") }.sort == mapping.values.sort
  end

  def types(schema)
    return nil unless schema.key?("type")

    values = Array(schema.fetch("type"))
    values |= [ "null" ] if schema["nullable"]
    values |= [ "integer" ] if values.include?("number")
    values.to_set
  end

  def literals(schema)
    return Set[schema.fetch("const")] if schema.key?("const")

    schema["enum"]&.to_set
  end

  def compare_set(before, after, label, direction, subject)
    return if before == after

    removed = after && (before.nil? || !before.subset?(after))
    added = before && (after.nil? || !after.subset?(before))
    breaking = direction == :input ? removed : added
    change(breaking ? "major" : "minor", "#{label} #{subject} changed")
  end

  def bound_change(tighter, label, direction, subject)
    breaking = direction == :input ? tighter : !tighter
    change(breaking ? "major" : "minor", "#{label} #{subject}")
  end

  def unsupported_change(before, after, label, supported)
    old = before.except(*ANNOTATIONS, *supported)
    candidate = after.except(*ANNOTATIONS, *supported)
    (old.keys | candidate.keys).each do |keyword|
      change("major", "#{label} #{keyword} changed") if old[keyword] != candidate[keyword]
    end
  end

  def keyed(before, after, label, required_addition: false)
    (before.keys - after.keys).each { |key| change("major", "#{label} #{key} removed") }
    (after.keys - before.keys).each do |key|
      change(required_addition && after.fetch(key)["required"] ? "major" : "minor", "#{label} #{key} added")
    end
    (before.keys & after.keys).each { |key| yield before.fetch(key), after.fetch(key), "#{label} #{key}" }
  end

  def target(document, definition)
    visited = Set.new
    while definition.is_a?(Hash) && definition.key?("$ref")
      yield definition if block_given?
      reference = definition.fetch("$ref")
      raise "Only local OpenAPI references are supported: #{reference}" unless reference.start_with?("#/")
      raise "Cyclic OpenAPI reference: #{reference}" unless visited.add?(reference)

      definition = reference.delete_prefix("#/").split("/").reduce(document) do |node, key|
        node.fetch(node.is_a?(Array) ? Integer(key, 10) : URI.decode_uri_component(key).gsub("~1", "/").gsub("~0", "~"))
      end
    end
    definition
  end

  def change(level, node)
    @changes << { level: level, node: node }
  end
end
