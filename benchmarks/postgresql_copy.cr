require "../examples/postgresql/generated/queries"

if url = ENV["DATABASE_URL"]?
  DB.open(url) do |db|
    db.using_connection do |connection|
      # The generated COPY names public.authors. Use a dedicated test database
      # and roll back each import after checking the server's row count.
      { {1, 1000, 24}, {10000, 10, 24}, {1000, 10, 2048} }.each do |(size, iterations, width)|
        rows = Array.new(size) { |index| Example::Store::CopyAuthorsParams.new("author #{index}", "x" * width) }
        connection.transaction do |transaction|
          queries = Example::Store::Queries.new(transaction)
          before = queries.count_authors.total
          raise "Incorrect warm-up row count" unless queries.copy_authors(rows.each) == size
          GC.collect
          allocated = GC.stats.total_bytes
          copied = 0_i64
          elapsed = Time.measure do
            iterations.times { copied += queries.copy_authors(rows.each) }
          end
          bytes = GC.stats.total_bytes - allocated
          unless copied == size.to_i64 * iterations && queries.count_authors.total == before + size + copied
            raise "Incorrect imported row count"
          end
          puts "PostgreSQL COPY #{iterations} x #{size} rows, #{width}-byte bio: #{elapsed.total_milliseconds.round(2)} ms, #{(bytes / 1024.0 / 1024).round(2)} MiB allocated"
          transaction.rollback
        end
      end
    end
  end
else
  puts "Set DATABASE_URL to a dedicated PostgreSQL test database for the bulk import benchmark."
end
