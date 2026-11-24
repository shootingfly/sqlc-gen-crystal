require "./spec_helper"
require "../../examples/sqlite/generated/modern/queries"

private def sqlite_strict_available?
  parts = String.new(LibSQLite3.libversion).split('.').map(&.to_i)
  parts[0] > 3 || (parts[0] == 3 && parts[1] >= 37)
end

private def with_sqlite_modern(&)
  DB.open("sqlite3::memory:?max_pool_size=1") do |db|
    File.read(File.expand_path("../../examples/sqlite/modern/schema.sql", __DIR__)).split(';').each do |sql|
      next if sql.strip.empty? || (sql.strip.ends_with?("STRICT") && !sqlite_strict_available?)
      db.exec(sql)
    end
    yield Example::SQLiteModernStore::Queries.new(db), db
  end
end

describe "SQLite table features" do
  it "round trips strict storage classes and preserves extended datatype errors" do
    pending!("STRICT tables require SQLite 3.37 or later") unless sqlite_strict_available?
    with_sqlite_modern do |queries, db|
      row = queries.insert_strict_value(id: 1_i64, quantity: 3_i64, amount: 1.25, label: "text\0tail", payload: Bytes[0, 255], optional_label: nil)
      row.quantity.should eq(3)
      row.amount.should eq(1.25)
      row.label.should eq("text\0tail")
      row.payload.should eq(Bytes[0, 255])
      queries.get_strict_value(id: 1_i64).optional_label.should be_nil
      error = expect_raises(SQLite3::Exception) { db.exec("UPDATE strict_values SET quantity = 'invalid' WHERE id = 1") }
      error.extended_code.should eq(3091)
      queries.get_strict_value(id: 1_i64).quantity.should eq(3)
    end
  end

  it "reads composite text keys without assigning rowid semantics" do
    with_sqlite_modern do |queries, db|
      row = queries.insert_keyed_value(namespace: "en", key: "hello", value: nil)
      row.key.should eq("hello")
      row.value.should be_nil
      queries.insert_keyed_value(namespace: "zh", key: "hello", value: "你好")
      queries.get_keyed_value(namespace: "zh", key: "hello").value.should eq("你好")
      # WITHOUT ROWID inserts do not change the connection's insert rowid.
      db.query_one("SELECT last_insert_rowid()", as: Int64).should eq(0)
      expect_raises(SQLite3::Exception) { db.query_one("SELECT rowid FROM keyed_values", as: Int64) }
    end
  end

  it "returns stored and virtual generated values and refreshes them after updates" do
    with_sqlite_modern do |queries|
      row = queries.insert_generated_value(quantity: 3_i64, unit_price: 7_i64)
      row.total.should eq(21)
      row.doubled.should eq(6)
      updated = queries.update_generated_value(id: row.id, quantity: 5_i64)
      updated.total.should eq(35)
      updated.doubled.should eq(10)
      queries.get_generated_value(id: row.id).should eq(updated)
      queries.transaction do |tx|
        tx.update_generated_value(id: row.id, quantity: 99_i64)
        raise DB::Rollback.new
      end
      queries.get_generated_value(id: row.id).total.should eq(35)
    end
  end
end
