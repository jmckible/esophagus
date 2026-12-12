# The programmatic metrics for one output. Each returns a number, or nil
# when the metric doesn't apply to the case (nil is left out of the grade,
# never scored as 0).
module ImportEval
  module Checks
    UNICODE_FRACTIONS = {
      '½' => 1 / 2r, '⅓' => 1 / 3r, '⅔' => 2 / 3r, '¼' => 1 / 4r, '¾' => 3 / 4r, '⅕' => 1 / 5r, '⅖' => 2 / 5r, '⅗' => 3 / 5r,
      '⅘' => 4 / 5r, '⅙' => 1 / 6r, '⅚' => 5 / 6r, '⅛' => 1 / 8r, '⅜' => 3 / 8r, '⅝' => 5 / 8r, '⅞' => 7 / 8r
    }.freeze
    UNI = "[#{UNICODE_FRACTIONS.keys.join}]".freeze
    SP  = '[[:blank:]  ]'.freeze
    # One number. An ASCII mixed number needs a space or hyphen between its
    # parts ("1 1/2", "1-1/2"), so "12/16" is three quarters, not 1 + 2/16.
    NUM = %r{
      (?<!\d|\d[.,])(?:
        \d+#{SP}*#{UNI}
      | \d+(?:#{SP}+|#{SP}*-#{SP}*)\d+#{SP}*/#{SP}*\d+
      | \d+#{SP}*/#{SP}*\d+
      | #{UNI}
      | \d*\.\d+
      | \d+
      )(?![\d/])
    }x
    RANGE_JOIN = /#{SP}*(?:-|–|—|to)#{SP}*/
    # Canonical unit for each spelling; the single letters are the house's
    # own (T a tablespoon, t a teaspoon) and so are case-sensitive.
    UNITS = {
      'c' => /(?i:cups?)|[cC]\.?/, 'T' => /(?i:tablespoons?|tbsps?\.?|tbs\.?)|TB\.?|T\.?/,
      't' => /(?i:teaspoons?|tsps?\.?)|t\.?/, 'ml' => /(?i:milliliters?|millilitres?|ml\.?)/,
      'l' => /(?i:liters?|litres?)|L/, 'pt' => /(?i:pints?|pt\.?)/, 'qt' => /(?i:quarts?|qt\.?)/, 'gal' => /(?i:gallons?)/,
      'floz' => /(?i:fluid#{SP}+ounces?|fl\.?#{SP}*oz\.?)/, 'g' => /(?i:grams?|gr\.?)|[gG]\.?/, 'kg' => /(?i:kilograms?|kg\.?)/,
      'oz' => /(?i:ounces?|oz\.?)/, 'lb' => /(?i:pounds?|lbs?\.?)/,
      'count' => /(?i:cloves?|cans?|packages?|pkgs?\.?|sticks?|envelopes?|packets?|bunch(?:es)?|bundles?|sprigs?|slices?|heads?|stalks?|jars?|bags?|pinch(?:es)?|dashes?|pieces?|knobs?|ears?|fillets?|links?)/,
      'dimension' => /(?i:inch(?:es)?|in\.|cm|mm|centimeters?|millimeters?)|"|″/,
      'temperature' => /(?i:degrees?)|°#{SP}*[CF]?|º/
    }.freeze
    UNIT = /(?<unit>#{UNITS.values.map(&:source).join('|')})(?![[:alpha:]])/
    QTY  = /(?<lo>#{NUM})(?:#{RANGE_JOIN}(?<hi>#{NUM}))?/
    MENTION = /#{QTY}(?:(?<hyphen>#{SP}*-#{SP}*)|#{SP}*)#{UNIT}?/

    Mention = Data.define(:lo, :hi, :unit, :hyphen, :start, :stop, :paren, :before) do
      def value = hi ? [lo, hi] : lo
      def measured? = !%w[count dimension temperature].include?(unit) && !unit.nil?
      def amount? = !%w[dimension temperature].include?(unit)
      def key = [unit || 'count', value]
    end

    # Words that don't name the ingredient: units, sizes, prep, and
    # descriptors a rewrite may drop.
    STOPWORDS = %w[
      about all and any approximately as bag bunch bundle can chopped clove coarse coarsely cold container cube cup cut
      diced divided drained each envelope extra fine finely for fresh freshly from good grated gram ground halved heaping
      inch into jar kg large lb level medium minced more needed optional organic other ounce package packed peeled piece
      pinch pint plus pound purpose quality quart room roughly rounded scant serving sharp shredded sliced slice small
      stick such taste tablespoon tbsp teaspoon temperature the thinly tsp virgin warm whole with
    ].to_set.freeze

    module_function

    def detection(expected_recipe, found)
      expected_recipe == found ? 1 : 0
    end

    def shape(html)
      Import::Format.shape_problems(html.to_s).empty? ? 1 : 0
    end

    # Markup Format would strip: any tag outside its allowlist, any attribute.
    def markup_problems(html)
      problems = []
      Nokogiri::HTML5.fragment(html.to_s).css('*').each do |node|
        problems << "a #{node.name} tag" unless Import::Format::TAGS.include?(node.name)
        node.attribute_nodes.each { problems << "a #{it.name} attribute on #{node.name}" }
      end
      problems.uniq
    end

    # Valid chips over all chips; nil when there are none, which the timing
    # judge item covers.
    def chips(html)
      valid, total = chip_score(html)
      total.zero? ? nil : (valid.to_f / total).round(3)
    end

    # [valid, total] over the chips in house HTML. A chip is valid when
    # TimingChip reads its whole text and it opens a direct step of the first
    # top-level ol, the list the timeline reads.
    def chip_score(html)
      fragment = Nokogiri::HTML5.fragment(html.to_s)
      steps    = fragment.children.find { it.element? && it.name == 'ol' }
      chips    = fragment.css('code')
      blank    = /\A#{TimingChip::SPACE}*\z/o
      valid = chips.count do |code|
        step = code.parent
        step.name == 'li' && step.parent == steps &&
          step.children.find { it.element? || !it.text.match?(blank) } == code &&
          TimingChip.parse(code.text).present?
      end
      [valid, chips.size]
    end

    def section(expected, actual)
      return if expected.nil?
      expected == actual ? 1 : 0
    end

    # The rational value of one number's text, or nil (a zero denominator).
    def rational(text)
      text = text.tr('⁄', '/').gsub(/#{SP}/o, ' ').strip
      if (m = text.match(/\A(\d+)\s*(#{UNI})\z/o)) then m[1].to_i + UNICODE_FRACTIONS.fetch(m[2])
      elsif (m = text.match(%r{\A(\d+)(?:\s+|\s*-\s*)(\d+)\s*/\s*(\d+)\z})) then m[3].to_i.zero? ? nil : m[1].to_i + Rational(m[2].to_i, m[3].to_i)
      elsif (m = text.match(%r{\A(\d+)\s*/\s*(\d+)\z})) then m[2].to_i.zero? ? nil : Rational(m[1].to_i, m[2].to_i)
      elsif UNICODE_FRACTIONS.key?(text) then UNICODE_FRACTIONS.fetch(text)
      elsif text.match?(/\A\d*\.\d+\z|\A\d+\z/) then text.to_r
      end
    end

    def numbers(text)
      mentions(text).flat_map { [it.lo, it.hi].compact }
    end

    def canonical_unit(text)
      return if text.nil?
      UNITS.find { |_, pattern| text.match?(/\A(?:#{pattern.source})\z/) }&.first
    end

    # Every amount in the text, in order, with its unit and whether it sits
    # in parentheses (and which pair).
    def mentions(text)
      text = text.to_s.tr('⁄', '/')
      parens = text.to_enum(:scan, /\([^()]*\)/).map { Regexp.last_match.offset(0) }
      inside = ->(start, stop) { parens.index { |a, b| start > a && stop < b } }
      text.to_enum(:scan, MENTION).each_with_object([]) do |_, found|
        m = Regexp.last_match
        lo = rational(m[:lo]) or next
        hi = m[:hi] && rational(m[:hi])
        next if m[:hi] && hi.nil?
        start, stop = m.offset(0)
        unit   = canonical_unit(m[:unit])
        hyphen = !m[:hyphen].nil? && !unit.nil?
        # "1 ¼-oz. envelope": a count, then the size of each.
        if hyphen && hi.nil? && (parts = m[:lo].match(/\A(\d+)#{SP}+(\S.*)\z/o)) && (size = rational(parts[2]))
          split = start + parts[1].length
          found << Mention.new(lo: parts[1].to_i, hi: nil, unit: nil, hyphen: false, start:, stop: split, paren: inside.(start, split), before: text[0...start])
          found << Mention.new(lo: size, hi: nil, unit:, hyphen: true, start: split, stop:, paren: inside.(split, stop), before: text[0...split])
        else
          found << Mention.new(lo:, hi:, unit:, hyphen:, start:, stop:, paren: inside.(start, stop), before: text[0...start])
        end
      end
    end

    # The ingredient a line names: the words before its first comma (or the
    # first comma-separated part that has any), outside parentheses and
    # amounts, less units, sizes and prep, singular.
    def name(line)
      line.to_s.gsub(/\([^()]*\)/, ' ').split(',').each do |part|
        words = part.gsub(MENTION, ' ').downcase.scan(/[[:alpha:]]{3,}/).reject { STOPWORDS.include?(it) }.map { singular(it) }.reject { STOPWORDS.include?(it) }
        return words.to_set if words.any?
      end
      Set.new
    end

    def singular(word)
      word.sub(/ies\z/, 'y').sub(/(sh|ch|x|ss)es\z/, '\1').sub(/oes\z/, 'o').sub(/(?<!s)s\z/, '')
    end

    # The same ingredient: a shared word, and only one side naming anything
    # the other doesn't ("olive oil" and "vegetable oil" are two ingredients,
    # "kosher salt" and "salt" one).
    def same_ingredient?(a, b)
      a.intersect?(b) && ((a - b).empty? || (b - a).empty?)
    end

    # A source line's amounts, as slots each satisfied by any one of its
    # alternatives (an alternative being amounts that must all appear):
    # "2 cups (220 grams)" is one slot, found by 2 c or by 220 g; "1 (14-ounce)
    # can" is one slot needing both 1 and 14 oz; "2 tablespoons plus 1½ tsp"
    # is two slots. Sizes in inches and temperatures are not amounts.
    def slots(line)
      all     = mentions(line)
      outside = all.select { it.paren.nil? && it.amount? }
      main    = outside.first or return []
      follows = ->(mention) { line[main.stop...mention.start].to_s }
      size    = outside[1] if main.unit.nil? && outside[1]&.hyphen && follows.(outside[1]).match?(/\A#{SP}*\z/o)
      groups  = all.select(&:paren).group_by(&:paren).values
      sized   = groups.find { |g| main.unit.nil? && size.nil? && follows.(g.first).match?(/\A#{SP}*\(#{SP}*\z/o) && g.any?(&:measured?) }
      main_alternatives = sized ? alternatives(line, sized).map { [main, *it] } : [[main, *size]]
      restated = (groups - [sized]).select { |g| g.any? { it.measured? || it.unit == 'count' } }.flat_map { alternatives(line, it) }
      rest = outside.drop(size ? 2 : 1)
      linked, own = rest.partition { it.before.match?(/(?:about|or|approximately)#{SP}*\z/o) }
      [main_alternatives + restated + linked.map { [it] }, *own.select(&:amount?).map { [[it]] }].map { |alts| alts.map { it.select(&:amount?) }.reject(&:empty?) }.reject(&:empty?)
    end

    # The amounts in one parenthetical, split where it offers a choice:
    # "(15-ounce/425-gram)" is two alternatives, "(3 8-ounce packages)" one.
    def alternatives(line, group)
      group.slice_when { |a, b| line[a.stop...b.start].to_s.match?(%r{/|\bor\b}) }.to_a
    end

    # Of the amounts in the source ingredient lines, the share the output's
    # ingredient list carries on a line for the same ingredient, in the same
    # unit; each output amount satisfies one source amount. An amount split
    # across groups counts when two or three amounts of that ingredient in
    # that unit add up to it. An output amount on a matched line that the
    # source doesn't give, or that contradicts it, counts against the score.
    # Returns [score, notes], or nil when the source lines carry no amounts.
    def quantity_recall(source_lines, html)
      outputs = ingredient_lines(html).map { |line| { name: name(line), mentions: mentions(line).select(&:amount?), used: [] } }
      wanted  = source_lines.flat_map { |line| slots(line).map { { line:, name: name(line), alternatives: it } } }
      return if wanted.empty?

      wanted.each { |slot| slot[:candidates] = outputs.select { same_ingredient?(slot[:name], it[:name]) }.sort_by { -(it[:name] & slot[:name]).size } }
      wanted.each { |slot| slot[:found] = take_exact(slot) }
      wanted.reject { it[:found] }.each { |slot| slot[:found] = take_sum(slot) }

      matched = wanted.flat_map { it[:candidates] }.uniq
      extras  = matched.flat_map { |out| out[:mentions].each_with_index.reject { |m, i| out[:used].include?(i) || !m.measured? }.map { [out, it.first] } }
      notes = wanted.reject { it[:found] == true }.map do |slot|
        slot[:found] == :contradicted ? "contradicted: #{slot[:line].truncate(70)}" : "missing: #{slot[:line].truncate(70)}"
      end
      notes += extras.map { |_out, m| "not in the source: #{format_amount(m)}" }
      score = wanted.count { it[:found] == true }.fdiv(wanted.size + extras.size)
      [score.round(3), notes]
    end

    # true, :contradicted, or nil. The first matching line wins; other forms
    # of the same amount on that line are consumed with it, and one that
    # disagrees with the source's own restatement contradicts it.
    def take_exact(slot)
      slot[:candidates].each do |out|
        slot[:alternatives].each do |alternative|
          picks = pick(out, alternative) or next
          out[:used].concat(picks)
          others = slot[:alternatives] - [alternative]
          contradicted = false
          others.flatten.each do |form|
            next unless form.measured?
            free = out[:mentions].each_with_index.reject { |_, i| out[:used].include?(i) }
            same = free.find { |m, _| m.key == form.key } || free.find { |m, _| m.unit == form.unit }
            next unless same
            out[:used] << same.last
            contradicted ||= same.first.value != form.value
          end
          return contradicted ? :contradicted : true
        end
      end
      nil
    end

    def pick(out, alternative)
      picks = []
      alternative.each do |form|
        index = out[:mentions].each_index.find { |i| !out[:used].include?(i) && !picks.include?(i) && out[:mentions][i].key == form.key } or return
        picks << index
      end
      picks
    end

    def take_sum(slot)
      slot[:alternatives].select { it.size == 1 && it.first.hi.nil? }.each do |(form)|
        pool = slot[:candidates].flat_map { |out| out[:mentions].each_index.filter_map { |i| [out, i] if !out[:used].include?(i) && out[:mentions][i].unit == form.unit && out[:mentions][i].hi.nil? } }
        [2, 3].each do |n|
          combo = pool.combination(n).find { |c| c.sum { |out, i| out[:mentions][i].lo } == form.lo } or next
          combo.each { |out, i| out[:used] << i }
          return true
        end
      end
      nil
    end

    def format_amount(m)
      value = [m.lo, m.hi].compact.map { it.denominator == 1 ? it.to_i : it.round(3).to_f }.join('–')
      [value, m.unit].compact.join(' ')
    end

    # The first top-level list's items, one line each, group names apart.
    def ingredient_lines(html)
      list = Nokogiri::HTML5.fragment(html.to_s).children.find { it.element? && it.name == 'ul' }
      return [] unless list
      list.css('li').map { |item| item.children.reject { %w[ul ol].include?(it.name) }.sum('', &:text) }
    end

    # Whether Import::Format would save the output: a recipe found in the
    # house shape, with a name.
    def usable_import(expected, result)
      return unless expected
      result.recipe_found && result.ok? ? 1 : 0
    end
  end
end
