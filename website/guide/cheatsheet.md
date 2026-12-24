---
description: crsql on one page — commands, marks, macros, calls, transactions, errors and settings.
outline: [2, 2]
---

# Cheat Sheet

For when you know what you want and forgot how to write it. Each section links to its guide.

## Commands

| | |
| --- | --- |
| `crsql init --engine sqlite --module Library::Store` | Write `sqlc.yaml` and example SQL |
| `crsql generate` | SQL to Crystal |
| `crsql check` | Fail if the generated code is out of date |
| `-f config/sqlc.yaml` | Use another configuration file |

[Commands](/reference/cli)

## Marks

| | Returns |
| --- | --- |
| `:one` | `get_author(id:)` a row, or raises. `get_author?(id:)` a row, or `nil` |
| `:many` | An array, or one row at a time with a block |
| `:exec` | `nil` |
| `:execrows` | How many rows changed, `Int64` |
| `:execlastid` | The new id. MySQL and SQLite |
| `:execresult` | The driver's `DB::ExecResult` |
| `:batchone` `:batchmany` `:batchexec` | The same query for a list of inputs |
| `:copyfrom` | Bulk import. PostgreSQL |

[Queries](/guide/queries) · [Batches](/guide/batches)

## In the SQL

| | |
| --- | --- |
| `sqlc.arg(name)` | A parameter |
| `sqlc.narg(name)` | One that may be `NULL` |
| `IN (sqlc.slice('ids'))` | A list, not empty |
| `= ANY(sqlc.arg(ids)::bigint[])` | A list, maybe empty. PostgreSQL |
| `sqlc.embed(books)` | A whole table as one field |

[Parameters](/guide/parameters) · [Results](/guide/results)

## Open

```crystal
Library::Store.open(url) { |store| ... }         # opens a pool, closes it after the block

db = DB.open(url)                                # or one pool for the whole app
store = Library::Store::Queries.new(db)
```

[Connections](/guide/connections)

## Call

```crystal
store.get_author?(id: 1)
store.list_authors.each { |author| puts author.name }
store.list_authors { |author| puts author.name } # without building an array
store.create_author(name: "Ada", bio: nil)       # nil must be spelled out
```

## Transactions

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", bio: nil)        # tx, not store
  raise DB::Rollback.new if changed_my_mind      # undo quietly
end

store.transaction(mode: :immediate) { |tx| ... } # SQLite
store.with_transaction(tx)                       # join one you opened
```

[Transactions](/guide/transactions)

## Errors

```crystal
rescue error
  Library::Store.unique_violation?(error)
  Library::Store.deadlock?(error)
  Library::Store.lock_timeout?(error)
```

`DB::NoResultsError` when a strict `:one` finds nothing. [Error Handling](/guide/errors)

## Limits and logs

```crystal
store.with_timeout(2.seconds).list_authors
store.with_cancellation(token).list_authors      # MySQL and SQLite
store.with_observer(observer)                    # query_name, duration, error
```

Each returns a new store and leaves the old one alone. [Timeouts](/guide/timeouts) · [Logging](/guide/observing)

## Settings

```yaml [sqlc.yaml]
options:
  module: Library::Store
  emit_table_models: true                        # AuthorsRow for every SELECT *
  emit_params_struct: true                       # GetAuthorParams as well
  rename: {authors_row: Author}
  nullable_results: {AuthorStats: [average_id]}
  requires: [../types]
  overrides:
    - column: books.price
      crystal_type: ::BigDecimal
      converter: ::Library::PriceConverter
```

[sqlc.yaml](/reference/configuration) · [Custom Types](/reference/types)
