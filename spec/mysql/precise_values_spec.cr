require "./spec_helper"
require "../../examples/mysql/generated/alternate/queries"

private def with_unsigned_sequence(start : UInt64, &)
  with_mysql do |queries, tx|
    connection = tx.connection
    connection.exec("CREATE TEMPORARY TABLE precise_values (id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, amount DECIMAL(65,30) NOT NULL, optional_amount DECIMAL(65,30)) AUTO_INCREMENT = #{start}")
    begin
      yield queries, connection
    ensure
      connection.exec("DROP TEMPORARY TABLE IF EXISTS precise_values")
    end
  end
end

describe "MySQL exact decimals and unsigned insert results" do
  it "round trips full decimal precision, nullable values and negative fractions without a cast" do
    with_mysql do |queries|
      values = ["0", "9007199254740993.123456789012345678901234567890",
                "-9007199254740993.123456789012345678901234567890",
                "99999999999999999999999999999999999.999999999999999999999999999999",
                "0.000000000000000000000000000001", "-0.000000000000000000000000000001"]
      values.each do |text|
        value = BigDecimal.new(text)
        id = queries.create_precise_value(amount: value, optional_amount: nil)
        row = queries.get_precise_value(id: id)
        row.amount.should eq(value)
        row.optional_amount.should be_nil
        queries.set_optional_precise_value(id: id, amount: -value).should eq(1)
        queries.get_precise_value(id: id).optional_amount.should eq(-value)
        queries.set_optional_precise_value(id: id, amount: nil).should eq(1)
        queries.get_precise_value(id: id).optional_amount.should be_nil
      end
    end
  end

  it "compares exact decimal list parameters and interoperates with a raw-text override" do
    with_mysql do |queries, tx|
      first = BigDecimal.new("9007199254740992.123456789012345678901234567890")
      second = BigDecimal.new("9007199254740993.123456789012345678901234567890")
      first_id = queries.create_precise_value(amount: first, optional_amount: nil)
      second_id = queries.create_precise_value(amount: second, optional_amount: second)
      queries.precise_values_by_amounts(amounts: [second]).map(&.id).should eq([second_id])
      queries.precise_values_by_amounts(amounts: [first, second]).map(&.id).should eq([first_id, second_id])
      alternate = Example::AlternateMySQLStore::Queries.new(tx)
      alternate.get_precise_value(id: second_id).optional_amount.should eq("9007199254740993.123456789012345678901234567890")
      alternate.set_optional_precise_value(id: second_id, amount: "-0.000000000000000000000000000001")
      queries.get_precise_value(id: second_id).optional_amount.should eq(BigDecimal.new("-0.000000000000000000000000000001"))
      expect_raises(ArgumentError, /plain decimal string/) { alternate.set_optional_precise_value(id: second_id, amount: "not a number") }
      queries.get_precise_value(id: second_id).optional_amount.should eq(BigDecimal.new("-0.000000000000000000000000000001"))
    end
  end

  it "returns unsigned generated identities above the signed limit through keyword and record overloads" do
    start = Int64::MAX.to_u64 + 1
    with_unsigned_sequence(start) do |queries|
      input = Example::MySQLStore::CreatePreciseValueParams.new(amount: BigDecimal.new("1.25"), optional_amount: nil)
      queries.create_precise_value(input).should eq(start)
      result = queries.insert_precise_value(amount: BigDecimal.new("2.50"), optional_amount: nil)
      result.should be_a(MySql::UnsignedExecResult)
      result.rows_affected.should eq(1)
      result.last_insert_id.should eq(start + 1)
      queries.get_precise_value(id: result.last_insert_id).amount.should eq(BigDecimal.new("2.50"))
      queries.execute_precise_value(amount: BigDecimal.new("3.75"), optional_amount: nil).should be_nil
      queries.count_precise_insert(amount: BigDecimal.new("4.25"), optional_amount: nil).should eq(1)
      queries.create_author(name: "signed API preserved", bio: nil).should be_a(Int64)
    end
  end

  it "leases a single pool connection and reports one observer event per unsigned insert" do
    url = ENV["MYSQL_DATABASE_URL"]
    separator = url.includes?('?') ? "&" : "?"
    DB.open(url + separator + "max_pool_size=1&checkout_timeout=1") do |db|
      events = [] of Example::MySQLStore::QueryEvent
      queries = Example::MySQLStore::Queries.new(db).with_observer(->(event : Example::MySQLStore::QueryEvent) { events << event; nil })
      id = queries.create_precise_value(amount: BigDecimal.new("1.125"), optional_amount: nil)
      begin
        events.map(&.query_name).should eq(["CreatePreciseValue"])
        events.first.success?.should be_true
        queries.get_precise_value(id: id).amount.should eq(BigDecimal.new("1.125"))
        token = Example::MySQLStore::CancellationToken.new
        token.cancel
        expect_raises(Example::MySQLStore::QueryCancelled) { queries.with_cancellation(token).create_precise_value(amount: BigDecimal.new("2"), optional_amount: nil) }
        queries.get_precise_value(id: id).amount.should eq(BigDecimal.new("1.125"))
      ensure
        db.exec("DELETE FROM precise_values WHERE id = ?", id)
      end
    end
  end

  it "preserves maximum unsigned result values and native sequence exhaustion errors" do
    with_unsigned_sequence(UInt64::MAX - 1) do |queries, connection|
      result = queries.insert_precise_value(Example::MySQLStore::InsertPreciseValueParams.new(amount: BigDecimal.new("1"), optional_amount: nil))
      result.last_insert_id.should eq(UInt64::MAX - 1)
      # Preserve the server's refusal at its automatic sequence boundary.
      expect_raises(MySql::Connection::PacketError) { queries.create_precise_value(amount: BigDecimal.new("2"), optional_amount: nil) }
      # Explicit values still cover the full unsigned column/OK-packet range.
      result = connection.as(MySql::Connection).__crsql_exec_unsigned("INSERT INTO precise_values (id, amount) VALUES (LAST_INSERT_ID(?), ?)", UInt64::MAX, MySql::DecimalValue.new("1"))
      result.last_insert_id.should eq(UInt64::MAX)
      queries.get_precise_value(id: UInt64::MAX).amount.should eq(BigDecimal.new("1"))
    end
  end
end
