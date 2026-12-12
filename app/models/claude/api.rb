module Claude::Api

  BETAS      = ['server-side-fallback-2026-07-01'].freeze
  MAX_TOKENS = 16_000
  TIMEOUT    = 3.minutes

  def self.call(system:, prompt:, schema:, model:, effort:, fallbacks: true)
    message = client.beta.messages.create(**params_for(system:, prompt:, schema:, model:, effort:, fallbacks:))
    reply_for(message)
  rescue Anthropic::Errors::APIConnectionError => e
    raise Claude::Error, "Couldn't reach Claude: #{e.message}"
  rescue Anthropic::Errors::APIStatusError => e
    raise Claude::Error, "Claude answered #{e.status}: #{e.api_message || e.message}"
  end

  def self.client
    @client ||= Anthropic::Client.new(timeout: TIMEOUT.to_i, max_retries: 1)
  end

  # Text before a fallback block belongs to the model that declined.
  def self.output_of(message)
    served = message.content.slice_before { it.type == :fallback }.to_a.last.to_a
    JSON.parse(served.select { it.type == :text }.map(&:text).join)
  rescue JSON::ParserError
    raise Claude::Error, "Claude's reply wasn't the JSON that was asked for."
  end

  # Without fallbacks the key is left out, not sent as nil, which the SDK
  # would serialize as null.
  def self.params_for(system:, prompt:, schema:, model:, effort:, fallbacks:)
    params = {
      model:,
      max_tokens:    MAX_TOKENS,
      system_:       system,
      messages:      [{ role: 'user', content: prompt }],
      output_config: { effort:, format_: { type: 'json_schema', schema: } }
    }
    fallbacks ? params.merge(fallbacks: :default, betas: BETAS) : params
  end

  def self.reply_for(message)
    case message.stop_reason
    when :end_turn
      usage = message.usage
      input = [usage.input_tokens, usage.cache_creation_input_tokens, usage.cache_read_input_tokens].sum(&:to_i)
      Claude::Reply.new(output: output_of(message), model: message.model.to_s, input_tokens: input, output_tokens: usage.output_tokens.to_i)
    when :max_tokens
      raise Claude::Error, "Claude's reply ran past #{MAX_TOKENS} tokens."
    when :refusal
      raise Claude::Error, ['Claude declined this request', message.stop_details&.category].compact.join(': ') + '.'
    else
      raise Claude::Error, "Claude stopped early (#{message.stop_reason || 'no reason given'})."
    end
  end

end
