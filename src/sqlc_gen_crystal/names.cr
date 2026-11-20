module SqlcGenCrystal::Names
  RESERVED       = %w(abstract alias annotation as as? asm begin break case class def do else elsif end ensure enum extend false for fun if in include instance_sizeof is_a? lib macro module next nil nil? of offsetof out pointerof private protected require rescue responds_to? return select self sizeof struct super then true type typeof uninitialized union unless until verbatim when while with yield)
  OBJECT_METHODS = %w(initialize clone dup hash inspect itself object_id tap to_s try)

  def self.validate_module(name : String)
    unless name.matches?(/\A[A-Z][A-Za-z0-9]*(::[A-Z][A-Za-z0-9]*)*\z/)
      raise Error.new("module must be a Crystal constant path, for example MyApp::Store")
    end
  end

  def self.field(value : String, fallback : String) : String
    name = value.underscore.gsub(/[^a-z0-9_]/, "_")
    name = fallback if name.empty? || name.matches?(/\A_+\z/)
    name = "_#{name}" if name[0].ascii_number?
    RESERVED.includes?(name) || OBJECT_METHODS.includes?(name) ? "#{name}_" : name
  end

  def self.method_name(value : String) : String
    unless value.matches?(/\A[A-Za-z][A-Za-z0-9_]*\z/)
      raise Error.new("Invalid query name #{value.inspect}; use letters, digits and underscores")
    end
    field(value, "query")
  end

  def self.constant(value : String) : String
    value.split('_').map(&.capitalize).join
  end

  def self.unique(values : Array(String), fallback : String) : Array(String)
    used = Set(String).new
    values.map_with_index do |value, index|
      base = field(value, "#{fallback}_#{index + 1}")
      name = base
      suffix = 2
      while used.includes?(name)
        name = "#{base}_#{suffix}"
        suffix += 1
      end
      used << name
      name
    end
  end
end
