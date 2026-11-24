require "./spec_helper"

private def with_mysql_schema_connection(&)
  uri = URI.parse(ENV["MYSQL_DATABASE_URL"])
  params = uri.query_params
  params["max_pool_size"] = "1"
  uri.query = params.to_s
  DB.open(uri.to_s) { |db| db.using_connection { |connection| yield connection } }
end

private def mysql_reprepare_count(connection)
  connection.unprepared.query_one("SHOW SESSION STATUS LIKE 'Com_stmt_reprepare'") do |rs|
    rs.read(String)
    rs.read(String).to_i64
  end
end

describe "MySQL cached queries after schema changes" do
  it "reprepares generated reads and writes after a compatible column change" do
    with_mysql_schema_connection do |connection|
      connection.unprepared.exec("CREATE TEMPORARY TABLE authors (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, bio TEXT)")
      begin
        queries = Example::MySQLStore::Queries.new(connection)
        id = queries.create_author(name: "first", bio: "bio")
        queries.rename_author(id: id, name: "before")
        queries.get_author(id: id).name.should eq("before")
        before = mysql_reprepare_count(connection)
        connection.unprepared.exec("ALTER TABLE authors MODIFY name VARCHAR(512) NOT NULL, ADD COLUMN extra TEXT FIRST")
        row = queries.get_author(id: id)
        row.id.should eq(id)
        row.name.should eq("before")
        row.bio.should eq("bio")
        queries.rename_author(id: id, name: "x" * 400).should eq(1)
        queries.get_author(id: id).name.should eq("x" * 400)
        mysql_reprepare_count(connection).should be > before
        connection.closed?.should be_false
      ensure
        connection.unprepared.exec("DROP TEMPORARY TABLE authors")
      end
    end
  end

  it "preserves reprepare errors and recovers the same cached query after repairing the schema" do
    with_mysql_schema_connection do |connection|
      connection.unprepared.exec("CREATE TEMPORARY TABLE authors (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, bio TEXT)")
      begin
        events = [] of Example::MySQLStore::QueryEvent
        observer = ->(event : Example::MySQLStore::QueryEvent) { events << event; nil }
        queries = Example::MySQLStore::Queries.new(connection, observer: observer)
        id = queries.create_author(name: "preserved", bio: nil)
        queries.get_author(id: id).name.should eq("preserved")
        connection.unprepared.exec("ALTER TABLE authors DROP COLUMN bio")
        events.clear
        error = expect_raises(MySql::Connection::PacketError) { queries.get_author(id: id) }
        error.code.should eq(1054)
        events.size.should eq(1)
        events.first.error.should be(error)
        connection.closed?.should be_false
        connection.unprepared.exec("ALTER TABLE authors ADD COLUMN bio TEXT")
        row = queries.get_author(id: id)
        row.name.should eq("preserved")
        row.bio.should be_nil
        events.last.success?.should be_true
      ensure
        connection.unprepared.exec("DROP TEMPORARY TABLE authors")
      end
    end
  end

  it "refreshes cached view results after replacement, removal and recreation" do
    with_mysql_schema_connection do |connection|
      suffix = Random::Secure.hex(6)
      table = "crsql_cache_table_#{suffix}"
      view = "crsql_cache_view_#{suffix}"
      begin
        # Views cannot refer to temporary tables. These uniquely named objects
        # live only in the dedicated test database and are always removed.
        connection.unprepared.exec("CREATE TABLE #{table} (id BIGINT PRIMARY KEY, label VARCHAR(32) NOT NULL)")
        connection.exec("INSERT INTO #{table} VALUES (1, 'lower')")
        connection.unprepared.exec("CREATE VIEW #{view} AS SELECT id, label FROM #{table}")
        sql = "SELECT label FROM #{view} WHERE id = ?"
        connection.query_one(sql, 1_i64, as: String).should eq("lower")
        before = mysql_reprepare_count(connection)
        connection.unprepared.exec("ALTER VIEW #{view} AS SELECT id, UPPER(label) AS label FROM #{table}")
        connection.query_one(sql, 1_i64, as: String).should eq("LOWER")
        mysql_reprepare_count(connection).should be > before
        connection.unprepared.exec("DROP VIEW #{view}")
        error = expect_raises(MySql::Connection::PacketError) { connection.query_one(sql, 1_i64, as: String) }
        error.code.should eq(1146)
        connection.unprepared.exec("CREATE VIEW #{view} AS SELECT id, label FROM #{table}")
        connection.query_one(sql, 1_i64, as: String).should eq("lower")
        connection.closed?.should be_false
      ensure
        connection.unprepared.exec("DROP VIEW IF EXISTS #{view}")
        connection.unprepared.exec("DROP TABLE IF EXISTS #{table}")
      end
    end
  end
end
