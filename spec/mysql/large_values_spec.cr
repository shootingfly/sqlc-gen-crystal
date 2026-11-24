require "./spec_helper"

describe "MySQL large values" do
  it "round trips generated binary parameters and results across exact physical boundaries" do
    maximum = MySql::Connection::CRSQL_PACKET_PAYLOAD
    # For these two parameters COM_STMT_EXECUTE adds 28 bytes below 16 MiB,
    # or 33 bytes when the blob uses the nine-byte length prefix. A binary
    # single-blob result adds six bytes below 16 MiB.
    sizes = {maximum - 29, maximum - 28, maximum - 27, maximum - 7, maximum - 6, maximum - 5, maximum + 1, 2 * maximum - 33}
    with_mysql do |queries, tx|
      sizes.each_with_index do |size, index|
        payload = Bytes.new(size) { |i| (i % 251).to_u8 }
        id = index.to_i64 + 1
        queries.insert_large_value(id: id, payload: payload)
        if size == maximum - 6 || size == maximum + 1
          tx.connection.query("SELECT payload FROM large_values WHERE id = ?", id) do |rows|
            rows.move_next.should be_true
            # Leave the entire large field unread; closing must drain all parts.
          end
        end
        queries.get_large_value(id: id).payload.should eq(payload)
        if size == maximum + 1
          tx.connection.unprepared.query_one("SELECT payload FROM large_values WHERE id = #{id}", as: Bytes).should eq(payload)
        end
        tx.connection.query_one("SELECT CAST(1 AS SIGNED)", as: Int64).should eq(1)
        tx.connection.exec("DELETE FROM large_values WHERE id = ?", id)
      end
    end
  end

  it "rejects an oversized generated write before execution and reuses the same connection" do
    url = ENV["MYSQL_DATABASE_URL"]
    separator = url.includes?('?') ? "&" : "?"
    DB.open(url + separator + "crsql_max_packet_size=1024&max_pool_size=1") do |db|
      db.transaction do |tx|
        connection = tx.connection.as(MySql::Connection)
        connection.__crsql_max_packet_size.should eq(1024)
        connection.__crsql_new_control_connection.tap do |control|
          control.__crsql_max_packet_size.should eq(1024)
          control.close
        end
        queries = Example::MySQLStore::Queries.new(tx)
        connection.exec("DELETE FROM large_values")
        original_id = connection.__crsql_connection_id
        expect_raises(ArgumentError, /crsql_max_packet_size/) { queries.insert_large_value(id: 1_i64, payload: Bytes.new(2048)) }
        connection.query_one("SELECT COUNT(*) FROM large_values", as: Int64).should eq(0)
        connection.__crsql_connection_id.should eq(original_id)
        queries.insert_large_value(id: 1_i64, payload: Bytes.new(128, 7_u8))
        queries.get_large_value(id: 1_i64).payload.should eq(Bytes.new(128, 7_u8))
        tx.rollback
      end
    end
  end

  {true, false}.each do |prepared|
    it "preserves the receive-limit error, discards the connection, and recovers its pool with prepared=#{prepared}" do
      url = ENV["MYSQL_DATABASE_URL"]
      separator = url.includes?('?') ? "&" : "?"
      DB.open(url + separator + "crsql_max_packet_size=1024&max_pool_size=1&prepared_statements=#{prepared}") do |db|
        old_id = 0_u32
        db.using_connection do |connection|
          old_id = connection.as(MySql::Connection).__crsql_connection_id
          expect_raises(DB::Error, /message exceeds crsql_max_packet_size/) do
            connection.query_one("SELECT REPEAT('x', 2048)", as: String)
          end
          connection.closed?.should be_true
        end
        db.using_connection do |connection|
          connection.as(MySql::Connection).__crsql_connection_id.should_not eq(old_id)
          Example::MySQLStore::Queries.new(connection).read_execution_timeout.value.should eq(0)
        end
      end
    end
  end
end
