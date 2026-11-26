{% unless SQLite3.has_constant?(:DynamicValue) %}
  module SQLite3
    # SQLite's actual non-null storage classes; selection is explicit through
    # overrides, not an implicit fallback for unknown declarations.
    alias DynamicValue = Int64 | Float64 | String | Bytes
  end
{% end %}

{% unless LibSQLite3.has_constant?(:CRSQL_PROGRESS_BINDING) %}
  lib LibSQLite3
    CRSQL_PROGRESS_BINDING = 1
    fun crsql_progress_handler = sqlite3_progress_handler(db : SQLite3, interval : Int32, callback : (Void* -> Int32), data : Void*) : Void
    fun crsql_get_autocommit = sqlite3_get_autocommit(db : SQLite3) : Int32
  end
{% end %}

{% unless LibSQLite3.has_constant?(:CRSQL_EXTENDED_ERROR_BINDING) %}
  lib LibSQLite3
    CRSQL_EXTENDED_ERROR_BINDING = 1
    fun crsql_extended_errcode = sqlite3_extended_errcode(db : SQLite3) : Int32
  end
{% end %}

# Capture the extended code before result/transaction cleanup changes the
# connection's error state. Keep the driver's primary code and exception class.
class SQLite3::Exception
  getter extended_code : Int32

  def initialize(db)
    @extended_code = LibSQLite3.crsql_extended_errcode(db)
    @code = LibSQLite3.errcode(db)
    super(String.new(LibSQLite3.errmsg(db)))
  end
end

# Read common scalar storage classes directly, including dynamically typed columns.
# Text must use its byte length because it can contain embedded zero bytes.
class SQLite3::ResultSet
  def read
    column = @column_index
    case LibSQLite3.column_type(self, column)
    when SQLite3::Type::INTEGER
      integer = LibSQLite3.column_int64(self, column)
      @column_index += 1
      integer
    when SQLite3::Type::FLOAT
      floating = LibSQLite3.column_double(self, column)
      @column_index += 1
      floating
    when SQLite3::Type::NULL
      @column_index += 1
      nil
    when SQLite3::Type::TEXT
      text = LibSQLite3.column_text(self, column)
      length = LibSQLite3.column_bytes(self, column)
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

{% unless SQLite3.has_constant?(:CRSQLTransaction) %}
  class SQLite3::CRSQLTransaction < DB::TopLevelTransaction
    include DB::CRSQLSavepointRecovery

    protected def create_save_point_transaction(parent : DB::Transaction, savepoint_name : String) : DB::SavePointTransaction
      SQLite3::CRSQLSavePointTransaction.new(parent, savepoint_name)
    end
  end

  class SQLite3::CRSQLSavePointTransaction < DB::SavePointTransaction
    include DB::CRSQLSavepointRecovery
  end
{% end %}

class SQLite3::Connection
  @__crsql_progress_restore : Proc(Nil)? = nil
  @__crsql_transaction_mode : Symbol? = nil

  protected def create_transaction : DB::Transaction
    SQLite3::CRSQLTransaction.new(self)
  end

  def __crsql_with_transaction_mode(mode : Symbol, &)
    raise DB::Error.new("SQLite transaction mode can only be selected for a root transaction") if @transaction
    @__crsql_transaction_mode = mode
    begin
      yield
    ensure
      @__crsql_transaction_mode = nil
    end
  end

  def perform_begin_transaction
    command = case @__crsql_transaction_mode
              when :immediate then "BEGIN IMMEDIATE"
              when :exclusive then "BEGIN EXCLUSIVE"
              else                 "BEGIN DEFERRED"
              end
    prepared.exec(command)
  rescue error
    # crystal-db sets its logical flag before executing BEGIN. A competing
    # writer may reject BEGIN IMMEDIATE; the same connection must remain usable.
    release_from_transaction
    raise error
  end

  def prepared
    SQLite3::CRSQLPreparedQueries.new(self)
  end

  def prepared(query) : SQLite3::Statement
    fetch_or_build_prepared_statement(query).as(SQLite3::Statement)
  end

  def __crsql_aborted_transaction? : Bool
    @transaction && LibSQLite3.crsql_get_autocommit(self) != 0
  end

  def __crsql_with_control(state : T, &block : SQLite3::Connection -> U) : U forall T, U
    previous = @__crsql_progress_restore
    callback = ->(data : Void*) { Box(T).unbox(data).interrupted? ? 1 : 0 }
    pointer = Box.box(state)
    install = -> { LibSQLite3.crsql_progress_handler(self, 1000, callback, pointer); nil }
    @__crsql_progress_restore = install
    install.call
    begin
      yield self
    ensure
      if previous
        previous.call
      else
        LibSQLite3.crsql_progress_handler(self, 0, callback, Pointer(Void).null)
      end
      @__crsql_progress_restore = previous
    end
  end

  # A discarded connection can only release logical transaction state. Never
  # inspect its freed native handle or send further transaction commands.
  def perform_commit_transaction
    raise DB::Error.new("SQLite transaction connection was discarded") if closed?
    self.prepared.exec("COMMIT")
  end

  def perform_release_savepoint(name)
    raise DB::Error.new("SQLite transaction connection was discarded") if closed?
    self.prepared.exec("RELEASE SAVEPOINT #{name}")
  end

  def perform_rollback_transaction
    self.prepared.exec("ROLLBACK") if !closed? && LibSQLite3.crsql_get_autocommit(self) == 0
  end

  def perform_rollback_savepoint(name)
    self.prepared.exec("ROLLBACK TO #{name}") if !closed? && LibSQLite3.crsql_get_autocommit(self) == 0
  end
end

class SQLite3::Statement
  @__crsql_busy : Bool = false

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
    super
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
