---
description: Set up crsql with PostgreSQL, and see how its types, arrays, enums and JSON map to Crystal.
---

# PostgreSQL

PostgreSQL has the most complete support, including enums, arrays and `COPY`. Most examples in this guide use it.

## Start a project

```yaml [shard.yml]
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0
```

```sh
bin/crsql init --engine postgresql --module Library::Store
bin/crsql generate

createdb library
psql library -v ON_ERROR_STOP=1 -f db/schema.sql
export DATABASE_URL=postgres://localhost/library
```

The [Quick Start](/guide/quick-start#_4-call-it) program works as it is. Open the store with `ENV["DATABASE_URL"]`.

## Types

| PostgreSQL | Crystal |
| --- | --- |
| `smallint`, `integer`, `bigint` | `Int16`, `Int32`, `Int64` |
| `real`, `double precision` | `Float32`, `Float64` |
| `numeric` | `PG::Numeric`, exact |
| `boolean` | `Bool` |
| `text`, `varchar`, `char(n)`, `xml` | `String` |
| `bytea` | `Bytes` |
| `date`, `timestamp`, `timestamptz` | `Time` |
| `time`, `timetz` | `TimeOfDay`, `TimeWithZone`, in your module |
| `interval` | `PG::Interval` |
| `uuid` | `UUID` |
| `json`, `jsonb` | `JSON::Any` |
| An enum | A Crystal enum in your module |
| An array | `Array(T?)`, up to six dimensions |

For any other type, such as `inet`, a range or a vector, cast it to `text` in the query or [map it yourself](/reference/types).

## Enums

```sql
CREATE TYPE book_status AS ENUM ('draft', 'published', 'out-of-print');
```

```crystal
Library::Store::BookStatus::OutOfPrint.to_db                # "out-of-print"
Library::Store::BookStatus.from_db("out-of-print")
```

Generate again after adding a label. A label the code doesn't know raises an error when it's read, so deploy the new code before you store the new value.

## Arrays

Elements are nilable, because PostgreSQL doesn't promise otherwise. Drop the `nil`s when you read:

```crystal
book = store.get_book(id: 1)
book.tags.compact              # Array(String)
```

You can pass a plain `Array(String)`. An array is read only if its lower bound is 1, which is the default.

## JSON

```sql
-- name: SetMetadata :execrows
UPDATE books SET metadata = sqlc.narg(metadata) WHERE id = sqlc.arg(id);
```

```crystal
store.set_metadata(id: 1, metadata: JSON.parse(%({"pages": 40})))
store.set_metadata(id: 1, metadata: nil)                 # NULL
store.set_metadata(id: 1, metadata: JSON::Any.new(nil))  # the JSON value null
```

## Times without a date

`time` and `timetz` get types of their own, so no date is made up for them:

```crystal
clock = Library::Store::TimeOfDay.new(13, 20, 30)
clock.to_db                                              # "13:20:30"
Library::Store::TimeWithZone.new(clock, 8 * 3600).to_db  # "13:20:30+08:00:00"
```

The offset is in seconds, east of UTC. Both exist only if your queries use them.

## Exact numbers

`PG::Numeric` is what the driver reads. `to_s` keeps every digit. To write one without building it by hand, pass text and cast it:

```sql
-- name: SetPrice :execrows
UPDATE books SET price = sqlc.arg(price)::text::numeric WHERE id = sqlc.arg(id);
```

```crystal
store.set_price(id: 1, price: "19.90")
```

If you use `numeric` often, map it to `BigDecimal` once: [Custom Types](/reference/types#read-a-column-as-your-own-type) has the code.
