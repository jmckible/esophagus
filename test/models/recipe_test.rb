require 'test_helper'

class RecipeTest < ActiveSupport::TestCase
  # Builds an unsaved favorite with a 40-day expected interval:
  # lifetime = 480 days over 13 cooks -> 480 / 12 = 40.
  def favorite_last_cooked(days_ago:, interval: 40, cooks: 13)
    lifetime = interval * (cooks - 1)
    Recipe.new(
      name: 'Test',
      cooks_count: cooks,
      last_cooked_on: Time.zone.today - days_ago,
      created_at: (Time.zone.today - days_ago - lifetime).to_time
    )
  end

  test 'forgotten when overdue within the window' do
    assert favorite_last_cooked(days_ago: 130).forgotten? # 3.25x interval
  end

  test 'not forgotten before 2.5x expected interval' do
    assert_not favorite_last_cooked(days_ago: 90).forgotten? # 2.25x interval
  end

  test 'ages out past 6x expected interval' do
    assert_not favorite_last_cooked(days_ago: 250).forgotten? # 6.25x interval
  end

  test 'not forgotten under the 45 day floor' do
    assert_not favorite_last_cooked(days_ago: 44, interval: 10).forgotten? # 4.4x interval
  end

  test 'not forgotten unless favorite' do
    assert_not favorite_last_cooked(days_ago: 130, cooks: 5).forgotten?
  end

  test 'not forgotten when not kid friendly' do
    recipe = favorite_last_cooked(days_ago: 130)
    recipe.kid_status = :not_kid_friendly
    assert_not recipe.forgotten?
  end

  test 'not forgotten when never cooked' do
    assert_not Recipe.new(name: 'Test', cooks_count: 13).forgotten?
  end

  test 'book name finds or creates the book in its cookbook' do
    cookbook = cookbooks(:one)
    first = cookbook.recipes.create!(name: 'A', book_name: ' Dinner ', book_page: 77)
    second = cookbook.recipes.create!(name: 'B', book_name: 'Dinner')

    assert_equal first.book, second.book
    assert_equal 'Dinner, p. 77', first.book_source
    assert_equal 'Dinner', second.book_source
  end

  test 'blank book name clears the book' do
    recipe = cookbooks(:one).recipes.create!(name: 'A', book_name: 'Dinner')
    recipe.update!(book_name: '')

    assert_nil recipe.book
  end

  test 'kept and trial split the recipes' do
    assert_includes Recipe.kept, recipes(:one)
    assert_not_includes Recipe.kept, recipes(:trial)
    assert_equal [recipes(:trial)], Recipe.trial.to_a
  end

  test 'keep files a trial in a section' do
    trial = recipes(:trial)

    assert trial.keep(sections(:two))
    assert_not trial.reload.trial?
    assert_equal sections(:two), trial.section
  end

  test 'keep without a section leaves it uncategorized' do
    trial = recipes(:trial)

    assert trial.keep(nil)
    assert_not trial.reload.trial?
    assert_nil trial.section
  end

  test 'keep refuses a section from another cookbook' do
    trial = recipes(:trial)

    assert_not trial.keep(sections(:elsewhere))
    assert trial.reload.trial?
  end

  test 'a trial has no section' do
    trial = recipes(:trial)
    trial.section = sections(:one)

    assert_not trial.valid?
    assert trial.errors.of_kind?(:section, 'must be empty while on trial')
  end

  test 'a trial has no parent' do
    trial = recipes(:trial)
    trial.parent = recipes(:one)

    assert_not trial.valid?
    assert trial.errors.of_kind?(:parent_id, 'must be empty while on trial')
  end

  test 'a recipe with variants cannot be on trial' do
    base = recipes(:one)
    base.section = nil
    base.trial = true

    assert_not base.valid?
    assert base.errors.of_kind?(:base, "A recipe with variants can't be on trial")
  end

  test 'a kept recipe cannot be a variant of a trial' do
    recipe = recipes(:one).cookbook.recipes.build(name: 'Green Shakshuka', parent: recipes(:trial))

    assert_not recipe.valid?
    assert recipe.errors.of_kind?(:parent_id, "can't be a recipe on trial")
  end

  test 'section must be in the same cookbook' do
    recipe = recipes(:one)
    recipe.section = sections(:elsewhere)

    assert_not recipe.valid?
    assert recipe.errors.of_kind?(:section, 'must be in this cookbook')
  end

  test 'discarding a trial takes its cooks and import with it' do
    trial = recipes(:trial)
    trial.cooks.create!(date: Time.zone.today)
    Import.create!(cookbook: trial.cookbook, recipe: trial, url: trial.link, state: :done)

    assert_difference -> { Cook.count } => -1, -> { Import.count } => -1 do
      trial.destroy!
    end
  end
end
