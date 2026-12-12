# The run summary, over the planned case × rep grid in run.json: every cell
# is completed, recovered (completed after a failed attempt), failed (Format
# never answered; scored as a fail on every metric that applies to its case)
# or never started. Reps are averaged within a case, intervals come from
# resampling cases, and a comparison with another variant is made only when
# both were graded the same way over the same grid.
module ImportEval
  module Stats
    JUDGED    = %w[quantity_fidelity method_fidelity mise quantities_in_steps timing voice changes_reported].freeze
    METRICS   = %w[quantity_fidelity method_fidelity detection usable_import shape shape_raw chips section quantity_recall
                   mise quantities_in_steps timing voice changes_reported].freeze
    GRADING   = %w[grader judge harness].freeze
    MIN_PAIRS = 10
    RESAMPLES = 2_000

    module_function

    def read_jsonl(path) = File.exist?(path) ? File.readlines(path).map { JSON.parse(it) } : []

    def run_config(dir)
      path = File.join(dir, 'run.json')
      File.exist?(path) ? JSON.parse(File.read(path)) : {}
    end

    # { [case, rep] => the cell's last row }
    def latest_rows(dir)
      read_jsonl(File.join(dir, 'results.jsonl')).to_h { [[it['prompt_id'], it['rep']], it] }
    end

    # A cell Format never answered scores what a declined recipe scores: 0
    # on every metric its case has.
    def failed_row(id, rep, judged)
      kase  = ImportEval.find(id)
      lines = fixture_lines(id)
      grade = { 'detection' => 0 }
      if kase[:kind] != 'none'
        grade['usable_import'] = 0
        grade['section'] = 0 if kase[:section]
        grade['quantity_recall'] = 0 if lines.any? { Checks.slots(it).any? }
        JUDGED.each { grade[it] = 0 } if judged
      end
      { 'prompt_id' => id, 'rep' => rep, 'status' => 'failed', 'grade' => grade, 'meta' => {} }
    end

    def fixture_lines(id)
      path = File.expand_path("../_fixtures/pages/#{id}.json", __dir__)
      File.exist?(path) ? JSON.parse(File.read(path))['source_ingredients'] : []
    end

    # { grid:, rows: (scored), cells: { status => [[case, rep]] }, errors: }
    def cells(dir)
      config = run_config(dir)
      latest = latest_rows(dir)
      errors = read_jsonl(File.join(dir, 'errors.jsonl'))
      erred  = errors.group_by { [it['prompt_id'], it['rep']] }
      grid   = config['grid'].to_a.map { |id, rep| [id, rep] }
      grid   = latest.keys.sort if grid.empty?
      judged = !config.dig('identity', 'judge').nil?
      status = Hash.new { |h, k| h[k] = [] }
      rows = grid.filter_map do |cell|
        row = latest[cell]
        if row
          status[row['status'] == 'judge_failed' ? 'judge failed (programmatic scores kept)' : 'completed'] << cell
          status['recovered after a failed attempt'] << cell if erred[cell]&.any? { it['phase'] != 'judge' }
          row
        elsif erred[cell]
          status['failed (scored as a fail)'] << cell
          failed_row(*cell, judged)
        else
          status['never started'] << cell
          nil
        end
      end
      { config:, grid:, rows:, cells: status, errors: }
    end

    # { case => { metric => mean over that case's scored reps } }
    def case_means(rows)
      rows.group_by { it['prompt_id'] }.transform_values do |reps|
        METRICS.filter_map do |metric|
          values = reps.filter_map { it['grade'][metric] }
          [metric, values.sum.fdiv(values.size)] if values.any?
        end.to_h
      end
    end

    # [mean, low, high] of the per-case values, the interval from resampling cases.
    def interval(values, seed: 1)
      return [nil, nil, nil] if values.empty?
      mean = values.sum / values.size
      return [mean, nil, nil] if values.size == 1
      random = Random.new(seed)
      means = Array.new(RESAMPLES) { Array.new(values.size) { values[random.rand(values.size)] }.sum / values.size }.sort
      [mean, means[(RESAMPLES * 0.025).floor], means[(RESAMPLES * 0.975).ceil - 1]]
    end

    def pct(x) = x.nil? ? '-' : format('%.0f%%', x * 100)

    def num(x) = x.nil? ? '-' : format('%.3f', x)

    def quartiles(values)
      return '-' if values.empty?
      sorted = values.sort
      at = ->(q) { sorted[((sorted.size - 1) * q).round] }
      format('min %s / median %s / max %s', at.call(0).round(1), at.call(0.5).round(1), at.call(1).round(1))
    end

    def mean_of(values) = values.empty? ? nil : values.sum.fdiv(values.size)

    def metric_table(means, metrics = METRICS)
      out = ['| metric | mean | 95% CI (cases resampled) | cases |', '|---|---|---|---|']
      metrics.each do |metric|
        values = means.values.filter_map { it[metric] }
        mean, low, high = interval(values)
        out << "| #{metric} | #{num(mean)} | #{low ? "#{num(low)} to #{num(high)}" : '-'} | #{values.size} |"
      end
      out
    end

    # The share of scored cells where a metric doesn't apply or wasn't graded.
    def na_rates(rows)
      METRICS.to_h { |metric| [metric, rows.empty? ? nil : rows.count { it['grade'][metric].nil? }.fdiv(rows.size)] }
    end

    def variant_case?(id)
      kase = ImportEval.find(id)
      recipe = Cookbook.snapshot['recipes'].find { it['id'] == kase[:recipe_id] }
      kase[:section] && recipe && !recipe['parent_id'].nil?
    end

    def summarize(dir, label:, against: nil)
      data  = cells(dir)
      rows  = data[:rows]
      means = case_means(rows)
      kinds = CASES.to_h { [it[:id], it[:kind]] }
      ident = data[:config]['identity'] || {}
      out   = ["# #{label}", '']
      out << "#{means.size} cases, #{data[:grid].size} planned cells, #{rows.size} scored; models #{rows.filter_map { it['model'] }.uniq.join(', ')}; " \
             "input #{ident['input']}, effort #{ident['effort']}, backend #{ident['backend']}, judge #{ident['judge'] ? ident['judge_model'] : 'off'}"
      out << "Identity: grader #{ident['grader'].to_s[0, 12]}, judge #{ident['judge'].to_s[0, 12]}, harness #{ident['harness'].to_s[0, 12]}, " \
             "system #{ident['format_system'].to_s[0, 12]}, prompt #{ident['format_prompt'].to_s[0, 12]}, schema #{ident['format_schema'].to_s[0, 12]}"
      out << 'Cells:'
      ['completed', 'judge failed (programmatic scores kept)', 'recovered after a failed attempt', 'failed (scored as a fail)', 'never started'].each do |state|
        list = data[:cells][state]
        out << "- #{state}: #{list.size}#{" (#{list.map { |id, rep| "#{id} rep#{rep}" }.join(', ')})" if list.any? && state != 'completed'}"
      end
      attempted = data[:grid].size - data[:cells]['never started'].size
      answered  = rows.count { it['status'] != 'failed' }
      out << "Serving reliability: Format answered #{answered} of #{attempted} attempted cells (#{pct(attempted.zero? ? nil : answered.fdiv(attempted))}); " \
             "failed attempts in errors.jsonl: #{data[:errors].size}#{" (#{data[:errors].map { it['failure_class'] }.tally.map { |k, v| "#{k} #{v}" }.join(', ')})" if data[:errors].any?}"
      blocks = rows.select { it.dig('meta', 'block') }.map { it['prompt_id'] }.uniq
      recipe_ids = means.keys.reject { kinds[it] == 'none' }
      out << "Recipe block coverage: #{blocks.size}/#{means.size} cases (#{(blocks & recipe_ids).size}/#{recipe_ids.size} recipe cases)" \
             "#{"; the data input fell back to page text on #{rows.select { it.dig('meta', 'data_fallback') }.map { it['prompt_id'] }.uniq.size}" if ident['input'] == 'data'}"
      out << ''

      out.concat(metric_table(means))
      out << ''
      if blocks.any? && blocks.size < means.size
        out << "On the #{blocks.size} cases with a recipe block:"
        out.concat(metric_table(means.slice(*blocks)))
        out << ''
      end
      rates = na_rates(rows)
      out << "Not applicable or not graded, share of scored cells: #{METRICS.map { "#{it} #{pct(rates[it])}" }.join(', ')}"
      chip_counts = rows.filter_map { it['chip_count'] }
      out << "Chips per recipe: mean #{num(mean_of(chip_counts))} over #{chip_counts.size} recipes"
      out << ''

      recipe = means.select { |id, _| kinds[id] != 'none' }.filter_map { |_, m| m['detection'] }
      none   = means.select { |id, _| kinds[id] == 'none' }.filter_map { |_, m| m['detection'] }
      out << "Detection: recall #{pct(mean_of(recipe))} on #{recipe.size} recipe cases, specificity #{pct(mean_of(none))} on #{none.size} non-recipe cases."
      rows.select { kinds[it['prompt_id']] == 'none' }.sort_by { [it['prompt_id'], it['rep']] }.each do |row|
        outcome = if row['status'] == 'failed' then 'Format failed'
                  elsif row.dig('meta', 'recipe_found') then "returned a recipe (#{row.dig('meta', 'name')})"
                  else "declined: #{row.dig('meta', 'problem')}"
                  end
        out << "- #{row['prompt_id']} rep#{row['rep']}: #{outcome}"
      end
      rows.select { kinds[it['prompt_id']] != 'none' && it['status'] != 'failed' && !it.dig('meta', 'recipe_found') }
          .each { out << "- missed recipe: #{it['prompt_id']} rep#{it['rep']}: #{it.dig('meta', 'problem')}" }
      variants = means.keys.select { variant_case?(it) }
      if variants.any?
        own = means.slice(*variants).filter_map { |_, m| m['section'] }
        rest = means.except(*variants).filter_map { |_, m| m['section'] }
        out << "Section: #{num(mean_of(own))} on the #{own.size} cases whose base recipe stays in the cookbook (#{variants.join(', ')}), " \
               "#{num(mean_of(rest))} on the other #{rest.size}."
      end
      out << ''

      out << 'Fidelity failures, case by case:'
      failures = rows.flat_map do |row|
        %w[quantity_fidelity method_fidelity].filter_map do |item|
          "- #{row['prompt_id']} rep#{row['rep']} #{item}: #{row.dig('explanation', item) || 'Format failed'}" if row['grade'][item] == 0
        end
      end
      out.concat(failures.presence || ['- none'])
      out << ''

      out.concat(comparison(data, means, rates, against)) if against

      ok = rows.reject { it['status'] == 'failed' }
      fresh = ok.reject { it.dig('meta', 'cached_output') }
      out << 'Timing and tokens per call:'
      out << "- Format call wall-clock (s): #{quartiles(fresh.filter_map { it['latency_s'] })}#{" (#{ok.size - fresh.size} cached outputs left out)" if ok.size > fresh.size}"
      out << "- Format input tokens: #{quartiles(ok.filter_map { it['in_tokens'] })}; output tokens: #{quartiles(ok.filter_map { it['out_tokens'] })}"
      cache_read = ok.sum { it.dig('usage', 'cache_read_input_tokens').to_i }
      input_all  = ok.sum { it['in_tokens'].to_i }
      out << "- Format input read from cache: #{pct(input_all.zero? ? nil : cache_read.fdiv(input_all))}"
      judged = ok.select { it['judge_model'] }
      out << "- Judge call wall-clock (s): #{quartiles(judged.filter_map { it['judge_latency_s'] })}"
      out << "- Judge input tokens: #{quartiles(judged.map { it['judge_usage'].values_at('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens').sum })}; " \
             "output tokens: #{quartiles(judged.map { it.dig('judge_usage', 'output_tokens') })}"
      cost  = ok.filter_map { it.dig('meta', 'cli_cost_usd') }
      jcost = judged.filter_map { it.dig('meta', 'judge_cost_usd') }
      out << "- API-equivalent cost the CLI reports (the subscription is billed instead): Format $#{cost.sum.round(2)}, judge $#{jcost.sum.round(2)}" if cost.any? || jcost.any?

      text = out.join("\n")
      File.write(File.join(dir, 'summary.md'), "#{text}\n")
      text
    end

    # Paired per-case deltas, only between runs graded the same way over the
    # same grid; a noise claim needs MIN_PAIRS cases.
    def comparison(data, means, rates, against)
      out = ["Comparison with #{against[:label]}:"]
      return out + ['- none: that directory does not exist', ''] unless File.directory?(against[:dir])

      theirs = cells(against[:dir])
      mine_id, their_id = data[:config]['identity'] || {}, theirs[:config]['identity'] || {}
      differs = GRADING.reject { mine_id[it] == their_id[it] }
      return out + ["- refused: graded differently (#{differs.join(', ')} differ)", ''] if differs.any?
      if data[:grid].sort != theirs[:grid].sort
        only_mine  = (data[:grid] - theirs[:grid]).map(&:first).uniq
        only_their = (theirs[:grid] - data[:grid]).map(&:first).uniq
        return out + ["- refused: the grids differ (only here: #{only_mine.join(', ').presence || 'none'}; only there: #{only_their.join(', ').presence || 'none'})", '']
      end
      unstarted = data[:cells]['never started'] + theirs[:cells]['never started']
      return out + ["- refused: #{unstarted.size} cells never started (#{unstarted.map { |id, rep| "#{id} rep#{rep}" }.uniq.join(', ')})", ''] if unstarted.any?

      their_means = case_means(theirs[:rows])
      their_rates = na_rates(theirs[:rows])
      out << "| metric | delta (this - that) | 95% CI | pairs | clears noise | n/a here | n/a there |"
      out << '|---|---|---|---|---|---|---|'
      METRICS.each do |metric|
        ids = means.keys.select { means[it][metric] && their_means.dig(it, metric) }
        deltas = ids.map { means[it][metric] - their_means[it][metric] }
        mean, low, high = interval(deltas)
        claim = if deltas.size < MIN_PAIRS then "too few pairs (< #{MIN_PAIRS})"
                elsif low.nil? then 'no'
                else (low.positive? || high.negative?) ? 'yes' : 'no'
                end
        out << "| #{metric} | #{num(mean)} | #{low ? "#{num(low)} to #{num(high)}" : '-'} | #{deltas.size} | #{claim} | #{pct(rates[metric])} | #{pct(their_rates[metric])} |"
      end
      unmatched = (means.keys - their_means.keys) | (their_means.keys - means.keys)
      out << "Cases scored on one side only: #{unmatched.join(', ').presence || 'none'}"
      out + ['']
    end
  end
end
