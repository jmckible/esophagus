# Runs `claude -p`, which bills the logged-in subscription when the
# environment carries no API key.
module Claude::Cli

  GRACE   = 5
  TIMEOUT = 5.minutes

  # fallbacks is for the API's server-side retry on refusal, which claude -p
  # has no switch for; it's taken so both backends share one signature.
  def self.call(system:, prompt:, schema:, model:, effort:, fallbacks: true) # rubocop:disable Lint/UnusedMethodArgument
    command = ['claude', '-p', '--model', model, '--effort', effort, '--tools', '', '--setting-sources', '',
               '--strict-mcp-config', '--exclude-dynamic-system-prompt-sections', '--no-session-persistence',
               '--output-format', 'json', '--system-prompt', system, '--json-schema', schema.to_json]
    out, err, status = run(command, prompt)
    reply_for(out, err, status, model)
  end

  # Closing a pipe that another thread is using raises in that thread, which
  # read and write below expect.
  def self.close(io)
    io.close
  rescue IOError
  end

  def self.group_alive?(pgid)
    Process.kill(0, -pgid)
    true
  rescue Errno::ESRCH
    false
  rescue Errno::EPERM
    true
  end

  # TERM to the whole group, then KILL to whatever is still in it after the
  # grace period, whether or not the leader has already gone.
  def self.kill(pgid)
    Process.kill('TERM', -pgid)
    deadline = now + self::GRACE
    sleep 0.05 while group_alive?(pgid) && now < deadline
    Process.kill('KILL', -pgid) if group_alive?(pgid)
  rescue Errno::ESRCH
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def self.parse(out)
    JSON.parse(out)
  rescue JSON::ParserError
    nil
  end

  def self.read(io)
    io.read
  rescue IOError
    ''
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

  # [stdout, stderr, status]. One deadline covers the child and the three
  # pipes: a descendant that outlives the child can hold a pipe open after
  # the child exits. The child leads its own process group, so a kill
  # reaches everything it started.
  def self.run(command, stdin)
    deadline = now + self::TIMEOUT
    input, output, error, child = Open3.popen3({ 'ANTHROPIC_API_KEY' => nil }, *command, chdir: Dir.tmpdir, pgroup: true)
    threads = [
      Thread.new { write(input, stdin) },
      *[output, error].map { |io| Thread.new { read(io) } }
    ]
    unless [child, *threads].all? { it.join([deadline - now, 0].max) }
      kill(child.pid)
      raise Claude::Error, "claude -p took longer than #{self::TIMEOUT.inspect}."
    end
    [threads[1].value, threads[2].value, child.value]
  ensure
    [input, output, error].compact.each { close(it) }
    threads&.each { it.join(1) }
  end

  # The model that wrote the most, from the per-model usage the CLI reports.
  def self.served_model(result)
    result['modelUsage']&.max_by { |_, usage| usage['outputTokens'].to_i }&.first
  end

  def self.write(io, data)
    io.write(data)
  rescue IOError, Errno::EPIPE
  ensure
    close(io)
  end

end
