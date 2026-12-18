# Writes cases.md, the committed description of the cases, from cases.rb and
# the stored fixtures' metadata. Run after fixtures.rb:
#   bin/rails runner .claude/hillclimb/import/harness/cases_md.rb
require_relative 'cases'
require_relative 'judge'
require_relative 'stats'

dir   = File.expand_path('..', __dir__)
metas = ImportEval::CASES.to_h { [it[:id], JSON.parse(File.read("#{dir}/_fixtures/pages/#{it[:id]}.json"))] }
kinds = ImportEval::CASES.map { it[:kind] }.tally
size  = ->(n) { n.to_s.reverse.scan(/\d{1,3}/).join(',').reverse }
constructed = ImportEval::CASES.count { metas[it[:id]]['constructed'] }

out = ['# Recipe import eval: cases', '']
out << "#{ImportEval::CASES.size} cases: #{kinds['recipe']} recipes the owner has formatted, #{kinds['hard']} hard pages, #{kinds['none']} pages with no usable recipe, " \
       "and #{kinds['unformatted']} recipes the owner hasn't formatted. #{metas.values.count { it['block'] }} hold a schema.org recipe block. " \
       "Recipes #{Import::Format::EXAMPLES.sort.join(', ')} are left out: the prompt shows them as finished examples, and the runner refuses a case that is one of them."
out << ''
out << 'The bodies are third-party pages and stay out of the repo. `harness/fixtures.rb` cleans each stored fetch with `Import::Page` as production would and ' \
       "stores it under `_fixtures/pages/`, which is git-ignored. #{constructed} bodies are constructions, marked below. URLs here carry no query string; " \
       'any parameter a fetch needed is kept with the git-ignored raw fetch. Body size is the cleaned HTML in bytes, then the page text in characters.'
out << ''
out << 'Kinds: **recipe** is graded on every check and every judge item; **hard** is graded the same way against the case notes; **none** should come back as no recipe ' \
       'and is graded on detection only (a recipe returned anyway is judged, and fails fidelity); **unformatted** is judged, with shape, chips, section and quantity recall, ' \
       'but has no owner rewrite to compare against, so `--oracle` skips it.'
out << ''
out << '## Grading'
out << ''
out << "- The judge (#{ImportEval::Judge::MODEL}, #{ImportEval::Judge::EFFORT} effort) grades the candidate against the source page: the case notes, the page text, " \
       "the page's recipe block if it has one, and the candidate's name, instructions and changes, sent as one JSON document. It is not told the configuration: " \
       'not the model, effort, input arm or variant that produced the candidate. Fidelity is graded against the page, not the owner\'s copy; the owner\'s rewrites supply section labels only.'
out << "- #{ImportEval::Stats::RECALL_NOTE}"
out << '- How quantity recall reads: each source ingredient line is matched to output lines for the same ingredient, by an assignment that satisfies the most ' \
       'source amounts and doesn\'t depend on the output\'s order. It needs a compatible unit (count units such as cloves and heads stay distinct, with a small ' \
       'alias table: stalk, stick and rib; sprig and stem; can and tin) and lets each output amount count once. A parenthetical is another form of the line\'s ' \
       'amount only when it is nothing but an amount ("(about 2 cups)", "(120 g, divided)"); one carrying an amount and anything else ("2 T to coat the pan") ' \
       'is an amount of its own. A count restated after the line\'s first comma ("…, about 4 pounds", "…, or 2 heads") must agree with the source on both ' \
       'sides; a preparation count ("cut into 8 wedges") is not an amount. An output line with an amount for no source amount is reported beside the score, ' \
       'not in it, since the source may give that amount in its method. A source line marked below as not an ingredient (equipment) is left out.'
out << '- A Format call that never answers is scored as a fail on the metrics its case has (mise, quantities in steps and timing only where a judged cell of ' \
       'the case found them applicable), with serving reliability reported beside it. A harness error or judging still outstanding is reported, never scored.'
out << ''
out << "Five rulings on how docs/recipe-format.md reads, made by the eval's lead and accepted by Jordan, or by Jordan:"
out << ''
out << '1. Mise groups are named for the vessel (Pot, Pan, Bowl) or, for a group of one ingredient, for that ingredient.'
out << "2. quantities_in_steps is n/a only when the recipe measures nothing at all."
out << '3. Prep that fits inside a timed wait (slicing while dough rests) gets no chip of its own; prep that takes its own time outside a wait does (decided 2026-12-12).'
out << '4. A metric amount dropped because it duplicated a US amount needn\'t be reported in the changes.'
out << '5. Mise groups run in prep order, as American Chop Suey does: the order of the prep steps that measure them, with a group no prep step measures ' \
       'where the steps add it. A garnish chopped at the start stays where it is prepped (Jordan, 2026-12-17; the judge had been failing that as out of the order of use).'
out << ''
out << '| id | kind | host | tags | block | expected section | body size |'
out << '|---|---|---|---|---|---|---|'
ImportEval::CASES.each do |c|
  m = metas[c[:id]]
  out << "| [#{c[:id]}](##{c[:id]}) | #{c[:kind]} | #{URI(c[:url]).host.delete_prefix('www.')} | #{c[:tags].drop(1).join(', ')} | #{m['block'] ? 'yes' : 'no'} | " \
         "#{c[:section] || '-'} | #{size.call(m['html_bytes'])} B / #{size.call(m['text_chars']['page'])} ch |"
end
out << ''
{ 'recipe' => 'Recipes the owner has formatted', 'hard' => 'Hard pages', 'none' => 'Pages with no usable recipe', 'unformatted' => "Recipes the owner hasn't formatted" }.each do |kind, title|
  out << "## #{title}"
  out << ''
  ImportEval::CASES.select { it[:kind] == kind }.each do |c|
    m = metas[c[:id]]
    out << "### #{c[:id]}"
    out << ''
    out << "- URL: #{c[:url]}"
    out << "- Cookbook link: #{c[:link]}" if c[:link]
    out << "- Recipe: /r/#{c[:recipe_id]}" if c[:recipe_id]
    out << "- Body: #{m['via']}#{"; constructed: #{m['constructed']}" if m['constructed']}"
    out << "- Why: #{c[:why]}"
    out << "- Target: #{c[:target]}" if c[:target]
    out << "- Source to follow: #{c[:wins]}" if c[:wins]
    out << "- Expected section: #{c[:section]}" if c[:section]
    out << "- Notes for the judge: #{c[:notes]}" if c[:notes]
    if m['source_ingredients'].any?
      out << "- Quantity recall reads #{m['source_ingredients'].size} ingredient lines from the #{m['ingredients_from']}" \
             "#{"; left out as equipment: #{m['not_ingredients'].join(', ')}" if m['not_ingredients'].present?}"
    end
    out << ''
  end
end
File.write("#{dir}/cases.md", out.join("\n"))
puts "cases.md: #{ImportEval::CASES.size} cases"
