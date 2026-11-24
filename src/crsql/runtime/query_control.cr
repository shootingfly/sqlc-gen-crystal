class CancellationToken
  @cancelled = Atomic(Int32).new(0)

  def cancel : Nil
    @cancelled.set(1)
    nil
  end

  def cancelled? : Bool
    @cancelled.get != 0
  end
end

class QueryCancelled < DB::Error
  def initialize
    super("Query was cancelled")
  end
end

class QueryTimeout < DB::Error
  def initialize
    super("Query execution timed out")
  end
end
