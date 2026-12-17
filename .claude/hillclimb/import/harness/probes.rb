require 'digest'

# A fixed corpus the grader's behaviour is fingerprinted on: what
# Import::Markup (sanitize, shape_problems), the chip grammar and this
# harness's own markup check say about these probes, and what
# Import::Format's result says of canned replies (fed through the runner's
# ClaudeStub, so no model is called). The gate hashes
# Import::Markup whole; this is a second line, catching a behaviour change
# from anything those checks call, and two runs whose fingerprints differ
# aren't compared.
module ImportEval
  module Probes
    HOUSE = '<h2>Ingredients</h2><ul><li><strong>Dough</strong><ul><li>250 g flour</li><li>5 g salt</li></ul></li><li><strong>Finish</strong><ul><li>1 T oil</li></ul></li></ul>' \
            '<h2>Directions</h2><ol><li><code>15 min</code> <strong>Dough:</strong> mix 250 g flour, 5 g salt.</li><li><code>+5 min</code> Turn.</li><li>Oil the pan with 1 T oil.</li></ol>' \
            '<p>Serves 4.</p><h2>Notes</h2><p>Keeps 2 days.</p>'

    HTML = [
      HOUSE,
      HOUSE.gsub('</li>', "</li>\n").gsub('<ol>', "<ol>\n  "),
      HOUSE.sub('<h2>Ingredients</h2>', ''),
      HOUSE.sub('<h2>Directions</h2>', '<h3>Directions</h3>'),
      HOUSE.sub('<ol>', '<ol class="steps">').sub('<li>250 g flour</li>', '<li style="color:red"><span>250 g</span> flour</li>'),
      HOUSE.sub('<li>5 g salt</li>', '<li>5 g<br>salt</li>'),
      HOUSE.sub('<ol>', '<ol><script>alert(1)</script>'),
      HOUSE.sub('<li>Oil the pan', '<li>Step 3. Oil the pan'),
      HOUSE.sub('<li>Oil the pan with 1 T oil.</li>', '<li>1. Oil the pan with 1 T oil.</li>'),
      HOUSE.sub('<li><strong>Finish</strong><ul>', '<li><ul>'),
      HOUSE.sub('<li><strong>Finish</strong>', '<li>Finish'),
      HOUSE.sub('<code>15 min</code> <strong>Dough:</strong> mix', '<strong>Dough:</strong> <code>15 min</code> mix'),
      HOUSE.sub('<code>15 min</code>', '<code>overnight</code>'),
      HOUSE.sub('<code>15 min</code>', "<code>15 min</code>"),
      HOUSE.sub('<code>15 min</code>', '<code>1h30m</code>'),
      HOUSE.sub('<li><code>15 min</code> <strong>Dough:</strong> mix 250 g flour, 5 g salt.</li>', '<li><code>15 min</code></li>'),
      HOUSE.sub('<code>15 min</code> ', '').sub('<code>+5 min</code>', '<code>+5 min</code>'),
      HOUSE.sub('<ol>', '<ol><ul><li>x</li></ul>'),
      HOUSE.sub('<ul><li><strong>Dough</strong>', '<ul><li><strong>Dough</strong><ul><li><ul><li>deep</li></ul></li></ul>'),
      HOUSE.sub('<li>5 g salt</li>', '<li></li>'),
      HOUSE + '<ol><li>Second list.</li></ol>',
      "#{HOUSE}stray text",
      HOUSE.sub('<li>250 g flour</li>', '<li><span>2</span>50 g flour</li>'),
      HOUSE.sub('<li>250 g flour</li>', '<li>2<em>50</em> g flour</li>'),
      HOUSE.sub('<li>5 g salt</li>', '<li><b>1</b>½ t salt</li>'),
      HOUSE.sub('<li>1 T oil</li>', '<li><a href="/x">1</a> T oil</li>'),
      HOUSE.sub('<li>Oil the pan with 1 T oil.</li>', '<li>1) Oil the pan with 1 T oil.</li>'),
      HOUSE.sub('<li>Oil the pan with 1 T oil.</li>', '<li>3)Oil the pan.</li>'),
      HOUSE.sub('<code>+5 min</code> Turn.', '<code>+5 min</code> 2. Turn.'),
      HOUSE.sub('<code>+5 min</code> Turn.', '<code>+5 min</code> 2) Turn.'),
      HOUSE.sub('<li>Oil the pan with 1 T oil.</li>', '<li>1.5 c oil, warmed.</li>'),
      '<h2>Ingredients</h2><ul><li>1 egg</li><li>1 T butter</li></ul><h2>Directions</h2><ol><li>Melt 1 T butter.</li><li><code>3 min</code> Fry 1 egg.</li></ol>',
      '<h2>Ingredients</h2><ul><li>1 egg</li></ul><h2>Directions</h2><ol><li>Fry 1 egg.</li></ol>',
      '<h2>Ingredients</h2><ul><li>1 egg<li>1 T butter</ul><h2>Directions</h2><ol><li>Fry.</ol>',
      '<h2>Ingredients</h2><ul>loose text<li>1 egg</li></ul><h2>Directions</h2><ol><li>Fry.</li></ol>',
      '<h2>Ingredients</h2><ul><li>1 egg</li></ul><h2>Directions</h2><ol><p>Fry.</p></ol>',
      '<h2>Ingredients</h2><ul><li>1 egg<ul><li>1 T butter</li></ul></li></ul><h2>Directions</h2><ol><li>Fry.</li></ol>',
      '<h2>Ingredients</h2><ol><li>1 egg</li></ol><h2>Directions</h2><ol><li>Fry.</li></ol>',
      '<p>I don\'t know.</p>',
      ''
    ].freeze

    CHIPS = [
      '10 min', '1½ h', '~5 h', '75–90 min', '6 h+', '≤ 1½ h', '+1 h', "10 min", "10 min", '1h30m', '1 h 0 min',
      '½–¾ h', '5 min–10 min', '0 min', 'overnight', 'about 10 min', '10 min per side', '1 hour', '2 hrs', '45 mins', "﻿10 min"
    ].freeze

    PAGE = '<html><body><h1>Probe Cake</h1><p>Mix 250 g flour with 5 g salt. Bake 20 minutes.</p></body></html>'
    REPLY = { 'recipe_found' => true, 'problem' => nil, 'name' => 'Probe Cake', 'instructions' => HOUSE, 'section_id' => nil,
              'changes' => [], 'source_ingredients' => ['250 g flour', '5 g salt'] }.freeze
    REPLIES = {
      'found' => { 'section_id' => :first },
      'blank name' => { 'name' => '  ' },
      'not found' => { 'recipe_found' => false, 'problem' => 'The page is a browser check.', 'name' => '', 'instructions' => '' },
      'not found, no reason' => { 'recipe_found' => false, 'problem' => '', 'name' => '', 'instructions' => '' },
      'found with a problem set' => { 'problem' => 'Something.' },
      'unknown section' => { 'section_id' => '999999' },
      'messy changes' => { 'changes' => ['  Converted   cups to grams. ', '', nil, 3, ' '] },
      'messy ingredients' => { 'source_ingredients' => [' 1  cup flour ', '', nil] },
      'wrong shape' => { 'instructions' => '<p>Mix and bake.</p>' },
      'stripped markup' => { 'instructions' => HOUSE.sub('<ol>', '<ol><script>alert(1)</script><a href="x">link</a>') }
    }.freeze

    def self.format_behaviour
      raise 'Probes.format_behaviour needs ImportEval::ClaudeStub in front of Claude' unless Claude.singleton_class.include?(ImportEval::ClaudeStub)

      cookbook = Cookbook.build_for({})
      first    = cookbook.sections.by_position.first&.id&.to_s
      page     = Import::Page.new(PAGE, url: 'https://example.com/probe-cake')
      results  = REPLIES.transform_values do |reply|
        output = REPLY.merge(reply).transform_values { it == :first ? first : it }
        Thread.current[:eval_reply] = Claude::Reply.new(output:, model: 'probe', input_tokens: 0, output_tokens: 0)
        result = Import::Format.call(page, cookbook:, variant: :page)
        result.to_h.merge(section: result.section&.name, ok: result.ok?)
      ensure
        Thread.current[:eval_reply] = nil
      end
      fields = Import::Format::Result.members.to_h { [it, nil] }
      results['ok? over field combinations'] = [true, false].product([nil, 'Why.'], [nil, '', 'Name'], [nil, '<p>x</p>']).map do |found, problem, name, instructions|
        Import::Format::Result.new(**fields, recipe_found: found, problem:, name:, instructions:).ok?
      end
      huge = Import::Page.new("<html><body><p>#{'flour ' * 80_000}</p></body></html>", url: 'https://example.com/probe-long')
      Thread.current[:eval_reply] = Claude::Reply.new(output: REPLY, model: 'probe', input_tokens: 0, output_tokens: 0)
      results.merge('oversized' => begin
        Import::Format.call(huge, cookbook:, variant: :page)
        'accepted'
      rescue Import::Error => e
        # The size counts the prompt, which every variant changes; the refusal is the behaviour
        e.message.sub(/[\d,]+ characters/, 'N characters')
      ensure
        Thread.current[:eval_reply] = nil
      end)
    end

    def self.behaviour
      {
        format: format_behaviour,
        html: HTML.map do |html|
          clean = Import::Markup.sanitize(html)
          { clean:, shape: Import::Markup.shape_problems(clean), shape_raw: Import::Markup.shape_problems(html), markup: Checks.markup_problems(html) }
        end,
        chips: CHIPS.map { TimingChip.parse(it)&.then { |c| [c.kind.to_s, c.minutes.to_r.to_s] } }
      }
    end

    def self.fingerprint
      Digest::SHA256.hexdigest(behaviour.to_json)
    end
  end
end
