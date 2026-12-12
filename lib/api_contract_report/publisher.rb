require_relative "manifest"

module ApiContractReport
  class Publisher
    PREFIX = "Daybreak contract report"

    def initialize(manifest)
      @manifest = manifest
    end

    def publish
      files = @manifest.reports.map { |name, bytes| publish_file(name, bytes) { |payload| yield payload } }
      manifest = JSON.pretty_generate(@manifest.metadata.merge(files: files)) + "\n"
      manifest_file = publish_file("manifest.json", manifest, conclusion: conclusion) { |payload| yield payload }
      index = JSON.pretty_generate(
        tested_sha: @manifest.metadata[:tested_sha],
        evidence: @manifest.metadata[:evidence],
        phase: @manifest.metadata[:phase],
        run: @manifest.metadata[:run],
        manifest: manifest_file
      )
      yield payload("index", index, conclusion)
    end

    private

    def publish_file(name, bytes, conclusion: "success")
      parts = Partitioner.split(bytes)
      links = parts.map.with_index(1) do |part, index|
        body = JSON.generate(file: name, part: index, total: parts.length, sha256: Digest::SHA256.hexdigest(part), content: part)
        yield payload("#{name} (#{index}/#{parts.length})", body, conclusion)
      end
      { name: name, bytes: bytes.bytesize, sha256: Digest::SHA256.hexdigest(bytes), parts: links }
    end

    def payload(label, body, conclusion)
      raise ArgumentError, "GitHub check output exceeds 65,535 bytes" if body.bytesize > 65_535

      name = "#{PREFIX}: #{label}"
      {
        name: name, head_sha: @manifest.metadata.fetch(:tested_sha), status: "completed", conclusion: conclusion,
        output: { title: name, summary: "Daybreak contract conformance evidence", text: body }
      }
    end

    def conclusion
      @manifest.successful? ? "success" : "failure"
    end
  end
end
