require "spec"
require "file_utils"
require "../../examples/sqlite/generated/queries"

private def with_sqlite_file(&)
  directory = File.tempname("crsql-sqlite-file-")
  Dir.mkdir(directory)
  url = "sqlite3:#{directory}/store.db?foreign_keys=on&busy_timeout=50&journal_mode=wal&max_pool_size=2&checkout_timeout=1"
  begin
    DB.open(url) do |db|
      File.read(File.expand_path("../../examples/sqlite/schema.sql", __DIR__)).split(';').each do |statement|
        db.exec(statement) unless statement.strip.empty?
      end
      db.exec("CREATE TABLE file_notes (id integer NOT NULL PRIMARY KEY, author_id integer NOT NULL REFERENCES authors(id))")
    end
    yield url
  ensure
    # Remove the database and its journal/shared-memory files, including failures.
    FileUtils.rm_rf(directory)
  end
end

describe "SQLite file databases" do
  it "isolates overlapping read/write transactions and persists committed data after reopening" do
    with_sqlite_file do |url|
      id = 0_i64
      DB.open(url) do |db|
        db.using_connection do |writer_connection|
          db.using_connection do |reader_connection|
            reader_connection.same?(writer_connection).should be_false
            writer_connection.query_one("PRAGMA journal_mode", as: String).should eq("wal")
            reader_connection.query_one("PRAGMA journal_mode", as: String).should eq("wal")
            writer_connection.transaction do |writer|
              reader_connection.transaction do |reader|
                read_queries = Example::SQLiteStore::Queries.new(reader)
                read_queries.list_authors.should be_empty # Establish the reader's snapshot.
                id = Example::SQLiteStore::Queries.new(writer).create_author(name: "committed", bio: nil).id
                read_queries.list_authors.should be_empty
                writer.commit                             # A reader must not prevent this WAL commit.
                read_queries.list_authors.should be_empty # The same snapshot is retained.
              end
            end
            Example::SQLiteStore::Queries.new(reader_connection).get_author(id: id).name.should eq("committed")
            writer_connection.transaction do |tx|
              Example::SQLiteStore::Queries.new(tx).create_author(name: "rolled back", bio: nil)
              tx.rollback
            end
          end
        end
      end
      DB.open(url) do |reopened|
        Example::SQLiteStore::Queries.new(reopened).list_authors.map(&.name).should eq(["committed"])
      end
    end
  end

  it "waits for a competing writer, reports busy, then recovers after the lock is released" do
    with_sqlite_file do |url|
      DB.open(url) do |db|
        db.using_connection do |first|
          db.using_connection do |second|
            first.same?(second).should be_false
            second.query_one("PRAGMA busy_timeout", as: Int64).should eq(50)
            competing = Example::SQLiteStore::Queries.new(second)
            first.transaction do |tx|
              Example::SQLiteStore::Queries.new(tx).create_author(name: "first", bio: nil)
              started = Time.instant
              error = expect_raises(SQLite3::Exception, /database is locked/) do
                competing.create_author(name: "blocked", bio: nil)
              end
              error.code.should eq(LibSQLite3::Code::BUSY.value)
              error.extended_code.should eq(5)
              # Check that the configured wait was used, without an upper timing bound.
              (Time.instant - started).should be >= 25.milliseconds
            end
            competing.create_author(name: "retry", bio: nil)
            competing.list_authors.map(&.name).should eq(["first", "retry"])
          end
        end
      end
    end
  end

  it "enforces foreign keys on every checked-out connection" do
    with_sqlite_file do |url|
      DB.open(url) do |db|
        db.using_connection do |first|
          db.using_connection do |second|
            first.same?(second).should be_false
            {first, second}.each do |connection|
              connection.query_one("PRAGMA foreign_keys", as: Int64).should eq(1)
              expect_raises(SQLite3::Exception, /FOREIGN KEY constraint failed/) do
                connection.exec("INSERT INTO file_notes (id, author_id) VALUES (?, ?)", 1_i64, 999_i64)
              end
            end
            id = Example::SQLiteStore::Queries.new(first).create_author(name: "parent", bio: nil).id
            second.exec("INSERT INTO file_notes (id, author_id) VALUES (?, ?)", 1_i64, id)
            expect_raises(SQLite3::Exception, /FOREIGN KEY constraint failed/) do
              Example::SQLiteStore::Queries.new(first).delete_author(id: id)
            end
          end
        end
      end
    end
  end
end
