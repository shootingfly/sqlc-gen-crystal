require "./spec_helper"

private def mysql_charset_url(encoding : String?)
  uri = URI.parse(ENV["MYSQL_DATABASE_URL"])
  params = uri.query_params
  params.delete("encoding") if params["encoding"]?
  params["encoding"] = encoding if encoding
  params["max_pool_size"] = "1"
  uri.query = params.to_s
  uri.to_s
end

private def with_mysql_charset(encoding : String?, &)
  DB.open(mysql_charset_url(encoding)) do |db|
    db.using_connection do |connection|
      # The real column can store four-byte characters even when the client's
      # chosen connection charset cannot. Never alter the shared example table.
      connection.exec("CREATE TEMPORARY TABLE authors (id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255) NOT NULL, bio TEXT) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
      begin
        yield Example::MySQLStore::Queries.new(connection), connection.as(MySql::Connection)
      ensure
        connection.exec("DROP TEMPORARY TABLE authors") unless connection.closed?
      end
    end
  end
end

describe "MySQL connection character sets" do
  it "round trips four-byte characters, combining text and zero bytes through generated and text queries" do
    with_mysql_charset("utf8mb4_unicode_ci") do |queries, connection|
      connection.query_one("SELECT @@character_set_client, @@character_set_connection, @@character_set_results", as: {String, String, String}).should eq({"utf8mb4", "utf8mb4", "utf8mb4"})
      text = "你好 😀 𠮷 café e\u0301 \0尾"
      id = queries.create_author(Example::MySQLStore::CreateAuthorParams.new(text, text))
      row = queries.get_author(id: id)
      row.name.should eq(text)
      row.name.valid_encoding?.should be_true
      row.bio.should eq(text)
      queries.authors_by_ids(ids: [id], excluded: "missing").first.name.should eq(text)
      connection.unprepared.query_one("SELECT name FROM authors WHERE id = #{id}", as: String).should eq(text)
      control = connection.__crsql_new_control_connection
      begin
        control.query_one("SELECT @@character_set_client", as: String).should eq("utf8mb4")
      ensure
        control.close
      end
    end
  end

  it "preserves explicit session changes and supports restoring the selected charset" do
    with_mysql_charset("utf8mb4_unicode_ci") do |queries, connection|
      first = queries.create_author(name: "😀", bio: nil)
      connection.exec("SET NAMES utf8mb3")
      connection.query_one("SELECT @@character_set_client", as: String).should eq("utf8mb3")
      queries.create_author(name: "ordinary text", bio: nil)
      connection.query_one("SELECT @@character_set_client", as: String).should eq("utf8mb3")
      connection.exec("SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci")
      queries.get_author(id: first).name.should eq("😀")
      second = queries.create_author(name: "𠮷", bio: "😀")
      queries.get_author(id: second).bio.should eq("😀")
    end
  end

  it "keeps the legacy default explicit instead of silently switching existing connections" do
    with_mysql_charset(nil) do |queries, connection|
      connection.query_one("SELECT @@character_set_client", as: String).should eq("utf8mb3")
      error = expect_raises(MySql::Connection::PacketError) { queries.create_author(name: "😀", bio: nil) }
      # Versions can report either an invalid column value or an impossible
      # conversion from the connection's three-byte character set.
      {1366, 3988}.includes?(error.code).should be_true
      id = queries.create_author(name: "你好", bio: nil)
      queries.get_author(id: id).name.should eq("你好")
    end
  end

  it "rejects unknown collations and charset names with an actionable configuration error" do
    {"utf8mb4", "not_a_collation"}.each do |encoding|
      expect_raises(ArgumentError, /supported MySQL collation name/) { DB.open(mysql_charset_url(encoding)) { } }
    end
  end
end
