class MySql::Connection
  getter __crsql_statement_cache_size : Int32 = 128
  @__crsql_statements = {} of String => MySql::Statement
  @__crsql_active_statement : MySql::Statement? = nil
  getter? __crsql_disposing : Bool = false

  def __crsql_check_available : Nil
    raise DB::Error.new("MySQL connection is closed") if closed?
    if @__crsql_active_statement
      raise DB::Error.new("MySQL connection has an active result; close it before starting another statement")
    end
  end

  def fetch_or_build_prepared_statement(query) : MySql::Statement
    __crsql_check_available
    unless prepared_statements_cache? && __crsql_statement_cache_size > 0
      return build_prepared_statement(query)
    end
    if statement = @__crsql_statements.delete(query)
      unless statement.closed?
        @__crsql_statements[query] = statement
        return statement
      end
    end
    if @__crsql_statements.size >= __crsql_statement_cache_size
      @__crsql_statements.first[1].close
      __crsql_check_available
    end
    statement = build_prepared_statement(query)
    statement.__crsql_cached = true
    @__crsql_statements[query] = statement
    statement
  end

  def build(query)
    statement = super
    statement.auto_close = true if statement.is_a?(MySql::Statement) && !statement.__crsql_cached?
    statement
  end

  def build_unprepared_statement(query) : MySql::UnpreparedStatement
    __crsql_check_available
    MySql::UnpreparedStatement.new(self, query)
  end

  def __crsql_forget_statement(statement : MySql::Statement) : Nil
    if @__crsql_statements[statement.command]?.try(&.same?(statement))
      @__crsql_statements.delete(statement.command)
    end
    statement.__crsql_cached = false
  end

  def __crsql_statement_started(statement : MySql::Statement) : Nil
    __crsql_check_available
    @__crsql_active_statement = statement
  end

  def __crsql_statement_finished(statement : MySql::Statement) : Nil
    @__crsql_active_statement = nil if @__crsql_active_statement.try(&.same?(statement))
  end

  def do_close
    @__crsql_disposing = true
    @__crsql_statements.values.each(&.close)
    @__crsql_statements.clear
    @__crsql_active_statement = nil
    # Closing the connection deallocates all server statements. Avoid sending
    # individual close commands on a failing or partially consumed transport.
    super
    begin
      write_packet { |packet| packet.write_byte(0x01_u8) } unless @__crsql_transport.try(&.closed?)
    rescue
    ensure
      @__crsql_transport.try(&.close)
      begin
        @socket.close
      rescue
      end
    end
  end
end

class MySql::Statement
  property? __crsql_cached : Bool = false
  @__crsql_busy : Bool = false

  protected def around_query_or_exec(args : Enumerable, &)
    raise DB::Error.new("MySQL prepared statement is closed") if closed?
    conn.__crsql_statement_started(self)
    @__crsql_busy = true
    begin
      value = super(args) { yield }
      __crsql_finished unless value.is_a?(DB::ResultSet)
      value
    rescue error
      __crsql_finished
      raise error
    end
  end

  private def __crsql_finished : Nil
    @__crsql_busy = false
    conn.__crsql_statement_finished(self)
  end

  def release_from_result_set
    __crsql_finished
    super
  end

  def release_connection
    close if @auto_close && !@__crsql_busy
    super
  end

  protected def do_close
    connection = conn
    unless connection.__crsql_disposing? || connection.closed?
      raise DB::Error.new("MySQL prepared statement has an active result") if @__crsql_busy
      begin
        connection.write_packet do |packet|
          packet.write_byte(0x19_u8)
          packet.write_bytes(@statement_id, IO::ByteFormat::LittleEndian)
        end
      rescue
        # A failed close must not hide a query error or leave an uncertain
        # transport in the pool. Disconnecting also releases server resources.
        connection.__crsql_abort
      end
    end
    connection.__crsql_forget_statement(self)
    super
  end
end
