# One fetched or pasted page, read without the network: the body cleaned for
# storage, the schema.org Recipe block, and the text the model reads.
class Import::Page

  BLOCK      = %w[address article aside blockquote dd details div dl dt figcaption figure footer form header hr main nav p pre section summary table tbody tfoot thead].freeze
  CONTAINERS = 'div, section, td'
  DROPPED    = 'button, datalist, embed, iframe, input, noscript, object, output, select, style, svg, template, textarea'
  FIELDS     = %w[name description recipeYield prepTime cookTime totalTime recipeIngredient recipeInstructions].freeze
  HEADINGS   = %w[h1 h2 h3 h4 h5 h6].freeze
  MARKER     = /\A\u0001*(?:-|\d+\.)\z/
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
    candidate = image_from(recipe_node&.dig('image')) || document.at_css('meta[property="og:image"], meta[name="og:image"]')&.[]('content')
    absolute(candidate)
  end

  def recipe_data
    return if pasted? || recipe_node.nil?
    data = recipe_node.slice(*FIELDS).compact_blank
    data['recipeInstructions'] = steps(data['recipeInstructions']) if data['recipeInstructions']
    data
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

  def absolute(candidate)
    return if candidate.blank?
    uri = URI.join(url.to_s, candidate.to_s.strip)
    uri.to_s if uri.is_a?(URI::HTTP)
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

  def data_text
    data  = recipe_data
    facts = [("Yield: #{Array(data['recipeYield']).join(', ')}" if data['recipeYield'])]
    %w[prepTime cookTime totalTime].each { facts << "#{it.delete_suffix('Time').capitalize} time: #{data[it]}" if data[it] }
    lines = ["# #{data['name']}", data['description'], facts.compact.join("\n")]
    lines << "## Ingredients\n#{Array(data['recipeIngredient']).map { "- #{it}" }.join("\n")}" if data['recipeIngredient']
    lines << "## Instructions\n#{step_lines(data['recipeInstructions']).join("\n")}" if data['recipeInstructions']
    lines.compact_blank.map { strip_tags(it) }.join("\n\n")
  end

  # The container with the most text of its own, not counting nested containers.
  def densest_block
    document.css(CONTAINERS).max_by { |node| node.children.reject { it.element? && it.matches?(CONTAINERS) }.sum { it.text.squish.length } } || document.root
  end

  def document
    @document ||= Nokogiri::HTML5(@body, max_tree_depth: -1).tap do |doc|
      doc.css('script').each { it.remove unless it['type'].to_s.strip.casecmp?('application/ld+json') }
      doc.css(DROPPED).each(&:remove)
      doc.xpath('//comment()').each(&:remove)
    end
  end

  def image_from(image)
    case image
    when String then image
    when Array  then image_from(image.first)
    when Hash   then image['url'] || image['contentUrl']
    end
  end

  def pasted? = source == 'text'

  def recipe_node
    return @recipe_node if defined?(@recipe_node)
    @recipe_node = document.css('script[type]').flat_map { script_blocks(it).to_a }.find { recipe?(it) }
  end

  def recipe?(node)
    Array(node['@type']).any? { RECIPE.match?(it.to_s) }
  end

  def render(node)
    out = +''
    walk(node, out, [])
    # A paragraph inside a list item breaks the line after its marker: rejoin them.
    lines = out.split("\n").map { it.strip.squeeze(' ') }.each_with_object([]) do |line, kept|
      if kept.last&.match?(MARKER)
        kept[-1] = "#{kept.last} #{line}" if line.present?
      else
        kept << line
      end
    end
    lines.join("\n").tr("\u0001", ' ').gsub(/\n{3,}/, "\n\n").strip
  end

  def script_blocks(script)
    return unless script['type'].strip.casecmp?('application/ld+json')
    blocks_in(JSON.parse(script.text))
  rescue JSON::ParserError
    nil
  end

  def step_lines(steps, depth = 0)
    Array(steps).flat_map.with_index(1) do |step, index|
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

  def strip_tags(string)
    Nokogiri::HTML5.fragment(string.to_s).text
  end

  def utf8(body)
    string = body.to_s
    string = string.dup.force_encoding('UTF-8') if string.encoding == Encoding::BINARY
    string = string.encode('UTF-8', invalid: :replace, undef: :replace, replace: '') unless string.encoding == Encoding::UTF_8
    string.scrub('')
  end

  # Writes text with paragraph breaks, headings as #, and list items with
  # their markers. Leading "\u0001"s are indentation that survives the strip.
  def walk(node, out, lists)
    node.children.each do |child|
      next out << child.text.gsub(/[[:space:]]+/, ' ') if child.text?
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
        list   = lists.last || { ordered: false }
        marker = list[:ordered] ? "#{list[:index] += 1}." : '-'
        out << "\n#{"\u0001\u0001" * [lists.size - 1, 0].max}#{marker} "
        walk(child, out, lists)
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

end
