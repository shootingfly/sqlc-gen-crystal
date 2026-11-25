module CrSQL
  class TypeOverrides
    private record OverridePattern, rule : Protocol::TypeOverride, selector : String, parts : Array(String), specificity : Int32

    @type_overrides = {} of Tuple(String, Bool, Bool) => Protocol::TypeOverride
    @column_overrides = {} of Tuple(String, Bool, Bool) => Protocol::TypeOverride
    @wildcard_overrides = [] of OverridePattern

    def initialize(rules : Array(Protocol::TypeOverride), @default_schema : String, &)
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
        normalized = if rule.column
                       parts.size == 2 ? "#{@default_schema}.#{value}" : value
                     else
                       yield value
                     end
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

    def lookup(column : Protocol::Column, table : Protocol::Identifier?, &) : Protocol::TypeOverride?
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
      @type_overrides[{yield, column.is_array, !column.not_null}]?
    end

    private def column_identity(column, table = nil)
      origin = table || column.table
      return nil unless origin
      name = column.original_name.empty? ? column.name : column.original_name
      "#{origin.schema.empty? ? @default_schema : origin.schema}.#{origin.name}.#{name}"
    end

    private def column_match?(pattern, identity)
      pattern.size == identity.size && pattern.each_with_index.all? { |expected, index| expected == "*" || expected == identity[index] }
    end

    private def patterns_overlap?(left, right)
      left.each_with_index.all? { |part, index| part == "*" || right[index] == "*" || part == right[index] }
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
