module CrSQL
  # Tokenize only what code generation needs, preserving byte offsets in the SQL.
  # Quoted text and comments must never be mistaken for parameter placeholders.
  module SQL
    record Token, text : String, offset : Int32, size : Int32 do
      def parameter : Int32?
        return unless text.matches?(/\A\$[0-9]+\z/)
        text.byte_slice(1).to_i? || raise Error.new("Parameter #{text} is out of range")
      end

      def identifier : String
        text.starts_with?('"') ? text[1...-1].gsub("\"\"", "\"") : text.downcase
      end
    end

    def self.tokens(text : String, *, mysql : Bool = false, sqlite : Bool = false, block_comments : Bool = false) : Array(Token)
      # Validate once before skipping repeated encoding checks in anchored matches.
      # Every match starts at a character boundary, including the fallback below.
      raise Error.new("Invalid SQL encoding") unless text.valid_encoding?
      options = Regex::MatchOptions::ANCHORED | Regex::MatchOptions::NO_UTF_CHECK
      tokens = [] of Token
      index = 0
      while index < text.bytesize
        start = index
        byte = text.byte_at(index)
        if byte.chr.ascii_whitespace?
          index += 1
        elsif mysql && byte == 35
          index = text.byte_index('\n', index) || text.bytesize
        elsif byte == 45 && index + 1 < text.bytesize && text.byte_at(index + 1) == 45 && (!mysql || index + 2 == text.bytesize || text.byte_at(index + 2).chr.ascii_whitespace?)
          index = text.byte_index('\n', index) || text.bytesize
        elsif byte == 47 && index + 1 < text.bytesize && text.byte_at(index + 1) == 42
          depth = 1
          index += 2
          while index < text.bytesize && depth > 0
            if !sqlite && text.byte_at(index) == 47 && index + 1 < text.bytesize && text.byte_at(index + 1) == 42
              depth += 1
              index += 2
            elsif text.byte_at(index) == 42 && index + 1 < text.bytesize && text.byte_at(index + 1) == 47
              depth -= 1
              index += 2
            else
              index += 1
            end
          end
          raise Error.new("Unterminated SQL comment") unless depth == 0
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start) if block_comments
        elsif sqlite && byte == 63
          index += 1
          while index < text.bytesize && text.byte_at(index).chr.ascii_number?
            index += 1
          end
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start)
        elsif sqlite && byte == 91
          finish = text.byte_index(']', index + 1) || raise Error.new("Unterminated SQLite identifier")
          index = finish + 1
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start)
        elsif byte == 39 || byte == 34 || ((mysql || sqlite) && byte == 96)
          quote = byte
          escaped = (mysql && quote != 96) || (!sqlite && quote == 39 && start > 0 && {'e', 'E'}.includes?(text.byte_at(start - 1).chr))
          index += 1
          closed = false
          while index < text.bytesize
            current = text.byte_at(index)
            index += 1
            if escaped && current == 92
              index += 1 if index < text.bytesize
            elsif current == quote
              if index < text.bytesize && text.byte_at(index) == quote
                index += 1
              else
                closed = true
                break
              end
            end
          end
          raise Error.new("Unterminated SQL quoted value") unless closed
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start)
        elsif !mysql && !sqlite && byte == 36 && (match = /\$(?:[\p{L}_][\p{L}\p{N}_]*)?\$/.match_at_byte_index(text, index, options))
          delimiter = match[0]
          finish = text.byte_index(delimiter, index + delimiter.bytesize) || raise Error.new("Unterminated SQL dollar quote")
          index = finish + delimiter.bytesize
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start)
        elsif match = /(?:\$[0-9]+|[\p{L}_][\p{L}\p{N}_$]*)/.match_at_byte_index(text, index, options)
          value = match[0]
          index += value.bytesize
          tokens << Token.new(value, start, index - start)
        else
          index += Char::Reader.new(text, index).current_char.bytesize
          tokens << Token.new(text.byte_slice(start, index - start), start, index - start)
        end
      end
      tokens
    end

    record Binding, offset : Int32, size : Int32, parameter_index : Int32

    def self.numbered_bindings(text : String, parameter_count : Int32) : Array(Binding)
      seen = Set(Int32).new
      bindings = tokens(text).compact_map do |token|
        next unless number = token.parameter
        raise Error.new("Unknown parameter $#{number}") unless number.in?(1..parameter_count)
        seen << number
        Binding.new(token.offset, token.size, number - 1)
      end
      unless seen.size == parameter_count
        raise Error.new("Query parameter metadata does not match its placeholders")
      end
      bindings
    end

    def self.positional_bindings(text : String, params : Array(Protocol::Parameter), *, sqlite : Bool) : Array(Binding)
      bindings = [] of Binding
      seen = Set(Int32).new
      slot = 0
      previous = nil
      tokens(text, mysql: !sqlite, sqlite: sqlite, block_comments: sqlite).each do |token|
        preceding = previous
        previous = token
        next unless token.text.starts_with?('?')
        # A bare SQLite slice reuses its metadata slot even on repeated occurrences.
        # Explicit numbering takes precedence over any preceding comment.
        number = if token.size > 1
                   token.text.byte_slice(1).to_i?
                 elsif sqlite && preceding && (name = slice_marker(text, preceding, token))
                   parameter = params.find { |param| param.column.is_sqlc_slice && param.column.name == name }
                   raise Error.new("Unknown sqlc.slice parameter #{name.inspect}") unless parameter
                   parameter.number
                 else
                   slot + 1
                 end
        unless number && number.in?(1..params.size)
          raise Error.new("Query parameter metadata does not match its positional placeholders")
        end
        slot = Math.max(slot, number)
        seen << number
        bindings << Binding.new(token.offset, token.size, number - 1)
      end
      unless seen.size == params.size
        raise Error.new("Query parameter metadata does not match its positional placeholders")
      end
      bindings
    end

    private def self.slice_marker(text, preceding, placeholder) : String?
      return unless match = /\A\/\*SLICE:([^*]+)\*\/\z/.match(preceding.text)
      finish = preceding.offset + preceding.size
      return unless text.byte_slice(finish, placeholder.offset - finish).each_byte.all? { |byte| byte.chr.ascii_whitespace? }
      match[1]
    end

    # Only SELECT statements can use MySQL's native execution-time limit.
    def self.read_only?(text : String) : Bool
      depth = 0
      tokens(text, mysql: true).each do |token|
        case token.text
        when "(" then depth += 1
        when ")" then depth -= 1
        else
          if depth == 0
            word = token.text.upcase
            return true if word == "SELECT"
            return false if %w(INSERT UPDATE DELETE REPLACE CALL SET EXPLAIN SHOW).includes?(word)
          end
        end
      end
      false
    end

    record CopyPlan, statement : String, parameters : Array(Int32)

    def self.copy_plan(query : Protocol::Query, default_schema : String) : CopyPlan
      origin = query.insert_into_table || raise Error.new(":copyfrom requires an INSERT target")
      parts = tokens(query.text).map(&.text)
      index = 0
      take = ->(expected : String) {
        actual = parts[index]?
        raise Error.new(":copyfrom supports INSERT INTO table (columns) VALUES (parameters) only") unless actual && actual.upcase == expected
        index += 1
      }
      take.call("INSERT")
      take.call("INTO")
      target = [] of String
      while value = parts[index]?
        break if value == "("
        target << value
        index += 1
      end
      schema = origin.schema.empty? ? default_schema : origin.schema
      actual_target = target.reject { |value| value == "." }.map { |value| Token.new(value, 0, 0).identifier }
      valid_target = actual_target == [origin.name] || actual_target == [schema, origin.name]
      raise Error.new("Unexpected :copyfrom target") unless valid_target
      take.call("(")
      columns = [] of String
      loop do
        value = parts[index]? || raise Error.new("Missing :copyfrom column")
        unless value.starts_with?('"') || value.matches?(/\A[\p{L}_][\p{L}\p{N}_$]*\z/)
          raise Error.new("Invalid :copyfrom column")
        end
        columns << Token.new(value, 0, 0).identifier
        index += 1
        break unless parts[index]? == ","
        index += 1
      end
      take.call(")")
      take.call("VALUES")
      take.call("(")
      known_parameters = query.params.map(&.number).to_set
      parameters = [] of Int32
      loop do
        value = parts[index]? || raise Error.new("Missing :copyfrom parameter")
        number = Token.new(value, 0, 0).parameter || raise Error.new(":copyfrom values must be direct parameters; use ordinary INSERT for expressions or casts")
        raise Error.new("Unknown :copyfrom parameter #{number}") unless known_parameters.includes?(number)
        parameters << number
        index += 1
        break unless parts[index]? == ","
        index += 1
      end
      take.call(")")
      index += 1 if parts[index]? == ";"
      unless index == parts.size && columns.size == parameters.size && columns.uniq.size == columns.size
        raise Error.new(":copyfrom requires one VALUES row and cannot use expressions, conflicts or RETURNING")
      end
      quote = ->(value : String) { "\"#{value.gsub("\"", "\"\"")}\"" }
      statement = "COPY #{quote.call(schema)}.#{quote.call(origin.name)} (#{columns.map { |value| quote.call(value) }.join(", ")}) FROM STDIN"
      CopyPlan.new(statement, parameters)
    end
  end
end
