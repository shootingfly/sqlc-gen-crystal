require "../examples/mysql/generated/queries"

class MySql::Connection
  def initialize(*, crsql_decode_benchmark : IO)
    super(DB::Connection::Options.new)
    @socket = crsql_decode_benchmark
  end
end

def measure_runtime(label, &)
  GC.collect
  allocated = GC.stats.total_bytes
  elapsed = Time.measure { yield }
  puts "#{label}: #{elapsed.total_milliseconds.round(2)} ms, #{((GC.stats.total_bytes - allocated) / 1024.0 / 1024).round(2)} MiB allocated"
end

{ {32, 100000}, {1024, 20000}, {65536, 1000} }.each do |(size, count)|
  payload = "x" * size
  wire = IO::Memory.new
  wire.write(Bytes[(size & 255).to_u8, ((size >> 8) & 255).to_u8, ((size >> 16) & 255).to_u8, 0])
  wire << payload
  connection = MySql::Connection.new(crsql_decode_benchmark: IO::Memory.new)
  checksum = 0_i64
  measure_runtime("decode #{count} strings of #{size} bytes") do
    count.times do
      wire.rewind
      connection.__crsql_packet_sequence = 0_u8
      value = MySql::ReadPacket.new(wire, connection).read_string(size)
      checksum += value.bytesize + value.byte_at(0) + value.byte_at(size - 1)
    end
  end
  raise "Incorrect decoded contents" unless checksum == count.to_i64 * (size + 240)
end

if url = ENV["MYSQL_DATABASE_URL"]?
  DB.open(url) do |db|
    db.using_connection do |connection|
      connection.exec("CREATE TEMPORARY TABLE crsql_decode_benchmark (short_value VARCHAR(1024), long_value TEXT)")
      payload = "x" * 1024
      insert = "INSERT INTO crsql_decode_benchmark VALUES " + Array.new(64, "(?, ?)").join(", ")
      values = Array.new(128, payload)
      32.times { connection.exec(insert, args: values) }
      {true, false}.each do |prepared|
        query = "SELECT short_value, long_value FROM crsql_decode_benchmark"
        checksum = 0_i64
        source = prepared ? connection : connection.unprepared
        # Prepare and warm the connection outside the measured section.
        source.query_each(query) { |row| row.read(String); row.read(String) }
        measure_runtime("read 10 x 2048 real rows, prepared=#{prepared}") do
          10.times do
            source.query_each(query) do |row|
              checksum += row.read(String).bytesize + row.read(String).bytesize
            end
          end
        end
        raise "Incorrect row contents" unless checksum == 10_i64 * 2048 * 2048
      end
    end
  end
end
