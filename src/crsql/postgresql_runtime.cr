module CrSQL::RuntimePostgreSQL
  # Query fragments are authored at column zero and embedded inside Queries.
  private def self.inside_queries(source : String) : String
    String.build do |io|
      source.each_line(chomp: false) do |line|
        io << "    " unless line == "\n"
        io << line
      end
    end
  end

  ARRAY_TYPE_NAMES = %w(ArrayBuffer IO)

  # crystal-pg's public close discards the affected-row count.
  COPY_RESULT             = {{ read_file("#{__DIR__}/runtime/postgresql/copy_result.cr") }}
  ARRAY_RESULT            = {{ read_file("#{__DIR__}/runtime/postgresql/array_result.cr") }}
  COPY_QUERIES            = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/copy_queries.cr") }})
  ENUM_ARRAY_QUERIES      = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/enum_array_queries.cr") }})
  ARRAY_QUERIES           = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/array_queries.cr") }})
  TIME_ARRAY_QUERIES      = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/time_array_queries.cr") }})
  ARRAY_BIND_QUERIES      = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/array_bind_queries.cr") }})
  TIME_ARRAY_BIND_QUERIES = inside_queries({{ read_file("#{__DIR__}/runtime/postgresql/time_array_bind_queries.cr") }})
end
