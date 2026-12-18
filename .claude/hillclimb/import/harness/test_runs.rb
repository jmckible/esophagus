# Tests what the summary and the comparison make of a variant directory:
# artifacts checked against the manifest, cell states, how a failed cell is
# scored, paired comparison, and the exit status a run ends with. Builds
# small directories by hand; calls no model.
#
#   bin/rails runner .claude/hillclimb/import/harness/test_runs.rb
require 'minitest/autorun'
require 'tmpdir'
%w[budget cases checks cookbook judge stats].each { require_relative it }

class ImportEvalRunsTest < Minitest::Test
  S        = ImportEval::Stats
  IDENTITY = { 'mode' => 'model', 'model' => 'claude-opus-5-5', 'effort' => 'medium', 'input' => 'page', 'backend' => 'Claude::Cli',
               'fallbacks' => 'n/a', 'judge' => 'j', 'judge_model' => 'claude-fable-5-2', 'grader' => 'g', 'harness' => 'h' }.freeze
  CASES    = ImportEval::CASES.select { it[:kind] == 'recipe' }.first(12).map { it[:id] }.freeze

  def setup
    @root = Dir.mktmpdir('import-eval-test-')
  rescue SystemCallError, ArgumentError => e
    flunk "These tests build variant directories in a temp directory and can't make one (#{e.message}). Set TMPDIR to a writable directory."
  end

  def teardown = (FileUtils.rm_rf(@root) if @root)

  # A variant directory; rows are [case, rep, status, grade] (grade merged
  # over a passing programmatic grade).
  def variant(name, rows:, errors: [], identity: IDENTITY, cases: rows.map(&:first).uniq | errors.map(&:first), reps: 2)
    dir = File.join(@root, name)
    FileUtils.mkdir_p [File.join(dir, 'outputs'), File.join(dir, 'judge')]
    digest   = S.digest(identity)
    requests = cases.to_h { [it, "r-#{it}"] }
    File.write File.join(dir, 'run.json'), { digest:, identity:, requests:, requests_digest: S.requests_digest(requests), grid: cases.product((0...reps).to_a) }.to_json
    base = { 'detection' => 1, 'usable_import' => 1, 'shape' => 1, 'shape_raw' => 1 }
    File.write File.join(dir, 'results.jsonl'), rows.map { |id, rep, status, grade|
      found = !grade.delete(:declined)
      { prompt_id: id, rep:, digest:, request_sha: requests[id], status:, judged: found && grade.keys.intersect?(S::JUDGED),
        grade: base.merge(grade), meta: { recipe_found: found } }.to_json
    }.join("\n") + "\n"
    File.write File.join(dir, 'errors.jsonl'), errors.map { |id, rep, phase|
      { prompt_id: id, rep:, digest:, request_sha: requests[id], phase:, failure_class: 'timeout' }.to_json
    }.join("\n")
    dir
  end

  def judged(value, **more) = S::JUDGED.to_h { [it, value] }.merge(more.transform_keys(&:to_s))

  def compare(a, b) = S.summarize(a, label: 'a', against: { dir: b, label: 'b' })

  def row_for(text, metric) = text.lines.find { it.start_with?("| #{metric} |") && it.count('|') > 6 }

  def test_missing_judgments_cannot_make_a_winner
    a = variant('a', rows: CASES.first(10).flat_map { [[it, 0, 'judge_failed', {}], [it, 1, 'ok', judged(1)]] })
    b = variant('b', rows: CASES.first(10).flat_map { [[it, 0, 'ok', judged(0)], [it, 1, 'ok', judged(1)]] })
    text = compare(a, b)
    assert_match(/refused: 10 cells await the judge/, row_for(text, 'timing'))
    assert_match(/\| detection \| 0\.000 \|/, row_for(text, 'detection'))
  end

  def test_cells_are_paired_before_averaging
    a = variant('a', rows: CASES.first(10).flat_map { [[it, 0, 'ok', judged(1, timing: nil)], [it, 1, 'ok', judged(1)]] })
    b = variant('b', rows: CASES.first(10).flat_map { [[it, 0, 'ok', judged(0)], [it, 1, 'ok', judged(1)]] })
    timing = row_for(compare(a, b), 'timing')
    assert_match(/\| timing \| 0\.000 \| .* \| 10 \| 10 \| no \|/, timing)
  end

  def test_under_ten_pairs_there_is_no_delta
    few = CASES.first(5)
    a = variant('a', rows: few.flat_map { [[it, 0, 'ok', judged(1)], [it, 1, 'ok', judged(1)]] })
    b = variant('b', rows: few.flat_map { [[it, 0, 'ok', judged(0)], [it, 1, 'ok', judged(0)]] })
    assert_match(/\| voice \| - \| - \| 5 \| 10 \| too few pairs/, row_for(compare(a, b), 'voice'))
  end

  def test_a_failed_format_cell_scores_from_the_case
    id = CASES.first
    dir = variant('a', rows: [[id, 1, 'ok', judged(1, mise: nil)]], errors: [[id, 0, 'format']])
    failed = S.cells(dir)[:rows].find { it['status'] == 'failed' }
    assert_equal 0, failed['grade']['shape']
    assert_equal 0, failed['grade']['shape_raw']
    assert_nil failed['grade']['chips']
    assert_equal 0, failed['grade']['timing']
    assert_nil failed['grade']['mise']
  end

  def test_artifacts_from_another_run_are_refused
    dir = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]])
    File.open(File.join(dir, 'results.jsonl'), 'a') { it.puts({ prompt_id: CASES.first, rep: 1, digest: 'other', request_sha: 'x', status: 'ok', grade: {} }.to_json) }
    assert_match(/Refused: .*from another run/, S.summarize(dir, label: 'a'))
    File.delete File.join(dir, 'run.json')
    assert_equal ['a holds results but no run.json'], S.artifact_problems(dir)
  end

  def test_the_manifest_must_match_its_own_fields
    dir = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]])
    manifest = JSON.parse(File.read(File.join(dir, 'run.json')))
    assert_empty S.artifact_problems(dir, manifest)
    assert_includes S.artifact_problems(dir, manifest.merge('identity' => IDENTITY.merge('effort' => 'high'))), 'the manifest digest does not match its identity'
    forged = manifest.merge('requests' => manifest['requests'].merge(CASES.first => 'other'))
    assert_includes S.artifact_problems(dir, forged), 'the manifest requests digest does not match its requests'
  end

  def test_outputs_errors_and_judge_records_are_bound_to_their_cell
    dir    = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]], reps: 1)
    digest = S.digest(IDENTITY)
    good   = { prompt_id: CASES.first, rep: 0, digest:, request_sha: "r-#{CASES.first}" }
    File.write File.join(dir, 'judge', "#{CASES.first}_rep0.json"), good.to_json
    File.write File.join(dir, 'outputs', "#{CASES.first}_rep0.json"), good.to_json
    assert_empty S.artifact_problems(dir)
    File.write File.join(dir, 'judge', "#{CASES.first}_rep0.json"), good.merge(prompt_id: CASES[1]).to_json
    File.write File.join(dir, 'outputs', "#{CASES.first}_rep3.json"), good.merge(rep: 3).to_json
    File.open(File.join(dir, 'errors.jsonl'), 'a') { it.puts good.merge(rep: 5, phase: 'format').to_json }
    assert_equal ["error #{CASES.first} rep5 is outside the grid", "output #{CASES.first}_rep3.json is outside the grid",
                  "judge record #{CASES.first}_rep0.json names #{CASES[1]} rep0"], S.artifact_problems(dir)
  end

  def test_a_declined_recipe_is_not_evidence_of_applicability
    id = CASES.first
    declined = (S::JUDGED - S::NA_ALLOWED).to_h { [it, 0] }.merge(declined: true)
    dir = variant('a', rows: [[id, 0, 'ok', declined], [id, 1, 'ok', judged(1, mise: nil, timing: nil)]])
    assert_equal Set['quantities_in_steps'], S.applicable_items(S.latest_rows(dir).values)[id]
    rows = S.cells(dir)[:rows].sort_by { it['rep'] }
    assert_equal [nil, 0, nil], rows.first['grade'].values_at('mise', 'quantities_in_steps', 'timing')
    assert_equal 0, rows.first['grade']['voice']
  end

  def test_a_changed_request_is_from_another_run
    dir = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]])
    manifest = JSON.parse(File.read(File.join(dir, 'run.json')))
    manifest['requests'][CASES.first] = 'changed'
    manifest['requests_digest'] = S.requests_digest(manifest['requests'])
    assert_equal ["row #{CASES.first} rep0 is from another run"], S.artifact_problems(dir, manifest)
  end

  def test_completeness_tells_failures_from_unfinished_work
    complete = CASES.flat_map { [[it, 0, 'ok', judged(1)], [it, 1, 'ok', judged(1)]] }
    assert_equal 0, S.completeness(variant('a', rows: complete))[:status]
    assert_equal 3, S.completeness(variant('b', rows: complete.drop(1), errors: [[CASES.first, 0, 'format']]))[:status]
    assert_equal 4, S.completeness(variant('c', rows: complete.drop(1), errors: [[CASES.first, 0, 'harness']]))[:status]
    assert_equal 4, S.completeness(variant('d', rows: complete.drop(1)))[:status]
    assert_equal 4, S.completeness(variant('e', rows: complete.drop(1) + [[CASES.first, 0, 'judge_pending', {}]]))[:status]
  end

  def test_a_comparison_across_backends_needs_the_flag
    rows = CASES.flat_map { [[it, 0, 'ok', judged(1)], [it, 1, 'ok', judged(1)]] }
    a = variant('a', rows:)
    b = variant('b', rows:, identity: IDENTITY.merge('backend' => 'Claude::Api', 'fallbacks' => 'off'))
    assert_match(/refused: graded or served differently \(backend differ/, compare(a, b))
    assert_match(/\| detection \| /, S.summarize(a, label: 'a', against: { dir: b, label: 'b' }, cross_backend: true))
  end

  def test_citations_are_looked_up_in_the_page_and_the_candidate
    dir = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]])
    prompt = { page_text: "Whisk the eggs   with sugar.\nBake 20 minutes.", recipe_block: nil,
               candidate: { name: 'Cake', instructions: '<ol><li>Bake &amp; cool.</li></ol>', changes: [] } }.to_json
    verdicts = {
      'voice' => { 'verdict' => 'pass', 'cited' => 'Whisk the eggs with sugar.', 'reason' => 'r' },
      'timing' => { 'verdict' => 'fail', 'cited' => 'Whisk the eggs … Bake 20 minutes.', 'reason' => 'r' },
      'mise' => { 'verdict' => 'pass', 'cited' => 'Bake & cool.', 'reason' => 'r' },
      'method_fidelity' => { 'verdict' => 'fail', 'cited' => 'Bake 25 minutes.', 'reason' => 'r' },
      'quantities_in_steps' => { 'verdict' => 'na', 'cited' => 'nothing', 'reason' => 'r' },
      'quantity_fidelity' => { 'verdict' => 'pass', 'cited' => ' … ', 'reason' => 'r' },
      'changes_reported' => { 'verdict' => 'pass', 'cited' => '"..."', 'reason' => 'r' }
    }
    File.write File.join(dir, 'judge', "#{CASES.first}_rep0.json"), { digest: S.digest(IDENTITY), prompt:, verdicts: }.to_json
    missing, checked, = S.citations(dir)
    assert_equal [3, 6], [missing, checked]
  end
