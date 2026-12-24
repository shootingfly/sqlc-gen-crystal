---
description: Run one query for a list of inputs, or stream many rows into PostgreSQL with COPY.
---

# Batches & Bulk Import

There are two ways to handle many rows: run a query once for each item, or import them all with PostgreSQL's `COPY`.

## Import many rows

`:copyfrom` is the fast way to insert into PostgreSQL:

```sql
-- name: CopyAuthors :copyfrom
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
items = [
  Library::Store::CopyAuthorsParams.new(name: "Ada", bio: nil),
  Library::Store::CopyAuthorsParams.new(name: "Grace", bio: "Wrote the first compiler"),
]
store.copy_authors(items)   # => 2
```

The argument can be any `Enumerable`, and rows are streamed, so you don't need them all in memory. If one row fails, nothing is imported.

- The statement must be a plain `INSERT` with one parameter per column. Expressions, `ON CONFLICT` and `RETURNING` are errors when you generate.
- The returned number comes from the server. It can be lower than the number of items if a trigger skips rows.
- Don't query on the same connection while your `Enumerable` produces rows.

## Run a query for each item

A batch takes a list of parameter records and gives you one result for each, in order:

```sql
-- name: GetAuthors :batchone
SELECT id, name FROM authors WHERE id = sqlc.arg(id);

-- name: ListTitles :batchmany
SELECT title FROM books WHERE author_id = sqlc.arg(author_id) ORDER BY id;

-- name: RenameAuthors :batchexec
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
params = [1_i64, 999_i64].map { |id| Library::Store::GetAuthorsParams.new(id) }
store.get_authors?(params)   # => [GetAuthorsRow, nil]
```

| Mark | Returns | With a block |
| --- | --- | --- |
| `:batchone` | `Array(Row)`. Raises if one is missing | A row |
| `:batchone`, the `?` method | `Array(Row?)` | A row, or `nil` |
| `:batchmany` | `Array(Array(Row))` | An array for each item |
| `:batchexec` | `Array(DB::ExecResult)` | A result |

Items run one after another, each with its own round trip to the database. A batch saves you a loop, not time. It stops at the first error, and what ran before stays. To undo everything instead, wrap it:

```crystal
store.transaction do |tx|
  tx.rename_authors([
    Library::Store::RenameAuthorsParams.new(name: "Ada", id: 1_i64),
    Library::Store::RenameAuthorsParams.new(name: "Grace", id: 2_i64),
  ])
end
```

## On MySQL and SQLite

There's no `:copyfrom`. Insert inside a transaction, which is much faster than committing each row:

```crystal
store.transaction do |tx|
  names.each { |name| tx.create_author(name: name, bio: nil) }
end
```

Batch marks generate code for both, but aren't covered by crsql's database tests yet. Test yours before relying on them.
