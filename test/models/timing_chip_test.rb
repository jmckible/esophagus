require 'test_helper'

class TimingChipTest < ActiveSupport::TestCase

  test 'every chip in the format reads, with the kind and minutes the timeline plans' do
    {
      '15 min' => [:duration, 15], '1½ h' => [:duration, 90], '~5 h' => [:duration, 300],
      '75–90 min' => [:duration, 90], '6 h+' => [:minimum, 360], '≤ 1½ h' => [:hold, 90],
      '+1 h' => [:offset, 60], '1 h 30 min' => [:duration, 90], '2 hours' => [:duration, 120]
    }.each do |text, (kind, minutes)|
      chip = TimingChip.parse(text)
      assert_equal [kind, minutes], [chip&.kind, chip&.minutes], text
    end
  end

  test 'the whole text must be a chip' do
    ['overnight', 'about 10 min', '10 min.', 'h', '', 'until golden'].each { assert_nil TimingChip.parse(it), it }
  end

end
