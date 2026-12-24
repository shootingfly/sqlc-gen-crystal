---
description: Give a query a time limit, or cancel it from another fiber, and know what each database can and can't stop.
---

# Timeouts & Cancellation

A limit belongs to a store. `with_timeout` returns a new one, so a single call can have its own:

```crystal
store.with_timeout(2.seconds).list_authors
```

Or set it for everything:

```crystal
store = Library::Store::Queries.new(db, statement_timeout: 5.seconds)
```

`0.seconds` turns the limit off, and `nil` uses whatever the connection is set to. A limit applies to one statement, so in a batch each item starts afresh.

## What happens

```crystal
begin
  store.with_timeout(100.milliseconds).list_authors
rescue error : Library::Store::QueryTimeout   # MySQL and SQLite
  puts "Too slow"
end
```

| | How it's stopped | Error |
| --- | --- | --- |
| PostgreSQL | `statement_timeout`, on the server | `PQ::PQError`, code `57014` |
| MySQL | `max_execution_time`, on the server | `QueryTimeout` |
| SQLite | A callback during the query | `QueryTimeout` |

## What it doesn't cover

- **PostgreSQL:** the call runs in a transaction, or a savepoint if there's already one. That adds round trips, and the statement must be one that's allowed in a transaction.
- **MySQL:** only a `SELECT` that writes nothing can have a limit. With any other statement, it raises `ArgumentError`. Use `innodb_lock_wait_timeout` for locks.
- **SQLite:** waiting for a lock isn't included. Set `busy_timeout` in the [URL](/guide/connections#connection-urls).

None of them count the time spent waiting for a free connection, which is `checkout_timeout`, or the network.

## Cancel from another fiber

On MySQL and SQLite, a token stops a query that's already running:

```crystal
token = Library::Store::CancellationToken.new

spawn do
  sleep 200.milliseconds
  token.cancel
end

begin
  store.with_cancellation(token).list_authors
rescue Library::Store::QueryCancelled
  puts "Cancelled"
end
```

Use a new token for each operation. PostgreSQL has no cancellation yet, only timeouts.

On MySQL, cancelling opens a second connection to the same server and runs `KILL QUERY`. Leave room for it, and make sure a proxy doesn't send it to a different server.

On SQLite, a long query keeps its thread busy, so a fiber on the same thread can't run to cancel it. Cancel from another thread or execution context, or use a timeout.

## Afterwards

If you were in a transaction, leave it and start over. And don't take a timeout as proof that a write didn't happen: [check first](/guide/errors#the-connection-dropped).
