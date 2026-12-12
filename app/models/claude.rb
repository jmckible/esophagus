# One structured-output call to Claude. The API backend bills the key in
# production; the CLI backend bills the subscription everywhere else.
module Claude

  EFFORT = 'medium'

  class Error < StandardError; end

  MODEL = 'claude-opus-5-5'

  Reply = Data.define(:output, :model, :input_tokens, :output_tokens)

  def self.backend
    via = ENV.fetch('CLAUDE_VIA') { Rails.env.production? ? 'api' : 'cli' }
    via == 'api' ? Api : Cli
  end

  # fallbacks: false makes a refusal raise instead of being answered by
  # another model, for measuring the requested model on its own.
  def self.call(system:, prompt:, schema:, model: MODEL, effort: EFFORT, fallbacks: true)
    backend.call(system:, prompt:, schema:, model:, effort:, fallbacks:)
  end

end
