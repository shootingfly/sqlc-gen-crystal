{% unless MySql.has_constant?(:DecimalValue) %}
  struct MySql::DecimalValue
    getter text : String

    def initialize(@text : String)
      unless text.matches?(/\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/)
        raise ArgumentError.new("MySQL exact decimals require a plain decimal string")
      end
    end

    def self.wrap(value : String) : self
      new(value)
    end

    def self.wrap(value : self) : self
      value
    end

    def self.wrap(value : Nil) : Nil
      nil
    end
  end
{% end %}

{% unless MySql.has_constant?(:UnsignedExecResult) %}
  record MySql::UnsignedExecResult, rows_affected : Int64, last_insert_id : UInt64
{% end %}

{% unless MySql.has_constant?(:GeometryValue) %}
  # MySQL internal geometry is a little-endian SRID followed by standard WKB.
  # Preserve it rather than interpreting coordinates or changing axis order.
  struct MySql::GeometryValue
    getter bytes : Bytes

    def initialize(bytes : Bytes)
      unless bytes.size >= 9 && {0_u8, 1_u8}.includes?(bytes[4])
        raise ArgumentError.new("Invalid MySQL geometry header")
      end
      @bytes = bytes.dup
    end

    def srid : UInt32
      IO::Memory.new(bytes).read_bytes(UInt32, IO::ByteFormat::LittleEndian)
    end

    def wkb : Bytes
      bytes[4, bytes.size - 4].dup
    end

    def self.from_wkb(value : Bytes, srid : UInt32 = 0_u32) : self
      io = IO::Memory.new
      io.write_bytes(srid, IO::ByteFormat::LittleEndian)
      io.write(value)
      new(io.to_slice)
    end

    def self.from_db(value : Bytes) : self
      new(value)
    end

    def self.to_db(value : self) : Bytes
      value.bytes
    end
  end
{% end %}

struct MySql::Type::Geometry
  def self.read(packet)
    packet.read_blob
  end

  def self.parse(value : ::String)
    value.to_slice
  end
end

# Large expression results can use the size-specific blob codes. Their wire
# format is identical to BLOB; collation still distinguishes text from bytes.
{% for name in %w(TinyBlob MediumBlob LongBlob) %}
  struct MySql::Type::{{name.id}}
    def self.read(packet)
      packet.read_blob
    end

    def self.parse(value : ::String)
      value.to_slice
    end
  end
{% end %}

class MySql::ResultSet
  def read
    mysql_read { |packet, column| __crsql_read_value(packet, column) }
  end

  def read(type : String.class) : String
    read(String?).as(String)
  end

  def read(type : String?.class) : String?
    mysql_read do |packet, column|
      if {0x00_u8, 0xf6_u8}.includes?(column.column_type_code)
        packet.read_lenenc_string
      elsif {0x07_u8, 0x0a_u8, 0x0c_u8}.includes?(column.column_type_code)
        __crsql_calendar_text(packet, column.column_type_code == 0x0a_u8)
      else
        __crsql_read_value(packet, column).as(String)
      end
    end
  end

  private def __crsql_calendar_text(packet, date_only : Bool) : String
    length = packet.read_byte!
    unless (date_only ? {0_u8, 4_u8}.includes?(length) : {0_u8, 4_u8, 7_u8, 11_u8}.includes?(length))
      raise DB::Error.new("Invalid MySQL calendar value length")
    end
    year = length >= 4 ? packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_i : 0
    month = length >= 4 ? packet.read_byte!.to_i : 0
    day = length >= 4 ? packet.read_byte!.to_i : 0
    date = "#{year.to_s.rjust(4, '0')}-#{month.to_s.rjust(2, '0')}-#{day.to_s.rjust(2, '0')}"
    return date if date_only
    hour = length >= 7 ? packet.read_byte!.to_i : 0
    minute = length >= 7 ? packet.read_byte!.to_i : 0
    second = length >= 7 ? packet.read_byte!.to_i : 0
    microsecond = length == 11 ? packet.read_bytes(UInt32, IO::ByteFormat::LittleEndian) : 0_u32
    "#{date} #{hour.to_s.rjust(2, '0')}:#{minute.to_s.rjust(2, '0')}:#{second.to_s.rjust(2, '0')}.#{microsecond.to_s.rjust(6, '0')}"
  end

  private def __crsql_read_value(packet, column)
    code = column.column_type_code
    value = if code == 0x00_u8 || code == 0xf6_u8
              packet.read_lenenc_string.to_f64
            elsif code == 0xf5_u8 # JSON is transmitted as length-encoded UTF-8 text.
              packet.read_lenenc_string
            elsif code == 0x0d_u8 # YEAR uses two bytes regardless of the display year.
              packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_i32
            elsif code == 0x10_u8
              bytes = packet.read_blob
              raise DB::Error.new("MySQL BIT values must fit in 64 bits") if bytes.size > 8
              bytes.reduce(0_u64) { |value, byte| (value << 8) | byte.to_u64 }
            elsif column.character_set != 63 && {0xf9_u8, 0xfa_u8, 0xfb_u8, 0xfc_u8}.includes?(code)
              # TEXT shares BLOB's wire codes. Read text directly into its
              # final string while retaining byte buffers for binary columns.
              packet.read_lenenc_string
            elsif column.flags.bits_set?(32_u16)
              case code
              when 0x01_u8          then packet.read_bytes(UInt8, IO::ByteFormat::LittleEndian)
              when 0x02_u8          then packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian)
              when 0x03_u8, 0x09_u8 then packet.read_bytes(UInt32, IO::ByteFormat::LittleEndian)
              when 0x08_u8          then packet.read_bytes(UInt64, IO::ByteFormat::LittleEndian)
              else                       column.column_type.read(packet)
              end
            else
              column.column_type.read(packet)
            end
    value.is_a?(Bytes) && column.character_set != 63 ? String.new(value) : value
  end

  # Aggregates such as COUNT can be reported as signed by the compiler while
  # the server marks their binary result unsigned. Keep the range check.
  def read(type : Int64.class) : Int64
    value = read
    raise DB::Error.new("Expected a MySQL integer") unless value.is_a?(Int)
    value.to_i64
  end

  def read(type : Int64?.class) : Int64?
    value = read
    return nil if value.nil?
    raise DB::Error.new("Expected a MySQL integer") unless value.is_a?(Int)
    value.to_i64
  end
