require "spec"
require "../../examples/sqlite/generated/queries"

def with_sqlite(*, cached : Bool = true, &)
  # A separate, single-connection in-memory database for each example.
  DB.open("sqlite3::memory:?max_pool_size=1&checkout_timeout=1&prepared_statements_cache=#{cached}") do |db|
    File.read(File.expand_path("../../examples/sqlite/schema.sql", __DIR__)).split(';').each do |statement|
      db.exec(statement) unless statement.strip.empty?
    end
    yield Example::SQLiteStore::Queries.new(db), db
  end
end
