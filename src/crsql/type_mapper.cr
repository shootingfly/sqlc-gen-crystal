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
    record OverridePattern, rule : Protocol::TypeOverride, selector : String, parts : Array(String), specificity : Int32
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
    @type_overrides = {} of Tuple(String, Bool, Bool) => Protocol::TypeOverride
    @column_overrides = {} of Tuple(String, Bool, Bool) => Protocol::TypeOverride
    @wildcard_overrides = [] of OverridePattern
    @mysql_enum_types : Set(String)

    def initialize(options : Protocol::Options = Protocol::Options.from_json("{}"), catalog : Protocol::Catalog? = nil, @engine : String = "postgresql")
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
      @enums = Enums.new(catalog, Naming.new(options.rename))
      prepare_overrides(options.overrides)
    end

    def map(column : Protocol::Column, table : Protocol::Identifier? = nil) : String
      nullable(resolve(column, table).type, column)
    end

    def read(column : Protocol::Column, result_set : String) : String
      value = raw_read(column, result_set)
      decode(column, value, result_set: result_set)
    end

    def raw_type(column : Protocol::Column, table : Protocol::Identifier? = nil) : String
      mapping = resolve(column, table)
      native_array?(column, mapping) ? "Bytes" : mapping.read_type
    end

    def raw_read(column : Protocol::Column, result_set : String, table : Protocol::Identifier? = nil, *, optional = !column.not_null) : String
      type = raw_type(column, table)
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

    def decode(column : Protocol::Column, value : String, table : Protocol::Identifier? = nil, *, result_set : String = "rs") : String
      mapping = resolve(column, table)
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

    def bind(column : Protocol::Column, name : String) : String
      mapping = resolve(column)
      if mysql_decimal?(column) && mapping.read_type == "String"
        value = if converter = mapping.converter
                  @uses_converters = true
                  column.not_null ? "#{converter}.to_db(#{name})" : "__crsql_to_db(#{name}, #{converter})"
                else
                  name
                end
        return "MySql::DecimalValue.wrap(#{value})"
      end
      if converter = mapping.converter
        @uses_converters = true
        column.not_null ? "#{converter}.to_db(#{name})" : "__crsql_to_db(#{name}, #{converter})"
      elsif mapping.enum_name
        if mapping.array
          @uses_enum_arrays = true
          "__crsql_enum_values(#{name})"
        else
          column.not_null ? "#{name}.to_db" : "#{name}.try(&.to_db)"
        end
      else
        if column.is_array && %w(pg_catalog.json pg_catalog.jsonb pg_catalog.interval pg_catalog.time pg_catalog.timetz).includes?(canonical_type(column.type))
          @uses_array_bind = true
          return "__crsql_array_bind(#{name})"
        end
        case canonical_type(column.type)
        when "pg_catalog.json", "pg_catalog.jsonb"
          column.not_null ? "#{name}.to_json" : "#{name}.try(&.to_json)"
        else
          name
        end
      end
    end

    def resolve(column : Protocol::Column, table : Protocol::Identifier? = nil) : Resolution
      validate_column(column)
      @uses_time = true if %w(pg_catalog.time pg_catalog.timetz).includes?(canonical_type(column.type))
      if rule = override_for(column, table)
        read_type = rule.db_read_type || (mysql_decimal?(column) && rule.crystal_type == "Float64" ? "Float64" : wire_type(column))
        if mysql_decimal?(column)
          unless %w(String Float64).includes?(read_type)
            raise Error.new("MySQL DECIMAL/NUMERIC requires String (exact) or explicit Float64 (lossy) as db_read_type")
          end
          if rule.crystal_type == "BigDecimal" && read_type == "String" && rule.converter.nil?
            @uses_precise_decimal = true
            return Resolution.new("BigDecimal", "String", "MySQLDecimalConverter")
          end
        end
        if rule.converter.nil? && rule.crystal_type != read_type
          raise Error.new("Override #{rule.crystal_type} needs a converter: the driver reads #{read_type}")
        end
        return Resolution.new(rule.crystal_type, read_type, rule.converter)
      end
      if @engine == "sqlite" && @sqlite_time_precision == "nanoseconds" && %w(datetime timestamp).includes?(column.type.name.downcase)
        @uses_precise_time = true
        return Resolution.new("Time", "String", "SQLiteTimeConverter")
      end
      if definition = (@engine != "postgresql" ? nil : @enums.find(canonical_type(column.type)))
        @enums.use(definition)
        return Resolution.new(column.is_array ? array_type(definition.name, column) : definition.name,
          column.is_array ? "Bytes" : "String", enum_name: definition.name, array: column.is_array)
      end
      if %w(pg_catalog.time pg_catalog.timetz).includes?(canonical_type(column.type))
        type = canonical_type(column.type) == "pg_catalog.time" ? "TimeOfDay" : "TimeWithZone"
        return Resolution.new(array_type(type, column), array_type(type, column)) if column.is_array
        return Resolution.new(type, "Bytes", type)
      end
      if @engine == "mysql" && column.type.name == "json"
        @uses_json = true
        return Resolution.new("JSON::Any", "String", "MySQLJSONConverter")
      end
      if mysql_decimal?(column)
        @uses_precise_decimal = true
        return Resolution.new("BigDecimal", "String", "MySQLDecimalConverter")
      end
      type = wire_type(column)
      Resolution.new(type, type)
    end

    private def mysql_decimal?(column) : Bool
      @engine == "mysql" && %w(decimal numeric).includes?(column.type.name.downcase)
    end

    private def nullable(type, column)
      column.not_null ? type : "#{type}?"
    end

    private def wire_type(column)
      identity = canonical_type(column.type)
      if @engine == "sqlite"
        return SQLITE_TYPES[column.type.name.downcase]? || raise Error.new("Unsupported SQLite database type #{column.type.name.inspect}; add an explicit cast or configure db_read_type and a converter")
      end
      if @engine == "mysql"
        return "String" if @mysql_enum_types.includes?(column.type.name)
        name = column.type.name.downcase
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

    private def column_identity(column, table = nil)
      origin = table || column.table
      return nil unless origin
      name = column.original_name.empty? ? column.name : column.original_name
      "#{origin.schema.empty? ? @default_schema : origin.schema}.#{origin.name}.#{name}"
    end

    private def selector(rule)
      if value = rule.column
        parts = value.split('.')
        parts.size == 2 ? "#{@default_schema}.#{value}" : value
      else
        canonical_type(rule.db_type.not_nil!)
      end
    end

    private def override_for(column, table)
      unless @column_overrides.empty? && @wildcard_overrides.empty?
        if identity = column_identity(column, table)
          if rule = @column_overrides[{identity, column.is_array, !column.not_null}]?
            return rule
          end
          unless @wildcard_overrides.empty?
            parts = identity.split('.')
            @wildcard_overrides.each do |pattern|
              rule = pattern.rule
              if rule.array == column.is_array && (rule.nullable.nil? || rule.nullable == !column.not_null) && column_match?(pattern.parts, parts)
                return rule
              end
            end
          end
        end
      end
      return nil if @type_overrides.empty?
      @type_overrides[{canonical_type(column.type), column.is_array, !column.not_null}]?
    end

    private def column_match?(pattern, identity)
      pattern.size == identity.size && pattern.each_with_index.all? { |expected, index| expected == "*" || expected == identity[index] }
    end

    private def patterns_overlap?(left, right)
      left.each_with_index.all? { |part, index| part == "*" || right[index] == "*" || part == right[index] }
    end

    private def prepare_overrides(rules)
      prepared = [] of OverridePattern
      rules.each_with_index do |rule, index|
        if rule.db_type.nil? == rule.column.nil?
          raise Error.new("Override #{index + 1} must set exactly one of db_type or column")
        end
        value = rule.column || rule.db_type.not_nil!
        parts = value.split('.')
        allowed = rule.column ? (2..3) : (1..2)
        unless allowed.includes?(parts.size) && parts.all? { |part| !part.empty? && (!part.includes?('*') || (rule.column && part == "*")) }
          raise Error.new("Invalid override selector #{value.inspect}")
        end
        validate_type(rule.crystal_type)
        rule.db_read_type.try { |type| validate_type(type) }
        if converter = rule.converter
          unless converter.matches?(/\A(?:::)?[A-Z][A-Za-z0-9_]*(?:::[A-Z][A-Za-z0-9_]*)*\z/)
            raise Error.new("Invalid converter constant #{converter.inspect}")
          end
        end
        normalized = selector(rule)
        components = normalized.split('.')
        pattern = OverridePattern.new(rule, normalized, components, components.count { |part| part != "*" })
        prepared.each do |previous|
          other = previous.rule
          next unless !!rule.column == !!other.column && rule.array == other.array &&
                      (rule.nullable.nil? || other.nullable.nil? || rule.nullable == other.nullable)
          overlap = if rule.column && other.column
                      pattern.specificity == previous.specificity && patterns_overlap?(pattern.parts, previous.parts)
                    else
                      pattern.selector == previous.selector
                    end
          raise Error.new("Ambiguous overrides for #{value}") if overlap
        end
        prepared << pattern
        if rule.column && components.includes?("*")
          @wildcard_overrides << pattern
        else
          target = rule.column ? @column_overrides : @type_overrides
          # Expand an unrestricted nullability rule into both lookup keys.
          {false, true}.each do |nullable|
            target[{normalized, rule.array, nullable}] = rule if rule.nullable.nil? || rule.nullable == nullable
          end
        end
      end
      @wildcard_overrides.sort_by! { |pattern| -pattern.specificity }
    end

    private def validate_type(type : String)
      # Restrict configuration to type syntax, never arbitrary Crystal expressions.
      token = /(?:::)?[A-Z][A-Za-z0-9_]*(?:::[A-Z][A-Za-z0-9_]*)*|[(),?]/
      tokens = type.scan(token).map(&.[0])
      unless tokens.join == type.gsub(/\s+/, "") && !tokens.empty? && !tokens.last.ends_with?('?')
        raise Error.new("Invalid Crystal type #{type.inspect}; outer nullability is inferred")
      end
      index = consume_type(tokens, 0)
      raise Error.new("Invalid Crystal type #{type.inspect}") unless index == tokens.size
    end

    private def consume_type(tokens, index) : Int32
      unless token = tokens[index]?
        raise Error.new("Incomplete Crystal type")
      end
      raise Error.new("Invalid Crystal type near #{token.inspect}") unless token[0].ascii_letter? || token.starts_with?("::")
      index += 1
      if tokens[index]? == "("
        index = consume_type(tokens, index + 1)
        while tokens[index]? == ","
          index = consume_type(tokens, index + 1)
        end
        raise Error.new("Unbalanced Crystal type") unless tokens[index]? == ")"
        index += 1
      end
      index += 1 if tokens[index]? == "?"
      index
    end
  end
end
