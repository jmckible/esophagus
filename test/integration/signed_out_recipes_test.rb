require 'test_helper'

class SignedOutRecipesTest < ActionDispatch::IntegrationTest
  test 'a kept recipe redirects to its public page' do
    get recipe_path(recipes(:one))
    assert_redirected_to public_recipe_url(recipes(:one))

    follow_redirect!
    assert_response :success
  end

  test 'a trial and a missing recipe both redirect to login' do
    get recipe_path(recipes(:trial))
    assert_redirected_to login_url

    get recipe_path(id: 0)
    assert_redirected_to login_url
  end

  test 'every other recipe action still redirects to login' do
    get edit_recipe_path(recipes(:one))
    assert_redirected_to login_url

    assert_no_difference -> { Recipe.count } do
      delete recipe_path(recipes(:one))
    end
    assert_redirected_to login_url
  end

  test 'a signed-in user stays on the private page' do
    post authenticate_path, params: { email: users(:one).email, password: 'password' }
    get recipe_path(recipes(:one))
    assert_response :success
  end
end
