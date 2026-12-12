require "net/http"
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

  class GitHubChecks
    def initialize(repository:, token:, http: Net::HTTP)
      raise ArgumentError, "Invalid GitHub repository" unless repository.match?(%r{\A[\w.-]+/[\w.-]+\z})
      raise ArgumentError, "GitHub token is empty" if token.empty?

      @endpoint = "https://api.github.com/repos/#{repository}/check-runs"
      @token = token
      @http = http
    end

    def call(payload)
      created = request(Net::HTTP::Post, @endpoint, "201", JSON.generate(payload))
      id = Integer(created.fetch("id"))
      url = "#{@endpoint}/#{id}"
      readback = request(Net::HTTP::Get, url, "200")
      unless readback.values_at("head_sha", "name", "conclusion") == payload.values_at(:head_sha, :name, :conclusion) &&
          readback.dig("output", "text") == payload.dig(:output, :text)
        raise IOError, "GitHub check #{id} returned different report content"
      end

      url
    end

    private

    def request(method, url, expected, body = nil)
      uri = URI(url)
      request = method.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      request["Accept"] = "application/vnd.github+json"
      request["X-GitHub-Api-Version"] = "2022-11-28"
      if body
        request["Content-Type"] = "application/json"
        request.body = body
      end
      response = @http.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) { |http| http.request(request) }
      raise IOError, "GitHub #{request.method} #{uri.path} returned HTTP #{response.code}" unless response.code == expected

      JSON.parse(response.body)
    end
  end
end
