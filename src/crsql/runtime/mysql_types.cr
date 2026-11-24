class MySql::ResultSet
  def read
    mysql_read do |packet, column|
      code = column.column_type_code
      value = if code == 0xf5_u8 # JSON is transmitted as length-encoded UTF-8 text.
                packet.read_lenenc_string
              elsif code == 0x0d_u8 # YEAR uses two bytes regardless of the display year.
                packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_i32
              elsif code == 0x10_u8
                bytes = packet.read_blob
                raise DB::Error.new("MySQL BIT values must fit in 64 bits") if bytes.size > 8
                bytes.reduce(0_u64) { |value, byte| (value << 8) | byte.to_u64 }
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

class MySql::Statement
  private def perform_exec_or_query(args : Enumerable)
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
        DB::ExecResult.new(packet.read_lenenc_int.to_i64, packet.read_lenenc_int.to_i64)
      else
        MySql::ResultSet.new(self, packet.read_lenenc_int(header))
      end
    end
  end
end
