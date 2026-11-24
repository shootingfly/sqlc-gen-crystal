require "./spec_helper"
require "../../examples/sqlite/generated/alternate/queries"

describe "SQLite calendar declaration casing" do
  it "preserves nanoseconds for upper, lower and mixed declarations through compiler-generated methods" do
    with_sqlite do |queries, db|
      [1, 123_456_789, 999_999_999].each_with_index do |fraction, index|
        instant = Time.utc(2026, 11, 24, 12, 30, 15, nanosecond: fraction)
        local = instant.in(Time::Location.fixed("fixed", 8 * 3600))
        id = index.to_i64 + 1
        queries.insert_calendar_value(id: id, upper_datetime: local, mixed_datetime: local, lower_datetime: local, upper_timestamp: local, mixed_timestamp: local, optional_datetime: nil)
        row = queries.get_calendar_value(id: id)
        {row.upper_datetime, row.mixed_datetime, row.lower_datetime, row.upper_timestamp, row.mixed_timestamp}.each(&.should eq(instant))
        row.optional_datetime.should be_nil
        raw = db.query_one("SELECT upper_datetime FROM calendar_values WHERE id = ?", id, as: String)
        raw.should eq(instant.to_s("%F %H:%M:%S.%N"))
      end
    end
  end

  it "preserves nullable uppercase values across independently generated modules" do
    with_sqlite do |first, db|
      second = Example::AlternateSQLiteStore::Queries.new(db)
      instant = Time.utc(2026, 11, 24, nanosecond: 123_456_789)
      second.insert_calendar_value(id: 1_i64, upper_datetime: instant, mixed_datetime: instant, lower_datetime: instant, upper_timestamp: instant, mixed_timestamp: instant, optional_datetime: instant)
      first.get_calendar_value(id: 1_i64).optional_datetime.should eq(instant)
      db.exec("UPDATE calendar_values SET optional_datetime = NULL WHERE id = 1")
      second.get_calendar_value(id: 1_i64).optional_datetime.should be_nil
    end
  end
end
