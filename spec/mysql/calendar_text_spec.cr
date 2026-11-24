require "./spec_helper"
require "../../examples/mysql/generated/calendar/queries"

describe "MySQL explicit calendar text overrides" do
  it "preserves zero and partial dates, valid values, microseconds and database null" do
    with_mysql do |_, tx|
      connection = tx.connection
      previous = connection.query_one("SELECT @@session.sql_mode", as: String)
      connection.exec("CREATE TEMPORARY TABLE calendar_values (id BIGINT PRIMARY KEY, day DATE NOT NULL, moment DATETIME(6) NOT NULL, optional_day DATE, stamp TIMESTAMP(6) NULL DEFAULT NULL)")
      begin
        # This test deliberately creates legacy values. Production applications
        # choose their own server modes; the generated code never changes them.
        connection.exec("SET SESSION sql_mode = ''")
        queries = Example::MySQLCalendarStore::Queries.new(tx)
        {"0000-00-00", "2026-00-15", "2026-11-00", "2026-11-24"}.each_with_index do |day, index|
          id = index.to_i64 + 1
          moment = "#{day} 12:34:56.123456"
          queries.insert_calendar_value(id: id, day: day, moment: moment, optional_day: nil, stamp: nil)
          row = queries.get_calendar_value(id: id)
          row.day.should eq(day)
          row.moment.should eq(moment)
          row.optional_day.should be_nil
          row.stamp.should be_nil
        end
        queries.insert_calendar_value(Example::MySQLCalendarStore::InsertCalendarValueParams.new(99_i64, "0000-00-00", "0000-00-00 00:00:00", "0000-00-00", "0000-00-00 00:00:00"))
        row = queries.get_calendar_value(id: 99_i64)
        row.moment.should eq("0000-00-00 00:00:00.000000")
        row.stamp.should eq("0000-00-00 00:00:00.000000")
        row.optional_day.should eq("0000-00-00")
        connection.unprepared.query_one("SELECT day FROM calendar_values WHERE id = 99", as: String).should eq("0000-00-00")
        connection.unprepared.query_one("SELECT stamp FROM calendar_values WHERE id = 1", as: String?).should be_nil
        queries.calendar_values_by_days(days: ["0000-00-00", "2026-11-24"]).map(&.id).should eq([1_i64, 4_i64, 99_i64])
        # No override means the driver's native Time behavior is unchanged.
        expect_raises(ArgumentError) { connection.query_one("SELECT day FROM calendar_values WHERE id = 99", as: Time) }
        queries.get_calendar_value(id: 4_i64).day.should eq("2026-11-24")
        queries.transaction do |nested|
          nested.insert_calendar_value(id: 100_i64, day: "2026-11-24", moment: "2026-11-24 00:00:00", optional_day: nil, stamp: "2026-11-24 01:02:03.123456")
          nested.get_calendar_value(id: 100_i64).stamp.should eq("2026-11-24 01:02:03.123456")
          raise DB::Rollback.new
        end
        queries.get_calendar_value?(id: 100_i64).should be_nil
      ensure
        connection.exec("SET SESSION sql_mode = ?", previous)
        connection.exec("DROP TEMPORARY TABLE calendar_values")
      end
    end
  end
end
