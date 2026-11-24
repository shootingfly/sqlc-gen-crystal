require "spec"
require "../../examples/mysql/generated/queries"

def with_mysql(&)
  url = ENV["MYSQL_DATABASE_URL"]? || raise "Set MYSQL_DATABASE_URL to a dedicated test database"
  separator = url.includes?('?') ? "&" : "?"
  DB.open(url + separator + "max_pool_size=1&checkout_timeout=2") do |db|
    db.transaction do |tx|
      tx.connection.exec("DELETE FROM authors")
      tx.connection.exec("DELETE FROM type_values")
      tx.connection.exec("DELETE FROM exact_values")
      tx.connection.exec("DELETE FROM native_values")
      tx.connection.exec("DELETE FROM temporal_values")
      yield Example::MySQLStore::Queries.new(tx), tx, db
      tx.rollback
    end
  end
end
