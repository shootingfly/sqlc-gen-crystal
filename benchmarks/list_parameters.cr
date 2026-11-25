require "../examples/mysql/generated/queries"
require "../examples/sqlite/generated/queries"

private def measure_list_parameters(label, queries)
  {8, 128, 512}.each do |size|
    ids = Array.new(size) { |index| index.to_i64 + 1 }
    unless queries.authors_by_ids(ids: ids, excluded: "missing").map(&.id) == [1_i64]
      raise "Incorrect warmup result"
    end
    GC.collect
    allocated = GC.stats.total_bytes
    checksum = 0_i64
    elapsed = Time.measure do
      1000.times do
        queries.authors_by_ids(ids: ids, excluded: "missing") do |row|
          checksum += row.id
        end
      end
    end
    bytes = GC.stats.total_bytes - allocated
    raise "Incorrect returned values" unless checksum == 1000
    puts "#{label}, 1000 queries with #{size} list values: #{elapsed.total_milliseconds.round(2)} ms, #{(bytes / 1024.0 / 1024).round(2)} MiB allocated"
  end
end

DB.open("sqlite3::memory:") do |db|
  db.using_connection do |connection|
    connection.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
    connection.exec("INSERT INTO authors VALUES (1, 'match', NULL)")
    measure_list_parameters("SQLite", Example::SQLiteStore::Queries.new(connection))
  end
end

if url = ENV["MYSQL_DATABASE_URL"]?
  DB.open(url) do |db|
    db.using_connection do |connection|
      connection.exec("CREATE TEMPORARY TABLE authors (id BIGINT PRIMARY KEY, name VARCHAR(255) NOT NULL, bio TEXT)")
      connection.exec("INSERT INTO authors VALUES (1, 'match', NULL)")
      measure_list_parameters("MySQL", Example::MySQLStore::Queries.new(connection))
    end
  end
end
