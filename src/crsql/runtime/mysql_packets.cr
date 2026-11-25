class MySql::Connection
  {% unless @type.has_constant?("CRSQL_PACKET_PAYLOAD") %}
    CRSQL_PACKET_PAYLOAD = 0x00ff_ffff
  {% end %}

  getter __crsql_max_packet_size : Int32 = 64 * 1024 * 1024
  property __crsql_packet_sequence : UInt8 = 0_u8

  def write_packet(seq = 0, &)
    raise DB::Error.new("MySQL connection is closed") if closed?
    # Complete encoding and validation before sending even the first header.
    # A rejected local value must leave the connection usable.
    content = IO::Memory.new(64)
    yield WritePacket.new(content, self)
    payload = content.to_slice
    if payload.size > __crsql_max_packet_size
      raise ArgumentError.new("MySQL message exceeds crsql_max_packet_size (#{__crsql_max_packet_size} bytes)")
    end
    sequence = seq.to_u8!
    offset = 0
    begin
      if payload.size <= 60
        # Fit the header in the original staging buffer. A bounded overlapping
        # move avoids a second transport write without growing the allocation.
        content.write_bytes(0_u32)
        frame = content.to_slice
        frame.to_unsafe.move_to(frame.to_unsafe + 4, payload.size)
        frame[0] = (payload.size & 0xff).to_u8
        frame[1] = ((payload.size >> 8) & 0xff).to_u8
        frame[2] = ((payload.size >> 16) & 0xff).to_u8
        frame[3] = sequence
        @socket.write(frame)
        sequence &+= 1_u8
      else
        loop do
          length = Math.min(payload.size - offset, CRSQL_PACKET_PAYLOAD)
          header = StaticArray[
            (length & 0xff).to_u8,
            ((length >> 8) & 0xff).to_u8,
            ((length >> 16) & 0xff).to_u8,
            sequence,
          ]
          @socket.write(header.to_slice)
          @socket.write(payload[offset, length])
          sequence &+= 1_u8
          offset += length
          # An exact multiple requires a final empty packet.
          break if length < CRSQL_PACKET_PAYLOAD
        end
      end
      @socket.flush
      @__crsql_packet_sequence = sequence
    rescue error : IO::Error
      raise error if __crsql_disposing?
      __crsql_abort
      raise error unless error.is_a?(IO::EOFError)
      raise DB::ConnectionLost.new(self, cause: error)
    end
  end
end

class MySql::ResultSet
  def do_close
    unless @conn.closed?
      while move_next
      end
      @row_packet.try(&.discard)
    end
  ensure
    super
  end
end

class MySql::TextResultSet
  def do_close
    unless @conn.closed?
      while move_next
      end
      @row_packet.try(&.discard)
    end
  ensure
    super
  end

  def move_next : Bool
    return false if @eof_reached
    @row_packet.try(&.discard)
    @row_packet = row_packet = @conn.build_read_packet
    @first_byte = row_packet.read_byte!
    # 0xfe is also the length prefix for a large text-protocol value.
    if @first_byte == 0xfe && row_packet.__crsql_remaining < 8
      @eof_reached = true
      return false
    elsif @first_byte == 0xff
      # An error terminates the result; there is no subsequent end packet.
      @eof_reached = true
      @conn.handle_err_packet(row_packet)
    end
    @column_index = 0
    @first_row_packet = true
    true
  rescue error
    @eof_reached = true
    raise error
  end
end

class MySql::ReadPacket
  @__crsql_continues : Bool = false
  @__crsql_total : Int64 = 0_i64
  @__crsql_failed : Bool = false

  def initialize(@io : IO, @connection : Connection)
    __crsql_read_header
  end

  private def __crsql_fail(error : Exception) : NoReturn
    @__crsql_failed = true
    @remaining = 0
    @__crsql_continues = false
    @connection.__crsql_abort
    raise error unless error.is_a?(IO::EOFError)
    raise DB::ConnectionLost.new(@connection, cause: error)
  end

  private def __crsql_read_header : Nil
    header = uninitialized UInt8[4]
    @io.read_fully(header.to_slice)
    @seq = header[3]
    unless @seq == @connection.__crsql_packet_sequence
      __crsql_fail(DB::Error.new("MySQL packet sequence mismatch: expected #{@connection.__crsql_packet_sequence}, got #{@seq}"))
    end
    @connection.__crsql_packet_sequence = @seq &+ 1_u8
    @length = @remaining = header[0].to_i + (header[1].to_i << 8) + (header[2].to_i << 16)
    @__crsql_total += @length
    if @__crsql_total > @connection.__crsql_max_packet_size
      __crsql_fail(DB::Error.new("MySQL message exceeds crsql_max_packet_size (#{@connection.__crsql_max_packet_size} bytes)"))
    end
    @__crsql_continues = @length == Connection::CRSQL_PACKET_PAYLOAD
  rescue error : IO::Error
    __crsql_fail(error)
  end

  def read(slice : Bytes)
    return 0 if slice.empty? || @__crsql_failed
    while @remaining == 0 && @__crsql_continues
      __crsql_read_header
    end
    return 0 if @remaining == 0
    length = Math.min(slice.size, @remaining)
    @io.read_fully(slice[0, length])
    @remaining -= length
    length
  rescue error : IO::Error
    __crsql_fail(error)
  end

  def read_string(length)
    size = __crsql_value_size(length)
    return "" if size == 0
    # Fill the final string directly; a temporary byte buffer doubles the
    # allocation and copies every text value once more.
    String.new(size) do |buffer|
      read_fully(Slice.new(buffer, size))
      {size, 0}
    end
  rescue error : IO::Error
    __crsql_fail(error)
  end

  def read_blob
    __crsql_read_bytes(read_lenenc_int)
  end

  private def __crsql_value_size(length) : Int32
    if length > @connection.__crsql_max_packet_size
      __crsql_fail(DB::Error.new("MySQL value exceeds crsql_max_packet_size"))
    end
    length.to_i32
  end

  private def __crsql_read_bytes(length) : Bytes
    bytes = Bytes.new(__crsql_value_size(length))
    read_fully(bytes)
    bytes
  rescue error : IO::Error
    __crsql_fail(error)
  end

  def discard
    return if @__crsql_failed
    buffer = uninitialized UInt8[4096]
    while read(buffer.to_slice) > 0
    end
  end
end
