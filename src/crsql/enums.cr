module CrSQL
  class Enums
    record Definition, identity : String, name : String, labels : Array(String), comment : String

    getter used = Set(String).new
    @definitions = {} of String => Definition

    def initialize(catalog : Protocol::Catalog?, naming : Naming = Naming.new({} of String => String))
      return unless catalog
      catalog.schemas.each do |schema|
        schema.enums.each do |definition|
          identity = "#{schema.name}.#{definition.name}"
          prefix = schema.name == catalog.default_schema ? "" : type_name(schema.name)
          @definitions[identity] = Definition.new(identity, naming.type(prefix + type_name(definition.name)), definition.vals, definition.comment)
        end
      end
    end

    def find(identity : String) : Definition?
      @definitions[identity]?
    end

    def use(definition : Definition)
      @used << definition.identity
    end

    def generate(reserved : Set(String)) : String
      names = Set(String).new
      String.build do |io|
        @used.to_a.sort.each do |identity|
          definition = @definitions[identity]
          name = definition.name
          if reserved.includes?(name) || !names.add?(name)
            raise Error.new("Enum type #{identity} generates a conflicting Crystal constant #{name}")
          end
          raise Error.new("Enum type #{identity} has no labels") if definition.labels.empty?
          members = members(definition.labels)
          Documentation.emit(io, definition.comment, "  ")
          io << "  enum #{name}\n"
          members.each { |member| io << "    #{member}\n" }
          io << "\n    def self.from_db(value : ::String) : self\n      case value\n"
          definition.labels.zip(members).each do |label, member|
            io << "      when #{label.inspect} then #{member}\n"
          end
          io << "      else\n        raise ::ArgumentError.new(#{("Unknown #{identity} label: ").inspect} + value.inspect)\n      end\n    end\n\n"
          io << "    def to_db : ::String\n      case self\n"
          members.zip(definition.labels).each do |member, label|
            io << "      when #{name}::#{member} then #{label.inspect}\n"
          end
          io << "      else\n        raise ::ArgumentError.new(#{("Invalid #{identity} enum value").inspect})\n      end\n    end\n  end\n\n"
        end
      end
    end

    private def type_name(value : String) : String
      name = Names.constant(value.underscore.gsub(/[^a-z0-9_]/, "_"))
      name = "Value" if name.empty?
      name = "Value#{name}" unless name[0].ascii_letter?
      name
    end

    private def members(labels : Array(String)) : Array(String)
      used = Set(String).new
      labels.map do |label|
        base = type_name(label)
        member = base
        suffix = 2
        while used.includes?(member)
          member = "#{base}#{suffix}"
          suffix += 1
        end
        used << member
        member
      end
    end
  end
end
