class AddTrialToRecipes < ActiveRecord::Migration[8.1]
  def change
    add_column :recipes, :trial, :boolean, null: false, default: false
  end
end
