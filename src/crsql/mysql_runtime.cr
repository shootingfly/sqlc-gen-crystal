module CrSQL::RuntimeMySQL
  DECIMAL_TYPE_NAMES = %w(BigDecimal MySQLDecimalConverter)
  JSON_TYPE_NAMES    = %w(MySQLJSONConverter)

  TIME              = {{ read_file("#{__DIR__}/runtime/mysql_time.cr") }}
  AUTH              = {{ read_file("#{__DIR__}/runtime/mysql_auth.cr") }}
  STATEMENTS        = {{ read_file("#{__DIR__}/runtime/mysql_statements.cr") }}
  PACKETS           = {{ read_file("#{__DIR__}/runtime/mysql_packets.cr") }}
  TYPES             = {{ read_file("#{__DIR__}/runtime/mysql_types.cr") }}
  DECIMAL_CONVERTER = <<-'CRYSTAL'
    private module MySQLDecimalConverter
      def self.from_db(value : String) : BigDecimal
        BigDecimal.new(value)
      end

      def self.to_db(value : BigDecimal) : String
        value.format(delimiter: "")
      end
    end

  CRYSTAL
  JSON_CONVERTER = <<-'CRYSTAL'
    private module MySQLJSONConverter
      def self.from_db(value : String) : JSON::Any
        JSON.parse(value)
      end

      def self.to_db(value : JSON::Any) : String
        value.to_json
      end
    end

  CRYSTAL
end
