module CrSQL::Protocol
  struct Identifier
    include JSON::Serializable

    getter name : String = ""
    getter schema : String = ""

    def initialize(@name : String = "", @schema : String = "")
    end
  end

  struct Column
    include JSON::Serializable

    getter name : String = ""
    getter type : Identifier
    property not_null : Bool = false
    @[JSON::Field(key: "unsigned")]
    getter is_unsigned : Bool = false
    getter is_array : Bool = false
    getter array_dims : Int32 = 0
    getter is_sqlc_slice : Bool = false
    getter embed_table : Identifier?
    getter table : Identifier?
    getter original_name : String = ""
    getter comment : String = ""
  end

  struct Table
    include JSON::Serializable
    getter rel : Identifier
    getter columns : Array(Column) = [] of Column
    getter comment : String = ""
  end

  struct Schema
    include JSON::Serializable
    getter name : String
    getter tables : Array(Table) = [] of Table
    getter enums : Array(EnumDefinition) = [] of EnumDefinition
  end

  struct EnumDefinition
    include JSON::Serializable

    getter name : String
    getter vals : Array(String) = [] of String
    getter comment : String = ""
  end

  struct Catalog
    include JSON::Serializable
    getter default_schema : String = "public"
    getter schemas : Array(Schema) = [] of Schema
  end

  struct Parameter
    include JSON::Serializable

    getter number : Int32
    getter column : Column
  end

  struct Query
    include JSON::Serializable

    getter name : String
    getter text : String
    getter cmd : String
    property columns : Array(Column) = [] of Column
    getter params : Array(Parameter) = [] of Parameter
    getter filename : String = ""
    getter comments : Array(String) = [] of String
    getter insert_into_table : Identifier?

    def with_nullable_results(names : Array(String)) : self
      copy = self
      copy.columns = columns.map do |column|
        column.not_null = false if names.includes?(column.name)
        column
      end
      copy
    end
  end

  struct Settings
    include JSON::Serializable

    getter engine : String
  end

  struct Options
    include JSON::Serializable
    include JSON::Serializable::Strict

    @[JSON::Field(key: "module")]
    getter module_name : String = "DBQueries"
    getter emit_table_models : Bool = false
    getter emit_params_struct : Bool = false
    getter emit_sql_as_comment : Bool = false
    getter requires : Array(String) = [] of String
    getter overrides : Array(TypeOverride) = [] of TypeOverride
    getter rename : Hash(String, String) = {} of String => String
    getter sqlite_time_precision : String = "milliseconds"
    getter mysql_unsigned_insert_ids : Array(String) = [] of String
    getter nullable_results : Hash(String, Array(String)) = {} of String => Array(String)
  end

  struct TypeOverride
    include JSON::Serializable
    include JSON::Serializable::Strict

    getter db_type : String?
    getter column : String?
    getter crystal_type : String
    getter db_read_type : String?
    getter converter : String?
    getter nullable : Bool?
    getter array : Bool = false
  end

  struct Request
    include JSON::Serializable

    getter settings : Settings
    getter catalog : Catalog?
    getter queries : Array(Query) = [] of Query
    getter sqlc_version : String = "unknown"
    getter plugin_options : String = ""

    def options : Protocol::Options
      raw = plugin_options.empty? ? "{}" : Base64.decode_string(plugin_options)
      Protocol::Options.from_json(raw)
    rescue ex : ArgumentError | JSON::ParseException | JSON::SerializableError
      raise CrSQL::Error.new("Invalid plugin options: #{ex.message}")
    end
  end
end
