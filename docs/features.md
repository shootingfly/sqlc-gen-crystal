# Database feature checklist

[简体中文](zh-CN/features.md) · [Documentation](../README.md)

This checklist describes crsql 0.1.0. Use the [release verification record](release-verification.md) to choose a tested database and driver combination.

✅ Tested support · ⚠️ Limited or opt-in support · 🔎 Generates code, integration coverage pending · ⬜ No generated support · — Not applicable

## Queries and generation

| Feature | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| Initialize, generate, format, and verify generated files | ✅ | ✅ | ✅ |
| Strict and optional single-row queries, both checking for multiple rows | ✅ | ✅ | ✅ |
| Multiple rows as an array or through an iteration block | ✅ | ✅ | ✅ |
| Execute a statement, return affected rows, or return the driver result | ✅ | ✅ | ✅ |
| Named, nullable, and dynamic list parameters | ✅ Native array binding also available | ✅ | ✅ |
| Parameter records, table record reuse, field and type renaming | ✅ | ✅ | ✅ |
| Type overrides and custom converters | ✅ | ✅ | ✅ |
| Query documentation and source file names from sqlc | ✅ | ✅ | ✅ |
| Schema comments | ⚠️ Tables, columns, and enum types where sqlc provides metadata | ⚠️ Table and column metadata | — Use query documentation |
| Joins, aggregates, conditional expressions, and document extraction | ⚠️ Review inferred types and nullability | ⚠️ Explicit casts or nullability overrides may be needed | ⚠️ Explicit casts or nullability overrides may be needed |
| Views, window functions, and recursive queries | ⚠️ Window functions tested. Dedicated view and recursion tests pending. | ⚠️ Tested. Views may need casts. | ⚠️ Tested. Expressions may need casts. |
| Nested records with `sqlc.embed` | ⚠️ Tested with outer joins and self joins. Embedded records are conservatively optional. | 🔎 Simple query generation confirmed | 🔎 Simple query generation confirmed |
| `:batchone`, `:batchmany`, and `:batchexec` | ⚠️ Sequential execution | 🔎 Generation path present | 🔎 Generation path present |
| Native `:copyfrom` bulk import | ⚠️ Direct-parameter insert templates | — PostgreSQL annotation | — PostgreSQL annotation |
| Insert number | ✅ `INSERT ... RETURNING` | ✅ `:execlastid` with an unsigned opt-in | ⚠️ `:execlastid` returns the last inserted row number. Prefer `RETURNING` to distinguish conflicts. |
| Conflict writes | ✅ `ON CONFLICT` and `RETURNING` | ✅ Upsert and ignore with engine-specific affected-row counts | ✅ Update or ignore conflicts with `RETURNING` |

Use [Queries](queries.md) for the Crystal interface. For sqlc syntax, see the [1.31.1 annotation reference](https://docs.sqlc.dev/en/v1.31.1/reference/query-annotations.html), [macros](https://docs.sqlc.dev/en/v1.31.1/reference/macros.html), and [configuration](https://docs.sqlc.dev/en/v1.31.1/reference/config.html). Those examples document upstream behavior, including Go-specific interfaces.

## Transactions and execution

| Feature | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| Pools, explicit connections, and caller-owned transactions | ✅ | ✅ | ✅ |
| Block transactions, rollback, and nested savepoints | ✅ | ✅ | ✅ |
| Root transaction mode options on generated queries | ⬜ Caller can supply a transaction | ⬜ Caller can supply a transaction | ✅ Deferred, immediate, and exclusive |
| Authentication and verified encryption | ⚠️ Driver behavior | ✅ Full and cached authentication, certificate chain and hostname verification | — Local file access |
| Per-statement timeout | ⚠️ Server statement timeout | ⚠️ Positive limit only for qualifying read-only queries | ⚠️ Progress callback, with separate lock waits |
| Active cancellation | ⬜ | ⚠️ Additional connection to the same server | ⚠️ Progress callback, independent execution context for long native queries |
| Observer with query name, duration, and original exception | ✅ | ✅ | ✅ |
| Result cleanup after early exit or exceptions | ✅ | ✅ | ✅ |
| Prepared statement lifetime | ⚠️ Driver behavior | ✅ Bounded cache and handle cleanup | ✅ Result lifetime and statement cleanup |
| Recovery after locks or transaction failure | ⚠️ Driver and server transaction semantics | ✅ Deadlocks and both lock-timeout rollback settings | ✅ Lock contention, stale snapshots, and commit failure |
| Automatic write or transaction retries | ⬜ Caller decides | ⬜ Generated calls do not replay | ⬜ Caller decides |
| Server cursor | ⬜ | ⬜ | — Local database |
| Automatic pagination | ⬜ | ⬜ | ⬜ |
| Network pipelining for batches | ⬜ | ⬜ | — Local database |
| End-to-end request or batch deadline | ⬜ | ⬜ | ⬜ |

See [the production guide](production.md) for deployment and recovery.

## Types

| Feature | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| Common scalar and nullable values | ✅ | ✅ Includes unsigned widths, bit fields, and year | ⚠️ Checks actual storage against the declared mapping |
| Exact decimal | ✅ `PG::Numeric` | ✅ `BigDecimal` or explicit decimal text | ⚠️ Choose a cast or storage-specific mapping |
| Document values | ✅ `json` and `jsonb` | ✅ Document null and database null remain distinct | ⚠️ Text and document functions in the linked library |
| Enums | ✅ Original labels preserved | ⚠️ `ENUM` and `SET` map to strings | — |
| Native arrays | ⚠️ Mapped elements, up to six dimensions, lower bound one | — | — |
| Calendar and time values | ✅ Includes date-less time-of-day types | ⚠️ Calendar mappings use a zero timezone offset. Zero dates need text overrides. | ⚠️ Driver format by default, nanoseconds opt-in |
| Spatial types | ⚠️ Explicit cast or mapping with a suitable decoder | ⚠️ Explicit mapping with separate analysis schema where needed | ⬜ No built-in spatial extension mapping |
| Large network packets | ⚠️ Driver and server limits | ✅ Packet splitting and configurable size limit | — Local database |
| SQLite strict tables, dynamic values, and tables without row numbers | — | — | ⚠️ Strict tables need 3.37+. Dynamic values are opt-in. |

See the engine-specific type and storage guides for [PostgreSQL](postgresql.md#types), [MySQL](mysql.md#types), and [SQLite](sqlite.md#types-and-storage).

## Open items

- [ ] PostgreSQL active query cancellation.
- [ ] Generated root transaction options for PostgreSQL and MySQL, such as isolation level.
- [ ] Server cursor interfaces for PostgreSQL and MySQL, automatic pagination, network pipelining, and end-to-end deadlines.
- [ ] More built-in mappings for PostgreSQL network, range, vector, and spatial types.
- [ ] Additional PostgreSQL import semantics for expressions, conflicts, and returned values.
- [ ] Integration coverage for MySQL and SQLite batch annotations and embedded results, including outer joins and self joins.
- [ ] Dedicated PostgreSQL view and recursive query tests.
- [ ] Better analyzer metadata for expression type and nullability, embedded aliases and join nullability, and direct MySQL spatial schema analysis.

These items describe current gaps and validation work. Migration execution, object state tracking, automatic association loading, and automatic retries remain application or tooling responsibilities.
