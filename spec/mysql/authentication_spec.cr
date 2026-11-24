require "spec"
require "../../examples/mysql/generated/queries"

private def with_modern_mysql_user(&)
  url = ENV["MYSQL_AUTH_ADMIN_URL"]? || ENV["MYSQL_DATABASE_URL"]? || raise "Set MYSQL_DATABASE_URL"
  directory = ENV["MYSQL_TLS_DIR"]? || raise "Set MYSQL_TLS_DIR to the disposable test certificate directory"
  username = "crsql_auth_#{Random::Secure.hex(6)}"
  password = Random::Secure.hex(16)
  DB.open(url) do |admin|
    admin.unprepared.exec("CREATE USER '#{username}'@'%' IDENTIFIED WITH caching_sha2_password BY '#{password}'")
    begin
      admin.unprepared.exec("GRANT SELECT ON crsql_test.* TO '#{username}'@'%'")
      uri = URI.parse(url)
      uri.user = username
      uri.password = password
      uri.host = "localhost"
      params = uri.query_params
      params["ssl-mode"] = "verify_identity"
      params["ssl-ca"] = File.join(directory, "ca.pem")
      uri.query = params.to_s
      yield uri, directory
    ensure
      admin.unprepared.exec("DROP USER IF EXISTS '#{username}'@'%'")
    end
  end
end

describe "MySQL plugin authentication" do
  it "supports cold full authentication and cached proof using verified encrypted connections" do
    with_modern_mysql_user do |uri|
      2.times do
        Example::MySQLStore.open(uri.to_s) { |queries| queries.list_authors.should be_empty }
      end
    end
  end

  it "preserves server errors for incorrect passwords" do
    with_modern_mysql_user do |uri|
      uri.password = "incorrect-password"
      expect_raises(MySql::Connection::PacketError, /Access denied/) { DB.open(uri.to_s) { } }
    end
  end

  it "validates the server hostname" do
    with_modern_mysql_user do |uri|
      uri.host = "127.0.0.1" # The test certificate is issued only for localhost.
      expect_raises(OpenSSL::SSL::Error) { DB.open(uri.to_s) { } }
    end
  end

  it "rejects an untrusted certificate authority" do
    with_modern_mysql_user do |uri, directory|
      params = uri.query_params
      params["ssl-ca"] = File.join(directory, "other-ca.pem")
      uri.query = params.to_s
      expect_raises(OpenSSL::SSL::Error) { DB.open(uri.to_s) { } }
    end
  end

  it "cancels its own query without administrative privileges" do
    with_modern_mysql_user do |uri|
      Example::MySQLStore.open(uri.to_s) do |queries|
        expect_raises(Example::MySQLStore::QueryTimeout) { queries.with_timeout(5.milliseconds).slow_value }
        token = Example::MySQLStore::CancellationToken.new
        spawn { sleep 50.milliseconds; token.cancel }
        expect_raises(Example::MySQLStore::QueryCancelled) { queries.with_cancellation(token).slow_value }
        queries.list_authors.should be_empty
      end
    end
  end

  it "preserves the primary connection when the server rejects an extra control connection" do
    with_modern_mysql_user do |uri|
      DB.open(ENV["MYSQL_AUTH_ADMIN_URL"]? || ENV["MYSQL_DATABASE_URL"]) do |admin|
        admin.unprepared.exec("ALTER USER '#{uri.user}'@'%' WITH MAX_USER_CONNECTIONS 1")
      end
      Example::MySQLStore.open(uri.to_s) do |queries|
        token = Example::MySQLStore::CancellationToken.new
        error = expect_raises(Example::MySQLStore::QueryCancellationError, /establish/) do
          queries.with_timeout(100.milliseconds).with_cancellation(token).list_authors
        end
        error.cause.should be_a(MySql::Connection::PacketError)
        queries.read_execution_timeout.value.should eq(0)
        queries.list_authors.should be_empty
      end
    end
  end

  it "never sends a full authentication password over unencrypted TCP" do
    with_modern_mysql_user do |uri|
      params = uri.query_params
      params["ssl-mode"] = "disabled"
      uri.query = params.to_s
      expect_raises(MySql::Connection::PacketError, /full authentication requires an encrypted/) { DB.open(uri.to_s) { } }
    end
  end
end
