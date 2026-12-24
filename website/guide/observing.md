---
description: Log every query with its name, duration and error, or send the numbers to your metrics.
---

# Logging & Metrics

An observer is a block that runs after each call. It gets the query's name, how long it took, and the error if there was one:

```crystal
require "log"

observer = Library::Store::QueryObserver.new do |event|
  Log.info &.emit("query",
    name: event.query_name,
    ms: event.duration.total_milliseconds,
    error: event.error.try(&.class.name))
end

store = Library::Store::Queries.new(db, observer: observer)
store.get_author?(id: 1)
```

`Library::Store.open(url, observer: observer)` takes one too.

## The event

| | |
| --- | --- |
| `event.query_name` | The name from your SQL, such as `GetAuthor` |
| `event.duration` | A `Time::Span` |
| `event.success?` | Whether it finished without an error |
| `event.error` | The exception the caller gets, or `nil` |

The names make good metric labels: there's a fixed set of them, and they lead straight to the SQL.

## Only the slow ones

```crystal
slow = Library::Store::QueryObserver.new do |event|
  if event.duration > 200.milliseconds
    Log.warn { "#{event.query_name} took #{event.duration.total_milliseconds.round}ms" }
  end
end
```

## Good to know

- The duration covers everything the caller waits for: getting a connection, running the query and reading the rows. With the block form of `:many`, that includes your block. Compare it with the database's own numbers to see where time goes.
- A batch or an import is one event.
- `BEGIN` and `COMMIT` have no events of their own.
- The observer runs in the caller's fiber, so keep it short. If it raises, the query's result isn't affected.
- Log the error's class or code, not its message. Database messages can contain the values you sent.

`store.with_observer(nil)` returns a store without one.
