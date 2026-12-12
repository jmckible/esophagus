require 'test_helper'

class TimingChipTest < ActiveSupport::TestCase

  # The cases timeline_controller.js `parse` must read the same way
  def cases = JSON.parse(file_fixture('timing_chips.json').read)

  test 'every chip reads with the kind and minutes the timeline plans' do
    cases['chips'].each do |text, (kind, minutes)|
      chip = TimingChip.parse(text)
      assert_equal kind, chip&.kind&.to_s, text
      assert_in_delta minutes, chip.minutes, 0.001, text
    end
  end

  test 'the whole text must be a chip' do
    cases['rejects'].each { assert_nil TimingChip.parse(it), it }
  end

end
