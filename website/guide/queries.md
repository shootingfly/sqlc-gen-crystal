---
description: Name a query, say what it returns, and call it — every kind of query crsql can generate.
---

# Queries

A query is a comment and a statement. The comment gives it a name and a mark, and the mark decides what the method returns.

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

`GetAuthor` becomes `store.get_author`. End each statement with a semicolon, and give every query in a module its own name.

::: details The tables used in this guide
The examples use PostgreSQL. Other databases differ in small ways, noted where they matter.

```sql [db/schema.sql]
CREATE TYPE book_status AS ENUM ('draft', 'published', 'out-of-print');

CREATE TABLE authors (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name text NOT NULL,
  email text UNIQUE,
  bio text
);

CREATE TABLE books (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  author_id bigint NOT NULL REFERENCES authors(id),
  title text NOT NULL,
  status book_status NOT NULL DEFAULT 'draft',
  tags text[] NOT NULL DEFAULT '{}',
  price numeric(10, 2),
  metadata jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
```
:::

## One row: `:one`

You get two methods:

```crystal
store.get_author(id: 1)    # the row, or DB::NoResultsError
store.get_author?(id: 1)   # the row, or nil
```

Use `get_author?` when "not found" is a normal answer, and `get_author` when a missing row would be a bug. Both raise if the query finds more than one row, so a forgotten `WHERE` doesn't pass unnoticed.

Even a single value comes back as a row:

```sql
-- name: CountBooks :one
SELECT count(*) AS total FROM books;
```

```crystal
store.count_books.total
```

## Many rows: `:many`

```sql
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

```crystal
authors = store.list_authors            # an array, possibly empty

store.list_authors do |author|          # or one row at a time
  puts author.name
end
```

The block form doesn't build an array, which helps with large results. It keeps its connection until the block ends, and you can `break` out of it. Don't run another query on the same connection from inside the block: in a transaction, use the array form.

## Create a row

On PostgreSQL and SQLite, `RETURNING` hands you the new row:

```sql
-- name: CreateAuthor :one
INSERT INTO authors (name, email, bio)
VALUES (sqlc.arg(name), sqlc.narg(email), sqlc.narg(bio))
RETURNING id, name, email, bio;
```

```crystal
author = store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
author.id
```

MySQL has no `RETURNING`. Use `:execlastid`, which returns the new id:

```sql
-- name: CreateAuthor :execlastid
INSERT INTO authors (name, email, bio)
VALUES (sqlc.arg(name), sqlc.narg(email), sqlc.narg(bio));
```

```crystal
id = store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
author = store.get_author(id: id)
```

## Change rows: `:execrows`

It returns how many rows were affected, an `Int64`:

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
if store.rename_author(id: 1, name: "Ada Lovelace") == 0
  puts "No such author"
end
```

::: warning On MySQL
An `UPDATE` that leaves a row as it was counts as `0`. To learn whether the row exists, read it.
:::

## Just run it: `:exec`

```sql
-- name: DeleteAuthor :exec
DELETE FROM authors WHERE id = sqlc.arg(id);
```

The method returns `nil`. Errors still raise.

## All marks

| Mark | Returns | Databases |
| --- | --- | --- |
| `:one` | One row. The `?` method returns `nil` if there's none | All |
| `:many` | An array of rows, or a row at a time to a block | All |
| `:exec` | `nil` | All |
| `:execrows` | The number of affected rows, `Int64` | All |
| `:execresult` | The driver's `DB::ExecResult` | All |
| `:execlastid` | The last inserted id, `Int64` | MySQL, SQLite |
| `:batchone`, `:batchmany`, `:batchexec` | [One result per input](/guide/batches#run-a-query-for-each-item) | All, tested on PostgreSQL |
| `:copyfrom` | [The number of imported rows](/guide/batches#import-many-rows) | PostgreSQL |

A statement that returns columns needs a mark that returns rows. `INSERT ... RETURNING` with `:exec` is an error when you generate.

## Document a query

Comments below the name become the method's documentation, so your editor can show them:

```sql
-- name: GetAuthor :one
-- Look up one author by id.
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

[`emit_sql_as_comment`](/reference/configuration#options) adds the SQL too.
