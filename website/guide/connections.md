---
description: Open a store for a script, or share one connection pool across a long-running app.
---

# Connections

The generated module has two parts to know: `Store.open`, which opens a database for a block, and `Store::Queries`, the object with your methods.

## In a script

```crystal
Library::Store.open(ENV["DATABASE_URL"]) do |store|
  store.list_authors
end
```

The pool closes when the block ends.

## In a server

Create one pool when the app starts, and share it:

```crystal
db = DB.open(ENV["DATABASE_URL"])
store = Library::Store::Queries.new(db)

at_exit { db.close }
```

A store on a pool is safe to use from many fibers. Each call takes a connection and gives it back. [Runcobo](https://runcobo.github.io/runcobo/guide/database) sets this up for you.

## Connection URLs

| | |
| --- | --- |
| PostgreSQL | `postgres://app:password@localhost/library` |
| MySQL | `mysql://app:password@localhost/library?encoding=utf8mb4_unicode_ci` |
| SQLite | `sqlite3:./library.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal` |

Pool settings go in the same URL:

| Setting | Default | |
| --- | --- | --- |
| `initial_pool_size` | `1` | Connections opened at the start |
| `max_pool_size` | `0`, no limit | The most connections at once |
| `max_idle_pool_size` | `1` | Connections kept open while idle |
| `checkout_timeout` | `5.0` | Seconds to wait for a free connection |

Set `max_pool_size` in production, and raise `max_idle_pool_size` along with it. Otherwise a busy app opens and closes connections all the time. Add up the pools of every process: the total has to stay below what the database allows.

## On one connection

`Queries.new` also takes a single `DB::Connection` or a `DB::Transaction`:

```crystal
db.using_connection do |connection|
  store = Library::Store::Queries.new(connection)
  store.list_authors
end
```

A store made from a transaction is only valid until that transaction ends.

## Several databases

Give each its own entry in `sqlc.yaml`, with its own `out` and `module`. You get one module for each, such as `Library::Store` and `Library::Analytics`, and they can run side by side. [Example](/reference/configuration#several-databases).
