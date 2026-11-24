require "./spec_helper"
require "file_utils"
require "../../examples/sqlite/generated/alternate/queries"

lib LibSQLite3
  fun crsql_test_next_statement = sqlite3_next_stmt(db : SQLite3, previous : Void*) : Void*
end

private def sqlite_statement_count(connection) : Int32
  count = 0
  statement = LibSQLite3.crsql_test_next_statement(connection, Pointer(Void).null)
  until statement.null?
    count += 1
    statement = LibSQLite3.crsql_test_next_statement(connection, statement)
  end
  count
end

private def with_uncached_sqlite(&)
  DB.open("sqlite3::memory:?prepared_statements_cache=false&max_pool_size=1&checkout_timeout=1") do |db|
    File.read(File.expand_path("../../examples/sqlite/schema.sql", __DIR__)).split(';').each do |sql|
      db.exec(sql) unless sql.strip.empty?
    end
    db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
    yield Example::SQLiteStore::Queries.new(db), db
  end
end

describe "SQLite uncached statement lifecycle" do
  it "keeps zero native handles after repeated pooled writes, returning results and streamed reads" do
    with_uncached_sqlite do |queries, db|
      64.times do |index|
        created = queries.create_author(name: "returning #{index}", bio: nil)
        queries.get_author(id: created.id).name.should eq(created.name)
        inserted = queries.insert_author(name: "inserted", bio: nil)
        queries.rename_author(id: inserted, name: "renamed").should eq(1)
        result = queries.insert_result(name: "result")
        result.rows_affected.should eq(1)
        queries.list_authors { |_| break }
        queries.delete_author(id: inserted)
        db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
      end
    end
  end

  it "finalizes failed executions and queries while preserving their original errors" do
    with_uncached_sqlite do |queries, db|
      author = queries.create_author(name: "first", bio: nil)
      db.using_connection do |connection|
        error = expect_raises(SQLite3::Exception) { connection.exec("INSERT INTO authors (id, name) VALUES (?, ?)", author.id, "duplicate") }
        error.extended_code.should eq(1555)
        sqlite_statement_count(connection).should eq(0)
        expect_raises(DB::Error, /more than one row/) do
          connection.query_one("SELECT 1 UNION ALL SELECT 2", as: Int64)
        end
        sqlite_statement_count(connection).should eq(0)
        expect_raises(SQLite3::Exception, /integer overflow/) do
          connection.query_one("SELECT abs(-9223372036854775808)", as: Int64)
        end
        sqlite_statement_count(connection).should eq(0)
        expect_raises(Exception, /does not support/) { connection.query("SELECT ?", [] of Int32) }
        sqlite_statement_count(connection).should eq(0)
      end
      original = Exception.new("callback failed")
      caught = expect_raises(Exception, "callback failed") { queries.list_authors { |_| raise original } }
      caught.same?(original).should be_true
      db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
      queries.get_author(id: author.id).name.should eq("first")
    end
  end

  it "owns convenience-helper handles while keeping explicit prepared handles caller-owned" do
    with_uncached_sqlite do |_, db|
      db.using_connection do |connection|
        connection.prepared.exec("INSERT INTO authors (name) VALUES (?)", "helper")
        connection.prepared.query_one("SELECT COUNT(*) FROM authors", as: Int64).should eq(1)
        sqlite_statement_count(connection).should eq(0)
        statement = connection.prepared("INSERT INTO authors (name) VALUES (?)")
        begin
          statement.exec("first").rows_affected.should eq(1)
          statement.exec("second").rows_affected.should eq(1)
          statement.closed?.should be_false
          sqlite_statement_count(connection).should eq(1)
        ensure
          statement.close
        end
        statement.close
        sqlite_statement_count(connection).should eq(0)
        statement = connection.prepared("SELECT ?")
        begin
          statement.scalar(1_i64).should eq(1)
          statement.scalar(2_i64).should eq(2)
          statement.closed?.should be_false
        ensure
          statement.close
        end
        sqlite_statement_count(connection).should eq(0)
      end
    end
  end

  it "releases transaction and savepoint commands across commit, rollback and multiple modules" do
    with_uncached_sqlite do |queries, db|
      queries.transaction do |tx|
        tx.create_author(name: "outer", bio: nil)
        tx.transaction do |nested|
          nested.create_author(name: "discarded", bio: nil)
          raise DB::Rollback.new
        end
        tx.transaction { |nested| nested.create_author(name: "committed", bio: nil) }
      end
      queries.transaction do |tx|
        tx.create_author(name: "rolled back", bio: nil)
        raise DB::Rollback.new
      end
      db.using_connection do |connection|
        alternate = Example::AlternateSQLiteStore::Queries.new(connection)
        alternate.list_authors.map(&.name).should eq(["outer", "committed"])
        sqlite_statement_count(connection).should eq(0)
        # Logical transaction cleanup must also finalize BEGIN/ROLLBACK handles.
        connection.transaction { |tx| tx.rollback }
        sqlite_statement_count(connection).should eq(0)
      end
    end
  end

  it "cleans up interrupted reads and writes without leaking handles or changing the timeout error" do
    with_uncached_sqlite do |queries, db|
      db.transaction do |tx|
        100.times { |number| tx.connection.exec("INSERT INTO work_values VALUES (?)", number) }
      end
      expect_raises(Example::SQLiteStore::QueryTimeout) { queries.with_timeout(5.milliseconds).slow_total }
      expect_raises(Example::SQLiteStore::QueryTimeout) { queries.with_timeout(5.milliseconds).slow_insert }
      db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
      queries.list_authors.should be_empty
      queries.create_author(name: "recovered", bio: nil).name.should eq("recovered")
    end
  end

  it "closes uncached file connections cleanly and preserves committed writes after reopening" do
    directory = File.tempname("crsql-sqlite-uncached-")
    Dir.mkdir(directory)
    url = "sqlite3:#{directory}/store.db?prepared_statements_cache=false&max_pool_size=1"
    begin
      DB.open(url) do |db|
        db.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
        queries = Example::SQLiteStore::Queries.new(db)
        queries.transaction { |tx| tx.insert_author(name: "persistent\0text", bio: nil) }
        db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
      end
      DB.open(url) do |db|
        Example::SQLiteStore::Queries.new(db).list_authors.map(&.name).should eq(["persistent\0text"])
        db.using_connection { |connection| sqlite_statement_count(connection).should eq(0) }
      end
    ensure
      FileUtils.rm_rf(directory)
    end
  end
end
