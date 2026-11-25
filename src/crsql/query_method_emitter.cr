module CrSQL
  private class QueryMethodEmitter
    record Row, type : String, result_set : String, reads : String
    record Invocation, setup : String, statement : String, arguments : String
    private record Variant, name : String, return_type : String, operation : String, streaming : Bool = false, projection : String = ""

    def initialize(@io : IO, @query : Protocol::Query, @command : QueryCommand, @name : String, @row : Row?,
                   *, @execution : String, @executor : String, @emit_sql_as_comment : Bool)
    end

    def emit_ordinary(signature : String, call : Invocation, params_type : String?, param_names : Array(String), *, unsigned : Bool)
      variants = variants(unsigned)
      if params_type
        arguments = param_names.map { |name| "#{name}: params.#{name}" }.join(", ")
        variants.each { |variant| emit_delegating(variant, params_type, arguments) }
      end
      variants.each do |variant|
        method_signature = variant.streaming ? block_signature(signature) : signature
        emit_observed_method(variant.name, method_signature, variant.return_type) do |body|
          body << call.setup
          emit_execution(body, variant, call, "      ")
        end
      end
    end

    def emit_batch(params_type : String, call : Invocation)
      signature = "items : Enumerable(#{params_type})"
      setup = call.setup.empty? ? "" : call.setup.gsub(/^/m, "  ")
      variants.each do |variant|
        type = variant.return_type
        {false, true}.each do |block|
          method_signature = block ? block_signature(signature) : signature
          emit_observed_method(variant.name, method_signature, block ? "Nil" : "Array(#{type})") do |body|
            body << "      __crsql_results = [] of #{type}\n" unless block
            body << "      items.each do |__crsql_item|\n"
            body << setup
            emit_execution(body, variant, call, "        ", assign_to: "__crsql_result")
            body << (block ? "        yield __crsql_result\n" : "        __crsql_results << __crsql_result\n")
            body << "      end\n      #{block ? "nil" : "__crsql_results"}\n"
          end
        end
      end
    end

    def emit_copy(params_type : String, statement : String, values : Array(String))
      emit_observed_method(@name, "items : Enumerable(#{params_type})", "Int64") do |body|
        body << "      begin\n"
        body << "        #{@execution} do |#{@executor}|\n"
        body << "          __crsql_writer = #{@executor}.as(PG::Connection).exec_copy(#{statement.inspect})\n"
        body << "          begin\n            __crsql_write_copy(__crsql_writer, items) do |__crsql_io, __crsql_item|\n"
        values.each_with_index do |value, index|
          body << "              __crsql_io << '\\t'\n" if index > 0
          body << "              __crsql_copy_field(__crsql_io, #{value})\n"
        end
        body << "              __crsql_io << '\\n'\n            end\n"
        body << "            __crsql_writer.__crsql_finish\n          ensure\n            __crsql_writer.close\n          end\n"
        body << "        end\n"
        body << "      rescue DB::Rollback\n        0_i64\n      end\n"
      end
    end

    private def variants(unsigned : Bool = false) : Array(Variant)
      if row = @row
        case @command
        when .one?, .batch_one?
          return [Variant.new(@name, row.type, "query_one"), Variant.new("#{@name}?", "#{row.type}?", "query_one?")]
        when .many?, .batch_many?
          all = Variant.new(@name, "Array(#{row.type})", "query_all")
          return [all, Variant.new(@name, "Nil", "query_each", streaming: true)] if @command.many?
          return [all]
        end
      end

      operation = unsigned ? "as(MySql::Connection).__crsql_exec_unsigned" : "exec"
      type, projection = case @command
                         when .exec?         then {"Nil", ""}
                         when .exec_rows?    then {"Int64", ".rows_affected"}
                         when .exec_last_id? then {unsigned ? "UInt64" : "Int64", ".last_insert_id"}
                         when .exec_result?, .batch_exec?
                           {unsigned ? "MySql::UnsignedExecResult" : "DB::ExecResult", ""}
                         else
                           raise Error.new("Unsupported ordinary query annotation #{@query.cmd.inspect}")
                         end
      [Variant.new(@name, type, operation, projection: projection)]
    end

    private def emit_execution(io, variant, call, indent, *, assign_to : String? = nil)
      io << indent
      io << assign_to << " = " if assign_to
      io << "#{@execution} do |#{@executor}|\n"
      io << indent << "  #{@executor}.#{variant.operation}(#{call.statement}#{call.arguments})"
      if row = @row
        io << " do |#{row.result_set}|\n"
        io << indent << "    "
        io << "yield " if variant.streaming
        io << "#{row.type}.new(#{row.reads})\n"
        io << indent << "  end\n"
      else
        io << variant.projection << '\n'
      end
      io << indent << "  nil\n" if variant.return_type == "Nil"
      io << indent << "end\n"
    end

    private def block_signature(signature)
      signature.empty? ? "&" : "#{signature}, &"
    end

    private def emit_delegating(variant, params_type, arguments)
      signature = "params : #{params_type}"
      signature = block_signature(signature) if variant.streaming
      emit_method(variant.name, signature, variant.return_type) do |io|
        io << "      self.#{variant.name}(#{arguments})"
        io << (variant.streaming ? " do |row|\n        yield row\n      end\n" : "\n")
      end
    end

    private def emit_observed_method(name, signature, return_type, &)
      emit_method(name, signature, return_type) do |io|
        io << "      __crsql_observe(#{@query.name.inspect}) do\n"
        body = String.build { |buffer| yield buffer }
        io << body.gsub(/^/m, "  ")
        io << "      end\n"
      end
    end

    private def emit_method(name, signature, return_type, &)
      emit_query_doc
      @io << "    def #{name}(#{signature}) : #{return_type}\n"
      yield @io
      @io << "    end\n\n"
    end

    private def emit_query_doc
      @query.comments.each do |comment|
        comment.gsub("\r\n", "\n").gsub('\r', '\n').each_line { |line| @io << "    # #{line}\n" }
      end
      @io << "    # Source: #{@query.filename.inspect}\n" unless @query.filename.empty?
      if @emit_sql_as_comment
        @io << "    #\n    # ```sql\n"
        @query.text.gsub("\r\n", "\n").gsub('\r', '\n').each_line { |line| @io << "    # #{line}\n" }
        @io << "    # ```\n"
      end
    end
  end
end
