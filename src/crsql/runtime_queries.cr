module CrSQL::RuntimeQueries
  OBSERVATION = <<-'CRYSTAL'
    struct QueryEvent
      getter query_name : ::String
      getter duration : ::Time::Span
      getter error : ::Exception?

      def initialize(@query_name : ::String, @duration : ::Time::Span, @error : ::Exception?)
      end

      def success? : ::Bool
        error.nil?
      end
    end

    alias QueryObserver = ::Proc(QueryEvent, ::Nil)

  CRYSTAL

  SETUP_TEMPLATE = <<-'CRYSTAL'
      @db : DB::Database | DB::Connection
      @transaction : DB::Transaction?
      @statement_timeout_ms : Int32?
      getter observer : QueryObserver?

      def initialize(source : DB::Database | DB::Connection | DB::Transaction, *, statement_timeout : Time::Span? = nil, @observer : QueryObserver? = nil)
        __CRSQL_TIMEOUT_SETUP__
        if source.is_a?(DB::Transaction)
          @db = source.connection
          @transaction = source
        else
          @db = source
          @transaction = nil
        end
      end

      def statement_timeout : Time::Span?
        @statement_timeout_ms.try(&.milliseconds)
      end

      def with_timeout(duration : Time::Span?) : Queries
        Queries.new(@transaction || @db, statement_timeout: duration, observer: observer)
      end

      def with_observer(callback : QueryObserver?) : Queries
        Queries.new(@transaction || @db, statement_timeout: statement_timeout, observer: callback)
      end

      def with_transaction(transaction : DB::Transaction) : Queries
        Queries.new(transaction, statement_timeout: statement_timeout, observer: observer)
      end

      def transaction(&)
        context = @transaction || @db
        context.transaction do |transaction|
          yield Queries.new(transaction, statement_timeout: statement_timeout, observer: observer)
        end
      end

      private def __crsql_observe(query_name : ::String, &block : -> U) : U forall U
        callback = observer
        return yield unless callback

        started = ::Time.instant
        failure : ::Exception? = nil
        begin
          yield
        rescue error
          failure = error
          raise error
        ensure
          duration = ::Time.instant - started
          begin
            callback.call(QueryEvent.new(query_name, duration, failure))
          rescue callback_error
            # Diagnostics must not replace the query result or original error.
            begin
              ::Log.for("crsql.observer").warn &.emit("Query observer failed", query_name: query_name, error_type: callback_error.class.name)
            rescue
            end
          end
        end
      end

      __CRSQL_EXECUTE__
  CRYSTAL

  POSTGRESQL_TIMEOUT = <<-'CRYSTAL'
        @statement_timeout_ms = statement_timeout.try do |duration|
          nanoseconds = duration.to_nanoseconds
          raise ArgumentError.new("statement_timeout must not be negative") if nanoseconds < 0
          milliseconds = (nanoseconds + 999_999) // 1_000_000
          if milliseconds > Int32::MAX
            raise ArgumentError.new("statement_timeout exceeds PostgreSQL's maximum of 2147483647 milliseconds")
          end
          milliseconds.to_i32
        end
  CRYSTAL

  POSTGRESQL_EXECUTE = <<-'CRYSTAL'
      private def __crsql_execute(*, transactional : Bool = false, &block : (DB::Database | DB::Connection) -> U) : U forall U
        timeout = @statement_timeout_ms
        return yield @db unless timeout || transactional

        context = @transaction || @db
        result : Tuple(U)? = nil
        context.transaction do |transaction|
          connection = transaction.connection
          previous = if timeout
                       connection.query_one("SELECT pg_catalog.current_setting('statement_timeout')", as: String)
                     end
          if timeout
            connection.query_one("SELECT pg_catalog.set_config('statement_timeout', $1, true)", "#{timeout}ms", as: String)
          end
          failed = false
          begin
            result = {yield connection}
          rescue error
            failed = true
            raise error
          ensure
            # On failure the transaction/savepoint rollback restores SET LOCAL.
            # Normal non-local block exits still need explicit restoration.
            if previous && !failed
              connection.query_one("SELECT pg_catalog.set_config('statement_timeout', $1, true)", previous, as: String)
            end
          end
        end
        if completed = result
          return completed[0]
        end
        # crystal-db consumes this control signal; retain the query's behavior.
        raise DB::Rollback.new
      end
  CRYSTAL

  MYSQL_BYTES = <<-'CRYSTAL'
      # crystal-mysql reads BINARY/VARBINARY as String and BLOB as Bytes.
      # Normalize the binary values without interpreting their encoding.
      private def __crsql_mysql_bytes(value) : Bytes?
        case value
        when Nil then nil
        when Bytes then value
        when String then value.to_slice
        else
          raise DB::Error.new("Expected a MySQL binary value")
        end
      end

  CRYSTAL

  CONTROL_TEMPLATE = SETUP_TEMPLATE
    .sub("    getter observer : QueryObserver?\n", "    getter observer : QueryObserver?\n" + RuntimeControl::FIELDS)
    .sub("@observer : QueryObserver? = nil)", "@observer : QueryObserver? = nil, @cancellation : CancellationToken? = nil)")
    .gsub("observer: observer)", "observer: observer, cancellation: cancellation)")
    .gsub("observer: callback)", "observer: callback, cancellation: cancellation)")

  SETUP           = SETUP_TEMPLATE.sub("      __CRSQL_TIMEOUT_SETUP__", POSTGRESQL_TIMEOUT).sub("    __CRSQL_EXECUTE__", POSTGRESQL_EXECUTE + "\n\n")
  CONTROL_TIMEOUT = POSTGRESQL_TIMEOUT.gsub("PostgreSQL's", "database's")
  SQLITE_SETUP    = CONTROL_TEMPLATE.sub("      __CRSQL_TIMEOUT_SETUP__", CONTROL_TIMEOUT)
    .sub("    def transaction(&)\n      context = @transaction || @db\n      context.transaction do |transaction|\n        yield Queries.new(transaction, statement_timeout: statement_timeout, observer: observer, cancellation: cancellation)\n      end\n    end\n", RuntimeControl::SQLITE_TRANSACTION_ENTRY)
    .sub("    __CRSQL_EXECUTE__", RuntimeControl::SQLITE_TRANSACTION + RuntimeControl::SQLITE_EXECUTE)
  MYSQL_SETUP = CONTROL_TEMPLATE.sub("      __CRSQL_TIMEOUT_SETUP__", CONTROL_TIMEOUT).sub("    __CRSQL_EXECUTE__", MYSQL_BYTES + RuntimeControl::MYSQL_EXECUTE)
end
