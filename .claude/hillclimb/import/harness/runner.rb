# Recipe import eval runner. Formats each stored page with the real
# Import::Format (through Claude.call, the app's own backend) against a
# throwaway copy of the cookbook, grades the output, and writes
# <variant>/results.jsonl, traces/ and errors.jsonl.
#
#   bin/rails runner .claude/hillclimb/import/harness/runner.rb --variant vN --reps 2
#     [--input page|article|data] [--model ID] [--effort LEVEL] [--cases id,id] [--concurrency 3]
#     [--timeout-s 1200] [--no-judge] [--against VARIANT] [--cross-backend] [--summarize] [--approve-harness]
#     [--null | --constant | --oracle]   no model calls; write to _sanity/<mode>/
#     --budget USD   required for a run that calls a model
#
# --approve-harness is the owner's: it records the digest the gate checks.
# --budget is the owner's too: a run that calls a model prints its estimated
# cost and is refused without it, or when the estimate is over it. Ask for a
# number before each run, not once for a series: tuning invites another
# variant after every result, and the judge's calls cost several times the
# Format calls they grade.
#
# Exit status, from the whole planned grid once the run ends: 0 every cell
# completed; 3 finished, with cells whose Format call failed (scored as
# fails); 4 not finished: a harness error, judging outstanding, or cells
# never started; 2 the gate refused; 1 the run was refused before starting.
require 'optparse'
require 'digest'

HARNESS_DIR = File.expand_path(__dir__)
FLOW_DIR    = File.expand_path('..', HARNESS_DIR)
%w[budget cases checks cookbook judge probes stats].each { require File.join(HARNESS_DIR, it) }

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
  o.on('--timeout-s N', Integer, 'Ceiling on one Format call and its grading') { opts[:timeout] = it }
  o.on('--no-judge') { opts[:judge] = false }
  o.on('--against VARIANT', 'Paired comparison in the summary') { opts[:against] = it }
  o.on('--cross-backend', 'Allow the comparison across the CLI and the API') { opts[:cross_backend] = true }
  o.on('--summarize', 'Print the summary of what is on disk; run nothing') { opts[:summarize] = true }
  o.on('--null', 'Empty output for every case, no model call') { opts[:mode] = 'null' }
  o.on('--constant', 'The same well-formed recipe for every case, no model call') { opts[:mode] = 'constant' }
  o.on('--oracle', "The owner's own rewrite for every formatted case, no model call") { opts[:mode] = 'oracle' }
  o.on('--approve-harness') { opts[:approve] = true }
  o.on('--budget USD', Float, 'Most the run may cost, API-equivalent dollars') { opts[:budget] = it }
  o.on('--worker I/N') { opts[:worker] = it.split('/').map(&:to_i) }
end.parse!(ARGV.reject { it == '--' })

abort 'variant must be baseline or vN' unless opts[:variant].match?(/\A(baseline|v\d+)\z/)
abort 'concurrency is capped at 3: these calls draw on a personal subscription' if opts[:concurrency] > 3
abort "the model under test can't be the judge's model (#{ImportEval::Judge::MODEL})" if opts[:model] == ImportEval::Judge::MODEL
opts[:judge] = false unless opts[:mode] == 'model'
SYNTHETIC = opts[:mode] != 'model'
OUT_DIR   = SYNTHETIC ? File.join(FLOW_DIR, '_sanity', opts[:mode]) : File.join(FLOW_DIR, opts[:variant])
LABEL     = SYNTHETIC ? "_sanity/#{opts[:mode]}" : opts[:variant]

cases = ImportEval::CASES
cases = cases.select { opts[:cases].include?(it[:id]) } if opts[:cases]
abort "No such cases: #{(opts[:cases] - cases.map { it[:id] }).join(', ')}" if opts[:cases] && cases.size != opts[:cases].size
if opts[:mode] == 'oracle'
  skipped = cases.select { it[:kind] == 'unformatted' }
  puts "oracle: no owner rewrite for #{skipped.map { it[:id] }.join(', ')}; skipped" if skipped.any? && !opts[:worker]
  cases -= skipped
end
abort 'Nothing to run: --reps must be at least 1.' if opts[:reps] < 1
abort 'Nothing to run: no cases selected.' if cases.empty?

