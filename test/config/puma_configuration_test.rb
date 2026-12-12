require "test_helper"
require "puma"
require "puma/configuration"

class PumaConfigurationTest < ActiveSupport::TestCase
  test "Puma does not add an automatic Date header" do
    config = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ])

    assert_equal false, config.clamp[:date_header]
  end
end
