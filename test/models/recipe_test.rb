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
  test 'a changed link must be an absolute http(s) address' do
    recipe = recipes(:one)
    ['example.com/soup', 'ftp://example.com/soup', '/r/6', 'https://'].each do |link|
      recipe.link = link
      assert_not recipe.valid?, link
      assert_includes recipe.errors[:link], 'must be a web address starting with http:// or https://'
    end
    recipe.link = 'http://example.com/soup'
    assert recipe.valid?
    recipe.link = ''
    assert recipe.valid?
  end

  test 'attach_photo_from takes an image through the fetcher' do
    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
    requests = []
    respond = lambda do |url, limit:|
      requests << [url, limit]
      Import::Fetch::Response.new(body: png, charset: nil, content_type: 'image/png', final_url: url)
    end
    replacing(Import::Fetch, :get, with: respond) { recipes(:one).attach_photo_from('https://example.com/pork.png') }

    assert_equal [['https://example.com/pork.png', 10.megabytes]], requests
    assert_equal 'pulled-pork.png', recipes(:one).photo.filename.to_s
  end

  test 'attach_photo_from goes by the bytes, not the header: an SVG labelled PNG is refused' do
    svg = '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>'
    page = ->(url, **) { Import::Fetch::Response.new(body: svg.b, charset: nil, content_type: 'image/png', final_url: url) }
    replacing(Import::Fetch, :get, with: page) do
      error = assert_raises(Import::Error) { recipes(:one).attach_photo_from('https://example.com/pork.png') }
      assert_match(%r{image/svg\+xml}, error.message)
    end
    assert_not recipes(:one).photo.attached?
  end

  test 'attach_photo_from refuses an image too large on a side' do
    wide = Vips::Image.black(Recipe::PHOTO_SIDE + 1, 1).pngsave_buffer
    page = ->(url, **) { Import::Fetch::Response.new(body: wide, charset: nil, content_type: 'image/png', final_url: url) }
    replacing(Import::Fetch, :get, with: page) do
      error = assert_raises(Import::Error) { recipes(:one).attach_photo_from('https://example.com/wide.png') }
      assert_match(/larger than 12000 px/, error.message)
    end
  end

  test 'a new photo must be one the page can resize' do
    recipe = recipes(:one)
    recipe.photo.attach(io: StringIO.new('<svg xmlns="http://www.w3.org/2000/svg"/>'), filename: 'x.svg', content_type: 'image/svg+xml')
    assert_not recipe.valid?
    assert_includes recipe.errors[:photo], 'must be a photo, such as a JPEG, PNG or WebP'
  end

  test 'keep and discard recheck the row: a stale copy acts on nothing' do
    first  = Recipe.find(recipes(:trial).id)
    second = Recipe.find(recipes(:trial).id)
    assert first.keep(sections(:two))

    assert_not second.keep(sections(:one))
    assert second.errors.of_kind?(:base, :stale)
    assert_not second.discard
    assert Recipe.exists?(recipes(:trial).id)
    assert_equal sections(:two), recipes(:trial).reload.section
  end

  test 'discard deletes a trial and its cooks' do
    recipes(:trial).cooks.create!(date: Time.zone.today)
    assert_difference -> { Recipe.count } => -1, -> { Cook.count } => -1 do
      assert Recipe.find(recipes(:trial).id).discard
    end
  end

  test 'attach_photo_from refuses what is not a photo' do
    page = ->(url, **) { Import::Fetch::Response.new(body: '<html>', charset: nil, content_type: 'text/html', final_url: url) }
    replacing(Import::Fetch, :get, with: page) do
      error = assert_raises(Import::Error) { recipes(:one).attach_photo_from('https://example.com/pork') }
      assert_match(/text\/html, not a JPEG/, error.message)
    end
    assert_not recipes(:one).photo.attached?
  end
  test 'a trial refuses an unsaved section or parent, not only their ids' do
    trial = recipes(:trial)
    trial.section = cookbooks(:one).sections.build(name: 'New', position: 9)
    trial.parent = cookbooks(:one).recipes.build(name: 'New base')

    assert_not trial.valid?
    assert trial.errors.of_kind?(:section, 'must be empty while on trial')
    assert trial.errors.of_kind?(:parent_id, 'must be empty while on trial')
    assert_no_difference -> { Section.count } => 0, -> { Recipe.count } => 0 do
      assert_not trial.save
    end
  end

  test 'the database refuses a trial with a section or parent' do
    assert_raises(ActiveRecord::StatementInvalid) { recipes(:trial).update_columns(section_id: sections(:one).id) }
    assert_raises(ActiveRecord::StatementInvalid) { recipes(:trial).update_columns(parent_id: recipes(:one).id) }
  end

  test 'a parent must be in the same cookbook' do
    other = cookbooks(:two).recipes.create!(name: 'Elsewhere')
    recipe = recipes(:one)
    recipe.parent = other

    assert_not recipe.valid?
    assert recipe.errors.of_kind?(:parent_id, 'must be in this cookbook')
  end
end
