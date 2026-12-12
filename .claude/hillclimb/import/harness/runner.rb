# Recipe import eval runner. Formats each stored page with the real
# Import::Format (through Claude.call, the app's own backend) against a
# throwaway copy of the cookbook, grades the output, and writes
# <variant>/results.jsonl, traces/ and errors.jsonl.
#
#   bin/rails runner .claude/hillclimb/import/harness/runner.rb --variant vN --reps 2
#     [--input page|article|data] [--model ID] [--effort LEVEL] [--cases id,id] [--concurrency 3]
#     [--timeout-s 1200] [--no-judge] [--against VARIANT] [--summarize] [--approve-harness]
#     [--null | --constant | --oracle]   no model calls; write to _sanity/<mode>/
#
# --approve-harness is the owner's: it records the digest the gate checks.
require 'optparse'
require 'digest'

HARNESS_DIR = File.expand_path(__dir__)
FLOW_DIR    = File.expand_path('..', HARNESS_DIR)
%w[cases checks cookbook judge probes stats].each { require File.join(HARNESS_DIR, it) }

ARGV_ORIGINAL = ARGV.dup
opts = { variant: 'baseline', reps: 2, concurrency: 3, timeout: 1200, judge: true, input: 'page',
         model: Claude::MODEL, effort: Claude::EFFORT, mode: 'model' }
OptionParser.new do |o|
  o.on('--variant NAME') { opts[:variant] = it }
  o.on('--model ID') { opts[:model] = it }
  o.on('--effort LEVEL') { opts[:effort] = it }
  o.on('--input ARM', %w[page article data]) { opts[:input] = it }
  o.on('--reps N', Integer) { opts[:reps] = it }
  o.on('--cases IDS') { opts[:cases] = it.split(',') }
  o.on('--concurrency N', Integer) { opts[:concurrency] = it }
  o.on('--timeout-s N', Integer) { opts[:timeout] = it }
  o.on('--no-judge') { opts[:judge] = false }
  o.on('--against VARIANT', 'Paired comparison in the summary') { opts[:against] = it }
  o.on('--summarize', 'Print the summary of what is on disk; run nothing') { opts[:summarize] = true }
  o.on('--null', 'Empty output for every case, no model call') { opts[:mode] = 'null' }
  o.on('--constant', 'The same well-formed recipe for every case, no model call') { opts[:mode] = 'constant' }
  o.on('--oracle', "The owner's own rewrite for every formatted case, no model call") { opts[:mode] = 'oracle' }
  o.on('--approve-harness') { opts[:approve] = true }
  o.on('--worker I/N') { opts[:worker] = it.split('/').map(&:to_i) }
end.parse!(ARGV.reject { it == '--' })

abort 'variant must be baseline or vN' unless opts[:variant].match?(/\A(baseline|v\d+)\z/)
abort 'concurrency is capped at 3: these calls draw on a personal subscription' if opts[:concurrency] > 3
abort "the model under test can't be the judge's model (#{ImportEval::Judge::MODEL})" if opts[:model] == ImportEval::Judge::MODEL
opts[:judge] = false unless opts[:mode] == 'model'
SYNTHETIC = opts[:mode] != 'model'
OUT_DIR   = SYNTHETIC ? File.join(FLOW_DIR, '_sanity', opts[:mode]) : File.join(FLOW_DIR, opts[:variant])
LABEL     = SYNTHETIC ? "_sanity/#{opts[:mode]}" : opts[:variant]

