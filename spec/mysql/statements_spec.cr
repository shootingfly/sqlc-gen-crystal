require "./spec_helper"

private def statement_counter(connection, name) : Int64
  connection.unprepared.query_one("SHOW SESSION STATUS LIKE '#{name}'") do |rs|
    rs.read(String)
    rs.read(String).to_i64
  end
end

private def with_statement_connection(options, &)
  url = ENV["MYSQL_DATABASE_URL"]
  separator = url.includes?('?') ? "&" : "?"
  DB.open(url + separator + options + "&max_pool_size=1") do |db|
    db.using_connection do |connection|
      connection.transaction do |tx|
        connection.unprepared.exec("DELETE FROM authors")
        connection.unprepared.exec("DELETE FROM precise_values")
        yield connection.as(MySql::Connection), Example::MySQLStore::Queries.new(tx)
        tx.rollback
      end
    end
  end
end

describe "MySQL prepared statement lifecycle" do
  it "deallocates an explicitly closed handle once and never reuses its cached identity" do
    with_statement_connection("crsql_statement_cache_size=8") do |connection|
      sql = "SELECT CAST(? AS SIGNED)"
      statement = connection.prepared(sql)
      statement.scalar(1_i64).should eq(1_i64)
      before = statement_counter(connection, "Com_stmt_close")
      statement.close
      statement.close
      statement_counter(connection, "Com_stmt_close").should eq(before + 1)
      expect_raises(DB::Error, /statement is closed/) { statement.scalar(2_i64) }
      prepares = statement_counter(connection, "Com_stmt_prepare")
      connection.query_one(sql, 2_i64, as: Int64).should eq(2_i64)
      statement_counter(connection, "Com_stmt_prepare").should eq(prepares + 1)
    end
  end

  it "bounds server handles while promoting recently used cache entries" do
    with_statement_connection("crsql_statement_cache_size=8") do |connection|
      200.times do |index|
        connection.query_one("SELECT CAST(#{index} AS SIGNED)", as: Int64).should eq(index)
      end
      prepared = statement_counter(connection, "Com_stmt_prepare")
      closed = statement_counter(connection, "Com_stmt_close")
      (prepared - closed).should eq(8)
      prepared.should eq(200)
      connection.query_one("SELECT CAST(199 AS SIGNED)", as: Int64).should eq(199)
      statement_counter(connection, "Com_stmt_prepare").should eq(prepared)
    end
  end

  it "evicts the least recently used handle and keeps uncached explicit handles caller-owned" do
    with_statement_connection("crsql_statement_cache_size=2") do |connection|
      first = connection.prepared("SELECT CAST(1 AS SIGNED)")
      second = connection.prepared("SELECT CAST(2 AS SIGNED)")
      connection.query_one(first.command, as: Int64).should eq(1)
      connection.query_one("SELECT CAST(3 AS SIGNED)", as: Int64).should eq(3)
      first.closed?.should be_false
      second.closed?.should be_true
      first.scalar.should eq(1)
    end
    with_statement_connection("crsql_statement_cache_size=0") do |connection|
      statement = connection.prepared("SELECT CAST(? AS SIGNED)")
      statement.scalar(1_i64).should eq(1)
      statement.scalar(2_i64).should eq(2)
      statement.closed?.should be_false
      statement.close
      statement_counter(connection, "Com_stmt_close").should eq(1)
    end
  end

  %w(prepared_statements_cache=false crsql_statement_cache_size=0).each do |setting|
    it "releases signed, unsigned and row results with #{setting}, including errors and early exits" do
      with_statement_connection(setting) do |connection, queries|
        32.times do |index|
          id = queries.create_author(name: "uncached #{index}", bio: nil)
          queries.get_author(id: id).name.should eq("uncached #{index}")
          queries.rename_author(id: id, name: "updated").should eq(1)
          queries.delete_author(id: id)
          result = queries.create_precise_value(amount: BigDecimal.new("1.125"), optional_amount: nil)
          queries.get_precise_value(id: result).amount.should eq(BigDecimal.new("1.125"))
        end
        id = queries.create_author(name: "duplicate", bio: nil)
        error = expect_raises(MySql::Connection::PacketError) { connection.exec("INSERT INTO authors (id, name) VALUES (?, ?)", id, "duplicate") }
        error.code.should eq(1062)
        expect_raises(DB::Error) { connection.query_one("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)", as: Int64) }
        queries.list_authors { |_| break }
        statement_counter(connection, "Com_stmt_close").should eq(statement_counter(connection, "Com_stmt_prepare"))
        queries.get_author(id: id).name.should eq("duplicate")
      end
    end
  end

  it "keeps an active result usable and rejects nested commands before touching the protocol" do
    with_statement_connection("crsql_statement_cache_size=1") do |connection|
      statement = connection.prepared("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)")
      statement.query do |rows|
        rows.move_next.should be_true
        rows.read(Int64).should eq(1)
        expect_raises(DB::Error, /active result/) { statement.close }
        expect_raises(DB::Error, /active result/) { connection.query_one("SELECT 3", as: Int64) }
        rows.move_next.should be_true
        rows.read(Int64).should eq(2)
      end
      statement.close
      connection.query_one("SELECT CAST(3 AS SIGNED)", as: Int64).should eq(3)
    end
  end

  it "rejects invalid cache bounds before connecting" do
    %w(-1 65536 nope 1.5).each do |size|
      expect_raises(ArgumentError, /crsql_statement_cache_size/) { DB.open("mysql://root@127.0.0.1:1/test?crsql_statement_cache_size=#{size}") }
    end
  end
