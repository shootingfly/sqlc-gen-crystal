require "./spec_helper"

# Forward real server traffic and discard exactly one successful write reply.
# Receiving the server's OK first confirms that the autocommit write completed.
private class MySQLLostReplyProxy
  getter url : String
  @server = TCPServer.new("127.0.0.1", 0)
  @sockets = [] of TCPSocket
  @executions = Atomic(Int32).new(0)
  @dropped = Atomic(Int32).new(0)
  @stopped = Channel(Nil).new(1)

  def executions : Int32
    @executions.get
  end

  def dropped : Int32
    @dropped.get
  end

  def initialize
    origin = URI.parse(ENV["MYSQL_DATABASE_URL"])
    uri = origin.dup
    uri.host = "127.0.0.1"
    uri.port = @server.local_address.port
    params = uri.query_params
    params["ssl-mode"] = "disabled"
    params["max_pool_size"] = "1"
    params["retry_attempts"] = "3"
    uri.query = params.to_s
    @url = uri.to_s
    spawn do
      begin
        while client = @server.accept?
          backend = TCPSocket.new(origin.hostname.not_nil!, origin.port || 3306)
          @sockets.concat([client, backend])
          forward(client, backend)
        end
      rescue IO::Error
      ensure
        @stopped.send(nil)
      end
    end
  end

  private def forward(client, backend)
    statements = {} of UInt32 => Bool
    preparing : Bool? = nil
    writing = false
    spawn do
      begin
        loop do
          header, body = frame(client)
          case body[0]?
          when 0x16_u8
            preparing = String.new(body[1..]).matches?(/\A\s*(INSERT|UPDATE|DELETE|REPLACE)\b/i)
          when 0x17_u8
            writing = statements[statement_id(body)]? || false
            @executions.add(1) if writing
          end
          backend.write(header)
          backend.write(body)
          backend.flush
        end
      rescue IO::Error
      ensure
        backend.close
      end
    end
    spawn do
      begin
        loop do
          header, body = frame(backend)
          if body[0]? == 0_u8
            if pending = preparing
              statements[statement_id(body)] = pending
              preparing = nil
            elsif preparing == false
              statements[statement_id(body)] = false
              preparing = nil
            elsif writing && @dropped.get == 0
              @dropped.set(1)
              break
            end
            writing = false
          end
          client.write(header)
          client.write(body)
          client.flush
        end
      rescue IO::Error
      ensure
        client.close
        backend.close
      end
    end
  end

  private def frame(socket)
    header = Bytes.new(4)
    socket.read_fully(header)
    size = header[0].to_i | (header[1].to_i << 8) | (header[2].to_i << 16)
    body = Bytes.new(size)
    socket.read_fully(body)
    {header, body}
  end

  private def statement_id(body) : UInt32
    body[1].to_u32 | (body[2].to_u32 << 8) | (body[3].to_u32 << 16) | (body[4].to_u32 << 24)
  end

  def close
    @server.close
    @sockets.each(&.close)
    @stopped.receive
  end
end

describe "MySQL uncertain write outcomes" do
  %w(CreateAuthor InsertAuthor RenameAuthor DeleteAuthor).each do |command|
    it "does not replay #{command} after the server commits and its reply is lost" do
      marker = "lost_reply_#{Random::Secure.hex(8)}"
      DB.open(ENV["MYSQL_DATABASE_URL"]) do |verifier|
        proxy = MySQLLostReplyProxy.new
        begin
          id = if command == "RenameAuthor" || command == "DeleteAuthor"
                 verifier.exec("INSERT INTO authors (name, bio) VALUES (?, NULL)", marker).last_insert_id
               else
                 0_i64
               end
          DB.open(proxy.url) do |db|
            events = [] of Example::MySQLStore::QueryEvent
            queries = Example::MySQLStore::Queries.new(db).with_observer(->(event : Example::MySQLStore::QueryEvent) { events << event; nil })
            failure : Exception? = nil
            begin
              case command
              when "CreateAuthor" then queries.create_author(name: marker, bio: nil)
              when "InsertAuthor" then queries.insert_author(name: marker, bio: nil)
              when "RenameAuthor" then queries.rename_author(id: id, name: marker + "_updated")
              when "DeleteAuthor" then queries.delete_author(id: id)
              end
            rescue error
              failure = error
            end
            proxy.executions.should eq(1)
            proxy.dropped.should eq(1)
            failure.should be_a(DB::ConnectionLost)
            events.size.should eq(1)
            events.first.error.should be(failure)
            # Inspect committed state through a different physical connection.
            count = verifier.query_one("SELECT COUNT(*) FROM authors WHERE name IN (?, ?)", marker, marker + "_updated", as: Int64)
            count.should eq(command == "DeleteAuthor" ? 0 : 1)
            queries.list_authors # The single-slot pool can replace the lost connection.
            proxy.executions.should eq(1)
          end
        ensure
          proxy.close
          verifier.exec("DELETE FROM authors WHERE name IN (?, ?)", marker, marker + "_updated")
        end
      end
    end
  end
end
