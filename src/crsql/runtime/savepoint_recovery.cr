{% unless DB.has_constant?(:CRSQLSavepointRecovery) %}
  module DB::CRSQLSavepointRecovery
    def begin_transaction : DB::Transaction
      # An existing child still owns its parent's slot.
      return super if @nested_transaction

      begin
        super
      rescue error
        # crystal-db reserves the slot before issuing SAVEPOINT.
        release_from_nested_transaction
        raise error
      end
    end
  end
{% end %}
