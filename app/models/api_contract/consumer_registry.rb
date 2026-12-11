class ApiContract::ConsumerRegistry
  PATH = Rails.root.join("docs/consumer_registry.yaml")

  def initialize(context:, artifact:, producer:, assertion_error:)
    @context = context
    @artifact = artifact
    @producer = producer
    @assertion_error = assertion_error
  end

  def run
    entries = YAML.safe_load_file(PATH).values_at("harnesses", "external_clients").flatten(1)
    ids = entries.map { |entry| entry.fetch("id") }
    raise "Consumer IDs must be unique" unless ids.size == ids.uniq.size

    entries.map { |entry| run_entry(entry) }
  end

  private

  def run_entry(entry)
    record = {
      client: entry.fetch("id"),
      kind: entry.fetch("kind"),
      producer: @producer,
      ran_at: Time.now.utc.iso8601
    }
    client = entry.fetch("runner").constantize.new(context: @context, artifact: @artifact, producer: @producer)
    record.merge(result: "passed", checks: client.run)
  rescue StandardError, @assertion_error => error
    record.merge(result: "failed", error: error.message)
  end
end