# --- budget -------------------------------------------------------------------------------------
# Before the gate, so the cost shows while a changed harness waits for approval.
if !SYNTHETIC && !opts[:summarize] && !opts[:worker]
  planned  = cases.product((0...opts[:reps]).to_a).map { |kase, rep| [kase[:id], rep] }
  resumed  = File.exist?(File.join(OUT_DIR, 'run.json')) ? JSON.parse(File.read(File.join(OUT_DIR, 'run.json')))['grid'].to_a : []
  estimate = ImportEval::Budget.estimate(FLOW_DIR, OUT_DIR, (resumed + planned).uniq, model: opts[:model], effort: opts[:effort], judge: opts[:judge])
  puts "#{LABEL} estimate: #{estimate} (API-equivalent, from the runs on disk)"
  abort 'Refused: a run that calls a model needs --budget USD, and the number is the owner\'s to give.' unless opts[:budget]
  abort "Refused: the estimate is over the --budget of $#{opts[:budget]}." if estimate.total > opts[:budget]
end

# --- harness integrity gate --------------------------------------------------------------------
# The digest covers this runner, _state.json, every file its harness_paths
# globs match (the harness code, the cookbook snapshot, the stored pages) and
# its app_paths: the app code that grades or serves (the markup checks, the
# chip grammar, the page cleaner, both Claude backends). Import::Format is
# left out because it holds the prompt a variant tunes; what it sends is in
# the run identity below.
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
  puts ImportEval::Stats.summarize(OUT_DIR, label: LABEL, against:, cross_backend: opts[:cross_backend])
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
  # and a cached output being re-graded. In a synthetic mode nothing reaches
  # a backend. Through the API, server-side fallbacks are off, so a refusal
  # fails the cell instead of being answered by another model.
  module ClaudeStub
    def call(**kwargs)
      reply = Thread.current[:eval_reply]
      return reply if reply
      raise 'a synthetic run tried to call Claude' if SYNTHETIC
      kwargs[:fallbacks] = false if backend == Claude::Api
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

PAGES = File.join(FLOW_DIR, '_fixtures', 'pages')

def page_for(kase) = Import::Page.new(File.read(File.join(PAGES, "#{kase[:id]}.html")), url: kase[:url])

def format_for(kase, page, opts)
  Import::Format.new(page, cookbook: ImportEval::Cookbook.build_for(kase), variant: opts[:input], model: opts[:model], effort: opts[:effort])
end

def request_of(format) = { 'system' => format.system_prompt, 'prompt' => format.prompt, 'schema' => format.schema }

def request_sha(request) = sha(JSON.generate(request.values_at('system', 'prompt', 'schema')))

# --- run identity ---------------------------------------------------------------------------------
# A directory holds one configuration, IDENTITY, whose digest is stamped on
# every output, row and error it holds, and one effective request per case
# (system prompt, user prompt and schema as Format renders them for that
# page), whose hash is stamped beside it. Nothing made under another digest
# or request is resumed, reused or summarised.

ImportEval::Cookbook.connect!
backend  = SYNTHETIC ? 'none' : Claude.backend.name
IDENTITY = {
  'mode' => opts[:mode], 'model' => opts[:model], 'effort' => opts[:effort], 'input' => opts[:input], 'backend' => backend,
  'fallbacks' => backend == 'Claude::Api' ? 'off' : 'n/a',
  'judge' => (ImportEval::Judge.identity if opts[:judge]), 'judge_model' => (ImportEval::Judge::MODEL if opts[:judge]),
  'grader' => ImportEval::Probes.fingerprint, 'harness' => HARNESS_SHA
}.freeze
DIGEST = ImportEval::Stats.digest(IDENTITY)

FileUtils.mkdir_p [File.join(OUT_DIR, 'traces'), File.join(OUT_DIR, 'outputs'), File.join(OUT_DIR, 'judge')]
manifest_path = File.join(OUT_DIR, 'run.json')

if opts[:worker]
  manifest = JSON.parse(File.read(manifest_path))
  abort "worker: #{LABEL}'s manifest is #{manifest['digest'][0, 12]}, this process is #{DIGEST[0, 12]}" unless manifest['digest'] == DIGEST
  REQUESTS = manifest['requests'].freeze
