require "./table_features_spec"

describe "SQLite explicit dynamic values" do
  it "distinguishes empty binary values from null for ordinary typed columns" do
    with_sqlite do |_, db|
      db.exec("CREATE TABLE empty_bytes (value BLOB NOT NULL, optional BLOB)")
      db.exec("INSERT INTO empty_bytes VALUES (?, ?)", Bytes.empty, nil)
      db.query_one("SELECT value, optional, typeof(value), typeof(optional) FROM empty_bytes") do |rs|
        rs.read(Bytes).should be_empty
        rs.read(Bytes?).should be_nil
        rs.read(String).should eq("blob")
        rs.read(String).should eq("null")
      end
    end
  end

  it "preserves each strict ANY storage class, numeric-looking text, binary zeros and nulls" do
    pending!("STRICT ANY requires SQLite 3.37 or later") unless sqlite_strict_available?
    with_sqlite_modern do |queries|
      values = [Int64::MIN, Int64::MAX, 1.25, "000123", "text\0tail", Bytes[0, 255, 0], Bytes.empty] of SQLite3::DynamicValue
      values.each_with_index do |value, index|
        id = index.to_i64 + 1
        params = Example::SQLiteModernStore::InsertDynamicValueParams.new(id, value, nil)
        row = queries.insert_dynamic_value(params)
        row.value.should eq(value)
        row.value.class.should eq(value.class)
        row.optional_value.should be_nil
        queries.set_dynamic_optional_value(id: id, value: value).should eq(1)
        found = queries.get_dynamic_value(id: id)
        found.optional_value.should eq(value)
        found.optional_value.not_nil!.class.should eq(value.class)
        queries.set_dynamic_optional_value(id: id, value: nil)
        queries.get_dynamic_value(id: id).optional_value.should be_nil
      end
      queries.insert_dynamic_value(id: 99_i64, value: 123_i64, optional_value: "123")
      queries.dynamic_values_by_values(values: ["000123"] of SQLite3::DynamicValue).map(&.id).should eq([4_i64])
      queries.dynamic_values_by_values(values: [123_i64] of SQLite3::DynamicValue).map(&.id).should eq([99_i64])
      expect_raises(ArgumentError) { queries.dynamic_values_by_values(values: [] of SQLite3::DynamicValue) }
    end
  end

  it "retains dynamic values through transactions, rollback and repeated generated modules" do
    pending!("STRICT ANY requires SQLite 3.37 or later") unless sqlite_strict_available?
    with_sqlite_modern do |queries, db|
      queries.transaction(mode: :immediate) do |tx|
        tx.insert_dynamic_value(id: 1_i64, value: "committed", optional_value: 1.5)
        tx.transaction do |nested|
          nested.set_dynamic_optional_value(id: 1_i64, value: Bytes[0])
          raise DB::Rollback.new
        end
        tx.get_dynamic_value(id: 1_i64).optional_value.should eq(1.5)
      end
      # Another generated module remains usable after sharing the driver alias.
      Example::SQLiteStore::Queries.new(db).transaction { }
      queries.get_dynamic_value(id: 1_i64).value.should eq("committed")
    end
  end
end
