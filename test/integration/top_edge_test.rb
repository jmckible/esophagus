require 'test_helper'

class TopEdgeTest < ActionDispatch::IntegrationTest
  # Its background is clipped to its text, so anything inside it would paint.
  test 'every page opens with the empty strip that keeps iOS from blurring the top' do
    [login_path, public_cookbook_path(cookbooks(:one))].each do |path|
      get path

      assert_response :success
      assert_select 'body > .top-edge:first-child:empty[aria-hidden=true]', count: 1
    end
  end
end