else
  # One run per directory at a time: the lock is held until this process exits.
  LOCK = File.open(File.join(OUT_DIR, 'run.lock'), File::RDWR | File::CREAT)
  abort "#{LABEL} is being run by another process." unless LOCK.flock(File::LOCK_EX | File::LOCK_NB)

  # Every case the directory already holds is rendered again with the ones
  # selected now, so a prompt change can't hide behind a run of other cases.
  existing = JSON.parse(File.read(manifest_path)) if File.exist?(manifest_path)
  rendered = (existing&.dig('requests')&.keys.to_a | cases.map { it[:id] }).map { ImportEval.find(it) }
  requests = rendered.to_h { |kase| [kase[:id], request_sha(request_of(format_for(kase, page_for(kase), opts)))] }
  if existing
    if existing['digest'] != DIGEST
      differs = IDENTITY.keys.select { existing.dig('identity', it) != IDENTITY[it] }
      abort "#{LABEL} was run under a different identity (#{differs.join(', ').presence || 'digest'}). Use a new variant."
    end
    changed = requests.select { |id, digest| existing['requests'].key?(id) && existing['requests'][id] != digest }.keys
    abort "#{LABEL}: Format now sends a different request for #{changed.join(', ')}. Use a new variant." if changed.any?
  end
  problems = ImportEval::Stats.artifact_problems(OUT_DIR, existing)
  abort "#{LABEL} can't be resumed: #{problems.first(5).join('; ')}#{" (and #{problems.size - 5} more)" if problems.size > 5}" if problems.any?

  grid = (existing&.dig('grid').to_a + cases.product((0...opts[:reps]).to_a).map { |kase, rep| [kase[:id], rep] }).uniq.sort
  REQUESTS = (existing&.dig('requests') || {}).merge(requests).freeze
  manifest = { digest: DIGEST, identity: IDENTITY, requests: REQUESTS, requests_digest: ImportEval::Stats.requests_digest(REQUESTS), grid:,
               gate_files: GATE_COUNT, created_at: existing&.dig('created_at') || Time.now.iso8601, updated_at: Time.now.iso8601 }
  File.write "#{manifest_path}.tmp", JSON.pretty_generate(manifest)
  File.rename "#{manifest_path}.tmp", manifest_path
end

RESULTS = File.join(OUT_DIR, 'results.jsonl')
ERRORS  = File.join(OUT_DIR, 'errors.jsonl')

def append(path, row)
  File.open(path, 'a') do |f|
    f.flock File::LOCK_EX
    f.puts row.to_json
  end
end

def record_error(kase, rep, failure_class:, phase:, error:, **extra)
  append ERRORS, { prompt_id: kase[:id], rep:, digest: DIGEST, request_sha: REQUESTS[kase[:id]], failure_class:, phase:, error:, **extra, at: Time.now.iso8601 }
  puts "  x #{kase[:id]} rep#{rep}: #{failure_class} (#{phase}): #{error.to_s.truncate(160)}"
end

def failure_class_for(message)
  case message
  when /usage limit|limit reached|out of extra usage/i then 'rate_limited'
  when /took longer/i then 'timeout'
  when /overloaded|rate.?limit|429|529|5\d\d|ECONNRESET|socket hang up/i then 'transient'
  when /max.?tokens|output token|ran past/i then 'truncated'
  when /declined this request|refus/i then 'refused'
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
    blank.merge('name' => 'Pulled Pork', 'instructions' => Import::Markup.sanitize(ActionText::Content.new(body).to_html), 'section_id' => '10')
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

# [Result, call record]. A real call is cached under outputs/ the moment it
# returns, with the request that produced it and this run's digest, so a
# grading or judging failure re-grades the same output on resume.
def format_case(kase, rep, format, opts, deadline, state)
  request = request_of(format)
  digest  = request_sha(request)
  raise "Format's request for #{kase[:id]} differs from the manifest's" unless digest == REQUESTS[kase[:id]]

  cache  = File.join(OUT_DIR, 'outputs', "#{kase[:id]}_rep#{rep}.json")
  cached = JSON.parse(File.read(cache)) if File.exist?(cache)
  raise "cached output #{File.basename(cache)} was made under another identity or request" if cached && cached.values_at('digest', 'request_sha') != [DIGEST, digest]

  if cached || SYNTHETIC
    output = cached ? cached['output'] : synthetic_output(kase, opts[:mode])
    Thread.current[:eval_reply] = Claude::Reply.new(output:, model: cached ? cached['model'] : "synthetic-#{opts[:mode]}",
                                                    input_tokens: cached&.dig('input_tokens').to_i, output_tokens: cached&.dig('output_tokens').to_i)
    record = cached ? cached.merge('cached' => true) : { 'attempts' => 0, 'latency_s' => 0, 'model' => "synthetic-#{opts[:mode]}", 'request' => request }
    return [format.call, record]
  end

  attempts = 0
  begin
    attempts += 1
    Thread.current[:eval_raw] = nil
    state[:phase] = 'format'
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
  rescue Import::Error => e
    raise ImportEval::CaseError.new(e.message, failure_class: 'refused_by_app', phase: 'format', attempts:)
  end
  state[:phase] = 'grade'

  raw    = Thread.current[:eval_raw] or raise 'the backend answered but the recorder saw nothing: has Claude::Cli.parse or Claude::Api.reply_for moved?'
  served = served_from(raw)
  usage  = usage_from(raw)
  raise ImportEval::CaseError.new('the reply carries no served model', failure_class: 'served_model_missing', phase: 'format', attempts:, usage:) if served.blank?
  unless served == opts[:model]
    raise ImportEval::CaseError.new("served by #{served}, not #{opts[:model]}", failure_class: 'served_model_mismatch', phase: 'format', attempts:, model: served, usage:)
  end
  if usage['output_tokens'].zero? || usage.values_at('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens').sum.zero? || latency <= 0
    raise "a reply without usage or timing: #{usage.inspect}"
  end

  reply  = format.reply
  body   = raw['body'] || {}
  record = { 'prompt_id' => kase[:id], 'rep' => rep, 'digest' => DIGEST, 'request_sha' => digest, 'output' => reply.output, 'model' => served, 'backend' => raw['backend'],
             'input_tokens' => reply.input_tokens, 'output_tokens' => reply.output_tokens, 'usage' => usage, 'latency_s' => latency.round(2),
             'attempts' => attempts, 'stop_reason' => raw['stop_reason'] || body['stop_reason'] || body['subtype'],
             'duration_ms' => body['duration_ms'], 'duration_api_ms' => body['duration_api_ms'], 'cost_usd' => body['total_cost_usd'],
             'model_usage' => body['modelUsage'], 'at' => Time.now.iso8601, 'request' => request }
  File.write "#{cache}.tmp", JSON.pretty_generate(record)
  File.rename "#{cache}.tmp", cache
  [result, record]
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

# The Format phase: one call and every programmatic grade, as a row that is
# persisted before any judging. [row, page, result].
def grade_case(kase, rep, opts, state)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + opts[:timeout]
  fixture  = JSON.parse(File.read(File.join(PAGES, "#{kase[:id]}.json")))
  page     = page_for(kase)
  format   = format_for(kase, page, opts)
  assert_own_recipe_hidden(kase, format)

  result, call = format_case(kase, rep, format, opts, deadline, state)
  state[:phase] = 'grade'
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

  valid = total = unmatched = nil
  if found
    raw_problems = Import::Markup.shape_problems(raw['instructions']) + checks.markup_problems(raw['instructions'])
    problems     = Import::Markup.shape_problems(result.instructions)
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
    recall, notes, unmatched = checks.quantity_recall(lines, result.instructions) if lines.any?
    if recall
      grade['quantity_recall'] = recall
      explain['quantity_recall'] = notes.empty? ? 'every source amount is on a line for the same ingredient' : notes.join('; ')
    end
  elsif expected
    grade['shape'] = grade['shape_raw'] = 0
    explain['shape'] = explain['shape_raw'] = 'no recipe returned for a page that has one'
    grade['section'] = 0 if kase[:section]
    grade['quantity_recall'] = 0 if lines.any? { checks.slots(it).any? }
  end

  judging = opts[:judge] && found
  # Without a recipe there is nothing to judge: the items every recipe has
  # score 0 here, and the ones that may not apply score 0 in the summary
  # only where a judged cell of the case found them applicable.
  if opts[:judge] && !found && expected
    (ImportEval::Judge::RUBRIC.keys - ImportEval::Stats::NA_ALLOWED).each do |item|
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
  row = {
    prompt_id: kase[:id], rep:, digest: DIGEST, request_sha: REQUESTS[kase[:id]],
    prompt: [kase[:url], ("Target: #{kase[:target]}" if kase[:target]), ("Expected section: #{kase[:section]}" if kase[:section]), kase[:notes]].compact.join("\n"),
    tags: kase[:tags], status: judging ? 'judge_pending' : 'ok', judged: false, stop_reason: call['stop_reason'], grade:, explanation: explain,
    model: call['model'], usage:, in_tokens: usage.values_at('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens').sum,
    out_tokens: usage['output_tokens'], latency_s: call['latency_s'], chip_count: total, unmatched_amount_lines: unmatched,
    meta: {
      backend: call['backend'], input: opts[:input], effort: opts[:effort], attempts: call['attempts'], cached_output: call['cached'] == true,
      recipe_found: found, problem: (result.problem unless found), import_problem: (result.problem if found), name: result.name,
      section: result.section&.name, expected_section: kase[:section], changes: result.changes, chips: [valid, total].compact.presence,
      block: !page.recipe_data.nil?, data_fallback: opts[:input] == 'data' && page.recipe_data.nil?, prompt_chars: request['prompt'].to_s.length,
      duration_ms: call['duration_ms'], duration_api_ms: call['duration_api_ms'], cli_cost_usd: call['cost_usd']
    }
  }
  [row, page, result]
ensure
  Thread.current[:eval_reply] = nil
end

# The judge phase, on a persisted row: the row again with the judge's
# grades, or marked judge_failed with its programmatic grades kept.
def judge_row(kase, rep, row, page, result)
  prompt = ImportEval::Judge.prompt(kase, page_text: page.text(:page), block: page.recipe_data,
                                    name: result.name, instructions: result.instructions, changes: result.changes)
  attempts = 0
  begin
    attempts += 1
    judged = ImportEval::Judge.grade(prompt)
  rescue ImportEval::Judge::Error => e
    if e.failure_class == 'transient' && attempts < 3
      sleep backoff(attempts)
      retry
    end
    record_error(kase, rep, failure_class: e.failure_class, phase: 'judge', error: e.message, attempts:)
    return row.deep_merge(status: 'judge_failed', meta: { judge_error: e.message, judge_failure_class: e.failure_class, judge_attempts: attempts })
  end
  File.write File.join(OUT_DIR, 'judge', "#{kase[:id]}_rep#{rep}.json"),
             JSON.pretty_generate(prompt_id: kase[:id], rep:, digest: DIGEST, request_sha: REQUESTS[kase[:id]], identity: ImportEval::Judge.identity, prompt:, verdicts: judged[:items], model: judged[:model], usage: judged[:usage])
  row.merge(status: 'ok', judged: true, grade: row[:grade].merge(ImportEval::Judge.scores(judged[:items])),
            explanation: row[:explanation].merge(ImportEval::Judge.explanations(judged[:items])),
            judge_model: judged[:model], judge_usage: judged[:usage], judge_latency_s: judged[:latency_s],
            meta: row[:meta].merge(judge_attempts: attempts, judge_cost_usd: judged[:cost_usd]))
end

# Runs a block on its own thread with a ceiling. [value, :ok] or [error, :raised] or [nil, :timeout].
def bounded(seconds)
  value = error = nil
  thread = Thread.new do
    Rails.application.executor.wrap { value = yield }
  rescue Exception => e # rubocop:disable Lint/RescueException
    error = e
  end
  return [nil, :timeout].tap { thread.kill } unless thread.join(seconds)
  error ? [error, :raised] : [value, :ok]
end

# Each phase is bounded and classified on its own: a Format failure, a
# harness defect (in setup, grading or judging) and a judge failure are
# different outcomes, and a judge problem never costs the Format row.
def run_job(kase, rep, opts)
  state = { phase: 'setup' }
  value, how = bounded(opts[:timeout]) { grade_case(kase, rep, opts, state) }
  case how
  when :timeout
    phase = state[:phase] == 'format' ? 'format' : 'harness'
    record_error(kase, rep, failure_class: phase == 'format' ? 'timeout' : 'harness_error', phase:, error: "no answer within #{opts[:timeout]}s, during #{state[:phase]}")
    return phase == 'format' ? 'timeout' : 'harness_error'
  when :raised
    if value.is_a?(ImportEval::CaseError)
      record_error(kase, rep, failure_class: value.failure_class, phase: value.phase, error: value.message, attempts: value.attempts, model: value.model, usage: value.usage)
      return value.failure_class
    end
    record_error(kase, rep, failure_class: 'harness_error', phase: 'harness', error: "#{value.class}: #{value.message} (during #{state[:phase]})", backtrace: value.backtrace&.first(6))
    return 'harness_error'
  end

  row, page, result = value
  append RESULTS, row
  if row[:status] == 'judge_pending'
    judged, how = bounded(ImportEval::Judge::TIMEOUT + 60) { judge_row(kase, rep, row, page, result) }
    case how
    when :timeout
      record_error(kase, rep, failure_class: 'timeout', phase: 'judge', error: "no judge answer within #{ImportEval::Judge::TIMEOUT + 60}s")
      row = row.deep_merge(status: 'judge_failed', meta: { judge_error: 'timeout', judge_failure_class: 'timeout' })
    when :raised
      record_error(kase, rep, failure_class: 'harness_error', phase: 'judge', error: "#{judged.class}: #{judged.message}", backtrace: judged.backtrace&.first(6))
      return 'harness_error'
    else
      row = judged
    end
    append RESULTS, row
  end

  g = row[:grade]
  puts format('  %s %-28s rep%d  detect=%d usable=%s shape=%s chips=%s section=%s qty=%s judge=%s  %ss/%ss%s', g['detection'] == 1 ? '+' : '-', kase[:id], rep,
              g['detection'], g['usable_import'] || '-', g['shape'] || '-', g['chips'] || '-', g['section'] || '-', g['quantity_recall'] || '-',
              ImportEval::Judge::RUBRIC.keys.map { g[it] || '-' }.join, row[:latency_s], row[:judge_latency_s] || '-',
              row[:status] == 'judge_failed' ? "  JUDGE FAILED: #{row.dig(:meta, :judge_error).to_s.truncate(100)}" : '')
  row[:status] == 'judge_failed' ? row.dig(:meta, :judge_failure_class) : nil
end

# --- jobs -----------------------------------------------------------------------------------------
all_jobs = cases.product((0...opts[:reps]).to_a)
latest   = ImportEval::Stats.latest_rows(OUT_DIR)
done     = latest.select { |_, row| row['status'] == 'ok' }.keys.to_set
jobs     = all_jobs.reject { |kase, rep| done.include?([kase[:id], rep]) }

if opts[:worker]
  index, count = opts[:worker]
  failed = false
  # Partitioned over the whole job list, which every worker computes the same.
  all_jobs.each_with_index do |(kase, rep), i|
    next unless i % count == index && !done.include?([kase[:id], rep])
    outcome = run_job(kase, rep, opts)
    if outcome == 'rate_limited'
      puts "  worker #{index}: the subscription's usage limit was reached; stopping."
      exit 3
    end
    failed ||= outcome == 'harness_error'
  end
  exit(failed ? 4 : 0)
end

puts "#{LABEL}: #{jobs.size} runs (#{cases.size} cases x #{opts[:reps]} reps, #{all_jobs.size - jobs.size} already done); " \
     "#{SYNTHETIC ? "synthetic #{opts[:mode]} output" : "#{opts[:model]} effort=#{opts[:effort]} via #{backend}"}, input=#{opts[:input]}, " \
     "judge=#{opts[:judge] ? ImportEval::Judge::MODEL : 'off'}, run #{DIGEST[0, 12]}, harness #{HARNESS_SHA[0, 12]}, grader #{IDENTITY['grader'][0, 12]}"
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

completeness = ImportEval::Stats.completeness(OUT_DIR)
puts '', "Completeness: #{completeness[:line]}"
exit completeness[:status]
