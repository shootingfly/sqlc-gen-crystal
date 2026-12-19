require "./spec_helper"

# Two leased physical connections, committed seed rows and no enclosing fixture
# transaction: the server must really arbitrate locks and roll back a victim.
private def with_mysql_lock_pair(&)
  uri = URI.parse(ENV["MYSQL_DATABASE_URL"])
  params = uri.query_params
  params["max_pool_size"] = "2"
  params["checkout_timeout"] = "2"
  uri.query = params.to_s
  DB.open(uri.to_s) do |db|
    db.exec("DELETE FROM authors")
    root = Example::MySQLStore::Queries.new(db)
    first = root.create_author(name: "first", bio: nil)
    second = root.create_author(name: "second", bio: nil)
    begin
      db.using_connection do |left|
        db.using_connection do |right|
          left.query_one("SELECT CONNECTION_ID()", as: Int64).should_not eq(right.query_one("SELECT CONNECTION_ID()", as: Int64))
          left.exec("SET SESSION innodb_lock_wait_timeout = 5")
          right.exec("SET SESSION innodb_lock_wait_timeout = 1")
          yield left, right, first, second
        end
      end
    ensure
      db.exec("DELETE FROM authors")
    end
  end
end

private def wait_for_mysql_lock_wait(connection)
  deadline = Time.instant + 5.seconds
  loop do
    waiting = connection.query_one(<<-SQL, as: Int64)
      SELECT COUNT(*) FROM performance_schema.data_lock_waits
      WHERE BLOCKING_THREAD_ID IN (
        SELECT THREAD_ID FROM performance_schema.threads
        WHERE PROCESSLIST_ID = CONNECTION_ID()
      )
      SQL
    return if waiting > 0
    raise "Timed out waiting for the real MySQL lock wait" if Time.instant >= deadline
    sleep 5.milliseconds
  end
end

private def mysql_lock_worker_result(channel)
  select
  when error = channel.receive
    raise error if error
  when timeout(10.seconds)
    raise "MySQL lock worker did not finish"
  end
end

private def reject_mysql_transaction_start_while_reading(connection, &)
  connection.query("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)") do |rows|
    rows.move_next.should be_true
    rows.read(Int64).should eq(1)
    expect_raises(DB::Error, /active result/) { yield }
    rows.move_next.should be_true
    rows.read(Int64).should eq(2)
    rows.move_next.should be_false
  end
end

