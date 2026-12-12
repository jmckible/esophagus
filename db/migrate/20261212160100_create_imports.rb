class CreateImports < ActiveRecord::Migration[8.1]
  def change
    create_table :imports do |t|
      t.references :cookbook, null: false, foreign_key: true
      t.references :recipe, foreign_key: true, index: { unique: true }
      t.references :section, foreign_key: { on_delete: :nullify }
      t.string :url, null: false
      t.string :final_url
      t.string :source, null: false, default: 'fetch'
      t.text :body
      t.string :state, null: false, default: 'pending'
      t.integer :attempt, null: false, default: 0
      t.string :error
      t.json :adjustments, default: []
      t.json :source_ingredients, default: []
      t.string :model
      t.integer :input_tokens
      t.integer :output_tokens
      t.timestamps

      t.index [:cookbook_id, :url], unique: true
    end
  end
end
