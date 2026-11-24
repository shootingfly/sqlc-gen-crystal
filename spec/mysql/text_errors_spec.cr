require "./spec_helper"

private class MySQLTextErrorWire < IO
  getter written = IO::Memory.new

  def initialize(@input : IO::Memory)
  end

  def read(slice : Bytes)
    @input.read(slice)
  end

  def write(slice : Bytes) : Nil
    written.write(slice)
  end

  def consumed : Int64
    @input.pos.to_i64
  end
end

class MySql::Connection
  def initialize(*, crsql_text_error_test : IO)
    super(DB::Connection::Options.new(prepared_statements: false))
    @socket = crsql_text_error_test
  end
end

private def text_error_frame(io, payload : Bytes, sequence)
  length = payload.size
  io.write(Bytes[(length & 255).to_u8, ((length >> 8) & 255).to_u8, ((length >> 16) & 255).to_u8, sequence.to_u8])
  io.write(payload)
end

private def text_result_metadata(io)
  text_error_frame(io, Bytes[3], 1)
  { {"id", 0x08_u8}, {"name", 0xfd_u8}, {"bio", 0xfd_u8} }.each_with_index do |(name, type), index|
    column = IO::Memory.new
    {"def", "test", "authors", "authors", name, name}.each do |value|
      column.write_byte(value.bytesize.to_u8)
      column << value
    end
    column.write(Bytes[0x0c, 0x21, 0, 255, 0, 0, 0, type, 0, 0, 0, 0, 0])
    text_error_frame(io, column.to_slice, index + 2)
  end
  text_error_frame(io, Bytes[0xfe, 0, 0, 2, 0], 5)
end

private def text_result_error(io, code, after_row)
  text_result_metadata(io)
  sequence = 6
  if after_row
    text_error_frame(io, Bytes[1, '1'.ord.to_u8, 5, 'f'.ord.to_u8, 'i'.ord.to_u8, 'r'.ord.to_u8, 's'.ord.to_u8, 't'.ord.to_u8, 0xfb], sequence)
    sequence += 1
  end
  error = IO::Memory.new
  error.write_byte(0xff_u8)
  error.write_bytes(code.to_u16, IO::ByteFormat::LittleEndian)
  error << "#70100original server error"
  text_error_frame(io, error.to_slice, sequence)
end

private def text_result_success(io)
  text_result_metadata(io)
  text_error_frame(io, Bytes[1, '7'.ord.to_u8, 2, 'o'.ord.to_u8, 'k'.ord.to_u8, 0xfb], 6)
  text_error_frame(io, Bytes[0xfe, 0, 0, 2, 0], 7)
end

describe "MySQL text result errors" do
  {false, true}.each do |after_row|
    it "preserves the server error and next response with a preceding row=#{after_row}" do
      input = IO::Memory.new
      code = after_row ? 1213 : 1317
      text_result_error(input, code, after_row)
      boundary = input.pos
      text_result_success(input)
      input.rewind
      wire = MySQLTextErrorWire.new(input)
      connection = MySql::Connection.new(crsql_text_error_test: wire)
      events = [] of Example::MySQLStore::QueryEvent
      observer = ->(event : Example::MySQLStore::QueryEvent) { events << event; nil }
      queries = Example::MySQLStore::Queries.new(connection, observer: observer)
      seen = [] of Int64
      error = expect_raises(MySql::Connection::PacketError, "original server error") do
        queries.list_authors { |row| seen << row.id }
      end
      error.code.should eq(code)
      seen.should eq(after_row ? [1_i64] : [] of Int64)
      events.size.should eq(1)
      events.first.error.should be(error)
      wire.consumed.should eq(boundary)
      connection.closed?.should be_false
      queries.list_authors.map(&.id).should eq([7_i64])
      events.size.should eq(2)
      events.last.success?.should be_true
    end
  end

  it "preserves connection-loss errors without reading again during result cleanup" do
    input = IO::Memory.new
    text_result_error(input, 1053, true)
    boundary = input.pos
    input.rewind
    wire = MySQLTextErrorWire.new(input)
    connection = MySql::Connection.new(crsql_text_error_test: wire)
    error = expect_raises(DB::ConnectionLost) { Example::MySQLStore::Queries.new(connection).list_authors }
    error.cause.should be_a(MySql::Connection::PacketError)
    error.cause.as(MySql::Connection::PacketError).code.should eq(1053)
    connection.closed?.should be_true
    wire.consumed.should eq(boundary)
  end

  it "cancels a real text query, reports QueryCancelled and reuses a single-slot pool connection" do
    uri = URI.parse(ENV["MYSQL_DATABASE_URL"])
    params = uri.query_params
    params["prepared_statements"] = "false"
    params["max_pool_size"] = "1"
    uri.query = params.to_s
    DB.open(uri.to_s) do |db|
      db.using_connection do |connection|
        original_id = connection.as(MySql::Connection).__crsql_connection_id
        token = Example::MySQLStore::CancellationToken.new
        monitor = mysql_cancel_when_running(token, original_id)
        outcome : Bool | Exception = false
        events = [] of Example::MySQLStore::QueryEvent
        observer = ->(event : Example::MySQLStore::QueryEvent) { events << event; nil }
        queries = Example::MySQLStore::Queries.new(connection, observer: observer)
        finished = Channel(Nil).new(1)
        spawn do
          select
          when finished.receive
          when timeout(5.seconds)
            connection.as(MySql::Connection).__crsql_abort
          end
        end
        begin
          error = expect_raises(Example::MySQLStore::QueryCancelled) { queries.with_cancellation(token).slow_value }
          events.size.should eq(1)
          events.first.error.should be(error)
        ensure
          outcome = monitor.receive
          finished.send(nil)
        end
        outcome.should eq(true)
        connection.closed?.should be_false
        queries.read_execution_timeout.value.should eq(0)
        connection.as(MySql::Connection).__crsql_connection_id.should eq(original_id)
      end
    end
  end
end
