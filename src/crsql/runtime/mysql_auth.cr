require "digest/sha1"
require "digest/sha256"

class MySql::ReadPacket
  def __crsql_sequence : UInt8
    @seq
  end

  def __crsql_remaining : Int32
    @remaining
  end
end

class MySql::Connection
  @__crsql_mysql_options : Options? = nil
  @__crsql_connection_id : UInt32 = 0_u32
  @__crsql_transport : Socket? = nil
  getter __crsql_control_timeout : Time::Span = 5.seconds

  def __crsql_connection_id : UInt32
    @__crsql_connection_id
  end

  def __crsql_new_control_connection : MySql::Connection
    mysql_options = @__crsql_mysql_options || raise DB::Error.new("Cancellation requires a driver-created MySQL connection")
    MySql::Connection.new(@options, mysql_options, crsql_auth: true, crsql_control_timeout: __crsql_control_timeout, crsql_control_connection: true, crsql_statement_cache_size: __crsql_statement_cache_size, crsql_max_packet_size: __crsql_max_packet_size)
  end

  # Close the raw transport first: graceful protocol/TLS shutdown may itself
  # block when the control path is broken. Then discard the pool resource.
  def __crsql_abort : Nil
    @__crsql_transport.try(&.close)
    close
  end

  def __crsql_with_control_deadline(&block : -> U) : U forall U
    transport = @__crsql_transport || raise DB::Error.new("Missing MySQL control transport")
    finished = Channel(Nil).new(1)
    expired = Atomic(Int32).new(0)
    spawn do
      select
      when finished.receive
      when timeout(__crsql_control_timeout)
        expired.set(1)
        transport.close
      end
    end
    begin
      yield
    rescue error
      raise IO::TimeoutError.new("MySQL cancellation control deadline exceeded", cause: error) if expired.get != 0
      raise error
    ensure
      finished.send(nil)
    end
  end

  def __crsql_require_utc : Nil
    zone = query_one("SELECT @@session.time_zone", as: String)
    unless zone == "+00:00"
      raise DB::Error.new("MySQL temporal queries require session time_zone = '+00:00'; restore it before using generated queries")
    end
  end

  # Separate constructor so applications still use the driver's pooled connection
  # and statement classes, with the current authentication protocol.
  def initialize(options : DB::Connection::Options, mysql_options : Options, *, crsql_auth : Bool, crsql_control_timeout : Time::Span = 5.seconds, crsql_control_connection : Bool = false, crsql_statement_cache_size : Int32 = 128, crsql_max_packet_size : Int32 = 64 * 1024 * 1024)
    super(options)
    @__crsql_control_timeout = crsql_control_timeout
    unless 0 <= crsql_statement_cache_size <= 65535
      raise ArgumentError.new("crsql_statement_cache_size must be between 0 and 65535")
    end
    @__crsql_statement_cache_size = crsql_statement_cache_size
    unless 1024 <= crsql_max_packet_size <= 1_073_741_824
      raise ArgumentError.new("crsql_max_packet_size must be between 1024 and 1073741824 bytes")
    end
    @__crsql_max_packet_size = crsql_max_packet_size
    @__crsql_mysql_options = mysql_options
    transport = mysql_options.transport
    hostname = transport.host
    limit = crsql_control_connection ? __crsql_control_timeout : nil
    raw = case transport.scheme
          when "tcp"
            seconds = limit.try(&.total_seconds)
            TCPSocket.new(hostname.not_nil!, transport.port, dns_timeout: seconds, connect_timeout: seconds)
          when "unix"
            socket = Socket.unix
            begin
              socket.connect(Socket::UNIXAddress.new(transport.path), timeout: limit)
            rescue error
              socket.close
              raise error
            end
            socket
          else
            raise ArgumentError.new("Unsupported MySQL transport")
          end
    @__crsql_transport = raw
    raw.read_timeout = limit
    raw.write_timeout = limit
    @socket = raw
    begin
      if crsql_control_connection
        __crsql_with_control_deadline { __crsql_authenticate(mysql_options, hostname, transport.scheme == "unix") }
      else
        __crsql_authenticate(mysql_options, hostname, transport.scheme == "unix")
      end
    rescue error
      @__crsql_transport.try(&.close)
      raise error
    end
  end

  private def __crsql_authenticate(mysql_options, hostname, secure)
    nonce, plugin, capabilities, version, connection_id = read_packet do |packet|
      protocol = packet.read_byte!
      handle_err_packet(packet) if protocol == 255
      raise PacketError.new("Unsupported MySQL handshake wire_version") unless protocol == 10
      wire_version = packet.read_string
      wire_id = packet.read_bytes(UInt32, IO::ByteFormat::LittleEndian)
      wire_nonce = Bytes.new(20)
      packet.read_fully(wire_nonce[0, 8])
      packet.read_byte!
      lower = packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_u32
      packet.read_byte! # server charset; use the explicitly configured charset below
      packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian)
      upper = packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_u32
      length = packet.read_byte!.to_i
      packet.skip(10)
      tail = Bytes.new(Math.max(13, length - 8))
      packet.read_fully(tail)
      wire_nonce[8, 12].copy_from(tail[0, 12])
      wire_capabilities = lower | (upper << 16)
      wire_plugin = wire_capabilities.bits_set?(0x0008_0000_u32) ? packet.read_string : "mysql_native_password"
      {wire_nonce, wire_plugin, wire_capabilities, wire_version, wire_id}
    end
    @server_version = version
    @__crsql_connection_id = connection_id
    flags = 0x0008_a205_u32 & capabilities
    unless flags.bits_set?(0x0008_0200_u32)
      raise PacketError.new("MySQL server must support protocol 4.1 and plugin authentication")
    end
    flags |= 0x0000_0008_u32 if mysql_options.initial_catalog
    charset = Collations.id_for_collation(mysql_options.charset).to_u8
    if charset == 0
      raise ArgumentError.new("encoding must be a supported MySQL collation name, such as utf8mb4_unicode_ci; got #{mysql_options.charset.inspect}")
    end
    ssl = mysql_options.ssl_options
    encrypted = ssl.mode != SSLMode::Disabled && !(secure && ssl.mode == SSLMode::Preferred)
    sequence = 1
    if encrypted
      raise PacketError.new("MySQL server does not support encrypted connections") unless capabilities.bits_set?(0x0800_u32)
      flags |= 0x0800_u32
      write_packet(sequence) { |packet| __crsql_auth_header(packet, flags, charset) }
      verification_hostname = ssl.mode == SSLMode::VerifyCA ? nil : hostname
      if ssl.mode == SSLMode::VerifyIdentity && verification_hostname.nil?
        raise ArgumentError.new("verify_identity requires a MySQL hostname")
      end
      @socket = OpenSSL::SSL::Socket::Client.new(@socket, context: ssl.build_context, sync_close: true, hostname: verification_hostname)
      secure = true
      sequence += 1
    end
    password = mysql_options.password || ""
    response = __crsql_auth_response(plugin, password, nonce)
    write_packet(sequence) do |packet|
      __crsql_auth_header(packet, flags, charset)
      packet << (mysql_options.username || "")
      packet.write_byte(0_u8)
      packet.write_byte(response.size.to_u8)
      packet.write(response)
      if database = mysql_options.initial_catalog
        packet << database
        packet.write_byte(0_u8)
      end
      packet << plugin
      packet.write_byte(0_u8)
    end
    __crsql_finish_auth(plugin, password, nonce, secure)
    # The driver interprets binary calendar fields as UTC. TIMESTAMP must use
    # the same session zone or the server silently shifts the stored instant.
    unprepared.exec("SET SESSION time_zone = '+00:00'")
  end

  private def __crsql_auth_header(packet, flags, charset)
    packet.write_bytes(flags, IO::ByteFormat::LittleEndian)
    packet.write_bytes(__crsql_max_packet_size.to_u32, IO::ByteFormat::LittleEndian)
    packet.write_byte(charset)
    23.times { packet.write_byte(0_u8) }
  end

  private def __crsql_auth_response(plugin, password, nonce) : Bytes
    unless {"mysql_native_password", "caching_sha2_password"}.includes?(plugin)
      raise PacketError.new("Unsupported MySQL authentication plugin #{plugin.inspect}")
    end
    return Bytes.empty if password.empty?
    if plugin == "caching_sha2_password"
      first = Digest::SHA256.digest(password)
      last = Digest::SHA256.digest(Digest::SHA256.digest(first) + nonce)
    else
      first = Digest::SHA1.digest(password)
      last = Digest::SHA1.digest(nonce + Digest::SHA1.digest(first))
    end
    Bytes.new(first.size) { |index| first[index] ^ last[index] }
  end

  private def __crsql_finish_auth(plugin, password, nonce, secure)
    8.times do
      read_packet do |packet|
        status = packet.read_byte!
        case status
        when 0
          return
        when 255
          handle_err_packet(packet)
        when 254
          plugin = packet.read_string
          challenge = Bytes.new(packet.__crsql_remaining)
          packet.read_fully(challenge)
          raise PacketError.new("Invalid MySQL authentication challenge") if challenge.size < 20
          nonce = challenge[0, 20]
          response = __crsql_auth_response(plugin, password, nonce)
          write_packet(packet.__crsql_sequence.to_i + 1) { |reply| reply.write(response) }
        when 1
          raise PacketError.new("Unexpected MySQL authentication continuation") unless plugin == "caching_sha2_password"
          case packet.read_byte!
          when 3 # Cached proof accepted; read the subsequent OK packet.
          when 4
            unless secure
              raise PacketError.new("caching_sha2_password full authentication requires an encrypted or Unix-socket connection")
            end
            write_packet(packet.__crsql_sequence.to_i + 1) do |reply|
              reply << password
              reply.write_byte(0_u8)
            end
          else
            raise PacketError.new("Unsupported MySQL authentication continuation")
          end
        else
          raise PacketError.new("Unexpected MySQL authentication response")
        end
      end
    end
    raise PacketError.new("Too many MySQL authentication exchanges")
  end
