# A step's opening duration chip, read the way timeline_controller.js `parse`
# reads it. The two grammars are one: test/fixtures/files/timing_chips.json
# holds the cases both must agree on, since the import validator relies on
# this one to promise that every chip it lets through gets a clock time on
# the page.
class TimingChip

  # JavaScript's \s, which differs from [[:space:]] by U+FEFF and U+0085.
  SPACE     = "[\t\n\v\f\r \u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]".freeze
  # A range's lower end, when it is a bare number rather than a chip.
  BOUND     = /\A#{SPACE}*(?:\d+(?:\.\d+)?#{SPACE}*[½¼¾⅓⅔]?|[½¼¾⅓⅔])#{SPACE}*\z/
  FRACTIONS = { '½' => 0.5, '¼' => 0.25, '¾' => 0.75, '⅓' => 1 / 3r, '⅔' => 2 / 3r }.freeze
  TERM      = /(?=[\d½¼¾⅓⅔])(\d+(?:\.\d+)?)?#{SPACE}*([½¼¾⅓⅔])?#{SPACE}*(h|hrs?|hours?|m|mins?|minutes?)(?![A-Za-z])/

  # kind is :duration, :offset (+1 h), :hold (≤ 1½ h) or :minimum (6 h+).
  Parsed = Data.define(:kind, :minutes)

  # A Parsed when the whole text is a chip, else nil: nothing may be left
  # over, so "overnight" or "about 10 min" fails. A range reads as its upper
  # end.
  def self.parse(text)
    source = text.to_s.gsub(/\A#{SPACE}+|#{SPACE}+\z/o, '')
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

    lower, dash, upper = source.delete_prefix('~').partition(/[–-]/)
    return if dash.present? && !lower.match?(BOUND) && !minutes_in(lower)
    minutes = minutes_in(dash.present? ? upper : lower) or return
    Parsed.new(kind:, minutes:)
  end

  # Zero terms count for nothing, so "1 h 0 min" is an hour and "0 min" no chip.
  def self.minutes_in(text)
    minutes = 0
    terms   = 0
    rest = text.gsub(TERM) do
      whole, fraction, unit = Regexp.last_match.captures
      amount = whole.to_f + FRACTIONS.fetch(fraction, 0)
      minutes += unit.start_with?('h') ? amount * 60 : amount
      terms   += 1 if amount.positive?
      ''
    end
    minutes if terms.positive? && rest.match?(/\A#{SPACE}*\z/o)
  end
  private_class_method :minutes_in

end
