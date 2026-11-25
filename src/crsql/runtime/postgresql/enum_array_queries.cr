private def __crsql_enum_values(value : Nil)
  nil
end

private def __crsql_enum_values(value : Array)
  value.map { |item| __crsql_enum_values(item) }
end

private def __crsql_enum_values(value : Enum)
  value.to_db
end

private def __crsql_enum_array(value : Nil, array_type, expected_dimensions)
  nil
end

private def __crsql_enum_array(value : Bytes, array_type : T.class, expected_dimensions : Int32) : T forall T
  input = IO::Memory.new(value)
  dimensions = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
  input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
  input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
  return T.new if dimensions == 0
  unless dimensions == expected_dimensions
    raise ArgumentError.new(expected_dimensions == 1 ? "Expected a one-dimensional enum array" : "Unexpected enum array dimensions")
  end
  lengths = Array(Int32).new(dimensions) do
    length = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
    lower_bound = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
    raise ArgumentError.new("Expected enum array lower bound 1") unless lower_bound == 1
    raise ArgumentError.new("Invalid enum array length") if length < 0
    length
  end
  __crsql_enum_elements(input, T, lengths, 0)
end

private def __crsql_enum_elements(input, type : Array(T).class, lengths, depth) : Array(T) forall T
  Array(T).new(lengths[depth]) { __crsql_enum_elements(input, T, lengths, depth + 1) }
end

private def __crsql_enum_elements(input, type : T?.class, lengths, depth) : T? forall T
  size = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
  return nil if size == -1
  raise ArgumentError.new("Invalid enum label length") if size < 0
  T.from_db(input.read_string(size))
end
