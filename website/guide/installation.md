---
description: Install crsql and sqlc, and add the driver for PostgreSQL, MySQL or SQLite.
---

# Installation

You need two commands to generate code, `crsql` and `sqlc`, and one shard to run it: the driver for your database.

## What you need

- [Crystal](https://crystal-lang.org/install/) 1.22.0 or newer, below 2.0.
- [sqlc](https://docs.sqlc.dev/en/v1.31.1/overview/install.html) **1.31.1**, the version crsql is tested with. Put it on your `PATH`.

```sh
crystal --version
sqlc version       # v1.31.1
```

## Add it to your project

The repository is called `sqlc-gen-crystal`. The shard and the command are both `crsql`:

::: code-group

```yaml [PostgreSQL]
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```yaml [MySQL]
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: ~> 0.18.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```yaml [SQLite]
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: ~> 0.24.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

:::

Install the shards, then build the command:

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
bin/crsql --version
```

This keeps the version in `shard.lock`, so everyone on the project generates the same code. crsql is a development dependency: your app never loads it.

::: tip Using Runcobo?
[Runcobo](https://runcobo.github.io/runcobo/) installs crsql for you. Run `bin/cobo generate` and read its [database guide](https://runcobo.github.io/runcobo/guide/database).
:::

## Install it for every project

Build it from a release instead, and put it on your `PATH`:

```sh
git clone --branch v1.1.0 https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
mkdir -p bin
crystal build src/cli.cr --release -o bin/crsql
export PATH="$PWD/bin:$PATH"
```

Keep the file name `crsql`. The command recognizes its own entries in `sqlc.yaml` by that name.

## Native libraries

The SQLite driver links to `libsqlite3`, version 3.35.0 or newer. MySQL's `DECIMAL` uses Crystal's `big`, which needs GMP. If the linker can't find one of them, install its development package, such as `libsqlite3-dev` or `libgmp-dev` on Debian and Ubuntu.

Next, [run your first query](/guide/quick-start).
