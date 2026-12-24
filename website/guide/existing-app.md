---
description: Add crsql to an application that already has a database, a schema or migrations.
---

# Add to an Existing App

crsql needs to read your schema and to know where your queries are. It doesn't change your tables, and you can move one query at a time.

## 1. Install it

[Add crsql and your driver](/guide/installation#add-it-to-your-project) to `shard.yml` and build the command.

## 2. Point it at your schema

Create `sqlc.yaml` in the root of the project:

```yaml [sqlc.yaml]
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql
      format: json
sql:
  - engine: postgresql        # or mysql, sqlite
    schema: db/migrations     # a file or a folder
    queries: db/queries       # a file or a folder
    codegen:
      - plugin: crystal
        out: src/db           # writes src/db/queries.cr
        options:
          module: MyApp::Store
```

`schema` can be a folder of migrations. sqlc understands [several migration tools](https://docs.sqlc.dev/en/v1.31.1/howto/ddl.html), including dbmate, goose and golang-migrate, and skips their rollbacks. With another tool, point it at a dump of the schema.

Already using sqlc, for a Go service perhaps? Add the plugin and the `codegen` entry to the configuration you have. `crsql generate` then runs all of its generators, and `crsql check` looks only at the Crystal output.

::: tip
`crsql init` writes this file for you. It keeps a `db/schema.sql` or `db/queries.sql` that you already have.
:::

## 3. Move one query

Give it a name:

```sql [db/queries/authors.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```sh
bin/crsql generate
```

## 4. Use the pool you have

```crystal
require "./db/queries"

store = MyApp::Store::Queries.new(db)          # db is your DB::Database
store.get_author?(id: 1)
```

The rest of your app can go on using `db` directly. Inside a transaction you already opened, hand it over so both run on the same connection:

```crystal
db.transaction do |tx|
  tx.connection.exec "..."                     # code you haven't moved yet
  store.with_transaction(tx).get_author?(id: 1)
end
```

::: warning MySQL and SQLite
The generated file also adjusts the driver, for the whole process: it adds MySQL's current sign-in method, for example, and cleans up SQLite statements. Test your direct driver calls too after you add it.
:::

## 5. Check it in CI

```sh
bin/crsql check
```

[Deployment](/guide/deployment#in-ci) has a complete job.
