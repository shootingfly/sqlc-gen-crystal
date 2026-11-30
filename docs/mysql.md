# MySQL

[简体中文](zh-CN/mysql.md) · [Documentation](../README.md)

Use `utf8mb4` for schema imports and any tables and columns that store four-byte characters. Set the application connection encoding to `utf8mb4_unicode_ci`. See [MySQL connection character sets](https://dev.mysql.com/doc/refman/8.4/en/charset-connection.html).

## Start a project

In [quickstart step 1](quickstart.md#1-initialize), use `crsql init --engine mysql` and add this driver to `shard.yml`:

```yaml
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: 0.18.0
```

After `shards install` and `crsql generate`, load the starter schema into an empty development database. The example uses a server certificate whose hostname is `localhost`. Use your server hostname, account, database, and trusted certificate authority file.

```sh
mysql --protocol=tcp -h localhost -u app -p \
  --default-character-set=utf8mb4 \
  --ssl-mode=VERIFY_IDENTITY --ssl-ca=/path/to/ca.pem \
  crsql_dev < db/schema.sql
```

Set `DATABASE_URL` to your [MySQL connection value](#authentication-and-connections), then run the [quickstart Crystal example](quickstart.md#3-run-the-example) with `crystal run src/demo.cr`.

## Authentication and connections

For a network connection, use a trusted certificate authority and verify the server hostname. Example connection value:

```text
mysql://app:password@db.example.com/app?encoding=utf8mb4_unicode_ci&ssl-mode=verify_identity&ssl-ca=/path/to/ca.pem
```

`verify_ca` checks the certificate chain. `verify_identity` also checks the hostname. A first full `caching_sha2_password` authentication needs an encrypted connection or a local Unix socket. crsql supports cached authentication and legacy `mysql_native_password` when the server offers it. Generated code adapts the driver for the whole Crystal process, including direct `DB.open` connections created after loading it. See [MySQL authentication exchanges](https://dev.mysql.com/doc/dev/mysql-server/latest/page_caching_sha2_authentication_exchanges.html).

## Types

| Database types | Mapping and configuration |
| --- | --- |
| Integer widths, unsigned integers, `BIT`, and `YEAR` | Width-specific integer types, `UInt64` for bit patterns, and `Int32` for year. `BOOLEAN` commonly analyzes as `TINYINT` and maps to `Int8`. |
| `DECIMAL` and `NUMERIC` | `BigDecimal` by default, with exact text and explicitly lossy `Float64` overrides. The `big` standard library requires the native GNU Multiple Precision Arithmetic Library. |
| `JSON` (JavaScript Object Notation) | Document values and database nulls remain distinct. Override to `String` if you need the original document text. |
| `ENUM` and `SET` | `String`. |
| `DATE`, `DATETIME`, `TIMESTAMP`, and `TIME` | `Time` for calendar values and `Time::Span` for durations. Microseconds are supported. Use a text override for zero dates. |
| Spatial types | Explicit `MySql::GeometryValue` mapping with a compatible binary read type. Use a separate analysis schema where sqlc cannot parse spatial declarations. Keep the actual spatial schema for database setup. |

New connections are set to `+00:00`. Generated methods that read or bind native calendar values check the session timezone on the actual connection. If the application changes it, restore the session to `+00:00` before using those methods, or use a text mapping for local calendar values. Use [column overrides](configuration.md#type-overrides) to limit changes. See [calendar](../examples/mysql/calendar), [spatial](../examples/mysql/spatial), and [MySQL timezone behavior](https://dev.mysql.com/doc/refman/8.4/en/time-zone-support.html).

## Unsigned insert numbers

```yaml
options:
  mysql_unsigned_insert_ids: [CreateAuthor]
```

Use the original query name. For selected inserts, `:execlastid` returns `UInt64` and `:execresult` returns `MySql::UnsignedExecResult`. The default signed path can overflow after the database has executed the insert. Enable the option before running queries whose generated numbers can exceed `Int64::MAX`.

Affected rows reflect the server response. For `ON DUPLICATE KEY UPDATE`, a new row, changed row, and unchanged row commonly report 1, 2, and 0 respectively with the default client behavior. `INSERT IGNORE` may report zero rows. Do not use the insert number to infer the existing row's key after an ignored insert. See [MySQL conflict semantics](https://dev.mysql.com/doc/refman/8.4/en/insert-on-duplicate.html).

## Timeout and cancellation

`with_timeout` uses the server's `max_execution_time`. Positive values are only supported for qualifying read-only `SELECT` statements. It does not impose a lock-wait, network, or overall request deadline. `nil` inherits the setting and zero temporarily disables it. See [the server variable documentation](https://dev.mysql.com/doc/refman/8.4/en/server-system-variables.html#sysvar_max_execution_time).

For active cancellation, create an `App::Store::CancellationToken`, pass it to `with_cancellation(token)`, and call `token.cancel` from another fiber. Use a fresh token for a separate operation. The control connection uses the same credentials and must reach the same physical server as the query, including through a proxy. Allow capacity for that extra connection. If the control path fails during execution, crsql can discard the target connection. Exit any affected transaction. `crsql_control_timeout` is a per-stage limit for the control connection in seconds and defaults to five. It leaves the business connection timeout unchanged. See [MySQL query cancellation](https://dev.mysql.com/doc/refman/8.4/en/kill.html) and the [control-failure integration tests](../spec/mysql/control_failure_spec.cr).

## Handle deadlocks and disconnects

- Error 1213 means the server rolled back the transaction. Exit the entire transaction before restarting it.
- Error 1205 normally rolls back the statement. With `innodb_rollback_on_timeout` enabled, it rolls back the entire transaction. Check the deployed server configuration before choosing a recovery path.
- A connection loss may occur after the write commits. Generated MySQL methods do not replay queries. Reconcile by business identifier or an application idempotency key before retrying. Direct driver calls follow the driver's own policy.

See [MySQL transaction error handling](https://dev.mysql.com/doc/refman/8.4/en/innodb-error-handling.html) and [the production guide](production.md#recover-after-a-failed-write).

## Statements and large fields

The prepared statement cache defaults to 128 entries per physical connection. Set `crsql_statement_cache_size` in the connection value to adjust it, or to zero to disable it. `prepared_statements_cache=false` also disables caching. A result occupies its connection until it closes. Close a manually obtained uncached statement when finished.

The generated driver adaptation assembles split packets and defaults to a 64 MiB (mebibyte) logical packet limit. `crsql_max_packet_size` changes that client limit. The server's `max_allowed_packet`, column limits, and available memory still apply. See [MySQL packet limits](https://dev.mysql.com/doc/refman/8.4/en/packet-too-large.html).
