require "./spec_helper"

describe "SQLite scalar reads" do
  it "preserves integer and floating-point bounds alongside nulls, text and binary values" do
    with_sqlite do |_, db|
      {Int64::MIN, 0_i64, Int64::MAX}.each do |integer|
        {1.25, Float64::INFINITY, -Float64::INFINITY}.each do |floating|
          db.query_one("SELECT ?, ?, NULL, 'a' || char(0) || 'b', X'00FF'", integer, floating) do |row|
            row.read(Int64).should eq(integer)
            row.read(Float64).should eq(floating)
            row.read(Int64?).should be_nil
            row.read(String).should eq("a\0b")
            row.read(Bytes).should eq(Bytes[0, 255])
            row.next_column_index.should eq(5)
          end
        end
      end
    end
  end

  it "checks storage classes again for each row and advances each value exactly once" do
    with_sqlite do |_, db|
      query = "SELECT 1 AS value UNION ALL SELECT 1.25 UNION ALL SELECT NULL UNION ALL SELECT 'a' || char(0) || 'b' UNION ALL SELECT X'00FF'"
      values = db.query_all(query) do |row|
        value = row.read
        row.next_column_index.should eq(1)
        value
      end
      values.should eq([1_i64, 1.25, nil, "a\0b", Bytes[0, 255]])
    end
  end

  it "preserves typed-read errors and the remaining columns after a mismatch" do
    with_sqlite do |_, db|
      db.query_one("SELECT 1 AS value, 'kept' AS name") do |row|
        expect_raises(DB::ColumnTypeMismatchError) { row.read(String) }
        row.next_column_index.should eq(1)
        row.read(String).should eq("kept")
      end
      db.query_one("SELECT 42", as: Int64).should eq(42)
      expect_raises(OverflowError) { db.query_one("SELECT 256", as: UInt8) }
      db.query_one("SELECT 255", as: UInt8).should eq(255_u8)
    end
  end
end
