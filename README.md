# crsql

[简体中文](README.zh-CN.md)

crsql turns named SQL queries into type-checked Crystal methods for PostgreSQL, MySQL and SQLite. You write the SQL. The compiler knows what goes into each query and what comes out.

**[Quick Start](https://shootingfly.github.io/sqlc-gen-crystal/guide/quick-start)** · [Why crsql?](https://shootingfly.github.io/sqlc-gen-crystal/guide/introduction) · [Cheat Sheet](https://shootingfly.github.io/sqlc-gen-crystal/guide/cheatsheet) · [Documentation](https://shootingfly.github.io/sqlc-gen-crystal/)

## From a query to a method

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

Run `crsql generate`, and call it:

```crystal
require "./db/queries"

Library::Store.open(ENV["DATABASE_URL"]) do |store|
  if author = store.get_author?(id: 1)   # a row, or nil
    puts author.name                     # String
    puts author.bio || "No bio yet"      # String | Nil
  end
end
```

A misspelled column fails when you generate. A forgotten `nil` fails when you compile. crsql runs [sqlc](https://sqlc.dev) to analyze your SQL, on your machine or in CI. The deployed app contains only the generated code and your database driver.

## Installation

You need Crystal 1.22 or newer and [sqlc 1.31.1](https://docs.sqlc.dev/en/v1.31.1/overview/install.html). The shard and the command are both called `crsql`:

```yaml
development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

Add the driver for your database too: see [Installation](https://shootingfly.github.io/sqlc-gen-crystal/guide/installation). For a project that already has a database, see [Add to an Existing App](https://shootingfly.github.io/sqlc-gen-crystal/guide/existing-app).

## More

- Databases: [PostgreSQL](https://shootingfly.github.io/sqlc-gen-crystal/guide/postgresql), [MySQL](https://shootingfly.github.io/sqlc-gen-crystal/guide/mysql), [SQLite](https://shootingfly.github.io/sqlc-gen-crystal/guide/sqlite), [feature support](https://shootingfly.github.io/sqlc-gen-crystal/reference/support)
- [Query recipes](https://shootingfly.github.io/sqlc-gen-crystal/guide/recipes)
- [Settings](https://shootingfly.github.io/sqlc-gen-crystal/reference/configuration)
- [Deployment](https://shootingfly.github.io/sqlc-gen-crystal/guide/deployment)
- [Changelog](CHANGELOG.md)
- [Contributing](https://shootingfly.github.io/sqlc-gen-crystal/contributing)

Released under the [MIT License](LICENSE).
