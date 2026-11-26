module CrSQL
  private class QueryOptions
    @nullable_columns : Hash(String, Array(Int32))
    @unsigned_insert_ids : Set(String)

    def initialize(request : Protocol::Request, options : Protocol::Options)
      unsigned = options.mysql_unsigned_insert_ids
      @unsigned_insert_ids = unsigned.to_set
      @nullable_columns = Hash(String, Array(Int32)).new(initial_capacity: options.nullable_results.size)
      unless unsigned.empty?
        raise Error.new("mysql_unsigned_insert_ids is only supported with MySQL") unless request.settings.engine == "mysql"
        raise Error.new("Duplicate mysql_unsigned_insert_ids query") unless @unsigned_insert_ids.size == unsigned.size
      end
      return if unsigned.empty? && options.nullable_results.empty?

      query_indexes = Hash(String, Int32).new(initial_capacity: request.queries.size)
      request.queries.each_with_index { |query, index| query_indexes[query.name] ||= index }
      unsigned.each do |name|
        raise Error.new("Unknown mysql_unsigned_insert_ids query #{name.inspect}") unless query_indexes.has_key?(name)
      end

      # Negative positions mark missing (-1) or ambiguous (-2) aliases.
      positions = {} of String => Int32
      options.nullable_results.each do |query_name, columns|
        query_index = query_indexes[query_name]? || raise Error.new("Unknown nullable_results query #{query_name.inspect}")
        next if columns.empty?

        positions.clear
        columns.each do |name|
          raise Error.new("Duplicate nullable_results column in #{query_name}") if positions.has_key?(name)
          positions[name] = -1
        end
        request.queries[query_index].columns.each_with_index do |column, index|
          if previous = positions[column.name]?
            positions[column.name] = previous == -1 ? index : -2
          end
        end
        @nullable_columns[query_name] = columns.map do |name|
          position = positions[name]
          if position < 0
            raise Error.new("nullable_results #{query_name}.#{name} must identify exactly one result column")
          end
          position
        end
      end
    end

    def apply_nullable(query : Protocol::Query) : Protocol::Query
      if positions = @nullable_columns[query.name]?
        columns = query.columns.dup
        positions.each do |position|
          column = columns[position]
          column.not_null = false
          columns[position] = column
        end
        query.columns = columns
      end
      query
    end

    def unsigned_insert_id?(name : String) : Bool
      @unsigned_insert_ids.includes?(name)
    end
  end
end
