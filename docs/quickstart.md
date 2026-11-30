# Quickstart

[简体中文](zh-CN/quickstart.md) · [Documentation](../README.md)

Run one insert and one read in a fresh SQLite project. Use a disposable database for this example. See [tool setup](#tool-setup) if a command is missing.

## 1. Initialize

Start in an empty directory with Crystal, crsql, sqlc, the `sqlite3` command, and the native SQLite library available.

```sh
crystal init app .
crsql init --engine sqlite
```

This creates `sqlc.yaml`, `db/schema.sql`, and `db/queries.sql`. Add the SQLite driver to `shard.yml`:

```yaml
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: 0.24.0
```

## 2. Generate code and create the sample tables

```sh
shards install
crsql generate
sqlite3 crsql_dev.db < db/schema.sql
```

`crsql generate` writes `src/db/queries.cr`. The SQLite command loads the schema into a file in the current directory.

## 3. Run the example

Save this as `src/demo.cr`:

```crystal
require "./db/queries"

App::Store.open(ENV["DATABASE_URL"]) do |queries|
  queries.create_author(name: "Ada", bio: nil)
  queries.list_authors do |author|
    puts author.name
  end
end
```

```sh
DATABASE_URL=sqlite3:./crsql_dev.db crystal run src/demo.cr
```

The first run prints `Ada`. Each run inserts another row.

Continue with the [create, read, update, and delete examples](queries.md#crud-examples) using the same schema.

## Use PostgreSQL or MySQL

Choose the engine when you initialize the project. Follow its setup instructions to add the driver and load the schema. The example Crystal code above works with both engines.

- [PostgreSQL starter configuration](postgresql.md#start-a-project)
- [MySQL starter configuration](mysql.md#start-a-project)

## Add crsql to an existing application

Keep your current schema or migration files. Add the plugin entry to your existing sqlc version 2 configuration, point it at your named queries, and run `crsql generate` into a dedicated directory. If the project has no sqlc configuration yet, `crsql init` creates one and preserves existing files. See the [configuration reference](configuration.md).

Commit the generated file alongside the schema and queries. When you change either input, regenerate, review the output, and test the application with its database. See the [deployment checklist](production.md#before-deployment).

## Tool setup

Reuse the tools your project provides. `crsql generate` and `crsql check` find Crystal and sqlc on the executable search path. The [repository workflow](../.github/workflows/ci.yml) supplies them for automated checks. If a command is missing locally, see the official setup for [Crystal](https://crystal-lang.org/install/) or [sqlc 1.31.1](https://docs.sqlc.dev/en/v1.31.1/overview/install.html).

If your application builds crsql as a project tool, use its `./bin/crsql`. Otherwise, build from a checkout of [sqlc-gen-crystal](https://github.com/shootingfly/sqlc-gen-crystal) at the release tag you want:

```sh
mkdir -p bin
crystal build src/cli.cr --release -o bin/crsql
export PATH="$PWD/bin:$PATH"
```

Return to your application directory to run `crsql init` or `crsql generate`.
