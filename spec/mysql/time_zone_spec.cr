require "./spec_helper"

describe "MySQL calendar time contract" do
  it "initializes every new connection in UTC even when the server defaults to another zone" do
    DB.open(ENV["MYSQL_DATABASE_URL"]) do |admin|
      previous = admin.query_one("SELECT @@global.time_zone", as: String)
      begin
        admin.exec("SET GLOBAL time_zone = '+08:00'")
        url = ENV["MYSQL_DATABASE_URL"]
        separator = url.includes?('?') ? "&" : "?"
        DB.open(url + separator + "max_pool_size=2") do |db|
          db.using_connection do |first|
            db.using_connection do |second|
              first.same?(second).should be_false
              {first, second}.each do |connection|
                connection.query_one("SELECT @@session.time_zone", as: String).should eq("+00:00")
              end
            end
          end
        end
      ensure
        admin.exec("SET GLOBAL time_zone = ?", previous)
      end
    end
  end

  it "reads an instant written by a non-UTC client and stores the same instant for other clients" do
    with_mysql do |queries, tx|
      connection = tx.connection
      begin
        connection.exec("SET SESSION time_zone = '+08:00'")
        connection.exec("INSERT INTO temporal_values VALUES (1, '2026-11-24 08:00:00.123456', '2026-11-24 08:00:00.123456')")
        expect_raises(DB::Error, /require session time_zone/) { queries.get_temporal_value(id: 1_i64) }
        connection.query_one("SELECT @@session.time_zone", as: String).should eq("+08:00")
        connection.exec("SET SESSION time_zone = '+00:00'")
        value = queries.get_temporal_value(id: 1_i64)
        instant = Time.utc(2026, 11, 24, nanosecond: 123_456_000)
        value.moment.should eq(instant)
        value.wall_clock.should eq(instant + 8.hours)
        queries.insert_temporal_value(id: 2_i64, moment: instant.in(Time::Location.fixed("fixed", -5 * 3600)), wall_clock: instant)
        connection.exec("SET SESSION time_zone = '-05:00'")
        # Inspect server-side calendar fields as text, independent of the driver.
        connection.query_one("SELECT CAST(moment AS CHAR) FROM temporal_values WHERE id = 2", as: String).should eq("2026-11-23 19:00:00.123456")
        connection.query_one("SELECT CAST(wall_clock AS CHAR) FROM temporal_values WHERE id = 2", as: String).should eq("2026-11-24 00:00:00.123456")
        expect_raises(DB::Error, /require session time_zone/) { queries.insert_temporal_value(id: 3_i64, moment: instant, wall_clock: instant) }
        connection.query_one("SELECT COUNT(*) FROM temporal_values WHERE id = 3", as: Int64).should eq(0)
      ensure
        connection.exec("SET SESSION time_zone = '+00:00'")
      end
    end
  end
end
