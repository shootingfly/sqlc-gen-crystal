require "./spec_helper"
require "file_utils"

private def with_sqlite_snapshot(&)
  directory = File.tempname("crsql-sqlite-snapshot-")
  Dir.mkdir(directory)
  begin
    DB.open("sqlite3:#{directory}/store.db?journal_mode=wal&max_pool_size=2&busy_timeout=10") do |db|
      db.exec("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL, bio TEXT)")
      yield db
    end
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe "SQLite extended errors and transaction recovery" do
  it "captures a stale snapshot distinctly from ordinary busy even after rollback" do
    with_sqlite_snapshot do |db|
      db.using_connection do |reader|
        db.using_connection do |writer|
          error = expect_raises(SQLite3::Exception, /locked/) do
            reader.transaction do |tx|
              Example::SQLiteStore::Queries.new(tx).list_authors.should be_empty
              Example::SQLiteStore::Queries.new(writer).create_author(name: "concurrent", bio: nil)
              Example::SQLiteStore::Queries.new(tx).create_author(name: "stale", bio: nil)
            end
          end
          error.code.should eq(5)
          error.extended_code.should eq(517)
          Example::SQLiteStore::Queries.new(reader).list_authors.map(&.name).should eq(["concurrent"])
          # The captured code must survive subsequent successful statements.
          error.extended_code.should eq(517)
        end
      end
    end
  end

  it "restarts the complete transaction and recomputes from a fresh snapshot" do
    with_sqlite_snapshot do |db|
      db.using_connection do |reader|
        db.using_connection do |writer|
          initial = Example::SQLiteStore::Queries.new(writer).create_author(name: "original", bio: nil)
          attempts = 0
          loop do
            begin
              reader.transaction do |tx|
                attempts += 1
                queries = Example::SQLiteStore::Queries.new(tx)
                author = queries.get_author(id: initial.id)
                Example::SQLiteStore::Queries.new(writer).rename_author(id: initial.id, name: "concurrent") if attempts == 1
                queries.rename_author(id: initial.id, name: author.name + ":retried")
              end
              break
            rescue error : SQLite3::Exception
              raise error unless error.extended_code == 517 && attempts < 3
            end
          end
          attempts.should eq(2)
          Example::SQLiteStore::Queries.new(reader).get_author(id: initial.id).name.should eq("concurrent:retried")
        end
      end
    end
  end

  it "keeps constraint details and the original exception in observer events" do
    with_sqlite do |queries, db|
      events = [] of Example::SQLiteStore::QueryEvent
      observed = queries.with_observer(->(event : Example::SQLiteStore::QueryEvent) { events << event; nil })
      queries.create_author(name: "first", bio: nil)
      # These are intentionally invalid low-level writes: generated types prevent
      # binding nil to a required name, but applications can also use the driver.
      error = expect_raises(SQLite3::Exception, /NOT NULL/) { db.exec("INSERT INTO authors (name) VALUES (NULL)") }
      error.code.should eq(19)
      error.extended_code.should eq(1299)
      db.exec("CREATE UNIQUE INDEX authors_unique_name ON authors(name)")
      duplicate = expect_raises(SQLite3::Exception, /UNIQUE/) { observed.create_author(name: "first", bio: nil) }
      duplicate.code.should eq(19)
      duplicate.extended_code.should eq(2067)
      Example::SQLiteStore.unique_violation?(duplicate).should be_true
      Example::SQLiteStore.unique_violation?(error).should be_false
      Example::SQLiteStore.unique_violation?(DB::Error.new("wrapped", cause: duplicate)).should be_true
      events.last.error.should be(duplicate)
      observed.list_authors.size.should eq(1)
    end
  end
end
