# A step's opening duration chip, read the way timeline_controller.js `parse`
# reads it. Keep the two grammars in step: the import validator relies on this
# one to promise that every chip it lets through gets a clock time on the page.
class TimingChip

  FRACTIONS = { '½' => 0.5, '¼' => 0.25, '¾' => 0.75, '⅓' => 1 / 3r, '⅔' => 2 / 3r }.freeze
  RANGE     = /[\d.½¼¾⅓⅔]+\s*[–-]\s*(?=\d)/
  TERM      = /(\d+(?:\.\d+)?)?\s*([½¼¾⅓⅔])?\s*(h|hrs?|hours?|m|mins?|minutes?)\b/

  # kind is :duration, :offset (+1 h), :hold (≤ 1½ h) or :minimum (6 h+).
  Parsed = Data.define(:kind, :minutes)

  # A Parsed when the whole text is a chip, else nil. Stricter than the
  # controller, which takes the first durations it finds in any text: here
  # nothing may be left over, so "overnight" or "about 10 min" fails.
  def self.parse(text)
    source = text.to_s.gsub(/\A[[:space:]]+|[[:space:]]+\z/, '')
    kind = :duration
    if source.start_with?('+')
      kind   = :offset
      source = source[1..]
    elsif source.match?(/\A(≤|<=)/)
      kind   = :hold
      source = source.sub(/\A(≤|<=)/, '')
    elsif source.end_with?('+')
      kind   = :minimum
      source = source[..-2]
    end
    source = source.sub(/\A~/, '').gsub(RANGE, '')

    minutes = 0
    terms   = 0
    rest = source.gsub(TERM) do
      whole, fraction, unit = Regexp.last_match.captures
      amount = whole.to_f + FRACTIONS.fetch(fraction, 0)
      return nil if amount.zero?
      minutes += unit.start_with?('h') ? amount * 60 : amount
      terms   += 1
      ''
    end
    Parsed.new(kind:, minutes:) if terms.positive? && rest.match?(/\A[[:space:]]*\z/)
  end

end
