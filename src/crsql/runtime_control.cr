module CrSQL::RuntimeControl
  TYPE_NAMES        = %w(CancellationToken QueryCancelled QueryTimeout Atomic)
  SQLITE_TYPE_NAMES = %w(SQLiteControlState)
  MYSQL_TYPE_NAMES  = %w(MySql QueryCancellationError MySQLQueryControl Channel Exception IO)

  COMMON             = {{ read_file("#{__DIR__}/runtime/query_control.cr") }}
  SAVEPOINT_RECOVERY = {{ read_file("#{__DIR__}/runtime/savepoint_recovery.cr") }}
  SQLITE_STATE       = {{ read_file("#{__DIR__}/runtime/sqlite_control_state.cr") }}
  SQLITE_STATEMENTS  = {{ read_file("#{__DIR__}/runtime/sqlite_statements.cr") }}
  SQLITE_DRIVER      = SAVEPOINT_RECOVERY + "\n" + {{ read_file("#{__DIR__}/runtime/sqlite_control.cr") }}
  MYSQL_DRIVER       = SAVEPOINT_RECOVERY + "\n" + {{ read_file("#{__DIR__}/runtime/mysql_control.cr") }}
  MYSQL_QUERY        = {{ read_file("#{__DIR__}/runtime/mysql_query_control.cr") }}

  FIELDS = <<-'CRYSTAL'
      getter cancellation : CancellationToken?

      def with_cancellation(token : CancellationToken?) : Queries
        Queries.new(@transaction || @db, statement_timeout: statement_timeout, observer: observer, cancellation: token)
      end

      private def __crsql_with_connection(&block : DB::Connection -> U) : U forall U
        source = @db
        if source.is_a?(DB::Database)
          source.using_connection { |connection| yield connection }
        else
          yield source
        end
      end

  CRYSTAL

  MYSQL_EXECUTE = <<-'CRYSTAL'
      private def __crsql_execute(*, transactional : Bool = false, read_only : Bool = true, temporal : Bool = false, unsigned_insert_id : Bool = false, &block : (DB::Database | DB::Connection) -> U) : U forall U
        raise DB::Error.new("MySQL transaction is closed") if @transaction.try(&.closed?)
        # Execute directly on a leased connection. Pool statements can replay a
        # committed write when its acknowledgement is lost; even SELECT may call
        # a stored function with side effects.
        __crsql_with_connection do |connection|
          mysql = connection.as(MySql::Connection)
          mysql.__crsql_check_transaction
          mysql.__crsql_require_utc if temporal
          if @statement_timeout_ms || cancellation
            MySQLQueryControl.run(mysql, @statement_timeout_ms, cancellation, read_only) { |controlled| yield controlled }
          else
            yield connection
          end
        end
      end

  CRYSTAL

  SQLITE_TRANSACTION_ENTRY = <<-'CRYSTAL'
      def transaction(*, mode : Symbol? = nil, &)
        if mode && !{:deferred, :immediate, :exclusive}.includes?(mode)
          raise ArgumentError.new("SQLite transaction mode must be deferred, immediate or exclusive")
        end
        if context = @transaction
          raise DB::Error.new("SQLite transaction mode can only be selected for a root transaction") if mode
          return __crsql_transaction(context) { |queries| yield queries }
        end
        __crsql_with_connection do |connection|
          if mode
            connection.as(SQLite3::Connection).__crsql_with_transaction_mode(mode) do
              __crsql_transaction(connection) { |queries| yield queries }
            end
          else
            __crsql_transaction(connection) { |queries| yield queries }
          end
        end
      end

  CRYSTAL

  SQLITE_TRANSACTION = <<-'CRYSTAL'
      private def __crsql_transaction(context : DB::Connection | DB::Transaction, &)
        transaction = context.begin_transaction.as(DB::Transaction)
        rollback = false
        failure : Exception? = nil
        begin
          yield Queries.new(transaction, statement_timeout: statement_timeout, observer: observer, cancellation: cancellation)
        rescue DB::Rollback
          rollback = true
          nil
        rescue error
          rollback = true
          failure = error
          raise error
        ensure
          unless transaction.closed?
            begin
              if transaction.connection.closed? && !rollback
                raise DB::Error.new("SQLite transaction connection was discarded")
              end
              rollback ? transaction.rollback : transaction.commit
            rescue completion_error
              # COMMIT errors happen after the user's block. Release the
              # transaction this helper owns before returning its connection.
              begin
                if rollback
                  transaction.connection.close
                else
                  transaction.rollback
                end
              rescue
                begin
                  transaction.connection.close
                rescue
                end
              end
              raise completion_error unless failure
            end
          end
        end
      end

  CRYSTAL

  SQLITE_EXECUTE = <<-'CRYSTAL'
      private def __crsql_execute(*, transactional : Bool = false, &block : (DB::Database | DB::Connection) -> U) : U forall U
        source = @db
        if source.is_a?(SQLite3::Connection) && source.__crsql_aborted_transaction?
          raise DB::Error.new("SQLite transaction was rolled back; start a new transaction")
        end
        return yield @db unless @statement_timeout_ms || cancellation
        __crsql_with_connection do |connection|
          state = SQLiteControlState.new(@statement_timeout_ms, cancellation)
          state.check!
          connection.as(SQLite3::Connection).__crsql_with_control(state) do |controlled|
            begin
              yield controlled
            rescue error : SQLite3::Exception
              state.raise_if_interrupted if error.code == LibSQLite3::Code::INTERRUPT.value
              raise error
            end
          end
        end
      end

  CRYSTAL
end
