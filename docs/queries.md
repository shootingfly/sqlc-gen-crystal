# Writing and calling queries

[简体中文](zh-CN/queries.md) · [Documentation](../README.md)

[Create, read, update, and delete](#crud-examples) · [List rows](#read-multiple-rows) · [Return an updated row](#update-and-return-the-row) · [Join tables](#join-and-aggregate) · [Annotations](#query-annotations) · [Parameters and records](#parameters-and-result-records) · [Dynamic lists](#dynamic-lists) · [Iteration](#iteration-and-connection-lifetime) · [Embedded results](#embedded-results) · [Batches and import](#batches-and-bulk-import)

## CRUD examples

Use the `authors` table from the [quickstart](quickstart.md) to create, read, update, and delete a row. The starter defines `CreateAuthor`, `GetAuthor`, and `RenameAuthor`. Append the [delete query](#delete-a-row) to `db/queries.sql` and run `crsql generate`. Run the Crystal snippets in order inside the quickstart's `App::Store.open` block.

### Create a row

On PostgreSQL and SQLite 3.35 or later, pair `:one` with `INSERT ... RETURNING`. The generated method returns one typed record with the columns listed in `RETURNING`. See [PostgreSQL](https://www.postgresql.org/docs/16/dml-returning.html) and [SQLite](https://www.sqlite.org/lang_returning.html).

```sql
-- name: CreateAuthor :one
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio;
```

```crystal
created = queries.create_author(name: "Ada", bio: nil)
id = created.id
```

`created` contains `id`, `name`, and `bio` in the quickstart. Take `.id` if you only need the identifier.

On MySQL, use `:execlastid` to get the generated identifier, then pass it to [`get_author`](#read-a-row) to get the typed record. Put both calls in one [transaction](production.md#own-connections-and-transactions) if they should succeed together. See [MySQL insert syntax](https://dev.mysql.com/doc/refman/8.4/en/insert.html).

```sql
-- name: CreateAuthor :execlastid
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
id = queries.create_author(name: "Ada", bio: nil)
```

### Read a row

The remaining queries work on all three engines. Use `:one` for a lookup expected to return a single row. The `get_author?` variant returns `nil` when the row is absent.

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal
author = queries.get_author(id: id)
puts author.name # Ada
```

### Read multiple rows

The starter also includes `ListAuthors`. Its `:many` method returns an array, empty when no rows match.

```sql
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

```crystal
authors = queries.list_authors
authors.each { |author| puts author.name }
```

### Update a row

Use `:execrows` to get the affected-row count.

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
updated = queries.rename_author(id: id, name: "Ada Lovelace") # => 1
```

### Update and return the row

For PostgreSQL and SQLite 3.35 or later, add this query to `db/queries.sql` and run `crsql generate`. Pair `:one` with `UPDATE ... RETURNING` to get the updated fields in the same statement. See [PostgreSQL](https://www.postgresql.org/docs/16/dml-returning.html) and [SQLite](https://www.sqlite.org/lang_returning.html).

```sql
-- name: UpdateAuthor :one
UPDATE authors
SET name = sqlc.arg(name)
WHERE id = sqlc.arg(id)
RETURNING id, name, bio;
```

```crystal
updated_author = queries.update_author(id: id, name: "Ada Byron")
puts updated_author.name # Ada Byron
```

If no row matches, the strict method raises `DB::NoResultsError`. Use `update_author?` when a missing row should return `nil`.

On MySQL, use the existing `RenameAuthor` and `GetAuthor` queries in the same transaction. Both calls use the transaction connection.

```crystal
updated_author = queries.transaction do |tx|
  tx.rename_author(id: id, name: "Ada Byron")
  tx.get_author(id: id)
end
puts updated_author.try(&.name) # Ada Byron
```

A count of zero can mean the name was already the same. The lookup determines whether the row exists. Use `tx.get_author?(id: id)` if a missing row should return `nil`. See [MySQL update behavior](https://dev.mysql.com/doc/refman/8.4/en/update.html).

### Delete a row

This query deletes by identifier and returns the affected-row count.

```sql
-- name: DeleteAuthor :execrows
DELETE FROM authors WHERE id = sqlc.arg(id);
```

```crystal
deleted = queries.delete_author(id: id) # => 1
```

### Unique conflicts and deadlocks

The generated module classifies database errors by their error codes, so code doesn't depend on driver messages. Each method also checks the error's causes:

| Method | MySQL | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `Store.unique_violation?(error)` | 1062, 1586 | `23505` | 2067, 1555 |
| `Store.deadlock?(error)` | 1213 | `40P01` | never |
| `Store.lock_timeout?(error)` | 1205 | `55P03` | `SQLITE_BUSY`, `SQLITE_LOCKED` and their extended codes |

```crystal
begin
  queries.create_author(name: name, bio: nil)
rescue error
  raise error unless Example::Store.unique_violation?(error)
  queries.find_author_by_name(name: name)
end
```

After a deadlock the database has rolled the whole transaction back, so run the transaction again from the start.

## Join and aggregate

To count books for each author, add this table to `db/schema.sql` and run the same statement against your development database.

```sql
CREATE TABLE books (
  id bigint NOT NULL PRIMARY KEY,
  author_id bigint NOT NULL,
  FOREIGN KEY (author_id) REFERENCES authors(id)
);
```

Append the query to `db/queries.sql` and run `crsql generate`. `LEFT JOIN` keeps authors without books in the result. `COUNT(b.id)` gives those authors a count of zero.

```sql
-- name: ListAuthorBookCounts :many
SELECT a.id AS author_id, a.name AS author_name, COUNT(b.id) AS book_count
FROM authors AS a
LEFT JOIN books AS b ON b.author_id = a.id
GROUP BY a.id, a.name
ORDER BY a.id;
```

```crystal
queries.list_author_book_counts do |row|
  puts "#{row.author_name}: #{row.book_count}"
end
```

The result exposes `author_id`, `author_name`, and `book_count` from the selected columns. With one author named Ada and an empty `books` table, this prints `Ada: 0`. The block form consumes one generated row at a time. See [iteration and connection lifetime](#iteration-and-connection-lifetime).

## Query annotations

Use a `-- name: QueryName :annotation` declaration above each statement. For example, the [quickstart](quickstart.md) generates `get_author` and `get_author?` from `GetAuthor :one`. The following return rules apply to methods on the generated `queries` object.

| Annotation | Result |
| --- | --- |
| `:one` | Exactly one row. Zero rows raise `DB::NoResultsError`. The `?` variant returns `nil` for zero rows. Both reject multiple rows. |
| `:many` | An array, empty for zero rows. The block overload yields one row at a time and returns `nil`. |
| `:exec` | Executes a statement and returns `nil`. |
| `:execrows` | Returns the affected-row count as `Int64`. |
| `:execresult` | Returns the driver's execution result, with a MySQL opt-in for unsigned insert numbers. |
| `:execlastid` | MySQL and SQLite insert number, normally `Int64`. Use `INSERT ... RETURNING` with `:one` in PostgreSQL. |
| `:batchone`, `:batchmany`, `:batchexec` | Run a query once per parameter record and collect or yield the results. See engine verification in the [feature checklist](features.md). |
| `:copyfrom` | PostgreSQL native bulk import. Returns the actual inserted-row count as `Int64`. |

Check the [sqlc 1.31.1 annotation reference](https://docs.sqlc.dev/en/v1.31.1/reference/query-annotations.html) for declaration syntax. Its generated examples describe the Go interface.

## Parameters and result records

Use `sqlc.arg(name)` for a named parameter and `sqlc.narg(name)` when the parameter must accept null. See [sqlc macros](https://docs.sqlc.dev/en/v1.31.1/reference/macros.html).

Result records usually belong to the query. With `emit_table_models`, a matching full-table result can reuse a table record. After enabling `emit_params_struct: true` under `codegen.options` and regenerating the starter queries, `queries.get_author(App::Store::GetAuthorParams.new(1_i64))` delegates to the keyword form. Use aliases and explicit casts when expressions need a stable name or type. Use `nullable_results` when the result may be null despite the analyzer marking it required. See [configuration](configuration.md#correct-result-nullability).

For details on comments and source filenames, see [generated documentation comments](configuration.md#generated-documentation-comments).

## Dynamic lists

For `WHERE id IN (sqlc.slice('ids'))`, pass an array of values. The generated method binds each value separately. Empty input raises `ArgumentError`, so handle it before calling the method when it means no results. PostgreSQL can also bind a native array in `id = ANY(sqlc.arg(ids)::bigint[])`, including an empty array.

## Iteration and connection lifetime

```crystal
queries.list_authors do |author|
  puts author.name
  break if author.name == "Ada"
end
```

The block form avoids building a Crystal array of all rows. It holds the connection until the result is closed, and crsql releases the result on completion, early exit, or exception. A driver may still have to drain results. Avoid starting another query on the same connection during iteration. SQLite has its own [statement reuse rules](sqlite.md#statement-lifetime).

## Embedded results

Use `sqlc.embed(table_alias)` to project a whole table as a nested record. PostgreSQL has integration coverage for inner and outer joins and self joins. Embedded records are optional because the analyzer metadata does not reliably distinguish join nullability. The table needs at least one declared non-null column so the generated reader can recognize a missing joined record. Duplicate table projections receive numeric suffixes. Each result row is still a row of the join, so a one-to-many join yields multiple rows.

MySQL and SQLite can generate simple embedded queries. Treat the behavior as awaiting dedicated integration verification. See the [upstream embed macro](https://docs.sqlc.dev/en/v1.31.1/reference/macros.html#sqlc-embed) and [PostgreSQL examples](../examples/postgresql/query.sql).

## Batches and bulk import

Batch methods take an enumerable of generated parameter records, execute each item in input order, and stop at the first failure. The `:batchone` optional method allows items with zero rows. `:batchmany` preserves a separate result array per input. `:batchexec` returns or yields the execution result per input. An empty input completes without executing a statement. Wrap the whole call in a transaction if all items must commit together.

For larger PostgreSQL inserts, `:copyfrom` uses the native text import protocol. The query template is a single `INSERT INTO table (columns) VALUES (parameters)` statement with direct parameters. It cannot contain expressions, conflict handling, or returned columns. The generated method streams input and uses a transaction or a savepoint on the supplied transaction. It returns the server's count, which may differ from the input count when triggers skip rows. Avoid querying on the import connection while enumerating its input. See the [PostgreSQL guide](postgresql.md#bulk-import).
