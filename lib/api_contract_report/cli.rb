require "fileutils"
require "optparse"
require_relative "github_checks"
require_relative "publisher"

module ApiContractReport
  module Cli
    def self.run(args, env: ENV, root: Dir.pwd, output: $stdout, errors: $stderr)
      options = {}
      parser = OptionParser.new do |flags|
        flags.on("--dry-run") { options[:dry_run] = true }
        flags.on("--out DIR") { |dir| options[:out] = dir }
        flags.on("--snapshot DIR") { |dir| options[:snapshot] = dir }
      end
      parser.parse!(args)
      raise ArgumentError, "Unexpected arguments" unless args.empty?
      raise ArgumentError, "Provide --dry-run with --out DIR" unless !!options[:dry_run] == !!options[:out]
      raise ArgumentError, "Choose dry run or snapshot" if options[:dry_run] && options[:snapshot]

      manifest = Manifest.new(root: root, env: env)
      if options[:snapshot]
        index = snapshot(manifest, options.fetch(:snapshot))
      else
        destination = options[:dry_run] ? dry_run(options.fetch(:out)) :
          GithubChecks.new(repository: env.fetch("GITHUB_REPOSITORY"), token: env.fetch("GITHUB_TOKEN"))
        index = Publisher.new(manifest).publish { |payload| destination.call(payload) }
      end
      output.puts(index)
      manifest.successful? ? 0 : 1
    rescue OptionParser::ParseError, ArgumentError, KeyError, IOError, SystemCallError, JSON::ParserError, Psych::Exception, Timeout::Error, SocketError, OpenSSL::SSL::SSLError => error
      errors.puts("Contract report publication failed (#{error.class})")
      errors.puts(error.message) if error.is_a?(IOError)
      1
    end

    def self.dry_run(dir)
      FileUtils.mkdir_p(dir)
      count = 0
      lambda do |payload|
        count += 1
        name = format("check-%04d.json", count)
        File.write(File.join(dir, name), JSON.pretty_generate(payload) + "\n")
        name
      end
    end

    def self.snapshot(manifest, dir)
      FileUtils.mkdir_p(dir)
      files = manifest.reports.map do |name, bytes|
        File.write(File.join(dir, name), bytes)
        { name: name, bytes: bytes.bytesize, sha256: Digest::SHA256.hexdigest(bytes) }
      end
      index = File.join(dir, "manifest.json")
      File.write(index, JSON.pretty_generate(manifest.metadata.merge(files: files)) + "\n")
      index
    end

    private_class_method :dry_run, :snapshot
  end
end
