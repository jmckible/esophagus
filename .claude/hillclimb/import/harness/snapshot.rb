# Snapshots, read-only, what Import::Format reads from the cookbook: the
# sections, the kept recipes' names and families, the three example recipes'
# rich text, and the owner's own rewrite of each case's recipe (the oracle).
# Run once; every eval run rebuilds a throwaway cookbook from the file.
#
#   bin/rails runner .claude/hillclimb/import/harness/snapshot.rb [cookbook_id]
require_relative 'cases'

out = File.expand_path('../_fixtures/cookbook.json', __dir__)
cookbook = Cookbook.find(ARGV.first || Cookbook.order(:id).first.id)

ActiveRecord::Base.while_preventing_writes do
  recipes  = cookbook.recipes.kept.order(:id)
  examples = ActionText::RichText.where(record_type: 'Recipe', record_id: Import::Format::EXAMPLES, name: 'instructions')
  owned    = cookbook.recipes.where(id: ImportEval::CASES.filter_map { it[:recipe_id] }).includes(:rich_text_instructions)

  snapshot = {
    taken_at:  Time.current.iso8601,
    database:  ActiveRecord::Base.connection_db_config.database,
    cookbook:  cookbook.slice(:id, :name, :param),
    sections:  cookbook.sections.order(:id).map { it.slice(:id, :name, :position) },
    recipes:   recipes.map { it.slice(:id, :name, :section_id, :parent_id) },
    examples:  examples.to_h { [it.record_id, it.body_before_type_cast] },
    owner:     owned.to_h { [it.id, { name: it.name, section_id: it.section_id, trial: it.trial, instructions: it.instructions&.body&.to_html.to_s }] }
  }

  FileUtils.mkdir_p File.dirname(out)
  File.write out, JSON.pretty_generate(snapshot)
  puts "#{out}: #{snapshot[:sections].size} sections, #{snapshot[:recipes].size} kept recipes, examples #{snapshot[:examples].keys.inspect}, #{snapshot[:owner].size} case recipes"
end
