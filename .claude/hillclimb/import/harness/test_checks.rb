# Tests the programmatic checks: how amounts are read, what quantity_recall
# accepts and refuses (including every fixture's own lines, one deleted at a
# time and two swapped at a time), and which chips count.
#
#   bin/rails runner .claude/hillclimb/import/harness/test_checks.rb
require 'minitest/autorun'
require 'cgi'
require_relative 'checks'

class ImportEvalChecksTest < Minitest::Test
  C     = ImportEval::Checks
  PAGES = File.expand_path('../_fixtures/pages', __dir__)

  def html(lines) = "<h2>Ingredients</h2><ul>#{Array(lines).map { "<li>#{CGI.escapeHTML(it)}</li>" }.join}</ul>"

  def recall(source, *output) = C.quantity_recall(Array(source), html(output))&.first

  def unmatched(source, *output) = C.quantity_recall(Array(source), html(output))&.last

  def slots(line) = C.slots(line).map { |alts| alts.map { |alt| alt.map { C.format_amount(it) }.join(' + ') } }

  # Numbers

  def test_numbers_are_rational
    assert_equal [3 / 4r], C.numbers('12/16 cup')
    assert_equal [1 / 2r], C.numbers('.5 cup')
    assert_empty C.numbers('1/0 cup')
    assert_equal [3 / 2r, 3 / 2r, 3 / 2r, 3 / 2r], C.numbers('1 1/2, 1-1/2, 1½, 1 ½')
    assert_equal [2 / 3r], [C.numbers('⅓').sum + C.numbers('⅓').sum]
    assert_equal 1.0, recall('⅔ cup milk', '⅓ c milk', '⅓ c milk')
  end

  def test_count_size_range_and_alternative_units_are_separate
    assert_equal [['1 package + 0.25 oz', '2.25 t']], slots('1 ¼-oz. envelope active dry yeast (about 2 ¼ tsp.)')
    assert_equal [['1 can + 15 oz', '1 can + 425 g']], slots('1 (15-ounce/425-gram) can tomato sauce')
    assert_equal [['2 c', '4 oz', '113 g']], slots('2 cups (4 ounces/113 grams) plain instant mashed potato flakes')
    assert_equal [['1.5 lb', '3 package + 8 oz']], slots('1 1/2 pounds (3 8-ounce packages) cream cheese')
    assert_equal [['1–2 T', '15–30 ml']], slots('1 to 2 tablespoons (15 to 30 ml) lemon juice')
    assert_equal [['2 T'], ['1.5 t']], slots('2 tablespoons plus 1 ½ tsp. sugar')
    assert_equal [['1', '4 lb']], slots('1 large green or Savoy cabbage, about 4 pounds, cored')
    assert_equal [['12']], slots('12 6-inch organic corn tortillas')
    assert_equal [['1 c', '240 ml']], slots('1 cup (240 ml) milk, warmed to 110 degrees')
    assert_equal [['1 c'], ['2 T']], slots('1 cup flour (2 tablespoons for dusting)')
    assert_equal [['2 clove']], slots('2 large garlic cloves, minced')
  end

  # quantity_recall: what it refuses (Codex's probes)

  def test_a_different_unit_is_a_different_amount
    assert_equal 0.0, recall('2 cups flour', '2 T flour')
  end

  def test_a_different_ingredient_does_not_carry_the_amount
    assert_equal 0.0, recall('1 T vegetable oil', '1 T olive oil')
    assert_equal 0.0, recall(['1 teaspoon baking soda', '2 teaspoons baking powder'], '2 t baking soda', '1 t baking powder')
    assert_equal 0.0, recall('2 cups jasmine rice', '2 c water')
  end

  def test_a_range_must_be_the_range
    assert_equal 0.0, recall('1–2 t salt', '3 t salt')
    assert_equal 0.0, recall('1 to 2 tablespoons (15 to 30 ml) lemon juice', '1 T lemon juice')
  end

  def test_a_contradicted_restatement_fails
    assert_equal 0.0, recall('¼ cup (60 ml) olive oil', '¼ c (90 ml) olive oil')
  end

  def test_an_amount_the_source_does_not_give_counts_against
    assert_equal 0.5, recall('1 cup sugar', '1 c sugar plus 2 T sugar')
    assert_equal 0.5, recall('1 cup milk', '1 c (240 ml) milk')
  end

  def test_each_output_amount_satisfies_one_source_line
    assert_equal 0.5, recall(['1 cup sugar', '1 cup sugar'], '1 c sugar')
  end

  def test_a_size_after_a_bare_count_is_part_of_the_amount
    assert_equal 0.0, recall('1 (14-ounce) can coconut milk', '1 can coconut milk')
    assert_equal 1.0, recall('1 (14-ounce) can coconut milk', '1 (14 oz) can coconut milk')
  end

  def test_a_parenthetical_with_its_own_use_is_its_own_amount
    line = '1 cup flour (2 tablespoons for dusting)'
    assert_equal 1.0, recall(line, '1 c flour (2 T for dusting)')
    assert_operator recall(line, '1 c flour'), :<, 1.0
    assert_operator recall(line, '2 T flour'), :<, 1.0
  end

  def test_a_count_beside_a_weight_must_agree
    cabbage = '1 large green or Savoy cabbage, about 4 pounds, cored and thickly shredded'
    assert_operator recall(cabbage, '99 large green cabbage (about 4 lb), cored and shredded'), :<, 1.0
    assert_operator recall(cabbage, '99 large green or Savoy cabbage, about 4 lb'), :<, 1.0
    assert_equal 1.0, recall(cabbage, '1 large cabbage (about 4 lb), cored and shredded')
    assert_equal 1.0, recall(cabbage, '4 lb cabbage (1 large head), cut into 8 wedges')
    romaine = '3 “hearts” or 2 full heads of romaine, chopped to the size you like'
    assert_operator recall(romaine, '99 romaine hearts (2 heads), chopped'), :<, 1.0
    assert_equal 1.0, recall(romaine, '3 romaine hearts, chopped')
    assert_equal 1.0, recall(romaine, '2 heads romaine, chopped')
    worcestershire = '1 teaspoon worcestershire sauce or 1 to 2 anchovies, minced'
    assert_equal 1.0, recall(worcestershire, '1 t Worcestershire sauce, or 1–2 anchovies, minced')
    assert_operator recall(worcestershire, '1 t Worcestershire sauce, or 2–4 anchovies, minced'), :<, 1.0
  end

  def test_count_units_are_distinct_and_unused_counts_count_against
    assert_equal 0.0, recall('2 cloves garlic', '2 heads garlic')
    assert_operator recall('2 eggs', '2 eggs', '3 eggs'), :<, 1.0
    assert_equal 1.0, recall('2 large eggs', '2 eggs')
    assert_equal 1.0, recall('12 lemon zest strips (about 2 lemons zested)', '12 lemon zest strips (about 2 lemons)')
  end

  def test_an_invented_amount_line_is_reported_beside_the_score
    assert_equal 1.0, recall('1 cup flour', '1 c flour', '2 T butter')
    assert_equal 1, unmatched('1 cup flour', '1 c flour', '2 T butter')
    assert_equal 0, unmatched('1 cup flour', '1 c flour', 'Salt')
  end

  def test_a_sum_stays_within_one_ingredient
    assert_operator recall('2 tablespoons oil', '1 T olive oil', '1 T vegetable oil'), :<, 1.0
  end

  def test_a_split_restated_amount_is_reconciled
    line = '2 cups (240 grams) flour'
    assert_equal 1.0, recall(line, '1 c (120 g) flour', '1 c (120 g) flour')
    assert_operator recall(line, '1 c (100 g) flour', '1 c (100 g) flour'), :<, 1.0
  end

  def test_the_output_order_does_not_matter
    source = ['1 cup sugar', '1 cup brown sugar']
    assert_equal 1.0, recall(source, '1 c sugar', '1 c brown sugar')
    assert_equal 1.0, recall(source, '1 c brown sugar', '1 c sugar')
  end

  def test_identical_lines_are_separate_lines
    assert_equal 0.5, recall('1 cup sugar', '1 c sugar', '1 c sugar')
  end

  # Codex's third pass

  def test_a_count_restated_after_a_comma_must_agree
    cabbage = '1 large green or Savoy cabbage, about 4 pounds, cored and thickly shredded'
    assert_operator recall(cabbage, '4 lb cabbage, about 99 large heads'), :<, 1.0
    romaine = '3 “hearts” or 2 full heads of romaine, chopped to the size you like'
    assert_operator recall(romaine, '2 heads romaine, about 99 hearts'), :<, 1.0
    assert_operator recall(romaine, '3 heads romaine'), :<, 1.0
    assert_equal 1.0, recall(romaine, '2 heads romaine, about 3 hearts')
  end

  def test_a_preparation_count_is_not_an_amount
    assert_equal 1.0, recall('2 tablespoons butter', '2 T butter (cut into 4 pieces)')
    assert_equal 1.0, recall('1 large cabbage, about 4 pounds', '1 large cabbage (about 4 lb), cut into 8 wedges')
  end

  def test_a_parenthetical_restates_only_when_it_is_only_an_amount
    assert_operator recall('1 cup flour (2 tablespoons to coat pan)', '1 c flour'), :<, 1.0
    assert_operator recall('1 cup flour (2 tablespoons set aside)', '1 c flour'), :<, 1.0
    assert_equal 1.0, recall('1 cup flour (120 grams, divided)', '1 c flour, divided')
    assert_equal 1.0, recall('2 cups (4 ounces/113 grams) potato flakes', '113 g potato flakes')
    assert_equal 1.0, recall('4 eggs (serves 2)', '4 eggs')
  end

  def test_an_added_count_on_one_line_counts_against
    assert_operator recall('2 eggs', '2 eggs, plus 3 eggs'), :<, 1.0
    assert_equal 1.0, recall('2 eggs, plus 3 eggs', '2 eggs, plus 3 eggs')
  end

  def test_count_unit_aliases
    assert_equal 1.0, recall('3 stalks celery', '3 sticks celery')
    assert_equal 1.0, recall('2 ribs celery', '2 stalks celery')
    assert_equal 1.0, recall('4 sprigs thyme', '4 stems thyme')
    assert_equal 0.0, recall('2 cloves garlic', '2 heads garlic')
  end

  def test_tied_names_are_assigned_not_taken_greedily
    source = ['1 cup flour (120 grams)', '1 cup flour']
    assert_equal 1.0, recall(source, '120 g plain flour', '1 c flour')
    assert_equal 1.0, recall(source, '1 c flour', '120 g plain flour')
    assert_equal 1.0, recall(source.reverse, '120 g plain flour', '1 c flour')
  end

  # quantity_recall: what it accepts

  def test_a_restated_amount_is_found_by_either_form
    line = '1/4 cup (60 ml) olive oil'
    assert_equal 1.0, recall(line, '¼ c olive oil')
    assert_equal 1.0, recall(line, '60 ml olive oil')
    assert_equal 1.0, recall(line, '¼ c (60 ml) olive oil')
    assert_equal 1.0, recall('2 cups (220 grams) graham cracker crumbs', '220 g graham cracker crumbs')
    assert_equal 1.0, recall('8-ounce (225-gram) block feta', '8 oz feta')
    assert_equal 1.0, recall('2 1/4 teaspoons (or 1 1/4-ounce package) instant yeast', '2¼ t instant yeast')
    assert_equal 1.0, recall('1 ounce grated Parmesan cheese (about ½ cup)', '½ c grated Parmesan')
    assert_equal 1.0, recall('1 1/2 pounds (3 8-ounce packages) cream cheese', '1½ lb cream cheese')
    assert_equal 1.0, recall('1 cup (240 ml) milk, warmed to 110 degrees', '240 ml milk, warmed to 110°')
  end

  def test_a_split_ingredient_keeps_its_amount
    assert_equal 1.0, recall('2½ teaspoons kosher salt, divided', '2 t salt', '½ t salt')
  end

  def test_house_spellings
    assert_equal 1.0, recall('2 TB olive oil', '2 T olive oil')
    assert_equal 1.0, recall('3 Tablespoons honey', '3 T honey')
    assert_equal 1.0, recall('1 teaspoon cumin', '1 t cumin')
    assert_equal 1.0, recall('2 large garlic cloves, minced', '2 cloves garlic')
  end

  def test_lines_without_amounts_are_left_out
    assert_nil recall('Salt and pepper', 'Salt')
  end

  # quantity_recall over every fixture's own source lines

  def fixtures
    Dir[File.join(PAGES, '*.json')].sort.filter_map do |path|
      lines = JSON.parse(File.read(path))['source_ingredients']
      [File.basename(path, '.json'), lines] if lines.any?
    end.tap { skip 'no fixtures built' if it.empty? }
  end

  def test_every_fixture_scores_its_own_lines_whole
    fixtures.each { |id, lines| assert_equal 1.0, C.quantity_recall(lines, html(lines)).first, id }
  end

  def test_deleting_any_line_with_an_amount_lowers_the_score
    whole = fixtures.flat_map do |id, lines|
      lines.each_index.select { C.slots(lines[it]).any? }.filter_map do |i|
        "#{id}: #{lines[i]}" if C.quantity_recall(lines, html(lines.reject.with_index { |_, k| k == i })).first == 1.0
      end
    end
    assert_empty whole
  end

  def test_swapping_two_amounts_lowers_the_score
    main = ->(line) { C.mentions(line).find { it.paren.nil? && it.amount? } }
    whole = fixtures.flat_map do |id, lines|
      lines.each_index.to_a.combination(2).filter_map do |i, j|
        a = main.(lines[i])
        b = main.(lines[j])
        next unless a && b && a.value != b.value && !C.same_ingredient?(C.name(lines[i]), C.name(lines[j]))
        swapped = lines.dup
        swapped[i] = "#{lines[i][0...a.start]}#{lines[j][b.start...b.stop].strip} #{lines[i][a.stop..]}"
        swapped[j] = "#{lines[j][0...b.start]}#{lines[i][a.start...a.stop].strip} #{lines[j][b.stop..]}"
        "#{id}: #{swapped[i]} / #{swapped[j]}" if C.quantity_recall(lines, html(swapped)).first == 1.0
      end
    end
    assert_empty whole
  end

  # Other checks

  def test_markup_outside_the_allowlist
    assert_equal ['a class attribute on li', 'a span tag'], C.markup_problems('<ul><li class="x"><span>1 egg</span></li></ul>')
    assert_empty C.markup_problems('<h2>Ingredients</h2><ul><li><strong>Dough</strong></li></ul>')
  end

  def test_a_chip_counts_when_it_opens_a_step_and_reads_whole
    html = '<h2>Ingredients</h2><ul><li>1 egg</li></ul><h2>Directions</h2><ol><li><code>10 min</code> Rest.</li>' \
           "<li> <code>1h30m</code> Bake.</li><li>Stir <code>5 min</code></li><li><strong>Dough:</strong> <code>5 min</code> knead.</li>" \
           '<li><code>overnight</code> chill.</li></ol>'
    assert_equal [2, 5], C.chip_score(html)
    assert_nil C.chips('<ol><li>Stir.</li></ol>')
  end

  # The owner's case recipes and the three examples are the format's own
  # chips: the app's grammar reads every one.
  def test_every_owner_chip_reads
    data = JSON.parse(File.read(File.expand_path('../_fixtures/cookbook.json', __dir__)))
    html = data['examples'].values + data['owner'].values.map { it['instructions'] }
    chips = html.flat_map { Nokogiri::HTML5.fragment(it).css('code').map(&:text) }.uniq
    assert_operator chips.size, :>, 10
    assert_empty chips.reject { TimingChip.parse(it) }
  end
end
