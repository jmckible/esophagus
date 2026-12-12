# Builds _fixtures/pages/<id>.html, each case's body cleaned by Import::Page
# as production stores it, and <id>.json beside it with the source
# ingredient lines quantity_recall counts against. Raw bodies are cached in
# _fixtures/raw/; a case whose raw body is missing is fetched with
# Import::Fetch (a browser check or any other refusal is left as an error,
# never worked around).
#
#   bin/rails runner .claude/hillclimb/import/harness/fixtures.rb [--cases id,id]
require 'optparse'
require_relative 'cases'

module ImportEval
  module Fixtures
    ROOT  = File.expand_path('../_fixtures', __dir__)
    RAW   = File.join(ROOT, 'raw')
    PAGES = File.join(ROOT, 'pages')
    PAYWALL = 'Subscribe to keep reading this recipe. Already a subscriber? Sign in.'

    module_function

    def build(kase)
      raw = raw_body(kase[:id]) || fetch(kase)
      body, constructed = kase[:body].in?(%w[fetch curl]) ? [raw, nil] : send(kase[:body], raw)
      page = Import::Page.new(body, url: kase[:url])
      html = page.html
      File.write File.join(PAGES, "#{kase[:id]}.html"), html

      lines, from = source_ingredients(kase, raw, page)
      excluded = Array(kase[:not_ingredients])
      missing  = excluded - lines
      raise "#{kase[:id]}: not_ingredients #{missing.inspect} aren't source lines" if missing.any?
      lines -= excluded
      reread = Import::Page.new(html, url: kase[:url])
      meta = {
        id: kase[:id], url: kase[:url], via: raw_meta(kase[:id])['via'], constructed:,
        raw_bytes: raw.bytesize, html_bytes: html.bytesize, block: !reread.recipe_data.nil?,
        text_chars: %i[page article data].to_h { [it, reread.text(it).length] },
        ingredients_from: from, source_ingredients: lines, not_ingredients: excluded
      }
      File.write File.join(PAGES, "#{kase[:id]}.json"), JSON.pretty_generate(meta)
      meta
    end

    def fetch(kase)
      body, final_url = Import::Fetch.call(kase[:link] || kase[:url])
      File.write File.join(RAW, "#{kase[:id]}.html"), body
      File.write File.join(RAW, "#{kase[:id]}.json"), JSON.pretty_generate(via: "Import::Fetch.call, #{Time.current.iso8601}", fetched_at: Time.current.iso8601, final_url:, bytes: body.bytesize)
      warn "  #{kase[:id]}: fetched; final URL #{final_url}" if final_url != kase[:url]
      body
    end

    def raw_body(id)
      path = File.join(RAW, "#{id}.html")
      File.read(path) if File.exist?(path)
    end

    def raw_meta(id)
      path = File.join(RAW, "#{id}.json")
      File.exist?(path) ? JSON.parse(File.read(path)) : {}
    end

    # [lines, where they came from]
    def source_ingredients(kase, raw, page)
      case kase[:ingredients]
      when 'block'          then [block_lines(page), 'recipe block']
      when 'original_block' then [block_lines(Import::Page.new(raw, url: kase[:url])), 'recipe block before it was edited (matches the page text)']
      when 'jetpack'        then [jetpack_lines(raw), 'the page recipe card (Jetpack microdata)']
      when Array            then [anchored_lines(page.text(:page), *kase[:ingredients]), 'page text between two anchor lines']
      else [[], nil]
      end
    end

    def block_lines(page)
      Array(page.recipe_data&.dig('recipeIngredient')).map { Nokogiri::HTML5.fragment(it.to_s).text.squish }.compact_blank
    end

    def jetpack_lines(raw)
      Nokogiri::HTML5(raw).css('.jetpack-recipe-ingredient, [itemprop="recipeIngredient"]').map { it.text.squish }.compact_blank.uniq
    end

    def anchored_lines(text, first, last)
      lines = text.lines.map { it.strip.sub(/\A(?:-|\d+\.)\s+/, '') }
      from  = lines.index { it.include?(first) } or raise "anchor #{first.inspect} not in page text"
      to    = lines[from..].index { it.include?(last) } or raise "anchor #{last.inspect} not after #{first.inspect}"
      lines[from..(from + to)].compact_blank
    end

    # A real NYT page with three values in its recipe block changed, so the
    # block disagrees with the text readers see.
    def disagreeing_block(raw)
      doc = Nokogiri::HTML5(raw)
      edits = {
        '3 medium carrots, peeled and sliced' => '2 medium carrots, peeled and sliced',
        '1 cup pearl barley'                  => '1½ cups pearl barley',
        'cook until barley is very tender, 20 to 30 minutes' => 'cook until barley is very tender, 40 to 50 minutes'
      }
      done = []
      doc.css('script[type="application/ld+json"]').each do |script|
        json = script.text
        edits.each { |from, to| (json = json.sub(from, to)) && done << from if json.include?(from) }
        script.content = json
      end
      raise "block edits not all applied: #{(edits.keys - done).inspect}" unless done.uniq.size == edits.size
      [doc.to_html, "recipe block edited: #{edits.map { |from, to| "#{from} -> #{to}" }.join('; ')}"]
    end

    # The real frittata page with the same site's next article appended
    # inside main, as infinite scroll appends it in a browser.
    def next_article(raw)
      norcina = raw_body('_pbs-norcina') or raise '_fixtures/raw/_pbs-norcina.html is missing'
      article = norcina[%r{<article\b.*?</article>}m] or raise 'no article in the Pasta alla Norcina page'
      at = raw.index('</article>') or raise 'no article in the frittata page'
      at += '</article>'.length
      [raw.dup.insert(at, article), "the same site's Pasta alla Norcina article appended after the frittata article"]
    end

    # The real Bing Bread page as a video page would read: its recipe block,
    # ingredient list and steps removed, its headnote kept, and a pointer to
    # a video where the recipe was.
    def video_only(raw)
      doc = Nokogiri::HTML5(raw)
      doc.css('script[type="application/ld+json"]').each(&:remove)
      lists = doc.css('[data-testid="IngredientList"]')
      steps = doc.css('[data-testid="InstructionsWrapper"]')
      raise 'no ingredient list or steps to remove' if lists.empty? || steps.empty?
      steps.first.add_previous_sibling(Nokogiri::HTML5.fragment('<p>Watch the video to see how it comes together.</p>'))
      (lists.to_a + steps.to_a).each(&:remove)
      doc.css('h2').select { it.text.squish.match?(/\A(?:Ingredients|Preparation|Recipe notes)\z/i) }.each(&:remove)
      [doc.to_html, 'recipe block, ingredient list and steps removed; a pointer to a video in their place']
    end

    # The real Bon Appétit page cut after step 1, its recipe block and notes
    # removed, and a subscribe prompt where the rest was.
    def paywall_cut(raw)
      doc = Nokogiri::HTML5(raw)
      doc.css('script[type="application/ld+json"]').each(&:remove)
      step = doc.css('h4').find { it.text.squish == 'Step 2' } or raise 'no Step 2 heading'
      wrapper = step.ancestors.find { it['data-testid'] == 'InstructionsWrapper' } or raise 'no instructions wrapper'
      cut = step.ancestors.find { it.name == 'li' } || step
      node = cut
      while node && node != wrapper
        node.xpath('following-sibling::node()').each(&:remove)
        parent = node.parent
        node.remove if node == cut
        node = parent
      end
      wrapper.add_child(Nokogiri::HTML5.fragment("<p>#{PAYWALL}</p>"))
      doc.css('h2').select { it.text.squish == 'Recipe notes' }.each { it.parent.remove }
      [doc.to_html, 'cut after step 1 with a subscribe prompt; recipe block and recipe notes removed']
    end
  end
end

if $PROGRAM_NAME == __FILE__ || $PROGRAM_NAME.end_with?('rails')
  ids = nil
  OptionParser.new { |o| o.on('--cases IDS') { |v| ids = v.split(',') } }.parse!(ARGV.reject { it == '--' })
  FileUtils.mkdir_p [ImportEval::Fixtures::RAW, ImportEval::Fixtures::PAGES]
  cases = ImportEval::CASES.select { ids.nil? || ids.include?(it[:id]) }
  # The gate hashes every stored page, so one left from a renamed case would count.
  if ids.nil?
    ids_now = ImportEval::CASES.map { it[:id] }
    stale   = Dir[File.join(ImportEval::Fixtures::PAGES, '*')].reject { |path| ids_now.include?(File.basename(path, '.*')) }
    stale.each { puts "removed #{File.basename(it)}: no case by that name" }
    FileUtils.rm_f(stale)
  end
  cases.each do |kase|
    meta = ImportEval::Fixtures.build(kase)
    lines = meta[:source_ingredients]
    printf "%-28s %-6s html=%7d text=%6d/%6d/%6d block=%-5s ingr=%2d %s\n", kase[:id], kase[:kind], meta[:html_bytes],
      *meta[:text_chars].values, meta[:block], lines.size, ([lines.first, lines.last].compact.uniq.join(' … ')[0, 90] if lines.any?)
  rescue Import::Error => e
    puts "#{kase[:id]}: not stored: #{e.message}"
  end
end
