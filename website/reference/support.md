---
description: What works on PostgreSQL, MySQL and SQLite, what's limited, and the versions crsql is tested with.
---

# Feature Support

This page describes crsql 1.1.0. ✅ works and is tested · ⚠️ works with limits · 🔎 generates code, but has no database tests yet · — isn't available.

## Queries

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| `:one`, `:many`, `:exec`, `:execrows`, `:execresult` | ✅ | ✅ | ✅ |
| `:execlastid` | — use `RETURNING` | ✅ | ⚠️ prefer `RETURNING` |
| `RETURNING` | ✅ | — | ✅ |
| Insert or update | ✅ | ✅ | ✅ |
| Lists with `sqlc.slice` | ✅ | ✅ | ✅ |
| Arrays as one parameter | ✅ | — | — |
| Joins and aggregates | ⚠️ check nullability | ⚠️ some need casts | ⚠️ some need casts |
| `sqlc.embed` | ⚠️ always nilable | 🔎 | 🔎 |
| Batches | ⚠️ one at a time | 🔎 | 🔎 |
| `:copyfrom` | ⚠️ plain inserts only | — | — |

## Running them

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| Transactions and savepoints | ✅ | ✅ | ✅ |
| Transaction modes | — | — | ✅ |
| Timeouts | ✅ | ⚠️ reads only | ⚠️ not while waiting for a lock |
| Cancellation | — | ⚠️ needs a second connection | ⚠️ from another thread |
| Observers | ✅ | ✅ | ✅ |
| `unique_violation?`, `lock_timeout?` | ✅ | ✅ | ✅ |
| `deadlock?` | ✅ | ✅ | — SQLite has none |

## Types

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| Numbers, text, bytes, booleans | ✅ | ✅ | ✅ |
| Exact decimals | ✅ `PG::Numeric` | ✅ `BigDecimal` | ⚠️ choose a cast |
| Dates and times | ✅ | ⚠️ in UTC | ⚠️ `DATE` is text |
| JSON | ✅ `JSON::Any` | ✅ `JSON::Any` | ⚠️ as text |
| Enums | ✅ Crystal enums | ⚠️ `String` | — |
| Arrays | ⚠️ up to six dimensions | — | — |
| Spatial | ⚠️ with a converter | ⚠️ with an override | — |

## Not there yet

- Cancelling a query on PostgreSQL
- Isolation levels as an option for PostgreSQL and MySQL
- Server-side cursors, and sending a batch in one round trip
- One deadline for a whole request
- Built-in types for PostgreSQL networks, ranges and vectors

Migrations, associations and automatic retries are left to your app on purpose.

## Tested versions

| | |
| --- | --- |
| Crystal | 1.22.3 |
| sqlc | 1.31.1 |
| PostgreSQL | 16, with `crystal-pg` 0.31.0 |
| MySQL | 8.4 and 9.3, with `crystal-mysql` 0.18.0 |
| SQLite | 3.35.0 and newer, with `crystal-sqlite3` 0.24.0 |

To run the tests yourself, see [Contributing](/contributing). The [verification record for 1.0.0](https://github.com/shootingfly/sqlc-gen-crystal/blob/v1.0.0/docs/release-verification.md) has the details.
