# PostgreSQL

[简体中文](zh-CN/postgresql.md) · [Documentation](../README.md)

Use `INSERT ... RETURNING` with `:one` to read the inserted row or its key.

[Setup](#start-a-project) · [Types](#types) · [Time and arrays](#time-of-day-and-arrays) · [Bulk import](#bulk-import) · [Timeouts](#timeouts)

## Start a project

In [quickstart step 1](quickstart.md#1-initialize), use `crsql init --engine postgresql` and add this driver to `shard.yml`:

```yaml
dependencies:
  pg:
    github: will/crystal-pg
    version: 0.31.0
```

After `shards install` and `crsql generate`, load the starter schema into an empty development database with `psql`. Export your database connection as `DATABASE_URL`, for example `postgres://localhost/crsql_dev`.

Save the [quickstart example](quickstart.md#3-run-the-example) as `src/demo.cr`.

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f db/schema.sql
crystal run src/demo.cr
```

For an existing application, see [how to add crsql](quickstart.md#add-crsql-to-an-existing-application).

## Types

| Database types | Generated values and limits |
| --- | --- |
| Integers, floating-point numbers, boolean, text, binary, and date and timestamp types | Native Crystal or driver types selected for the actual database type. |
| `numeric` | `PG::Numeric` preserves decimal precision. |
| `uuid` | Crystal `UUID` (Universally Unique Identifier). |
| `json` and `jsonb` | `JSON::Any` (JavaScript Object Notation) preserves the distinction between a database null and a document containing `null`. |
| `time` and `timetz` | Generated `TimeOfDay` and `TimeWithZone` values preserve the absence of a date. `timetz` also preserves the offset. |
| `interval`, `xml`, and `oid` | Supported scalar types. Object identifier arrays need an override or cast. |
| Database enums | Generated Crystal enums retain the original labels through `to_db` and `from_db`. Regenerate after changing labels. Unknown labels raise. |
| Arrays | Mapped elements support one to six dimensions with nullable leaves. A nonempty array must match the expected dimensions, with each lower bound equal to one. |

Use an explicit cast or compatible [type override](configuration.md#type-overrides) for unmapped types such as network addresses, ranges, and vectors. See [array behavior in PostgreSQL](https://www.postgresql.org/docs/16/arrays.html) and the [typed example queries](../examples/postgresql/typed_queries.sql).

### Time of day and arrays

The generated module includes `TimeOfDay` and `TimeWithZone` when used. Times preserve microseconds and allow exactly `24:00:00`. The offset in `TimeWithZone` is in seconds east of the reference meridian, with an absolute value below 16 hours. Dates and timestamps still use Crystal `Time`.

Arrays can contain document values, bytes, intervals, time-of-day values, and enums. Distinguish an empty array from a database null. Leaf elements can be null. For document arrays, a null element and a document containing `null` remain distinct. If you override an array type, convert the whole value and return elements that the driver can bind. See the [common type tests](../spec/integration/common_types_spec.cr).

## Bulk import

```sql
-- name: CopyAuthors :copyfrom
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
items = [
  App::Store::CopyAuthorsParams.new(name: "Ada", bio: nil),
  App::Store::CopyAuthorsParams.new(name: "Grace", bio: ""),
]
inserted = queries.copy_authors(items)
```

The method streams values using `COPY FROM STDIN`. It preserves the difference between null and an empty string, and returns the server's inserted-row count. If called on an existing transaction, pass the transaction object so the import can use its connection and savepoint. If enumeration, conversion, or import fails, crsql rolls back the import and propagates the error. Use ordinary inserts or [batch methods](queries.md#batches-and-bulk-import) if you need expressions, conflict handling, or returned rows. See [PostgreSQL bulk import](https://www.postgresql.org/docs/16/sql-copy.html).

## Timeouts

```crystal
timed = queries.with_timeout(500.milliseconds)
timed.get_author?(id: 1_i64)
```

crsql sets `statement_timeout` for the statement and restores the prior setting. With an existing transaction it uses a savepoint on that transaction's connection. Otherwise it opens a transaction for the call. The statement must be valid inside a transaction. Timeout handling adds database round trips.

Pass `nil` to inherit the session setting or zero to disable the timeout for that call. Positive durations round up to whole milliseconds. The timeout applies per batch item and to the entire import statement. Active cancellation and a deadline covering pool wait, transport, and callbacks are not available through this interface. PostgreSQL error `57014` can also come from another cancellation source. See [PostgreSQL statement timeout](https://www.postgresql.org/docs/16/runtime-config-client.html#GUC-STATEMENT-TIMEOUT) and the [timeout integration tests](../spec/integration/timeout_spec.cr).

## Query analysis

Check optional expressions, especially when directly returning a nullable parameter. If a generated result is too narrow, use a cast, an explicit alias, and [a nullability override](configuration.md#correct-result-nullability) as needed. Nested table results remain conservatively optional. See [embedded results](queries.md#embedded-results).
