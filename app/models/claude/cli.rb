# Runs `claude -p`, which bills the logged-in subscription when the
# environment carries no API key.
module Claude::Cli

  GRACE   = 5
  TIMEOUT = 5.minutes

  def self.call(system:, prompt:, schema:, model:, effort:)
    command = ['claude', '-p', '--model', model, '--effort', effort, '--tools', '', '--setting-sources', '',
               '--strict-mcp-config', '--exclude-dynamic-system-prompt-sections', '--no-session-persistence',
               '--output-format', 'json', '--system-prompt', system, '--json-schema', schema.to_json]
    out, err, status = run(command, prompt)
    reply_for(out, err, status, model)
  end

  def self.kill(thread)
    Process.kill('TERM', -thread.pid)
    Process.kill('KILL', -thread.pid) unless thread.join(GRACE)
  rescue Errno::ESRCH
  end

  def self.parse(out)
    JSON.parse(out)
  rescue JSON::ParserError
    nil
  end

  def self.reply_for(out, err, status, model)
    result = parse(out)
    unless status.success? && result.is_a?(Hash) && !result['is_error'] && result['structured_output']
      detail = (result['result'] if result.is_a?(Hash)).presence || err.presence || out.presence || "exit status #{status.exitstatus}"
      raise Claude::Error, "claude -p failed: #{detail}".truncate(300)
    end

    usage = result['usage'] || {}
    Claude::Reply.new(
      output:        result['structured_output'],
      model:         served_model(result) || model,
      input_tokens:  usage.values_at('input_tokens', 'cache_creation_input_tokens', 'cache_read_input_tokens').sum(&:to_i),
      output_tokens: usage['output_tokens'].to_i
    )
  end

  # [stdout, stderr, status]. The child leads its own process group, so the
  # deadline takes down anything it started too.
  def self.run(command, stdin)
    Open3.popen3({ 'ANTHROPIC_API_KEY' => nil }, *command, chdir: Dir.tmpdir, pgroup: true) do |input, output, error, thread|
      readers = [output, error].map { |io| Thread.new { io.read } }
      writer  = Thread.new do
        input.write(stdin)
      rescue Errno::EPIPE
      ensure
        input.close
      end

      unless thread.join(TIMEOUT)
        kill(thread)
        raise Claude::Error, "claude -p took longer than #{TIMEOUT.inspect}."
      end
      writer.join
      [*readers.map(&:value), thread.value]
    end
  end

  # The model that wrote the most, from the per-model usage the CLI reports.
  def self.served_model(result)
    result['modelUsage']&.max_by { |_, usage| usage['outputTokens'].to_i }&.first
  end

end
