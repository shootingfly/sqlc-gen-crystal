require "./spec_helper"
require "file_utils"

private def with_sqlite_mode_connections(journal = "wal", &)
  directory = File.tempname("crsql-sqlite-modes-")
  Dir.mkdir(directory)
  begin
    DB.open("sqlite3:#{directory}/store.db?journal_mode=#{journal}&busy_timeout=10&max_pool_size=2") do |db|
      File.read(File.expand_path("../../examples/sqlite/schema.sql", __DIR__)).split(';').each { |sql| db.exec(sql) unless sql.strip.empty? }
      db.using_connection do |first|
        db.using_connection do |second|
          first.same?(second).should be_false
          yield Example::SQLiteStore::Queries.new(first), Example::SQLiteStore::Queries.new(second), first, second
        end
      end
    end
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe "SQLite transaction modes" do
  it "acquires the write lock at BEGIN IMMEDIATE and recovers a rejected BEGIN" do
    with_sqlite_mode_connections do |first, second|
      first.transaction(mode: :immediate) do |outer|
        # No write has run yet: the lock must already be held by BEGIN.
        error = expect_raises(SQLite3::Exception) { second.transaction(mode: :immediate) { } }
        error.code.should eq(5)
        second.transaction(mode: :deferred) { |reader| reader.list_authors.should be_empty }
        outer.transaction do |inner|
          inner.create_author(name: "nested rollback", bio: nil)
          raise DB::Rollback.new
        end
        outer.list_authors.should be_empty
        outer.create_author(name: "committed", bio: nil)
      end
      second.transaction(mode: :immediate) { |writer| writer.create_author(name: "recovered", bio: nil) }
      second.list_authors.map(&.name).should eq(["committed", "recovered"])
    end
  end

  it "retains deferred reads, explicit rollback, return values and mode validation" do
    with_sqlite do |queries|
      queries.transaction(mode: :deferred) { 42 }.should eq(42)
      queries.transaction(mode: :immediate) do |tx|
        tx.create_author(name: "rolled back", bio: nil)
        raise DB::Rollback.new
      end
      queries.list_authors.should be_empty
      expect_raises(ArgumentError) { queries.transaction(mode: :invalid) { } }
      queries.transaction do |tx|
        expect_raises(DB::Error, /root transaction/) { tx.transaction(mode: :immediate) { } }
        # A rejected mode must not poison savepoint bookkeeping.
        tx.transaction { |inner| inner.create_author(name: "valid", bio: nil) }
      end
      queries.list_authors.first.name.should eq("valid")
    end
  end

  it "does not reinterpret caller-managed connections as root transactions" do
    with_sqlite_mode_connections do |queries, _, connection|
      connection.transaction do |tx|
        expect_raises(DB::Error, /root transaction/) { queries.transaction(mode: :exclusive) { } }
        Example::SQLiteStore::Queries.new(tx).transaction { |nested| nested.create_author(name: "caller", bio: nil) }
      end
      queries.list_authors.first.name.should eq("caller")
    end
  end

  it "blocks readers with exclusive rollback-journal transactions and releases them on failure" do
    with_sqlite_mode_connections("delete") do |first, second|
      expect_raises(ArgumentError, "abort") do
        first.transaction(mode: :exclusive) do |writer|
          writer.create_author(name: "uncommitted", bio: nil)
          expect_raises(SQLite3::Exception) { second.list_authors }
          raise ArgumentError.new("abort")
        end
      end
      second.list_authors.should be_empty
      second.transaction(mode: :immediate) { |writer| writer.create_author(name: "after failure", bio: nil) }
    end
  end
end
