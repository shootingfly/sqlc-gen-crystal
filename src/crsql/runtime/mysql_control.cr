class MySql::Connection::PacketError
  getter code : Int32?

  def initialize(message : String, @code : Int32? = nil)
    super(message)
  end
end

{% unless MySql.has_constant?(:CRSQLTransaction) %}
  module MySql::CRSQLTransactionGuard
    def begin_transaction : DB::Transaction
      raise DB::Error.new("MySQL transaction is closed") if closed?
      connection.as(MySql::Connection).__crsql_check_transaction
      already_nested = @nested_transaction
      begin
        super
      rescue error
        # crystal-db reserves the child before issuing SAVEPOINT.
        release_from_nested_transaction unless already_nested
        raise error
      end
    end

    def commit
      if connection.as(MySql::Connection).__crsql_aborted_transaction?
        rollback
        raise DB::Error.new("MySQL transaction was rolled back; start a new transaction")
      end
      super
    end
  end

  class MySql::CRSQLTransaction < DB::TopLevelTransaction
    include MySql::CRSQLTransactionGuard

    protected def create_save_point_transaction(parent : DB::Transaction, savepoint_name : String) : DB::SavePointTransaction
      MySql::CRSQLSavePointTransaction.new(parent, savepoint_name)
    end
  end

  class MySql::CRSQLSavePointTransaction < DB::SavePointTransaction
    include MySql::CRSQLTransactionGuard
  end
{% end %}

class MySql::Connection
  @__crsql_transaction_aborted : Bool = false
  @__crsql_rollback_on_timeout : Bool? = nil

  protected def create_transaction : DB::Transaction
    MySql::CRSQLTransaction.new(self)
  end

  def __crsql_aborted_transaction? : Bool
    @transaction && @__crsql_transaction_aborted
  end

  def __crsql_check_transaction : Nil
    if __crsql_aborted_transaction?
      raise DB::Error.new("MySQL transaction was rolled back; start a new transaction")
    end
  end

  def perform_begin_transaction
    # This server setting is startup-only. Read once per physical connection,
    # before BEGIN; querying while handling an error could mask that error or
    # conflict with the statement's still-active result set.
    if @__crsql_rollback_on_timeout.nil?
      @__crsql_rollback_on_timeout = unprepared.query_one("SELECT @@global.innodb_rollback_on_timeout", as: Int64) != 0
    end
    @__crsql_transaction_aborted = false
    unprepared.exec("BEGIN")
  rescue error
    # crystal-db marks the connection before policy lookup or BEGIN can fail.
    release_from_transaction
    raise error
  end

  def perform_create_savepoint(name)
    __crsql_check_transaction
    unprepared.exec("SAVEPOINT #{name}")
  end

  def perform_release_savepoint(name)
    __crsql_check_transaction
    unprepared.exec("RELEASE SAVEPOINT #{name}")
  end

  # A discarded transport cannot perform a rollback. Let crystal-db close the
  # logical transaction without replacing the original cancellation failure.
  def perform_rollback_transaction
    unprepared.exec("ROLLBACK") unless closed?
  end

  def perform_rollback_savepoint(name)
    unprepared.exec("ROLLBACK TO #{name}") unless closed? || __crsql_aborted_transaction?
  end

  def handle_err_packet(packet)
    code = packet.read_bytes(UInt16, IO::ByteFormat::LittleEndian).to_i32
    packet.skip(6)
    message = packet.read_string
    error = PacketError.new(message, code)
    if @transaction && (code == 1213 || (code == 1205 && @__crsql_rollback_on_timeout == true))
      @__crsql_transaction_aborted = true
    end
    if {1053, 1152, 1927, 2006, 2013}.includes?(code)
      raise DB::ConnectionLost.new(self, error)
    end
    raise error
  end
end

class MySql::ResultSet
  def move_next : Bool
    return false if @eof_reached
    @row_packet.try(&.discard)
    @row_packet = packet = @conn.build_read_packet
    @header = packet.read_byte!
    if @header == 0xfe_u8
      @eof_reached = true
      return false
    elsif @header == 0xff_u8
      @eof_reached = true
      @conn.handle_err_packet(packet)
    end
    @column_index = 0
    packet.read_fully(@null_bitmap_slice)
    true
  rescue error
    @eof_reached = true
    raise error
  end
end
