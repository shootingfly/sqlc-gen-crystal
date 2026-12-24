---
description: Read and write a column as a type of your own with overrides and converters.
---

# Custom Types

An override changes the Crystal type of a column, or of a database type everywhere. If the driver can't produce that type itself, a converter does it.

## Read a column as your own type

Here every `numeric` becomes a `BigDecimal`. Write a converter with two methods:

```crystal [src/types.cr]
require "pg"
require "big"

module Library
  module PriceConverter
    def self.from_db(value : PG::Numeric) : BigDecimal
      BigDecimal.new(value.to_s)
    end

    def self.to_db(value : BigDecimal) : String
      value.to_s
    end
  end
end
```

`from_db` gets what the driver read. `to_db` returns something the driver can send. You don't handle `NULL`: neither is called for it.

Then point to it:

```yaml [sqlc.yaml]
options:
  module: Library::Store
  requires:
    - ../types                                # from src/db/queries.cr
  overrides:
    - db_type: pg_catalog.numeric
      crystal_type: ::BigDecimal
      converter: ::Library::PriceConverter
```

Generate, and prices are `BigDecimal`, in arguments and in results:

```crystal
store.set_price(id: 1, price: BigDecimal.new("19.90"))
store.get_book(id: 1).price   # BigDecimal?
```

Start the names with `::`, so they aren't looked up inside your store module.

## Choose what to override

| Key | |
| --- | --- |
| `column` | One column: `books.price`, or with its schema, `public.books.price`. `*` stands for any: `'*.*.id'` |
| `db_type` | Every column of a type, such as `pg_catalog.numeric` |
| `crystal_type` | The type you want, without `?` |
| `converter` | The module with `from_db` and `to_db`. Not needed if the driver reads the type by itself |
| `db_read_type` | What the driver reads. Needed for types crsql doesn't know |
| `nullable` | `true` or `false` to match only columns that can, or can't, be `NULL`. Both by default |
| `array` | `true` to match arrays of the type, as a whole |

Each rule has either a `column` or a `db_type`. A column rule wins over a type rule, and a more exact column over a wider one. Two rules that match equally well are an error.

A rule uses the names in your schema, so an alias in a query doesn't matter.

## Without a converter

Read a PostgreSQL enum as text, for one column only:

```yaml
overrides:
  - column: books.status
    crystal_type: String
```

This works because the driver can read an enum as a `String`. Changing `crystal_type` alone never converts a value.

## Types crsql doesn't know

For PostgreSQL's `inet`, ranges, `vector` and the like, the easiest way is a cast in the query:

```sql
-- name: ListVisits :many
SELECT id, address::text AS address FROM visits;
```

Test a converter with real values in both directions, including `NULL` and the largest you expect.
