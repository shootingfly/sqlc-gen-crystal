require "./spec_helper"
require "../../examples/sqlite/generated/alternate/queries"

private def reject_sqlite_savepoint_start_with_active_statement(root, parent)
  name = root.savepoint_name.not_nil!.succ
  root.connection.prepared("SAVEPOINT #{name}").query do
    expect_raises(DB::Error, /active result/) do
      parent.transaction { fail "savepoint should not start" }
    end
  end
end

describe "SQLite active results" do
  {true, false}.each do |cached|
    it "keeps a live result usable and lets the connection prepare the query after close (cached=#{cached})" do
      DB.open("sqlite3::memory:?prepared_statements_cache=#{cached}") do |db|
        db.using_connection do |connection|
          sql = "SELECT 1 UNION ALL SELECT 2"
          statement = connection.prepared(sql)
          rows = statement.query
          begin
            rows.move_next.should be_true
            rows.read(Int64).should eq(1)
            expect_raises(DB::Error, /active result/) { statement.close }
            rows.move_next.should be_true
            rows.read(Int64).should eq(2)
          ensure
            rows.close unless statement.closed?
            statement.close
          end
          connection.query_all(sql, as: Int64).should eq([1, 2])
        end
      end
    end
  end

  it "rejects advancing and reading a closed result while a new result uses the same statement" do
    with_sqlite do |_, db|
      db.using_connection do |connection|
        statement = connection.prepared("SELECT ? UNION ALL SELECT ?")
        first = statement.query(1, 2)
        first.close
        statement.query(3, 4) do |second|
          expect_raises(DB::Error, /result is closed/) { first.move_next }
          expect_raises(DB::Error, /result is closed/) { first.read(Int64) }
          expect_raises(DB::Error, /result is closed/) { first.column_count }
          second.move_next.should be_true
          second.read(Int64).should eq(3)
        end
      end
    end
  end

  {true, false}.each do |cached|
    it "unwinds a controlled stream whose connection was closed inside the callback (cached=#{cached})" do
      with_sqlite(cached: cached) do |queries, db|
        first = queries.create_author(name: "first", bio: nil).id
        queries.create_author(name: "second", bio: nil)

        db.using_connection do |connection|
          bound = Example::SQLiteStore::Queries.new(connection)
          controlled = bound.with_timeout(1.second)
          expect_raises(DB::Error, /result is closed/) do
            controlled.list_authors do |row|
              row.id.should eq(first)
              connection.close
            end
          end
          connection.closed?.should be_true
          expect_raises(DB::Error, /connection is closed/) { bound.list_authors }
          expect_raises(DB::Error, /connection is closed/) { controlled.list_authors }
        end
        db.query_one("SELECT 1", as: Int64).should eq(1)
      end
    end

    it "closes explicit prepared statements and invalidates their results on connection disposal (cached=#{cached})" do
      with_sqlite(cached: cached) do |_, db|
        db.using_connection do |connection|
          idle = connection.build_prepared_statement("SELECT 2")
          active = connection.prepared("SELECT 2")
          rows = active.query
          begin
            rows.move_next.should be_true
            connection.close
            connection.closed?.should be_true
            idle.closed?.should be_true
            active.closed?.should be_true
            expect_raises(DB::Error, /result is closed/) { rows.move_next }
          ensure
            rows.close
            idle.close
            active.close
            connection.close
          end
        end
        db.query_one("SELECT 1", as: Int64).should eq(1)
      end
    end
  end

  it "retries a failed savepoint start without releasing an existing child" do
    with_sqlite do |_, db|
      db.transaction do |tx|
        root = tx.as(DB::TopLevelTransaction)
        root.savepoint_name = "crsql_test_00000"
        outer = Example::SQLiteStore::Queries.new(root)
        reject_sqlite_savepoint_start_with_active_statement(root, outer)

        outer.transaction do |inner|
          reject_sqlite_savepoint_start_with_active_statement(root, inner)
          2.times do
            expect_raises(DB::Error, /existing nested transaction/) do
              outer.transaction { fail "parent already has a child" }
            end
          end
          inner.transaction { 42 }.should eq(42)
        end
        outer.transaction { 43 }.should eq(43)
      end
    end
  end

  it "rejects reentrant generated reads without duplicating or skipping outer rows" do
    with_sqlite do |queries, db|
      first = queries.create_author(name: "first", bio: nil).id
      second = queries.create_author(name: "second", bio: nil).id
      db.transaction do |tx|
        bound = queries.with_transaction(tx)
        alternate = Example::AlternateSQLiteStore::Queries.new(tx)
        seen = [] of Int64
        bound.list_authors do |row|
          seen << row.id
          expect_raises(DB::Error, /active result/) { bound.list_authors }
          expect_raises(DB::Error, /active result/) { alternate.list_authors }
          # A different statement on the same connection remains usable.
          bound.get_author(id: row.id).id.should eq(row.id)
        end
        seen.should eq([first, second])
        bound.list_authors.map(&.id).should eq([first, second])
        tx.rollback
      end
    end
  end

  it "rejects query and exec on an active handle before changing bindings or resetting it" do
    with_sqlite do |queries, db|
      first = queries.create_author(name: "first", bio: nil).id
      second = queries.create_author(name: "second", bio: nil).id
      db.using_connection do |connection|
        statement = connection.prepared("SELECT id FROM authors WHERE id >= ? ORDER BY id")
        statement.query(first) do |rows|
          rows.move_next.should be_true
          rows.read(Int64).should eq(first)
          expect_raises(DB::Error, /active result/) { statement.query(second) }
          expect_raises(DB::Error, /active result/) { statement.exec(second) }
          rows.move_next.should be_true
          rows.read(Int64).should eq(second)
          rows.move_next.should be_false
        end
        statement.scalar(second).should eq(second)
      end
    end
  end

  it "releases active state after early exit, user errors and native execution errors" do
    with_sqlite do |queries, db|
      row = queries.create_author(name: "first", bio: nil)
      queries.list_authors { |_| break }
      queries.list_authors.map(&.id).should eq([row.id])
      original = Exception.new("stream callback failed")
      caught = expect_raises(Exception, "stream callback failed") { queries.list_authors { |_| raise original } }
      caught.same?(original).should be_true
      queries.list_authors.map(&.id).should eq([row.id])
      queries.transaction do |tx|
        tx.rename_author(id: row.id, name: "second").should eq(1)
        tx.get_author(id: row.id).name.should eq("second")
      end
      db.using_connection do |connection|
        sql = "INSERT INTO authors (id, name) VALUES (?, ?)"
        expect_raises(SQLite3::Exception) { connection.exec(sql, row.id, "duplicate") }
        connection.exec(sql, row.id + 1, "recovered").rows_affected.should eq(1)
      end
    end
  end
end
