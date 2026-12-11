require "open3"

class ApiContract::GitBaseline
  SPEC_PATH = "docs/api_spec.yaml"

  def self.read
    return [ nil, File.binread(ENV.fetch("CONTRACT_BASE_FILE")) ] if ENV["CONTRACT_BASE_FILE"].present?

    ref = ENV["CONTRACT_BASE_REF"].presence || github_base || main_baseline
    revision = git("rev-parse", "--verify", "#{ref}^{commit}") || begin
      git!("fetch", "--no-tags", "--depth=1", "origin", ref)
      git!("rev-parse", "FETCH_HEAD")
    end
    [ revision, git!("show", "#{revision}:#{SPEC_PATH}") ]
  end

  def self.head
    git!("rev-parse", "HEAD")
  end

  def self.committed_spec?
    git!("show", "HEAD:#{SPEC_PATH}").b == ApiContract.bytes
  end

  def self.main_baseline
    ref = "refs/remotes/origin/main"
    unless git("rev-parse", "--verify", ref)
      git!("fetch", "--no-tags", "--depth=2", "origin", "main:#{ref}")
    end
    return ref unless git!("rev-parse", ref) == head

    unless git("rev-parse", "--verify", "HEAD^")
      git!("fetch", "--no-tags", "--depth=2", "origin", "main")
    end
    "HEAD^"
  end

  def self.github_base
    return unless ENV["GITHUB_EVENT_PATH"].present?

    event = JSON.parse(File.read(ENV.fetch("GITHUB_EVENT_PATH")))
    ref = case ENV["GITHUB_EVENT_NAME"]
    when "pull_request" then event.dig("pull_request", "base", "sha")
    when "push" then event["before"] if event["ref"] == "refs/heads/main"
    end
    ref if ref&.match?(/\A[0-9a-f]{40}\z/) && ref != "0" * 40
  end

  def self.git(*args)
    output, _, status = Open3.capture3("git", *args, chdir: Rails.root)
    output.strip if status.success?
  end

  def self.git!(*args)
    output, error, status = Open3.capture3("git", *args, chdir: Rails.root)
    raise "Cannot resolve API contract baseline (git #{args.join(' ')}): #{error.strip}" unless status.success?

    args.first == "show" ? output : output.strip
  end

  private_class_method :main_baseline, :github_base, :git, :git!
end
