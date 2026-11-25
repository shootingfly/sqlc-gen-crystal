module CrSQL
  class Generator
    COMMANDS         = %w(:one :many :exec :execrows :execresult :execlastid :batchone :batchmany :batchexec :copyfrom)
    RESERVED_METHODS = %w(initialize db transaction with_transaction with_timeout statement_timeout with_observer observer with_cancellation cancellation class clone dup hash inspect itself object_id same? tap to_s try)

    def initialize(@request : Protocol::Request)
      @options = @request.options
      @naming = Naming.new(@options.rename)
      @model_names = Set(String).new
      @mapper = TypeMapper.new(@options, @request.catalog, @request.settings.engine)
      @emitted_tables = {} of String => String
      @embedded_readers = {} of String => String
      @catalog_tables = {} of Tuple(String, String) => Protocol::Table
      @query_method_names = {} of String => String
      @query_result_names = Set(String).new
      @uses_copy = false
    end

    def generate : Hash(String, String)
      unless %w(postgresql mysql sqlite).includes?(@request.settings.engine)
        raise Error.new("Only PostgreSQL, MySQL and SQLite are supported")
      end
      Names.validate_module(@options.module_name)
      @emitted_tables.clear
      @model_names.clear
      @embedded_readers.clear
      @uses_copy = false
      @mapper = TypeMapper.new(@options, @request.catalog, @request.settings.engine)
      index_catalog
      index_query_names

      unless @options.mysql_unsigned_insert_ids.empty?
        raise Error.new("mysql_unsigned_insert_ids is only supported with MySQL") unless @request.settings.engine == "mysql"
        names = @options.mysql_unsigned_insert_ids
        raise Error.new("Duplicate mysql_unsigned_insert_ids query") unless names.uniq.size == names.size
        names.each do |name|
          query = @request.queries.find { |candidate| candidate.name == name } || raise Error.new("Unknown mysql_unsigned_insert_ids query #{name.inspect}")
          unless query.insert_into_table && %w(:exec :execrows :execresult :execlastid).includes?(query.cmd)
            raise Error.new("mysql_unsigned_insert_ids #{name} requires an INSERT execution query")
          end
        end
      end

      @options.nullable_results.each do |query_name, columns|
        query = @request.queries.find { |candidate| candidate.name == query_name }
        raise Error.new("Unknown nullable_results query #{query_name.inspect}") unless query
        raise Error.new("Duplicate nullable_results column in #{query_name}") unless columns.uniq.size == columns.size
        columns.each do |name|
          unless query.columns.count { |column| column.name == name } == 1
            raise Error.new("nullable_results #{query_name}.#{name} must identify exactly one result column")
          end
        end
      end
      used = Set(String).new
      models = String::Builder.new
      queries = String::Builder.new
      @request.queries.each do |original_query|
        query = original_query.with_nullable_results(@options.nullable_results[original_query.name]? || [] of String)
        begin
          method_name = @query_method_names[query.name]
          if RESERVED_METHODS.includes?(method_name) || !used.add?(method_name)
            raise Error.new("Query method #{method_name.inspect} is duplicated or reserved")
          end
          result_name = @naming.type("#{Names.constant(method_name)}Row")
          if !used.add?("type:#{result_name}")
            raise Error.new("Query result type #{result_name} is duplicated")
          end
          unless COMMANDS.includes?(query.cmd)
            raise Error.new("Unsupported query annotation #{query.cmd.inspect}")
          end
          emit(query, method_name, models, queries)
        rescue ex : Error
          raise Error.new("#{query.filename}: query #{query.name}: #{ex.message}")
        end
      end

      reserved = used.select(&.starts_with?("type:")).map { |name| name.sub(/\Atype:/, "") }.to_set
      reserved.concat(@emitted_tables.keys)
      @request.queries.each do |query|
        reserved << @naming.type("#{Names.constant(Names.method_name(query.name))}Params") if params_record?(query)
      end
      reserved.concat(TypeMapper::TYPES.values.map { |name| name.split("::").first })
      reserved.concat(TypeMapper::MYSQL_TYPES.values.map { |name| name.split("::").first }) if @request.settings.engine == "mysql"
      reserved.concat(%w(MySQLJSONConverter Queries QueryEvent QueryObserver Array Enum Nil Object DB PG JSON UUID))
      reserved << "ArrayBuffer" if @mapper.uses_arrays
      reserved << "SQLiteTimeConverter" if @mapper.uses_precise_time
      reserved.concat(%w(BigDecimal MySQLDecimalConverter)) if @mapper.uses_precise_decimal
      reserved.concat(%w(CancellationToken QueryCancelled QueryTimeout QueryCancellationError SQLiteControlState MySQLQueryControl)) unless @request.settings.engine == "postgresql"
      enums = @mapper.enums.generate(reserved)
      contents = String.build do |io|
        io << "# Generated by crsql #{VERSION}. DO NOT EDIT.\n"
        io << "require \"db\"\nrequire #{{"postgresql" => "pg", "mysql" => "mysql", "sqlite" => "sqlite3"}[@request.settings.engine].inspect}\nrequire \"log\"\n\n"
        if @request.settings.engine == "mysql"
          io << RuntimeMySQL::AUTH << "\n" << RuntimeMySQL::TYPES << "\n" << RuntimeMySQL::TIME << "\n" << RuntimeMySQL::STATEMENTS << "\n" << RuntimeMySQL::PACKETS << "\n"
          io << "require \"json\"\n" if @mapper.uses_json
          io << "require \"big\"\n" if @mapper.uses_precise_decimal
        end
        io << RuntimeControl::MYSQL_DRIVER << "\n" if @request.settings.engine == "mysql"
        io << RuntimeControl::SQLITE_DRIVER << "\n" if @request.settings.engine == "sqlite"
        @options.requires.each { |path| io << "require #{path.inspect}\n" }
        emit_copy_finish(io) if @uses_copy
        emit_array_reader(io) if @mapper.uses_arrays
        io << "module #{@options.module_name}\n"
        io << RuntimeQueries::OBSERVATION
        io << RuntimeControl::COMMON unless @request.settings.engine == "postgresql"
        io << RuntimeControl::SQLITE_STATE if @request.settings.engine == "sqlite"
        io << RuntimeControl::MYSQL_QUERY if @request.settings.engine == "mysql"
        io << RuntimeMySQL::JSON_CONVERTER if @mapper.uses_json
        io << RuntimeMySQL::DECIMAL_CONVERTER if @mapper.uses_precise_decimal
        io << RuntimeTypes::SQLITE_PRECISE_TIME if @mapper.uses_precise_time
        io << enums
        io << RuntimeTypes::TIME if @mapper.uses_time
        io << "  def self.open(uri : String, *, observer : QueryObserver? = nil, &)\n"
        io << "    DB.open(uri) do |database|\n"
        io << "      yield Queries.new(database, observer: observer)\n    end\n  end\n\n"
        io << models.to_s
        io << "  class Queries\n"
        io << {"postgresql" => RuntimeQueries::SETUP, "mysql" => RuntimeQueries::MYSQL_SETUP, "sqlite" => RuntimeQueries::SQLITE_SETUP}[@request.settings.engine]
        emit_converters(io) if @mapper.uses_converters || !@mapper.enums.used.empty?
        emit_enum_array_decoder(io) if @mapper.uses_enum_arrays
        emit_array_decoder(io) if @mapper.uses_arrays
        emit_array_bind(io) if @mapper.uses_array_bind
        emit_copy_helpers(io) if @uses_copy
        @embedded_readers.each_value { |reader| io << reader }
        io << queries.to_s
        io << "  end\nend\n"
      end
      {"queries.cr" => contents}
    end

    private def emit(query, method_name, models, queries)
      if @request.settings.engine != "postgresql" && query.cmd == ":copyfrom"
        raise Error.new(":copyfrom is only supported with PostgreSQL")
      end
      if @request.settings.engine == "postgresql" && query.cmd == ":execlastid"
        raise Error.new(":execlastid is only supported with MySQL or SQLite")
      end
      params = query.params.sort_by(&.number)
      unless params.map(&.number) == (1..params.size).to_a
        raise Error.new("Parameter positions must be contiguous and unique, starting at 1")
      end
      param_names = @naming.fields(params.map(&.column.name), "arg")
      param_types = params.map { |param| parameter_type(param.column) }
      fields = @naming.fields(query.columns.map(&.name), "column")
      types = query.columns.map do |column|
        raise Error.new("sqlc.slice is only supported in query parameters") if column.is_sqlc_slice
        column.embed_table ? embedded_type(column, models) : @mapper.map(column)
      end
      returns_rows = %w(:one :many :batchone :batchmany).includes?(query.cmd)
      if returns_rows && fields.empty?
        raise Error.new("Row-returning queries must have result columns")
      elsif !returns_rows && !fields.empty?
        raise Error.new("Use :one or :many for statements with result columns")
      end

      row_type = @naming.type("#{Names.constant(method_name)}Row")
      if returns_rows
        shared = shared_row(query)
        emit_model = true
        if shared
          row_type, identity = shared
          emit_model = register_table_model(row_type, identity)
        end
        if emit_model
          if shared
            table = catalog_table(query.columns.first.table.not_nil!).not_nil!
            emit_model(models, row_type, fields, types, table.columns.map(&.comment), table.comment)
          else
            emit_model(models, row_type, fields, types, query.columns.map { |column| column_comment(column) }, complete_table_comment(query.columns))
          end
        end
      end

      constant = "#{method_name.upcase}_SQL"
      queries << "    #{constant} = #{query.text.inspect}\n\n"
      signature = params.empty? ? "" : "*, " + param_names.zip(param_types).map { |name, type| "#{name} : #{type}" }.join(", ")
      result_set = "__sqlc_rs"
      while param_names.includes?(result_set)
        result_set += "_"
      end
      executor = "__crsql_executor"
      while param_names.includes?(executor)
        executor += "_"
      end
      reads = query.columns.map do |column|
        if column.embed_table
          row_type_name = embedded_type(column, models).sub(/\?\z/, "")
          read = "#{embedded_reader_name(row_type_name)}(#{result_set})"
          column.not_null ? "#{read}.not_nil!" : read
        else
          @mapper.read(column, result_set)
        end
      end.join(", ")
      if params_record?(query)
        params_type = @naming.type("#{Names.constant(method_name)}Params")
        if @query_result_names.includes?(params_type) || @emitted_tables.has_key?(params_type)
          raise Error.new("Parameter record #{params_type} conflicts with a result type")
        end
        emit_model(models, params_type, param_names, param_types, params.map { |param| column_comment(param.column) })
        if query.cmd == ":copyfrom"
          emit_copy_method(queries, query, method_name, params_type, params, param_names)
          return
        elsif batch?(query)
          emit_batch_methods(queries, query, method_name, params_type, params, param_names, row_type, constant, reads, result_set)
          return
        else
          emit_params_overloads(queries, query, method_name, params_type, param_names, row_type)
        end
      end
      setup, statement, arguments = query_arguments(query, params, param_names, constant, param_names)
      case query.cmd
      when ":one"
        emit_row_method(queries, query, method_name, signature, row_type, "query_one", statement, arguments, reads, result_set, row_type, setup, executor)
        emit_row_method(queries, query, "#{method_name}?", signature, "#{row_type}?", "query_one?", statement, arguments, reads, result_set, row_type, setup, executor)
      when ":many"
        emit_row_method(queries, query, method_name, signature, "Array(#{row_type})", "query_all", statement, arguments, reads, result_set, row_type, setup, executor)
        block_signature = signature.empty? ? "&" : "#{signature}, &"
        emit_observed_method(queries, query, method_name, block_signature, "Nil") do |body|
          body << setup
          body << "      #{execution_call(query)} do |#{executor}|\n"
          body << "        #{executor}.query_each(#{statement}#{arguments}) do |#{result_set}|\n"
          body << "          yield #{row_type}.new(#{reads})\n        end\n        nil\n      end\n"
        end
      when ":exec", ":execrows", ":execresult", ":execlastid"
        return_type = execution_result_type(query)
        emit_observed_method(queries, query, method_name, signature, return_type) do |body|
          body << setup
          body << "      #{execution_call(query)} do |#{executor}|\n"
          action = unsigned_insert_id?(query) ? "as(MySql::Connection).__crsql_exec_unsigned" : "exec"
          body << "        #{executor}.#{action}(#{statement}#{arguments})"
          body << ".rows_affected" if query.cmd == ":execrows"
          body << ".last_insert_id" if query.cmd == ":execlastid"
          body << "\n"
          body << "        nil\n" if query.cmd == ":exec"
          body << "      end\n"
        end
      end
    end

    private def unsigned_insert_id?(query) : Bool
      @request.settings.engine == "mysql" && @options.mysql_unsigned_insert_ids.includes?(query.name)
    end

    private def execution_result_type(query) : String
      case query.cmd
      when ":execlastid" then unsigned_insert_id?(query) ? "UInt64" : "Int64"
      when ":execresult" then unsigned_insert_id?(query) ? "MySql::UnsignedExecResult" : "DB::ExecResult"
      when ":execrows"   then "Int64"
      when ":exec"       then "Nil"
      else                    raise Error.new("Unsupported execution command #{query.cmd}")
      end
    end

    private def execution_call(query)
      return "__crsql_execute" unless @request.settings.engine == "mysql"
      columns = query.columns + query.params.map(&.column)
      temporal = columns.any? do |column|
        if origin = column.embed_table
          catalog_table(origin).try(&.columns.any? { |field| %w(date datetime timestamp).includes?(field.type.name.downcase) }) || false
        else
          %w(date datetime timestamp).includes?(column.type.name.downcase)
        end
      end
      "__crsql_execute(read_only: #{SQL.read_only?(query.text)}#{temporal ? ", temporal: true" : ""}#{unsigned_insert_id?(query) ? ", unsigned_insert_id: true" : ""})"
    end

    private def emit_observed_method(io, query, name, signature, return_type, &)
      emit_query_doc(io, query)
      io << "    def #{name}(#{signature}) : #{return_type}\n"
      io << "      __crsql_observe(#{query.name.inspect}) do\n"
      body = String.build { |buffer| yield buffer }
      io << body.gsub(/^/m, "  ")
      io << "      end\n    end\n\n"
    end

    private def batch?(query)
      %w(:batchone :batchmany :batchexec).includes?(query.cmd)
    end

    private def params_record?(query)
      batch?(query) || query.cmd == ":copyfrom" || (@options.emit_params_struct && !query.params.empty?)
    end

    private def emit_params_overloads(io, query, method_name, params_type, names, row_type)
      arguments = names.map { |name| "#{name}: params.#{name}" }.join(", ")
      return_type = case query.cmd
                    when ":one"                                             then row_type
                    when ":many"                                            then "Array(#{row_type})"
                    when ":exec", ":execrows", ":execlastid", ":execresult" then execution_result_type(query)
                    else                                                         raise Error.new("Unsupported parameter record command #{query.cmd}")
                    end
      emit_query_doc(io, query)
      io << "    def #{method_name}(params : #{params_type}) : #{return_type}\n"
      io << "      self.#{method_name}(#{arguments})\n    end\n\n"
      if query.cmd == ":one"
        emit_query_doc(io, query)
        io << "    def #{method_name}?(params : #{params_type}) : #{row_type}?\n"
        io << "      self.#{method_name}?(#{arguments})\n    end\n\n"
      elsif query.cmd == ":many"
        emit_query_doc(io, query)
        io << "    def #{method_name}(params : #{params_type}, &) : Nil\n"
        io << "      self.#{method_name}(#{arguments}) do |row|\n        yield row\n      end\n    end\n\n"
      end
    end

    private def emit_query_doc(io, query)
      query.comments.each do |comment|
        comment.gsub("\r\n", "\n").gsub('\r', '\n').each_line { |line| io << "    # #{line}\n" }
      end
      io << "    # Source: #{query.filename.inspect}\n" unless query.filename.empty?
      if @options.emit_sql_as_comment
        io << "    #\n    # ```sql\n"
        query.text.gsub("\r\n", "\n").gsub('\r', '\n').each_line { |line| io << "    # #{line}\n" }
        io << "    # ```\n"
      end
    end

    private def emit_copy_method(io, query, method_name, params_type, params, names)
      raise Error.new(":copyfrom does not support sqlc.slice") if params.any?(&.column.is_sqlc_slice)
      plan = SQL.copy_plan(query, @request.catalog.try(&.default_schema) || "public")
      @uses_copy = true
      values = plan.parameters.map do |number|
        index = params.index { |param| param.number == number }.not_nil!
        @mapper.bind(params[index].column, "__crsql_item.#{names[index]}")
      end
      execution = String.build do |body|
        body << "      __crsql_execute(transactional: true) do |__crsql_executor|\n"
        body << "        __crsql_writer = __crsql_executor.as(PG::Connection).exec_copy(#{plan.statement.inspect})\n"
        body << "        begin\n          __crsql_write_copy(__crsql_writer, items) do |__crsql_io, __crsql_item|\n"
        values.each_with_index do |value, index|
          body << "            __crsql_io << '\\t'\n" if index > 0
          body << "            __crsql_copy_field(__crsql_io, #{value})\n"
        end
        body << "            __crsql_io << '\\n'\n          end\n"
        body << "          __crsql_writer.__crsql_finish\n        ensure\n          __crsql_writer.close\n        end\n"
        body << "      end\n"
      end
      emit_observed_method(io, query, method_name, "items : Enumerable(#{params_type})", "Int64") do |body|
        body << "      begin\n"
        body << execution.gsub(/^/m, "  ")
        body << "      rescue DB::Rollback\n        0_i64\n      end\n"
      end
    end

    private def emit_copy_finish(io)
      # crystal-pg's public close discards CommandComplete's affected-row count.
      # Keep the extension local to COPY completion and preserve its cleanup state.
      io << <<-CRYSTAL
      class PG::CopyResult
        def __crsql_finish : Int64
          raise DB::Error.new("COPY writer is already closed") if closed?
          begin
            @connection.send_copy_done_message
            result = @connection.expect_frame(PQ::Frame::CommandComplete)
            @connection.expect_frame(PQ::Frame::ReadyForQuery)
            result.rows_affected
          ensure
            @closed = true
          end
        end
      end

      CRYSTAL
    end

    private def emit_copy_helpers(io)
      io << <<-'CRYSTAL'
          private def __crsql_write_copy(writer : PG::CopyResult, items : Enumerable, &)
            buffer = IO::Memory.new
            items.each do |item|
              yield buffer, item
              if buffer.size >= 16_384
                writer.write(buffer.to_slice)
                # Don't retain an unusually large row's buffer for the rest of the import.
                if buffer.size > 32_768
                  buffer = IO::Memory.new
                else
                  buffer.clear
                end
              end
            end
            writer.write(buffer.to_slice) unless buffer.empty?
          end

          private def __crsql_copy_field(io : IO, value : Nil)
            io << "\\N"
          end

          private def __crsql_copy_field(io : IO, value)
            __crsql_copy_text(value).each_char do |char|
              case char
              when '\\' then io << "\\\\"
              when '\t' then io << "\\t"
              when '\n' then io << "\\n"
              when '\r' then io << "\\r"
              else io << char
              end
            end
          end

          private def __crsql_copy_text(value : Bytes) : String
            "\\x" + value.hexstring
          end

          private def __crsql_copy_text(value : Time) : String
            Time::Format::RFC_3339.format(value, fraction_digits: 9)
          end

          private def __crsql_copy_text(value : PG::Interval) : String
            "#{value.months} months #{value.days} days #{value.microseconds} microseconds"
          end

          private def __crsql_copy_text(value : Enum) : String
            value.value.to_s
          end

          private def __crsql_copy_text(value : Array) : String
            String.build do |io|
              io << '{'
              value.each_with_index do |item, index|
                io << ',' if index > 0
                __crsql_copy_array_item(io, item)
              end
              io << '}'
            end
          end

          private def __crsql_copy_text(value) : String
            value.to_s
          end

          private def __crsql_copy_array_item(io : IO, value : Nil)
            io << "NULL"
          end

          private def __crsql_copy_array_item(io : IO, value : Array)
            io << __crsql_copy_text(value)
          end

          private def __crsql_copy_array_item(io : IO, value)
            io << '"'
            __crsql_copy_text(value).each_char do |char|
              io << '\\' if char == '\\' || char == '"'
              io << char
            end
            io << '"'
          end

      CRYSTAL
    end

    private def parameter_type(column)
      type = @mapper.map(column)
      column.is_sqlc_slice ? "Array(#{type})" : type
    end

    private def query_arguments(query, params, values, constant, names)
      element = "__crsql_element"
      while names.includes?(element)
        element += "_"
      end
      bindings = params.zip(values).map do |param, value|
        if param.column.is_sqlc_slice
          binding = @mapper.bind(param.column, element)
          binding == element ? value : "#{value}.map { |#{element}| #{binding} }"
        else
          @mapper.bind(param.column, value)
        end
      end
      unless params.any?(&.column.is_sqlc_slice)
        return {"", constant, bindings.empty? ? "" : ", " + bindings.join(", ")}
      end
      return positional_slice_arguments(query, params, bindings, values, names) unless @request.settings.engine == "postgresql"
      prefix = "__crsql_dynamic"
      while names.any?(&.starts_with?(prefix))
        prefix += "_"
      end
      setup = String.build do |io|
        params.each_with_index do |param, index|
          io << "      raise ArgumentError.new(#{("sqlc.slice parameter #{param.column.name} must not be empty").inspect}) if #{values[index]}.empty?\n" if param.column.is_sqlc_slice
          io << "      #{prefix}_value_#{index} = #{bindings[index]}\n"
        end
        union = params.map_with_index do |param, index|
          "typeof(#{prefix}_value_#{index}#{param.column.is_sqlc_slice ? ".first" : ""})"
        end.join(" | ")
        io << "      #{prefix}_args = [] of #{union}\n"
        params.each_with_index do |param, index|
          io << "      #{prefix}_slot_#{param.number} = #{prefix}_args.size + 1\n"
          io << "      #{prefix}_args.#{param.column.is_sqlc_slice ? "concat" : "push"}(#{prefix}_value_#{index})\n"
        end
        io << "      raise ArgumentError.new(\"PostgreSQL supports at most 65535 bind parameters\") if #{prefix}_args.size > 65535\n"
        io << "      #{prefix}_sql = String.build do |#{prefix}_io|\n"
        cursor = 0
        seen = Set(Int32).new
        SQL.tokens(query.text).each do |token|
          next unless number = token.parameter
          param_index = params.index { |param| param.number == number } || raise Error.new("Unknown parameter $#{number}")
          seen << number
          io << "        #{prefix}_io << #{query.text.byte_slice(cursor, token.offset - cursor).inspect}\n"
          if params[param_index].column.is_sqlc_slice
            io << "        #{prefix}_value_#{param_index}.each_index do |#{prefix}_index|\n"
            io << "          #{prefix}_io << \", \" if #{prefix}_index > 0\n"
            io << "          #{prefix}_io << '$' << (#{prefix}_slot_#{number} + #{prefix}_index)\n        end\n"
          else
            io << "        #{prefix}_io << '$' << #{prefix}_slot_#{number}\n"
          end
          cursor = token.offset + token.size
        end
        raise Error.new("Query parameter metadata does not match its placeholders") unless seen.size == params.size
        io << "        #{prefix}_io << #{query.text.byte_slice(cursor).inspect}\n      end\n"
      end
      {setup, "#{prefix}_sql", ", args: #{prefix}_args"}
    end

    private def positional_slice_arguments(query, params, bindings, values, names)
      prefix = "__crsql_dynamic"
      while names.any?(&.starts_with?(prefix))
        prefix += "_"
      end
      sqlite = @request.settings.engine == "sqlite"
      slot = 0
      placeholders = SQL.tokens(query.text, mysql: !sqlite, sqlite: sqlite).select { |token| token.text == "?" }.map do |token|
        digits = sqlite ? /\A[0-9]+/.match(query.text.byte_slice(token.offset + 1)).try(&.[0]) : nil
        # SQLite emits repeated slice placeholders without a numeric suffix.
        # Resolve their compiler marker against metadata instead of allocating
        # a fresh slot for each occurrence of the same named parameter.
        marker = sqlite ? /\/\*SLICE:([^*]+)\*\/\s*\z/.match(query.text.byte_slice(0, token.offset)) : nil
        number = if marker
                   parameter = params.find { |param| param.column.is_sqlc_slice && param.column.name == marker[1] }
                   raise Error.new("Unknown sqlc.slice parameter #{marker[1].inspect}") unless parameter
                   parameter.number
                 else
                   digits ? digits.to_i : slot + 1
                 end
        slot = Math.max(slot, number)
        {SQL::Token.new("?", token.offset, 1 + (digits.try(&.bytesize) || 0)), number - 1}
      end
      unless placeholders.map { |_, index| index + 1 }.uniq.sort == params.map(&.number)
        raise Error.new("Query parameter metadata does not match its positional placeholders")
      end
      setup = String.build do |io|
        params.each_with_index do |param, index|
          if param.column.is_sqlc_slice
            io << "      raise ArgumentError.new(#{("sqlc.slice parameter #{param.column.name} must not be empty").inspect}) if #{values[index]}.empty?\n"
          end
          io << "      #{prefix}_value_#{index} = #{bindings[index]}\n"
        end
        union = params.map_with_index do |param, index|
          "typeof(#{prefix}_value_#{index}#{param.column.is_sqlc_slice ? ".first" : ""})"
        end.join(" | ")
        io << "      #{prefix}_args = [] of #{union}\n"
        placeholders.each do |_, index|
          param = params[index]
          io << "      #{prefix}_args.#{param.column.is_sqlc_slice ? "concat" : "push"}(#{prefix}_value_#{index})\n"
        end
        io << "      raise ArgumentError.new(\"MySQL supports at most 65535 bind parameters\") if #{prefix}_args.size > 65535\n" unless sqlite
        io << "      #{prefix}_sql = String.build do |#{prefix}_io|\n"
        cursor = 0
        placeholders.each do |token, index|
          io << "        #{prefix}_io << #{query.text.byte_slice(cursor, token.offset - cursor).inspect}\n"
          io << "        #{prefix}_io << '?'\n"
          if params[index].column.is_sqlc_slice
            io << "        (#{prefix}_value_#{index}.size - 1).times { #{prefix}_io << \", ?\" }\n"
          end
          cursor = token.offset + token.size
        end
        io << "        #{prefix}_io << #{query.text.byte_slice(cursor).inspect}\n      end\n"
      end
      {setup, "#{prefix}_sql", ", args: #{prefix}_args"}
    end

    private def emit_batch_methods(io, query, method_name, params_type, params, names, row_type, constant, reads, result_set)
      operation, result_type = case query.cmd
                               when ":batchone"  then {"query_one", row_type}
                               when ":batchmany" then {"query_all", "Array(#{row_type})"}
                               else                   {"exec", "DB::ExecResult"}
                               end
      values = names.map { |name| "__crsql_item.#{name}" }
      setup, statement, args = query_arguments(query, params, values, constant, [] of String)
      variants = query.cmd == ":batchone" ? [false, true] : [false]
      variants.each do |optional|
        name = optional ? "#{method_name}?" : method_name
        type = optional ? "#{result_type}?" : result_type
        action = optional ? "query_one?" : operation
        {false, true}.each do |block|
          emit_observed_method(io, query, name, "items : Enumerable(#{params_type})#{block ? ", &" : ""}", block ? "Nil" : "Array(#{type})") do |body|
            body << "      __crsql_results = [] of #{type}\n" unless block
            body << "      items.each do |__crsql_item|\n"
            body << setup.gsub(/^/m, "  ") unless setup.empty?
            body << "        __crsql_result = #{execution_call(query)} do |__crsql_executor|\n"
            body << "          __crsql_executor.#{action}(#{statement}#{args})"
            if operation == "exec"
              body << "\n"
            else
              body << " do |#{result_set}|\n            #{row_type}.new(#{reads})\n          end\n"
            end
            body << "        end\n"
            body << (block ? "        yield __crsql_result\n" : "        __crsql_results << __crsql_result\n")
            body << "      end\n      #{block ? "nil" : "__crsql_results"}\n"
          end
        end
      end
    end

    # Reuse only an entire table shape with proven column origins. Projections and
    # outer-join nullability changes retain independent query result structures.
    private def shared_row(query) : Tuple(String, String)?
      return nil unless @options.emit_table_models
      catalog = @request.catalog
      return nil unless catalog && !query.columns.empty?
      return nil if query.columns.any?(&.embed_table)
      origin = query.columns.first.table
      return nil unless origin && (table = catalog_table(origin))
      return nil unless table.columns.size == query.columns.size
      schema_name = origin.schema.empty? ? catalog.default_schema : origin.schema
      context = Protocol::Identifier.new(table.rel.name, schema_name)
      matches = table.columns.zip(query.columns).all? do |expected, actual|
        source = actual.table
        source && source.name == table.rel.name &&
          (source.schema.empty? ? catalog.default_schema : source.schema) == schema_name &&
          expected.name == actual.name && (actual.original_name.empty? || actual.original_name == expected.name) && compatible_type?(expected, actual, context)
      end
      matches ? {table_model_name(schema_name, table.rel.name), "#{schema_name}.#{table.rel.name}"} : nil
    end

    private def index_catalog
      @catalog_tables.clear
      @request.catalog.try(&.schemas.each do |schema|
        schema.tables.each do |table|
          @catalog_tables[{schema.name, table.rel.name}] = table
        end
      end)
    end

    private def index_query_names
      @query_method_names.clear
      @query_result_names.clear
      @request.queries.each do |query|
        begin
          method_name = Names.method_name(query.name)
          @query_method_names[query.name] = method_name
          @query_result_names << @naming.type("#{Names.constant(method_name)}Row")
        rescue ex : Error
          raise Error.new("#{query.filename}: query #{query.name}: #{ex.message}")
        end
      end
    end

    private def catalog_table(origin : Protocol::Identifier) : Protocol::Table?
      catalog = @request.catalog
      return nil unless catalog
      schema_name = origin.schema.empty? ? catalog.default_schema : origin.schema
      @catalog_tables[{schema_name, origin.name}]?
    end

    private def column_comment(column : Protocol::Column) : String
      return column.comment unless column.comment.empty?
      if origin = column.embed_table
        return catalog_table(origin).try(&.comment) || ""
      end
      origin = column.table
      return "" unless origin && (table = catalog_table(origin))
      name = column.original_name.empty? ? column.name : column.original_name
      table.columns.find { |field| field.name == name }.try(&.comment) || ""
    end

    private def complete_table_comment(columns : Array(Protocol::Column)) : String
      first = columns.first?
      return "" unless first && (origin = first.table) && (table = catalog_table(origin))
      return "" unless table.columns.size == columns.size
      default_schema = @request.catalog.not_nil!.default_schema
      schema_name = origin.schema.empty? ? default_schema : origin.schema
      same_table = columns.all? do |column|
        source = column.table
        source && !column.embed_table && source.name == origin.name &&
          (source.schema.empty? ? default_schema : source.schema) == schema_name
      end
      return "" unless same_table
      names = columns.map { |column| column.original_name.empty? ? column.name : column.original_name }
      names.sort == table.columns.map(&.name).sort ? table.comment : ""
    end

    private def emit_model(io, name, fields, types, comments = [] of String, comment = "")
      raise Error.new("Result or parameter type #{name} is duplicated") unless @model_names.add?(name)
      Documentation.emit(io, comment, "  ")
      io << "  struct #{name}\n"
      fields.zip(types).each_with_index do |(field, type), index|
        Documentation.emit(io, comments[index]? || "", "    ")
        io << "    getter #{field} : #{type}\n"
      end
      io << "\n    def initialize("
      io << fields.zip(types).map { |field, type| "@#{field} : #{type}" }.join(", ")
      io << ")\n    end\n  end\n\n"
    end

    private def register_table_model(name, identity) : Bool
      if @query_result_names.includes?(name)
        raise Error.new("Table result type #{name} collides with a query result type")
      end
      if previous = @emitted_tables[name]?
        raise Error.new("Table result type #{name} is ambiguous") unless previous == identity
        false
      else
        @emitted_tables[name] = identity
        true
      end
    end

    private def table_model_name(schema, name)
      default_schema = @request.catalog.try(&.default_schema) || "public"
      prefix = schema == default_schema ? "" : table_constant(schema)
      @naming.type("#{prefix}#{table_constant(name)}Row")
    end

    private def table_constant(name)
      value = Names.constant(Names.field(name, "record"))
      value[0].ascii_number? ? "Record#{value}" : value
    end

    private def embedded_reader_name(name)
      "__crsql_read_#{name.underscore}"
    end

    private def embedded_type(column, models) : String
      origin = column.embed_table.not_nil!
      catalog = @request.catalog || raise Error.new("sqlc.embed requires the database catalog")
      schema_name = origin.schema.empty? ? catalog.default_schema : origin.schema
      table = catalog_table(origin)
      raise Error.new("Embedded table #{schema_name}.#{origin.name} was not found in the catalog") unless table
      raise Error.new("Cannot embed a table without columns") if table.columns.empty?
      unless table.columns.any?(&.not_null)
        raise Error.new("Cannot detect a missing embedded #{schema_name}.#{origin.name} row: the table needs a non-null column")
      end
      name = table_model_name(schema_name, origin.name)
      fields = @naming.fields(table.columns.map(&.name), "column")
      context = Protocol::Identifier.new(origin.name, schema_name)
      types = table.columns.map { |field| @mapper.map(field, context) }
      if register_table_model(name, "#{schema_name}.#{origin.name}")
        emit_model(models, name, fields, types, table.columns.map(&.comment), table.comment)
      end
      unless @embedded_readers.has_key?(name)
        @embedded_readers[name] = build_embedded_reader(name, table, schema_name)
      end
      column.not_null ? name : "#{name}?"
    end

    private def build_embedded_reader(name, table, schema_name)
      variables = table.columns.map_with_index { |_, index| "__value_#{index}" }
      witness_index = table.columns.index(&.not_null).not_nil!
      context = Protocol::Identifier.new(table.rel.name, schema_name)
      String.build do |io|
        io << "    private def #{embedded_reader_name(name)}(rs : DB::ResultSet) : #{name}?\n"
        table.columns.zip(variables).each do |column, variable|
          io << "      #{variable} = #{@mapper.raw_read(column, "rs", context, optional: true)}\n"
        end
        io << "      if #{variables[witness_index]}.nil?\n"
        io << "        return nil if #{variables.map { |variable| "#{variable}.nil?" }.join(" && ")}\n"
        io << "        raise DB::Error.new(#{("Unexpected null presence column in embedded #{schema_name}.#{table.rel.name}").inspect})\n      end\n"
        reads = table.columns.zip(variables).map do |column, variable|
          value = column.not_null ? "#{variable}.not_nil!" : variable
          @mapper.decode(column, value, context)
        end
        io << "      #{name}.new(#{reads.join(", ")})\n    end\n\n"
      end
    end

    private def compatible_type?(expected, actual, table) : Bool
      expected.not_null == actual.not_null && @mapper.resolve(expected, table) == @mapper.resolve(actual)
    rescue Error
      # An explicit query cast may make an otherwise unsupported table type valid.
      false
    end

    private def emit_converters(io)
      io << <<-CRYSTAL
          private def __crsql_from_db(value, converter)
            value.nil? ? nil : converter.from_db(value)
          end

          private def __crsql_to_db(value, converter)
            value.nil? ? nil : converter.to_db(value)
          end

      CRYSTAL
    end

    private def emit_enum_array_decoder(io)
      io << <<-CRYSTAL
          private def __crsql_enum_values(value : Nil)
            nil
          end

          private def __crsql_enum_values(value : Array)
            value.map { |item| __crsql_enum_values(item) }
          end

          private def __crsql_enum_values(value : Enum)
            value.to_db
          end

          private def __crsql_enum_array(value : Nil, array_type, expected_dimensions)
            nil
          end

          private def __crsql_enum_array(value : Bytes, array_type : T.class, expected_dimensions : Int32) : T forall T
            input = IO::Memory.new(value)
            dimensions = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
            input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
            input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
            return T.new if dimensions == 0
            unless dimensions == expected_dimensions
              raise ArgumentError.new(expected_dimensions == 1 ? "Expected a one-dimensional enum array" : "Unexpected enum array dimensions")
            end
            lengths = Array(Int32).new(dimensions) do
              length = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
              lower_bound = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
              raise ArgumentError.new("Expected enum array lower bound 1") unless lower_bound == 1
              raise ArgumentError.new("Invalid enum array length") if length < 0
              length
            end
            __crsql_enum_elements(input, T, lengths, 0)
          end

          private def __crsql_enum_elements(input, type : Array(T).class, lengths, depth) : Array(T) forall T
            Array(T).new(lengths[depth]) { __crsql_enum_elements(input, T, lengths, depth + 1) }
          end

          private def __crsql_enum_elements(input, type : T?.class, lengths, depth) : T? forall T
            size = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
            return nil if size == -1
            raise ArgumentError.new("Invalid enum label length") if size < 0
            T.from_db(input.read_string(size))
          end

      CRYSTAL
    end

    private def emit_array_decoder(io)
      io << <<-CRYSTAL
          private class ArrayBuffer < IO::Memory
            getter connection : PG::Connection

            def initialize(value : Bytes, @connection : PG::Connection)
              super(value)
            end
          end

          private def __crsql_array(value : Nil, array_type, dimensions, connection)
            nil
          end

          private def __crsql_array(value : Bytes, array_type : T.class, dimensions : Int32, connection : PG::Connection) : T forall T
            input = ArrayBuffer.new(value, connection)
            header = PG::Decoders.decode_array_header(input)
            if header.dimensions != 0 && header.dimensions != dimensions
              raise ArgumentError.new("Unexpected database array dimensions")
            end
            unless header.dim_info.all? { |info| info[:lbound] == 1 }
              raise ArgumentError.new("Expected array lower bound 1")
            end
            return T.new if header.dimensions == 0
            __crsql_array_elements(input, T, header.dim_info.map { |info| info[:dim] }, 0, header.oid)
          end

          private def __crsql_array_elements(input, type : Array(T).class, lengths, depth, oid) : Array(T) forall T
            Array(T).new(lengths[depth]) { __crsql_array_elements(input, T, lengths, depth + 1, oid) }
          end

          private def __crsql_array_elements(input, type : T?.class, lengths, depth, oid) : T? forall T
            size = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
            return nil if size == -1
            raise ArgumentError.new("Invalid array element length") if size < 0
            __crsql_array_leaf(input, size, T, oid)
          end

          private def __crsql_array_leaf(input, size, type : T.class, oid) : T forall T
            decoder = PG::Decoders.array_decoder(T)
            raise ArgumentError.new("Unexpected array element type") unless decoder.oids.includes?(oid)
            decoder.decode(input, size, oid)
          end

          private def __crsql_array_leaf(input, size, type : Bytes.class, oid) : Bytes
            raise ArgumentError.new("Expected a binary array element") unless oid == 17
            value = Bytes.new(size)
            input.read_fully(value)
            value
          end

          private def __crsql_array_leaf(input, size, type : JSON::Any.class, oid) : JSON::Any
            raise ArgumentError.new("Expected a document array element") unless oid == 114 || oid == 3802
            if oid == 3802
              raise ArgumentError.new("Invalid binary document version") unless size > 0 && input.read_byte == 1
              size -= 1
            end
            JSON.parse(input.read_string(size))
          end

          private def __crsql_array_leaf(input, size, type : PG::Interval.class, oid) : PG::Interval
            raise ArgumentError.new("Invalid interval array element") unless oid == 1186 && size == 16
            PG::Decoders::IntervalDecoder.new.decode(input, size, oid)
          end

      CRYSTAL
      if @mapper.uses_time
        io << <<-CRYSTAL
            private def __crsql_array_leaf(input, size, type : TimeOfDay.class, oid) : TimeOfDay
              raise ArgumentError.new("Invalid time array element") unless oid == 1083 && size == 8
              value = Bytes.new(size)
              input.read_fully(value)
              TimeOfDay.from_db(value)
            end

            private def __crsql_array_leaf(input, size, type : TimeWithZone.class, oid) : TimeWithZone
              raise ArgumentError.new("Invalid timetz array element") unless oid == 1266 && size == 12
              value = Bytes.new(size)
              input.read_fully(value)
              TimeWithZone.from_db(value)
            end

        CRYSTAL
      end
    end

    private def emit_array_bind(io)
      io << <<-'CRYSTAL'
          private def __crsql_array_bind(value : Nil)
            nil
          end

          private def __crsql_array_bind(value : Array)
            value.map { |item| __crsql_array_bind(item) }
          end

          private def __crsql_array_bind(value : JSON::Any)
            value.to_json
          end

          private def __crsql_array_bind(value : PG::Interval)
            "#{value.months} months #{value.days} days #{value.microseconds} microseconds"
          end

      CRYSTAL
      if @mapper.uses_time
        io << <<-CRYSTAL
            private def __crsql_array_bind(value : TimeOfDay | TimeWithZone)
              value.to_db
            end

        CRYSTAL
      end
    end

    private def emit_array_reader(io)
      io << <<-CRYSTAL
      class PG::ResultSet
        def __crsql_read_array : Bytes?
          size = conn.read_i32
          if size == -1
            @column_index += 1
            return nil
          end
          safe_read(size) do |input|
            bytes = Bytes.new(size)
            input.read_fully(bytes)
            bytes
          end
        rescue error : IO::Error
          raise DB::ConnectionLost.new(statement.connection, cause: error)
        end
      end

      CRYSTAL
    end

    private def emit_row_method(io, query, name, signature, return_type, operation, constant, args, reads, result_set, row_type, setup = "", executor = "__crsql_executor")
      emit_observed_method(io, query, name, signature, return_type) do |body|
        body << setup
        body << "      #{execution_call(query)} do |#{executor}|\n"
        body << "        #{executor}.#{operation}(#{constant}#{args}) do |#{result_set}|\n"
        body << "          #{row_type}.new(#{reads})\n"
        body << "        end\n      end\n"
      end
    end
  end
end
