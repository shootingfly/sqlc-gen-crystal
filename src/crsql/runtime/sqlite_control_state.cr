private class SQLiteControlState
  getter reason : Int32 = 0
  @deadline : Time::Instant?

  def initialize(timeout : Int32?, @token : CancellationToken?)
    @deadline = Time.instant + timeout.milliseconds if timeout && timeout > 0
  end

  def interrupted? : Bool
    return true unless @reason == 0
    if @token.try(&.cancelled?)
      @reason = 1
    elsif (deadline = @deadline) && Time.instant >= deadline
      @reason = 2
    end
    @reason != 0
  end

  def check! : Nil
    interrupted?
    raise_if_interrupted
  end

  def raise_if_interrupted : Nil
    raise QueryCancelled.new if @reason == 1
    raise QueryTimeout.new if @reason == 2
  end
end
