---
description: What crsql's error messages mean and how to fix them.
---

# Troubleshooting

Find the message you got. The first group appears when you generate, the second when your program runs.

## While generating

### `sqlc was not found`

[sqlc](/guide/installation#what-you-need) isn't installed, or isn't on your `PATH`. Check with `sqlc version`.

### `column "nme" does not exist`

The numbers in front of it are the file, line and column of your query. If the column does exist, the file in `schema:` is out of date. sqlc reads that file, not your database.

### `Unsupported MySQL database type "any"`

sqlc couldn't work out the type of a parameter or a column. The PostgreSQL and SQLite messages look alike. [Add a cast](/guide/parameters#tell-sqlc-the-type). For a type crsql has no mapping for, [choose one](/reference/types).

### `Use :one or :many for statements with result columns`

The statement returns rows, as with `RETURNING`, but its mark is `:exec` or a relative. Change the mark, or remove the `RETURNING`.

### `specifies parameter ":many" without containing a RETURNING clause`

The opposite: `:one` or `:many` on a statement that returns nothing. Use `:exec` or `:execrows`, or add a `RETURNING`.

### `duplicate query name`

Two queries in the same set have the same name, perhaps in different files. Rename one.

### `Query method "..." is duplicated or reserved`

The name becomes a method the store already has. `Transaction`, for one, is taken. Rename the query.

### `No crsql codegen entry found`

In `sqlc.yaml`, the plugin's `cmd` must be a program called `crsql`, and a `codegen` entry must use that plugin's `name`.

### `Generated file is missing or out of date`

That's `crsql check` doing its job. Run `crsql generate` and commit. If it keeps coming back, someone is using another version of crsql or sqlc.

## While running

### A result raises although the query is right

The value is `NULL` and the type says it can't be. It's nearly always an aggregate over no rows, or the far side of a `LEFT JOIN`. Use [`nullable_results`](/guide/results#when-the-type-is-wrong).

### `sqlc.slice parameter ids must not be empty`

SQL has no `IN ()`. [Check for an empty list](/guide/parameters#lists) before the call.

### `no such table` on SQLite

The program opened another file, probably in another folder, and SQLite created it empty. Use an absolute path.

### `Illegal mix of collations`, or `?` instead of text, on MySQL

The database, the schema import and the connection don't agree on a character set. [Set all three](/guide/mysql#start-a-project). Text already stored as `?` is lost and has to be loaded again.

### `full authentication requires an encrypted or Unix-socket connection`

MySQL won't send a password in the open. [Turn on encryption](/guide/mysql#sign-in-and-encryption).

### Requests wait for a connection

All connections are taken. Look for transactions that call other services, slow blocks in `:many` queries, and calls on `store` inside a transaction, which need a second connection.

## Still stuck?

[Open an issue](https://github.com/shootingfly/sqlc-gen-crystal/issues) with the query, its tables and the output of `crsql --version` and `sqlc version`.
