# What a run will cost before it starts, in the API-equivalent dollars the
# CLI reports, from what the same calls cost in runs already on disk.
require 'json'

module ImportEval
  module Budget
    # Per cell, when no run on disk has costs to go by: v9's means (2026-12-17).
    FALLBACK = { format: 0.15, judge: 0.45 }.freeze

    Estimate = Data.define(:format_calls, :format_usd, :judge_calls, :judge_usd) do
      def total = format_usd + judge_usd

      def to_s
        parts = ["Format $#{format_usd.round(2)} over #{format_calls} calls"]
        parts << "judge $#{judge_usd.round(2)} over #{judge_calls} calls" if judge_calls.positive?
        "#{parts.join(', ')}: $#{total.round(2)} in all"
      end
    end

    module_function

    # cells: [case id, rep] pairs the run will make. A cell whose output or
    # verdict is already stored under out_dir costs nothing for that call.
    def estimate(flow_dir, out_dir, cells, model:, effort:, judge:)
      history = costs(flow_dir, model:, effort:)
      format  = cells.reject { File.exist?(File.join(out_dir, 'outputs', "#{it[0]}_rep#{it[1]}.json")) }
      judged  = judge ? cells.reject { File.exist?(File.join(out_dir, 'judge', "#{it[0]}_rep#{it[1]}.json")) } : []
      Estimate.new(format_calls: format.size, format_usd: format.sum { per_cell(history[:format], it[0], FALLBACK[:format]) },
                   judge_calls: judged.size, judge_usd: judged.sum { per_cell(history[:judge], it[0], FALLBACK[:judge]) })
    end

    # { format: { case id => [usd] }, judge: { case id => [usd] } } from the
    # last row of every cell in every variant directory. Format costs count
    # only from runs of the same model and effort; the judge is always the same.
    def costs(flow_dir, model:, effort:)
      last = {}
      Dir[File.join(flow_dir, '{baseline,v*}', 'results.jsonl')].each do |path|
        File.foreach(path) do |line|
          row = JSON.parse(line) rescue next
          last[[path, row['prompt_id'], row['rep']]] = row
        end
      end
      out = { format: Hash.new { |h, k| h[k] = [] }, judge: Hash.new { |h, k| h[k] = [] } }
      last.each_value do |row|
        meta = row['meta'] || {}
        out[:format][row['prompt_id']] << meta['cli_cost_usd'] if meta['cli_cost_usd'] && row['model'] == model && meta['effort'] == effort
        out[:judge][row['prompt_id']] << meta['judge_cost_usd'] if meta['judge_cost_usd']
      end
      out
    end

    # The case's own mean, else the mean over every case, else the fallback.
    def per_cell(by_case, id, fallback)
      seen = by_case[id]
      return seen.sum / seen.size if seen.any?
      all = by_case.values.flatten
      all.any? ? all.sum / all.size : fallback
    end
  end
end
