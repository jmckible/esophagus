require 'test_helper'

class Import::MarkupTest < ActiveSupport::TestCase

  HOUSE = <<~HTML.freeze
    <h2>Ingredients</h2>
    <ul>
      <li><strong>Rub</strong><ul><li>3 T kosher salt</li><li>1 T paprika</li></ul></li>
      <li><strong>Pork</strong><ul><li>8 lb pork shoulder</li></ul></li>
    </ul>
    <h2>Directions</h2>
    <ol>
      <li><code>6 h+</code> <strong>Rub:</strong> combine 3 T salt and 1 T paprika; rub the pork.</li>
      <li>Smoke until it yields to a fork.</li>
    </ol>
    <p>A full batch is 12 portions.</p>
    <h2>Notes</h2>
    <p>Keeps 3 days.</p>
  HTML

  def problems(html) = Import::Markup.shape_problems(html)

  test 'the house shape with grouped ingredients passes' do
    assert_empty problems(HOUSE)
    assert_empty problems(Import::Markup.sanitize(HOUSE))
  end

  test 'a flat ingredient list and no closing paragraphs pass' do
    assert_empty problems('<h2>Ingredients</h2><ul><li>1 egg</li></ul><h2>Directions</h2><ol><li>Fry it.</li></ol>')
  end

  test 'an ol nested in an ingredient item' do
    html = HOUSE.sub('<li>8 lb pork shoulder</li>', '<li>8 lb pork shoulder<ol><li>trimmed</li></ol></li>')
    assert_includes problems(html), 'a numbered list inside the ingredients'
  end

  test 'a second top-level ol' do
    assert_includes problems(HOUSE + '<ol><li>Serve.</li></ol>'), 'more than one numbered list'
  end

  test 'a chip not at the opening of a step' do
    html = HOUSE.sub('Smoke until', 'Smoke <code>8 h</code> until')
    assert_includes problems(html), 'a timing chip that is not at the opening of a step'
  end

  test 'a chip in the ingredients' do
    html = HOUSE.sub('<li>1 T paprika</li>', '<li><code>1 T</code> paprika</li>')
    assert_includes problems(html), 'a timing chip that is not at the opening of a step'
  end

  test 'missing headings' do
    found = problems('<ul><li>1 egg</li></ul><ol><li>Fry it.</li></ol>')
    assert_includes found, 'no Ingredients heading'
    assert_includes found, 'no Directions heading'
  end

  test 'parts out of order' do
    assert_includes problems('<h2>Directions</h2><ol><li>Fry.</li></ol><h2>Ingredients</h2><ul><li>1 egg</li></ul>').first, 'out of order'
  end

  test 'an empty step and loose text' do
    found = problems(HOUSE.sub('<li>Smoke until it yields to a fork.</li>', '<li> </li>') + 'Enjoy!')
    assert_includes found, 'an empty li'
    assert_includes found, 'text outside any element'
  end

  test 'a div wrapper fails raw and passes once sanitized' do
    raw = "<div>#{HOUSE}</div>"
    assert_includes problems(raw), 'an element the format has no place for'
    assert_empty problems(Import::Markup.sanitize(raw))
  end

  test 'sanitize keeps the house tags, drops attributes and links, and joins the blocks' do
    clean = Import::Markup.sanitize(%(<h2 class="x">Ingredients</h2>\n<ul>\n  <li>1 egg <a href="https://x.test">(link)</a></li>\n</ul><script>alert(1)</script>))
    assert_equal '<h2>Ingredients</h2><ul><li>1 egg (link)</li></ul>', clean
  end

  test 'sanitize keeps breaks and unwrapped blocks from running words together' do
    clean = Import::Markup.sanitize('<ul><li>1<br>2 eggs</li><li>Stir<br/>then simmer.</li></ul><ol><li><div>Stir</div><div>then simmer.</div></li></ol>')
    assert_equal '<ul><li>1 2 eggs</li><li>Stir then simmer.</li></ul><ol><li>Stir then simmer.</li></ol>', clean
    assert_equal '<p>1½ c</p>', Import::Markup.sanitize('<p>1<em>½</em> c</p>')
  end

  test 'sanitize turns a no-break space before a chip into nothing, so the page sees the chip' do
    clean = Import::Markup.sanitize(HOUSE.sub('<li><code>6 h+</code>', "<li>&nbsp;\u00A0<code>6 h+</code>"))
    assert_includes clean, '<li><code>6 h+</code>'
    recipe = Recipe.new(instructions: clean)
    assert ApplicationController.helpers.recipe_timed?(recipe)
  end

  test 'a chip the timeline cannot read' do
    assert_includes problems(HOUSE.sub('6 h+', 'overnight')), "a timing chip the timeline can't read (overnight)"
    assert_includes problems(HOUSE.sub('6 h+', 'about 6 h')), "a timing chip the timeline can't read (about 6 h)"
  end

  test 'an offset chip needs a timed step before it' do
    assert_includes problems(HOUSE.sub('6 h+', '+1 h')), 'an offset chip before any timed step'
    assert_empty problems(HOUSE.sub('<li>Smoke until', '<li><code>+1 h</code> Smoke until'))
  end

  test 'a step that is only a chip' do
    assert_includes problems(HOUSE.sub('<li>Smoke until it yields to a fork.</li>', '<li><code>10 min</code> </li>')), 'a step that is only a timing chip'
  end

  test 'lists hold only items, and an item of no-break spaces is empty' do
    assert_includes problems(HOUSE.sub('<li><strong>Pork</strong><ul><li>8 lb pork shoulder</li></ul></li>', '<p>8 lb pork</p>')), 'something other than an item in a list'
    assert_includes problems(HOUSE.sub('<li>1 T paprika</li>', '<li>&nbsp;</li>')), 'an empty li'
  end

  test 'a step numbered by hand, but not one that opens with an amount' do
    numbered = 'a step numbered by hand'
    assert_includes problems(HOUSE.sub('<li>Smoke until', '<li>2. Smoke until')), numbered
    assert_includes problems(HOUSE.sub('<li>Smoke until', '<li>2) Smoke until')), numbered
    assert_includes problems(HOUSE.sub('<li>Smoke until', '<li><strong>2.</strong> Smoke until')), numbered
    assert_includes problems(HOUSE.sub('<code>6 h+</code> ', '<code>6 h+</code> 1.&nbsp;')), numbered
    assert_empty problems(HOUSE.sub('<li>Smoke until', '<li>2 T butter into the pan; smoke until'))
    assert_empty problems(HOUSE.sub('<li>Smoke until', '<li>1.5 c stock over the top; smoke until'))
    assert_empty problems(HOUSE.sub('<code>6 h+</code> ', '<code>6 h+</code> 3 T salt, then '))
  end

  test 'an ingredient group needs its name in bold' do
    unnamed = 'an ingredient group without a bold name'
    assert_includes problems(HOUSE.sub('<li><strong>Pork</strong><ul>', '<li>Pork<ul>')), unnamed
    assert_includes problems(HOUSE.sub('<li><strong>Pork</strong><ul>', '<li><ul>')), unnamed
    assert_includes problems(HOUSE.sub('<li><strong>Pork</strong><ul>', '<li>For the <strong>pork</strong><ul>')), unnamed
    assert_empty problems(HOUSE.sub('<li><strong>Pork</strong><ul>', "<li>\n  <strong>Pork</strong>\n  <ul>"))
  end

end
