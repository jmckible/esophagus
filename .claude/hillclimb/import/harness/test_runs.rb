# Tests what the summary and the comparison make of a variant directory:
# artifacts checked against the manifest, cell states, how a failed cell is
# scored, paired comparison, and the exit status a run ends with. Builds
# small directories by hand; calls no model.
#
#   bin/rails runner .claude/hillclimb/import/harness/test_runs.rb
require 'minitest/autorun'
require 'tmpdir'
%w[cases checks cookbook judge stats].each { require_relative it }

class ImportEvalRunsTest < Minitest::Test
  S        = ImportEval::Stats
  IDENTITY = { 'mode' => 'model', 'model' => 'claude-opus-5-5', 'effort' => 'medium', 'input' => 'page', 'backend' => 'Claude::Cli',
               'fallbacks' => 'n/a', 'judge' => 'j', 'judge_model' => 'claude-fable-5-2', 'grader' => 'g', 'harness' => 'h' }.freeze
  CASES    = ImportEval::CASES.select { it[:kind] == 'recipe' }.first(12).map { it[:id] }.freeze

  def setup = @root = Dir.mktmpdir('import-eval-test-')

  def teardown = FileUtils.rm_rf(@root)

  # A variant directory; rows are [case, rep, status, grade] (grade merged
  # over a passing programmatic grade).
  def variant(name, rows:, errors: [], identity: IDENTITY, cases: rows.map(&:first).uniq | errors.map(&:first), reps: 2)
    dir = File.join(@root, name)
    FileUtils.mkdir_p [File.join(dir, 'outputs'), File.join(dir, 'judge')]
    digest   = S.digest(identity)
    requests = cases.to_h { [it, "r-#{it}"] }
    File.write File.join(dir, 'run.json'), { digest:, identity:, requests:, grid: cases.product((0...reps).to_a) }.to_json
    base = { 'detection' => 1, 'usable_import' => 1, 'shape' => 1, 'shape_raw' => 1 }
    File.write File.join(dir, 'results.jsonl'), rows.map { |id, rep, status, grade|
      { prompt_id: id, rep:, digest:, request_sha: requests[id], status:, grade: base.merge(grade), meta: { recipe_found: true } }.to_json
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

  def test_a_changed_request_is_from_another_run
    dir = variant('a', rows: [[CASES.first, 0, 'ok', judged(1)]])
    manifest = JSON.parse(File.read(File.join(dir, 'run.json')))
    manifest['requests'][CASES.first] = 'changed'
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
      'quantities_in_steps' => { 'verdict' => 'na', 'cited' => 'nothing', 'reason' => 'r' }
    }
    File.write File.join(dir, 'judge', "#{CASES.first}_rep0.json"), { digest: S.digest(IDENTITY), prompt:, verdicts: }.to_json
    missing, checked, = S.citations(dir)
    assert_equal [1, 4], [missing, checked]
  end
end
