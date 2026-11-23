module CrSQL::Documentation
  def self.emit(io, text : String, indent : String)
    text.gsub("\r\n", "\n").gsub('\r', '\n').each_line do |line|
      line = line.rstrip
      io << indent << '#'
      io << ' ' << line unless line.empty?
      io << '\n'
    end
  end
end
