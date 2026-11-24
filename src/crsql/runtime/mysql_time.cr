struct MySql::Type::Time
  def self.write(packet, value : ::Time::Span)
    nanoseconds = value.to_nanoseconds
    magnitude = nanoseconds.abs // 1000
    maximum = (838_i64 * 3600 + 59 * 60 + 59) * 1_000_000 + 999_999
    raise ArgumentError.new("MySQL TIME exceeds 838:59:59.999999") if magnitude > maximum
    microseconds = magnitude.to_i64
    seconds, fraction = microseconds.divmod(1_000_000)
    days, remaining = seconds.divmod(86400)
    hours, remaining = remaining.divmod(3600)
    minutes, seconds = remaining.divmod(60)
    packet.write_byte(12_u8)
    packet.write_byte(nanoseconds < 0 ? 1_u8 : 0_u8)
    packet.write_bytes(days.to_u32, IO::ByteFormat::LittleEndian)
    packet.write_byte(hours.to_u8)
    packet.write_byte(minutes.to_u8)
    packet.write_byte(seconds.to_u8)
    packet.write_bytes(fraction.to_u32, IO::ByteFormat::LittleEndian)
  end
end
