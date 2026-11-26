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

  def __crsql_aborted_transaction? : Bool
    @transaction && LibSQLite3.crsql_get_autocommit(self) != 0
  end

  def __crsql_with_control(state : T, &block : SQLite3::Connection -> U) : U forall T, U
    previous = @__crsql_progress_restore
    callback = ->(data : Void*) { Box(T).unbox(data).interrupted? ? 1 : 0 }
    pointer = Box.box(state)
    install = -> { LibSQLite3.crsql_progress_handler(self, 1000, callback, pointer); nil }
    install.call
    @__crsql_progress_restore = install
    begin
      yield self
    ensure
      @__crsql_progress_restore = previous
      unless closed?
        if previous
          previous.call
        else
          LibSQLite3.crsql_progress_handler(self, 0, callback, Pointer(Void).null)
        end
      end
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
