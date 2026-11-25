class PG::CopyResult
  def __crsql_finish : Int64
    raise DB::Error.new("COPY writer is already closed") if closed?
    begin
      @connection.send_copy_done_message
      result = @connection.expect_frame(PQ::Frame::CommandComplete)
      @connection.expect_frame(PQ::Frame::ReadyForQuery)
      result.rows_affected
    ensure
      @closed = true
    end
  end
end
