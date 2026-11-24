require "./spec_helper"

# Wait until the server is executing SLEEP, rather than relying on client timing.
private def mysql_cancel_when_running(token, id)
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

describe "MySQL execution control" do
  it "reports native read deadlines and restores the session limit on success and failure" do
    with_mysql do |queries, tx|
      connection = tx.connection
      connection.exec("SET SESSION max_execution_time = 23")
      queries.with_timeout(100.milliseconds).read_execution_timeout.value.should eq(100_i64)
      queries.read_execution_timeout.value.should eq(23_i64)
      events = [] of Example::MySQLStore::QueryEvent
      observed = queries.with_observer(->(event : Example::MySQLStore::QueryEvent) { events << event; nil })
      expect_raises(Example::MySQLStore::QueryTimeout) { observed.with_timeout(5.milliseconds).slow_value }
      events.last.error.should be_a(Example::MySQLStore::QueryTimeout)
      queries.read_execution_timeout.value.should eq(23_i64)
      queries.with_timeout(0.seconds).read_execution_timeout.value.should eq(0_i64)
      queries.read_execution_timeout.value.should eq(23_i64)
      expect_raises(ArgumentError, /only supports read-only SELECT/) { queries.with_timeout(1.second).create_author(name: "forbidden", bio: nil) }
      expect_raises(ArgumentError, /must not be negative/) { queries.with_timeout(-1.millisecond) }
      queries.list_authors.should be_empty
    end
  end

  it "cancels an executing query without borrowing another connection from a single-slot pool" do
    with_mysql do |queries, tx|
      token = Example::MySQLStore::CancellationToken.new
      controlled = queries.with_cancellation(token).with_observer(nil).with_transaction(tx)
      controlled.cancellation.should be(token)
      monitor = mysql_cancel_when_running(token, tx.connection.as(MySql::Connection).__crsql_connection_id)
      outcome : Bool | Exception = false
      begin
        expect_raises(Example::MySQLStore::QueryCancelled) { controlled.slow_value }
      ensure
        outcome = monitor.receive
      end
      outcome.should eq(true)
      5.times { controlled.with_cancellation(nil).list_authors.should be_empty }
      queries.create_author(name: "still in transaction", bio: nil)
      queries.list_authors.size.should eq(1)
    end
  end

  it "handles native error packets during result reading without leaving an unread result" do
    with_mysql do |queries, tx|
      32.times { |number| queries.create_author(name: "work #{number}", bio: nil) }
      expect_raises(Example::MySQLStore::QueryTimeout) { queries.with_timeout(5.milliseconds).slow_count }
      queries.list_authors.size.should eq(32)
      # The low-level error retains its numeric code for reliable classification.
      tx.connection.exec("SET SESSION max_execution_time = 5")
      error = expect_raises(MySql::Connection::PacketError) { queries.slow_count }
      error.code.should eq(3024)
      tx.connection.exec("SET SESSION max_execution_time = 0")
      queries.list_authors.size.should eq(32)
    end
  end

  it "rejects a cancelled operation before a write and preserves the original database error" do
    with_mysql do |queries|
      token = Example::MySQLStore::CancellationToken.new
      token.cancel
      expect_raises(Example::MySQLStore::QueryCancelled) { queries.with_cancellation(token).create_author(name: "cancelled", bio: nil) }
      queries.list_authors.should be_empty
      expect_raises(DB::NoResultsError) { queries.with_timeout(1.second).get_author(id: 999_i64) }
      queries.list_authors.should be_empty
    end
  end
end
