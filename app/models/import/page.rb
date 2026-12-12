# One fetched or pasted page, read without the network: the body cleaned for
# storage, the schema.org Recipe block, and the text the model reads.
#
# Everything is read from the cleaned document, and cleaning a cleaned
# document changes nothing, so a stored body re-parsed on retry gives the
# same answers as the page it came from.
class Import::Page

  ATTRIBUTES = { 'meta' => %w[content property], 'ol' => %w[start], 'script' => %w[type] }.freeze
  BLOCK      = %w[address article aside blockquote dd details div dl dt figcaption figure footer header hr main nav p pre section summary table tbody tfoot thead].freeze
  CONTAINERS = 'div, section, td'
  DROPPED    = %w[applet area audio base canvas datalist embed frame frameset iframe img input link map math noscript object optgroup option output param picture select source style svg template textarea track video].to_set.freeze
  FIELDS     = %w[name description recipeYield prepTime cookTime totalTime recipeIngredient recipeInstructions].freeze
  HEADINGS   = %w[h1 h2 h3 h4 h5 h6].freeze
  HIDDEN     = [%w[display none], %w[visibility hidden]].freeze
  IMAGE_META = %w[og:image].freeze
  KEPT       = %w[
    a abbr article aside b blockquote body br caption cite code dd del details dfn div dl dt em figcaption figure footer
    h1 h2 h3 h4 h5 h6 head header hr html i ins kbd li main mark meta nav ol p pre q s samp script section small span
    strong sub summary sup table tbody td tfoot th thead time title tr u ul var wbr
  ].to_set.freeze
  RECIPE     = %r{\A(?:https?://schema\.org/|schema:)?Recipe\z}
  SKIPPED    = %w[head script title].to_set.freeze
  STEP       = %w[@type itemListElement name text].freeze

  attr_reader :source, :url

  def initialize(body, url:, source: 'fetch')
    @body   = utf8(body)
    @source = source.to_s
    @url    = url
  end

  def html
    @html ||= pasted? ? @body : document.to_html
  end

  def image_url
    return if pasted?
    image_from(recipe_node&.dig('image')) || document.at_css('meta[property="og:image"]')&.[]('content')
  end

  def recipe_data
    return if pasted? || recipe_node.nil?
    recipe_node.slice(*FIELDS)
  end

  # :page is the whole document, :article the article or main subtree (else
  # the densest block), :data the recipe block alone (else :page).
  def text(variant = :page)
    return @body if pasted?
    case variant.to_sym
    when :page    then render(document.at('body') || document.root)
    when :article then render(article)
    when :data    then recipe_data ? data_text : text(:page)
    else raise ArgumentError, "Unknown text variant #{variant.inspect}"
    end
  end

  private

  # An absolute http(s) URL, a relative one resolved against an http(s) page
  # URL, or nil.
  def absolute(candidate)
    return if candidate.blank?
    uri = URI.parse(candidate.to_s.strip)
    if uri.relative?
      base = URI.parse(url.to_s)
      return unless base.is_a?(URI::HTTP)
      uri = base.merge(uri)
    end
    uri.to_s if uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::Error
    nil
  end

  def article
    document.css('article, main').max_by { it.text.squish.length } || densest_block
  end

  def blocks_in(node)
    case node
    when Array then node.flat_map { blocks_in(it) }
    when Hash  then node.key?('@graph') ? blocks_in(node['@graph']) : [node]
    else []
    end
  end

  # Rebuilds the document from an allowlist: hidden and editable content
  # goes first, then anything that isn't structure or text, then every
  # attribute that doesn't carry meaning. Unknown elements give up their
  # tags but keep their text.
  def clean(doc)
    doc.xpath('//comment() | //processing-instruction()').each(&:remove)
    doc.xpath('//*').each do |node|
      if hidden?(node) || DROPPED.include?(node.name)
        node.remove
      elsif node.name == 'script'
        keep_recipes(node)
      elsif node.name == 'meta'
        keep_image_meta(node)
      elsif KEPT.include?(node.name)
        allowed = ATTRIBUTES.fetch(node.name, [])
        node.attribute_nodes.each { it.remove unless allowed.include?(it.name) }
      else
        node.replace(node.children)
      end
    end
    doc
  end

  def data_text
    data  = recipe_data
    facts = [("Yield: #{Array.wrap(data['recipeYield']).join(', ')}" if data['recipeYield'])]
    %w[prepTime cookTime totalTime].each { facts << "#{it.delete_suffix('Time').capitalize} time: #{data[it]}" if data[it] }
    lines = ["# #{data['name']}", data['description'], facts.compact.join("\n")]
    lines << "## Ingredients\n#{Array.wrap(data['recipeIngredient']).map { "- #{it}" }.join("\n")}" if data['recipeIngredient']
    lines << "## Instructions\n#{step_lines(data['recipeInstructions']).join("\n")}" if data['recipeInstructions']
    lines.compact_blank.map { strip_tags(it) }.join("\n\n")
  end

  # The container with the most text of its own, not counting nested containers.
  def densest_block
    document.css(CONTAINERS).max_by { |node| node.children.reject { it.element? && it.matches?(CONTAINERS) }.sum { it.text.squish.length } } || document.root
  end

  def document
    @document ||= clean(parse { Nokogiri::HTML5(@body) })
  end

  def hidden?(node)
    node.key?('hidden') || node['aria-hidden'].to_s.strip.casecmp?('true') || style_hides?(node['style']) ||
      (node.key?('contenteditable') && !node['contenteditable'].to_s.strip.casecmp?('false'))
  end

  def image_from(image)
    case image
    when String then image
    when Array  then image_from(image.first)
    when Hash   then image['url'] || image['contentUrl']
    end
  end

  # og:image survives only as an absolute http(s) URL, resolved against the page.
  def keep_image_meta(meta)
    image = absolute(meta['content']) if IMAGE_META.include?(meta['property'] || meta['name'])
    return meta.remove unless image
    meta.attribute_nodes.each(&:remove)
    meta['property'] = 'og:image'
    meta['content']  = image
  end

  # Keeps a JSON-LD block only for its Recipe nodes, each rebuilt from the
  # fields recipe_data reads plus an absolute image. Every <, > and & is
  # escaped, since a literal "<!--<script" in a string would otherwise put
  # the tokenizer into a state where the rest of the stored page vanishes.
  def keep_recipes(script)
    recipes = script_blocks(script).to_a.select { recipe?(it) }.map { rebuilt(it) }
    return script.remove if recipes.empty?
    script.attribute_nodes.each(&:remove)
    script['type'] = 'application/ld+json'
    json = JSON.generate(recipes.one? ? recipes.first : recipes, script_safe: true)
    script.content = json.gsub(/[<>&]/) { format('\\u%04x', it.ord) }
  end

  # Nokogiri's tree-depth and attribute limits raise ArgumentError; they are
  # what keeps the recursive walk below inside the Ruby stack.
  def parse
    yield
  rescue ArgumentError => e
    raise Import::Error, "The page couldn't be read: #{e.message.downcase.delete_suffix('.')}."
  end

  def pasted? = source == 'text'

  # A string reduced to plain text: tags and their attributes gone, entities
  # decoded, whitespace squished. Anything left that would read as markup
  # again ("<b" or "&amp" spelled out in the text) is split with a space, so
  # cleaning a cleaned block changes nothing.
  def plain(value)
    case value
    when String then strip_tags(value).squish.gsub(/<(?=[a-zA-Z!\/?])/, '< ').gsub(/&(?=[#a-zA-Z])/, '& ')
    when Array  then value.map { plain(it) }.compact_blank
    when Hash   then value.transform_values { plain(it) }.compact_blank
    else value
    end
  end

  # The fields recipe_data reads, in plain text, plus the one image URL kept.
  def rebuilt(recipe)
    data = plain(recipe.slice(*FIELDS)).compact_blank
    data['recipeInstructions'] = steps(data['recipeInstructions']) if data['recipeInstructions']
    image = absolute(image_from(recipe['image']))
    { '@type' => 'Recipe', **data, 'image' => image }.compact
  end

  def recipe?(node)
    Array(node['@type']).any? { RECIPE.match?(it.to_s) }
  end

  def recipe_node
    return @recipe_node if defined?(@recipe_node)
    @recipe_node = document.css('script[type]').flat_map { script_blocks(it).to_a }.find { recipe?(it) }
  end

  def render(node)
    out = +''
    walk(node, out, [])
    out.split("\n").map { it.strip.squeeze(' ') }.join("\n").tr("\u0001", ' ').gsub(/\n{3,}/, "\n\n").strip
  end

  def script_blocks(script)
    return unless script['type'].to_s.strip.casecmp?('application/ld+json')
    blocks_in(JSON.parse(script.text))
  rescue JSON::ParserError
    nil
  end

  def step_lines(steps, depth = 0)
    Array.wrap(steps).flat_map.with_index(1) do |step, index|
      indent = '  ' * depth
      case step
      when String then ["#{indent}#{index}. #{step}"]
      when Hash
        if step['itemListElement']
          ["#{indent}#{step['name']}".presence, *step_lines(step['itemListElement'], depth + (step['name'] ? 1 : 0))].compact
        else
          ["#{indent}#{index}. #{step['text'] || step['name']}"]
        end
      else []
      end
    end
  end

  def steps(instructions)
    case instructions
    when Array  then instructions.map { steps(it) }
    when Hash   then instructions.slice(*STEP).transform_values { steps(it) }
    else instructions
    end
  end

  # Inline CSS that hides the element, read declaration by declaration with
  # comments, case, spacing and !important set aside.
  def style_hides?(style)
    style.to_s.gsub(%r{/\*.*?(?:\*/|\z)}m, '').split(';').any? do |declaration|
      property, value = declaration.split(':', 2).map { it.to_s.downcase.gsub(/\s+/, ' ').strip }
      HIDDEN.include?([property, value.to_s.sub(/!\s*important\z/, '').strip])
    end
  end

  def strip_tags(string)
    Nokogiri::HTML5.fragment(string.to_s).text
  rescue ArgumentError
    string.to_s.gsub(/<[^>]*>/, '')
  end

  def utf8(body)
    string = body.to_s
    string = string.dup.force_encoding('UTF-8') if string.encoding == Encoding::BINARY
    string = string.encode('UTF-8', invalid: :replace, undef: :replace, replace: '') unless string.encoding == Encoding::UTF_8
    string.scrub('')
  end

  # Writes text with paragraph breaks, headings as #, and list items with
  # their markers. "\u0001" is indentation that survives the line strip.
  def walk(node, out, lists)
    node.children.each do |child|
      next out << child.text.delete("\u0001").gsub(/[[:space:]]+/, ' ') if child.text?
      next unless child.element? && SKIPPED.exclude?(child.name)
      gap = lists.any? ? "\n" : "\n\n"
      case child.name
      when 'br'
        out << "\n"
      when *HEADINGS
        out << "\n\n#{'#' * child.name[1].to_i} "
        walk(child, out, lists)
        out << "\n\n"
      when 'ul', 'ol'
        out << "\n" if lists.empty?
        walk(child, out, lists + [{ ordered: child.name == 'ol', index: (child['start'] || 1).to_i - 1 }])
        out << "\n\n" if lists.empty?
      when 'li'
        write_item(child, out, lists)
      when 'tr'
        out << "\n"
        walk(child, out, lists)
        out << "\n"
      when 'td', 'th'
        out << ' '
        walk(child, out, lists)
        out << ' '
      when *BLOCK
        out << gap
        walk(child, out, lists)
        out << gap
      else
        walk(child, out, lists)
      end
    end
  end

  # An item is written into its own buffer so its marker joins its own text,
  # never the text after the list, and an item with no text is left out.
  def write_item(item, out, lists)
    text = +''
    walk(item, text, lists)
    text = text.sub(/\A[[:space:]]+/, '').gsub(/\n[[:space:]]*\n/, "\n")
    return if text.strip.delete("\u0001").empty?
    text = "\n#{text}" if text.start_with?("\u0001")
    list   = lists.last || { ordered: false }
    marker = list[:ordered] ? "#{list[:index] += 1}." : '-'
    out << "\n#{"\u0001\u0001" * [lists.size - 1, 0].max}#{marker} #{text}"
  end

end
