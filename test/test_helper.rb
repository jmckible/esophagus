ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'

class ActiveSupport::TestCase
  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all

  # Swaps a singleton method for the block, then puts it back. minitest/mock
  # isn't in the bundle.
  def replacing(object, name, with:)
    singleton = object.singleton_class
    original  = singleton.instance_method(name) if singleton.method_defined?(name, false)
    singleton.define_method(name, &with)
    yield
  ensure
    original ? singleton.define_method(name, original) : singleton.remove_method(name)
  end
end
