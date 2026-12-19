module CrSQL::RuntimeErrors
  MYSQL_TYPE_NAMES      = %w(MySql Exception Int32 Bool)
  POSTGRESQL_TYPE_NAMES = %w(PQ Exception String Bool)
  SQLITE_TYPE_NAMES     = %w(SQLite3 Exception Int32 Bool)

  # Error classification shared by every engine. Each method checks the database error
  # code on the error and on its causes, so wrapped errors are recognized too.
  COMMON = <<-'CRYSTAL'
    # True when the database refused a write because it would break a unique index or
    # primary key, such as a second insert with the same idempotency key.
    def self.unique_violation?(error : ::Exception) : ::Bool
      __crsql_error_matches?(error, CRSQL_UNIQUE_VIOLATION_CODES)
    end

    # True when the database rolled the transaction back to break a deadlock. Run the
    # whole transaction again.
    def self.deadlock?(error : ::Exception) : ::Bool
      __crsql_error_matches?(error, CRSQL_DEADLOCK_CODES)
    end

    # True when a statement gave up waiting for a lock that another connection holds.
    def self.lock_timeout?(error : ::Exception) : ::Bool
      __crsql_error_matches?(error, CRSQL_LOCK_TIMEOUT_CODES)
    end

    private def self.__crsql_error_matches?(error : ::Exception, codes) : ::Bool
      current = error
      8.times do
        code = __crsql_error_code(current)
        return true if code && codes.includes?(code)
        current = current.cause || return false
      end
      false
    end

  CRYSTAL

  # ER_DUP_ENTRY and ER_DUP_ENTRY_WITH_KEY_NAME; ER_LOCK_DEADLOCK; ER_LOCK_WAIT_TIMEOUT.
  MYSQL = COMMON + "\n" + <<-'CRYSTAL'
    CRSQL_UNIQUE_VIOLATION_CODES = {1062, 1586}
    CRSQL_DEADLOCK_CODES         = {1213}
    CRSQL_LOCK_TIMEOUT_CODES     = {1205}

    private def self.__crsql_error_code(error : ::Exception) : ::Int32?
      error.is_a?(::MySql::Connection::PacketError) ? error.code : nil
    end

  CRYSTAL

  # unique_violation; deadlock_detected; lock_not_available, raised when lock_timeout expires.
  POSTGRESQL = COMMON + "\n" + <<-'CRYSTAL'
    CRSQL_UNIQUE_VIOLATION_CODES = {"23505"}
    CRSQL_DEADLOCK_CODES         = {"40P01"}
    CRSQL_LOCK_TIMEOUT_CODES     = {"55P03"}

    private def self.__crsql_error_code(error : ::Exception) : ::String?
      error.is_a?(::PQ::PQError) ? error.field_message(:code) : nil
    end

  CRYSTAL

  # SQLITE_CONSTRAINT_UNIQUE and SQLITE_CONSTRAINT_PRIMARYKEY. SQLite detects no deadlocks:
  # a blocked writer reports SQLITE_BUSY or SQLITE_LOCKED, with their extended codes.
  SQLITE = COMMON + "\n" + <<-'CRYSTAL'
    CRSQL_UNIQUE_VIOLATION_CODES = {2067, 1555}
    CRSQL_DEADLOCK_CODES         = [] of ::Int32
    CRSQL_LOCK_TIMEOUT_CODES     = {5, 261, 517, 773, 6, 262, 518}

    private def self.__crsql_error_code(error : ::Exception) : ::Int32?
      error.is_a?(::SQLite3::Exception) ? error.extended_code : nil
    end

  CRYSTAL
end
