require 'test_helper'

class ImportTokenTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  PAGE = '<html><body><form><input name="email" value="me@example.com"></form><script>track()</script><article><h1>Soup</h1><p>Simmer 1 cup lentils 20 minutes.</p></article></body></html>'.freeze

  def bearer(token = users(:one).import_token) = { 'Authorization' => "Bearer #{token}" }

  def shortcut(params, headers: bearer)
    post imports_path, params: params.to_json, headers: headers.merge('Content-Type' => 'application/json', 'Accept' => 'application/json')
  end

  def log_in
    post authenticate_path, params: { email: users(:one).email, password: 'password' }
  end

  test 'every user has a token, and a new one gets one' do
    assert_equal 24, users(:one).import_token.length
    user = cookbooks(:one).users.create!(email: 'new@example.com', password: 'password')
    assert_equal 24, user.import_token.length
  end

  test 'a valid token creates an import from the supplied page, with no cookie' do
    assert_enqueued_jobs 1, only: ImportJob do
      shortcut({ url: 'https://example.com/soup', body: PAGE })
    end

    assert_response :created
    import = cookbooks(:one).imports.find_by!(url: 'https://example.com/soup')
    assert_equal({ 'state' => 'pending', 'existing' => false, 'url' => import_url(import), 'message' => 'Importing example.com' }, response.parsed_body)
    assert import.source_html?
    assert_includes import.body, 'Simmer 1 cup lentils'
    assert_not_includes import.body, 'me@example.com'
    assert_not_includes import.body, 'track()'
  end

  test 'a url alone is fetched by the server' do
    shortcut({ url: 'https://example.com/stew' })
    assert_response :created
    assert cookbooks(:one).imports.find_by!(url: 'https://example.com/stew').source_fetch?
  end

  test 'an existing import says which state it is in' do
    cookbooks(:one).imports.create!(url: 'https://example.com/soup', state: 'done', recipe: recipes(:trial))
    assert_no_enqueued_jobs { shortcut({ url: 'https://example.com/soup', body: PAGE }) }

    assert_response :created
    assert_equal ['done', true, 'Already in the cookbook: Shakshuka'], response.parsed_body.values_at('state', 'existing', 'message')
  end

  test 'what is not a web address is a 422 with the reason' do
    shortcut({ url: 'not a link', body: PAGE })
    assert_response :unprocessable_content
    assert_equal "That isn't a web address.", response.parsed_body['error']
  end

  test 'a page over the limit is a 422 with the reason' do
    shortcut({ url: 'https://example.com/big', body: 'x' * (Import::BODY_LIMIT + 1) })
    assert_response :unprocessable_content
    assert_match(/larger than 5 MB/, response.parsed_body['error'])
  end

  test 'a page that cannot be read is a 422 with the reason, and an earlier attempt stays as it was' do
    deep = "<html><body>#{'<div>' * 600}soup#{'</div>' * 600}</body></html>"
    shortcut({ url: 'https://example.com/deep', body: deep })
    assert_response :unprocessable_content
    assert_match(/couldn't be read/, response.parsed_body['error'])
    assert_not cookbooks(:one).imports.exists?(url: 'https://example.com/deep')

    import = cookbooks(:one).imports.create!(url: 'https://example.com/soup', state: 'failed', error: 'captcha', body: '<p>captcha</p>')
    shortcut({ url: 'https://example.com/soup', body: deep })
    assert_response :unprocessable_content
    import.reload
    assert_equal ['failed', '<p>captcha</p>', 0], [import.state, import.body, import.attempt]
  end

  test 'an import that cannot be queued says so' do
    replacing(ImportJob, :perform_later, with: ->(*) { raise ActiveJob::EnqueueError, 'queue down' }) do
      shortcut({ url: 'https://example.com/soup', body: PAGE })
    end
    assert_response :created
    body = response.parsed_body
    assert_equal ['failed', false], [body['state'], body['existing']]
    assert_equal "Couldn't import example.com: The import couldn't start. Try again.", body['message']
  end

  test 'a wrong, blank or malformed token is a 401, even with a valid session cookie' do
    log_in
    ['wrongtokenwrongtokenwron', '', 'short', "#{users(:one).import_token} extra"].each do |token|
      assert_no_difference -> { Import.count } do
        shortcut({ url: 'https://example.com/soup' }, headers: bearer(token))
      end
      assert_response :unauthorized, token
    end
  end

  test 'no token and no session is a 401 for JSON, and a redirect to log in for a form' do
    with_forgery_protection do
      shortcut({ url: 'https://example.com/soup' }, headers: {})
      assert_response :unauthorized
      assert_equal 'Bearer', response.headers['WWW-Authenticate']

      post imports_path, params: { url: 'https://example.com/soup' }.to_json, headers: { 'Content-Type' => 'application/json', 'Accept' => '*/*' }
      assert_response :unauthorized

      post imports_path, params: { import: { url: 'https://example.com/soup' } }
      assert_redirected_to login_url
    end
    assert_not Import.exists?(url: 'https://example.com/soup')
  end

  test 'a bearer header on any other action is a 401, even with a valid token and cookie' do
    log_in
    get root_path, headers: bearer
    assert_response :unauthorized
    get new_import_path, headers: bearer
    assert_response :unauthorized
    post recipe_cooks_path(recipes(:one)), params: { cook: { date: '2026-12-12' } }, headers: bearer
    assert_response :unauthorized
  end

  test 'a cookie request to create still needs its CSRF token' do
    log_in
    with_forgery_protection do
      post imports_path, params: { import: { url: 'https://example.com/soup' } }
      assert_response :unprocessable_content
      assert_not Import.exists?(url: 'https://example.com/soup')

      shortcut({ url: 'https://example.com/soup' })
      assert_response :created
    end
  end

  test 'the new-recipe page shows the address and token for the Shortcut, collapsed and unsent' do
    log_in
    get new_recipe_path
    assert_select 'details.import-shortcut:not([open])' do
      assert_select 'input[readonly][value=?]', imports_url
      assert_select 'input[readonly]:not([name])[value=?]', users(:one).import_token
    end
  end

  private

  def with_forgery_protection
    ImportsController.allow_forgery_protection = true
    yield
  ensure
    ImportsController.allow_forgery_protection = false
  end
end
