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
    # own (T a tablespoon, t a teaspoon) and so are case-sensitive. Count
    # units stay distinct (2 cloves is not 2 heads), with a few aliases (a
    # stalk, stick or rib of celery; a sprig or stem); a bare count ("2
    # eggs") is compatible with any of them.
    MEASURED = {
      'c' => /(?i:cups?)|[cC]\.?/, 'T' => /(?i:tablespoons?|tbsps?\.?|tbs\.?)|TB\.?|T\.?/,
      't' => /(?i:teaspoons?|tsps?\.?)|t\.?/, 'ml' => /(?i:milliliters?|millilitres?|ml\.?)/,
      'l' => /(?i:liters?|litres?)|L/, 'pt' => /(?i:pints?|pt\.?)/, 'qt' => /(?i:quarts?|qt\.?)/, 'gal' => /(?i:gallons?)/,
      'floz' => /(?i:fluid#{SP}+ounces?|fl\.?#{SP}*oz\.?)/, 'g' => /(?i:grams?|gr\.?)|[gG]\.?/, 'kg' => /(?i:kilograms?|kg\.?)/,
      'oz' => /(?i:ounces?|oz\.?)/, 'lb' => /(?i:pounds?|lbs?\.?)/
    }.freeze
    COUNTS = {
      'clove' => /cloves?/, 'can' => /cans?|tins?/, 'package' => /packages?|pkgs?\.?|packets?|envelopes?/,
      'stalk' => /stalks?|sticks?|ribs?/, 'bunch' => /bunch(?:es)?|bundles?/, 'sprig' => /sprigs?|stems?/, 'slice' => /slices?/,
      'head' => /heads?/, 'heart' => /hearts?/, 'jar' => /jars?/, 'bag' => /bags?/, 'pinch' => /pinch(?:es)?/, 'dash' => /dash(?:es)?/,
      'piece' => /pieces?/, 'knob' => /knobs?/, 'ear' => /ears?/, 'fillet' => /fillets?/, 'link' => /links?/, 'strip' => /strips?/,
      'leaf' => /leaf|leaves/, 'sheet' => /sheets?/, 'bulb' => /bulbs?/, 'wedge' => /wedges?/, 'pod' => /pods?/,
      'container' => /containers?|tubs?/, 'bottle' => /bottles?/, 'box' => /box(?:es)?/, 'loaf' => /loaf|loaves/, 'block' => /blocks?/
    }.transform_values { /(?i:#{it.source})/ }.freeze
    UNITS = MEASURED.merge(COUNTS).merge(
      'dimension' => /(?i:inch(?:es)?|in\.|cm|mm|centimeters?|millimeters?)|"|″/,
      'temperature' => /(?i:degrees?)|°#{SP}*[CF]?|º/
    ).freeze
    UNIT = /(?<unit>#{UNITS.values.map(&:source).join('|')})(?![[:alpha:]])/
    COUNT_WORD = /(?<![[:alpha:]])(?:#{COUNTS.values.map(&:source).join('|')})(?![[:alpha:]])/
    QTY  = /(?<lo>#{NUM})(?:#{RANGE_JOIN}(?<hi>#{NUM}))?/
    MENTION = /#{QTY}(?:(?<hyphen>#{SP}*-#{SP}*)|#{SP}*)#{UNIT}?/
    # What a parenthetical may hold besides amounts and still be another
    # form of the line's amount: "(about 2 cups)", "(4 ounces/113 grams)",
    # "(120 g, divided)", divided marking a split of the same amount.
    RESTATING = %r{\A(?:about|approximately|or|divided|total|[/,;~]|#{SP})*\z}io
    # Words before a count that make it part of the amount ("…, about 4
    # heads"), and words that make it preparation ("cut into 8 wedges").
    AMOUNT_BEFORE = /(?:\babout|\bapproximately|\bor|\bplus|~)#{SP}*\z/io
    PREP_BEFORE   = /\b(?:in|into)#{SP}*\z/io
    SEARCH_LIMIT  = 20_000

    # leading: part of the line's amount rather than its preparation: before
    # the first comma outside parentheses, or restated or added after it
    # ("…, about 4 pounds", "…, or 1–2 anchovies", "…, plus 3 eggs"), and in
    # either case not "into 8 wedges".
    Mention = Data.define(:lo, :hi, :unit, :hyphen, :start, :stop, :paren, :before, :leading) do
      def value = hi ? [lo, hi] : lo
      def measured? = MEASURED.key?(unit)
      def count? = unit.nil? || COUNTS.key?(unit)
      def amount? = measured? || count?
      def key = [unit, value]
      def compatible?(other) = unit == other.unit || (count? && other.count? && (unit.nil? || other.unit.nil?))
      def matches?(other) = value == other.value && compatible?(other)
    end

    # Words that don't name the ingredient: units, sizes, prep, and
    # descriptors a rewrite may drop.
    STOPWORDS = %w[
      about all and any approximately as bag bunch bundle can chopped clove coarse coarsely cold container cube cup cut dash
      diced divided drained each ear envelope extra fillet fine finely for fresh freshly from good grated gram ground halved
      head heaping inch into jar kg knob large lb level link medium minced more needed optional organic other ounce package
      packed packet peeled piece pinch pint plus pound purpose quality quart room roughly rounded scant serving sharp shredded
      sliced slice small sprig stalk stick such taste tablespoon tbsp teaspoon temperature the thinly tsp virgin warm whole with
      heart rib stem strip leaf leave sheet bulb wedge pod tin tub bottle box loaf loave block
    ].to_set.freeze

    module_function

    def detection(expected_recipe, found)
      expected_recipe == found ? 1 : 0
    end

    def shape(html)
      Import::Markup.shape_problems(html.to_s).empty? ? 1 : 0
    end

    # Markup Format would strip: any tag outside its allowlist, any attribute.
    def markup_problems(html)
      problems = []
      Nokogiri::HTML5.fragment(html.to_s).css('*').each do |node|
        problems << "a #{node.name} tag" unless Import::Markup::TAGS.include?(node.name)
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

    # Every amount in the text, in order: its unit (a bare count takes the
    # count word that follows it, "2 large garlic cloves" being 2 cloves),
    # which parenthetical it sits in, and whether it leads the line.
    def mentions(text)
      text   = text.to_s.tr('⁄', '/')
      parens = text.to_enum(:scan, /\([^()]*\)/).map { Regexp.last_match.offset(0) }
      inside = ->(start, stop) { parens.index { |a, b| start > a && stop < b } }
      comma  = top_level_comma(text) || text.length
      build  = lambda do |lo, hi, unit, hyphen, start, stop|
        paren = inside.(start, stop)
        unit ||= count_unit_after(text, stop, paren && parens[paren].last) unless hyphen
        before  = text[0...start]
        leading = (start < comma || before.match?(AMOUNT_BEFORE)) && !before.match?(PREP_BEFORE)
        Mention.new(lo:, hi:, unit:, hyphen:, start:, stop:, paren:, before:, leading:)
      end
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
          found << build.(parts[1].to_i, nil, nil, false, start, split)
          found << build.(size, nil, unit, true, split, stop)
        else
          found << build.(lo, hi, unit, hyphen, start, stop)
        end
      end
    end

    def count_unit_after(text, from, limit)
      rest = text[from...(limit || text.length)].to_s
      rest = rest[0, rest =~ /[,;]|\bor\b|\bplus\b/ || rest.length]
      canonical_unit(rest.gsub(/\([^()]*\)/, ' ')[COUNT_WORD])
    end

    def top_level_comma(text)
      depth = 0
      text.each_char.with_index do |char, i|
        depth += 1 if char == '('
        depth -= 1 if char == ')' && depth.positive?
        return i if char == ',' && depth.zero?
      end
      nil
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
    # can" is one slot needing both 1 can and 14 oz; "2 tablespoons plus 1½
    # tsp" and "1 cup (2 T to coat the pan)" are two slots each. Sizes in
    # inches, temperatures and preparation counts are not amounts.
    def slots(line)
      spans   = line.to_s.tr('⁄', '/').to_enum(:scan, /\([^()]*\)/).map { Regexp.last_match.offset(0) }
      all     = mentions(line)
      groups  = all.select(&:paren).group_by(&:paren)
      kinds   = groups.to_h { |index, group| [index, paren_kind(line, spans[index], group)] }
      separate = groups.select { |index, _| kinds[index] == :own }.values.map { |group| alternatives(line, group) }
      outside = all.select { it.paren.nil? && it.amount? && (it.measured? || it.leading) }
      main    = outside.first
      return clean(separate) unless main

      follows = ->(mention) { line[main.stop...mention.start].to_s }
      size    = outside[1] if main.count? && outside[1]&.hyphen && follows.(outside[1]).match?(/\A#{SP}*\z/o)
      forms   = groups.select { |index, _| kinds[index] == :restated }.values
      sized   = forms.find { |g| main.count? && size.nil? && follows.(g.first).match?(/\A#{SP}*\(#{SP}*\z/o) && g.any?(&:measured?) }
      main_alternatives = sized ? alternatives(line, sized).map { [main, *it] } : [[main, *size]]
      restated = (forms - [sized]).flat_map { alternatives(line, it) }
      rest = outside.drop(size ? 2 : 1)
      linked, own = rest.partition { it.before.match?(/(?:about|or|approximately|~)#{SP}*\z/o) }
      clean([main_alternatives + restated + linked.map { [it] }, *own.map { [[it]] }, *separate])
    end

    # :restated when a parenthetical is nothing but the line's amount again,
    # :own when it carries a measured amount with anything else ("2 T to coat
    # the pan"), and :ignored for a note holding only a count ("(serves 4)").
    def paren_kind(line, span, group)
      inner = line[span.first...span.last].dup
      group.sort_by { -it.start }.each { |m| inner[(m.start - span.first)...(m.stop - span.first)] = ' ' }
      rest = inner[1...-1].gsub(COUNT_WORD, ' ')
      if group.any?(&:measured?)
        rest.match?(RESTATING) ? :restated : :own
      elsif (group.any?(&:unit) && rest.match?(RESTATING)) || inner.match?(/\A\(#{SP}*(?:about|approximately|or|from)\b/io)
        :restated
      else
        :ignored
      end
    end

    def clean(slots) = slots.map { |alts| alts.map { it.select(&:amount?) }.reject(&:empty?) }.reject(&:empty?)

    # The amounts in one parenthetical, split where it offers a choice:
    # "(15-ounce/425-gram)" is two alternatives, "(3 8-ounce packages)" one.
    def alternatives(line, group)
      group.slice_when { |a, b| line[a.stop...b.start].to_s.match?(%r{/|\bor\b}) }.to_a
    end

    # Of the amounts in the source ingredient lines, the share the output's
    # ingredient list carries on a line for the same ingredient, in a
    # compatible unit; each output amount satisfies one source amount. Which
    # line satisfies which amount is an assignment that satisfies the most,
    # then prefers lines naming the ingredient exactly and agreeing with the
    # line's restated forms, so it doesn't depend on the output's order. An
    # amount split across lines counts when two or three amounts of one
    # ingredient add up to it. On a matched line, an amount the source
    # doesn't give, or one that contradicts it, counts against the score.
    # Returns [score, notes, unmatched], or nil when the source lines carry no
    # amounts; unmatched is the number of output lines with a measured amount
    # for no source amount, reported beside the score rather than in it,
    # since the source may give those amounts in its method.
    def quantity_recall(source_lines, html)
      outputs = ingredient_lines(html).each_with_index.map { |line, index| { index:, line:, name: name(line), mentions: mentions(line).select(&:amount?), used: Set.new } }
      wanted  = source_lines.flat_map { |line| slots(line).map { { line:, name: name(line), alternatives: it } } }
      return if wanted.empty?

      wanted.each { |slot| slot[:related] = outputs.select { same_ingredient?(slot[:name], it[:name]) } }
      assign(wanted)
      wanted.select { it[:assigned] }.each { |slot| slot[:found] = slot[:assigned][:agreement].all? ? true : :contradicted }
      wanted.reject { it[:found] }.each { |slot| slot[:found] = take_sum(slot) }

      matched   = wanted.flat_map { it[:related] }.uniq { it[:index] }
      extras    = matched.flat_map { |out| out[:mentions].each_with_index.filter_map { |m, i| m if !out[:used].include?(i) && (m.measured? || m.leading) } }
      unmatched = outputs.reject { |out| matched.any? { it[:index] == out[:index] } }.select { |out| out[:mentions].any?(&:measured?) }
      notes = wanted.reject { it[:found] == true }.map do |slot|
        slot[:found] == :contradicted ? "contradicted: #{slot[:line].truncate(70)}" : "missing: #{slot[:line].truncate(70)}"
      end
      notes += extras.map { "not in the source: #{format_amount(it)}" }
      notes += unmatched.map { "no source amount for: #{it[:line].squish.truncate(70)}" }
      score = wanted.count { it[:found] == true }.fdiv(wanted.size + extras.size)
      [score.round(3), notes, unmatched.size]
    end

    # Each slot's options: a line for the same ingredient carrying a whole
    # alternative; the mentions it uses, which include the slot's other
    # forms on that line (a restated amount, a count beside a weight), so one
    # line's "1 t (5 ml)" can't serve two source lines; whether each of
    # those forms agrees with the source; and how far the line's name is
    # from the slot's.
    def options(slot)
      slot[:related].flat_map do |out|
        slot[:alternatives].filter_map do |alternative|
          taken = pick(out, alternative) or next
          agreement = []
          (slot[:alternatives] - [alternative]).flatten.each do |form|
            free  = out[:mentions].each_index.reject { |i| taken.include?(i) || (out[:mentions][i].count? && !out[:mentions][i].leading) }
            index = free.find { out[:mentions][it].matches?(form) } || free.find { out[:mentions][it].compatible?(form) } or next
            taken += [index]
            agreement << out[:mentions][index].matches?(form)
          end
          { out:, alternative:, uses: taken.map { [out[:index], it] }.to_set, agreement:,
            cost: (out[:name] ^ slot[:name]).size, fit: agreement.sum { it ? 1 : -1 } }
        end
      end.sort_by { [it[:cost], -it[:fit], it[:out][:index]] }
    end

    # Within each group of slots competing for the same amounts, the
    # assignment satisfying the most slots, then the closest names, then the
    # best agreement; an exhaustive search, bounded by SEARCH_LIMIT steps.
    def assign(wanted)
      wanted.each { it[:options] = options(it) }
      competing(wanted.select { it[:options].any? }).each do |group|
        search(group).each do |slot, option|
          slot[:assigned] = option
          option[:out][:used].merge(option[:uses].map(&:last))
        end
      end
    end

    def competing(slots)
      parent = slots.each_index.to_a
      root   = ->(i) { parent[i] == i ? i : (parent[i] = root.(parent[i])) }
      owner  = {}
      slots.each_with_index do |slot, i|
        slot[:options].flat_map { it[:uses].to_a }.uniq.each do |use|
          owner.key?(use) ? parent[root.(i)] = root.(owner[use]) : owner[use] = i
        end
      end
      slots.each_index.group_by { root.(it) }.values.map { |ids| ids.map { slots[it] } }
    end

    def search(group)
      order = group.sort_by { it[:options].size }
      best  = { score: [-1, 0, 0], picks: [] }
      steps = 0
      walk = lambda do |i, taken, picks, count, cost, fit|
        steps += 1
        return if steps > SEARCH_LIMIT || count + (order.size - i) < best[:score][0]
        if i == order.size
          best = { score: [count, -cost, fit], picks: picks.dup } if ([count, -cost, fit] <=> best[:score]).positive?
          return
        end
        order[i][:options].each do |option|
          next if option[:uses].intersect?(taken)
          picks << [order[i], option]
          walk.(i + 1, taken | option[:uses], picks, count + 1, cost + option[:cost], fit + option[:fit])
          picks.pop
        end
        walk.(i + 1, taken, picks, count, cost, fit)
      end
      walk.(0, Set.new, [], 0, 0, 0)
      best[:picks]
    end

    def pick(out, alternative)
      alternative.each_with_object([]) do |form, picks|
        free  = out[:mentions].each_index.reject { out[:used].include?(it) || picks.include?(it) }
        index = free.find { out[:mentions][it].key == form.key } || free.find { out[:mentions][it].matches?(form) } or return
        picks << index
      end
    end

    # Two or three amounts, on lines that name one ingredient between them,
    # adding up to a single source amount; their restated forms ("1 c (120 g)"
    # twice for "2 cups (240 g)") are reconciled the same way.
    def take_sum(slot)
      slot[:alternatives].select { it.size == 1 && it.first.hi.nil? }.each do |(form)|
        pool = slot[:related].flat_map { |out| out[:mentions].each_index.filter_map { |i| [out, i] if !out[:used].include?(i) && out[:mentions][i].hi.nil? && out[:mentions][i].compatible?(form) } }
        [2, 3].each do |n|
          combo = pool.combination(n).find do |parts|
            parts.sum { |out, i| out[:mentions][i].lo } == form.lo &&
              parts.map(&:first).combination(2).all? { |a, b| a.equal?(b) || same_ingredient?(a[:name], b[:name]) }
          end
          next unless combo
          combo.each { |out, i| out[:used] << i }
          return reconcile(slot, form, combo)
        end
      end
      nil
    end

    def reconcile(slot, form, combo)
      lines = combo.map(&:first).uniq { it[:index] }
      others = (slot[:alternatives].flatten - [form]).select { it.measured? && it.hi.nil? && it.unit != form.unit }
      verdict = true
      others.uniq(&:unit).each do |other|
        found = lines.map { |out| out[:mentions].each_index.find { |i| !out[:used].include?(i) && out[:mentions][i].unit == other.unit && out[:mentions][i].hi.nil? }&.then { [out, it] } }
        next unless found.all?
        found.each { |out, i| out[:used] << i }
        verdict = :contradicted unless found.sum { |out, i| out[:mentions][i].lo } == other.lo
      end
      verdict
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