describe "MySQL transaction error recovery" do
  it "reuses the same connection after root transaction startup fails with an active result" do
    DB.open(ENV["MYSQL_DATABASE_URL"]) do |database|
      database.using_connection do |connection|
        queries = Example::MySQLStore::Queries.new(connection)
        # Cover both the initial policy lookup and a subsequent BEGIN.
        2.times do
          reject_mysql_transaction_start_while_reading(connection) do
            queries.transaction { fail "transaction should not start" }
          end
          queries.transaction { 42 }.should eq(42)
        end
      end
    end
  end

  it "reuses a parent after savepoint startup fails and preserves an existing child" do
    DB.open(ENV["MYSQL_DATABASE_URL"]) do |database|
      database.using_connection do |connection|
        Example::MySQLStore::Queries.new(connection).transaction do |outer|
          reject_mysql_transaction_start_while_reading(connection) do
            outer.transaction { fail "savepoint should not start" }
          end
          outer.transaction do |inner|
            2.times do
              expect_raises(DB::Error, /existing nested transaction/) do
                outer.transaction { fail "parent already has a child" }
              end
            end
            reject_mysql_transaction_start_while_reading(connection) do
              inner.transaction { fail "nested savepoint should not start" }
            end
            inner.transaction { 42 }.should eq(42)
          end
          outer.transaction { 42 }.should eq(42)
        end
      end
    end
  end

  {false, true}.each do |nested|
    it "preserves a real deadlock error and rejects the rolled-back transaction (nested=#{nested})" do
      with_mysql_lock_pair do |left, right, first, second|
        events = [] of Example::MySQLStore::QueryEvent
        observer = ->(event : Example::MySQLStore::QueryEvent) { events << event; nil }
        left_tx = left.begin_transaction
        right_tx = right.begin_transaction
        worker = Channel(Exception?).new(1)
        started = false
        begin
          winner = Example::MySQLStore::Queries.new(left_tx)
          victim = Example::MySQLStore::Queries.new(right_tx, observer: observer)
          victim = victim.with_timeout(0.seconds) if nested
          winner.rename_author(id: first, name: "winner")
          # InnoDB chooses the cheaper transaction as victim. Make the waiting
          # winner substantially more expensive than the one-row victim.
          24.times { |index| winner.create_author(name: "weight #{index}", bio: nil) }
          victim.rename_author(id: second, name: "victim")
          original : MySql::Connection::PacketError? = nil
          error = expect_raises(MySql::Connection::PacketError) do
            operation = ->(queries : Example::MySQLStore::Queries) do
              spawn do
                failure : Exception? = nil
                begin
                  winner.rename_author(id: second, name: "winner second")
                rescue caught
                  failure = caught
                ensure
                  worker.send(failure)
                end
              end
              started = true
              wait_for_mysql_lock_wait(right)
              begin
                queries.rename_author(id: first, name: "must roll back")
              rescue caught : MySql::Connection::PacketError
                original = caught
                raise caught
              end
            end
            if nested
              victim.transaction { |inner| operation.call(inner) }
            else
              operation.call(victim)
            end
          end
          error.code.should eq(1213)
          Example::MySQLStore.deadlock?(error).should be_true
          Example::MySQLStore.deadlock?(DB::Error.new("wrapped", cause: error)).should be_true
          Example::MySQLStore.unique_violation?(error).should be_false
          error.should be(original)
          events.last.error.should be(error)
          expect_raises(DB::Error, /rolled back/) { victim.create_author(name: "escaped write", bio: nil) }
          expect_raises(DB::Error, /rolled back/) { victim.transaction { } }
          # Even a swallowed server error cannot turn COMMIT into an apparent
          # success. Closing the logical root still releases it for reuse.
          expect_raises(DB::Error, /rolled back/) { right_tx.commit }
          right_tx.closed?.should be_true
          expect_raises(DB::Error, /closed/) { victim.create_author(name: "stale write", bio: nil) }
        ensure
          right_tx.rollback unless right_tx.closed?
          begin
            mysql_lock_worker_result(worker) if started
          ensure
            left_tx.rollback unless left_tx.closed?
          end
        end
        # Cleanup releases both logical transactions without discarding either
        # transport. Retrying starts a fresh transaction on the same connection.
        Example::MySQLStore::Queries.new(right).transaction do |retrying|
          retrying.get_author(id: second).name.should eq("second")
          retrying.rename_author(id: second, name: "retried")
        end
        Example::MySQLStore::Queries.new(left).get_author(id: second).name.should eq("retried")
        Example::MySQLStore::Queries.new(left).list_authors.map(&.name).sort.should eq(["first", "retried"])
        left.closed?.should be_false
        right.closed?.should be_false
      end
    end
  end

  {false, true}.each do |nested|
    it "honors the server rollback policy after a real lock timeout (nested=#{nested})" do
      with_mysql_lock_pair do |left, right, first, second|
        rollback_all = right.query_one("SELECT @@global.innodb_rollback_on_timeout", as: Int64) != 0
        blocker = left.begin_transaction
        transaction = right.begin_transaction
        begin
          Example::MySQLStore::Queries.new(blocker).rename_author(id: first, name: "locked")
          events = [] of Example::MySQLStore::QueryEvent
          observer = ->(event : Example::MySQLStore::QueryEvent) { events << event; nil }
          queries = Example::MySQLStore::Queries.new(transaction, observer: observer)
          queries.rename_author(id: second, name: "before timeout")
          original : MySql::Connection::PacketError? = nil
          error = expect_raises(MySql::Connection::PacketError) do
            operation = ->(controlled : Example::MySQLStore::Queries) do
              begin
                controlled.rename_author(id: first, name: "blocked")
              rescue caught : MySql::Connection::PacketError
                original = caught
                raise caught
              end
            end
            if nested
              queries.transaction { |inner| operation.call(inner) }
            else
              operation.call(queries)
            end
          end
          error.code.should eq(1205)
          error.should be(original)
          events.last.error.should be(error)
          if rollback_all
            expect_raises(DB::Error, /rolled back/) { queries.create_author(name: "escaped write", bio: nil) }
            expect_raises(DB::Error, /rolled back/) { queries.transaction { } }
            transaction.rollback
          else
            queries.get_author(id: second).name.should eq("before timeout")
            queries.transaction { |inner| inner.rename_author(id: second, name: "continued") }
            blocker.rollback
            # The failed statement itself can be retried in the original
            # transaction once the blocker releases its lock.
            queries.rename_author(id: first, name: "retried in original transaction").should eq(1)
            transaction.commit
          end
        ensure
          transaction.rollback unless transaction.closed?
          blocker.rollback unless blocker.closed?
        end
        root = Example::MySQLStore::Queries.new(right)
        root.get_author(id: second).name.should eq(rollback_all ? "second" : "continued")
        root.get_author(id: first).name.should eq(rollback_all ? "first" : "retried in original transaction")
        root.transaction { |retrying| retrying.rename_author(id: first, name: "retried") }
        Example::MySQLStore::Queries.new(left).get_author(id: first).name.should eq("retried")
        left.closed?.should be_false
        right.closed?.should be_false
      end
    end
  end

  it "closes nested and root transactions when a lock error is swallowed before commit" do
    with_mysql_lock_pair do |left, right, first, second|
      rollback_all = right.query_one("SELECT @@global.innodb_rollback_on_timeout", as: Int64) != 0
      blocker = left.begin_transaction
      begin
        Example::MySQLStore::Queries.new(blocker).rename_author(id: first, name: "locked")
        root = Example::MySQLStore::Queries.new(right)
        original : MySql::Connection::PacketError? = nil
        run = -> do
          root.transaction do |queries|
            queries.rename_author(id: second, name: "before timeout")
            queries.transaction do |inner|
              begin
                inner.rename_author(id: first, name: "blocked")
              rescue caught : MySql::Connection::PacketError
                original = caught
              end
              # Leaving this block normally attempts to commit the savepoint.
            end
          end
        end
        if rollback_all
          expect_raises(DB::Error, /rolled back/) { run.call }
        else
          run.call
        end
        original.not_nil!.code.should eq(1205)
        root.get_author(id: second).name.should eq(rollback_all ? "second" : "before timeout")
        # No stale logical transaction/savepoint survives either commit path.
        root.transaction do |queries|
          queries.transaction { |inner| inner.rename_author(id: second, name: "fresh transaction") }
        end
        right.closed?.should be_false
      ensure
        blocker.rollback unless blocker.closed?
      end
      Example::MySQLStore::Queries.new(left).get_author(id: second).name.should eq("fresh transaction")
    end
  end
end
