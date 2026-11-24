require "spec"
require "../../examples/sqlite/generated/queries"

private def with_sqlite(&)
  # A separate, single-connection in-memory database for each example.
  DB.open("sqlite3::memory:?max_pool_size=1&checkout_timeout=1") do |db|
    File.read(File.expand_path("../../examples/sqlite/schema.sql", __DIR__)).split(';').each do |statement|
      db.exec(statement) unless statement.strip.empty?
    end
    yield Example::SQLiteStore::Queries.new(db), db
  end
end

describe Example::SQLiteStore::Queries do
  it "executes returning queries, insert identifiers and affected row counts" do
    with_sqlite do |queries|
      row = queries.create_author(name: "Ada", bio: nil)
      row.bio.should be_nil
      queries.get_author(id: row.id).name.should eq("Ada")
      id = queries.insert_author(name: "Grace", bio: "bio")
      queries.get_author(id: id).bio.should eq("bio")
      queries.rename_author(id: id, name: "Hopper").should eq(1)
      result = queries.insert_result(name: "Linus")
      result.rows_affected.should eq(1)
      queries.get_author(id: result.last_insert_id).name.should eq("Linus")
      queries.delete_author(id: id)
      queries.get_author?(id: id).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_author(id: id) }
    end
  end

  it "checks multiple rows in both strict and optional single-row queries" do
    with_sqlite do |queries|
      2.times { queries.create_author(name: "same", bio: nil) }
      expect_raises(DB::Error, /more than one row/) { queries.authors_by_name(name: "same") }
      expect_raises(DB::Error, /more than one row/) { queries.authors_by_name?(name: "same") }
      queries.list_authors.size.should eq(2)
    end
  end

  it "expands multiple slices and reuses numbered scalar parameters" do
    with_sqlite do |queries|
      first = queries.create_author(name: "Ada", bio: nil).id
      second = queries.create_author(name: "Grace", bio: "Ada").id
      queries.authors_by_ids(ids: [first, second], excluded: "Grace").map(&.id).should eq([first])
      queries.authors_by_lists(first_ids: [first], second_ids: [second], name: "Ada").map(&.id).should eq([first, second])
      expect_raises(ArgumentError, /must not be empty/) { queries.authors_by_ids(ids: [] of Int64, excluded: "") }
      rows = [] of Int64
      queries.authors_by_lists(first_ids: [first], second_ids: [second], name: "Ada") { |row| rows << row.id }
      rows.should eq([first, second])
    end
  end

  it "reuses the same slice across occurrences and preserves surrounding parameters" do
    with_sqlite do |queries|
      first = queries.create_author(name: "Ada", bio: nil).id
      second = queries.create_author(name: "Grace", bio: "Ada").id
      excluded = queries.create_author(name: "excluded", bio: "Ada").id
      queries.authors_by_repeated_ids(ids: [first, second]).map(&.id).should eq([first, second])
      params = Example::SQLiteStore::AuthorsByRepeatedMixedListsParams.new("excluded", [first, excluded], [second], "Ada")
      queries.authors_by_repeated_mixed_lists(params).map(&.id).should eq([first, second])
      rows = [] of Int64
      queries.authors_by_repeated_mixed_lists(params) { |row| rows << row.id }
      rows.should eq([first, second])
      queries.authors_by_repeated_ids(ids: [second]).map(&.id).should eq([second])
      expect_raises(ArgumentError, /must not be empty/) { queries.authors_by_repeated_ids(ids: [] of Int64) }
    end
  end

  it "round trips native values and nullable parameter records" do
    with_sqlite do |queries, db|
      moment = Time.utc(2026, 11, 24, 12, 30, 15, nanosecond: 123_456_789)
      params = Example::SQLiteStore::InsertTypesParams.new(1_i64, 50_000_i64, 2.5, true, Bytes[0, 128, 255], "2026-11-24", moment, nil)
      queries.insert_types(params)
      row = queries.get_types(id: 1_i64)
      row.small.should eq(50_000_i64)
      row.amount.should eq(2.5)
      row.flag.should be_true
      row.payload.should eq(Bytes[0, 128, 255])
      row.day.should eq("2026-11-24")
      row.moment.should eq(moment)
      db.query_one("SELECT moment FROM type_values WHERE id = 1", as: String).should eq("2026-11-24 12:30:15.123456789")
      row.optional_moment.should be_nil
      queries.update_optional_moment(id: 1_i64, moment: moment)
      queries.get_types(id: 1_i64).optional_moment.should eq(moment)
      queries.update_optional_moment(id: 1_i64, moment: nil)
      queries.get_types(id: 1_i64).optional_moment.should be_nil
      db.exec("UPDATE type_values SET moment = ? WHERE id = 1", "2026-11-24 12:30:15.123")
      queries.get_types(id: 1_i64).moment.nanosecond.should eq(123_000_000)
      db.exec("UPDATE type_values SET moment = ? WHERE id = 1", "2026-11-24 12:30:15")
      queries.get_types(id: 1_i64).moment.nanosecond.should eq(0)
      row.optional_value.should be_nil
      queries.get_optional_text(id: 1_i64).value.should be_nil
      queries.create_author(name: "present", bio: nil)
      queries.create_author(name: "missing", bio: nil)
      queries.get_author_with_optional_types.map(&.value).should eq([nil, nil])
    end
  end

  it "uses supplied transactions and rolls back nested work" do
    with_sqlite do |queries, db|
      db.transaction do |tx|
        bound = queries.with_transaction(tx)
        bound.create_author(name: "outer", bio: nil)
        bound.transaction do |nested|
          nested.create_author(name: "inner", bio: nil)
          raise DB::Rollback.new
        end
        bound.list_authors.map(&.name).should eq(["outer"])
        tx.rollback
      end
      queries.list_authors.should be_empty
      queries.transaction { |tx| tx.create_author(name: "committed", bio: nil) }
      queries.list_authors.map(&.name).should eq(["committed"])
    end
  end

  it "observes successes and failures, and rejects unsupported statement timeouts" do
    with_sqlite do |queries|
      events = [] of Example::SQLiteStore::QueryEvent
      observed = queries.with_observer(->(event : Example::SQLiteStore::QueryEvent) { events << event; nil })
      observed.list_authors
      expect_raises(DB::NoResultsError) { observed.get_author(id: 999_i64) }
      events.map(&.query_name).should eq(["ListAuthors", "GetAuthor"])
      events[0].success?.should be_true
      events[1].error.should be_a(DB::NoResultsError)
      expect_raises(ArgumentError, /not supported with SQLite/) { queries.with_timeout(1.second) }
    end
  end
end
