require "./generated/queries"

observer = Example::Store::QueryObserver.new do |event|
  Log.info &.emit("Query completed",
    query_name: event.query_name,
    duration_ms: event.duration.total_milliseconds,
    error_type: event.error.try(&.class.name))
end

Example::Store.open(ENV["DATABASE_URL"], observer: observer) do |queries|
  queries.get_author?(id: 1_i64)
end
