---
description: Every setting crsql reads from sqlc.yaml, with defaults and examples.
---

# sqlc.yaml

`crsql init` writes this file. The top is sqlc's own [version 2 configuration](https://docs.sqlc.dev/en/v1.31.1/reference/config.html#version-2), and what's under `options` belongs to crsql.

```yaml [sqlc.yaml]
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql                    # must be called crsql
      format: json
sql:
  - engine: postgresql              # or mysql, sqlite
    schema: db/schema.sql           # a file, a folder or a list
    queries: db/queries.sql         # the same
    codegen:
      - plugin: crystal
        out: src/db                 # writes src/db/queries.cr
        options:
          module: Library::Store
```

Paths are relative to the configuration file.

## Options

| Option | Default | |
| --- | --- | --- |
| `module` | `DBQueries` | The module the generated code goes in |
| `emit_table_models` | `false` | [Share one type](/guide/results#share-one-type-between-queries) between queries that return a whole table |
| `emit_params_struct` | `false` | Also accept [parameters as a record](/guide/parameters#parameters-as-a-record) |
| `emit_sql_as_comment` | `false` | Put the SQL in each method's documentation |
| `rename` | `{}` | [Rename](#rename) fields, parameters and types |
| `nullable_results` | `{}` | [Results that can be `NULL`](/guide/results#when-the-type-is-wrong) although sqlc thinks otherwise |
| `overrides` | `[]` | [Custom types](/reference/types) |
| `requires` | `[]` | Files to require in the generated code, relative to it |
| `mysql_unsigned_insert_ids` | `[]` | Queries whose new id is [a `UInt64`](/guide/mysql#ids-beyond-int64) |
| `sqlite_time_precision` | `milliseconds` | Or [`nanoseconds`](/guide/sqlite#types) |

sqlc's options for Go, such as `emit_json_tags`, have no effect here.

## Rename

```yaml
options:
  rename:
    bio: biography          # a field and a parameter
    authors_row: Author     # a type
```

A name in lower case renames that field and parameter everywhere in the module. A name that starts with a capital renames a type, whose key is its usual name in snake case: `authors_row` for `AuthorsRow`, `book_status` for `BookStatus`.

Method names come from the query, so change them in the SQL.

## Several databases

Add an entry for each. They need different `out` folders and different modules:

```yaml [sqlc.yaml]
sql:
  - engine: postgresql
    schema: db/schema.sql
    queries: db/queries
    codegen:
      - plugin: crystal
        out: src/db
        options:
          module: Library::Store
  - engine: sqlite
    schema: db/cache/schema.sql
    queries: db/cache/queries.sql
    codegen:
      - plugin: crystal
        out: src/db/cache
        options:
          module: Library::Cache
```

The same works for one database whose queries you'd like in separate modules.

## Comments from your schema

Table and column comments end up on the generated types, so they show in your editor. On PostgreSQL that's `COMMENT ON COLUMN`, and on MySQL `COMMENT '...'`. SQLite has none.
