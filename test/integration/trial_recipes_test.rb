require 'test_helper'

class TrialRecipesTest < ActionDispatch::IntegrationTest
  test 'a trial is not on the public recipe page' do
    get public_recipe_path(recipes(:trial))
    assert_response :not_found

    get public_recipe_path(recipes(:one))
    assert_response :success
  end

  test 'a trial is not on the public cookbook page' do
    get public_cookbook_path(cookbooks(:one))

    assert_response :success
    assert_select '.index-row', text: /Pulled Pork/
    assert_select '.index-row', text: /Shakshuka/, count: 0
  end

  test 'the index lists trials under Trying, outside the total' do
    log_in users(:one)

    get root_path

    assert_select '#trying .index-row', text: /Shakshuka/
    assert_select '.index-section:not(#trying) .index-row', text: /Shakshuka/, count: 0
    assert_select '.index-total', text: '2'
  end

  test 'the index has no Trying block without trials' do
    recipes(:trial).update!(trial: false)
    log_in users(:one)

    get root_path

    assert_select '#trying', count: 0
  end

  test 'keep files the trial in a section of this cookbook' do
    log_in users(:one)

    patch keep_recipe_path(recipes(:trial)), params: { section_id: sections(:two).id }

    assert_redirected_to recipe_path(recipes(:trial))
    assert_equal sections(:two), recipes(:trial).reload.section
    assert_not recipes(:trial).trial?
  end

  test 'keep looks the section up in this cookbook' do
    log_in users(:one)

    patch keep_recipe_path(recipes(:trial)), params: { section_id: sections(:elsewhere).id }

    assert_response :not_found
    assert recipes(:trial).reload.trial?
  end

  test 'a trial page shows the keep panel, and its form has no section or parent' do
    log_in users(:one)

    get recipe_path(recipes(:trial))
    assert_select '.trial-panel a[href=?]', recipes(:trial).link, text: /example\.com/
    assert_select '.trial-panel select[name=section_id]'

    get edit_recipe_path(recipes(:trial))
    assert_select 'select[name=?]', 'recipe[section_id]', count: 0
    assert_select 'select[name=?]', 'recipe[parent_id]', count: 0
  end

  test 'a stale edit form leaves the section Keep set' do
    log_in users(:one)
    get edit_recipe_path(recipes(:trial))
    recipes(:trial).keep(sections(:two))

    patch recipe_path(recipes(:trial)), params: { recipe: { name: 'Shakshuka', link: recipes(:trial).link } }

    assert_redirected_to recipe_path(recipes(:trial))
    assert_equal sections(:two), recipes(:trial).reload.section
  end

  test 'a blank section from the form still means Uncategorized' do
    log_in users(:one)
    patch recipe_path(recipes(:one)), params: { recipe: { section_id: '', parent_id: '' } }
    assert_nil recipes(:one).reload.section
  end

  test 'a stale Keep does not refile a kept recipe' do
    log_in users(:one)
    recipes(:trial).keep(sections(:two))

    patch keep_recipe_path(recipes(:trial)), params: { section_id: sections(:one).id }

    assert_redirected_to recipe_path(recipes(:trial))
    assert_equal 'Already kept', flash[:notice]
    assert_equal sections(:two), recipes(:trial).reload.section
  end

  test 'discard deletes a trial' do
    log_in users(:one)
    delete discard_recipe_path(recipes(:trial))
    assert_redirected_to root_url
    assert_not Recipe.exists?(recipes(:trial).id)
  end

  test 'a stale Discard does not delete a kept recipe' do
    log_in users(:one)
    recipes(:trial).keep(sections(:two))
    recipes(:trial).cooks.create!(date: Time.zone.today)

    assert_no_difference -> { Recipe.count } => 0, -> { Cook.count } => 0 do
      delete discard_recipe_path(recipes(:trial))
    end
    assert_redirected_to recipe_path(recipes(:trial))
    assert_equal 'Already kept, so not discarded', flash[:notice]
  end

  test 'the trial panel discards through the trial-only action, and kept recipes still delete' do
    log_in users(:one)
    get recipe_path(recipes(:trial))
    assert_select '.trial-panel form[action=?]', discard_recipe_path(recipes(:trial))

    delete recipe_path(recipes(:two))
    assert_redirected_to root_url
    assert_not Recipe.exists?(recipes(:two).id)
  end

  test 'the jump sheet lists Trying when there are trials' do
    log_in users(:one)
    get root_path
    assert_select '.index-sheet a.index-sheet-link[href="#trying"]', text: /Trying/

    recipes(:trial).update!(trial: false)
    get root_path
    assert_select '.index-sheet a[href="#trying"]', count: 0
  end

  private

  def log_in(user)
    post authenticate_path, params: { email: user.email, password: 'password' }
  end
end
