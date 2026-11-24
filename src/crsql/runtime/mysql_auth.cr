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

  def __crsql_connection_id : UInt32
    @__crsql_connection_id
  end

  def __crsql_new_control_connection : MySql::Connection
    mysql_options = @__crsql_mysql_options || raise DB::Error.new("Cancellation requires a driver-created MySQL connection")
    MySql::Connection.new(@options, mysql_options, crsql_auth: true)
  end

  def __crsql_require_utc : Nil
    zone = query_one("SELECT @@session.time_zone", as: String)
    unless zone == "+00:00"
      raise DB::Error.new("MySQL temporal queries require session time_zone = '+00:00'; restore it before using generated queries")
    end
  end

  # Separate constructor so applications still use the driver's pooled connection
  # and statement classes, with the current authentication protocol.
  def initialize(options : DB::Connection::Options, mysql_options : Options, *, crsql_auth : Bool)
    super(options)
    @__crsql_mysql_options = mysql_options
    transport = mysql_options.transport
    hostname = transport.host
    @socket = case transport.scheme
              when "tcp"  then TCPSocket.new(hostname.not_nil!, transport.port)
              when "unix" then UNIXSocket.new(transport.path)
              else             raise ArgumentError.new("Unsupported MySQL transport")
              end
    begin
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
      ssl = mysql_options.ssl_options
      secure = transport.scheme == "unix"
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
    rescue error
      begin
        @socket.close
      rescue
      end
      raise error
    end
  end

  private def __crsql_auth_header(packet, flags, charset)
    packet.write_bytes(flags, IO::ByteFormat::LittleEndian)
    packet.write_bytes(0x0100_0000_u32, IO::ByteFormat::LittleEndian)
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
  def build : DB::Connection
    MySql::Connection.new(@options, @mysql_options, crsql_auth: true)
  end
end
