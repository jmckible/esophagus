require 'test_helper'

class ClaudeTest < ActiveSupport::TestCase

  SCHEMA = { type: 'object', additionalProperties: false, required: ['answer'], properties: { answer: { type: 'string' } } }.freeze
  Status = Data.define(:exitstatus) do
    def success? = exitstatus.zero?
  end

  # Stands in for Anthropic::Client: records the params and returns or raises.
  class FakeClient
    attr_reader :params

    def initialize(&respond)
      @respond = respond
    end

    def beta = self
    def messages = self

    def create(**params)
      @params = params
      @respond.call
    end
  end

  def canned(stop_reason: 'end_turn', content: [{ type: 'text', text: '{"answer":"yes"}' }], model: 'claude-opus-5-5', stop_details: nil)
    attributes = {
      id: 'msg_test', type: 'message', role: 'assistant', model:, content:, stop_reason:, stop_details:,
      stop_sequence: nil, container: nil, context_management: nil, diagnostics: nil,
      usage: { input_tokens: 120, output_tokens: 7 }
    }
    Anthropic::Internal::Type::Converter.coerce(Anthropic::Beta::BetaMessage, attributes)
  end

  def api(&respond)
    client = FakeClient.new(&respond)
    Claude::Api.instance_variable_set(:@client, client)
    client
  end

  def ask(**)
    Claude.call(system: 'Be brief.', prompt: 'Is this a test?', schema: SCHEMA, **)
  end

  # The body and anthropic-beta header the SDK would send for these params,
  # split the way Resources::Beta::Messages#create splits them.
  def serialized(params)
    dumped, = Anthropic::Beta::MessageCreateParams.dump_request(params)
    [JSON.parse(JSON.generate(dumped.except(:betas, :user_profile_id, :workspace_id))), dumped[:betas]]
  end

  def cli_returning(out, err = '', exitstatus = 0)
    calls = []
    Claude::Cli.singleton_class.alias_method(:original_run, :run) unless Claude::Cli.singleton_class.method_defined?(:original_run)
    Claude::Cli.define_singleton_method(:run) do |command, stdin|
      calls << [command, stdin]
      [out, err, Status.new(exitstatus)]
    end
    calls
  end

  # A killed process lingers as a zombie until reaped, so give it a moment.
  def gone?(pgid)
    20.times.any? { Claude::Cli.group_alive?(pgid) ? sleep(0.1) && false : true }
  end

  def with_cli_timeout(seconds, grace: 0.5)
    previous = { TIMEOUT: Claude::Cli::TIMEOUT, GRACE: Claude::Cli::GRACE }
    { TIMEOUT: seconds, GRACE: grace }.each do |name, value|
      Claude::Cli.send(:remove_const, name)
      Claude::Cli.const_set(name, value)
    end
    yield
  ensure
    previous.each do |name, value|
      Claude::Cli.send(:remove_const, name)
      Claude::Cli.const_set(name, value)
    end
  end

  def with_env(name, value)
    previous = ENV.fetch(name, nil)
    ENV[name] = value
    yield
  ensure
    ENV[name] = previous
  end

  teardown do
    Claude::Api.instance_variable_set(:@client, nil)
    if Claude::Cli.singleton_class.method_defined?(:original_run)
      Claude::Cli.singleton_class.alias_method(:run, :original_run)
      Claude::Cli.singleton_class.remove_method(:original_run)
    end
  end

  test 'backend defaults to the CLI outside production and the API in production' do
    with_env('CLAUDE_VIA', nil) do
      assert_equal Claude::Cli, Claude.backend
      previous, Rails.env = Rails.env, 'production'
      assert_equal Claude::Api, Claude.backend
    ensure
      Rails.env = previous
    end
  end

  test 'CLAUDE_VIA picks the backend' do
    with_env('CLAUDE_VIA', 'api') { assert_equal Claude::Api, Claude.backend }
    with_env('CLAUDE_VIA', 'cli') { assert_equal Claude::Cli, Claude.backend }
  end

  test 'api sends structured output, effort and fallbacks, and parses the reply' do
    client = api { canned }
    reply = with_env('CLAUDE_VIA', 'api') { ask }

    assert_equal({ 'answer' => 'yes' }, reply.output)
    assert_equal 'claude-opus-5-5', reply.model
    assert_equal [120, 7], [reply.input_tokens, reply.output_tokens]

    params = client.params
    assert_equal 'claude-opus-5-5', params[:model]
    assert_equal 'Be brief.', params[:system_]
    assert_equal [{ role: 'user', content: 'Is this a test?' }], params[:messages]
    assert_equal({ effort: 'medium', format_: { type: 'json_schema', schema: SCHEMA } }, params[:output_config])
    assert_equal :default, params[:fallbacks]
    assert_equal ['server-side-fallback-2026-07-01'], params[:betas]
  end

  test 'api serializes fallbacks and its beta by default' do
    client = api { canned }
    with_env('CLAUDE_VIA', 'api') { ask }
    body, betas = serialized(client.params)
    assert_equal 'default', body['fallbacks']
    assert_equal ['server-side-fallback-2026-07-01'], betas
    assert_equal 'Be brief.', body['system']
    assert_equal({ 'effort' => 'medium', 'format' => { 'type' => 'json_schema', 'schema' => SCHEMA.deep_stringify_keys } }, body['output_config'])
  end

  test 'api with fallbacks off sends neither fallbacks nor its beta' do
    client = api { canned }
    reply = with_env('CLAUDE_VIA', 'api') { ask(fallbacks: false) }
    assert_equal({ 'answer' => 'yes' }, reply.output)
    assert_not client.params.key?(:fallbacks)
    assert_not client.params.key?(:betas)

    body, betas = serialized(client.params)
    assert_equal %w[max_tokens messages model output_config system], body.keys.sort
    assert_equal [nil], [betas]
  end

  test 'api with fallbacks off raises on a refusal' do
    api { canned(stop_reason: 'refusal', stop_details: { type: 'refusal', category: 'bio', explanation: nil }) }
    error = assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low', fallbacks: false) }
    assert_equal 'Claude declined this request: bio.', error.message
  end

  test 'api credits the model that served after a fallback, and reads only its text' do
    content = [
      { type: 'text', text: '{"answer":' },
      { type: 'fallback', from: { model: 'claude-opus-5-5' }, to: { model: 'claude-opus-4-8' }, trigger: { type: 'refusal', category: 'cyber' } },
      { type: 'text', text: '{"answer":"from the fallback"}' }
    ]
    api { canned(content:, model: 'claude-opus-4-8') }
    reply = Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'claude-opus-5-5', effort: 'low')
    assert_equal({ 'answer' => 'from the fallback' }, reply.output)
    assert_equal 'claude-opus-4-8', reply.model
  end

  test 'api raises on any stop reason but end_turn' do
    api { canned(stop_reason: 'max_tokens') }
    assert_match(/ran past 16000 tokens/, assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message)

    api { canned(stop_reason: 'refusal', stop_details: { type: 'refusal', category: 'cyber', explanation: nil }) }
    assert_equal 'Claude declined this request: cyber.', assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message

    api { canned(stop_reason: 'pause_turn') }
    assert_match(/stopped early \(pause_turn\)/, assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message)
  end

  test 'api raises when the text is not JSON' do
    api { canned(content: [{ type: 'text', text: 'Sure! Here you go.' }]) }
    assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }
  end

  test 'api translates SDK errors' do
    url = URI('https://api.anthropic.com/v1/messages')
    api { raise Anthropic::Errors::RateLimitError.new(url:, status: 429, headers: {}, body: { error: { type: 'rate_limit_error', message: 'Slow down' } }, request: nil, response: nil) }
    assert_equal 'Claude answered 429: Slow down', assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message

    api { raise Anthropic::Errors::APIConnectionError.new(url:, message: 'Connection refused') }
    assert_equal "Couldn't reach Claude: Connection refused", assert_raises(Claude::Error) { Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message
  end

  test 'api client is built lazily with a 3 minute timeout and one retry' do
    with_env('ANTHROPIC_API_KEY', 'test-key') do
      client = Claude::Api.client
      assert_same client, Claude::Api.client
      assert_equal 180, client.timeout
      assert_equal 1, client.max_retries
    end
  end

  test 'cli runs claude -p with the subscription flags and parses the result' do
    result = {
      type: 'result', is_error: false, result: '', structured_output: { answer: 'yes' },
      usage: { input_tokens: 3, cache_creation_input_tokens: 100, cache_read_input_tokens: 20, output_tokens: 9 },
      modelUsage: { 'claude-haiku-5-5' => { outputTokens: 1 }, 'claude-opus-5-5' => { outputTokens: 9 } }
    }
    calls = cli_returning(result.to_json)
    reply = with_env('CLAUDE_VIA', 'cli') { ask }

    assert_equal({ 'answer' => 'yes' }, reply.output)
    assert_equal 'claude-opus-5-5', reply.model
    assert_equal [123, 9], [reply.input_tokens, reply.output_tokens]

    command, stdin = calls.first
    assert_equal 'Is this a test?', stdin
    assert_equal %w[claude -p --model claude-opus-5-5 --effort medium --tools], command.first(7)
    assert_equal '', command[7]
    %w[--strict-mcp-config --exclude-dynamic-system-prompt-sections --no-session-persistence].each { assert_includes command, it }
    assert_equal '', command[command.index('--setting-sources') + 1]
    assert_equal 'json', command[command.index('--output-format') + 1]
    assert_equal 'Be brief.', command[command.index('--system-prompt') + 1]
    assert_equal SCHEMA.to_json, command[command.index('--json-schema') + 1]
  end

  test 'cli takes fallbacks and leaves the command unchanged' do
    result = { is_error: false, structured_output: { answer: 'yes' } }.to_json
    commands = [true, false].map do |fallbacks|
      calls = cli_returning(result)
      with_env('CLAUDE_VIA', 'cli') { ask(fallbacks:) }
      calls.first
    end
    assert_equal commands.first, commands.last
  end

  test 'cli falls back to the requested model when the result names none' do
    cli_returning({ is_error: false, structured_output: { answer: 'yes' } }.to_json)
    reply = Claude::Cli.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'claude-sonnet-5-5', effort: 'low')
    assert_equal 'claude-sonnet-5-5', reply.model
    assert_equal [0, 0], [reply.input_tokens, reply.output_tokens]
  end

  test 'cli raises on is_error, a failed exit, missing output or junk' do
    cli_returning({ is_error: true, result: 'Credit balance is too low', structured_output: nil }.to_json)
    assert_equal 'claude -p failed: Credit balance is too low', assert_raises(Claude::Error) { Claude::Cli.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message

    cli_returning('', 'error: unknown option', 1)
    assert_equal 'claude -p failed: error: unknown option', assert_raises(Claude::Error) { Claude::Cli.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message

    cli_returning({ is_error: false, result: 'no schema output' }.to_json)
    assert_equal 'claude -p failed: no schema output', assert_raises(Claude::Error) { Claude::Cli.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message

    cli_returning('not json', '', 0)
    assert_equal 'claude -p failed: not json', assert_raises(Claude::Error) { Claude::Cli.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low') }.message
  end

  test 'cli run pipes stdin, unsets the API key and runs in the temp dir' do
    with_env('ANTHROPIC_API_KEY', 'should-not-pass') do
      out, err, status = Claude::Cli.run(['sh', '-c', 'cat; pwd >&2; printf %s "${ANTHROPIC_API_KEY-unset}" >&2'], 'x' * 200_000)
      assert status.success?
      assert_equal 'x' * 200_000, out
      assert_equal "#{File.realpath(Dir.tmpdir)}\nunset", err
    end
  end

  test 'api input tokens include cache writes and reads' do
    message = canned
    usage = Anthropic::Internal::Type::Converter.coerce(Anthropic::Beta::BetaUsage, { input_tokens: 5, cache_creation_input_tokens: 300, cache_read_input_tokens: 40, output_tokens: 7 })
    message.instance_variable_get(:@data)[:usage] = usage
    api { message }
    reply = Claude::Api.call(system: 's', prompt: 'p', schema: SCHEMA, model: 'm', effort: 'low')
    assert_equal [345, 7], [reply.input_tokens, reply.output_tokens]
  end

  test 'cli deadline holds when a descendant keeps a pipe open after the child exits' do
    with_cli_timeout(1) do
      Dir.mktmpdir do |dir|
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        assert_raises(Claude::Error) { Claude::Cli.run(['sh', '-c', "echo $$ > #{dir}/pid; sleep 5 & echo started"], '') }
        assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 3
        pgid = File.read("#{dir}/pid").to_i
        assert gone?(pgid)
      end
    end
  end

  test 'cli kills a descendant that ignores TERM after the child has gone' do
    with_cli_timeout(1) do
      Dir.mktmpdir do |dir|
        script = %(echo $$ > #{dir}/pid; (trap '' TERM; exec sleep 30) & wait)
        assert_raises(Claude::Error) { Claude::Cli.run(['sh', '-c', script], '') }
        pgid = File.read("#{dir}/pid").to_i
        assert gone?(pgid)
      ensure
        pgid ||= File.read("#{dir}/pid").to_i if File.exist?("#{dir}/pid")
        Process.kill('KILL', -pgid) if pgid && Claude::Cli.group_alive?(pgid)
      end
    end
  end

end
