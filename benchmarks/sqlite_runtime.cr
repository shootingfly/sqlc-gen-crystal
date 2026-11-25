require "../examples/sqlite/generated/queries"

DB.open("sqlite3::memory:") do |db|
  db.using_connection do |connection|
    count = 100000
    sum = count.to_i64 * (count + 1) // 2
    prefix = "WITH RECURSIVE numbers(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM numbers WHERE i < #{count}) "
    cases = {
      "integer" => {"SELECT i, i+1, i+2, i+3 FROM numbers", (4_i64 * sum + 6_i64 * count).to_f64},
      "float"   => {"SELECT i*0.5, i*1.5, i*2.5, i*3.5 FROM numbers", (8_i64 * sum).to_f64},
      "text"    => {"SELECT 'row', 'row', 'row', 'row' FROM numbers", (12_i64 * count).to_f64},
      "mixed"   => {"SELECT i, CASE WHEN i%2=0 THEN i END, i*0.5, 'row' FROM numbers", 1.5 * sum + (count // 2).to_i64 * (count // 2 + 1) + 3 * count},
    }
    cases.each do |kind, (projection, expected)|
      query = prefix + projection
      connection.query_each(query) { |row| 4.times { row.read } }
      GC.collect
      allocated = GC.stats.total_bytes
      checksum = 0.0
      integer_checksum = 0_i64
      elapsed = Time.measure do
        3.times do
          connection.query_each(query) do |row|
            case kind
            when "integer"
              4.times { integer_checksum += row.read(Int64) }
            when "float"
              4.times { checksum += row.read(Float64) }
            when "text"
              4.times { integer_checksum += row.read(String).bytesize }
            else
              checksum += row.read(Int64)
              checksum += row.read(Int64?) || 0_i64
              checksum += row.read(Float64)
              checksum += row.read(String).bytesize
            end
          end
        end
      end
      raise "Incorrect decoded values" unless checksum + integer_checksum == 3 * expected
      puts "SQLite #{kind}, 3 x #{count} rows of 4 fields: #{elapsed.total_milliseconds.round(2)} ms, #{((GC.stats.total_bytes - allocated) / 1024.0 / 1024).round(2)} MiB allocated"
    end
  end
end
