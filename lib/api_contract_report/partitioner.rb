require "digest"

module ApiContractReport
  module Partitioner
    # Leave room for the JSON string escaping and the part metadata.
    PART_BYTES = 28_000

    def self.split(bytes)
      parts = [ +"" ]
      bytes.each_line do |line|
        if line.bytesize <= PART_BYTES
          parts << +"" if parts.last.bytesize + line.bytesize > PART_BYTES
          parts.last << line
        else
          line.each_char do |character|
            parts << +"" if parts.last.bytesize + character.bytesize > PART_BYTES
            parts.last << character
          end
        end
      end
      parts
    end
  end
end
