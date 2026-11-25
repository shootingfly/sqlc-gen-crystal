module CrSQL
  # Owns the model namespace and the table readers for one generated module.
  private class ModelEmitter
    private alias TableKey = Tuple(String, String)

    record ResultColumn, type : String, read : String
    private record EmbeddedTable, type : String, reader : String

    getter names = Set(String).new
    getter declarations = String::Builder.new
    getter readers = String::Builder.new

    @tables = {} of TableKey => Protocol::Table
    @emitted_tables = {} of String => TableKey
    @embedded_tables = {} of TableKey => EmbeddedTable
    @reader_names = Set(String).new

    def initialize(@catalog : Protocol::Catalog?, @naming : Naming, @mapper : TypeMapper, @share_tables : Bool)
      @default_schema = @catalog.try(&.default_schema) || "public"
      @catalog.try(&.schemas.each do |schema|
        schema.tables.each do |table|
          @tables[{schema.name, table.rel.name}] = table
        end
      end)
    end

    def table(origin : Protocol::Identifier) : Protocol::Table?
      @tables[table_key(origin)]?
    end

    def result_column(column : Protocol::Column, result_set : String) : ResultColumn
      raise Error.new("sqlc.slice is only supported in query parameters") if column.is_sqlc_slice
      if origin = column.embed_table
        model = embedded_table(origin)
        read = "#{model.reader}(#{result_set})"
        return ResultColumn.new(model.type, "#{read}.not_nil!") if column.not_null
        return ResultColumn.new("#{model.type}?", read)
      end
      ResultColumn.new(@mapper.map(column), @mapper.read(column, result_set))
    end

    def query_row(query : Protocol::Query, method_name : String, fields : Array(String), types : Array(String)) : String
      if shared = shared_table(query)
        key, table = shared
        name = table_model_name(key)
        if register_table_model(name, key)
          emit_model(name, fields, types, table.columns.map(&.comment), table.comment, kind: "Table result type")
        end
      else
        name = @naming.type("#{Names.constant(method_name)}Row")
        emit_model(name, fields, types, query.columns.map { |column| column_comment(column) },
          complete_table_comment(query.columns), kind: "Query result type")
      end
      name
    end

    def parameter_record(method_name : String, params : Array(Protocol::Parameter), fields : Array(String), types : Array(String)) : String
      name = @naming.type("#{Names.constant(method_name)}Params")
      emit_model(name, fields, types, params.map { |param| column_comment(param.column) }, kind: "Parameter record")
      name
    end

    private def table_key(origin : Protocol::Identifier) : TableKey
      {origin.schema.empty? ? @default_schema : origin.schema, origin.name}
    end

    # Projections and outer-join nullability changes retain their own result type.
    private def shared_table(query) : Tuple(TableKey, Protocol::Table)?
      return unless @share_tables
      return unless (origin = query.columns.first?.try(&.table)) && (table = table(origin))
      return unless table.columns.size == query.columns.size
      key = table_key(origin)
      context = Protocol::Identifier.new(key[1], key[0])
      matches = table.columns.zip(query.columns).all? do |expected, actual|
        source = actual.table
        source && !actual.embed_table && table_key(source) == key &&
          expected.name == actual.name && (actual.original_name.empty? || actual.original_name == expected.name) &&
          compatible_type?(expected, actual, context)
      end
      {key, table} if matches
    end

    private def compatible_type?(expected, actual, table) : Bool
      expected.not_null == actual.not_null && @mapper.resolve(expected, table) == @mapper.resolve(actual)
    rescue Error
      # An explicit query cast may make an otherwise unsupported table type valid.
      false
    end

    private def column_comment(column : Protocol::Column) : String
      return column.comment unless column.comment.empty?
      if origin = column.embed_table
        return table(origin).try(&.comment) || ""
      end
      origin = column.table
      return "" unless origin && (table = table(origin))
      name = column.original_name.empty? ? column.name : column.original_name
      table.columns.find { |field| field.name == name }.try(&.comment) || ""
    end

    private def complete_table_comment(columns : Array(Protocol::Column)) : String
      return "" unless (origin = columns.first?.try(&.table)) && (table = table(origin))
      return "" unless table.columns.size == columns.size
      key = table_key(origin)
      return "" unless columns.all? { |column| (source = column.table) && !column.embed_table && table_key(source) == key }
      names = columns.map { |column| column.original_name.empty? ? column.name : column.original_name }
      names.sort == table.columns.map(&.name).sort ? table.comment : ""
    end

    private def emit_model(name, fields, types, comments, comment = "", *, kind)
      raise Error.new("#{kind} #{name} is duplicated") unless @names.add?(name)
      io = @declarations
      Documentation.emit(io, comment, "  ")
      io << "  struct #{name}\n"
      fields.zip(types).each_with_index do |(field, type), index|
        Documentation.emit(io, comments[index], "    ")
        io << "    getter #{field} : #{type}\n"
      end
      io << "\n    def initialize("
      io << fields.zip(types).map { |field, type| "@#{field} : #{type}" }.join(", ")
      io << ")\n    end\n  end\n\n"
    end

    private def register_table_model(name, key) : Bool
      if previous = @emitted_tables[name]?
        raise Error.new("Table result type #{name} is ambiguous") unless previous == key
        return false
      end
      if @names.includes?(name)
        raise Error.new("Table result type #{name} collides with a query result type or parameter record")
      end
      @emitted_tables[name] = key
      true
    end

    private def table_model_name(key)
      schema, name = key
      prefix = schema == @default_schema ? "" : table_constant(schema)
      @naming.type("#{prefix}#{table_constant(name)}Row")
    end

    private def table_constant(name)
      value = Names.constant(Names.field(name, "record"))
      value[0].ascii_number? ? "Record#{value}" : value
    end

    private def embedded_table(origin : Protocol::Identifier) : EmbeddedTable
      raise Error.new("sqlc.embed requires the database catalog") unless @catalog
      key = table_key(origin)
      @embedded_tables[key] ||= begin
        schema, table_name = key
        table = @tables[key]? || raise Error.new("Embedded table #{schema}.#{table_name} was not found in the catalog")
        raise Error.new("Cannot embed a table without columns") if table.columns.empty?
        witness_index = table.columns.index(&.not_null)
        unless witness_index
          raise Error.new("Cannot detect a missing embedded #{schema}.#{table_name} row: the table needs a non-null column")
        end
        name = table_model_name(key)
        context = Protocol::Identifier.new(table_name, schema)
        if register_table_model(name, key)
          fields = @naming.fields(table.columns.map(&.name), "column")
          types = table.columns.map { |column| @mapper.map(column, context) }
          emit_model(name, fields, types, table.columns.map(&.comment), table.comment, kind: "Table result type")
        end
        # Crystal type names are case-sensitive, but their underscored forms can match.
        base = "__crsql_read_#{name.underscore}"
        reader = base
        suffix = 2
        until @reader_names.add?(reader)
          reader = "#{base}_#{suffix}"
          suffix += 1
        end
        emit_embedded_reader(name, reader, table, context, witness_index)
        EmbeddedTable.new(name, reader)
      end
    end

    private def emit_embedded_reader(name, reader, table, context, witness_index)
      io = @readers
      variables = table.columns.map_with_index { |_, index| "__value_#{index}" }
      io << "    private def #{reader}(rs : DB::ResultSet) : #{name}?\n"
      table.columns.zip(variables).each do |column, variable|
        io << "      #{variable} = #{@mapper.raw_read(column, "rs", context, optional: true)}\n"
      end
      io << "      if #{variables[witness_index]}.nil?\n"
      io << "        return nil if #{variables.map { |variable| "#{variable}.nil?" }.join(" && ")}\n"
      io << "        raise DB::Error.new(#{("Unexpected null presence column in embedded #{context.schema}.#{context.name}").inspect})\n"
      io << "      end\n"
      reads = table.columns.zip(variables).map do |column, variable|
        value = column.not_null ? "#{variable}.not_nil!" : variable
        @mapper.decode(column, value, context)
      end
      io << "      #{name}.new(#{reads.join(", ")})\n    end\n\n"
    end
  end
end
