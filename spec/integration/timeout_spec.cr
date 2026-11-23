require "spec"
require "../../examples/postgresql/generated/queries"

private def with_timeout_store(&)
  url = ENV["DATABASE_URL"]
  url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
  DB.open(url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors RESTART IDENTITY")
      tx.connection.exec("SET LOCAL statement_timeout = '3s'")
      yield Example::Store::Queries.new(tx), tx, db
      tx.rollback
    end
  end
end

private def expect_statement_timeout(&)
  error = expect_raises(PQ::PQError) { yield }
  error.field_message(:code).should eq("57014")
end

private def first_author_with_timeout(queries)
  queries.with_timeout(1.second).list_authors { |row| return row }
  raise "no authors"
end

private class RollbackTimeoutCopySource
  include Enumerable(Example::Store::CopyAuthorsParams)

  def each(&)
    yield Example::Store::CopyAuthorsParams.new("Rollback", nil)
    raise DB::Rollback.new
  end
end

describe "server-side statement timeouts" do
  it "creates immutable query configurations and validates exact millisecond limits without executing queries" do
    with_timeout_store do |queries, _, _|
      queries.statement_timeout.should be_nil
      timed = queries.with_timeout(1.nanosecond)
      timed.statement_timeout.should eq(1.millisecond)
      timed.with_timeout(1.millisecond + 1.nanosecond).statement_timeout.should eq(2.milliseconds)
      timed.with_timeout(0.seconds).statement_timeout.should eq(0.seconds)
      timed.with_timeout(nil).statement_timeout.should be_nil
      queries.with_timeout(Int32::MAX.to_i64.milliseconds).statement_timeout.should eq(Int32::MAX.to_i64.milliseconds)
      expect_raises(ArgumentError, /must not be negative/) { queries.with_timeout(-1.nanosecond) }
      expect_raises(ArgumentError, /maximum/) { queries.with_timeout(Int32::MAX.to_i64.milliseconds + 1.nanosecond) }
      queries.statement_timeout.should be_nil
      queries.read_statement_timeout.configured_timeout.should eq("3s")
    end
  end

  it "applies the timeout on the existing connection and restores a preexisting transaction-local setting after success" do
    with_timeout_store do |queries, _, _|
      before = queries.read_statement_timeout
      timed = queries.with_timeout(2.seconds)
      during = timed.read_statement_timeout
      during.configured_timeout.should eq("2s")
      during.backend_id.should eq(before.backend_id)
      timed.wait_for_value(seconds: 0.0).value.should eq(1)
      after = queries.read_statement_timeout
      after.configured_timeout.should eq("3s")
      after.backend_id.should eq(before.backend_id)
      business = timed.timeout_parameter_names(statement_timeout: 123, __crsql_executor: "parameter")
      business.setting_value.should eq(123)
      business.value.should eq("parameter")
    end
  end

  it "rolls back a timed-out statement to its savepoint while preserving earlier work and allowing later queries" do
    with_timeout_store do |queries, _, _|
      author = queries.create_author(name: "Before", bio: nil)
      timed = queries.with_timeout(60.milliseconds)
      expect_statement_timeout { timed.wait_for_value(seconds: 0.3) }
      expect_statement_timeout { timed.wait_for_value?(seconds: 0.3) }
      expect_statement_timeout { timed.rename_author_after_wait(id: author.id, name: "Discarded", seconds: 0.3) }
      queries.get_author(id: author.id).name.should eq("Before")
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      queries.create_author(name: "After", bio: nil)
      queries.count_authors.total.should eq(2)
      timed.rename_author_after_wait(id: author.id, name: "Renamed", seconds: 0.0).should eq(1_i64)
      timed.deactivate_author(id: author.id).should be_nil
      timed.delete_author(id: author.id).rows_affected.should eq(1_i64)
      queries.read_statement_timeout.configured_timeout.should eq("3s")
    end
  end

  it "preserves optional results and row-cardinality errors instead of treating nil as an explicit rollback" do
    with_timeout_store do |queries, _, _|
      timed = queries.with_timeout(1.second)
      timed.get_author?(id: 999_i64).should be_nil
      expect_raises(DB::NoResultsError) { timed.get_author(id: 999_i64) }
      2.times { queries.create_author(name: "Duplicate", bio: nil) }
      expect_raises(DB::Error, /more than one row/) { timed.find_author_by_name(name: "Duplicate") }
      expect_raises(DB::Error, /more than one row/) { timed.find_author_by_name?(name: "Duplicate") }
      queries.count_authors.total.should eq(2)
      queries.read_statement_timeout.configured_timeout.should eq("3s")
    end
  end

  it "restores settings and resources on streamed timeout, break, non-local return and callback failures" do
    with_timeout_store do |queries, _, _|
      queries.create_author(name: "First", bio: nil)
      queries.create_author(name: "Second", bio: nil)
      expect_statement_timeout { queries.with_timeout(60.milliseconds).wait_for_values(seconds: 0.3) }
      expect_statement_timeout { queries.with_timeout(60.milliseconds).wait_for_values(seconds: 0.3) { |_| fail "unexpected row" } }
      timed = queries.with_timeout(1.second)
      timed.list_authors { |_| break }
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      first_author_with_timeout(queries).name.should eq("First")
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      expect_raises(ArgumentError, "callback failed") { timed.list_authors { |_| raise ArgumentError.new("callback failed") } }
      expect_raises(DB::Rollback) { timed.list_authors { |_| raise DB::Rollback.new } }
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      queries.transaction do |nested|
        nested.count_authors.total.should eq(2)
      end
    end
  end

  it "inherits configuration through explicit and nested transactions and with_transaction" do
    with_timeout_store do |queries, tx, db|
      configured = Example::Store::Queries.new(db, statement_timeout: 60.milliseconds)
      configured.with_transaction(tx).statement_timeout.should eq(60.milliseconds)
      configured.with_transaction(tx).read_statement_timeout.configured_timeout.should eq("60ms")
      configured.with_transaction(tx).transaction do |nested|
        nested.statement_timeout.should eq(60.milliseconds)
        expect_statement_timeout { nested.wait_for_value(seconds: 0.3) }
        nested.create_author(name: "Keep nested", bio: nil)
        nested.with_timeout(1.second).read_statement_timeout.configured_timeout.should eq("1s")
        nested.read_statement_timeout.configured_timeout.should eq("60ms")
      end
      queries.find_author_by_name?(name: "Keep nested").should_not be_nil
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      raw = Example::Store::Queries.new(tx.connection).with_timeout(1.second)
      expect_raises(DB::Error, /existing transaction/) { raw.count_authors }
      queries.count_authors.total.should eq(1)
    end
  end

  it "uses nil to inherit the server setting and zero to temporarily disable it" do
    with_timeout_store do |queries, tx, _|
      tx.connection.exec("SET LOCAL statement_timeout = '60ms'")
      timed = queries.with_timeout(1.second)
      timed.with_timeout(nil).read_statement_timeout.configured_timeout.should eq("60ms")
      disabled = timed.with_timeout(0.seconds)
      disabled.read_statement_timeout.configured_timeout.should eq("0")
      disabled.wait_for_value(seconds: 0.1).value.should eq(1)
      queries.read_statement_timeout.configured_timeout.should eq("60ms")
      expect_statement_timeout do
        queries.transaction { |nested| nested.wait_for_value(seconds: 0.3) }
      end
      queries.read_statement_timeout.configured_timeout.should eq("60ms")
    end
  end

  it "applies a fresh budget per batch item and preserves earlier successful items" do
    with_timeout_store do |queries, _, _|
      fast = Example::Store::BatchCreateAuthorsAfterWaitParams.new(name: "Fast", bio: nil, seconds: 0.0)
      slow = Example::Store::BatchCreateAuthorsAfterWaitParams.new(name: "Slow", bio: nil, seconds: 0.3)
      last = Example::Store::BatchCreateAuthorsAfterWaitParams.new(name: "Not run", bio: nil, seconds: 0.0)
      expect_statement_timeout { queries.with_timeout(60.milliseconds).batch_create_authors_after_wait([fast, slow, last]) }
      queries.list_authors.map(&.name).should eq(["Fast"])
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      input = Array.new(3) { |index| Example::Store::BatchCreateAuthorsAfterWaitParams.new(name: "Budget #{index}", bio: nil, seconds: 0.12) }
      queries.with_timeout(300.milliseconds).batch_create_authors_after_wait(input).size.should eq(3)
      callback_settings = [] of String?
      queries.with_timeout(1.second).batch_create_authors_after_wait([last]) do |_|
        callback_settings << queries.read_statement_timeout.configured_timeout
      end
      callback_settings.should eq(["3s"])
    end
  end

  it "times out COPY as one server statement and rolls back imported rows without poisoning the connection" do
    with_timeout_store do |queries, tx, _|
      tx.connection.exec("CREATE FUNCTION pg_temp.slow_author() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM pg_sleep(0.3); RETURN NEW; END $$")
      tx.connection.exec("CREATE TRIGGER slow_author BEFORE INSERT ON authors FOR EACH ROW EXECUTE FUNCTION pg_temp.slow_author()")
      items = [Example::Store::CopyAuthorsParams.new("Discarded", nil)]
      expect_statement_timeout { queries.with_timeout(60.milliseconds).copy_authors(items) }
      queries.count_authors.total.should eq(0)
      queries.read_statement_timeout.configured_timeout.should eq("3s")
      tx.connection.exec("DROP TRIGGER slow_author ON authors")
      queries.with_timeout(1.second).copy_authors(RollbackTimeoutCopySource.new).should eq(0_i64)
      queries.count_authors.total.should eq(0)
      queries.with_timeout(1.second).copy_authors(items).should eq(1_i64)
      queries.read_statement_timeout.configured_timeout.should eq("3s")
    end
  end

  it "restores session settings and releases a single pool connection after success and timeout" do
    url = ENV["DATABASE_URL"]
    url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
    DB.open(url) do |db|
      queries = Example::Store::Queries.new(db)
      before = queries.read_statement_timeout
      committed_id : Int64? = nil
      begin
        db.exec("SET statement_timeout = '4s'")
        configured = Example::Store::Queries.new(db, statement_timeout: 60.milliseconds)
        configured.read_statement_timeout.configured_timeout.should eq("60ms")
        created = configured.create_author(name: "timeout_commit_#{Random.rand(1_000_000)}", bio: nil)
        committed_id = created.id
        queries.get_author(id: created.id).should eq(created)
        expect_statement_timeout { configured.wait_for_value(seconds: 0.3) }
        after = queries.read_statement_timeout
        after.backend_id.should eq(before.backend_id)
        after.configured_timeout.should eq("4s")
        db.using_connection do |connection|
          standalone = Example::Store::Queries.new(connection, statement_timeout: 1.second)
          standalone.read_statement_timeout.configured_timeout.should eq("1s")
          expect_statement_timeout { standalone.with_timeout(60.milliseconds).wait_for_value(seconds: 0.3) }
          connection.query_one("SHOW statement_timeout", as: String).should eq("4s")
        end
        queries.read_statement_timeout.configured_timeout.should eq("4s")
      ensure
        if id = committed_id
          queries.delete_author(id: id)
        end
        db.query_one("SELECT set_config('statement_timeout', $1, false)", before.configured_timeout, as: String)
      end
    end
  end
end
