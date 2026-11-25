require "./spec_helper"

private class PacketWire < IO
  getter written = IO::Memory.new
  getter write_sizes = [] of Int32
  @closed = false

  def initialize(@fail_after : Int32? = nil)
  end

  def read(slice : Bytes)
    0
  end

  def write(slice : Bytes) : Nil
    raise IO::Error.new("closed test transport") if @closed
    write_sizes << slice.size
    if limit = @fail_after
      available = Math.max(limit - written.size, 0)
      if slice.size > available
        written.write(slice[0, available])
        raise IO::Error.new("test write interrupted")
      end
    end
    written.write(slice)
  end

  def close
    @closed = true
  end
end

class MySql::Connection
  # Exercise the actual packet implementation without authenticating a socket.
  def initialize(*, crsql_packet_test : IO, packet_size : Int32 = 64 * 1024 * 1024)
    super(DB::Connection::Options.new)
    @socket = crsql_packet_test
    @__crsql_max_packet_size = packet_size
  end
end

private def packet_header(io, length, sequence)
  io.write(Bytes[(length & 255).to_u8, ((length >> 8) & 255).to_u8, ((length >> 16) & 255).to_u8, sequence.to_u8])
end

describe "MySQL physical packet framing" do
  maximum = MySql::Connection::CRSQL_PACKET_PAYLOAD

  it "coalesces tiny frames in the original staging buffer" do
    {0, 1, 32, 60}.each do |size|
      wire = PacketWire.new
      connection = MySql::Connection.new(crsql_packet_test: wire, packet_size: 1024)
      payload = Bytes.new(size) { |index| (index % 251).to_u8 }
      connection.write_packet(255) { |packet| packet.write(payload) }
      wire.write_sizes.should eq([size + 4])
      wire.written.to_slice[0, 4].should eq(Bytes[(size & 255).to_u8, ((size >> 8) & 255).to_u8, 0, 255])
      wire.written.to_slice[4, size].should eq(payload)
      connection.__crsql_packet_sequence.should eq(0_u8)
    end
  end

  it "preserves ordinary framing for full and large staging buffers" do
    {61, 64, 1024, 4096}.each do |size|
      wire = PacketWire.new
      connection = MySql::Connection.new(crsql_packet_test: wire, packet_size: size)
      payload = Bytes.new(size, 42_u8)
      connection.write_packet { |packet| packet.write(payload) }
      wire.write_sizes.should eq([4, size])
      wire.written.to_slice[4, size].should eq(payload)
    end
  end

  it "completes local encoding before sending and remains usable after an encoding error" do
    wire = PacketWire.new
    connection = MySql::Connection.new(crsql_packet_test: wire)
    expect_raises(ArgumentError, "invalid local value") do
      connection.write_packet do |packet|
        packet.write_byte(1_u8)
        raise ArgumentError.new("invalid local value")
      end
    end
    wire.written.size.should eq(0)
    wire.write_sizes.should be_empty
    connection.closed?.should be_false
    connection.write_packet { |packet| packet.write_byte(42_u8) }
    wire.written.to_slice.should eq(Bytes[1, 0, 0, 0, 42])
  end

  {maximum - 1, maximum, maximum + 1, 2 * maximum}.each do |size|
    it "writes and reads #{size} payload bytes with correct continuation and termination" do
      wire = PacketWire.new
      connection = MySql::Connection.new(crsql_packet_test: wire)
      payload = Bytes.new(size) { |i| (i % 251).to_u8 }
      connection.write_packet { |packet| packet.write(payload) }
      input = wire.written
      input.rewind
      remaining = size
      sequence = 0_u8
      loop do
        header = uninitialized UInt8[4]
        input.read_fully(header.to_slice)
        length = header[0].to_i | (header[1].to_i << 8) | (header[2].to_i << 16)
        length.should eq(Math.min(remaining, maximum))
        header[3].should eq(sequence)
        input.skip(length)
        remaining -= length
        sequence &+= 1_u8
        break if length < maximum
      end
      input.pos.should eq(input.size)
      connection.__crsql_packet_sequence.should eq(sequence)
      # The next logical message must not be consumed as continuation data.
      packet_header(input, 1, sequence)
      input.write_byte(42_u8)
      input.rewind
      connection.__crsql_packet_sequence = 0_u8
      packet = MySql::ReadPacket.new(input, connection)
      actual = Bytes.new(size)
      packet.read_fully(actual)
      actual.should eq(payload)
      packet.read_byte.should be_nil
      packet.discard
      next_packet = MySql::ReadPacket.new(input, connection)
      next_packet.read_byte.should eq(42_u8)
    end
  end

  it "bounds reads to the physical payload and drains continuations on early exit" do
    input = IO::Memory.new
    packet_header(input, maximum, 255)
    input.write(Bytes.new(maximum, 7_u8))
    packet_header(input, 1, 0)
    input.write_byte(8_u8)
    packet_header(input, 1, 1)
    input.write_byte(9_u8)
    input.rewind
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
    connection.__crsql_packet_sequence = 255_u8
    packet = MySql::ReadPacket.new(input, connection)
    packet.read_byte.should eq(7_u8)
    packet.discard
    MySql::ReadPacket.new(input, connection).read_byte.should eq(9_u8)
    short = IO::Memory.new
    packet_header(short, 1, 2)
    short.write_byte(10_u8)
    packet_header(short, 1, 3)
    short.write_byte(11_u8)
    short.rewind
    packet = MySql::ReadPacket.new(short, connection)
    packet.read(Bytes.new(100)).should eq(1)
    packet.read_byte.should be_nil
    MySql::ReadPacket.new(short, connection).read_byte.should eq(11_u8)
  end

  it "reads owned strings with exact byte lengths, zero bytes and lazy character counts" do
    {"", "你好\0尾", String.new(Bytes[0xff, 0, 0xfe])}.each do |value|
      input = IO::Memory.new
      packet_header(input, value.bytesize, 0)
      input << value
      packet_header(input, 1, 1)
      input.write_byte(42_u8)
      input.rewind
      connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
      actual = MySql::ReadPacket.new(input, connection).read_string(value.bytesize)
      actual.to_slice.should eq(value.to_slice)
      actual.size.should eq(value.size)
      MySql::ReadPacket.new(input, connection).read_byte.should eq(42_u8)
      input.clear
      input << "z" * value.bytesize
      actual.to_slice.should eq(value.to_slice)
    end
  end

  it "reads strings across continuation packets without consuming the next message" do
    value = "x" * (maximum - 1) + "你好\0"
    input = IO::Memory.new
    packet_header(input, maximum, 0)
    input.write(value.to_slice[0, maximum])
    packet_header(input, value.bytesize - maximum, 1)
    input.write(value.to_slice[maximum..])
    packet_header(input, 1, 2)
    input.write_byte(42_u8)
    input.rewind
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
    MySql::ReadPacket.new(input, connection).read_string(value.bytesize).should eq(value)
    MySql::ReadPacket.new(input, connection).read_byte.should eq(42_u8)
  end

  it "discards truncated or oversized strings before returning a value" do
    input = IO::Memory.new(Bytes[4, 0, 0, 0, 1, 2])
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
    packet = MySql::ReadPacket.new(input, connection)
    expect_raises(DB::ConnectionLost) { packet.read_string(4) }
    connection.closed?.should be_true
    input = IO::Memory.new(Bytes[9, 0, 0, 0, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
    packet = MySql::ReadPacket.new(input, connection)
    expect_raises(DB::Error, /value exceeds/) { packet.read_lenenc_string }
    connection.closed?.should be_true
  end

  it "wraps outgoing sequence numbers and resets at a new command" do
    wire = PacketWire.new
    connection = MySql::Connection.new(crsql_packet_test: wire)
    connection.write_packet(255) { |packet| packet.write(Bytes.new(maximum)) }
    wire.written.to_slice[3].should eq(255_u8)
    wire.written.to_slice[maximum + 7].should eq(0_u8)
    connection.__crsql_packet_sequence.should eq(1_u8)
    position = wire.written.size
    connection.write_packet { |packet| packet.write_byte(1_u8) }
    wire.written.to_slice[position + 3].should eq(0_u8)
  end

  it "rejects oversized outgoing messages before sending any bytes and remains usable" do
    wire = PacketWire.new
    connection = MySql::Connection.new(crsql_packet_test: wire, packet_size: 1024)
    expect_raises(ArgumentError, /crsql_max_packet_size/) do
      connection.write_packet { |packet| packet.write(Bytes.new(1025)) }
    end
    wire.written.size.should eq(0)
    connection.closed?.should be_false
    connection.write_packet { |packet| packet.write_byte(1_u8) }
    wire.written.size.should eq(5)
  end

  it "discards connections with truncated headers, payloads or an incorrect sequence" do
    {Bytes[1, 0], Bytes[2, 0, 0, 0, 7], Bytes[1, 0, 0, 1, 7]}.each do |data|
      connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
      packet : MySql::ReadPacket? = nil
      expect_raises(DB::Error) do
        packet = MySql::ReadPacket.new(IO::Memory.new(data), connection)
        packet.not_nil!.discard
      end
      packet.try(&.discard)
      connection.closed?.should be_true
    end
  end

  it "rejects oversized incoming values and cumulative continuation lengths before allocating them" do
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new, packet_size: 1024)
    input = IO::Memory.new
    packet_header(input, 1025, 0)
    input.rewind
    expect_raises(DB::Error, /crsql_max_packet_size/) { MySql::ReadPacket.new(input, connection) }
    connection.closed?.should be_true
    input = IO::Memory.new
    packet_header(input, maximum, 0)
    input.write(Bytes.new(maximum))
    packet_header(input, 1, 1)
    input.rewind
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new, packet_size: maximum)
    packet = MySql::ReadPacket.new(input, connection)
    expect_raises(DB::Error, /crsql_max_packet_size/) { packet.discard }
    packet.discard
    connection.closed?.should be_true
    input = IO::Memory.new(Bytes[9, 0, 0, 0, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
    connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
    packet = MySql::ReadPacket.new(input, connection)
    expect_raises(DB::Error, /value exceeds/) { packet.read_blob }
    connection.closed?.should be_true
  end

  it "rejects invalid packet limits before opening a transport" do
    %w(0 1023 1073741825 nope 1.5).each do |size|
      expect_raises(ArgumentError, /crsql_max_packet_size/) { DB.open("mysql://root@127.0.0.1:1/test?crsql_max_packet_size=#{size}") }
    end
  end

  it "requires a correctly sequenced final fragment even at an exact multiple" do
    {Bytes.empty, Bytes[0, 0], Bytes[0, 0, 0, 2]}.each do |tail|
      input = IO::Memory.new
      packet_header(input, maximum, 0)
      input.write(Bytes.new(maximum))
      input.write(tail)
      input.rewind
      connection = MySql::Connection.new(crsql_packet_test: PacketWire.new)
      packet = MySql::ReadPacket.new(input, connection)
      expect_raises(DB::Error) { packet.discard }
      packet.discard
      connection.closed?.should be_true
    end
  end

  it "discards a transport after a partial write and preserves its original error" do
    wire = PacketWire.new(fail_after: 4)
    connection = MySql::Connection.new(crsql_packet_test: wire)
    expect_raises(IO::Error, "test write interrupted") do
      connection.write_packet { |packet| packet.write_byte(1_u8) }
    end
    connection.closed?.should be_true
    wire.written.size.should eq(4)
    expect_raises(DB::Error, "MySQL connection is closed") do
      connection.write_packet { |packet| packet.write_byte(1_u8) }
    end
    wire.written.size.should eq(4)
  end
end
