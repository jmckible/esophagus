# The house markup (docs/recipe-format.md) as Ruby checks it: what sanitize
# keeps of an instructions field, and what keeps it from the house shape. The
# eval grades with these, apart from Import::Format's prompt.
class Import::Markup

  # Unwrapped without a space at their edges; any other tag gets one.
  INLINE = %w[a abbr b bdi bdo cite data dfn em font i kbd mark q s samp small span sub sup time tt u var wbr].freeze

  TAGS = %w[h2 ul ol li strong code p].freeze

  # Only the house tags, no attributes, and no whitespace between blocks.
  def self.sanitize(html)
    raw = Nokogiri::HTML5.fragment(html.to_s)
    # The sanitizer unwraps tags it doesn't allow, which would leave a script's text behind
    raw.css('script, style, template').each(&:remove)
    # Unwrapping a break or a block would run its text into the next: "1<br>2 eggs" into "12 eggs"
    raw.css('br').each { it.replace(Nokogiri::XML::Text.new(' ', raw.document)) }
    raw.css('*').each do |node|
      next if TAGS.include?(node.name) || INLINE.include?(node.name)
      node.add_previous_sibling(Nokogiri::XML::Text.new(' ', raw.document))
      node.add_next_sibling(Nokogiri::XML::Text.new(' ', raw.document))
    end
    clean = Rails::HTML5::SafeListSanitizer.new.sanitize(raw.to_html, tags: TAGS, attributes: [])
    fragment = Nokogiri::HTML5.fragment(clean)
    fragment.xpath('.//text()').each do |text|
      if text.content.blank? && between_blocks?(text)
        text.remove
      else
        # Unicode-wide, so a no-break space can't hide a chip from recipe_timed?
        text.content = text.content.gsub(/[[:space:]]+/, ' ')
      end
    end
    fragment.css('li, p, h2').each do |block|
      block.children.first.content = block.children.first.content.sub(/\A[[:space:]]+/, '') if block.children.first&.text?
      block.children.last.content  = block.children.last.content.sub(/[[:space:]]+\z/, '')  if block.children.last&.text?
    end
    fragment.to_html
  end

  # What keeps the HTML from being the house shape, as phrases; empty when it
  # is. Whitespace between elements is ignored, so raw model output and
  # sanitized HTML can both be checked.
  def self.shape_problems(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    top      = significant(fragment.children)
    problems = []
    problems << 'text outside any element' if top.any?(&:text?)

    elements  = top.select(&:element?)
    signature = elements.map { signature_for(it) }.join
    unless signature.match?(/\AIuDop*(?:Np+)?\z/)
      problems << 'no Ingredients heading' unless signature.include?('I')
      problems << 'no Directions heading' unless signature.include?('D')
      problems << 'the ingredients are not one list' unless signature.count('u') == 1
      problems << (signature.count('o').zero? ? 'no numbered directions' : 'more than one numbered list') unless signature.count('o') == 1
      problems << 'an element the format has no place for' if signature.include?('x')
      problems << 'the parts are out of order: Ingredients, its list, Directions, its numbered list, then paragraphs and Notes' if problems.empty?
    end

    ingredients = elements.find { it.name == 'ul' }
    steps       = elements.find { it.name == 'ol' }
    if ingredients
      problems << 'a numbered list inside the ingredients' if ingredients.css('ol').any?
      problems << 'ingredient groups nested more than one deep' if ingredients.css('ul ul').any?
      problems << 'an ingredient group without a bold name' if ingredients.css('ul').any? { !named_group?(it) }
    end
    problems << 'a list inside a step' if steps&.css('ul, ol')&.any?
    problems << 'a step numbered by hand' if steps && significant(steps.children).any? { numbered_by_hand?(it) }
    fragment.css('ul, ol').each do |list|
      problems << 'something other than an item in a list' if significant(list.children).any? { !(it.element? && it.name == 'li') }
    end
    problems.concat(chip_problems(fragment, steps))
    fragment.css('*').each { problems << "an empty #{it.name}" if it.text.blank? }
    problems.uniq
  end

  def self.between_blocks?(text)
    text.parent.fragment? || %w[ul ol].include?(text.parent.name) ||
      [text.previous_sibling, text.next_sibling].any? { it&.element? && %w[ul ol].include?(it.name) }
  end

  # Every chip opens a step of the directions, reads under the timeline's
  # grammar, and has the step's text after it; an offset needs a timed step
  # before it to be an offset from.
  def self.chip_problems(fragment, steps)
    problems = []
    timed    = false
    fragment.css('code').each do |code|
      step = code.parent if code.parent.name == 'li' && code.parent.parent == steps
      next problems << 'a timing chip that is not at the opening of a step' unless step && significant(step.children).first == code

      chip = TimingChip.parse(code.text)
      next problems << "a timing chip the timeline can't read (#{code.text.squish})" unless chip
      problems << 'an offset chip before any timed step' if chip.kind == :offset && !timed
      timed ||= chip.kind != :offset
      problems << 'a step that is only a timing chip' if step.children.reject { it == code }.sum('', &:text).blank?
    end
    problems
  end

  # A nested list's item opens with the group's name in bold.
  def self.named_group?(list)
    first = significant(list.parent.children).first
    list.parent.name == 'li' && first&.element? && first.name == 'strong'
  end

  # Text after any opening chip starts "1." or "1)", which the list's own
  # number would double. An amount ("2 T butter") or a decimal ("1.5 c") isn't.
  def self.numbered_by_hand?(step)
    nodes = significant(step.children)
    nodes = nodes.drop(1) if nodes.first&.element? && nodes.first.name == 'code'
    nodes.sum('', &:text).match?(/\A#{TimingChip::SPACE}*\d+[.)]#{TimingChip::SPACE}/o)
  end

  def self.signature_for(element)
    case element.name
    when 'h2'
      { 'ingredients' => 'I', 'directions' => 'D', 'notes' => 'N' }.fetch(element.text.squish.downcase, 'x')
    when 'ul' then 'u'
    when 'ol' then 'o'
    when 'p'  then 'p'
    else 'x'
    end
  end

  def self.significant(nodes)
    nodes.reject { it.comment? || (it.text? && it.content.blank?) }
  end

  private_class_method :between_blocks?, :chip_problems, :named_group?, :numbered_by_hand?, :signature_for, :significant

end
