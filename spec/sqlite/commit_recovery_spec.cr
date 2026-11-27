require "./spec_helper"
require "file_utils"

private def with_sqlite_commit_database(&)
  directory = File.tempname("crsql-sqlite-commit-")
  Dir.mkdir(directory)
  begin
    DB.open("sqlite3:#{directory}/store.db?journal_mode=delete&foreign_keys=on&busy_timeout=10&max_pool_size=2&checkout_timeout=1") do |db|
      db.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
      yield db
    end
  ensure
    FileUtils.rm_rf(directory)
  end
end

private class SQLiteRollbackFailureConnection < SQLite3::Connection
  def perform_rollback_transaction
    raise DB::Error.new("injected rollback failure")
  end
end

private class SQLiteSavepointRollbackFailureConnection < SQLite3::Connection
  def perform_rollback_savepoint(name)
    raise DB::Error.new("injected savepoint rollback failure")
  end
end

describe "SQLite commit failure recovery" do
  it "discards an uncached connection after a savepoint rollback fails during a stream" do
    options = DB::Connection::Options.new(prepared_statements_cache: false)
    connection = SQLiteSavepointRollbackFailureConnection.new(options, SQLite3::Connection::Options.new)
    begin
      connection.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
      queries = Example::SQLiteStore::Queries.new(connection).with_timeout(1.second)
      original = ArgumentError.new("nested block error")
      error = expect_raises(ArgumentError, "nested block error") do
        queries.transaction do |outer|
          outer.create_author(name: "pending", bio: nil)
          outer.list_authors do |_|
            outer.transaction { raise original }
          end
        end
      end
      error.should be(original)
      connection.closed?.should be_true
    ensure
      connection.close
    end
  end

  {false, true}.each do |manual|
    it "lets outer transactions unwind safely after nested cleanup discards the connection (manual=#{manual})" do
      connection = SQLiteSavepointRollbackFailureConnection.new(DB::Connection::Options.new, SQLite3::Connection::Options.new)
      begin
        original = ArgumentError.new("nested block error")
        run = ->(queries : Example::SQLiteStore::Queries) do
          queries.transaction { raise original }
        end
        error = expect_raises(ArgumentError, "nested block error") do
          if manual
            connection.transaction { |tx| run.call(Example::SQLiteStore::Queries.new(tx)) }
          else
            Example::SQLiteStore::Queries.new(connection).transaction { |tx| run.call(tx) }
          end
        end
        error.should be(original)
        connection.closed?.should be_true
      ensure
        connection.close unless connection.closed?
      end
    end
  end

  {:generated, :manual_root, :manual_savepoint}.each do |context|
    it "rejects an outer commit when its block caught a nested cleanup failure (context=#{context})" do
      connection = SQLiteSavepointRollbackFailureConnection.new(DB::Connection::Options.new, SQLite3::Connection::Options.new)
      begin
        run = ->(outer : Example::SQLiteStore::Queries) do
          expect_raises(ArgumentError, "nested block error") do
            outer.transaction { raise ArgumentError.new("nested block error") }
          end
        end
        expect_raises(DB::Error, /connection was discarded/) do
          case context
          when :generated
            Example::SQLiteStore::Queries.new(connection).transaction { |outer| run.call(outer) }
          when :manual_root
            connection.transaction { |outer| run.call(Example::SQLiteStore::Queries.new(outer)) }
          else
            connection.transaction do |outer|
              outer.transaction { |nested| run.call(Example::SQLiteStore::Queries.new(nested)) }
            end
          end
        end
        connection.closed?.should be_true
      ensure
        connection.close unless connection.closed?
      end
    end
  end

  {false, true}.each do |commit_failure|
    it "discards a connection when rollback fails and preserves the original error (commit=#{commit_failure})" do
      connection = SQLiteRollbackFailureConnection.new(DB::Connection::Options.new, SQLite3::Connection::Options.new(foreign_keys: "on"))
      begin
        connection.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
        connection.exec("CREATE TABLE parents (id INTEGER PRIMARY KEY)")
        connection.exec("CREATE TABLE children (parent_id INTEGER REFERENCES parents(id) DEFERRABLE INITIALLY DEFERRED)")
        queries = Example::SQLiteStore::Queries.new(connection)
        original = ArgumentError.new("original block error")
        if commit_failure
          error = expect_raises(SQLite3::Exception, /FOREIGN KEY/) do
            queries.transaction do |tx|
              tx.create_author(name: "pending", bio: nil)
              connection.exec("INSERT INTO children VALUES (1)")
            end
          end
          error.extended_code.should eq(787)
        else
          error = expect_raises(ArgumentError, "original block error") do
            queries.transaction do |tx|
              tx.create_author(name: "pending", bio: nil)
              raise original
            end
          end
          error.should be(original)
        end
        connection.closed?.should be_true
      ensure
        connection.close unless connection.closed?
      end
    end
  end

  {nil, :immediate}.each do |mode|
    it "rolls back a failed block commit and returns a reusable pooled connection (mode=#{mode})" do
      with_sqlite_commit_database do |db|
        root = Example::SQLiteStore::Queries.new(db)
        db.using_connection do |reader|
          reading = reader.begin_transaction
          begin
            Example::SQLiteStore::Queries.new(reading).list_authors.should be_empty
            error = expect_raises(SQLite3::Exception, /locked/) do
              root.transaction(mode: mode) { |tx| tx.create_author(name: "must roll back", bio: nil) }
            end
            error.code.should eq(5)
            error.extended_code.should eq(5)
            # Only the writer can be borrowed here: the reader is still held.
            root.list_authors.should be_empty
            reading.rollback
            root.transaction(mode: mode) { |tx| tx.create_author(name: "fresh", bio: nil) }
            root.list_authors.map(&.name).should eq(["fresh"])
          ensure
            reading.rollback unless reading.closed?
          end
        end
      end
    end
  end

  it "cleans up deferred foreign-key commit failures on the original connection" do
    with_sqlite_commit_database do |db|
      db.exec("CREATE TABLE parents (id INTEGER PRIMARY KEY)")
      db.exec("CREATE TABLE children (parent_id INTEGER REFERENCES parents(id) DEFERRABLE INITIALLY DEFERRED)")
      db.using_connection do |connection|
        queries = Example::SQLiteStore::Queries.new(connection)
        error = expect_raises(SQLite3::Exception, /FOREIGN KEY/) do
          queries.transaction do |tx|
            tx.create_author(name: "must roll back", bio: nil)
            connection.exec("INSERT INTO children VALUES (1)")
          end
        end
        error.extended_code.should eq(787)
        LibSQLite3.crsql_get_autocommit(connection).should eq(1)
        queries.list_authors.should be_empty
        connection.query_one("SELECT COUNT(*) FROM children", as: Int64).should eq(0)
        queries.transaction do |tx|
          connection.exec("INSERT INTO parents VALUES (1)")
          connection.exec("INSERT INTO children VALUES (1)")
          tx.create_author(name: "fresh", bio: nil)
        end
        queries.list_authors.first.name.should eq("fresh")
        connection.closed?.should be_false
      end
    end
  end

  it "keeps manual transactions active so callers can retry their own commit" do
    with_sqlite_commit_database do |db|
      db.using_connection do |reader|
        db.using_connection do |writer|
          reading = reader.begin_transaction
          writing = writer.begin_transaction
          begin
            Example::SQLiteStore::Queries.new(reading).list_authors.should be_empty
            Example::SQLiteStore::Queries.new(writing).create_author(name: "manual", bio: nil)
            expect_raises(SQLite3::Exception, /locked/) { writing.commit }
            writing.closed?.should be_false
            LibSQLite3.crsql_get_autocommit(writer).should eq(0)
            reading.rollback
            writing.commit
            Example::SQLiteStore::Queries.new(reader).list_authors.first.name.should eq("manual")
          ensure
            writing.rollback unless writing.closed?
            reading.rollback unless reading.closed?
          end
        end
      end
    end
  end
end
