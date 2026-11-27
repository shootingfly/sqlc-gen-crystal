{% unless SQLite3.has_constant?(:DynamicValue) %}
  module SQLite3
    # SQLite's actual non-null storage classes; selection is explicit through
    # overrides, not an implicit fallback for unknown declarations.
    alias DynamicValue = Int64 | Float64 | String | Bytes
  end
{% end %}

{% unless SQLite3.has_constant?(:CRSQL_STATEMENT_LIFECYCLE) %}
  module SQLite3
    CRSQL_STATEMENT_LIFECYCLE = 1
  end

  class SQLite3::ResultSet
    protected def do_close
      # Connection disposal can finalize a cached statement before the cursor's
      # ensure runs. The connection already owns the remaining cleanup.
      previous_def unless statement.closed?
    end

    def to_unsafe
      raise DB::Error.new("SQLite result is closed") if closed? || statement.closed?
      previous_def
    end

    private def step
      LibSQLite3::Code.new LibSQLite3.step(self)
    end

    # Read common scalar storage classes directly. Text must use its byte length
    # because it can contain embedded zero bytes.
    def read
      column = @column_index
      result = to_unsafe
      case LibSQLite3.column_type(result, column)
      when SQLite3::Type::INTEGER
        integer = LibSQLite3.column_int64(result, column)
        @column_index += 1
        integer
      when SQLite3::Type::FLOAT
        floating = LibSQLite3.column_double(result, column)
        @column_index += 1
        floating
      when SQLite3::Type::NULL
        @column_index += 1
        nil
      when SQLite3::Type::TEXT
        text = LibSQLite3.column_text(result, column)
        length = LibSQLite3.column_bytes(result, column)
        @column_index += 1
        String.new(text, length)
      else
        previous_def
      end
    end
  end

  {% unless SQLite3.has_constant?(:CRSQLPreparedQueries) %}
    # The convenience helper owns its statements; prepared(sql) below leaves an
    # explicit handle caller-owned. Pool statements also use this helper.
    struct SQLite3::CRSQLPreparedQueries
      include DB::QueryMethods(SQLite3::Statement)

      def initialize(@connection : SQLite3::Connection)
      end

      def build(query) : SQLite3::Statement
        statement = @connection.fetch_or_build_prepared_statement(query).as(SQLite3::Statement)
        statement.auto_close = true unless @connection.prepared_statements_cache?
        statement
      end
    end
  {% end %}

  class DB::StringKeyCache(T)
    def __crsql_forget(key : String, value : T) : Nil
      @cache.delete(key) if @cache[key]?.try(&.same?(value))
    end
  end

  class SQLite3::Connection
    getter? __crsql_disposing : Bool = false
    @__crsql_open_statements : Set(SQLite3::Statement)? = nil

    def prepared
      SQLite3::CRSQLPreparedQueries.new(self)
    end

    def prepared(query) : SQLite3::Statement
      fetch_or_build_prepared_statement(query).as(SQLite3::Statement)
    end

    def __crsql_track_statement(statement : SQLite3::Statement) : Nil
      statements = @__crsql_open_statements ||= Set(SQLite3::Statement).new.compare_by_identity
      statements.add(statement)
    end

    def __crsql_forget_statement(statement : SQLite3::Statement) : Nil
      return if __crsql_disposing?
      @__crsql_open_statements.try(&.delete(statement))
      @statements_cache.__crsql_forget(statement.command, statement) if prepared_statements_cache?
    end

    def do_close
      @__crsql_disposing = true
      # The cache indexes reusable statements. Close every open handle before
      # handing native connection cleanup back to the driver.
      @__crsql_open_statements.try(&.each(&.close))
      @__crsql_open_statements = nil
      @statements_cache.clear
      previous_def
    ensure
      @__crsql_disposing = false
    end

    def to_unsafe
      raise DB::Error.new("SQLite connection is closed") if closed?
      previous_def
    end
  end

  class SQLite3::Statement
    @__crsql_busy : Bool = false

    def initialize(connection, command)
      previous_def
      sqlite3_connection.__crsql_track_statement(self)
    end

    protected def do_close
      if @__crsql_busy && !sqlite3_connection.__crsql_disposing?
        raise DB::Error.new("SQLite statement has an active result; close it before closing the statement")
      end
      previous_def
      sqlite3_connection.__crsql_forget_statement(self)
    end

    private def bind_arg(index, value : Bytes)
      # sqlite3_bind_blob treats a null pointer as SQL NULL even at length zero.
      # Keep a non-null backing byte alive while binding an empty binary value.
      backing = value.empty? ? Bytes.new(1) : value
      track_arg_ref(backing)
      check LibSQLite3.bind_blob(self, index, backing, value.size, nil)
    end

    protected def around_query_or_exec(args : Enumerable, &)
      raise DB::Error.new("SQLite prepared statement is closed") if closed?
      raise DB::Error.new("SQLite statement has an active result; close it before reusing the statement") if @__crsql_busy
      @__crsql_busy = true
      begin
        value = super(args) { yield }
        @__crsql_busy = false unless value.is_a?(DB::ResultSet)
        value
      rescue error
        @__crsql_busy = false
        raise error
      end
    end

    def release_from_result_set
      @__crsql_busy = false
      release_connection
    end

    def release_connection
      # A rejected reentrant call does not own the outer cursor's connection.
      return if @__crsql_busy
      close if @auto_close
      super
    end

    protected def perform_exec(args : Enumerable) : DB::ExecResult
      previous_def
    ensure
      # Failed cached writes must release their old snapshot before rollback and
      # the next transaction. Preserve the exception captured before this reset.
      LibSQLite3.reset(self)
    end
  end
{% end %}
