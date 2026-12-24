---
description: Build crsql from source, run its tests against real databases, measure it, and find your way around the code.
---

# Contributing

You need Crystal and sqlc in [the tested versions](/reference/support#tested-versions).

```sh
git clone https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
shards install --frozen
make check
```

`make check` builds the command, runs the unit and command tests, and checks the formatting and the generated examples. It needs no database.

After changing the generator, run `make generate` and commit what changes in `examples/`. After changing code that runs with a database, run the tests for that database too.

## Database tests

Use databases made for this. The tests create and delete data.

| | Prepare | Run |
| --- | --- | --- |
| PostgreSQL | Load the schema, set `DATABASE_URL` | `make integration` |
| MySQL | Load the schema, set `MYSQL_DATABASE_URL` and `MYSQL_TLS_DIR` | `make integration-mysql` |
| SQLite | Nothing | `make integration-sqlite` |

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f examples/postgresql/schema.sql
mysql --default-character-set=utf8mb4 crsql_test < examples/mysql/schema.sql
```

### MySQL certificates

The sign-in tests need a server with a test certificate. Make one, start the server with it, and point `MYSQL_TLS_DIR` at the folder:

```sh
sh spec/support/mysql_tls.sh /path/to/test-certs
```

These tests create accounts and remove them again, so they need an administrator. The lock tests read `performance_schema.data_lock_waits` and `performance_schema.threads`. The [Checks workflow](https://github.com/shootingfly/sqlc-gen-crystal/blob/main/.github/workflows/ci.yml) shows a complete setup.

### The oldest SQLite

crsql supports SQLite from 3.35.0. This builds that version from source:

```sh
sh spec/support/sqlite_minimum.sh /path/to/library
export LIBRARY_PATH=/path/to/library
export LD_LIBRARY_PATH=/path/to/library      # DYLD_LIBRARY_PATH on macOS
crystal eval 'require "sqlite3"; puts String.new(LibSQLite3.libversion)'
crystal spec spec/sqlite
```

Tests for `STRICT` tables are skipped below 3.37.0.

## In GitHub Actions

Pull requests run all of this with the locked dependencies and MySQL 8.4. Every Monday it runs again on `main` with the latest Crystal and the newest compatible drivers, to catch a release that breaks something. To try MySQL 9.3, the other lock-timeout setting or the newest compatible drivers, start the Checks workflow by hand.

## Benchmarks

```sh
make benchmark           # the generator
make benchmark-runtime   # the generated code
```

Compare results from the same machine, compiler and drivers. `PRINT_DIGEST=1 make benchmark` also prints a digest of the output, to show that an optimization didn't change it. With `DATABASE_URL` or `MYSQL_DATABASE_URL` set, the second command measures real round trips too.

## How it's built

sqlc parses the SQL and sends crsql a description of the schema and the queries. crsql answers with a Crystal file.

| In `src/crsql/` | |
| --- | --- |
| `cli.cr`, `project.cr`, `project_config.cr` | The commands, running sqlc, and the temporary copy that `check` compares |
| `generator.cr` | Puts the file together |
| `type_mapper.cr`, `type_overrides.cr` | Database types to Crystal types |
| `query_bindings.cr` | Parameters |
| `model_emitter.cr`, `query_method_emitter.cr` | Structs and methods |
| `runtime_*.cr`, `*_runtime.cr` | Support code copied into the output, only as much as the queries need |

Two rules matter most. Standard output belongs to the plugin protocol, so messages go to standard error. And a new type mapping needs a test with the real driver, in both directions, with `NULL`.

## This site

```sh
cd website
npm ci
npm run docs:dev
```

Pages exist in English and, under `zh/`, in Chinese. Change both.