end

class MySql::Driver::ConnectionBuilder
  def initialize(@options : DB::Connection::Options, @mysql_options : MySql::Connection::Options, @__crsql_control_timeout : Time::Span = 5.seconds, @__crsql_statement_cache_size : Int32 = 128, @__crsql_max_packet_size : Int32 = 64 * 1024 * 1024)
  end

  def build : DB::Connection
    MySql::Connection.new(@options, @mysql_options, crsql_auth: true, crsql_control_timeout: @__crsql_control_timeout, crsql_statement_cache_size: @__crsql_statement_cache_size, crsql_max_packet_size: @__crsql_max_packet_size)
  end
end

class MySql::Driver
  def connection_builder(uri : URI) : DB::ConnectionBuilder
    params = HTTP::Params.parse(uri.query || "")
    seconds = params.fetch("crsql_control_timeout", "5").to_f64?
    unless seconds && seconds.finite? && 0 < seconds <= 3600
      raise ArgumentError.new("crsql_control_timeout must be greater than zero and at most 3600 seconds")
    end
    size = params.fetch("crsql_statement_cache_size", "128").to_i?
    unless size && 0 <= size <= 65535
      raise ArgumentError.new("crsql_statement_cache_size must be between 0 and 65535")
    end
    packet_size = params.fetch("crsql_max_packet_size", "67108864").to_i?
    unless packet_size && 1024 <= packet_size <= 1_073_741_824
      raise ArgumentError.new("crsql_max_packet_size must be between 1024 and 1073741824 bytes")
    end
    ConnectionBuilder.new(connection_options(params), MySql::Connection::Options.from_uri(uri), seconds.seconds, size, packet_size)
  end
end
