class MySql::Connection::PacketError
  getter code : Int32?

  def initialize(message : String, @code : Int32? = nil)
    super(message)
  end
end

class MySql::Connection
  # A discarded transport cannot perform a rollback. Let crystal-db close the
  # logical transaction without replacing the original cancellation failure.
  def perform_rollback_transaction
    unprepared.exec("ROLLBACK") unless closed?
  end

  def perform_rollback_savepoint(name)
    unprepared.exec("ROLLBACK TO #{name}") unless closed?
  end

  def handle_err_packet(packet)
    code = packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_i32
    packet.skip(6)
    message = packet.read_string
    error = PacketError.new(message, code)
    if {1053, 1152, 1927, 2006, 2013}.includes?(code)
      raise DB::ConnectionLost.new(self, error)
    end
    raise error
  end
end

class MySql::ResultSet
  def move_next : Bool
    return false if @eof_reached
    @row_packet.try(&.discard)
    @row_packet = packet = @conn.build_read_packet
    @header = packet.read_byte!
    if @header == 0xfe_u8
      @eof_reached = true
      return false
    elsif @header == 0xff_u8
      @eof_reached = true
      @conn.handle_err_packet(packet)
    end
    @column_index = 0
    packet.read_fully(@null_bitmap_slice)
    true
  rescue error
    @eof_reached = true
    raise error
  end
end
