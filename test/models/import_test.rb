require 'test_helper'

class ImportTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  HOUSE = '<h2>Ingredients</h2><ul><li>1 cup lentils</li></ul><h2>Directions</h2><ol><li><code>20 min</code> Simmer the lentils.</li></ol>'.freeze
  PAGE  = <<~HTML.freeze
    <html><head><meta property="og:image" content="/soup.jpg"><script>track()</script></head>
    <body><article><h1>Soup</h1><p>Simmer the lentils.</p></article></body></html>
  HTML
  PNG = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')

  def import(**attributes)
    @import ||= cookbooks(:one).imports.create!(url: 'https://example.com/soup', **attributes)
  end

  def result(**overrides)
    Import::Format::Result.new(**{
      recipe_found: true, problem: nil, name: 'Lentil Soup', instructions: HOUSE, section: sections(:two),
      changes: ['Estimated 20 min'], source_ingredients: ['1 cup lentils'],
      model: 'claude-opus-5-5', input_tokens: 1200, output_tokens: 300
    }.merge(overrides))
  end

  # Runs the block with the network and the model stood in for. format is a
  # Result, or a callable returning one.
  def offline(fetch: -> { [PAGE, 'https://example.com/soup/final'] }, format: result, photo: -> { raise Import::Error, 'no photo' }, &)
    replacing(Import::Fetch, :call, with: ->(*) { fetch.call }) do
      replacing(Import::Fetch, :get, with: ->(*, **) { photo.call }) do
        replacing(Import::Format, :call, with: ->(*, **) { format.respond_to?(:call) ? format.call : format }, &)
      end
    end
  end

  test 'a run creates a trial recipe from the fetched page' do
    offline { import.run(0) }
    import.reload

    assert import.done?
    recipe = import.recipe
    assert recipe.trial?
    assert_equal 'Lentil Soup', recipe.name
    assert_equal 'https://example.com/soup/final', recipe.link
    assert_includes recipe.instructions.body.to_html, '<code>20 min</code>'
    assert_equal 'https://example.com/soup/final', import.final_url
    assert_includes import.body, 'Simmer the lentils.'
    assert_not_includes import.body, 'track()'
    assert_equal sections(:two), import.section
    assert_equal ['Estimated 20 min'], import.adjustments
    assert_equal ['1 cup lentils'], import.source_ingredients
    assert_equal ['claude-opus-5-5', 1200, 300], [import.model, import.input_tokens, import.output_tokens]
  end

  test 'a run attaches the photo after the recipe' do
    urls = []
    offline(photo: -> { Import::Fetch::Response.new(body: PNG, charset: nil, content_type: 'image/png', final_url: 'https://example.com/soup.jpg') }) do
      replacing(Import::Fetch, :get, with: ->(url, **) { urls << url; Import::Fetch::Response.new(body: PNG, charset: nil, content_type: 'image/png', final_url: url) }) do
        import.run(0)
      end
    end

    assert_equal ['https://example.com/soup.jpg'], urls
    assert import.reload.recipe.photo.attached?
  end

  test 'a bad photo leaves the import done' do
    offline(photo: -> { raise Import::Error, 'example.com answered 404 Not Found.' }) { import.run(0) }
    assert import.reload.done?
    assert_not import.recipe.photo.attached?
  end

  test 'a supplied body skips the fetch' do
    import(body: 'Lentil soup: simmer 1 cup lentils for 20 minutes.', source: 'text')
    offline(fetch: -> { flunk 'fetched' }) { import.run(0) }

    assert import.reload.done?
    assert_equal 'https://example.com/soup', import.recipe.link
  end

  test 'a failed fetch fails the attempt with its message and stores no body' do
    offline(fetch: -> { raise Import::Error, 'example.com wants a browser check before it shows the page.' }) { import.run(0) }
    import.reload

    assert import.failed?
    assert_equal 'example.com wants a browser check before it shows the page.', import.error
    assert_nil import.body
  end

  test 'no recipe on the page fails with the problem, keeping the body and the usage' do
    offline(format: result(recipe_found: false, problem: 'The page is a captcha.')) { import.run(0) }
    import.reload

    assert import.failed?
    assert_equal 'The page is a captcha.', import.error
    assert_includes import.body, 'Simmer'
    assert_equal 1200, import.input_tokens
    assert_nil import.recipe
  end

  test 'a model error fails the attempt' do
    offline(format: -> { raise Claude::Error, 'claude -p failed: overloaded' }) { import.run(0) }
    assert_equal 'claude -p failed: overloaded', import.reload.error
  end

  test 'a page too long to send fails the attempt' do
    offline(format: -> { raise Import::Error, 'This page is too long to import.' }) { import.run(0) }
    assert import.reload.failed?
  end

  test 'an invalid recipe fails the attempt and creates nothing' do
    assert_no_difference -> { Recipe.count } do
      offline(fetch: -> { [PAGE, 'ftp://example.com/soup'] }) { import.run(0) }
    end
    assert_match(/Link must be a web address/, import.reload.error)
  end

  test 'a run with a stale attempt writes nothing' do
    import.update!(attempt: 2)
    offline(fetch: -> { flunk 'fetched' }) { import.run(1) }

    import.reload
    assert import.pending?
    assert_nil import.body
  end

  test 'a restart during the format leaves the old attempt with nothing to write' do
    format = lambda do
      stalled = Import.find(import.id)
      stalled.update_columns(updated_at: 1.hour.ago)
      assert stalled.restart
      result(recipe_found: false, problem: 'late failure')
    end
    assert_no_difference -> { Recipe.count } do
      offline(format:) { import.run(0) }
    end

    import.reload
    assert import.pending?
    assert_equal 1, import.attempt
    assert_nil import.error
  end

  test 'two runs of one attempt produce one recipe, and the late one fails nothing' do
    nested = true
    format = lambda do
      if nested
        nested = false
        Import.find(import.id).run(0)
      end
      result
    end

    assert_difference -> { Recipe.count }, 1 do
      offline(format:) { import.run(0) }
    end
    assert import.reload.done?

    offline(format: result(recipe_found: false, problem: 'late')) { Import.find(import.id).run(0) }
    assert import.reload.done?
    assert_nil import.error
  end

  test 'restart refetches a fetched body and enqueues the next attempt' do
    import.update!(state: 'failed', error: 'captcha', body: '<p>captcha</p>', final_url: 'https://example.com/soup/')

    assert_enqueued_with(job: ImportJob, args: [import.id, 1]) do
      assert import.restart(refetch: true)
    end
    import.reload
    assert import.pending?
    assert_nil import.error
    assert_nil import.body
    assert_nil import.final_url
  end

  test 'restart keeps a pasted body when asked to refetch, and replaces it when given one' do
    import.update!(state: 'failed', body: 'pasted', source: 'text')

    import.restart(refetch: true)
    assert_equal 'pasted', import.reload.body

    import.update!(state: 'failed')
    import.restart(body: 'pasted again')
    assert_equal ['pasted again', 'text', 2], [import.body, import.source, import.attempt]
  end

  test 'restart leaves a done import alone' do
    import.update!(state: 'done')
    assert_no_enqueued_jobs do
      assert_not import.restart
    end
    assert_equal 0, import.reload.attempt
  end

  test 'restart refuses a body over the limit and stays failed' do
    import.update!(state: 'failed')
    assert_not import.restart(body: 'x' * (Import::BODY_LIMIT + 1))
    assert import.failed?
    assert_equal 0, import.reload.attempt
  end

  test 'start creates an import and enqueues its first attempt' do
    import = nil
    assert_enqueued_jobs 1, only: ImportJob do
      import = Import.start(cookbooks(:one), url: ' https://example.com/new ')
    end
    assert_equal 'https://example.com/new', import.url
    assert import.source_fetch?
  end

  test 'start finds an existing import without starting another attempt' do
    import
    assert_no_enqueued_jobs do
      assert_equal import, Import.start(cookbooks(:one), url: 'https://example.com/soup')
    end
  end

  test "start with a body replaces a failed attempt's" do
    import.update!(state: 'failed', body: '<p>captcha</p>', error: 'captcha')
    started = Import.start(cookbooks(:one), url: 'https://example.com/soup', body: 'the recipe, pasted')

    assert_equal import, started
    import.reload
    assert import.pending?
    assert_equal ['the recipe, pasted', 'text', 1], [import.body, import.source, import.attempt]
  end

  test 'start refuses what is not a web address' do
    %w[ftp://example.com/soup example.com/soup https://user:pass@example.com/].each do |url|
      import = Import.start(cookbooks(:one), url:)
      assert_not import.persisted?, url
      assert import.errors.any?, url
    end
  end

  test 'start refuses a body over the limit' do
    import = Import.start(cookbooks(:one), url: 'https://example.com/big', body: 'x' * (Import::BODY_LIMIT + 1))
    assert_not import.persisted?
    assert_match(/larger than/, import.errors.full_messages.first)
  end

  test 'stalled once pending past the limit' do
    import
    assert_not import.stalled?
    import.update_columns(updated_at: (Import::STALL + 1.minute).ago)
    assert import.stalled?
  end

  test 'a second execution of an attempt finds it running and writes nothing' do
    second = Import.find(import.id)
    fetches = 0
    fetch = lambda do
      fetches += 1
      second.run(0)
      [PAGE, 'https://example.com/soup/first']
    end
    offline(fetch:) { import.run(0) }

    assert_equal 1, fetches
    import.reload
    assert import.done?
    assert_equal 'https://example.com/soup/first', import.final_url
    assert_equal 'https://example.com/soup/first', import.recipe.link
  end

  test 'restart refuses an import that is running and not stalled' do
    import.update_columns(state: 'running')
    assert_no_enqueued_jobs { assert_not import.restart(refetch: true) }

    import.update_columns(updated_at: 1.hour.ago)
    assert import.restart(refetch: true)
    assert_equal 1, import.reload.attempt
  end

  test 'restart decides on the row as it is under the lock, not as a stale copy saw it' do
    import.update!(state: 'failed', body: '<p>captcha</p>')
    stale = Import.find(import.id)
    import.restart(body: 'the recipe, pasted')
    import.update_columns(state: 'failed')

    assert stale.restart(refetch: true)
    stale.reload
    assert_equal ['the recipe, pasted', 'text'], [stale.body, stale.source]
  end

  test 'a supplied page that cannot be read is refused before anything is written' do
    deep = "<html><body>#{'<div>' * 600}soup#{'</div>' * 600}</body></html>"
    started = nil
    assert_no_enqueued_jobs do
      started = Import.start(cookbooks(:one), url: 'https://example.com/deep', body: deep, source: 'html')
    end
    assert_not started.persisted?
    assert_match(/couldn't be read/, started.errors.full_messages.to_sentence)
  end

  test 'a restart with a page that cannot be read leaves the attempt and body as they were' do
    import.update!(state: 'failed', error: 'captcha', body: '<p>captcha</p>', final_url: 'https://example.com/check')
    deep = "<html><body>#{'<div>' * 600}soup#{'</div>' * 600}</body></html>"

    started = nil
    assert_no_enqueued_jobs do
      started = Import.start(cookbooks(:one), url: 'https://example.com/soup', body: deep, source: 'html')
    end
    assert_match(/couldn't be read/, started.errors.full_messages.to_sentence)
    import.reload
    assert_equal ['failed', 'captcha', '<p>captcha</p>', 'https://example.com/check', 0],
      [import.state, import.error, import.body, import.final_url, import.attempt]
  end

  test 'a supplied body drops the address a fetch was redirected to, and the run uses the import url' do
    import.update!(state: 'failed', error: 'browser check', body: '<p>checking</p>', final_url: 'https://example.com/challenge')
    assert import.restart(body: PAGE, source: 'html')
    assert_nil import.reload.final_url

    read = nil
    formatted = result
    offline(fetch: -> { flunk 'fetched' }) do
      replacing(Import::Format, :call, with: ->(page, **) { read = page.url; formatted }) { import.run(1) }
    end
    import.reload
    assert import.done?
    assert_equal 'https://example.com/soup', read
    assert_equal 'https://example.com/soup', import.recipe.link
    assert_nil import.final_url
  end

  test 'a job that cannot be enqueued fails the attempt' do
    replacing(ImportJob, :perform_later, with: ->(*) { raise ActiveJob::EnqueueError, 'queue down' }) do
      started = Import.start(cookbooks(:one), url: 'https://example.com/queue')
      # As returned, without a reload: the caller reports from this object
      assert started.failed?
      assert started.previously_new_record?
      assert_equal "The import couldn't start. Try again.", started.error
      assert_not started.changed?
      assert started.reload.failed?
    end

    replacing(ImportJob, :perform_later, with: ->(*) { false }) do
      started = Import.start(cookbooks(:one), url: 'https://example.com/queue-two')
      assert started.reload.failed?
    end
  end

  test 'the job takes an id, and a missing import is nothing to run' do
    assert_nothing_raised { ImportJob.perform_now(0, 0) }
  end

  test 'remove deletes a failed or stalled import, never one a job may finish' do
    import.update_columns(state: 'running')
    assert_not import.remove

    import.update_columns(updated_at: 1.hour.ago)
    assert import.remove
    assert_not Import.exists?(import.id)
  end

  test 'remove loses to a job that completed after the page loaded' do
    import.update_columns(state: 'failed')
    loaded = Import.find(import.id)
    import.update_columns(state: 'done', recipe_id: recipes(:trial).id)

    assert_not loaded.remove
    assert Import.exists?(import.id)
  end

  test 'a page that cleans up over the limit fails before the model is called' do
    big = "<html><body><article>#{'<p>soup</p>' * 600_000}</article></body></html>"
    offline(fetch: -> { [big, 'https://example.com/soup'] }, format: -> { flunk 'called the model' }) { import.run(0) }

    import.reload
    assert import.failed?
    assert_match(/larger than/, import.error)
    assert_nil import.body
  end

  test 'a supplied HTML page is cleaned before its first write' do
    page = '<html><body><form><input name="email" value="me@example.com"></form><script>secret()</script><p>Soup</p></body></html>'
    started = Import.start(cookbooks(:one), url: 'https://example.com/html', body: page, source: 'html')
    assert_not_includes started.reload.body, 'me@example.com'
    assert_not_includes started.body, 'secret()'

    started.update_columns(state: 'failed')
    started.restart(body: page, source: 'html')
    assert_not_includes started.reload.body, 'secret()'
  end

  test 'a late photo leaves the one attached meanwhile' do
    attach_own = lambda do
      Recipe.trial.find_by!(name: 'Lentil Soup').photo.attach(io: StringIO.new(PNG), filename: 'mine.png', content_type: 'image/png')
      Import::Fetch::Response.new(body: PNG, charset: nil, content_type: 'image/png', final_url: 'https://example.com/soup.jpg')
    end
    offline(photo: attach_own) { import.run(0) }

    assert_equal 'mine.png', import.reload.recipe.photo.filename.to_s
  end

  test 'the job fails the attempt on an unexpected error and re-raises' do
    assert_raises(RuntimeError) do
      offline(format: -> { raise 'boom' }) { ImportJob.perform_now(import.id, 0) }
    end
    assert import.reload.failed?
    assert_equal 'Something went wrong during the import.', import.error
  end

end
