private class MySQLQueryControl
  def self.run(connection : MySql::Connection, timeout : Int32?, token : CancellationToken?, read_only : Bool, &block : MySql::Connection -> U) : U forall U
    raise QueryCancelled.new if token.try(&.cancelled?)
    raise ArgumentError.new("MySQL execution timeout only supports read-only SELECT statements") if timeout && timeout > 0 && !read_only
    before_timeouts : UInt64? = nil
    previous : Int64? = nil
    control : MySql::Connection? = nil
    finished = Atomic(Int32).new(0)
    attempted = Atomic(Int32).new(0)
    completed : Channel(Exception?)? = nil
    failure : Exception? = nil
    begin
      if timeout
        previous = connection.query_one("SELECT @@session.max_execution_time", as: Int64)
        before_timeouts = connection.query_one("SHOW SESSION STATUS LIKE 'Max_execution_time_exceeded'") { |rs| rs.read(String); rs.read(String).to_u64 }
        connection.exec("SET SESSION max_execution_time = ?", timeout)
      end
      if token
        control = connection.__crsql_new_control_connection
        controller = control
        id = connection.__crsql_connection_id
        completed = result = Channel(Exception?).new(1)
        spawn do
          error : Exception? = nil
          begin
            while finished.get == 0
              if token.cancelled?
                attempted.set(1)
                controller.unprepared.exec("KILL QUERY #{id}")
              end
              sleep 1.millisecond
            end
          rescue caught
            error = caught
          ensure
            result.send(error)
          end
        end
      end
      raise QueryCancelled.new if token.try(&.cancelled?)
      value = yield connection
      raise QueryCancelled.new if attempted.get != 0
      value
    rescue error : MySql::Connection::PacketError
      failure = error
      raise QueryTimeout.new if error.code == 3024
      raise QueryCancelled.new if error.code == 1317 && token.try(&.cancelled?)
      raise error
    rescue error
      failure = error
      raise error
    ensure
      finished.set(1)
      controller_error = completed.try(&.receive)
      expired = false
      begin
        control.try(&.close)
        if previous
          after = connection.query_one("SHOW SESSION STATUS LIKE 'Max_execution_time_exceeded'") { |rs| rs.read(String); rs.read(String).to_u64 }
          expired = before_timeouts != after
          connection.exec("SET SESSION max_execution_time = ?", previous)
        end
      rescue cleanup_error
        begin
          connection.close
        rescue
        end
        raise cleanup_error if failure.nil?
      end
      raise QueryTimeout.new if expired && failure.nil?
      raise controller_error if controller_error && failure.nil?
    end
  end
end
