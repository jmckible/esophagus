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
     'someone@example.com', 'secret-token', 'draft comment', 'five stars', '<button', '<label', '<form'].each do |gone|
      assert_not_includes html, gone
    end
    assert_includes page('top_level').text, 'Email Post'
  end

  test 'html keeps only structure, text and the attributes that carry meaning' do
    html = page('logged_in').html
    ['csrf-token', 'abc123', 'data-user', 'someone@example.com', 'Draft reply', 'onclick', 'stealCookies',
     'class=', 'style=', 'id=', 'Organization', 'Example Kitchen', 'BreadcrumbList', 'Secret panel', 'Screen-reader copy',
     'viewport', 'my-widget', '<font'].each do |gone|
      assert_not_includes html, gone
    end
    assert_includes html, '<a>Permalink</a>'
    assert_includes html, '<ol start="3">'
    assert_includes html, '<meta property="og:image" content="https://example.com/og/stew.jpg">'
    assert_includes html, 'Widget text stays'
    assert_includes html, '"name":"Logged In Stew"'
  end

  test 'links, images and their URLs are not stored' do
    html = Import::Page.new(<<~HTML, url: 'https://example.com/').html
      <p><a href="https://example.com/account?token=signed-123">Account</a> <a href="javascript:steal()">Go</a></p>
      <img src="https://cdn.example.com/private.jpg?sig=abc" alt="Plate"><picture><source srcset="/s.webp"></picture>
    HTML
    ['signed-123', 'javascript:', 'steal', 'private.jpg', 'sig=abc', 'srcset', '<img', 'href'].each { assert_not_includes html, it }
    assert_includes html, '<a>Account</a>'
  end

  test 'content hidden by inline style is dropped before the style attribute is' do
    page = Import::Page.new(<<~HTML, url: 'https://example.com/')
      <div style="color: red; display: none">Account menu</div>
      <span style="visibility:hidden !important">Shadow copy</span>
      <p style="display:block">Visible step</p>
    HTML
    assert_equal 'Visible step', page.text
    assert_not_includes page.html, 'Account menu'
  end

  test 'the stored recipe block holds only the fields read from it and an absolute image' do
    page = Import::Page.new(<<~HTML, url: 'https://example.com/recipes/stew/')
      <meta property="og:image" content="javascript:alert(1)">
      <script type="application/ld+json">
      {"@context":"https://schema.org","@type":["Recipe","NewsArticle"],"name":"Stew","author":{"name":"Someone"},
       "aggregateRating":{"ratingValue":"5"},"video":{"contentUrl":"https://v.example.com/x?sig=1"},
       "image":"photo.jpg","recipeIngredient":["1 kg beef"]}
      </script>
    HTML
    stored = JSON.parse(Nokogiri::HTML5(page.html).at('script').text)
    assert_equal({ '@type' => 'Recipe', 'name' => 'Stew', 'recipeIngredient' => ['1 kg beef'], 'image' => 'https://example.com/recipes/stew/photo.jpg' }, stored)
    assert_not_includes page.html, 'javascript'
    assert_equal 'https://example.com/recipes/stew/photo.jpg', page.image_url

    no_image = Import::Page.new('<script type="application/ld+json">{"@type":"Recipe","name":"Plain","image":"data:image/png;base64,AAAA"}</script>', url: 'https://example.com/')
    assert_nil no_image.image_url
    assert_not_includes no_image.html, 'data:'
  end

  test 'a relative image on a page without an http(s) address is dropped, not an error' do
    page = Import::Page.new('<meta property="og:image" content="/soup.jpg"><p>Soup</p>', url: 'ftp://example.com/soup')
    assert_nil page.image_url
    assert_equal 'Soup', page.text
    absolute = Import::Page.new('<meta property="og:image" content="https://cdn.example.com/soup.jpg">', url: 'ftp://example.com/soup')
    assert_equal 'https://cdn.example.com/soup.jpg', absolute.image_url
  end

  test 'inline style is read declaration by declaration' do
    page = Import::Page.new(<<~HTML, url: 'https://example.com/')
      <div style="display:none ! important">Account block</div>
      <div style="COLOR: red; Display :  NONE">Shouted</div>
      <div style="display: /* sneaky */ none">Commented</div>
      <div style="visibility:hidden!IMPORTANT;">Invisible</div>
      <div style="display: block; content: 'display:none'">Shown one</div>
      <div style="visibility: visible">Shown two</div>
    HTML
    assert_equal "Shown one\n\nShown two", page.text
    %w[Account Shouted Commented Invisible].each { assert_not_includes page.html, it }
  end

  test 'text in the stored recipe block is plain, and round-trips' do
    original = Import::Page.new(<<~'HTML', url: 'https://example.com/')
      <script type="application/ld+json">
      {"@type":"Recipe","name":"Soup &amp; <em>Bread</em>",
       "description":"See <a href=\"https://example.com/x?sig=secret\">the   method</a>.",
       "recipeIngredient":["1 cup <b>lentils</b>", "<br>"],
       "recipeInstructions":[{"@type":"HowToStep","text":"<p>Boil <a href='https://track.example.com/?u=42'>water</a>.</p>"}],
       "recipeYield":"&lt;b&gt;4&lt;/b&gt; bowls"}
      </script>
    HTML
    html = original.html
    %w[sig=secret href track.example.com <em <b>].each { assert_not_includes html, it }
    data = original.recipe_data
    assert_equal 'Soup & Bread', data['name']
    assert_equal 'See the method.', data['description']
    assert_equal ['1 cup lentils'], data['recipeIngredient']
    assert_equal [{ '@type' => 'HowToStep', 'text' => 'Boil water.' }], data['recipeInstructions']
    assert_equal '< b>4< /b> bowls', data['recipeYield']

    stored = Import::Page.new(html, url: original.url)
    assert_equal html, stored.html
    assert_equal data, stored.recipe_data
    assert_equal original.text(:data), stored.text(:data)
  end

  test 'markup inside a recipe string cannot swallow the stored page' do
    original = Import::Page.new(<<~HTML, url: 'https://example.com/')
      <script type="application/ld+json">{"@type":"Recipe","name":"Trap <!--<script> & </script> >","description":"5 &lt; 6 &amp;&gt; <b>bold</b>"}</script>
      <h1>Visible title</h1><p>Visible step.</p>
    HTML
    stored = Import::Page.new(original.html, url: original.url)
    assert_equal "# Visible title\n\nVisible step.", original.text
    assert_equal original.text, stored.text
    assert_equal original.recipe_data, stored.recipe_data
    assert_equal '5 < 6 &> bold', stored.recipe_data['description']
    assert_not_includes original.html, '<!--'
    assert_not_includes Nokogiri::HTML5(original.html).at('script').text, '<'
  end

  test 'hidden and editable content never reaches the text' do
    text = page('logged_in').text
    ['Secret panel', 'Screen-reader copy', 'Draft reply', 'someone@example.com'].each { assert_not_includes text, it }
    assert_includes text, 'Widget text stays'
    assert_includes text, "3. Brown the beef.\n4. Braise for two hours."
  end

  test 're-parsing the cleaned html gives the same answers' do
    %w[top_level in_array graph type_array malformed no_block logged_in].each do |name|
      original = page(name)
      stored   = Import::Page.new(original.html, url: original.url)
      assert_equal original.html, stored.html, name
      assert_equal [original.recipe_data, original.image_url], [stored.recipe_data, stored.image_url], name
      %i[page article data].each { assert_equal original.text(it), stored.text(it), "#{name} #{it}" }
    end
  end

  test 'deep nesting is refused as an import error, and the allowed depth renders' do
    deep = Import::Page.new("<html><body>#{'<div>' * 5_000}deep</body></html>", url: 'https://example.com/')
    error = assert_raises(Import::Error) { deep.text }
    assert_match(/depth/, error.message)
    assert_raises(Import::Error) { deep.html }

    allowed = Import::Page.new("#{'<div>' * 390}<ul><li>#{'<span>' * 5}fine</li></ul>", url: 'https://example.com/')
    assert_equal '- fine', allowed.text
    assert_equal '- fine', allowed.text(:article)
  end

  test 'a single instruction object or a single section still renders' do
    single = Import::Page.new(<<~HTML, url: 'https://example.com/')
      <script type="application/ld+json">{"@type":"Recipe","name":"One Step","recipeIngredient":"1 egg","recipeInstructions":{"@type":"HowToStep","text":"Bake."}}</script>
    HTML
    assert_includes single.text(:data), "## Ingredients\n- 1 egg\n\n## Instructions\n1. Bake."

    section = Import::Page.new(<<~HTML, url: 'https://example.com/')
      <script type="application/ld+json">{"@type":"Recipe","name":"One Section","recipeInstructions":[{"@type":"HowToSection","name":"Cake","itemListElement":{"@type":"HowToStep","text":"Mix."}}]}</script>
    HTML
    assert_includes section.text(:data), "## Instructions\nCake\n  1. Mix."
  end

  test 'a list marker never joins text outside its item' do
    text = Import::Page.new('<ul><li><button>1 cup flour</button></li><li><input value="secret"></li></ul><p>Preheat oven.</p>', url: 'https://example.com/').text
    assert_equal "- 1 cup flour\n\nPreheat oven.", text
    ordered = Import::Page.new('<ol><li></li><li>First</li><li><p>Second</p><p>more</p></li></ol>', url: 'https://example.com/').text
    assert_equal "1. First\n2. Second\nmore", ordered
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
