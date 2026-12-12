require "minitest"
require_relative "../../../lib/api_contract_report/partitioner"

class ContractReportPartitionerTest < Minitest::Test
  def test_large_reports_round_trip_including_long_lines_and_multibyte_characters
    original = ("a short line\n" * 9_000) + ("界" * 40_000) + "\n"
    parts = ApiContractReport::Partitioner.split(original)

    assert_operator parts.size, :>, 1
    assert parts.all? { |part| part.valid_encoding? && part.bytesize <= 28_000 }
    assert_equal original, parts.join
  end
end
