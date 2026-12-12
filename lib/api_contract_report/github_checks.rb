require "json"
require "net/http"

module ApiContractReport
  class GithubChecks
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
