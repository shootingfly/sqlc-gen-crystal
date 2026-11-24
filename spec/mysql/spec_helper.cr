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
      tx.connection.exec("DELETE FROM precise_values")
      tx.connection.exec("DELETE FROM large_values")
      yield Example::MySQLStore::Queries.new(tx), tx, db
      tx.rollback
    end
  end
end

# Wait until the server is executing SLEEP, rather than relying on client timing.
def mysql_cancel_when_running(token, id)
  ready = Channel(Exception?).new(1)
  done = Channel(Bool | Exception).new(1)
  spawn do
    started = false
    result : Bool | Exception = false
    begin
      DB.open(ENV["MYSQL_DATABASE_URL"]) do |monitor|
        started = true
        ready.send(nil)
        200.times do
          state = monitor.query_one?("SELECT STATE FROM information_schema.PROCESSLIST WHERE ID = ?", id, as: String)
          if state && state.downcase.includes?("sleep")
            token.cancel
            result = true
            break
          end
          sleep 5.milliseconds
        end
      end
    rescue error
      ready.send(error) unless started
      result = error
    ensure
      done.send(result)
    end
  end
  if error = ready.receive
    raise error
  end
  done
end
