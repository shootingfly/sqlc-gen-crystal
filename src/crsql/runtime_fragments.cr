module CrSQL
  # Select the source and the constants it reserves together.
  private class RuntimeFragments
    getter driver : String
    getter type_names = Set{"Array", "Enum", "Nil", "Object", "DB", "PG", "JSON", "UUID"}
    getter driver_preamble = [] of String
    getter extensions = [] of String
    getter module_preamble = [] of String
    getter module_types = [] of String
    getter query_preamble = [] of String
    getter errors : String

    def initialize(engine : String, mapper : TypeMapper, *, uses_copy : Bool, uses_batch : Bool)
      @type_names.concat(TypeMapper::TYPES.values.map { |name| name.split("::").first })
      @type_names << "Enumerable" if uses_batch
      add(@module_preamble, RuntimeQueries::OBSERVATION, RuntimeQueries::TYPE_NAMES)

      case engine
      when "mysql"
        @driver = "mysql"
        @errors = RuntimeErrors::MYSQL
        @type_names.concat(RuntimeErrors::MYSQL_TYPE_NAMES)
        select_mysql(mapper)
      when "sqlite"
        @driver = "sqlite3"
        @errors = RuntimeErrors::SQLITE
        @type_names.concat(RuntimeErrors::SQLITE_TYPE_NAMES)
        @driver_preamble.concat({RuntimeControl::SQLITE_STATEMENTS, "\n", RuntimeControl::SQLITE_DRIVER, "\n"})
        add(@module_preamble, RuntimeControl::COMMON, RuntimeControl::TYPE_NAMES)
        add(@module_preamble, RuntimeControl::SQLITE_STATE, RuntimeControl::SQLITE_TYPE_NAMES)
        add(@module_preamble, RuntimeTypes::SQLITE_PRECISE_TIME, RuntimeTypes::SQLITE_PRECISE_TIME_TYPE_NAMES) if mapper.uses_precise_time
        add(@query_preamble, RuntimeQueries::SQLITE_SETUP, RuntimeQueries::SQLITE_SETUP_TYPE_NAMES)
      else
        @driver = "pg"
        @errors = RuntimeErrors::POSTGRESQL
        @type_names.concat(RuntimeErrors::POSTGRESQL_TYPE_NAMES)
        add(@query_preamble, RuntimeQueries::SETUP, RuntimeQueries::POSTGRESQL_SETUP_TYPE_NAMES)
      end

      add(@module_types, RuntimeTypes::TIME, %w(IO)) if mapper.uses_time
      add(@query_preamble, RuntimeQueries::CONVERTERS) if mapper.uses_converters || !mapper.enums.used.empty?
      add(@query_preamble, RuntimePostgreSQL::ENUM_ARRAY_QUERIES, %w(IO)) if mapper.uses_enum_arrays
      if mapper.uses_arrays
        add(@extensions, RuntimePostgreSQL::ARRAY_RESULT)
        add(@query_preamble, RuntimePostgreSQL::ARRAY_QUERIES, RuntimePostgreSQL::ARRAY_TYPE_NAMES)
        add(@query_preamble, RuntimePostgreSQL::TIME_ARRAY_QUERIES) if mapper.uses_time
      end
      if mapper.uses_array_bind
        add(@query_preamble, RuntimePostgreSQL::ARRAY_BIND_QUERIES)
        add(@query_preamble, RuntimePostgreSQL::TIME_ARRAY_BIND_QUERIES) if mapper.uses_time
      end
      if uses_copy
        @extensions.unshift(RuntimePostgreSQL::COPY_RESULT)
        add(@query_preamble, RuntimePostgreSQL::COPY_QUERIES, %w(Enumerable IO))
      end
    end

    private def select_mysql(mapper)
      @type_names.concat(TypeMapper::MYSQL_TYPES.values.map { |name| name.split("::").first })
      @type_names.concat(TypeMapper::MYSQL_UNSIGNED_TYPES.values)
      @driver_preamble.concat({
        RuntimeMySQL::AUTH, "\n", RuntimeMySQL::TYPES, "\n", RuntimeMySQL::TIME, "\n",
        RuntimeMySQL::STATEMENTS, "\n", RuntimeMySQL::PACKETS, "\n",
      })
      add(@module_preamble, RuntimeControl::COMMON, RuntimeControl::TYPE_NAMES)
      add(@module_preamble, RuntimeControl::MYSQL_QUERY, RuntimeControl::MYSQL_TYPE_NAMES)
      if mapper.uses_json
        add(@driver_preamble, "require \"json\"\n")
        add(@module_preamble, RuntimeMySQL::JSON_CONVERTER, RuntimeMySQL::JSON_TYPE_NAMES)
      end
      if mapper.uses_precise_decimal
        add(@driver_preamble, "require \"big\"\n")
        add(@module_preamble, RuntimeMySQL::DECIMAL_CONVERTER, RuntimeMySQL::DECIMAL_TYPE_NAMES)
      end
      @driver_preamble.concat({RuntimeControl::MYSQL_DRIVER, "\n"})
      add(@query_preamble, RuntimeQueries::MYSQL_SETUP, RuntimeQueries::SETUP_TYPE_NAMES)
    end

    private def add(section : Array(String), source : String, type_names : Array(String)? = nil)
      section << source
      @type_names.concat(type_names) if type_names
    end
  end
end
