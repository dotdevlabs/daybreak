require "minitest"
require_relative "../../../lib/api_contract_report/github_checks"
require_relative "../../../lib/api_contract_report/publisher"

class ContractReportPublisherTest < Minitest::Test
  Manifest = Struct.new(:reports, :metadata, :successful?)
  Response = Struct.new(:code, :body)

  class FakeHTTP
    attr_reader :requests
    attr_accessor :post_code

    def initialize
      @requests = []
      @post_code = "201"
    end

    def start(*, **)
      yield self
    end

    def request(request)
      @requests << request
      if request.method == "POST"
        @data = JSON.parse(request.body)
        Response.new(post_code, '{"id":123}')
      else
        Response.new("200", JSON.generate(@data))
      end
    end
  end

  def test_index_links_to_manifest_and_all_report_parts
    bytes = JSON.generate(value: "界" * 70_000)
    manifest = Manifest.new({ "coverage_report.json" => bytes }, { tested_sha: "a" * 40 }, false)
    published = {}
    index_url = ApiContractReport::Publisher.new(manifest).publish do |payload|
      url = "https://api.github.com/repos/owner/repo/check-runs/#{published.size + 1}"
      published[url] = payload
      url
    end
    index = JSON.parse(published.fetch(index_url).dig(:output, :text))
    manifest_bytes = join_parts(index.fetch("manifest"), published)
    file = JSON.parse(manifest_bytes).fetch("files").fetch(0)
    assert_equal bytes, join_parts(file, published)
    assert_equal Digest::SHA256.hexdigest(bytes), file.fetch("sha256")
    assert_equal "failure", published.fetch(index_url).fetch(:conclusion)
  end

  def test_reads_back_its_exact_check_run_and_fails_on_http_errors
    http = FakeHTTP.new
    checks = ApiContractReport::GithubChecks.new(repository: "owner/repo", token: "secret", http: http)
    payload = { name: "report", head_sha: "a" * 40, conclusion: "success", output: { text: "report text" } }
    assert_equal "https://api.github.com/repos/owner/repo/check-runs/123", checks.call(payload)
    assert_equal %w[POST GET], http.requests.map(&:method)
    assert_equal "Bearer secret", http.requests.first["Authorization"]
    refute_match(/secret/, http.requests.first.body)
    %w[403 500].each do |code|
      http.post_code = code
      assert_match(/HTTP #{code}/, assert_raises(IOError) { checks.call(payload) }.message)
    end
  end

  private

  def join_parts(file, published)
    file.fetch("parts").map do |url|
      JSON.parse(published.fetch(url).dig(:output, :text)).fetch("content")
    end.join
  end
end