# --- harness integrity gate --------------------------------------------------------------------
# The digest covers this runner, _state.json, every file its harness_paths
# globs match (the harness code, the cookbook snapshot, the stored pages) and
# its app_paths: the app code the grading reads (the chip grammar, the page
# cleaner, the CLI backend). Import::Format is left out because it holds the
# prompt a variant tunes; its checks are fingerprinted by behaviour instead
# (probes.rb), in the run identity below.
state_path = File.join(FLOW_DIR, '_state.json')
STATE = JSON.parse(File.read(state_path))
abort '_state.json lists no harness_paths' if STATE['harness_paths'].blank?
harness_files = ([__FILE__, state_path] + Array(STATE['harness_paths']).flat_map { Dir[File.join(FLOW_DIR, it)] }).uniq.sort
app_files     = Array(STATE['app_paths']).map { Rails.root.join(it).to_s }
missing_app   = app_files.reject { File.exist?(it) }
abort "_state.json app_paths missing: #{missing_app.join(', ')}" if missing_app.any?
digest_lines  = harness_files.map { "#{it.delete_prefix("#{FLOW_DIR}/")}:#{Digest::SHA256.file(it).hexdigest}" } +
                app_files.map { "app:#{it.delete_prefix("#{Rails.root}/")}:#{Digest::SHA256.file(it).hexdigest}" }
HARNESS_SHA   = Digest::SHA256.hexdigest(digest_lines.join("\n"))
GATE_COUNT    = digest_lines.size
approval = File.join(HARNESS_DIR, '.approved_sha')
if opts[:approve]
  File.write approval, HARNESS_SHA
  puts "Harness approved (#{HARNESS_SHA[0, 12]}, #{GATE_COUNT} files)."
elsif !File.exist?(approval) || File.read(approval).strip != HARNESS_SHA
  warn "Harness changed or not yet approved (#{HARNESS_SHA[0, 12]}, #{GATE_COUNT} files). Review it, then rerun with --approve-harness."
  exit 2
end

ImportEval.check!(ImportEval::Cookbook.snapshot)

def summarize(opts)
  against = opts[:against] && { dir: File.join(FLOW_DIR, opts[:against]), label: opts[:against] }
  against ||= { dir: File.join(FLOW_DIR, 'baseline'), label: 'baseline' } unless opts[:variant] == 'baseline' || SYNTHETIC
  puts ImportEval::Stats.summarize(OUT_DIR, label: LABEL, against:)
end

if opts[:summarize]
  summarize(opts)
  exit
end

# --- what the app is asked, and what it answers ---------------------------------------------------
module ImportEval
  class CaseError < StandardError
    attr_reader :failure_class, :phase, :attempts, :model, :usage

    def initialize(message, failure_class:, phase:, attempts: 1, model: nil, usage: nil)
      super(message)
      @failure_class, @phase, @attempts, @model, @usage = failure_class, phase, attempts, model, usage
    end
  end

  # A reply set on the thread stands in for the model: the synthetic modes,
  # and a cached output whose grading failed before. In a synthetic mode
  # nothing reaches a backend.
  module ClaudeStub
    def call(**)
      reply = Thread.current[:eval_reply]
      return reply if reply
      raise 'a synthetic run tried to call Claude' if SYNTHETIC
      super
    end
  end

  # What the backend answered, beyond the Reply: the CLI's whole JSON, or
  # the API message's model, usage and stop reason.
  module CliRecorder
    def parse(out)
      super.tap { Thread.current[:eval_raw] = { 'backend' => 'cli', 'body' => it } }
    end
  end

  module ApiRecorder
    def reply_for(message)
      Thread.current[:eval_raw] = { 'backend' => 'api', 'model' => message.model.to_s, 'stop_reason' => message.stop_reason.to_s,
                                    'usage' => message.usage.to_h.transform_keys(&:to_s) }
      super
    end
  end
end
Claude.singleton_class.prepend ImportEval::ClaudeStub
Claude::Cli.singleton_class.prepend ImportEval::CliRecorder
Claude::Api.singleton_class.prepend ImportEval::ApiRecorder

def sha(text) = Digest::SHA256.hexdigest(text.to_s)

# --- run identity: what this run's results depend on ----------------------------------------------
# The request half is rendered from a fixed probe page against the snapshot
# cookbook, so a change to the frame, the format doc, the examples, the user
# prompt or the schema changes it. A directory holds one identity: resuming
# under another is refused.
PROBE_PAGE = <<~HTML.freeze
  <html><head><script type="application/ld+json">{"@type":"Recipe","name":"Probe","recipeIngredient":["1 cup flour"],"recipeInstructions":[{"@type":"HowToStep","text":"Mix."}]}</script></head>
  <body><main><article><h1>Probe</h1><p>1 cup flour</p><p>Mix.</p></article></main><footer>Footer</footer></body></html>
HTML

def request_identity(opts)
  cookbook = ImportEval::Cookbook.build_for(id: 'probe')
  format = Import::Format.new(Import::Page.new(PROBE_PAGE, url: 'https://example.com/probe'), cookbook:, variant: opts[:input], model: opts[:model], effort: opts[:effort])
  { 'format_system' => sha(format.system_prompt), 'format_prompt' => sha(format.prompt), 'format_schema' => sha(format.schema.to_json) }
end

ImportEval::Cookbook.connect!
IDENTITY = {
  'mode' => opts[:mode], 'model' => opts[:model], 'effort' => opts[:effort], 'input' => opts[:input],
  'backend' => (SYNTHETIC ? 'none' : Claude.backend.name), **request_identity(opts),
  'judge' => (ImportEval::Judge.identity if opts[:judge]), 'judge_model' => (ImportEval::Judge::MODEL if opts[:judge]),
  'grader' => ImportEval::Probes.fingerprint, 'harness' => HARNESS_SHA
}.freeze

FileUtils.mkdir_p [File.join(OUT_DIR, 'traces'), File.join(OUT_DIR, 'outputs'), File.join(OUT_DIR, 'judge')]
config_path = File.join(OUT_DIR, 'run.json')
if File.exist?(config_path)
  existing = JSON.parse(File.read(config_path))
  differs = IDENTITY.keys.select { existing['identity']&.dig(it) != IDENTITY[it] }
  abort "#{LABEL} was run under a different identity (#{differs.join(', ')}). Use a new variant." if differs.any?
end

RESULTS = File.join(OUT_DIR, 'results.jsonl')
ERRORS  = File.join(OUT_DIR, 'errors.jsonl')

def append(path, row)
  File.open(path, 'a') do |f|
    f.flock File::LOCK_EX
    f.puts row.to_json
  end
end

def failure_class_for(message)
  case message
  when /usage limit|limit reached|out of extra usage/i then 'rate_limited'
  when /took longer/i then 'timeout'
  when /overloaded|rate.?limit|429|529|5\d\d|ECONNRESET|socket hang up/i then 'transient'
  when /max.?tokens|output token|ran past/i then 'truncated'
  else 'serving_error'
  end
end

def backoff(attempt) = (10 * (2**(attempt - 1)) * rand(0.5..1.5)).round(1)

def synthetic_output(kase, mode)
  blank = { 'recipe_found' => true, 'problem' => nil, 'name' => '', 'instructions' => '', 'section_id' => nil, 'changes' => [], 'source_ingredients' => [] }
  case mode
  when 'null' then blank
  when 'constant'
    body = ImportEval::Cookbook.snapshot['examples']['8']
    blank.merge('name' => 'Pulled Pork', 'instructions' => Import::Format.sanitize(ActionText::Content.new(body).to_html), 'section_id' => '10')
  when 'oracle'
    return blank.merge('recipe_found' => false, 'problem' => 'The page holds no recipe.') if kase[:kind] == 'none'
    owner = ImportEval::Cookbook.snapshot['owner'][kase[:recipe_id].to_s] or raise "oracle: no owner rewrite for #{kase[:id]}"
    blank.merge('name' => owner['name'], 'instructions' => owner['instructions'], 'section_id' => owner['section_id']&.to_s)
  else raise "no synthetic output for mode #{mode}"
  end
end

def served_from(raw)
  case raw&.dig('backend')
  when 'cli' then raw['body']['modelUsage']&.max_by { |_, u| u['outputTokens'].to_i }&.first
  when 'api' then raw['model']
  end
end

def usage_from(raw)
  usage = raw['backend'] == 'cli' ? (raw['body']['usage'] || {}) : raw['usage']
  %w[input_tokens output_tokens cache_read_input_tokens cache_creation_input_tokens].index_with { usage[it].to_i }
end

# [Format, Result, call record]. A real call is cached under outputs/ the
# moment it returns, with the request that produced it, so a grading failure
# re-grades the same output on resume; a cached output from another request
# is refused.
def format_case(kase, rep, page, cookbook, opts, deadline)
  format  = Import::Format.new(page, cookbook:, variant: opts[:input], model: opts[:model], effort: opts[:effort])
  request = { 'system' => format.system_prompt, 'prompt' => format.prompt, 'schema' => format.schema }
  shas    = { 'system_sha' => sha(request['system']), 'prompt_sha' => sha(request['prompt']), 'schema_sha' => sha(request['schema'].to_json) }
  cache   = File.join(OUT_DIR, 'outputs', "#{kase[:id]}_rep#{rep}.json")
  cached  = JSON.parse(File.read(cache)) if File.exist?(cache)
  if cached && cached.values_at(*shas.keys) != shas.values
    raise ImportEval::CaseError.new("cached output #{File.basename(cache)} was made from a different request", failure_class: 'harness_error', phase: 'format')
  end

  if cached || SYNTHETIC
    output = cached ? cached['output'] : synthetic_output(kase, opts[:mode])
    Thread.current[:eval_reply] = Claude::Reply.new(output:, model: cached ? cached['model'] : "synthetic-#{opts[:mode]}",
                                                    input_tokens: cached&.dig('input_tokens').to_i, output_tokens: cached&.dig('output_tokens').to_i)
    record = cached ? cached.merge('cached' => true) : { 'attempts' => 0, 'latency_s' => 0, 'model' => "synthetic-#{opts[:mode]}", **shas, 'request' => request }
    return [format, format.call, record]
  end

  attempts = 0
  begin
    attempts += 1
    Thread.current[:eval_raw] = nil
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result  = format.call
    latency = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  rescue Claude::Error => e
    failure = failure_class_for(e.message)
    if failure == 'transient' && attempts < 3 && Process.clock_gettime(Process::CLOCK_MONOTONIC) + 330 < deadline
      sleep backoff(attempts)
      retry
    end
    raise ImportEval::CaseError.new(e.message, failure_class: failure, phase: 'format', attempts:)
  end

  raw    = Thread.current[:eval_raw] or raise 'the backend answered but the recorder saw nothing: has Claude::Cli.parse or Claude::Api.reply_for moved?'
  served = served_from(raw)
  usage  = usage_from(raw)
  raise ImportEval::CaseError.new('the reply carries no served model', failure_class: 'served_model_missing', phase: 'format', attempts:, usage:) if served.blank?
  unless served == opts[:model]
    raise ImportEval::CaseError.new("served by #{served}, not #{opts[:model]}", failure_class: 'served_model_mismatch', phase: 'format', attempts:, model: served, usage:)
  end
  if usage['output_tokens'].zero? || usage.values_at('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens').sum.zero? || latency <= 0
    raise ImportEval::CaseError.new("a reply without usage or timing: #{usage.inspect}", failure_class: 'harness_error', phase: 'format', attempts:, model: served)
  end

  reply  = format.reply
  body   = raw['body'] || {}
  record = { 'output' => reply.output, 'model' => served, 'backend' => raw['backend'], 'input_tokens' => reply.input_tokens, 'output_tokens' => reply.output_tokens,
             'usage' => usage, 'latency_s' => latency.round(2), 'attempts' => attempts, 'stop_reason' => raw['stop_reason'] || body['stop_reason'] || body['subtype'],
             'duration_ms' => body['duration_ms'], 'duration_api_ms' => body['duration_api_ms'], 'cost_usd' => body['total_cost_usd'],
             'model_usage' => body['modelUsage'], 'at' => Time.now.iso8601, **shas, 'request' => request }
  File.write cache, JSON.pretty_generate(record)
  [format, result, record]
end

def judge_case(kase, page, result, deadline)
  prompt = ImportEval::Judge.prompt(kase, page_text: page.text(:page), block: page.recipe_data,
                                    name: result.name, instructions: result.instructions, changes: result.changes)
  attempts = 0
  begin
    attempts += 1
    [ImportEval::Judge.grade(prompt, timeout: [[deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 60].max, ImportEval::Judge::TIMEOUT].min), prompt, attempts]
  rescue ImportEval::Judge::Error => e
    if e.failure_class == 'transient' && attempts < 3
      sleep backoff(attempts)
      retry
    end
    raise ImportEval::CaseError.new(e.message, failure_class: e.failure_class, phase: 'judge', attempts:)
  end
end

# The cookbook the candidate is shown must not list the case's own recipe.
def assert_own_recipe_hidden(kase, format)
  data   = ImportEval::Cookbook.snapshot
  recipe = data['recipes'].find { it['id'] == kase[:recipe_id] } or return
  parent = data['recipes'].find { it['id'] == recipe['parent_id'] }
  names  = [recipe['name'], ("#{parent['name']} - #{recipe['name']}" if parent)].compact.map(&:strip)
  sections = format.prompt[%r{<sections>(.*?)</sections>}m, 1].to_s
  listed = sections.lines.flat_map { it.sub(/\A- [^:]*: /, '').split(';').map(&:strip) }
  shown  = names & listed
  raise "the cookbook shown for #{kase[:id]} lists its own recipe #{shown.inspect}" if shown.any?
end

def run_case(kase, rep, opts)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + opts[:timeout]
  pages    = File.join(FLOW_DIR, '_fixtures', 'pages')
  fixture  = JSON.parse(File.read(File.join(pages, "#{kase[:id]}.json")))
  page     = Import::Page.new(File.read(File.join(pages, "#{kase[:id]}.html")), url: kase[:url])
  cookbook = ImportEval::Cookbook.build_for(kase)

  format, result, call = format_case(kase, rep, page, cookbook, opts, deadline)
  assert_own_recipe_hidden(kase, format)
  raw      = format.reply.output
  expected = kase[:kind] != 'none'
  found    = !!result.recipe_found
  lines    = fixture['source_ingredients']
  checks   = ImportEval::Checks
  grade    = { 'detection' => checks.detection(expected, found) }
  explain  = { 'detection' => "#{expected ? 'recipe' : 'no usable recipe'} expected; #{found ? 'a recipe returned' : "declined: #{result.problem}"}" }
  if (usable = checks.usable_import(expected, result))
    grade['usable_import'] = usable
    explain['usable_import'] = usable == 1 ? 'Import::Format would save it' : (result.problem || 'no recipe returned')
  end

  valid = total = nil
  if found
    raw_problems = Import::Format.shape_problems(raw['instructions']) + checks.markup_problems(raw['instructions'])
    problems     = Import::Format.shape_problems(result.instructions)
    grade['shape_raw'] = raw_problems.empty? ? 1 : 0
    grade['shape']     = problems.empty? ? 1 : 0
    explain['shape_raw'] = raw_problems.join('; ').presence || 'house shape, house tags only'
    explain['shape']     = problems.join('; ').presence || 'house shape'
    valid, total = checks.chip_score(result.instructions)
    if (chips = checks.chips(result.instructions))
      grade['chips'] = chips
      explain['chips'] = "#{valid} of #{total} chips valid"
    end
    if (section = checks.section(kase[:section], result.section&.name))
      grade['section'] = section
      explain['section'] = "expected #{kase[:section]}, got #{result.section&.name || 'none'}"
    end
    recall, notes = checks.quantity_recall(lines, result.instructions) if lines.any?
    if recall
      grade['quantity_recall'] = recall
      explain['quantity_recall'] = notes.empty? ? 'every source amount is on a line for the same ingredient' : notes.join('; ')
    end
  elsif expected
    grade['section'] = 0 if kase[:section]
    grade['quantity_recall'] = 0 if lines.any? { checks.slots(it).any? }
  end

  judged = judge_error = judge_prompt = judge_attempts = nil
  if opts[:judge] && found
    begin
      judged, judge_prompt, judge_attempts = judge_case(kase, page, result, deadline)
      grade.merge!(ImportEval::Judge.scores(judged[:items]))
      explain.merge!(ImportEval::Judge.explanations(judged[:items]))
      File.write File.join(OUT_DIR, 'judge', "#{kase[:id]}_rep#{rep}.json"),
                 JSON.pretty_generate(identity: ImportEval::Judge.identity, prompt: judge_prompt, verdicts: judged[:items], model: judged[:model], usage: judged[:usage])
    rescue ImportEval::CaseError => e
      judge_error = e
      append ERRORS, { prompt_id: kase[:id], rep:, failure_class: e.failure_class, phase: 'judge', error: e.message, attempts: e.attempts, at: Time.now.iso8601 }
    end
  elsif opts[:judge] && expected
    ImportEval::Judge::RUBRIC.each_key do |item|
      grade[item] = 0
      explain[item] = 'FAIL: no recipe was returned for a page that has one'
    end
  end

  request = call['request'] || {}
  trace = [
    { role: 'system', content: request['system'] },
    { role: 'user', content: request['prompt'] },
    { role: 'assistant', content: JSON.pretty_generate(raw) }
  ]
  File.write File.join(OUT_DIR, 'traces', "#{kase[:id]}_rep#{rep}.json"), JSON.pretty_generate(trace)

  usage = call['usage'] || { 'input_tokens' => 0, 'output_tokens' => 0, 'cache_read_input_tokens' => 0, 'cache_creation_input_tokens' => 0 }
  {
    prompt_id: kase[:id], rep:,
    prompt: [kase[:url], ("Target: #{kase[:target]}" if kase[:target]), ("Expected section: #{kase[:section]}" if kase[:section]), kase[:notes]].compact.join("\n"),
    tags: kase[:tags], status: judge_error ? 'judge_failed' : 'ok', stop_reason: call['stop_reason'], grade:, explanation: explain,
    model: call['model'], usage:, in_tokens: usage.values_at('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens').sum,
    out_tokens: usage['output_tokens'], latency_s: call['latency_s'], chip_count: total,
    judge_model: judged&.dig(:model), judge_usage: judged&.dig(:usage), judge_latency_s: judged&.dig(:latency_s),
    meta: {
      identity: IDENTITY, system_sha: call['system_sha'], prompt_sha: call['prompt_sha'], schema_sha: call['schema_sha'],
      backend: call['backend'], input: opts[:input], effort: opts[:effort], attempts: call['attempts'], judge_attempts:, cached_output: call['cached'] == true,
      judge_error: judge_error&.message, judge_failure_class: judge_error&.failure_class,
      recipe_found: found, problem: (result.problem unless found), import_problem: (result.problem if found), name: result.name,
      section: result.section&.name, expected_section: kase[:section], changes: result.changes, chips: [valid, total].compact.presence,
      block: !page.recipe_data.nil?, data_fallback: opts[:input] == 'data' && page.recipe_data.nil?, prompt_chars: request['prompt'].to_s.length,
      duration_ms: call['duration_ms'], duration_api_ms: call['duration_api_ms'], cli_cost_usd: call['cost_usd'], judge_cost_usd: judged&.dig(:cost_usd)
    }
  }
ensure
  Thread.current[:eval_reply] = nil
end

def run_job(kase, rep, opts)
  result = nil
  runner = Thread.new { Rails.application.executor.wrap { result = run_case(kase, rep, opts) } }
  runner.report_on_exception = false
  begin
    finished = runner.join(opts[:timeout])
  rescue ImportEval::CaseError => e
    append ERRORS, { prompt_id: kase[:id], rep:, failure_class: e.failure_class, phase: e.phase, error: e.message, attempts: e.attempts, model: e.model, usage: e.usage, at: Time.now.iso8601 }
    puts "  x #{kase[:id]} rep#{rep}: #{e.failure_class} (#{e.phase}): #{e.message.truncate(160)}"
    return e.failure_class
  rescue => e
    append ERRORS, { prompt_id: kase[:id], rep:, failure_class: 'harness_error', phase: 'harness', error: "#{e.class}: #{e.message}", backtrace: e.backtrace&.first(6), at: Time.now.iso8601 }
    puts "  x #{kase[:id]} rep#{rep}: harness_error: #{e.class}: #{e.message.truncate(160)}"
    return 'harness_error'
  end

  if finished.nil?
    runner.kill
    append ERRORS, { prompt_id: kase[:id], rep:, failure_class: 'timeout', phase: 'case', error: "case ceiling of #{opts[:timeout]}s", at: Time.now.iso8601 }
    puts "  x #{kase[:id]} rep#{rep}: timeout"
    return 'timeout'
  end

  append RESULTS, result
  g = result[:grade]
  puts format('  %s %-28s rep%d  detect=%d usable=%s shape=%s chips=%s section=%s qty=%s judge=%s  %ss/%ss%s', g['detection'] == 1 ? '+' : '-', kase[:id], rep,
              g['detection'], g['usable_import'] || '-', g['shape'] || '-', g['chips'] || '-', g['section'] || '-', g['quantity_recall'] || '-',
              ImportEval::Judge::RUBRIC.keys.map { g[it] || '-' }.join, result[:latency_s], result[:judge_latency_s] || '-',
              result[:status] == 'judge_failed' ? "  JUDGE FAILED: #{result.dig(:meta, :judge_error).to_s.truncate(100)}" : '')
  result[:status] == 'judge_failed' ? result.dig(:meta, :judge_failure_class) : nil
end

# --- jobs -----------------------------------------------------------------------------------------
cases = ImportEval::CASES
cases = cases.select { opts[:cases].include?(it[:id]) } if opts[:cases]
abort "No such cases: #{(opts[:cases] - cases.map { it[:id] }).join(', ')}" if opts[:cases] && cases.size != opts[:cases].size
if opts[:mode] == 'oracle'
  skipped = cases.select { it[:kind] == 'unformatted' }
  puts "oracle: no owner rewrite for #{skipped.map { it[:id] }.join(', ')}; skipped" if skipped.any? && !opts[:worker]
  cases -= skipped
end
all_jobs = cases.product((0...opts[:reps]).to_a)

# The planned grid only grows: every cell ever planned stays in it, so a
# cell that failed or never ran is reported rather than dropped.
grid = File.exist?(config_path) ? JSON.parse(File.read(config_path))['grid'].to_a : []
grid = (grid + all_jobs.map { |kase, rep| [kase[:id], rep] }).uniq.sort
unless opts[:worker]
  File.write config_path, JSON.pretty_generate(identity: IDENTITY, grid:, gate_files: GATE_COUNT, updated_at: Time.now.iso8601)
end

latest = ImportEval::Stats.latest_rows(OUT_DIR)
done   = latest.select { |_, row| row['status'] == 'ok' }.keys.to_set
jobs   = all_jobs.reject { |kase, rep| done.include?([kase[:id], rep]) }

if opts[:worker]
  index, count = opts[:worker]
  failed = false
  all_jobs.each_with_index do |(kase, rep), i|
    next unless i % count == index && jobs.include?([kase, rep])
    outcome = run_job(kase, rep, opts)
    if outcome == 'rate_limited'
      puts "  worker #{index}: the subscription's usage limit was reached; stopping."
      exit 3
    end
    failed ||= outcome == 'harness_error'
  end
  exit(failed ? 4 : 0)
end

puts "#{LABEL}: #{jobs.size} runs (#{cases.size} cases x #{opts[:reps]} reps, #{done.size} already done); " \
     "#{SYNTHETIC ? "synthetic #{opts[:mode]} output" : "#{opts[:model]} effort=#{opts[:effort]} via #{IDENTITY['backend']}"}, input=#{opts[:input]}, " \
     "judge=#{opts[:judge] ? ImportEval::Judge::MODEL : 'off'}, harness #{HARNESS_SHA[0, 12]}, grader #{IDENTITY['grader'][0, 12]}"
started = Time.now
workers = [opts[:concurrency], jobs.size].min
worker_failures = []
if workers <= 1
  jobs.each do |kase, rep|
    outcome = run_job(kase, rep, opts)
    worker_failures << "stopped: #{outcome}" and break if outcome == 'rate_limited'
  end
else
  argv = ARGV_ORIGINAL.reject { it == '--approve-harness' }
  pids = workers.times.map { Process.spawn(Gem.ruby, Rails.root.join('bin/rails').to_s, 'runner', __FILE__, *argv, '--worker', "#{it}/#{workers}") }
  pids.each_with_index do |pid, i|
    _, status = Process.wait2(pid)
    worker_failures << "worker #{i} exited #{status.exitstatus || status.inspect}" unless status.success?
  end
end
puts "#{LABEL}: #{(Time.now - started).round}s wall-clock for #{jobs.size} runs", ''
worker_failures.each { puts "WARNING: #{it}" }
summarize(opts)
exit 1 if worker_failures.any?
