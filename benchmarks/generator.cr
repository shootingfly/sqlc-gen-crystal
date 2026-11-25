require "../src/crsql"
require "digest/sha256"

def measure(label, &)
  GC.collect
  allocated = GC.stats.total_bytes
  elapsed = Time.measure { yield }
  puts "#{label}: #{elapsed.total_milliseconds.round(2)} ms, #{((GC.stats.total_bytes - allocated) / 1024.0 / 1024).round(2)} MiB allocated"
end

{1000, 5000, 10000}.each do |count|
  sql = "SELECT " + Array.new(count) { |index| "column_#{index}" }.join(", ") + " FROM source WHERE id = $1"
  measure("5 tokenizations, #{count} columns") { 5.times { raise "token mismatch" unless CrSQL::SQL.tokens(sql).size == count * 2 + 6 } }
end

{100, 500, 1000}.each do |count|
  tables = Array.new(count) do |index|
    {rel: {name: "table_#{index}"}, columns: [{name: "id", type: {name: "int8"}, not_null: true}]}
  end
  queries = Array.new(count) do |index|
    {name: "ReadTable#{index}", cmd: ":one", text: "SELECT id FROM table_#{index}", columns: [{name: "id", type: {name: "int8"}, not_null: true, table: {name: "table_#{index}"}}]}
  end
  request = CrSQL::Protocol::Request.from_json({settings: {engine: "postgresql"}, catalog: {schemas: [{name: "public", tables: tables}]}, queries: queries, plugin_options: Base64.strict_encode({emit_table_models: true}.to_json)}.to_json)
  measure("3 generations, #{count} tables/queries") do
    3.times do
      source = CrSQL::Generator.new(request).generate["queries.cr"]
      puts "  #{Digest::SHA256.hexdigest(source)}" if ENV["PRINT_DIGEST"]?
    end
  end
end
