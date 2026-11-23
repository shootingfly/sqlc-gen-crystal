module CrSQL::RuntimeQueries
  SETUP = <<-'CRYSTAL'
      @db : DB::Database | DB::Connection
      @transaction : DB::Transaction?
      @statement_timeout_ms : Int32?

      def initialize(source : DB::Database | DB::Connection | DB::Transaction, *, statement_timeout : Time::Span? = nil)
        @statement_timeout_ms = statement_timeout.try do |duration|
          nanoseconds = duration.to_nanoseconds
          raise ArgumentError.new("statement_timeout must not be negative") if nanoseconds < 0
          milliseconds = (nanoseconds + 999_999) // 1_000_000
          if milliseconds > Int32::MAX
            raise ArgumentError.new("statement_timeout exceeds PostgreSQL's maximum of 2147483647 milliseconds")
          end
          milliseconds.to_i32
        end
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
        Queries.new(@transaction || @db, statement_timeout: duration)
      end

      def with_transaction(transaction : DB::Transaction) : Queries
        Queries.new(transaction, statement_timeout: statement_timeout)
      end

      def transaction(&)
        context = @transaction || @db
        context.transaction do |transaction|
          yield Queries.new(transaction, statement_timeout: statement_timeout)
        end
      end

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
end
