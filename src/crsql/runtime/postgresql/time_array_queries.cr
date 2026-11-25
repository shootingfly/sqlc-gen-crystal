private def __crsql_array_leaf(input, size, type : TimeOfDay.class, oid) : TimeOfDay
  raise ArgumentError.new("Invalid time array element") unless oid == 1083 && size == 8
  value = Bytes.new(size)
  input.read_fully(value)
  TimeOfDay.from_db(value)
end

private def __crsql_array_leaf(input, size, type : TimeWithZone.class, oid) : TimeWithZone
  raise ArgumentError.new("Invalid timetz array element") unless oid == 1266 && size == 12
  value = Bytes.new(size)
  input.read_fully(value)
  TimeWithZone.from_db(value)
end
