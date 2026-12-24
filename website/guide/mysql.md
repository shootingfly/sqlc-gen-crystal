---
description: Set up crsql with MySQL — character sets, sign-in, types, large ids, deadlocks and connection settings.
---

# MySQL

The queries look like any others, with three differences: there's no `RETURNING`, [a repeated name is a second argument](/guide/parameters#mysql), and the character set needs care.

## Start a project

```yaml [shard.yml]
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: ~> 0.18.0
```

```sh
bin/crsql init --engine mysql --module Library::Store
bin/crsql generate
```

Create the database with the collation your connections will use, and load the schema as `utf8mb4`:

```sh
mysql -e "CREATE DATABASE library CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
mysql --default-character-set=utf8mb4 library < db/schema.sql
export DATABASE_URL="mysql://app:password@localhost/library?encoding=utf8mb4_unicode_ci"
```

The [Quick Start](/guide/quick-start#_4-call-it) program works as it is. Open the store with `ENV["DATABASE_URL"]`.

::: warning Illegal mix of collations
MySQL 8 creates databases as `utf8mb4_0900_ai_ci`, which the driver doesn't offer as an `encoding`. Queries that compare a column with text built from a parameter, such as `LIKE CONCAT('%', CAST(? AS CHAR), '%')`, then fail with this error. Give the database `utf8mb4_unicode_ci`, as above, or add `COLLATE utf8mb4_unicode_ci` to the comparison.
:::

## Sign-in and encryption

Over a network, encrypt the connection and check who's at the other end:

```text
mysql://app:password@db.example.com/library?encoding=utf8mb4_unicode_ci&ssl-mode=verify_identity&ssl-ca=/path/to/ca.pem
```

`verify_ca` checks the certificate, and `verify_identity` also checks the host name.

MySQL's default sign-in, `caching_sha2_password`, needs an encrypted connection or a Unix socket the first time an account connects. Without one, you'll see `full authentication requires an encrypted or Unix-socket connection`.

## Types

| MySQL | Crystal |
| --- | --- |
| `TINYINT`, `SMALLINT`, `INT`, `BIGINT` | `Int8`, `Int16`, `Int32`, `Int64` |
| The same, `UNSIGNED` | `UInt8`, `UInt16`, `UInt32`, `UInt64` |
| `BOOLEAN` | `Int8`, since MySQL stores a `TINYINT` |
| `FLOAT`, `DOUBLE` | `Float32`, `Float64` |
| `DECIMAL` | `BigDecimal`, exact |
| `CHAR`, `VARCHAR`, `TEXT`, `ENUM`, `SET` | `String` |
| `BINARY`, `VARBINARY`, `BLOB` | `Bytes` |
| `DATE`, `DATETIME`, `TIMESTAMP` | `Time`, to the microsecond |
| `TIME` | `Time::Span` |
| `JSON` | `JSON::Any` |
| `BIT`, `YEAR` | `UInt64`, `Int32` |

Expressions often need a cast: `CAST(SUM(id) AS SIGNED) AS total`. 

Connections are set to `+00:00`. If your code changes the session's time zone, queries with dates raise an error until you change it back.

### Dates as text

`0000-00-00` has no `Time`. If your data has such dates, or you want the calendar fields exactly as stored, read them as text:

```yaml [sqlc.yaml]
options:
  overrides:
    - db_type: date
      crystal_type: String
      db_read_type: String
```

Do the same for `datetime` and `timestamp` if you need to.

### Spatial columns

Map each one to `MySql::GeometryValue`, which keeps the bytes and the reference system. `wkb` and `srid` read them back:

```yaml [sqlc.yaml]
options:
  overrides:
    - column: places.shape
      crystal_type: MySql::GeometryValue
      db_read_type: Bytes
      converter: MySql::GeometryValue
```

sqlc 1.31.1 can't parse spatial columns in a schema. Give it a copy in which they're `BLOB`, and keep the real one for the database. The [example](https://github.com/shootingfly/sqlc-gen-crystal/tree/main/examples/mysql/spatial) has both.

## Ids beyond `Int64`

`:execlastid` returns an `Int64`. If a `BIGINT UNSIGNED` key can grow past that, name the query, and it returns a `UInt64`:

```yaml [sqlc.yaml]
options:
  mysql_unsigned_insert_ids: [CreateAuthor]
```

## Deadlocks and lock timeouts

- **A deadlock** (`1213`) rolls back the whole transaction. [Run it again](/guide/errors#retry-a-deadlock) from the start.
- **A lock timeout** (`1205`) rolls back only the statement, unless the server has `innodb_rollback_on_timeout` on. Then it's the whole transaction. Check before you decide what to retry.

After a lost connection, generated methods never repeat a query on their own.

## Connection settings

These go in the URL, next to the driver's own:

| Setting | Default | |
| --- | --- | --- |
| `crsql_statement_cache_size` | `128` | Prepared statements kept per connection. `0` keeps none |
| `crsql_max_packet_size` | 64 MiB | The largest message accepted, in bytes. The server's `max_allowed_packet` applies too |
| `crsql_control_timeout` | `5` | Seconds allowed for each step of a [cancellation](/guide/timeouts#cancel-from-another-fiber) |
