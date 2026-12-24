---
description: Know sqlc from Go? Your SQL files work as they are. See what the generated Crystal looks like next to the Go you're used to.
---

# Coming From sqlc for Go

It's the same sqlc, with the same names, marks and macros in your SQL files. Only the generated code is different.

::: code-group

```go [Go]
author, err := q.GetAuthor(ctx, 1)
if errors.Is(err, sql.ErrNoRows) {
    return notFound()
}
if err != nil {
    return err
}
fmt.Println(author.Name)
if author.Bio.Valid {
    fmt.Println(author.Bio.String)
}
```

```crystal [Crystal]
author = store.get_author?(id: 1)
return not_found unless author

puts author.name
if bio = author.bio
  puts bio
end
```

:::

## What's different

- **"No row" has its own method.** `get_author?` returns `nil`, and `get_author` raises. There's no error value to compare.
- **`NULL` is `nil`.** A nullable column is a `String?`. There's no `sql.NullString`, and the compiler makes you check.
- **Arguments are always named.** Go gives you a struct once a query has several parameters. Crystal calls look like `store.rename_author(id: 1, name: "Ada")`.
- **`:one` checks for a second row.** If a query finds two, it raises instead of returning the first.
- **Each query has its own row type.** To share one per table, as Go does, turn on [`emit_table_models`](/guide/results#share-one-type-between-queries).
- **Batches aren't pipelined.** `:batchone` and its relatives [run one item at a time](/guide/batches#run-a-query-for-each-item).

## Side by side

| Task | Go | Crystal |
| --- | --- | --- |
| Generate | `sqlc generate` | `crsql generate` |
| Check in CI | `sqlc diff` | `crsql check` |
| Create the queries | `db.New(conn)` | `Library::Store::Queries.new(db)` |
| One row | `q.GetAuthor(ctx, id)` → `Author, error` | `store.get_author?(id:)` → row or `nil` |
| Many rows | `q.ListAuthors(ctx)` → `[]Author, error` | `store.list_authors` → `Array(...)`, or a block |
| Join a transaction | `q.WithTx(tx)` | `store.with_transaction(tx)` |
| Run a transaction | `Begin`, `defer Rollback`, `Commit` | `store.transaction { \|tx\| ... }` |
| Time limit | `context.WithTimeout` | `store.with_timeout(2.seconds)`, for [one statement](/guide/timeouts) |
| Rename a field | `rename` | `rename` |
| Change a type | `overrides` with `go_type` | [`overrides`](/reference/types) with `crystal_type` |
| Nullable type | `sql.NullString` or a pointer | `String?` |

## Use both

One configuration can generate Go and Crystal from the same SQL. Keep your `gen: go:` block and add a [`codegen` entry](/guide/existing-app#_2-point-it-at-your-schema) beside it. `crsql generate` runs them both.
