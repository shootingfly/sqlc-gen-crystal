require "./spec_helper"
require "../../examples/sqlite/generated/alternate/queries"

describe "SQLite active results" do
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
