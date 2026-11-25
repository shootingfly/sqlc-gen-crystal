private class ArrayBuffer < IO::Memory
  getter connection : PG::Connection

  def initialize(value : Bytes, @connection : PG::Connection)
    super(value)
  end
end

private def __crsql_array(value : Nil, array_type, dimensions, connection)
  nil
end

private def __crsql_array(value : Bytes, array_type : T.class, dimensions : Int32, connection : PG::Connection) : T forall T
  input = ArrayBuffer.new(value, connection)
  header = PG::Decoders.decode_array_header(input)
  if header.dimensions != 0 && header.dimensions != dimensions
    raise ArgumentError.new("Unexpected database array dimensions")
  end
  unless header.dim_info.all? { |info| info[:lbound] == 1 }
    raise ArgumentError.new("Expected array lower bound 1")
  end
  return T.new if header.dimensions == 0
  __crsql_array_elements(input, T, header.dim_info.map { |info| info[:dim] }, 0, header.oid)
end

private def __crsql_array_elements(input, type : Array(T).class, lengths, depth, oid) : Array(T) forall T
  Array(T).new(lengths[depth]) { __crsql_array_elements(input, T, lengths, depth + 1, oid) }
end

private def __crsql_array_elements(input, type : T?.class, lengths, depth, oid) : T? forall T
  size = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
  return nil if size == -1
  raise ArgumentError.new("Invalid array element length") if size < 0
  __crsql_array_leaf(input, size, T, oid)
end

private def __crsql_array_leaf(input, size, type : T.class, oid) : T forall T
  decoder = PG::Decoders.array_decoder(T)
  raise ArgumentError.new("Unexpected array element type") unless decoder.oids.includes?(oid)
  decoder.decode(input, size, oid)
end

private def __crsql_array_leaf(input, size, type : Bytes.class, oid) : Bytes
  raise ArgumentError.new("Expected a binary array element") unless oid == 17
  value = Bytes.new(size)
  input.read_fully(value)
  value
end

private def __crsql_array_leaf(input, size, type : JSON::Any.class, oid) : JSON::Any
  raise ArgumentError.new("Expected a document array element") unless oid == 114 || oid == 3802
  if oid == 3802
    raise ArgumentError.new("Invalid binary document version") unless size > 0 && input.read_byte == 1
    size -= 1
  end
  JSON.parse(input.read_string(size))
end

private def __crsql_array_leaf(input, size, type : PG::Interval.class, oid) : PG::Interval
  raise ArgumentError.new("Invalid interval array element") unless oid == 1186 && size == 16
  PG::Decoders::IntervalDecoder.new.decode(input, size, oid)
end
