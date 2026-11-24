require "./spec_helper"

private def with_sqlite_work(&)
  with_sqlite do |queries, db|
    db.transaction do |tx|
      100.times { |number| tx.connection.exec("INSERT INTO work_values VALUES (?)", number) }
    end
    yield queries, db
  end
end

describe "SQLite execution control" do
  it "interrupts a running query at its deadline and leaves the connection reusable" do
    with_sqlite_work do |queries|
      events = [] of Example::SQLiteStore::QueryEvent
      observed = queries.with_observer(->(event : Example::SQLiteStore::QueryEvent) { events << event; nil })
      expect_raises(Example::SQLiteStore::QueryTimeout) { observed.with_timeout(5.milliseconds).slow_total }
      events.last.error.should be_a(Example::SQLiteStore::QueryTimeout)
      queries.with_timeout(0.seconds).list_authors.should be_empty
      expect_raises(ArgumentError, /must not be negative/) { queries.with_timeout(-1.millisecond) }
    end
  end

  it "cancels CPU-bound execution from another thread" do
    with_sqlite_work do |queries|
      token = Example::SQLiteStore::CancellationToken.new
      canceller = Thread.new do
        # Native SQLite work blocks the executing scheduler thread.
        delay = LibC::Timespec.new(tv_sec: 0, tv_nsec: 20_000_000)
        LibC.nanosleep(pointerof(delay), Pointer(LibC::Timespec).null)
        token.cancel
      end
      begin
        expect_raises(Example::SQLiteStore::QueryCancelled) { queries.with_cancellation(token).slow_total }
      ensure
        canceller.join
      end
      queries.list_authors.should be_empty
    end
  end

  it "rejects pre-cancelled writes and preserves control settings across clones" do
    with_sqlite_work do |queries|
      token = Example::SQLiteStore::CancellationToken.new
      token.cancel
      controlled = queries.with_cancellation(token).with_timeout(1.second).with_observer(nil)
      controlled.cancellation.should be(token)
      expect_raises(Example::SQLiteStore::QueryCancelled) { controlled.create_author(name: "cancelled", bio: nil) }
      queries.list_authors.should be_empty
    end
  end

  it "preserves the caller's read transaction after a read deadline" do
    with_sqlite_work do |queries, db|
      db.transaction do |tx|
        bound = queries.with_transaction(tx)
        bound.create_author(name: "kept", bio: nil)
        expect_raises(Example::SQLiteStore::QueryTimeout) { bound.with_timeout(5.milliseconds).slow_total }
        bound.list_authors.map(&.name).should eq(["kept"])
        tx.rollback
      end
      queries.list_authors.should be_empty
    end
  end

  it "preserves the interruption error when SQLite rolls back an interrupted write transaction" do
    with_sqlite_work do |queries, db|
      db.transaction do |tx|
        bound = queries.with_transaction(tx)
        bound.create_author(name: "must roll back", bio: nil)
        expect_raises(Example::SQLiteStore::QueryTimeout) { bound.with_timeout(5.milliseconds).slow_insert }
        expect_raises(DB::Error, /transaction was rolled back/) { bound.list_authors }
        tx.rollback
      end
      queries.list_authors.should be_empty
    end
  end

  it "restores outer progress control after a nested query during streaming" do
    with_sqlite_work do |_, db|
      db.using_connection do |connection|
        queries = Example::SQLiteStore::Queries.new(connection)
        token = Example::SQLiteStore::CancellationToken.new
        expect_raises(Example::SQLiteStore::QueryCancelled) do
          queries.with_cancellation(token).stream_sequence do |row|
            if row.value == 0
              queries.with_timeout(1.second).list_authors.should be_empty
              token.cancel
            end
          end
        end
        queries.list_authors.should be_empty
      end
    end
  end
end
