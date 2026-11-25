module CrSQL::RuntimeTypes
  SQLITE_PRECISE_TIME_TYPE_NAMES = %w(SQLiteTimeConverter)

  SQLITE_PRECISE_TIME = <<-'CRYSTAL'
    private module SQLiteTimeConverter
      def self.from_db(value : String) : Time
        format = value.includes?('.') ? "%F %H:%M:%S.%N" : "%F %H:%M:%S"
        Time.parse(value, format, location: Time::Location::UTC)
      end

      def self.to_db(value : Time) : String
        value.in(Time::Location::UTC).to_s("%F %H:%M:%S.%N")
      end
    end

  CRYSTAL

  TIME = <<-'CRYSTAL'
    struct TimeOfDay
      getter microseconds : Int64

      def initialize(hour : Int32, minute : Int32 = 0, second : Int32 = 0, microsecond : Int32 = 0)
        unless (0..24).includes?(hour) && (0..59).includes?(minute) && (0..59).includes?(second) && (0..999999).includes?(microsecond)
          raise ArgumentError.new("Invalid time of day")
        end
        @microseconds = ((hour.to_i64 * 60 + minute) * 60 + second) * 1_000_000 + microsecond
        raise ArgumentError.new("Time of day exceeds 24:00:00") if @microseconds > 86_400_000_000_i64
      end

      private def initialize(@microseconds : Int64)
        unless (0_i64..86_400_000_000_i64).includes?(@microseconds)
          raise ArgumentError.new("Invalid time of day")
        end
      end

      def self.from_microseconds(value : Int64) : self
        new(value)
      end

      def self.from_db(value : Bytes) : self
        raise ArgumentError.new("Invalid binary time length") unless value.size == 8
        from_microseconds(IO::Memory.new(value).read_bytes(Int64, IO::ByteFormat::NetworkEndian))
      end

      def to_db : String
        seconds, fraction = @microseconds.divmod(1_000_000)
        hours, remainder = seconds.divmod(3600)
        minutes, seconds = remainder.divmod(60)
        value = "#{hours.to_s.rjust(2, '0')}:#{minutes.to_s.rjust(2, '0')}:#{seconds.to_s.rjust(2, '0')}"
        fraction == 0 ? value : value + "." + fraction.to_s.rjust(6, '0')
      end

      def self.to_db(value : self) : String
        value.to_db
      end

      def to_s(io : IO) : Nil
        io << to_db
      end
    end

    struct TimeWithZone
      getter time : TimeOfDay
      getter offset_seconds : Int32

      def initialize(@time : TimeOfDay, @offset_seconds : Int32)
        unless (-57599..57599).includes?(@offset_seconds)
          raise ArgumentError.new("Time zone offset must be less than 16 hours")
        end
      end

      def self.from_db(value : Bytes) : self
        raise ArgumentError.new("Invalid binary timetz length") unless value.size == 12
        input = IO::Memory.new(value)
        time = TimeOfDay.from_microseconds(input.read_bytes(Int64, IO::ByteFormat::NetworkEndian))
        west = input.read_bytes(Int32, IO::ByteFormat::NetworkEndian)
        raise ArgumentError.new("Invalid time zone offset") unless (-57599..57599).includes?(west)
        new(time, -west)
      end

      def to_db : String
        hours, remainder = @offset_seconds.abs.divmod(3600)
        minutes, seconds = remainder.divmod(60)
        "#{@time.to_db}#{@offset_seconds < 0 ? '-' : '+'}#{hours.to_s.rjust(2, '0')}:#{minutes.to_s.rjust(2, '0')}:#{seconds.to_s.rjust(2, '0')}"
      end

      def self.to_db(value : self) : String
        value.to_db
      end

      def to_s(io : IO) : Nil
        io << to_db
      end
    end

  CRYSTAL
end
