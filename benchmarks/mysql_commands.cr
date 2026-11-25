require "../examples/mysql/generated/queries"

if url = ENV["MYSQL_DATABASE_URL"]?
  {"disabled", "required"}.each do |encryption|
    uri = URI.parse(url)
    params = uri.query_params
    params["ssl-mode"] = encryption
    uri.query = params.to_s
    DB.open(uri.to_s) do |db|
      db.using_connection do |connection|
        query = "SELECT CAST(? AS SIGNED)"
        connection.query_one(query, 0_i64, as: Int64)
        GC.collect
        allocated = GC.stats.total_bytes
        checksum = 0_i64
        elapsed = Time.measure do
          5000.times { |index| checksum += connection.query_one(query, index.to_i64, as: Int64) }
        end
        raise "Incorrect returned values" unless checksum == 5000_i64 * 4999 // 2
        puts "MySQL 5000 prepared round trips, encryption=#{encryption}: #{elapsed.total_milliseconds.round(2)} ms, #{((GC.stats.total_bytes - allocated) / 1024.0 / 1024).round(2)} MiB allocated"

        connection.exec("CREATE TEMPORARY TABLE crsql_command_benchmark (id BIGINT PRIMARY KEY, value BIGINT)")
        connection.exec("INSERT INTO crsql_command_benchmark VALUES (1, 0)")
        update = "UPDATE crsql_command_benchmark SET value = ? WHERE id = 1"
        connection.exec(update, 0_i64)
        GC.collect
        allocated = GC.stats.total_bytes
        elapsed = Time.measure do
          2000.times { |index| connection.exec(update, index.to_i64) }
        end
        bytes = GC.stats.total_bytes - allocated
        raise "Incorrect final value" unless connection.query_one("SELECT value FROM crsql_command_benchmark", as: Int64) == 1999
        puts "MySQL 2000 prepared updates, encryption=#{encryption}: #{elapsed.total_milliseconds.round(2)} ms, #{(bytes / 1024.0 / 1024).round(2)} MiB allocated"
      end
    end
  end
else
  puts "Set MYSQL_DATABASE_URL to a dedicated test database for MySQL command benchmarks."
end
