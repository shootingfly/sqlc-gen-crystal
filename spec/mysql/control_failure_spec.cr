require "./spec_helper"

# Only the second physical connection (the cancellation controller) is faulty.
# The main connection and replacement connections reach the real test server.
private class MySQLControlProxy
  getter url : String
  @server : TCPServer
  @sockets = [] of TCPSocket
  @stopped = Channel(Nil).new(1)

  def initialize(@fault : Symbol)
    origin = URI.parse(ENV["MYSQL_DATABASE_URL"])
    @server = TCPServer.new("127.0.0.1", 0)
    uri = origin.dup
    uri.host = "127.0.0.1"
    uri.port = @server.local_address.port
    params = uri.query_params
    params["ssl-mode"] = "disabled" # Inspect protocol frames in this test proxy.
    params["crsql_control_timeout"] = "0.1"
    params["max_pool_size"] = "1"
    params["retry_attempts"] = "0"
    uri.query = params.to_s
    @url = uri.to_s
    spawn do
      number = 0
      begin
        while client = @server.accept?
          @sockets << client
          number += 1
          next if number == 2 && @fault == :handshake
          backend = TCPSocket.new(origin.hostname.not_nil!, origin.port || 3306)
          @sockets << backend
          forward(client, backend, number == 2)
        end
      rescue IO::Error
      ensure
        @stopped.send(nil)
      end
    end
  end

  private def forward(client, backend, controlled)
    drop_reply = Atomic(Int32).new(0)
    spawn do
      begin
        loop do
          header = Bytes.new(4)
          client.read_fully(header)
          size = header[0].to_i | (header[1].to_i << 8) | (header[2].to_i << 16)
          payload = Bytes.new(size)
          client.read_fully(payload)
          kill = controlled && payload[0]? == 3_u8 && String.new(payload[1..]).starts_with?("KILL QUERY ")
          if kill
            next if @fault == :request
            drop_reply.set(1) if @fault == :reply
          end
          backend.write(header)
          backend.write(payload)
          backend.flush
        end
      rescue IO::Error
      ensure
        backend.close
      end
    end
    spawn do
      begin
        buffer = Bytes.new(4096)
        while (count = backend.read(buffer)) > 0
          unless drop_reply.get != 0
            client.write(buffer[0, count])
            client.flush
          end
        end
      rescue IO::Error
      ensure
        client.close
      end
    end
  end

  def close
    @server.close
    @sockets.each(&.close)
    @stopped.receive
  end
end

private def with_control_proxy(fault, &)
  proxy = MySQLControlProxy.new(fault)
  begin
    DB.open(proxy.url) { |db| yield db }
  ensure
    proxy.close
  end
end

describe "MySQL cancellation failure recovery" do
  it "bounds stalled control authentication before executing the business statement" do
    with_control_proxy(:handshake) do |db|
      db.using_connection do |connection|
        queries = Example::MySQLStore::Queries.new(connection)
        token = Example::MySQLStore::CancellationToken.new
        connection.exec("SET SESSION max_execution_time = 23")
        error = expect_raises(Example::MySQLStore::QueryCancellationError, /establish/) do
          queries.with_cancellation(token).with_timeout(0.seconds).create_author(name: "not executed", bio: nil)
        end
        error.cause.should be_a(IO::Error)
        connection.closed?.should be_false
        queries.read_execution_timeout.value.should eq(23)
        queries.list_authors.should be_empty
      end
    end
  end

  it "discards a target when the cancellation request cannot be delivered and replaces the pool connection" do
    with_control_proxy(:request) do |db|
      db.using_connection do |connection|
        token = Example::MySQLStore::CancellationToken.new
        monitor = mysql_cancel_when_running(token, connection.as(MySql::Connection).__crsql_connection_id)
        begin
          expect_raises(Example::MySQLStore::QueryCancellationError, /discarded/) do
            Example::MySQLStore::Queries.new(connection).with_cancellation(token).slow_value
          end
          connection.closed?.should be_true
        ensure
          monitor.receive.should eq(true)
        end
      end
      Example::MySQLStore::Queries.new(db).list_authors.should be_empty
    end
  end

  it "bounds missing cancellation replies and does not cancel a later operation" do
    with_control_proxy(:reply) do |db|
      db.using_connection do |connection|
        token = Example::MySQLStore::CancellationToken.new
        monitor = mysql_cancel_when_running(token, connection.as(MySql::Connection).__crsql_connection_id)
        begin
          expect_raises(Example::MySQLStore::QueryCancelled) do
            Example::MySQLStore::Queries.new(connection).with_cancellation(token).slow_value
          end
        ensure
          monitor.receive.should eq(true)
        end
      end
      queries = Example::MySQLStore::Queries.new(db)
      5.times { queries.list_authors.should be_empty }
    end
  end

  it "rejects invalid control budgets before opening any network connection" do
    %w(0 -1 NaN Infinity nope 3601).each do |value|
      expect_raises(ArgumentError, /crsql_control_timeout/) { DB.open("mysql://root@127.0.0.1:1/crsql_test?crsql_control_timeout=#{value}") }
    end
  end
end
