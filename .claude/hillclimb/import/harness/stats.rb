require 'cgi'
require 'digest'

# The run summary, over the planned case × rep grid in a variant's manifest
# (run.json). Every output, row and error in the directory must carry the
# manifest's digest and its case's request hash, or nothing is summarised.
# A cell is completed, judging outstanding (its programmatic grades kept),
# Format failed (scored as a fail), a harness error (not scored) or never
# started. Reps are averaged within a case, intervals come from resampling
# cases, and a comparison with another variant pairs cells (case, rep)
# between runs graded the same way over the same grid.
module ImportEval
  module Stats
    JUDGED     = %w[quantity_fidelity method_fidelity mise quantities_in_steps timing voice changes_reported].freeze
    NA_ALLOWED = %w[mise quantities_in_steps timing].freeze
    METRICS    = %w[quantity_fidelity method_fidelity detection usable_import shape shape_raw chips section quantity_recall
                    mise quantities_in_steps timing voice changes_reported].freeze
    GRADING    = %w[grader judge harness].freeze
    MIN_PAIRS  = 10
    RESAMPLES  = 2_000
    STATES     = ['completed', 'judge outstanding', 'Format failed', 'harness error', 'never started'].freeze
    RECALL_NOTE = 'Quantity recall is a heuristic diagnostic: it flags candidate amount errors for a person to look at. It is not the fidelity ' \
                  'verdict (that is the judge\'s quantity_fidelity) and never on its own a reason to pick a winner. Known blind spots: amounts the source ' \
                  'gives only in its method, spelled-out counts ("two eggs"), and unit synonyms outside its alias table.'
    TRACES_NOTE = 'traces/ holds each cell\'s request and reply for reading. They are diagnostic only: nothing is scored from them, and they ' \
                  'aren\'t checked against the manifest.'
    FAILED_RULE = 'A cell whose Format call failed scores 0 on detection, and on a page with a recipe also on usable import, shape, raw shape, ' \
                  'section and quantity recall where the case has them, and on every judge item except mise, quantities in steps and timing, ' \
                  'which score 0 only when some judged cell of that case (in either arm, when comparing) found them applicable. ' \
                  'Chips are scored only when a recipe was returned.'.freeze

    module_function

    def digest(identity) = Digest::SHA256.hexdigest(JSON.generate(identity.to_h.sort.to_h))

    def requests_digest(requests) = Digest::SHA256.hexdigest(requests.to_h.sort.to_json)

    def read_jsonl(path) = File.exist?(path) ? File.readlines(path).reject(&:blank?).map { JSON.parse(it) } : []

    def run_config(dir)
      path = File.join(dir, 'run.json')
      File.exist?(path) ? JSON.parse(File.read(path)) : nil
    end

    # { [case, rep] => the cell's last row }
    def latest_rows(dir)
      read_jsonl(File.join(dir, 'results.jsonl')).to_h { [[it['prompt_id'], it['rep']], it] }
    end

    # Everything in the directory that wasn't made under its manifest: a
    # manifest whose digests don't match its own fields, a populated
    # directory without one, or any output, row, error or judge record with
    # another digest, request, case or rep, or outside the grid. Traces are
    # diagnostic only and aren't checked.
    def artifact_problems(dir, manifest = run_config(dir))
      rows    = read_jsonl(File.join(dir, 'results.jsonl'))
      errors  = read_jsonl(File.join(dir, 'errors.jsonl'))
      outputs = Dir[File.join(dir, 'outputs', '*.json')]
      judged  = Dir[File.join(dir, 'judge', '*.json')]
      unless manifest
        return [] if rows.empty? && errors.empty? && outputs.empty? && judged.empty?
        return ["#{File.basename(dir)} holds results but no run.json"]
      end

      problems = []
      problems << 'the manifest digest does not match its identity' unless digest(manifest['identity']) == manifest['digest']
      problems << 'the manifest requests digest does not match its requests' unless requests_digest(manifest['requests']) == manifest['requests_digest']
      grid = manifest['grid'].to_a.to_set
      problems += grid.map(&:first).uniq.reject { manifest['requests'].to_h.key?(it) }.map { "#{it} is in the grid with no request" }
      check = lambda do |label, record|
        cell = [record['prompt_id'], record['rep']]
        next "#{label} is from another run" unless record['digest'] == manifest['digest'] && record['request_sha'] == manifest.dig('requests', record['prompt_id'])
        "#{label} is outside the grid" unless grid.include?(cell)
      end
      problems += rows.filter_map { check.("row #{it['prompt_id']} rep#{it['rep']}", it) }
      problems += errors.filter_map { check.("error #{it['prompt_id']} rep#{it['rep']}", it) }
      (outputs + judged).each do |path|
        record = JSON.parse(File.read(path))
        label  = "#{File.basename(File.dirname(path)) == 'judge' ? 'judge record' : 'output'} #{File.basename(path)}"
        named  = File.basename(path, '.json')
        next problems << "#{label} names #{record['prompt_id']} rep#{record['rep']}" unless named == "#{record['prompt_id']}_rep#{record['rep']}"
        problems << check.(label, record)
      end
      problems.compact.uniq
    end

    # { case => mise/quantities_in_steps/timing items some judged cell of it
    # found applicable }, from the judge's own verdicts only.
    def applicable_items(*row_sets)
      row_sets.flatten.select { it['status'] == 'ok' && it['judged'] == true }.group_by { it['prompt_id'] }.transform_values do |rows|
        NA_ALLOWED.select { |item| rows.any? { !it['grade'][item].nil? } }.to_set
      end
    end

    def fixture_lines(id)
      path = File.expand_path("../_fixtures/pages/#{id}.json", __dir__)
      File.exist?(path) ? JSON.parse(File.read(path))['source_ingredients'] : []
    end

    def failed_row(id, rep, judged, applicable)
      kase  = ImportEval.find(id)
      grade = { 'detection' => 0 }
      if kase[:kind] != 'none'
        grade.merge!('usable_import' => 0, 'shape' => 0, 'shape_raw' => 0)
        grade['section'] = 0 if kase[:section]
        grade['quantity_recall'] = 0 if fixture_lines(id).any? { Checks.slots(it).any? }
        (JUDGED - NA_ALLOWED).each { grade[it] = 0 } if judged
        NA_ALLOWED.each { grade[it] = 0 if judged && applicable[id]&.include?(it) }
      end
      { 'prompt_id' => id, 'rep' => rep, 'status' => 'failed', 'grade' => grade, 'meta' => {} }
    end

    # { config:, grid:, rows: (scored), raw: (latest rows), cells: { state => [[case, rep]] }, recovered:, errors: }
    def cells(dir, applicable: nil)
      config = run_config(dir) || {}
      latest = latest_rows(dir)
      errors = read_jsonl(File.join(dir, 'errors.jsonl'))
      erred  = errors.group_by { [it['prompt_id'], it['rep']] }
      grid   = config['grid'].to_a.map { |id, rep| [id, rep] }
      judged = !config.dig('identity', 'judge').nil?
      applicable ||= applicable_items(latest.values)
      status = STATES.to_h { [it, []] }
      recovered = []
      rows = grid.filter_map do |cell|
        row  = latest[cell]
        errs = erred[cell].to_a
        if row
          status[row['status'] == 'ok' ? 'completed' : 'judge outstanding'] << cell
          recovered << cell if errs.any? { it['phase'] == 'format' }
          unjudged = judged && row['status'] == 'ok' && row['judged'] == false && row['meta']&.dig('recipe_found') == false && ImportEval.find(row['prompt_id'])[:kind] != 'none'
          next row unless unjudged
          row.merge('grade' => row['grade'].merge(NA_ALLOWED.to_h { [it, (0 if applicable[row['prompt_id']]&.include?(it))] }))
        elsif errs.empty?
          status['never started'] << cell
          nil
        elsif errs.last['phase'] == 'format'
          status['Format failed'] << cell
          failed_row(*cell, judged, applicable)
        else
          status['harness error'] << cell
          nil
        end
      end
      { config:, grid:, rows:, raw: latest.values, cells: status, recovered:, errors: }
    end

    # Exit status and a line for the end of a run: 0 complete, 3 finished
    # with Format failures, 4 not finished.
    def completeness(dir)
      data  = cells(dir)
      c     = data[:cells]
      open  = c['harness error'].size + c['judge outstanding'].size + c['never started'].size
      code  = if open.positive? then 4
              elsif c['Format failed'].any? then 3
              else 0
              end
      line = "#{c['completed'].size} of #{data[:grid].size} cells completed; Format failed #{c['Format failed'].size}, harness errors #{c['harness error'].size}, " \
             "judging outstanding #{c['judge outstanding'].size}, never started #{c['never started'].size} (exit #{code})"
      { status: code, line: }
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

    def normalise(text) = CGI.unescapeHTML(text.to_s).gsub(/[[:space:]]+/, ' ').strip

    # [not found, checked, examples]: pass/fail citations with a fragment
    # (split at ellipses) that is in neither the page nor the candidate.
    def citations(dir)
      missing = []
      checked = 0
      Dir[File.join(dir, 'judge', '*.json')].sort.each do |path|
        record  = JSON.parse(File.read(path))
        payload = JSON.parse(record['prompt'])
        html    = payload.dig('candidate', 'instructions').to_s
        haystack = [payload['page_text'], payload['recipe_block'].to_json, payload.dig('candidate', 'name'), html,
                    Nokogiri::HTML5.fragment(html).text, Array(payload.dig('candidate', 'changes')).join("\n")].map { normalise(it) }.join("\n")
        record['verdicts'].each do |item, verdict|
          next if verdict['verdict'] == 'na'
          checked += 1
          fragments = normalise(verdict['cited']).split(/…|\.\.\./).map { it.strip.delete_prefix('"').delete_suffix('"').strip }.reject(&:empty?)
          next if fragments.any? { it.match?(/[[:alnum:]]/) } && fragments.all? { haystack.include?(it) }
          missing << "#{File.basename(path, '.json')} #{item}: #{verdict['cited'].to_s.truncate(90)}"
        end
      end
      [missing.size, checked, missing]
    end

    def summarize(dir, label:, against: nil, cross_backend: false)
      problems = artifact_problems(dir)
      text = if run_config(dir).nil? && problems.empty?
               "# #{label}\n\nNothing has run here."
             elsif problems.any?
               "# #{label}\n\nRefused: #{problems.size} artifacts don't match the manifest (#{problems.first(5).join('; ')})."
             else
               summary(dir, label, against, cross_backend)
             end
      File.write(File.join(dir, 'summary.md'), "#{text}\n") if File.directory?(dir)
      text
    end

    def summary(dir, label, against, cross_backend)
      data  = cells(dir)
      rows  = data[:rows]
      means = case_means(rows)
      kinds = CASES.to_h { [it[:id], it[:kind]] }
      ident = data[:config]['identity'] || {}
      out   = ["# #{label}", '']
      out << "#{means.size} cases, #{data[:grid].size} planned cells, #{rows.size} scored; models #{rows.filter_map { it['model'] }.uniq.join(', ')}; " \
             "input #{ident['input']}, effort #{ident['effort']}, backend #{ident['backend']} (fallbacks #{ident['fallbacks']}), judge #{ident['judge'] ? ident['judge_model'] : 'off'}"
      out << "Run #{data[:config]['digest'].to_s[0, 12]}: grader #{ident['grader'].to_s[0, 12]}, judge #{ident['judge'].to_s[0, 12]}, harness #{ident['harness'].to_s[0, 12]}, " \
             "requests #{data[:config]['requests_digest'].to_s[0, 12]} over #{data[:config]['requests'].to_h.size} cases"
      out << RECALL_NOTE << TRACES_NOTE
      out << 'Cells:'
      STATES.each do |state|
        list = data[:cells][state]
        out << "- #{state}: #{list.size}#{" (#{list.map { |id, rep| "#{id} rep#{rep}" }.join(', ')})" if list.any? && state != 'completed'}"
      end
      out << "- recovered after a failed Format attempt: #{data[:recovered].size}#{" (#{data[:recovered].map { |id, rep| "#{id} rep#{rep}" }.join(', ')})" if data[:recovered].any?}"
      attempted = data[:grid].size - data[:cells]['never started'].size
      answered  = data[:cells]['completed'].size + data[:cells]['judge outstanding'].size
      out << "Serving reliability: Format answered #{answered} of #{attempted} attempted cells (#{pct(attempted.zero? ? nil : answered.fdiv(attempted))}); " \
             "failed attempts in errors.jsonl: #{data[:errors].size}#{" (#{data[:errors].map { "#{it['phase']} #{it['failure_class']}" }.tally.map { |k, v| "#{k} #{v}" }.join(', ')})" if data[:errors].any?}"
      out << FAILED_RULE if data[:cells]['Format failed'].any?
      if data[:cells]['judge outstanding'].any?
        out << "Judge metrics cover only the #{data[:cells]['completed'].size + data[:cells]['Format failed'].size} cells judged or failed; " \
               "#{data[:cells]['judge outstanding'].size} await the judge."
      end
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
      out << "Chips per recipe returned: mean #{num(mean_of(chip_counts))} over #{chip_counts.size} recipes (chips is scored only when a recipe has any)"
      unmatched = rows.filter_map { it['unmatched_amount_lines'] }
      out << "Output ingredient lines with an amount for no source amount (beside quantity recall, not in it): #{unmatched.sum} over #{unmatched.size} recipes"
      missing, checked, examples = citations(dir)
      out << "Judge citations not found in the page or the candidate (whitespace and ellipses normalised): #{missing} of #{checked}"
      examples.first(5).each { out << "- #{it}" }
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

      out.concat(comparison(dir, data, against, cross_backend)) if against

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
      out.join("\n")
    end

    # Per-case deltas from paired cells: for each case, the mean difference
    # over the reps both arms scored, so neither arm is averaged over reps the
    # other lacks. Judge metrics are refused while either arm has judging
    # outstanding; under MIN_PAIRS cases no delta or interval is shown.
    def comparison(dir, data, against, cross_backend)
      out = ["Comparison with #{against[:label]}:"]
      return out + ['- none: that directory does not exist', ''] unless File.directory?(against[:dir])
      return out + ["- refused: #{against[:label]}'s artifacts don't match its manifest", ''] if artifact_problems(against[:dir]).any? || run_config(against[:dir]).nil?

      mine_raw   = cells(dir)
      theirs_raw = cells(against[:dir])
      mine_id, their_id = data[:config]['identity'] || {}, theirs_raw[:config]['identity'] || {}
      differs = GRADING.reject { mine_id[it] == their_id[it] }
      differs << 'backend' if mine_id['backend'] != their_id['backend'] && !cross_backend
      return out + ["- refused: graded or served differently (#{differs.join(', ')} differ#{'; --cross-backend allows a backend difference' if differs.include?('backend')})", ''] if differs.any?
      if mine_raw[:grid].sort != theirs_raw[:grid].sort
        only_mine  = (mine_raw[:grid] - theirs_raw[:grid]).map(&:first).uniq
        only_their = (theirs_raw[:grid] - mine_raw[:grid]).map(&:first).uniq
        return out + ["- refused: the grids differ (only here: #{only_mine.join(', ').presence || 'none'}; only there: #{only_their.join(', ').presence || 'none'})", '']
      end
      blocked = %w[harness\ error never\ started].flat_map { mine_raw[:cells][it] + theirs_raw[:cells][it] }.uniq
      return out + ["- refused: #{blocked.size} cells have no result (#{blocked.map { |id, rep| "#{id} rep#{rep}" }.join(', ')})", ''] if blocked.any?

      applicable = applicable_items(mine_raw[:raw], theirs_raw[:raw])
      mine   = cells(dir, applicable:)
      theirs = cells(against[:dir], applicable:)
      pending = mine[:cells]['judge outstanding'].size + theirs[:cells]['judge outstanding'].size
      by_cell = ->(rows) { rows.to_h { [[it['prompt_id'], it['rep']], it['grade']] } }
      a = by_cell.(mine[:rows])
      b = by_cell.(theirs[:rows])
      rates_a = na_rates(mine[:rows])
      rates_b = na_rates(theirs[:rows])
      out << "| metric | delta (this - that) | 95% CI | case pairs | paired cells | clears noise | n/a here | n/a there |"
      out << '|---|---|---|---|---|---|---|---|'
      METRICS.each do |metric|
        if JUDGED.include?(metric) && pending.positive?
          out << "| #{metric} | - | - | - | - | refused: #{pending} cells await the judge | #{pct(rates_a[metric])} | #{pct(rates_b[metric])} |"
          next
        end
        paired = a.keys.select { a[it][metric] && b[it]&.dig(metric) }
        deltas = paired.group_by(&:first).values.map { |reps| reps.sum { a[it][metric] - b[it][metric] }.fdiv(reps.size) }
        if deltas.size < MIN_PAIRS
          out << "| #{metric} | - | - | #{deltas.size} | #{paired.size} | too few pairs (< #{MIN_PAIRS}) | #{pct(rates_a[metric])} | #{pct(rates_b[metric])} |"
          next
        end
        mean, low, high = interval(deltas)
        claim = low.nil? ? 'no' : ((low.positive? || high.negative?) ? 'yes' : 'no')
        out << "| #{metric} | #{num(mean)} | #{low ? "#{num(low)} to #{num(high)}" : '-'} | #{deltas.size} | #{paired.size} | #{claim} | #{pct(rates_a[metric])} | #{pct(rates_b[metric])} |"
      end
      here, there = a.keys.map(&:first).uniq, b.keys.map(&:first).uniq
      unmatched = (here - there) | (there - here)
      out << "Cases scored on one side only: #{unmatched.join(', ').presence || 'none'}"
      out << FAILED_RULE if (mine[:cells]['Format failed'] + theirs[:cells]['Format failed']).any?
      out + ['']
    end
  end
end
