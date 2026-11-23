module CrSQL
  class Naming
    def initialize(@renames : Hash(String, String))
      @renames.each do |key, value|
        unless !key.empty? && value.matches?(/\A(?:[A-Z][A-Za-z0-9]*|[a-z_][a-z0-9_]*)\z/)
          raise Error.new("Invalid rename #{key.inspect} => #{value.inspect}; use a Crystal field name or a simple constant")
        end
      end
    end

    def type(default : String) : String
      value = @renames[default.underscore]?
      return default unless value && value[0].ascii_uppercase?
      reserved = TypeMapper::TYPES.values.map { |name| name.split("::").first }
      if (reserved + %w(Queries QueryEvent QueryObserver Array Enum Nil Object DB PG JSON UUID ArrayBuffer TimeOfDay TimeWithZone)).includes?(value)
        raise Error.new("Renamed type #{value} conflicts with a builtin or generated helper")
      end
      value
    end

    def fields(values : Array(String), fallback : String) : Array(String)
      sources = {} of String => Tuple(String, Bool)
      mapped = values.map do |source|
        rename = @renames[source]?
        explicit = !!(rename && !rename[0].ascii_uppercase?)
        target = explicit ? rename.not_nil! : source
        normalized = Names.field(target, fallback)
        if previous = sources[normalized]?
          if previous[0] != source && (previous[1] || explicit)
            raise Error.new("Renamed field #{normalized} conflicts between #{previous[0].inspect} and #{source.inspect}")
          end
        else
          sources[normalized] = {source, explicit}
        end
        target
      end
      Names.unique(mapped, fallback)
    end
  end
end
