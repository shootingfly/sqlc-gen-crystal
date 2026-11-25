require "../src/crsql"
require "digest/sha256"

{"records", "*"}.each do |table|
  {0, 5, 25, 100}.each do |count|
    rules = Array.new(count) do |index|
      {column: "#{table}.field_#{index}", crystal_type: "Domain::Value", converter: "Domain::Converter"}
    end
    columns = Array.new(20) do |index|
      {name: "field_#{index}", type: {name: "int8"}, not_null: true, table: {name: "records"}}
    end
    queries = Array.new(100) do |index|
      {name: "ReadRecord#{index}", cmd: ":many", text: "SELECT #{columns.map(&.[:name]).join(", ")} FROM records", columns: columns}
    end
    request = CrSQL::Protocol::Request.from_json({settings: {engine: "postgresql"}, queries: queries, plugin_options: Base64.strict_encode({overrides: rules}.to_json)}.to_json)
    GC.collect
    allocated = GC.stats.total_bytes
    digest = ""
    elapsed = Time.measure do
      3.times do
        source = CrSQL::Generator.new(request).generate["queries.cr"]
        digest = Digest::SHA256.hexdigest(source) if ENV["PRINT_DIGEST"]?
      end
    end
    puts "3 generations, 100 queries with 20 fields, #{count} #{table == "*" ? "wildcard" : "exact"} overrides: #{elapsed.total_milliseconds.round(2)} ms, #{((GC.stats.total_bytes - allocated) / 1024.0 / 1024).round(2)} MiB allocated"
    puts "  #{digest}" unless digest.empty?
  end
end
