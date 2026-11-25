class PG::ResultSet
  def __crsql_read_array : Bytes?
    size = conn.read_i32
    if size == -1
      @column_index += 1
      return nil
    end
    safe_read(size) do |input|
      bytes = Bytes.new(size)
      input.read_fully(bytes)
      bytes
    end
  rescue error : IO::Error
    raise DB::ConnectionLost.new(statement.connection, cause: error)
  end
end
