---
description: What a row is, how nullable columns behave, and what to do when the generated type isn't the one you want.
---

# Results

Each query has its own row type, with one getter for each column you select.

```sql
-- name: GetBook :one
SELECT id, title, price, tags, created_at FROM books WHERE id = sqlc.arg(id);
```

```crystal
book = store.get_book(id: 1)   # Library::Store::GetBookRow
book.title                     # String
book.price                     # PG::Numeric?  the column can be NULL
book.tags                      # Array(String?)
book.created_at                # Time
```

A row is an immutable struct with no connection behind it. You can keep it, pass it around and use it after the store is closed. [PostgreSQL](/guide/postgresql#types), [MySQL](/guide/mysql#types) and [SQLite](/guide/sqlite#types) list the types for each database.

## Name expressions

A computed column needs a name, or there's no getter to call:

```sql
-- name: CountBooks :one
SELECT count(*) AS total FROM books;
```

## Share one type between queries

By default, `GetAuthor` returns a `GetAuthorRow` and `ListAuthors` a `ListAuthorsRow`, even with the same columns. If you select whole tables, turn on [`emit_table_models`](/reference/configuration#options):

```yaml [sqlc.yaml]
options:
  module: Library::Store
  emit_table_models: true
  rename:
    authors_row: Author
```

Now every query that returns all the columns of `authors`, in order, returns a `Library::Store::Author`. A query that selects some of them still has its own type, so a getter never lies about what was loaded.

## Whole tables in a join

`sqlc.embed` puts the columns of a table in a field of their own:

```sql
-- name: ListLatestBooks :many
SELECT sqlc.embed(books), sqlc.embed(authors)
FROM books
JOIN authors ON authors.id = books.author_id
ORDER BY books.id DESC
LIMIT sqlc.arg(row_limit);
```

```crystal
store.list_latest_books(row_limit: 10).each do |row|
  book = row.books.not_nil!
  author = row.authors.not_nil!
  puts "#{book.title} by #{author.name}"
end
```

Both fields are nilable, because the generator can't tell an inner join from an outer one. After an inner `JOIN` they're always there. After a `LEFT JOIN`, `nil` means there was no match.

You get one row for each row of the join. An author with three books appears three times.

## When the type is wrong

sqlc works out most expressions by itself. When it can't, or picks a type that's too narrow, you have two tools.

**A cast** sets the type:

```sql
-- name: AuthorStats :one
SELECT avg(id)::float8 AS average_id FROM authors;
```

**`nullable_results`** says that a value can be `NULL`. Here the average of no rows is `NULL`, but the generated type is a plain `Float64`, and reading it would raise:

```yaml [sqlc.yaml]
options:
  nullable_results:
    AuthorStats: [average_id]
```

Now `average_id` is a `Float64?`. Check aggregates such as `avg`, `sum` and `max` for this whenever the table may be empty.

To read a column as a type of your own, see [Custom Types](/reference/types).