end

abstract struct MySql::Type
  def self.type_for(type : MySql::DecimalValue.class)
    NewDecimal
  end

  def self.type_for(type : UInt8.class)
    Tiny
  end

  def self.type_for(type : UInt16.class)
    Short
  end

  def self.type_for(type : UInt32.class)
    Long
  end

  def self.type_for(type : UInt64.class)
    LongLong
  end
end

struct MySql::Type::Tiny
  def self.write(packet, value : UInt8)
    packet.write_bytes(value, IO::ByteFormat::LittleEndian)
  end
end

struct MySql::Type::Short
  def self.write(packet, value : UInt16)
    packet.write_bytes(value, IO::ByteFormat::LittleEndian)
  end
end

struct MySql::Type::Long
  def self.write(packet, value : UInt32)
    packet.write_bytes(value, IO::ByteFormat::LittleEndian)
  end
end

struct MySql::Type::LongLong
  def self.write(packet, value : UInt64)
    packet.write_bytes(value, IO::ByteFormat::LittleEndian)
  end
end

struct MySql::Type::NewDecimal
  def self.write(packet, value : MySql::DecimalValue)
    packet.write_lenenc_string(value.text)
  end
end

class MySql::TextResultSet
  def read(type : String.class) : String
    read(String?).as(String)
  end

  def read(type : String?.class) : String?
    column = @columns[@column_index]
    code = column.column_type_code
    if {0x07_u8, 0x0a_u8, 0x0c_u8}.includes?(code) ||
       (column.character_set != 63 && {0xf9_u8, 0xfa_u8, 0xfb_u8, 0xfc_u8}.includes?(code))
      mysql_read { |packet, _, length| packet.read_string(length) }
    else
      super
    end
  end
end

class MySql::Connection
  def __crsql_exec_unsigned(command : String, *args_, args : Enumerable? = nil) : UnsignedExecResult
    statement = fetch_or_build_prepared_statement(command).as(MySql::Statement)
    begin
      statement.__crsql_exec_unsigned(DB::EnumerableConcat.build(args_, args))
    ensure
      statement.close unless statement.__crsql_cached?
    end
  end
end

class MySql::Statement
  private def perform_exec_or_query(args : Enumerable)
    value = __crsql_perform_raw(args)
    if value.is_a?(Tuple)
      DB::ExecResult.new(value[0], value[1].to_i64)
    else
      value
    end
  end

  def __crsql_exec_unsigned(args : Enumerable) : MySql::UnsignedExecResult
    around_query_or_exec(args) do
      value = __crsql_perform_raw(args)
      unless value.is_a?(Tuple)
        value.close
        raise DB::Error.new("Expected a MySQL execution result")
      end
      MySql::UnsignedExecResult.new(value[0], value[1])
    end
  ensure
    release_connection
  end

  private def __crsql_perform_raw(args : Enumerable)
    raise ArgumentError.new("MySQL argument count does not match placeholders") unless args.size == @params.size
    connection = conn
    connection.write_packet do |packet|
      packet.write_byte(0x17_u8)
      packet.write_bytes(@statement_id, IO::ByteFormat::LittleEndian)
      packet.write_byte(0_u8)
      packet.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
      unless @params.empty?
        nulls = Bytes.new((@params.size + 7) // 8, 0_u8)
        args.each_with_index { |value, index| nulls[index // 8] |= (1_u8 << (index % 8)) if value.nil? }
        packet.write(nulls)
        packet.write_byte(1_u8)
        args.each do |argument|
          value = MySql::Type.to_mysql(argument)
          packet.write_byte(MySql::Type.type_for(value.class).hex_value)
          packet.write_byte(value.is_a?(UInt8 | UInt16 | UInt32 | UInt64) ? 0x80_u8 : 0_u8)
        end
        args.each do |argument|
          next if argument.nil?
          value = MySql::Type.to_mysql(argument)
          MySql::Type.type_for(value.class).write(packet, value)
        end
      end
    end
    connection.read_packet do |packet|
      case header = packet.read_byte!
      when 255
        connection.handle_err_packet(packet)
      when 0
        {packet.read_lenenc_int.to_i64, packet.read_lenenc_int}
      else
        MySql::ResultSet.new(self, packet.read_lenenc_int(header))
      end
    end
  end
end
