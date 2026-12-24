---
description: Check generated code in CI, ship schema changes safely, upgrade crsql and roll back.
---

# Deployment

There's nothing to install on the server. The generated code is part of your program, and `sqlc` and `crsql` stay on your machine and in CI.

## In CI

This job fails if someone changed the SQL and forgot to generate:

```yaml [.github/workflows/ci.yml]
name: CI
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: crystal-lang/install-crystal@v1
        with:
          crystal: 1.22.3
      - uses: sqlc-dev/setup-sqlc@v4
        with:
          sqlc-version: 1.31.1
      - run: shards install --frozen
      - run: |
          mkdir -p bin
          crystal build lib/crsql/src/cli.cr -o bin/crsql
          bin/crsql check
      - run: crystal spec
```

`crsql check` doesn't connect to a database. Your specs should: run them against the same database, in the same version, that you use in production.

## Before the first release

- Commit `shard.lock` and the generated code.
- Set `max_pool_size`, and [add up the pools](/guide/connections#connection-urls) of every process.
- Choose a [timeout](/guide/timeouts), and decide [what to retry](/guide/errors#retry-a-deadlock).
- Turn on [query logs](/guide/observing).
- Test the unpleasant cases: `NULL`s, empty results, duplicates, a lost connection.

## Change the schema

During a deploy, the old and new versions of your app run at the same time, against one schema. Both have to work with it:

| Change | Order |
| --- | --- |
| Add a table or a nullable column | Migrate, then deploy |
| Remove a column | Deploy code that doesn't use it, then migrate |
| Rename a column | Add the new one, write both, switch reads, then remove the old one |

Name the columns you select. With `SELECT *`, the generated code expects the columns that were there when you generated it.

## Upgrade crsql

Part of what crsql writes is support code inside `queries.cr`, so a new command alone changes nothing. Generate again, too:

```sh
shards update crsql
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
bin/crsql generate
git diff src/db
```

Read the diff, run your specs and commit both. crsql follows semantic versioning: changes that break your code come only with a new major version. The [changelog](https://github.com/shootingfly/sqlc-gen-crystal/blob/main/CHANGELOG.md) lists them.

Treat a driver upgrade the same way. On MySQL and SQLite, the generated code adjusts the driver, so test against [the versions crsql was tested with](/reference/support#tested-versions) first.

## Roll back

The generated code is part of the commit, so going back to the previous build brings back its queries. Make sure the schema still suits it.
