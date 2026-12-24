---
description: Set up crsql with SQLite — connection settings, types, locks, transaction modes and prepared statements.
---

# SQLite

SQLite needs no server, only the `libsqlite3` library, 3.35.0 or newer. That's the version your program links to, not the one the `sqlite3` command reports. `STRICT` tables need 3.37.0.

## Start a project

The [Quick Start](/guide/quick-start) does exactly this, step by step.

## The connection URL

```text
sqlite3:./library.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal&max_pool_size=2
```

| Setting | Why |
| --- | --- |
| `foreign_keys=on` | SQLite ignores foreign keys unless you ask |
| `busy_timeout=5000` | Wait up to five seconds for a lock, instead of failing at once |
| `journal_mode=wal` | Let others read while someone writes |

The path is relative to where the program runs. SQLite creates a missing file without a word, so "no such table" often means the wrong folder.

A `:memory:` database belongs to one connection. For tests, use `sqlite3::memory:?max_pool_size=1`.

## Types

| SQLite | Crystal |
| --- | --- |
| `INTEGER`, and any other integer type | `Int64` |
| `REAL`, `DOUBLE`, `FLOAT` | `Float64` |
| `TEXT`, `VARCHAR` | `String` |
| `BLOB` | `Bytes` |
| `BOOLEAN` | `Bool` |
| `DATETIME`, `TIMESTAMP` | `Time`, to the millisecond |
| `DATE` | `String` |

SQLite lets you store text in an integer column. crsql checks each value it reads and raises if it doesn't match the declared type.

- **`NUMERIC` and `DECIMAL`** have no default. Cast to `TEXT` or `INTEGER`, or [choose a type](/reference/types).
- **Finer times:** `sqlite_time_precision: nanoseconds` writes nine digits. Existing values keep their format, so convert them first if you compare or sort by that column.
- **`ANY`** in a `STRICT` table: set both `crystal_type` and `db_read_type` to `SQLite3::DynamicValue`.

Expressions often need a cast: `CAST(count(*) AS INTEGER) AS total`.

## Transactions

Only one connection can write at a time. A transaction that reads first and writes later can find that someone else got there, and fail. If you know you'll write, say so at the start:

```crystal
store.transaction(mode: :immediate) do |tx|
  tx.create_author(name: "Ada", bio: nil)
end
```

| Mode | |
| --- | --- |
| `:deferred` | The default. Locks when it first needs to |
| `:immediate` | Takes the write lock at once |
| `:exclusive` | Also keeps readers out, except in WAL mode |

Only the outermost transaction takes a mode.

## Locks and errors

| `error.extended_code` | What to do |
| --- | --- |
| `5` | Someone else holds the lock. Raise `busy_timeout`, or try again a limited number of times |
| `517` | The data you read is out of date. Start the whole transaction again, or use `:immediate` |
| `2067`, `1555` | A duplicate. `unique_violation?` covers both |
| `1299` | A required value is missing |

`Library::Store.lock_timeout?(error)` is true for `5` and `517`.

## Statements in use

One prepared statement can have only one open result. While you're in the block form of `ListAuthors`, you can't run `ListAuthors` again on the same connection. Other queries are fine.
