require "./spec_helper"
require "../../examples/sqlite/generated/alternate/queries"

describe "Multiple generated SQLite modules" do
  it "shares a caller connection while restoring differently typed progress states" do
    with_sqlite do |_, db|
      db.transaction do |tx|
        100.times { |number| tx.connection.exec("INSERT INTO work_values VALUES (?)", number) }
      end
      db.using_connection do |connection|
        first = Example::SQLiteStore::Queries.new(connection)
        second = Example::AlternateSQLiteStore::Queries.new(connection)
        token = Example::SQLiteStore::CancellationToken.new
        expect_raises(Example::SQLiteStore::QueryCancelled) do
          first.with_cancellation(token).stream_sequence do |row|
            if row.value == 0
              second.with_timeout(1.second).list_authors.should be_empty
              token.cancel
            end
          end
        end
        second.transaction do |tx|
          author = tx.create_author(name: "shared", bio: nil)
          first.get_author(id: author.id).name.should eq("shared")
          tx.transaction do |nested|
            nested.create_author(name: "rolled back", bio: nil)
            nested_db = connection.query_one("SELECT COUNT(*) FROM authors", as: Int64)
            nested_db.should eq(2)
            raise DB::Rollback.new
          end
          tx.list_authors.size.should eq(1)
        end
        first.list_authors.map(&.name).should eq(["shared"])
      end
    end
  end
end
