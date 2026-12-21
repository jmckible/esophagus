require 'test_helper'

class ImportsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    post authenticate_path, params: { email: users(:one).email, password: 'password' }
  end

  def import(**attributes)
    @import ||= cookbooks(:one).imports.create!(url: 'https://cooking.example.com/soup', **attributes)
  end

  test 'the new-recipe page leads with the link field' do
    get new_recipe_path
    assert_select 'form[action=?] input[name=?]', imports_path, 'import[url]'
    assert_select 'form[action=?]', recipes_path
  end

  test 'a link handed in by GET is prefilled' do
    get new_import_path(url: 'https://cooking.example.com/stew')
    assert_select 'input[name=?][value=?]', 'import[url]', 'https://cooking.example.com/stew'
  end

  test 'create starts the import and goes to it' do
    assert_enqueued_jobs 1, only: ImportJob do
      post imports_path, params: { import: { url: 'https://cooking.example.com/stew' } }
    end
    created = cookbooks(:one).imports.find_by!(url: 'https://cooking.example.com/stew')
    assert_redirected_to import_path(created)
  end

  test 'create takes pasted text with the link' do
    assert_enqueued_jobs 1, only: ImportJob do
      post imports_path, params: { import: { url: 'https://claude.ai/artifact/abc', body: 'Soup. Simmer 1 cup lentils 20 minutes.' } }
    end
    created = cookbooks(:one).imports.find_by!(url: 'https://claude.ai/artifact/abc')
    assert_equal ['Soup. Simmer 1 cup lentils 20 minutes.', 'text'], [created.body, created.source]
  end

  test 'create with pasted text restarts a failed fetch of the same link' do
    import(state: 'failed')
    post imports_path, params: { import: { url: import.url, body: 'Soup. Simmer 1 cup lentils 20 minutes.' } }
    assert_redirected_to import_path(import)
    assert_equal ['Soup. Simmer 1 cup lentils 20 minutes.', 'text', 1], import.reload.values_at(:body, :source, :attempt)
  end

  test 'the link form is multipart' do
    get new_recipe_path
    assert_select 'form[action=?][enctype=?] textarea[name=?]', imports_path, 'multipart/form-data', 'import[body]'
  end

  test 'create shows what is wrong with the link' do
    post imports_path, params: { import: { url: 'not a link' } }
    assert_response :unprocessable_content
    assert_select '.form-errors', text: "That isn't a web address."
  end

  test 'create lands on the failed import when its job cannot be queued' do
    replacing(ImportJob, :perform_later, with: ->(*) { raise ActiveJob::EnqueueError, 'queue down' }) do
      post imports_path, params: { import: { url: 'https://cooking.example.com/stew' } }
    end
    import = cookbooks(:one).imports.find_by!(url: 'https://cooking.example.com/stew')
    assert_redirected_to import_path(import)
    follow_redirect!
    assert_select '.import-status', text: "The import couldn't start. Try again."
  end

  test 'create goes to the recipe of a done import' do
    import(state: 'done', recipe: recipes(:trial))
    post imports_path, params: { import: { url: import.url } }
    assert_redirected_to recipe_path(recipes(:trial))
  end

  test 'a pending import says what it is doing and refreshes itself' do
    get import_path(import)
    assert_select '[data-controller=refresh] .import-status', text: 'Fetching cooking.example.com…'

    import.update!(body: '<p>page</p>')
    get import_path(import)
    assert_select '.import-status', text: 'Formatting…'
  end

  test 'a done import goes to its recipe' do
    import(state: 'done', recipe: recipes(:trial))
    get import_path(import)
    assert_redirected_to recipe_path(recipes(:trial))
  end

  test 'a failed fetch leads with paste' do
    import(state: 'failed', error: 'cooking.example.com wants a browser check before it shows the page.')
    get import_path(import)

    assert_select '[data-controller=refresh]', count: 0
    assert_select '.import-status', text: /browser check/
    assert_select 'details textarea', count: 0
    assert_select 'form.import-paste ~ .recipe-source-actions button', text: 'Try again'
  end

  test 'a failed format with a stored body leads with Try again, paste tucked away' do
    import(state: 'failed', error: 'The page is a captcha.', body: '<p>captcha</p>')
    get import_path(import)

    assert_select '.recipe-source-actions + details.import-details textarea[name=?]', 'import[body]'
    assert_select '.recipe-source-actions button.btn-ink', text: 'Try again'
  end

  test 'a stalled import offers Try again' do
    import.update_columns(updated_at: 1.hour.ago)
    get import_path(import)

    assert_select '[data-controller=refresh]', count: 0
    assert_select '.import-status', text: 'This import stopped before it finished.'
    assert_select 'button', text: 'Try again'
  end

  test 'Try again refetches' do
    import(state: 'failed', body: '<p>captcha</p>')
    assert_enqueued_jobs 1, only: ImportJob do
      patch import_path(import)
    end
    assert_redirected_to import_path(import)
    import.reload
    assert import.pending?
    assert_nil import.body
  end

  test 'pasted text restarts with it' do
    import(state: 'failed')
    patch import_path(import), params: { import: { body: 'Soup. Simmer 1 cup lentils 20 minutes.' } }

    assert_redirected_to import_path(import)
    import.reload
    assert_equal ['Soup. Simmer 1 cup lentils 20 minutes.', 'text', 1], [import.body, import.source, import.attempt]
  end

  test 'remove takes a failed import off the list' do
    import(state: 'failed')
    delete import_path(import)
    assert_redirected_to root_url
    assert_not Import.exists?(import.id)
  end

  test "another cookbook's import isn't found" do
    other = cookbooks(:two).imports.create!(url: 'https://cooking.example.com/other')
    get import_path(other)
    assert_response :not_found
  end

  test 'the Trying block lists unfinished imports as rows' do
    import(state: 'failed')
    cookbooks(:one).imports.create!(url: 'https://done.example.com/', state: 'done', recipe: recipes(:trial))
    get root_path

    assert_select '#trying a.index-row--import[href=?]', import_path(import) do
      assert_select '.index-row-name', text: 'cooking.example.com'
      assert_select '.index-row-count', text: 'failed'
    end
    assert_select '#trying .index-row--import', count: 1
  end

  test 'the trial panel prefills the section and lists the changes and source ingredients' do
    import(state: 'done', recipe: recipes(:trial), section: sections(:two), adjustments: ['Converted cups to c'], source_ingredients: ['1 cup lentils'])
    get recipe_path(recipes(:trial))

    assert_select '.trial-panel select[name=section_id] option[selected][value=?]', sections(:two).id.to_s
    assert_select '.trial-panel details li', text: 'Converted cups to c'
    assert_select '.trial-panel details li', text: '1 cup lentils'
  end

  test 'a trial without an import shows no lists' do
    get recipe_path(recipes(:trial))
    assert_select '.trial-panel-lists', count: 0
  end

  test 'the styleguide shows the import patterns' do
    get styleguide_path
    assert_select '.index-row--import', minimum: 1
    assert_select '.trial-panel-lists details', 2
    assert_select 'input[name=?]', 'import[url]'
  end

  test 'a running import shows its progress like a pending one' do
    import(state: 'running', body: '<p>page</p>')
    get import_path(import)
    assert_select '[data-controller=refresh] .import-status', text: 'Formatting…'
  end

  test 'Try again on a running import that has not stalled starts nothing' do
    import(state: 'running')
    assert_no_enqueued_jobs { patch import_path(import) }
    assert_redirected_to import_path(import)
    assert_equal 0, import.reload.attempt
  end

  test 'remove leaves an import that completed after the page loaded' do
    import(state: 'done', recipe: recipes(:trial))
    delete import_path(import)
    assert_redirected_to import_path(import)
    assert Import.exists?(import.id)
  end

  test 'the paste form is multipart' do
    import(state: 'failed')
    get import_path(import)
    assert_select 'form.import-paste[enctype=?]', 'multipart/form-data'
  end

  test 'a declared length past the limit is refused before parsing' do
    import(state: 'failed')
    patch import_path(import), headers: { 'CONTENT_LENGTH' => (ImportRequestLimit::LIMIT + 1).to_s, 'CONTENT_TYPE' => 'application/x-www-form-urlencoded' }, env: { 'rack.input' => StringIO.new('') }
    assert_response :content_too_large
  end

  test 'a declared length past the limit is refused on every path the router sends to imports' do
    ['/imports.json', '//imports', '/imports/', "/imports/#{import.id}.json"].each do |path|
      post path, headers: { 'CONTENT_LENGTH' => (ImportRequestLimit::LIMIT + 1).to_s, 'CONTENT_TYPE' => 'application/json' }, env: { 'rack.input' => StringIO.new('') }
      assert_response :content_too_large, path
    end
  end

  test 'an encoded form past Rack\'s limit reads as too large' do
    import(state: 'failed')
    patch import_path(import), params: { import: { body: 'x' * (4.megabytes + 1) } }
    assert_response :unprocessable_content
    assert_select '.form-errors', text: /larger than 5 MB/
    assert import.reload.failed?
  end

  test 'a pasted page over the limit is refused with the reason' do
    import(state: 'failed')
    patch import_path(import), params: { import: { body: 'x' * (Import::BODY_LIMIT + 1) } }, headers: { 'CONTENT_TYPE' => 'multipart/form-data' }
    assert_response :unprocessable_content
    assert_select '.form-errors', text: /larger than 5 MB/
  end

  test 'a recipe whose photo cannot be resized still shows, and so does its form' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('<svg xmlns="http://www.w3.org/2000/svg"/>'), filename: 'x.svg', content_type: 'image/svg+xml')
    ActiveStorage::Attachment.create!(record: recipes(:one), name: 'photo', blob:)

    get recipe_path(recipes(:one))
    assert_response :success
    assert_select '.recipe-head-photo', count: 0
    get edit_recipe_path(recipes(:one))
    assert_response :success
  end
end
