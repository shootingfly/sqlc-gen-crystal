---
description: Short answers about crsql — names, ORMs, migrations, dynamic SQL, and the generated code.
---

# FAQ

## Choosing crsql

### Is it an ORM?

Not in the usual sense. You get typed rows and methods, but you write the SQL. There are no models, callbacks or associations.

### Why is the repository called sqlc-gen-crystal?

That's how sqlc's plugins are named, so sqlc users can find it. The shard and the command are both `crsql`.

### Do I need Runcobo?

No. crsql works in any Crystal program. [Runcobo](https://runcobo.github.io/runcobo/) is a web framework that uses it and sets it up for you.

### Is it slower than using the driver?

It uses the driver: the generated methods bind values, run your SQL and read the columns, much as you'd write by hand. The support code adds some checks and cleanup, so measure your own queries if it matters.

## Writing SQL

### Can I build queries at runtime?

No, each query is fixed when you generate. [Optional filters](/guide/recipes#optional-filters) cover most searches. For the rest, use the driver directly on the same pool: `db.query(...)`.

### Can I sort by a column the user picks?

Write one query per order, or choose with `CASE`:

```sql
-- name: ListBooksSorted :many
SELECT id, title FROM books
ORDER BY
  CASE WHEN sqlc.arg(sort)::text = 'title' THEN title END,
  id DESC;
```

### Can I split my queries into several files?

Yes. Point `queries:` at a folder. They all end up in one module.

### Does it run migrations?

No. Use any tool you like. If sqlc [understands its files](https://docs.sqlc.dev/en/v1.31.1/howto/ddl.html), point `schema:` at them.

## The generated code

### Should I commit it?

Yes. Your app then builds without sqlc, and reviewers see what changed.

### Can I edit it?

No, the next `crsql generate` replaces the file. To add methods, reopen the class in a file of your own:

```crystal [src/store.cr]
require "./db/queries"

class Library::Store::Queries
  def author_name(id : Int64) : String
    get_author?(id: id).try(&.name) || "Unknown"
  end
end
```

### Why is it so long?

It carries its own support code for transactions, timeouts and errors, so your app doesn't need crsql to run.

### Does it connect to my database when it generates?

Not by default. It reads your SQL files. sqlc can use a live database for its analysis if you [configure one](https://docs.sqlc.dev/en/v1.31.1/reference/config.html).
