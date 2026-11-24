module CrSQL::RuntimeMySQL
  TIME           = {{ read_file("#{__DIR__}/runtime/mysql_time.cr") }}
  AUTH           = {{ read_file("#{__DIR__}/runtime/mysql_auth.cr") }}
  TYPES          = {{ read_file("#{__DIR__}/runtime/mysql_types.cr") }}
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
