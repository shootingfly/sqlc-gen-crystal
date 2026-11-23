require "spec"
require "log/spec"
require "../../examples/postgresql/generated/queries"
require "../../examples/postgresql/generated/naming/queries"
require "../../examples/postgresql/generated/typed/queries"

alias ObservedStore = Example::Store

private def observer_url
  url = ENV["DATABASE_URL"]
  url + (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=0.1"
end

private def with_observer_store(&)
  DB.open(observer_url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors RESTART IDENTITY")
      tx.connection.exec("SET LOCAL statement_timeout = '3s'")
      events = [] of ObservedStore::QueryEvent
      callback = ObservedStore::QueryObserver.new { |event| events << event }
      yield ObservedStore::Queries.new(tx, observer: callback), events, tx, db
      tx.rollback
    end
  end
end

private def first_observed_author(queries)
  queries.list_authors { |row| return row }
  raise "Expected an author"
end

private class ObserverCopySource
  include Enumerable(ObservedStore::CopyAuthorsParams)

  def initialize(@failure : Exception)
  end

  def each(&)
    yield ObservedStore::CopyAuthorsParams.new("Discarded", nil)
    raise @failure
  end
end

private class ObserverBatchSource
  include Enumerable(ObservedStore::BatchCreateAuthorsParams)

  def initialize(@failure : Exception)
  end

  def each(&)
    yield ObservedStore::BatchCreateAuthorsParams.new("Partial", nil)
    raise @failure
  end
end

private class ObserverBrokenBackend < Log::Backend
  def initialize
    super(:direct)
  end

  def write(entry : Log::Entry) : Nil
    raise ArgumentError.new("logging failed")
  end
end

describe "query observers" do
  it "is opt-in, supports immutable replacement and disabling, and emits no automatic query logs" do
    with_observer_store do |queries, events, tx, _|
      plain = ObservedStore::Queries.new(tx)
      plain.observer.should be_nil
      plain.count_authors.total.should eq(0)
      queries.with_observer(nil).count_authors.total.should eq(0)
      events.should be_empty
      queries.observer.should_not be_nil
      replacement = [] of ObservedStore::QueryEvent
      derived = queries.with_observer(ObservedStore::QueryObserver.new { |event| replacement << event })
      Log.capture("crsql.*") do |logs|
        derived.count_authors.total.should eq(0)
        logs.empty
      end
      replacement.map(&.query_name).should eq(["CountAuthors"])
      events.should be_empty
      queries.count_authors.total.should eq(0)
      events.size.should eq(1)
    end
  end

  it "reports one event per real call including parameter records, nil results and every mutation" do
    with_observer_store do |queries, events, _, _|
      author = queries.create_author(ObservedStore::CreateAuthorParams.new("private input", nil))
      queries.get_author?(ObservedStore::GetAuthorParams.new(999_i64)).should be_nil
      queries.rename_author(ObservedStore::RenameAuthorParams.new("Renamed", author.id)).should eq(1_i64)
      queries.deactivate_author(id: author.id).should be_nil
      queries.delete_author(id: author.id).rows_affected.should eq(1_i64)
      events.map(&.query_name).should eq(["CreateAuthor", "GetAuthor", "RenameAuthor", "DeactivateAuthor", "DeleteAuthor"])
      events.each do |event|
        event.duration.should be >= Time::Span.zero
        event.success?.should be_true
        event.error.should be_nil
        event.responds_to?(:params).should be_false
        event.responds_to?(:sql).should be_false
        event.inspect.should_not contain("private input")
      end
    end
  end

  it "retains the exact errors for missing rows, excess rows, argument validation and database failures" do
    with_observer_store do |queries, events, _, _|
      missing = expect_raises(DB::NoResultsError) { queries.get_author(id: 999_i64) }
      events.last.error.should be(missing)
      events.last.success?.should be_false
      2.times { queries.create_author(name: "Duplicate", bio: nil) }
      %w(strict optional).each do |variant|
        failure = expect_raises(DB::Error, /more than one row/) do
          variant == "strict" ? queries.find_author_by_name(name: "Duplicate") : queries.find_author_by_name?(name: "Duplicate")
        end
        events.last.error.should be(failure)
      end
      invalid = expect_raises(ArgumentError, /must not be empty/) do
        queries.find_authors_by_list(excluded: "Nobody", ids: [] of Int64, names: ["Nobody"])
      end
      events.last.query_name.should eq("FindAuthorsByList")
      events.last.error.should be(invalid)
      database_error = expect_raises(PQ::PQError) do
        queries.with_timeout(1.second).create_book(author_id: 999_i64, title: "Foreign key failure")
      end
      events.last.query_name.should eq("CreateBook")
      events.last.error.should be(database_error)
      queries.count_authors.total.should eq(2)
    end
  end

  it "times through complete result consumption and user row callbacks and observes early exits" do
    with_observer_store do |queries, events, _, _|
      2.times { |index| queries.create_author(name: "Author #{index}", bio: nil) }
      events.clear
      queries.list_authors { |_| sleep 10.milliseconds }
      events.size.should eq(1)
      events.last.duration.should be >= 20.milliseconds
      events.last.success?.should be_true
      queries.list_authors { |row| break row.name }.should eq("Author 0")
      first_observed_author(queries).name.should eq("Author 0")
      failure = ArgumentError.new("row callback failed")
      caught = expect_raises(ArgumentError) { queries.list_authors { |_| raise failure } }
      caught.should be(failure)
      events.last.error.should be(failure)
      events.map(&.query_name).should eq(Array.new(4, "ListAuthors"))
      events[1].success?.should be_true
      events[2].success?.should be_true
      rollback = DB::Rollback.new
      expect_raises(DB::Rollback) { queries.list_authors { |_| raise rollback } }
      events.last.error.should be(rollback)
      queries.count_authors.total.should eq(2)
    end
  end

  it "records binding converter failures before sending a statement" do
    with_observer_store do |_, _, tx, _|
      events = [] of Example::TypedStore::QueryEvent
      callback = Example::TypedStore::QueryObserver.new { |event| events << event }
      typed = Example::TypedStore::Queries.new(tx, observer: callback)
      failure = expect_raises(ArgumentError, /Invalid public.author_status enum value/) do
        typed.set_status(status: Example::TypedStore::AuthorStatus.new(999), optional_status: nil, id: Example::RecordId.new(1_i64))
      end
      events.size.should eq(1)
      events.last.query_name.should eq("SetStatus")
      events.last.error.should be(failure)
      tx.connection.query_one("SELECT 1", as: Int32).should eq(1)
    end
  end

  it "inherits observers through timeout changes and transaction objects without observing helper statements" do
    with_observer_store do |queries, events, tx, db|
      checked = ObservedStore::QueryObserver.new do |event|
        tx.connection.query_one("SHOW statement_timeout", as: String).should eq("3s")
        events << event
      end
      inherited = ObservedStore::Queries.new(db, observer: checked).with_transaction(tx).with_timeout(40.milliseconds)
      inherited.observer.should eq(checked)
      failure = expect_raises(PQ::PQError) { inherited.wait_for_value(seconds: 0.2) }
      events.size.should eq(1)
      events.last.error.should be(failure)
      events.last.query_name.should eq("WaitForValue")
      tx.connection.query_one("SHOW statement_timeout", as: String).should eq("3s")
      inherited.with_timeout(nil).transaction do |nested|
        nested.observer.should eq(checked)
        nested.transaction { |inner| inner.create_author(name: "Nested", bio: nil) }
        nested.count_authors.total.should eq(1)
      end
      events.map(&.query_name).should eq(["WaitForValue", "CreateAuthor", "CountAuthors"])
    end
  end

  it "includes connection-pool wait failures in the event and leaves the checked-out connection usable" do
    with_observer_store do |queries, events, tx, db|
      pool_queries = ObservedStore::Queries.new(db, observer: queries.observer)
      failure = expect_raises(DB::PoolTimeout) { pool_queries.count_authors }
      events.size.should eq(1)
      events.last.query_name.should eq("CountAuthors")
      events.last.error.should be(failure)
      events.last.duration.should be >= 90.milliseconds
      tx.connection.query_one("SELECT 1", as: Int32).should eq(1)
    end
  end

  it "observes a complete batch once, including empty batches and input or callback errors" do
    with_observer_store do |queries, events, _, _|
      items = [ObservedStore::BatchCreateAuthorsParams.new("First", nil), ObservedStore::BatchCreateAuthorsParams.new("Second", nil)]
      queries.batch_create_authors(items).size.should eq(2)
      events.map(&.query_name).should eq(["BatchCreateAuthors"])
      queries.batch_create_authors([] of ObservedStore::BatchCreateAuthorsParams).should be_empty
      events.size.should eq(2)
      failure = ArgumentError.new("batch callback failed")
      expect_raises(ArgumentError) { queries.batch_create_authors(items) { |_| raise failure } }
      events.size.should eq(3)
      events.last.error.should be(failure)
      expect_raises(ArgumentError) { queries.batch_create_authors(ObserverBatchSource.new(failure)) }
      events.size.should eq(4)
      events.last.error.should be(failure)
      queries.batch_find_authors?([ObservedStore::BatchFindAuthorsParams.new("Missing")]).should eq([nil])
      events.last.success?.should be_true
      events.last.query_name.should eq("BatchFindAuthors")
    end
  end

  it "observes COPY after completion or rollback and preserves explicit rollback's zero result" do
    with_observer_store do |queries, events, _, _|
      items = [ObservedStore::CopyAuthorsParams.new("Imported", nil)]
      queries.copy_authors(items).should eq(1_i64)
      events.size.should eq(1)
      events.last.query_name.should eq("CopyAuthors")
      events.last.success?.should be_true
      failure = ArgumentError.new("copy source failed")
      expect_raises(ArgumentError) { queries.copy_authors(ObserverCopySource.new(failure)) }
      events.last.error.should be(failure)
      queries.copy_authors(ObserverCopySource.new(DB::Rollback.new)).should eq(0_i64)
      events.last.success?.should be_true
      events.size.should eq(3)
      queries.count_authors.total.should eq(1)
    end
  end

  it "isolates failing observers, preserves original errors and avoids logging exception messages or parameters" do
    with_observer_store do |queries, _, _, _|
      observer_failure = ArgumentError.new("private observer message")
      broken = queries.with_observer(ObservedStore::QueryObserver.new { |_| raise observer_failure })
      Log.capture("crsql.observer") do |logs|
        broken.create_author(name: "private parameter", bio: nil).name.should eq("private parameter")
        logs.next(:warn, "Query observer failed")
        logs.entry.data[:query_name].to_s.should eq("CreateAuthor")
        logs.entry.data.to_s.should_not contain("private parameter")
        logs.entry.data.to_s.should_not contain("private observer message")
        expect_raises(DB::NoResultsError) { broken.get_author(id: 999_i64) }
        logs.next(:warn, "Query observer failed")
      end
      backend = ObserverBrokenBackend.new
      Log.builder.bind("crsql.observer", :warn, backend)
      begin
        broken.count_authors.total.should eq(1)
        expect_raises(DB::NoResultsError) { broken.get_author(id: 999_i64) }
      ensure
        Log.builder.unbind("crsql.observer", :warn, backend)
      end
      queries.count_authors.total.should eq(1)
    end
  end

  it "reports one event for batch-many, batch-exec and per-item timeout failures" do
    with_observer_store do |queries, events, _, _|
      author = queries.create_author(name: "Before", bio: nil)
      events.clear
      queries.batch_list_authors([ObservedStore::BatchListAuthorsParams.new(0_i64)]).size.should eq(1)
      queries.batch_rename_authors([ObservedStore::BatchRenameAuthorsParams.new("After", author.id)]) { |result| result.rows_affected.should eq(1_i64) }
      input = [ObservedStore::BatchCreateAuthorsAfterWaitParams.new("Slow", nil, 0.2)]
      failure = expect_raises(PQ::PQError) { queries.with_timeout(40.milliseconds).batch_create_authors_after_wait(input) }
      events.map(&.query_name).should eq(["BatchListAuthors", "BatchRenameAuthors", "BatchCreateAuthorsAfterWait"])
      events.last.error.should be(failure)
      queries.get_author(id: author.id).name.should eq("After")
    end
  end

  it "invokes the observer after pooled result sets have released their only connection and excludes observer time" do
    DB.open(observer_url) do |db|
      plain = ObservedStore::Queries.new(db)
      events = [] of ObservedStore::QueryEvent
      pool_checks = [] of Int64
      callback = ObservedStore::QueryObserver.new do |event|
        events << event
        pool_checks << plain.count_authors.total
        sleep 20.milliseconds
      end
      queries = ObservedStore::Queries.new(db, observer: callback)
      started = Time.instant
      queries.wait_for_value(seconds: 0.01).value.should eq(1)
      elapsed = Time.instant - started
      elapsed.should be >= events.last.duration + 20.milliseconds
      events.size.should eq(1)
      pool_checks.size.should eq(1)
      pool_checks.first.should be >= 0
    end
  end

  it "passes observers through open and uses original query names after renaming" do
    events = [] of ObservedStore::QueryEvent
    callback = ObservedStore::QueryObserver.new { |event| events << event }
    ObservedStore.open(observer_url, observer: callback) { |queries| queries.count_authors.total.should be >= 0 }
    events.map(&.query_name).should eq(["CountAuthors"])
    DB.open(observer_url) do |db|
      named_events = [] of Example::NamedStore::QueryEvent
      observer = Example::NamedStore::QueryObserver.new { |event| named_events << event }
      queries = Example::NamedStore::Queries.new(db, observer: observer)
      queries.get_named_author?(author_id: Example::RecordId.new(999_i64)).should be_nil
      named_events.map(&.query_name).should eq(["GetNamedAuthor"])
    end
  end
end
