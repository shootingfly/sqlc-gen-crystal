---
description: The crsql command — init, generate and check, with their options and exit codes.
---

# Commands

There are three. Each prints its options with `--help`.

## `crsql init`

```sh
crsql init --engine sqlite --module Library::Store
```

Writes `sqlc.yaml`, `db/schema.sql` and `db/queries.sql`, with an example table and queries.

| Option | Default | |
| --- | --- | --- |
| `--engine` | `postgresql` | `postgresql`, `mysql` or `sqlite` |
| `--module` | `App::Store` | The module the generated code goes in |

It never overwrites SQL files you have. If there's already a sqlc configuration, it stops.

## `crsql generate`

```sh
crsql generate
```

Runs sqlc on your configuration, writes `queries.cr` for each entry and formats it. Run it after any change to the schema, the queries or the configuration.

| Option | Default | |
| --- | --- | --- |
| `-f`, `--file` | `sqlc.yaml`, `sqlc.yml` or `sqlc.json` in the current folder | The configuration to use |

## `crsql check`

```sh
crsql check
```

Generates into a temporary folder and compares. It changes nothing in your project and needs no database. It takes the same `--file` option.

```text
Queries and generated files are up to date.
```

## Exit codes

`0` means success. Any other code is a failure: a mistake in the SQL, a tool that's missing or, for `check`, code that's out of date. Messages go to standard error.

## What must be installed

`generate` and `check` look for `sqlc` and `crystal` on your `PATH`. `crsql` doesn't have to be there: it tells sqlc where to find it. If you run `sqlc generate` yourself, it does.

## `crsql --version`

Prints the version, such as `1.1.0`.
