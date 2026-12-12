class AddTrialCheckToRecipes < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :recipes, 'NOT trial OR (section_id IS NULL AND parent_id IS NULL)', name: 'recipes_trial_stands_alone'
  end
end
