# SQLite

[简体中文](zh-CN/sqlite.md) · [Documentation](../README.md)

Initialize with `crsql init --engine sqlite` and use `crystal-sqlite3` 0.24.0 for the tested configuration. The linked SQLite library matters more than the version reported by a separate SQLite executable. The release checks cover 3.35.0, the first version with `RETURNING`. Strict tables need 3.37.0 or later. See [SQLite returning clauses](https://www.sqlite.org/lang_returning.html) and [strict tables](https://www.sqlite.org/stricttables.html).

## Files and concurrent access

A file database might use the following connection value. Choose the wait time and pool size for your workload.

```text
sqlite3:./app.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal&max_pool_size=2
```

`foreign_keys` applies per connection. `busy_timeout` is in milliseconds and controls time spent waiting for locks. Write-ahead logging allows readers to overlap a writer, with at most one writer. A private `:memory:` database belongs to its connection. Use a single-connection pool in tests that need one private in-memory database. See [SQLite isolation](https://www.sqlite.org/isolation.html).

```crystal
queries.transaction(mode: :immediate) do |tx|
  tx.create_author(name: "Ada", bio: nil)
end
```

`:immediate` competes for the writer lock before entering the block. `:deferred` is the default. `:exclusive` also blocks readers in rollback journal mode. The mode applies to the root transaction. Nested blocks use savepoints without a mode. See [SQLite transaction modes](https://www.sqlite.org/lang_transaction.html#deferred_immediate_and_exclusive_transactions).

## Types and storage

| Declaration or feature | Behavior |
| --- | --- |
| Integer, real, text, binary, boolean | `Int64`, `Float64`, `String`, `Bytes`, and `Bool` respectively for the corresponding supported declarations. The reader checks the actual stored value. |
| Date | `String`. |
| Date-time and timestamp | `Time` using the format the driver expects. `sqlite_time_precision: nanoseconds` opts into nine fractional digits. Normalize existing text if comparisons rely on a consistent format. |
| `NUMERIC` or `DECIMAL` | Use an explicit cast or an override for the intended storage type. |
| `ANY` on a strict table | Opt into `SQLite3::DynamicValue` with `crystal_type` and `db_read_type` set to that type. Ordinary tables can coerce numeric-looking text. |
| Document functions | Use casts to control extraction result types and allow for null paths. Requires native library support. |
| Generated columns and `WITHOUT ROWID` | Read generated values and bind only their base columns. For tables without row numbers, return the actual key explicitly. |

`:execlastid` reads the last inserted row number, which can still refer to an earlier insert after a conflict is ignored. Use an appropriate `RETURNING` query to distinguish inserted, updated, and ignored rows. On multirow writes, stopping iteration does not undo changes already performed. See [SQLite returning clauses](https://www.sqlite.org/lang_returning.html).

## Statement lifetime

A prepared statement with an open result cannot be executed again until that result is closed, including through another generated module sharing the same cached statement. Other statements can run on the same connection. With `prepared_statements_cache=false`, generated queries close underlying statements after execution or result cleanup. Manually held statement handles should be closed by the caller. See [the active-result tests](../spec/sqlite/active_results_spec.cr).

## Timeout, cancellation, and recovery

Timeout and cancellation use a connection progress callback. They cannot interrupt all code paths, including lock waits or long-running user functions. Use an independent operating-system thread or execution context to cancel a long native query. Configure lock waits with `busy_timeout` separately. Avoid installing an application progress callback on a connection while crsql is using the slot. An interrupted write can invalidate the whole transaction. Leave that transaction before starting another. See [SQLite progress callbacks](https://www.sqlite.org/c3ref/progress_handler.html).

| `SQLite3::Exception#extended_code` | What to do |
| --- | --- |
| `5` | Lock contention. Bound how long the request can wait, then retry only at an appropriate transaction boundary. |
| `517` | An old read snapshot cannot become a write transaction. End it and rerun the whole read, compute, and write sequence on a new snapshot. |
| `1299` or `2067` | A required value is missing or a uniqueness rule was violated. Handle the input or business conflict. |

A failed commit in crsql's block transaction is followed by rollback or connection disposal. Manually owned driver transactions retain their driver behavior. See [SQLite error codes](https://www.sqlite.org/rescode.html) and the [commit recovery tests](../spec/sqlite/commit_recovery_spec.cr).
