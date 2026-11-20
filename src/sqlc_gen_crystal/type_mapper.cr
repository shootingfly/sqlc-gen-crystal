module SqlcGenCrystal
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
    }

    def map(column : Protocol::Column) : String
      if column.embed_table
        raise Error.new("sqlc.embed is not supported yet; select explicit columns with aliases")
      end
      if column.is_sqlc_slice
        raise Error.new("sqlc.slice is not supported; use PostgreSQL ANY with a typed array")
      end
      if column.array_dims > 1
        raise Error.new("Multidimensional arrays are not supported yet")
      end
      schema = column.type.schema
      if !schema.empty? && schema != "pg_catalog"
        raise Error.new("Unsupported database type #{schema}.#{column.type.name}; cast it to a supported PostgreSQL type")
      end
      name = column.type.name.sub(/\Apg_catalog\./, "")
      type = TYPES[name]? || raise Error.new("Unsupported database type #{column.type.name.inspect}; add an explicit cast")
      if column.is_array
        unless %w(Int16 Int32 Int64 Float32 Float64 Bool String Time PG::Numeric).includes?(type)
          raise Error.new("Unsupported array element type #{column.type.name.inspect}")
        end
        # PostgreSQL permits null elements even in a non-null array column.
        type = "Array(#{type}?)"
      end
      column.not_null ? type : "#{type}?"
    end

    def bind(column : Protocol::Column, name : String) : String
      case column.type.name.sub(/\Apg_catalog\./, "")
      when "json", "jsonb"
        column.not_null ? "#{name}.to_json" : "#{name}.try(&.to_json)"
      else
        name
      end
    end
  end
end
