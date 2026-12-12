require 'digest'

# A fixed corpus the grader's behaviour is fingerprinted on. Import::Format
# holds both the prompt a variant tunes and the checks that grade it
# (sanitize, shape_problems), so the file can't be hashed whole; instead the
# run records what those checks, the chip grammar and this harness's own
# markup check say about these probes, and two runs whose fingerprints differ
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
      '<p>I don\'t know.</p>',
      ''
    ].freeze

    CHIPS = [
      '10 min', '1½ h', '~5 h', '75–90 min', '6 h+', '≤ 1½ h', '+1 h', "10 min", "10 min", '1h30m', '1 h 0 min',
      '½–¾ h', '5 min–10 min', '0 min', 'overnight', 'about 10 min', '10 min per side', '1 hour', '2 hrs', '45 mins', "﻿10 min"
    ].freeze

    def self.behaviour
      {
        html: HTML.map do |html|
          clean = Import::Format.sanitize(html)
          { clean:, shape: Import::Format.shape_problems(clean), shape_raw: Import::Format.shape_problems(html), markup: Checks.markup_problems(html) }
        end,
        chips: CHIPS.map { TimingChip.parse(it)&.then { |c| [c.kind.to_s, c.minutes.to_r.to_s] } }
      }
    end

    def self.fingerprint
      Digest::SHA256.hexdigest(behaviour.to_json)
    end
  end
end
