{% unless LibSQLite3.has_constant?(:CRSQL_PROGRESS_BINDING) %}
  lib LibSQLite3
    CRSQL_PROGRESS_BINDING = 1
    fun crsql_progress_handler = sqlite3_progress_handler(db : SQLite3, interval : Int32, callback : (Void* -> Int32), data : Void*) : Void
    fun crsql_get_autocommit = sqlite3_get_autocommit(db : SQLite3) : Int32
  end
{% end %}

class SQLite3::Connection
  @__crsql_progress_restore : Proc(Nil)? = nil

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

  # SQLite aborts the whole transaction when an interrupted write is rolled back.
  # Let crystal-db close its logical transaction without masking the query error.
  def perform_rollback_transaction
    self.prepared.exec("ROLLBACK") if LibSQLite3.crsql_get_autocommit(self) == 0
  end

  def perform_rollback_savepoint(name)
    self.prepared.exec("ROLLBACK TO #{name}") if LibSQLite3.crsql_get_autocommit(self) == 0
  end
end
