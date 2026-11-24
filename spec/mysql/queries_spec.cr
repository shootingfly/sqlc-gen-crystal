require "spec"
require "../../examples/mysql/generated/queries"

private def with_mysql(&)
  url = ENV["MYSQL_DATABASE_URL"]? || raise "Set MYSQL_DATABASE_URL to a dedicated test database"
  separator = url.includes?('?') ? "&" : "?"
  DB.open(url + separator + "max_pool_size=1&checkout_timeout=2") do |db|
    db.transaction do |tx|
      tx.connection.exec("DELETE FROM authors")
      tx.connection.exec("DELETE FROM type_values")
      tx.connection.exec("DELETE FROM exact_values")
      yield Example::MySQLStore::Queries.new(tx), tx, db
      tx.rollback
    end
  end
end

describe Example::MySQLStore::Queries do
  it "executes writes, reads nullable fields and returns insert identifiers" do
    with_mysql do |queries|
      id = queries.create_author(name: "Ada", bio: nil)
      id.should be > 0
      queries.get_author(id: id).bio.should be_nil
      queries.rename_author(id: id, name: "Grace").should eq(1)
      queries.get_author(id: id).name.should eq("Grace")
      result = queries.insert_author(name: "Linus", bio: "bio")
      result.rows_affected.should eq(1)
      queries.get_author(id: result.last_insert_id).bio.should eq("bio")
      queries.delete_author(id: id)
      queries.get_author?(id: id).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_author(id: id) }
    end
  end

  it "expands dynamic lists and binds scalar parameters after a slice" do
    with_mysql do |queries|
      first = queries.create_author(name: "Ada", bio: nil)
      second = queries.create_author(name: "Grace", bio: nil)
      queries.authors_by_ids(ids: [first, second], excluded: "Grace").map(&.id).should eq([first])
      expect_raises(ArgumentError, /must not be empty/) { queries.authors_by_ids(ids: [] of Int64, excluded: "") }
      rows = [] of Int64
      queries.list_authors { |row| rows << row.id }
      rows.should eq([first, second])
      queries.repeated_name(name: "Ada", name_2: "missing").map(&.id).should eq([first])
    end
  end

  it "checks multiple rows in both strict and optional single-row queries" do
    with_mysql do |queries|
      2.times { queries.create_author(name: "same", bio: nil) }
      expect_raises(DB::Error, /more than one row/) { queries.authors_by_name(name: "same") }
      expect_raises(DB::Error, /more than one row/) { queries.authors_by_name?(name: "same") }
      queries.list_authors.size.should eq(2)
    end
  end

  it "uses the caller's transaction connection and rolls back nested work" do
    with_mysql do |queries, tx|
      queries.with_transaction(tx).create_author(name: "outer", bio: nil)
      queries.transaction do |nested|
        nested.create_author(name: "inner", bio: nil)
        raise DB::Rollback.new
      end
      queries.list_authors.map(&.name).should eq(["outer"])
    end
  end

  it "reads and writes native MySQL values through generated parameter records" do
    with_mysql do |queries, tx|
      day = Time.utc(2026, 11, 24)
      moment = Time.utc(2026, 11, 24, 12, 30, 15)
      params = Example::MySQLStore::InsertTypesParams.new(
        1_i64, -5_i8, -300_i16, 100_000, 200_000, 9_000_000_000_i64,
        1.5_f32, 2.5, 123.45, 1_i8, Bytes[0, 255, 42], day, moment, 25.hours, "active", "a,b")
      queries.insert_types(params)
      row = queries.get_types(id: 1_i64)
      row.tiny.should eq(-5_i8)
      row.small.should eq(-300_i16)
      row.medium.should eq(100_000)
      row.regular.should eq(200_000)
      row.large.should eq(9_000_000_000_i64)
      row.single_value.should eq(1.5_f32)
      row.double_value.should eq(2.5)
      row.amount.should be_close(123.45, 0.00001)
      row.optional_amount.should be_nil
      queries.get_optional_amount(id: 1_i64).amount.should be_nil
      tx.connection.exec("UPDATE type_values SET optional_amount = ? WHERE id = 1", 12.5)
      queries.get_types(id: 1_i64).optional_amount.should eq(12.5)
      queries.get_optional_amount(id: 1_i64).amount.should eq("12.50")
      row.flag.should eq(1_i8)
      row.payload.should eq(Bytes[0, 255, 42])
      row.fixed_payload.should be_nil
      row.blob_payload.should be_nil
      tx.connection.exec("UPDATE type_values SET fixed_payload = ?, blob_payload = ? WHERE id = 1", Bytes[0, 255, 42], Bytes[0, 128, 255])
      binary_row = queries.get_types(id: 1_i64)
      binary_row.fixed_payload.should eq(Bytes[0, 255, 42])
      binary_row.blob_payload.should eq(Bytes[0, 128, 255])
      row.day.should eq(day)
      row.moment.should eq(moment)
      row.duration.should eq(25.hours)
      row.status.should eq("active")
      row.tags.should eq("a,b")
    end
  end

  it "round trips decimal strings beyond Float64 precision without changing digits" do
    with_mysql do |queries|
      ["9007199254740993.123456789012", "999999999999999999.999999999999", "-9007199254740993.123456789012", "0.000000000001"].each_with_index do |amount, index|
        id = index.to_i64 + 1
        queries.insert_exact_value(id: id, amount: amount)
        queries.get_exact_value(id: id).amount.should eq(amount)
      end
    end
  end

  it "reports query observations and rejects unsupported timeouts" do
    with_mysql do |queries|
      events = [] of Example::MySQLStore::QueryEvent
      observed = queries.with_observer(->(event : Example::MySQLStore::QueryEvent) { events << event; nil })
      observed.list_authors
      events.map(&.query_name).should eq(["ListAuthors"])
      events.first.success?.should be_true
      expect_raises(ArgumentError, /not supported with MySQL/) { queries.with_timeout(1.second) }
    end
  end
end
