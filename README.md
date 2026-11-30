# crsql

[简体中文](docs/zh-CN/README.md)

crsql generates type-checked Crystal methods for PostgreSQL, MySQL, and SQLite. Write a named query against your schema and call it with typed arguments and results from Crystal.

**[Run your first query](docs/quickstart.md)** · [Add crsql to an existing app](docs/quickstart.md#add-crsql-to-an-existing-application)

## Installation

The repository is [shootingfly/sqlc-gen-crystal](https://github.com/shootingfly/sqlc-gen-crystal); the shard and the command are both named `crsql`. Build the command from a release tag:

```sh
git clone --branch v1.0.0 https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
crystal build src/cli.cr --release -o bin/crsql
```

Or pin it as a development dependency of your application and build it from `lib`:

```yaml
development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.0.0
```

```sh
shards install
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

Generated code needs only your database driver at runtime. sqlc 1.31.1 must be on the search path when you run `crsql generate`. See [tool setup](docs/quickstart.md#tool-setup).

## From a query file to a Crystal call

The quickstart creates an `authors` table and a named query in `db/queries.sql`.

```sql
-- name: GetAuthor :one
SELECT id, name, bio
FROM authors
WHERE id = sqlc.arg(id);
```

Run `crsql generate` from the application directory. After the quickstart inserts the sample row, save this as `src/lookup.cr`.

```crystal
require "./db/queries"

App::Store.open(ENV["DATABASE_URL"]) do |queries|
  if author = queries.get_author?(id: 1_i64)
    puts author.name
  end
end
```

For the SQLite quickstart, run `DATABASE_URL=sqlite3:./crsql_dev.db crystal run src/lookup.cr`. It prints `Ada`.

Crystal checks the `id` argument and result fields at compile time. `get_author?` returns `nil` when no row matches. Use `get_author` when the caller expects exactly one row. See [query annotations](docs/queries.md#query-annotations).

crsql uses sqlc to analyze queries during generation. Commit the generated `queries.cr` along with the schema and query files. `crsql check` detects stale output. The deployed application uses the generated code and its database driver.

## Documentation

| I want to… | Read |
| --- | --- |
| Check what my database supports | [Feature checklist](docs/features.md), [PostgreSQL](docs/postgresql.md), [MySQL](docs/mysql.md), [SQLite](docs/sqlite.md) |
| Configure generation or map a custom type | [Configuration](docs/configuration.md) |
| Create, read, update, and delete rows | [Basic queries](docs/queries.md#crud-examples), [joins](docs/queries.md#join-and-aggregate), [batch operations](docs/queries.md#batches-and-bulk-import) |
| Deploy, handle failures, or verify a version | [Production guide](docs/production.md), [release verification](docs/release-verification.md) |
| Review changes or contribute | [Changelog](CHANGELOG.md), [development guide](docs/development.md) |
