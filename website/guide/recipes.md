---
description: SQL and Crystal for everyday queries — optional filters, pages, upserts, partial updates, counts and related rows.
---

# Query Recipes

Each recipe is a query for your SQL file and the call that uses it. Run `crsql generate` in between. They use PostgreSQL and [these tables](/guide/queries). Notes say what to change elsewhere.

## Filter by whatever is given {#optional-filters}

One query can serve every combination. A condition is skipped when its parameter is `NULL`:

```sql
-- name: SearchBooks :many
SELECT id, author_id, title
FROM books
WHERE (sqlc.narg(author_id)::bigint IS NULL OR author_id = sqlc.narg(author_id))
  AND (sqlc.narg(title)::text IS NULL OR title ILIKE '%' || sqlc.narg(title) || '%')
ORDER BY id DESC
LIMIT sqlc.arg(row_limit);
```

```crystal
store.search_books(author_id: nil, title: "note", row_limit: 20)
store.search_books(author_id: 1, title: nil, row_limit: 20)
```

SQLite wants `CAST(sqlc.narg(title) AS TEXT)` in place of `::text`, and `LIKE` in place of `ILIKE`. MySQL wants a cast around every use, and [gives each one its own argument](/guide/parameters#mysql).

## Pages

By page number:

```sql
-- name: ListBooksPage :many
SELECT id, title FROM books
ORDER BY id DESC
LIMIT sqlc.arg(row_limit) OFFSET sqlc.arg(row_offset);
```

```crystal
page, per_page = 3, 20
store.list_books_page(row_limit: per_page, row_offset: (page - 1) * per_page)
```

By the last row you saw, which stays fast however far you go:

```sql
-- name: ListBooksAfter :many
SELECT id, title FROM books
WHERE id < sqlc.arg(before_id)
ORDER BY id DESC
LIMIT sqlc.arg(row_limit);
```

```crystal
books = store.list_books_after(before_id: Int64::MAX, row_limit: 20)
if last = books.last?
  more = store.list_books_after(before_id: last.id, row_limit: 20)
end
```

## Insert or update

```sql
-- name: SaveAuthor :one
INSERT INTO authors (name, email)
VALUES (sqlc.arg(name), sqlc.arg(email)::text)
ON CONFLICT (email) DO UPDATE SET name = EXCLUDED.name
RETURNING id, name;
```

```crystal
store.save_author(name: "Ada Lovelace", email: "ada@example.com")
```

The cast makes `email` a required `String`, although the column can be `NULL`.

To keep the existing row instead, use `DO NOTHING` and the `?` method. `nil` means it was already there:

```sql
-- name: AddAuthorOnce :one
INSERT INTO authors (name, email)
VALUES (sqlc.arg(name), sqlc.arg(email)::text)
ON CONFLICT (email) DO NOTHING
RETURNING id, name;
```

```crystal
if author = store.add_author_once?(name: "Ada", email: "ada@example.com")
  puts "Welcome, #{author.name}"
end
```

On MySQL, use `ON DUPLICATE KEY UPDATE` with `:execrows`. It returns 1 for a new row, 2 for a changed one and 0 for one that stayed the same.

## Change only some columns {#partial-updates}

Pass a flag for each column, so that "not given" and "set to `NULL`" stay different:

```sql
-- name: UpdateAuthor :one
UPDATE authors SET
  name = CASE WHEN sqlc.arg(name_present)::boolean THEN sqlc.narg(name)::text ELSE name END,
  bio  = CASE WHEN sqlc.arg(bio_present)::boolean  THEN sqlc.narg(bio)::text  ELSE bio  END
WHERE id = sqlc.arg(id)
RETURNING id, name, bio;
```

```crystal
store.update_author?(id: 1,
  name: nil, name_present: false,   # leave the name alone
  bio: nil, bio_present: true)      # clear the bio
```

## Count related rows

```sql
-- name: ListAuthorBookCounts :many
SELECT a.id, a.name, count(b.id) AS book_count
FROM authors AS a
LEFT JOIN books AS b ON b.author_id = a.id
GROUP BY a.id, a.name
ORDER BY book_count DESC, a.id;
```

```crystal
store.list_author_book_counts.each do |row|
  puts "#{row.name}: #{row.book_count}"
end
```

`LEFT JOIN` with `count(b.id)` keeps the authors who have no books, with a count of 0.

## Load related rows

Asking for each author's books in a loop runs one query per author. Ask once, then group:

```sql
-- name: ListBooksByAuthors :many
SELECT id, author_id, title FROM books
WHERE author_id = ANY(sqlc.arg(author_ids)::bigint[])
ORDER BY author_id, id;
```

```crystal
authors = store.list_authors
books = store.list_books_by_authors(author_ids: authors.map(&.id)).group_by(&.author_id)

authors.each do |author|
  titles = books[author.id]?.try(&.map(&.title)) || [] of String
  puts "#{author.name}: #{titles.join(", ")}"
end
```

That's two queries, however many authors there are. On MySQL and SQLite, use [`sqlc.slice`](/guide/parameters#lists).

## Lock a row while you change it

```sql
-- name: LockAuthor :one
SELECT id, name FROM authors WHERE id = sqlc.arg(id) FOR UPDATE;
```

```crystal
store.transaction do |tx|
  author = tx.lock_author(id: 1)
  tx.rename_author(id: author.id, name: author.name.upcase)
end
```

Anyone else who wants the row waits until the transaction ends. SQLite has no row locks: use [`mode: :immediate`](/guide/sqlite#transactions).
