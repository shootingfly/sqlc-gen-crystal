---
description: Tell a duplicate from a deadlock, decide what to retry, and know what to do when a write's result is unknown.
---

# Error Handling

Most mistakes fail when you compile. What's left are the things only the database can find.

## No row

```crystal
store.get_author(id: 999)    # raises DB::NoResultsError
store.get_author?(id: 999)   # nil
```

If a missing row is something you expect, use the `?` method and skip the `rescue`.

## Duplicates

Don't check first and insert afterwards: another request can get in between. Insert, and handle the conflict:

```crystal
begin
  store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
rescue error
  raise error unless Library::Store.unique_violation?(error)
  puts "That address is taken"
end
```

Or let SQL deal with it, with [`ON CONFLICT`](/guide/recipes#insert-or-update).

## What was it?

Your module can classify a database error. It looks at the error code, not the message, and also at the errors that caused it, so wrapped errors work too:

| | MySQL | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `unique_violation?(error)` | `1062`, `1586` | `23505` | `2067`, `1555` |
| `deadlock?(error)` | `1213` | `40P01` | Never |
| `lock_timeout?(error)` | `1205` | `55P03` | `SQLITE_BUSY`, `SQLITE_LOCKED` |

For anything else, ask the driver:

```crystal
rescue error : PQ::PQError
  error.field_message(:code)     # PostgreSQL, such as "23503"
```

| Driver | Error | Code |
| --- | --- | --- |
| PostgreSQL | `PQ::PQError` | `error.field_message(:code)`, a `String?` |
| MySQL | `MySql::Connection::PacketError` | `error.code`, an `Int32?` |
| SQLite | `SQLite3::Exception` | `error.extended_code`, an `Int32` |

## Retry a deadlock

When two transactions wait for each other, the database cancels one of them entirely. Run it again from the start:

```crystal
def with_retry(store, attempts = 3, &)
  attempts.times do |attempt|
    begin
      return store.transaction { |tx| yield tx }
    rescue error
      raise error if attempt == attempts - 1 || !Library::Store.deadlock?(error)
      sleep (20 * 2 ** attempt).milliseconds
    end
  end
end

with_retry(store) do |tx|
  tx.rename_author(id: 1, name: "Ada")
  tx.rename_author(id: 2, name: "Grace")
end
```

Read inside the block anything the writes depend on, since it may have changed. crsql never retries by itself.

## The connection dropped

If the connection breaks during a write or a commit, you can't know whether it was saved. Repeating it may do it twice.

Give the operation a key of its own with a unique index, such as a payment id. Then look it up before trying again, or repeat the insert and treat a duplicate as success. A [timeout](/guide/timeouts) leaves you with the same doubt.
