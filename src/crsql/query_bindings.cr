module CrSQL
  private class QueryBindings
    record Invocation, setup : String, statement : String, arguments : String

    getter params : Array(Protocol::Parameter)
    getter names : Array(String)
    getter types : Array(String)
    @parameter_bindings : Array(TypeMapper::ParameterBinding)

    def initialize(@query : Protocol::Query, naming : Naming, @mapper : TypeMapper, @engine : String)
      @params = @query.params.sort_by(&.number)
      @params.each_with_index do |param, index|
        unless param.number == index + 1
          raise Error.new("Parameter positions must be contiguous and unique, starting at 1")
        end
      end
      @names = naming.fields(@params.map(&.column.name), "arg")
      @parameter_bindings = @params.map { |param| @mapper.parameter(param.column) }
      @types = @params.map_with_index do |param, index|
        type = @parameter_bindings[index].type
        param.column.is_sqlc_slice ? "Array(#{type})" : type
      end
    end

    def keyword_signature : String
      @params.empty? ? "" : "*, " + @names.zip(@types).map { |name, type| "#{name} : #{type}" }.join(", ")
    end

    def copy(default_schema : String) : Tuple(String, Array(String))
      raise Error.new(":copyfrom does not support sqlc.slice") if @params.any?(&.column.is_sqlc_slice)
      plan = SQL.copy_plan(@query, default_schema)
      values = plan.parameters.map do |number|
        index = number - 1
        @mapper.bind(@parameter_bindings[index], item_value(@names[index]))
      end
      {plan.statement, values}
    end

    def invocation(constant : String, *, batch : Bool) : Invocation
      values = batch ? @names.map { |name| item_value(name) } : @names
      locals = batch ? [] of String : @names
      element = "__crsql_element"
      while locals.includes?(element)
        element += "_"
      end
      bindings = @params.map_with_index do |param, index|
        value = values[index]
        parameter = @parameter_bindings[index]
        if param.column.is_sqlc_slice
          binding = @mapper.bind(parameter, element)
          binding == element ? value : "#{value}.map { |#{element}| #{binding} }"
        else
          @mapper.bind(parameter, value)
        end
      end
      unless @params.any?(&.column.is_sqlc_slice)
        return Invocation.new("", constant, bindings.empty? ? "" : ", " + bindings.join(", "))
      end

      numbered = @engine == "postgresql"
      placeholders = if numbered
                       SQL.numbered_bindings(@query.text, @params.size)
                     else
                       SQL.positional_bindings(@query.text, @params, sqlite: @engine == "sqlite")
                     end
      prefix = "__crsql_dynamic"
      while locals.any?(&.starts_with?(prefix))
        prefix += "_"
      end
      setup = String.build do |io|
        @params.each_with_index do |param, index|
          if param.column.is_sqlc_slice
            message = "sqlc.slice parameter #{param.column.name} must not be empty"
            io << "      raise ArgumentError.new(#{message.inspect}) if #{values[index]}.empty?\n"
          end
          io << "      #{prefix}_value_#{index} = #{bindings[index]}\n"
        end
        emit_arguments(io, prefix, placeholders, numbered)
        emit_statement(io, prefix, placeholders, numbered)
      end
      Invocation.new(setup, "#{prefix}_sql", ", args: #{prefix}_args")
    end

    private def item_value(name)
      "__crsql_item.#{name}"
    end

    private def emit_arguments(io, prefix, placeholders, numbered)
      types = @params.map_with_index do |param, index|
        "typeof(#{prefix}_value_#{index}#{param.column.is_sqlc_slice ? ".first" : ""})"
      end
      io << "      #{prefix}_args = [] of #{types.join(" | ")}\n"
      # Numbered placeholders reuse a slot. Positional placeholders bind per occurrence.
      indexes = numbered ? (0...@params.size).each : placeholders.each.map(&.parameter_index)
      indexes.each do |index|
        io << "      #{prefix}_slot_#{index + 1} = #{prefix}_args.size + 1\n" if numbered
        action = @params[index].column.is_sqlc_slice ? "concat" : "push"
        io << "      #{prefix}_args.#{action}(#{prefix}_value_#{index})\n"
      end
      unless @engine == "sqlite"
        database = numbered ? "PostgreSQL" : "MySQL"
        io << "      raise ArgumentError.new(\"#{database} supports at most 65535 bind parameters\") if #{prefix}_args.size > 65535\n"
      end
    end

    private def emit_statement(io, prefix, placeholders, numbered)
      text = @query.text
      io << "      #{prefix}_sql = String.build do |#{prefix}_io|\n"
      cursor = 0
      placeholders.each do |placeholder|
        index = placeholder.parameter_index
        slice = @params[index].column.is_sqlc_slice
        io << "        #{prefix}_io << #{text.byte_slice(cursor, placeholder.offset - cursor).inspect}\n"
        if numbered
          slot = "#{prefix}_slot_#{index + 1}"
          if slice
            io << "        #{prefix}_value_#{index}.each_index do |#{prefix}_index|\n"
            io << "          #{prefix}_io << \", \" if #{prefix}_index > 0\n"
            io << "          #{prefix}_io << '$' << (#{slot} + #{prefix}_index)\n        end\n"
          else
            io << "        #{prefix}_io << '$' << #{slot}\n"
          end
        else
          io << "        #{prefix}_io << '?'\n"
          io << "        (#{prefix}_value_#{index}.size - 1).times { #{prefix}_io << \", ?\" }\n" if slice
        end
        cursor = placeholder.offset + placeholder.size
      end
      io << "        #{prefix}_io << #{text.byte_slice(cursor).inspect}\n      end\n"
    end
  end
end