end

class ImportEvalBudgetTest < Minitest::Test
  B = ImportEval::Budget

  def setup = (@root = Dir.mktmpdir('import-eval-budget-'))
  def teardown = (FileUtils.rm_rf(@root) if @root)

  def run_dir(name, rows)
    dir = File.join(@root, name)
    FileUtils.mkdir_p [File.join(dir, 'outputs'), File.join(dir, 'judge')]
    File.write File.join(dir, 'results.jsonl'), rows.map { |id, rep, model, format, judge|
      { prompt_id: id, rep:, model:, meta: { effort: 'medium', cli_cost_usd: format, judge_cost_usd: judge }.compact }.to_json
    }.join("\n") + "\n"
    dir
  end

  def test_each_case_costs_what_it_cost_before
    run_dir('v1', [['a', 0, 'm', 0.1, 0.3], ['a', 1, 'm', 0.3, 0.5], ['b', 0, 'm', 1.0, 2.0]])
    estimate = B.estimate(@root, File.join(@root, 'v2'), [['a', 0], ['b', 0]], model: 'm', effort: 'medium', judge: true)
    assert_in_delta 1.2, estimate.format_usd
    assert_in_delta 2.4, estimate.judge_usd
    assert_equal [2, 2], [estimate.format_calls, estimate.judge_calls]
  end

  def test_only_the_last_row_of_a_cell_counts
    run_dir('v1', [['a', 0, 'm', 0.2, nil], ['a', 0, 'm', 0.2, 0.6]])
    estimate = B.estimate(@root, File.join(@root, 'v2'), [['a', 0]], model: 'm', effort: 'medium', judge: true)
    assert_in_delta 0.8, estimate.total
  end

  def test_a_new_case_costs_the_mean_and_another_model_is_ignored
    run_dir('v1', [['a', 0, 'm', 0.2, 0.4], ['b', 0, 'm', 0.4, 0.8], ['c', 0, 'other', 9.0, 0.6]])
    estimate = B.estimate(@root, File.join(@root, 'v2'), [['new', 0]], model: 'm', effort: 'medium', judge: true)
    assert_in_delta 0.3, estimate.format_usd
    assert_in_delta 0.6, estimate.judge_usd
  end

  def test_with_no_history_the_fallback_applies
    estimate = B.estimate(@root, File.join(@root, 'v1'), [['a', 0]], model: 'm', effort: 'medium', judge: true)
    assert_in_delta B::FALLBACK.values.sum, estimate.total
  end

  def test_stored_outputs_and_verdicts_cost_nothing_and_no_judge_skips_it
    dir = run_dir('v1', [['a', 0, 'm', 0.2, 0.4]])
    File.write File.join(dir, 'outputs', 'a_rep0.json'), '{}'
    resumed = B.estimate(@root, dir, [['a', 0], ['a', 1]], model: 'm', effort: 'medium', judge: true)
    assert_equal [1, 2], [resumed.format_calls, resumed.judge_calls]
    File.write File.join(dir, 'judge', 'a_rep0.json'), '{}'
    unjudged = B.estimate(@root, dir, [['a', 0], ['a', 1]], model: 'm', effort: 'medium', judge: false)
    assert_equal [1, 0, 0], [unjudged.format_calls, unjudged.judge_calls, unjudged.judge_usd]
  end
end
