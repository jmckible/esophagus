# The cookbook each case is formatted against, rebuilt from the snapshot in a
# throwaway SQLite database that replaces the app's connection for the whole
# process. Import::Format reads it through the real models, and nothing the
# eval does can reach the development database.
module ImportEval
  module Cookbook
    SNAPSHOT = File.expand_path('../_fixtures/cookbook.json', __dir__)

    module_function

    def snapshot
      @snapshot ||= JSON.parse(File.read(SNAPSHOT))
    end

    # Points every model at a new database file and loads the schema into it.
    def connect!
      dir  = Dir.mktmpdir('import-eval-')
      path = File.join(dir, 'cookbook.sqlite3')
      at_exit { FileUtils.rm_rf(dir) }
      ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: path, pool: 5, timeout: 5000)
      ActiveRecord::Schema.verbose = false
      load Rails.root.join('db/schema.rb').to_s
      [::Recipe, ::Section, ::Cookbook, ActionText::RichText].each do |model|
        actual = model.connection_db_config.database
        raise "#{model} is connected to #{actual}, not the throwaway database" unless actual == path
      end
      @path = path
    end

    # The snapshot's cookbook without the case's own recipe, or its variants
    # when it has any, whose names carry it.
    def build_for(kase)
      raise 'ImportEval::Cookbook.connect! first' unless @path
      data    = snapshot
      own     = kase[:recipe_id]
      recipes = data['recipes'].reject { own && (it['id'] == own || it['parent_id'] == own) }
      now     = Time.current
      stamp   = { created_at: now, updated_at: now }

      ActiveRecord::Base.transaction do
        [ActionText::RichText, ::Recipe, ::Section, ::Cookbook].each(&:delete_all)
        ::Cookbook.insert_all!([data['cookbook'].symbolize_keys.merge(stamp)])
        ::Section.insert_all!(data['sections'].map { it.symbolize_keys.merge(cookbook_id: data['cookbook']['id'], **stamp) })
        bases, variants = recipes.map { it.symbolize_keys.merge(cookbook_id: data['cookbook']['id'], trial: false, **stamp) }.partition { it[:parent_id].nil? }
        ::Recipe.insert_all!(bases) if bases.any?
        ::Recipe.insert_all!(variants) if variants.any?
        examples = data['examples'].filter_map do |id, body|
          { record_type: 'Recipe', record_id: id.to_i, name: 'instructions', body:, **stamp } if recipes.any? { it['id'] == id.to_i }
        end
        ActionText::RichText.insert_all!(examples) if examples.any?
      end
      ::Cookbook.find(data['cookbook']['id'])
    end

    def section_name(id)
      snapshot['sections'].find { it['id'].to_s == id.to_s }&.dig('name')
    end
  end
end
