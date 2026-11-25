private def __crsql_write_copy(writer : PG::CopyResult, items : Enumerable, &)
  buffer = IO::Memory.new
  items.each do |item|
    yield buffer, item
    if buffer.size >= 16_384
      writer.write(buffer.to_slice)
      # Don't retain an unusually large row's buffer for the rest of the import.
      if buffer.size > 32_768
        buffer = IO::Memory.new
      else
        buffer.clear
      end
    end
  end
  writer.write(buffer.to_slice) unless buffer.empty?
end

private def __crsql_copy_field(io : IO, value : Nil)
  io << "\\N"
end

private def __crsql_copy_field(io : IO, value)
  __crsql_copy_text(value).each_char do |char|
    case char
    when '\\' then io << "\\\\"
    when '\t' then io << "\\t"
    when '\n' then io << "\\n"
    when '\r' then io << "\\r"
    else           io << char
    end
  end
end

private def __crsql_copy_text(value : Bytes) : String
  "\\x" + value.hexstring
end

private def __crsql_copy_text(value : Time) : String
  Time::Format::RFC_3339.format(value, fraction_digits: 9)
end

private def __crsql_copy_text(value : PG::Interval) : String
  "#{value.months} months #{value.days} days #{value.microseconds} microseconds"
end

private def __crsql_copy_text(value : Enum) : String
  value.value.to_s
end

private def __crsql_copy_text(value : Array) : String
  String.build do |io|
    io << '{'
    value.each_with_index do |item, index|
      io << ',' if index > 0
      __crsql_copy_array_item(io, item)
    end
    io << '}'
  end
end

private def __crsql_copy_text(value) : String
  value.to_s
end

private def __crsql_copy_array_item(io : IO, value : Nil)
  io << "NULL"
end

private def __crsql_copy_array_item(io : IO, value : Array)
  io << __crsql_copy_text(value)
end

private def __crsql_copy_array_item(io : IO, value)
  io << '"'
  __crsql_copy_text(value).each_char do |char|
    io << '\\' if char == '\\' || char == '"'
    io << char
  end
  io << '"'
end
