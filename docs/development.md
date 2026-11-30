# Development and verification

[简体中文](zh-CN/development.md) · [Documentation](../README.md)

Run the checks with the Crystal and sqlc versions in the [release verification matrix](release-verification.md). If either command is missing, see [tool setup](quickstart.md#tool-setup).

```sh
shards install --frozen
make check
```

`make check` builds the command, runs the unit and command tests, checks Crystal formatting, and verifies generated examples. After a generator change, run `make generate` and commit any resulting changes to the examples. Run the affected database integration suites for runtime changes.

## Integration tests

Use disposable test databases. The PostgreSQL and MySQL suites create or delete data and assume the repository's sample schema.

| Suite | Setup | Run |
| --- | --- | --- |
| PostgreSQL | Set `DATABASE_URL` to a dedicated database and load `examples/postgresql/schema.sql` using `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f examples/postgresql/schema.sql`. | `make integration` |
| MySQL | Set `MYSQL_DATABASE_URL` for a dedicated `crsql_test` database. Load `examples/mysql/schema.sql` with the MySQL client and `--default-character-set=utf8mb4`. Configure the server with the test certificates and set `MYSQL_TLS_DIR`. | `make integration-mysql` |
| SQLite | Install the native SQLite library. Fixtures use isolated memory databases and temporary files. | `make integration-sqlite` |

Generate disposable MySQL certificates with `sh spec/support/mysql_tls.sh /path/to/test-certs`. Load the generated server certificate, key, and authority in the test server. Authentication tests create and clean up test accounts and therefore need an appropriate administrative account. Lock-wait tests read `performance_schema.data_lock_waits` and `performance_schema.threads`. The repository workflow shows the exact container and database setup. See [Checks workflow](../.github/workflows/ci.yml).

The minimum SQLite check builds 3.35.0 with a verified source digest. Run `sh spec/support/sqlite_minimum.sh /path/to/test-library`, then point `LIBRARY_PATH` and either `LD_LIBRARY_PATH` on Linux or `DYLD_LIBRARY_PATH` on macOS at that directory. Confirm the loaded version before running the suite:

```sh
crystal eval 'require "sqlite3"; puts String.new(LibSQLite3.libversion)'
crystal spec spec/sqlite
```

Strict-table tests are skipped on versions below 3.37.0. The manual Checks workflow can test MySQL 8.4 or 9.3, both lock-wait rollback settings, and either locked or latest compatible driver dependencies.

## Repository examples

- PostgreSQL examples cover enum and array values, nested results, custom converters, import, and observation. [PostgreSQL examples](../examples/postgresql)
- MySQL examples include standard and alternate modules plus separate calendar and spatial schemas. [MySQL examples](../examples/mysql)
- SQLite examples include alternate modules and tables with modern features. [SQLite examples](../examples/sqlite)

Use `make benchmark` for generator measurements or `make benchmark-runtime` for runtime workloads. Compare results on the same machine with matching compiler, driver, and database settings. Full methodology and test database requirements are documented in [the benchmark guide in Chinese](zh-CN/development.md#生成器性能基准).


## Implementation structure

`Project` and `ProjectConfig` run sqlc, prepare configuration paths, and stage generated output for checks. The generator consumes the sqlc analysis response and emits code through type mapping, parameter binding, model emission, and query method emission. Runtime fragments are selected per engine and included only when needed.

Keep the plugin response on standard output and diagnostics on standard error. When adding or changing an engine mapping, exercise real driver reads and writes, including nullability, error paths, and resource cleanup. See the [source directory](../src/crsql) and [integration suites](#integration-tests).
