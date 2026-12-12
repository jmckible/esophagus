require 'test_helper'

class Import::PageTest < ActiveSupport::TestCase

  def page(name, url: 'https://example.com/recipes/soup/', source: 'fetch')
    Import::Page.new(file_fixture("import/#{name}.html").read, url:, source:)
  end

  test 'recipe block at the top level, trimmed to the fields the model needs' do
    data = page('top_level').recipe_data
    assert_equal 'Test Lentil Soup', data['name']
    assert_equal %w[name description recipeYield prepTime cookTime totalTime recipeIngredient recipeInstructions], data.keys
    assert_equal ['1 cup lentils', '4 cups water', '1 tsp salt'], data['recipeIngredient']
    assert_equal({ '@type' => 'HowToStep', 'text' => 'Rinse the lentils.' }, data['recipeInstructions'].first)
  end

  test 'recipe block inside an array' do
    assert_equal 'Array Bread', page('in_array').recipe_data['name']
  end

  test 'recipe block under @graph keeps sections and drops step clutter' do
    data = page('graph').recipe_data
    assert_equal 'Graph Salad', data['name']
    section = data['recipeInstructions'].first
    assert_equal 'Dressing', section['name']
    assert_equal [{ '@type' => 'HowToStep', 'text' => 'Whisk the oil and vinegar.' }], section['itemListElement']
  end

  test '@type as an array' do
    assert_equal 'Typed Stew', page('type_array').recipe_data['name']
  end

  test 'a malformed block is skipped' do
    assert_equal 'Second Block Wins', page('malformed').recipe_data['name']
  end

  test 'no recipe block' do
    assert_nil page('no_block').recipe_data
  end

  test 'html drops scripts but keeps ld+json' do
    html = page('top_level').html
    assert_includes html, 'application/ld+json'
    assert_includes html, 'Test Lentil Soup'
    assert_not_includes html, '__STATE__'
  end

  test 'html drops styles, embeds, comments and form controls with their values' do
    html = page('top_level').html
    ['color: red', 'Turn on JavaScript', 'icon', 'ads.example.com', 'template text', 'a comment',
     'someone@example.com', 'secret-token', 'draft comment', 'five stars', 'Post</button>'].each do |gone|
      assert_not_includes html, gone
    end
    assert_includes html, '<label>Email</label>'
  end

  test 'page text keeps headings, list markers and paragraph breaks' do
    text = page('top_level').text(:page)
    assert_includes text, "- Home\n- Recipes"
    assert_includes text, "# Test Lentil Soup\n\nA plain soup for tests.\n\n## Ingredients"
    assert_includes text, "- 1 cup lentils\n- 4 cups water\n  - or stock\n- 1 tsp salt"
    assert_includes text, "## Directions\n\n1. Rinse the lentils.\n2. Simmer with the water\nfor 40 minutes.\n\nServe hot."
    assert_not_includes text, 'Test Lentil Soup",'
    assert_no_match(/ {2,}\S/, text.gsub(/^ +/, ''))
  end

  test 'article text is the article alone' do
    text = page('top_level').text(:article)
    assert text.start_with?('# Test Lentil Soup')
    assert_not_includes text, 'Home'
  end

  test 'article text falls back to the densest block' do
    text = page('no_block').text(:article)
    assert text.start_with?('## Quick Pickles')
    assert_not_includes text, 'Sidebar'
  end

  test 'data text is the recipe block' do
    text = page('top_level').text(:data)
    assert text.start_with?("# Test Lentil Soup\n\nA plain soup for tests.\n\nYield: 4 servings\nPrep time: PT10M")
    assert_includes text, "## Ingredients\n- 1 cup lentils\n- 4 cups water\n- 1 tsp salt"
    assert_includes text, "## Instructions\n1. Rinse the lentils.\n2. Simmer with the water for 40 minutes."
    assert_not_includes text, 'Home'
  end

  test 'data text numbers steps within named sections' do
    assert_includes page('graph').text(:data), "Dressing\n  1. Whisk the oil and vinegar.\nSalad\n  1. Toss the lettuce with the dressing."
  end

  test 'data text falls back to page text without a block' do
    no_block = page('no_block')
    assert_equal no_block.text(:page), no_block.text(:data)
  end

  test 'image from a relative string, made absolute' do
    assert_equal 'https://example.com/images/soup.jpg', page('top_level').image_url
  end

  test 'image from an array' do
    assert_equal 'https://cdn.example.com/bread-16x9.jpg', page('in_array').image_url
  end

  test 'image from an ImageObject' do
    assert_equal 'https://cdn.example.com/salad.jpg', page('graph').image_url
    assert_equal 'https://example.com/recipes/soup/stew.jpg', page('type_array').image_url
  end

  test 'image falls back to og:image' do
    assert_equal 'https://example.com/og/no-block.jpg', page('no_block').image_url
    assert_equal 'https://cdn.example.com/og-malformed.jpg', page('malformed', url: 'https://example.com/').image_url
  end

  test 'pasted text passes through' do
    pasted = Import::Page.new("Soup\n\n<b>1 cup</b> lentils", url: 'https://example.com/', source: 'text')
    assert_equal "Soup\n\n<b>1 cup</b> lentils", pasted.html
    %i[page article data].each { assert_equal "Soup\n\n<b>1 cup</b> lentils", pasted.text(it) }
    assert_nil pasted.recipe_data
    assert_nil pasted.image_url
  end

  test 'binary and invalid bytes come out as valid UTF-8' do
    body = "<p>caf\xC3\xA9 \xFF</p>".b
    text = Import::Page.new(body, url: 'https://example.com/').text
    assert text.valid_encoding?
    assert_equal 'café', text
  end

end
