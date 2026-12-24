---
description: Pass values to a query — required and nullable parameters, lists, enums, and parameter records.
---

# Parameters

Name a value in the SQL, and it becomes a named argument of the method. Values are always bound, never pasted into the SQL, so there's no injection to worry about.

## Required: `sqlc.arg`

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
store.rename_author(id: 1, name: "Ada Lovelace")
```

The type comes from the column next to it: `id` is an `Int64`, and `name` is a `String`. Arguments are always named, so you can't mix up two strings.

## May be `NULL`: `sqlc.narg`

```sql
-- name: SetBio :execrows
UPDATE authors SET bio = sqlc.narg(bio) WHERE id = sqlc.arg(id);
```

```crystal
store.set_bio(id: 1, bio: nil)
```

`bio` is a `String?`. You still have to pass it: leaving it out doesn't compile, so a new column can't be forgotten quietly.

## Tell sqlc the type

Sometimes there's no column to learn from. Add a cast:

```sql
-- name: SearchBooks :many
SELECT id, author_id, title
FROM books
WHERE sqlc.narg(title)::text IS NULL OR title ILIKE '%' || sqlc.narg(title) || '%'
ORDER BY id DESC
LIMIT sqlc.arg(row_limit);
```

On MySQL and SQLite, write `CAST(sqlc.narg(title) AS CHAR)` or `CAST(sqlc.narg(title) AS TEXT)`.

## Lists

`sqlc.slice` works on every database:

```sql
-- name: ListAuthorsByIds :many
SELECT id, name FROM authors WHERE id IN (sqlc.slice('ids')) ORDER BY id;
```

```crystal
store.list_authors_by_ids(ids: [1_i64, 2_i64])
```

The list can't be empty, because SQL has no `IN ()`. An empty one raises `ArgumentError`, so check first:

```crystal
authors = ids.empty? ? [] of Library::Store::ListAuthorsByIdsRow : store.list_authors_by_ids(ids: ids)
```

PostgreSQL has a better way. It binds the whole array as one value, and an empty one finds nothing:

```sql
-- name: ListBooksByAuthors :many
SELECT id, author_id, title FROM books
WHERE author_id = ANY(sqlc.arg(author_ids)::bigint[])
ORDER BY author_id, id;
```

```crystal
store.list_books_by_authors(author_ids: authors.map(&.id))
```

## Enums

A PostgreSQL enum becomes a Crystal enum in your module. A symbol is enough when you call a method:

```sql
-- name: SetStatus :execrows
UPDATE books SET status = sqlc.arg(status) WHERE id = sqlc.arg(id);
```

```crystal
store.set_status(id: 1, status: :published)
store.set_status(id: 1, status: Library::Store::BookStatus::OutOfPrint)
```

`:publishd` doesn't compile. MySQL's `ENUM` is a `String`.

## MySQL

Two things differ, both because MySQL's own placeholder is a bare `?`:

- **A name used twice is two arguments.** The second gets a number: `store.search_authors(name: "Ada", name_2: "Ada")`.
- **`LIMIT` takes only `?`.** `LIMIT ? OFFSET ?` gives you `limit:` and `offset:`.

## Parameters as a record

With [`emit_params_struct: true`](/reference/configuration#options), each query with parameters also accepts one object:

```crystal
params = Library::Store::GetAuthorParams.new(id: 1_i64)
store.get_author?(params)
```

Named arguments keep working. [Batches and imports](/guide/batches) always use records, whatever this setting says.