end

describe "MySQL result ownership" do
  it "keeps a text result usable when a prepared or text handle is invoked on its connection" do
    with_statement_connection("crsql_statement_cache_size=8") do |connection|
      prepared = connection.prepared("SELECT CAST(3 AS SIGNED)")
      text = connection.unprepared("SELECT CAST(4 AS SIGNED)")
      connection.unprepared.query("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)") do |rows|
        rows.move_next.should be_true
        rows.read(Int64).should eq(1)
        expect_raises(DB::Error, /active result/) { prepared.scalar }
        expect_raises(DB::Error, /active result/) { text.scalar }
        rows.move_next.should be_true
        rows.read(Int64).should eq(2)
      end
      prepared.scalar.should eq(3)
      text.scalar.should eq(4)
      prepared.close
    end
  end

  it "waits for an active result to close before deallocating a different prepared handle" do
    with_statement_connection("crsql_statement_cache_size=8") do |connection|
      prepared = connection.prepared("SELECT CAST(3 AS SIGNED)")
      connection.query("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)") do |rows|
        rows.move_next.should be_true
        rows.read(Int64).should eq(1)
        expect_raises(DB::Error, /active result/) { prepared.close }
        prepared.closed?.should be_false
        rows.move_next.should be_true
        rows.read(Int64).should eq(2)
      end
      prepared.close
      prepared.closed?.should be_true
      connection.query_one("SELECT CAST(3 AS SIGNED)", as: Int64).should eq(3)
    end
  end

  {true, false}.each do |prepared|
    it "keeps a pooled connection leased until the owning result closes (prepared=#{prepared})" do
      uri = URI.parse(ENV["MYSQL_DATABASE_URL"])
      params = uri.query_params
      params["prepared_statements"] = prepared.to_s
      params["max_pool_size"] = "1"
      uri.query = params.to_s
      DB.open(uri.to_s) do |database|
        database.query("SELECT CAST(1 AS SIGNED) UNION ALL SELECT CAST(2 AS SIGNED)") do |rows|
          rows.move_next.should be_true
          rows.read(Int64).should eq(1)
          expect_raises(DB::Error, /active result/) { rows.statement.scalar }
          database.pool.stats.idle_connections.should eq(0)
          rows.move_next.should be_true
          rows.read(Int64).should eq(2)
        end
        database.pool.stats.idle_connections.should eq(1)
        database.query_one("SELECT CAST(3 AS SIGNED)", as: Int64).should eq(3)
      end
    end
  end
end
