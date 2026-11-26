module CrSQL
  class TypeMapper
    TYPES = {
      "int2" => "Int16", "smallint" => "Int16",
      "int4" => "Int32", "integer" => "Int32", "int" => "Int32",
      "int8" => "Int64", "bigint" => "Int64", "bigserial" => "Int64",
      "serial" => "Int32", "serial4" => "Int32", "serial8" => "Int64",
      "float4" => "Float32", "real" => "Float32",
      "float8" => "Float64", "double precision" => "Float64",
      "bool" => "Bool", "boolean" => "Bool",
      "text" => "String", "varchar" => "String", "bpchar" => "String",
      "char" => "Char", "character" => "String", "character varying" => "String",
      "name" => "String", "bytea" => "Bytes",
      "date" => "Time", "timestamp" => "Time", "timestamptz" => "Time",
      "uuid" => "UUID", "json" => "JSON::Any", "jsonb" => "JSON::Any",
      "numeric" => "PG::Numeric", "decimal" => "PG::Numeric",
      "interval" => "PG::Interval",
      "time" => "TimeOfDay", "timetz" => "TimeWithZone",
      "xml" => "String", "oid" => "UInt32",
      "smallserial" => "Int16", "serial2" => "Int16",
    }

    MYSQL_TYPES = {
      "tinyint" => "Int8", "smallint" => "Int16", "mediumint" => "Int32",
      "int" => "Int32", "integer" => "Int32", "bigint" => "Int64",
      "bigint signed" => "Int64", "bigint unsigned" => "UInt64",
      "float" => "Float32", "double" => "Float64", "real" => "Float64",
      "decimal" => "String", "numeric" => "String",
      "bool" => "Bool", "boolean" => "Bool",
      "char" => "String", "varchar" => "String", "var_string" => "String", "text" => "String",
      "tinytext" => "String", "mediumtext" => "String", "longtext" => "String",
      "binary" => "Bytes", "varbinary" => "Bytes", "blob" => "Bytes",
      "tinyblob" => "Bytes", "mediumblob" => "Bytes", "longblob" => "Bytes",
      "date" => "Time", "datetime" => "Time", "timestamp" => "Time", "time" => "Time::Span",
      "enum" => "String", "set" => "String", "json" => "String", "bit" => "UInt64", "year" => "Int32",
    }

    MYSQL_UNSIGNED_TYPES = {
      "tinyint" => "UInt8", "smallint" => "UInt16", "mediumint" => "UInt32",
      "int" => "UInt32", "integer" => "UInt32", "bigint" => "UInt64",
    }

    SQLITE_TYPES = {
      "integer" => "Int64", "int" => "Int64", "tinyint" => "Int64",
      "smallint" => "Int64", "mediumint" => "Int64", "bigint" => "Int64",
      "int2" => "Int64", "int8" => "Int64", "unsigned big int" => "Int64",
      "real" => "Float64", "double" => "Float64", "double precision" => "Float64", "float" => "Float64",
      "text" => "String", "varchar" => "String", "character" => "String", "char" => "String",
      "varying character" => "String", "nchar" => "String", "native character" => "String", "nvarchar" => "String", "clob" => "String",
      "blob" => "Bytes", "bool" => "Bool", "boolean" => "Bool",
      "date" => "String", "datetime" => "Time", "timestamp" => "Time",
    }

    ALIASES = {
      "smallint" => "int2", "integer" => "int4", "int" => "int4", "bigint" => "int8",
      "serial" => "int4", "serial4" => "int4", "serial8" => "int8", "bigserial" => "int8",
      "real" => "float4", "double precision" => "float8", "boolean" => "bool",
      "character" => "bpchar", "character varying" => "varchar", "decimal" => "numeric",
      "time without time zone" => "time", "time with time zone" => "timetz",
      "smallserial" => "int2", "serial2" => "int2",
    }

    record Resolution, type : String, read_type : String, converter : String? = nil, enum_name : String? = nil, array : Bool = false
    record ResultRead, type : String, raw : String, decoded : String
    record ParameterBinding, type : String, mapping : Resolution, identity : String, not_null : Bool, array : Bool, mysql_decimal : Bool

    private record DatabaseType, identity : String, name : String, mysql_decimal : Bool

    private enum RuntimeType
      Time
      MySQLJSON
      MySQLDecimal
      SQLiteTime
    end

    private record ResolvedType, mapping : Resolution, runtime_type : RuntimeType? = nil, enum_definition : Enums::Definition? = nil

    getter enums : Enums
    getter uses_converters = false
    getter uses_enum_arrays = false
    getter uses_arrays = false
    getter uses_time = false
    getter uses_json = false
    getter uses_precise_decimal = false
    getter uses_precise_time = false
    getter uses_array_bind = false
    @default_schema : String
    @mysql_enum_types : Set(String)

    def initialize(options : Protocol::Options = Protocol::Options.from_json("{}"), catalog : Protocol::Catalog? = nil, @engine : String = "postgresql",
                   *, naming : Naming? = nil)
      unless %w(milliseconds nanoseconds).includes?(options.sqlite_time_precision)
        raise Error.new("sqlite_time_precision must be milliseconds or nanoseconds")
      end
      if @engine != "sqlite" && options.sqlite_time_precision == "nanoseconds"
        raise Error.new("sqlite_time_precision is only supported with SQLite")
      end
      @sqlite_time_precision = options.sqlite_time_precision
      @mysql_enum_types = Set(String).new
      catalog.try(&.schemas.each { |schema| schema.enums.each { |definition| @mysql_enum_types << definition.name } })
      @default_schema = catalog.try(&.default_schema) || "public"
      @enums = Enums.new(catalog, naming || Naming.new(options.rename))
      @overrides = TypeOverrides.new(options.overrides, @default_schema) { |name| canonical_type(name) }
    end

    def map(column : Protocol::Column, table : Protocol::Identifier? = nil) : String
      nullable(use_type(column, table).type, column)
    end

    def read(column : Protocol::Column, result_set : String) : String
      result_read(column, result_set).decoded
    end

    def result_read(column : Protocol::Column, result_set : String, table : Protocol::Identifier? = nil,
                    *, optional = !column.not_null, value : String? = nil) : ResultRead
      mapping = use_type(column, table)
      raw = raw_expression(column, result_set, mapping, optional)
      ResultRead.new(nullable(mapping.type, column), raw, decode_expression(column, value || raw, mapping, result_set))
    end

    def raw_type(column : Protocol::Column, table : Protocol::Identifier? = nil) : String
      driver_read_type(column, use_type(column, table))
    end

    def raw_read(column : Protocol::Column, result_set : String, table : Protocol::Identifier? = nil, *, optional = !column.not_null) : String
      raw_expression(column, result_set, use_type(column, table), optional)
    end

    def decode(column : Protocol::Column, value : String, table : Protocol::Identifier? = nil, *, result_set : String = "rs") : String
      decode_expression(column, value, use_type(column, table), result_set)
    end

    private def driver_read_type(column, mapping)
      native_array?(column, mapping) ? "Bytes" : mapping.read_type
    end

    private def raw_expression(column, result_set, mapping, optional)
      type = driver_read_type(column, mapping)
      if @engine == "mysql" && type == "Bytes"
        read = "__crsql_mysql_bytes(#{result_set}.read)"
        optional ? read : "#{read}.not_nil!"
      elsif column.is_array && type == "Bytes"
        @uses_arrays = true
        read = "#{result_set}.as(PG::ResultSet).__crsql_read_array"
        optional ? read : "#{read}.not_nil!"
      else
        "#{result_set}.read(#{optional ? "#{type}?" : type})"
      end
    end

    private def decode_expression(column, value, mapping, result_set)
      if native_array?(column, mapping)
        @uses_arrays = true
        value = "__crsql_array(#{value}, #{mapping.read_type}, #{Math.max(column.array_dims, 1)}, #{result_set}.statement.connection.as(PG::Connection))"
      end
      if converter = mapping.converter
        @uses_converters = true
        column.not_null ? "#{converter}.from_db(#{value})" : "__crsql_from_db(#{value}, #{converter})"
      elsif enum_name = mapping.enum_name
        if mapping.array
          @uses_enum_arrays = true
          "__crsql_enum_array(#{value}, #{mapping.type}, #{Math.max(column.array_dims, 1)})"
        else
          column.not_null ? "#{enum_name}.from_db(#{value})" : "__crsql_from_db(#{value}, #{enum_name})"
        end
      else
        value
      end
    end

    def parameter(column : Protocol::Column) : ParameterBinding
      db_type = database_type(column.type)
      mapping = use_type(column, db_type: db_type)
      ParameterBinding.new(nullable(mapping.type, column), mapping, db_type.identity,
        not_null: column.not_null, array: column.is_array, mysql_decimal: db_type.mysql_decimal)
    end

    def bind(column : Protocol::Column, name : String) : String
      bind(parameter(column), name)
    end

    def bind(parameter : ParameterBinding, name : String) : String
      mapping = parameter.mapping
      converter = mapping.converter
      value = if converter
                @uses_converters = true
                parameter.not_null ? "#{converter}.to_db(#{name})" : "__crsql_to_db(#{name}, #{converter})"
              else
                name
              end
      if parameter.mysql_decimal && mapping.read_type == "String"
        return "MySql::DecimalValue.wrap(#{value})"
      end
      return value if converter
      if mapping.enum_name
        if mapping.array
          @uses_enum_arrays = true
          "__crsql_enum_values(#{name})"
        else
          parameter.not_null ? "#{name}.to_db" : "#{name}.try(&.to_db)"
        end
      else
        if parameter.array && %w(pg_catalog.json pg_catalog.jsonb pg_catalog.interval pg_catalog.time pg_catalog.timetz).includes?(parameter.identity)
          @uses_array_bind = true
          return "__crsql_array_bind(#{name})"
        end
        case parameter.identity
        when "pg_catalog.json", "pg_catalog.jsonb"
          parameter.not_null ? "#{name}.to_json" : "#{name}.try(&.to_json)"
        else
          name
        end
      end
    end

    def resolve(column : Protocol::Column, table : Protocol::Identifier? = nil) : Resolution
      resolve_type(column, table).mapping
    end

    private def use_type(column, table = nil, db_type = database_type(column.type)) : Resolution
      resolved = resolve_type(column, table, db_type)
      case resolved.runtime_type
      when RuntimeType::Time         then @uses_time = true
      when RuntimeType::MySQLJSON    then @uses_json = true
      when RuntimeType::MySQLDecimal then @uses_precise_decimal = true
      when RuntimeType::SQLiteTime   then @uses_precise_time = true
      end
      if definition = resolved.enum_definition
        @enums.use(definition)
      end
      resolved.mapping
    end

    private def resolve_type(column, table, db_type = database_type(column.type)) : ResolvedType
      validate_column(column)
      identity = db_type.identity
      name = db_type.name
      mysql_decimal = db_type.mysql_decimal
      time_type = RuntimeType::Time if identity.in?("pg_catalog.time", "pg_catalog.timetz")
      if rule = @overrides.lookup(column, table) { identity }
        read_type = rule.db_read_type || (mysql_decimal && rule.crystal_type == "Float64" ? "Float64" : wire_type(column, identity, name))
        if mysql_decimal
          unless %w(String Float64).includes?(read_type)
            raise Error.new("MySQL DECIMAL/NUMERIC requires String (exact) or explicit Float64 (lossy) as db_read_type")
          end
          if rule.crystal_type == "BigDecimal" && read_type == "String" && rule.converter.nil?
            return ResolvedType.new(Resolution.new("BigDecimal", "String", "MySQLDecimalConverter"), RuntimeType::MySQLDecimal)
          end
        end
        if rule.converter.nil? && rule.crystal_type != read_type
          raise Error.new("Override #{rule.crystal_type} needs a converter: the driver reads #{read_type}")
        end
        return ResolvedType.new(Resolution.new(rule.crystal_type, read_type, rule.converter), time_type)
      end
      if @engine == "sqlite" && @sqlite_time_precision == "nanoseconds" && name.in?("datetime", "timestamp")
        return ResolvedType.new(Resolution.new("Time", "String", "SQLiteTimeConverter"), RuntimeType::SQLiteTime)
      end
      if @engine == "postgresql" && (definition = @enums.find(identity))
        mapping = Resolution.new(column.is_array ? array_type(definition.name, column) : definition.name,
          column.is_array ? "Bytes" : "String", enum_name: definition.name, array: column.is_array)
        return ResolvedType.new(mapping, time_type, definition)
      end
      if time_type
        type = identity == "pg_catalog.time" ? "TimeOfDay" : "TimeWithZone"
        mapping = if column.is_array
                    array = array_type(type, column)
                    Resolution.new(array, array)
                  else
                    Resolution.new(type, "Bytes", type)
                  end
        return ResolvedType.new(mapping, time_type)
      end
      if @engine == "mysql" && name == "json"
        return ResolvedType.new(Resolution.new("JSON::Any", "String", "MySQLJSONConverter"), RuntimeType::MySQLJSON)
      end
      if mysql_decimal
        return ResolvedType.new(Resolution.new("BigDecimal", "String", "MySQLDecimalConverter"), RuntimeType::MySQLDecimal)
      end
      type = wire_type(column, identity, name)
      ResolvedType.new(Resolution.new(type, type))
    end

    private def database_type(identifier : Protocol::Identifier) : DatabaseType
      identity = canonical_type(identifier)
      name = if @engine == "postgresql"
               identifier.name
             elsif identifier.schema.empty?
               identity
             else
               identifier.name.downcase
             end
      DatabaseType.new(identity, name, @engine == "mysql" && name.in?("decimal", "numeric"))
    end

    private def nullable(type, column)
      column.not_null ? type : "#{type}?"
    end

    private def wire_type(column, identity, name)
      if @engine == "sqlite"
        return SQLITE_TYPES[name]? || raise Error.new("Unsupported SQLite database type #{column.type.name.inspect}; add an explicit cast or configure db_read_type and a converter")
      end
      if @engine == "mysql"
        return "String" if @mysql_enum_types.includes?(column.type.name)
        if column.is_unsigned && (type = MYSQL_UNSIGNED_TYPES[name]?)
          return type
        end
        return MYSQL_TYPES[name]? || raise Error.new("Unsupported MySQL database type #{name.inspect}; add an explicit cast or configure db_read_type and a converter")
      end
      if @enums.find(identity)
        return column.is_array ? "Bytes" : "String"
      end
      unless identity.starts_with?("pg_catalog.")
        raise Error.new("Unsupported database type #{identity}; configure db_read_type and a converter or add an explicit cast")
      end
      name = identity.sub(/\Apg_catalog\./, "")
      type = TYPES[name]? || raise Error.new("Unsupported database type #{column.type.name.inspect}; add an explicit cast")
      return "Bytes" if !column.is_array && %w(time timetz).includes?(name)
      if column.is_array
        unless %w(Int16 Int32 Int64 Float32 Float64 Bool String Char Time UUID PG::Numeric Bytes JSON::Any PG::Interval TimeOfDay TimeWithZone).includes?(type)
          raise Error.new("Unsupported array element type #{column.type.name.inspect}; configure db_read_type and a converter")
        end
        type = array_type(type, column)
      end
      type
    end

    private def validate_column(column)
      raise Error.new("SQLite arrays are not supported") if @engine == "sqlite" && column.is_array
      if @engine == "mysql"
        raise Error.new("MySQL arrays are not supported") if column.is_array
      end
      raise Error.new("sqlc.embed is only supported in query result columns") if column.embed_table
      raise Error.new("PostgreSQL arrays support at most six dimensions") if column.array_dims > 6
    end

    private def array_type(type, column)
      result = "#{type}?"
      Math.max(column.array_dims, 1).times { result = "Array(#{result})" }
      result
    end

    private def native_array?(column, mapping)
      column.is_array && mapping.read_type.starts_with?("Array(")
    end

    private def canonical_type(identifier : Protocol::Identifier) : String
      if identifier.schema.empty?
        canonical_type(identifier.name)
      else
        name = identifier.name
        name = name[(identifier.schema.size + 1)..] if name.starts_with?("#{identifier.schema}.")
        canonical_type("#{identifier.schema}.#{name}")
      end
    end

    private def canonical_type(value : String) : String
      return value.downcase unless @engine == "postgresql"
      parts = value.split('.')
      name = parts.last
      schema = parts.size == 2 ? parts.first : (TYPES.has_key?(name) || ALIASES.has_key?(name) ? "pg_catalog" : @default_schema)
      name = ALIASES[name]? || name if schema == "pg_catalog"
      "#{schema}.#{name}"
    end
  end
end
