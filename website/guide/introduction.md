---
description: What crsql does, how it works, what you give up, and whether it fits your project.
---

# Why crsql?

crsql turns SQL files into Crystal methods. You keep writing plain SQL, and the compiler knows what goes into each query and what comes out.

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal
author = store.get_author?(id: 1)   # GetAuthorRow, or nil
```

## The problem it solves

With a database driver alone, you list the types yourself:

```crystal
db.query_one?("SELECT id, name, bio FROM authors WHERE id = $1", 1,
  as: {Int64, String, String?})
```

Nothing checks that list. If someone renames `name`, or makes it nullable, the program still compiles and fails when the query runs.

crsql reads your schema, so it already knows the types. Change the schema, generate again, and every place that no longer fits is a compile error.

## How it works

<Flow>
<FlowStep title="You write SQL" code="schema.sql, queries.sql" note="Tables, and queries with names" />
<FlowStep title="sqlc checks it" note="Finds the type of every column and parameter" />
<FlowStep title="crsql writes Crystal" code="queries.cr" note="A struct and a method per query" />
<FlowStep title="You commit it" note="Your app compiles it like any other file" />
</Flow>

[sqlc](https://sqlc.dev) is a compiler for SQL, and crsql is its plugin for Crystal. Both run on your machine or in CI, never in production. The deployed app contains the generated code and your database driver, and nothing else.

## What you give up

- **You write every query.** Even the simplest read is a few lines in a file. In return, the SQL in your repository is the SQL that runs.
- **A query's shape is fixed.** Optional filters [work well](/guide/recipes#optional-filters). A different sort column or another join is a different query.
- **Rows don't know each other.** There are no associations and no lazy loading. You [load related rows](/guide/recipes#load-related-rows) yourself.
- **There's a step to remember.** After changing SQL, run `crsql generate`. [`crsql check`](/reference/cli#crsql-check) catches it in CI if you forget.
- **sqlc has to understand the query.** Now and then it needs [a cast](/guide/results#when-the-type-is-wrong) to find the right type.

It fits applications whose authors like SQL and want errors early. It's a poor fit if you build queries at runtime, as a report builder does, or want an object for each table with callbacks and associations. crsql doesn't run migrations either: use any tool you like.

## Start here

<div class="card-grid">
<a class="card link" href="./quick-start">

**Quick Start** →

A new project, on SQLite, with no server to set up.

</a>
<a class="card link" href="./existing-app">

**Existing App** →

Keep your schema or migrations, and add crsql beside them.

</a>
<a class="card link" href="../compare/sqlc-go">

**Coming From sqlc for Go** →

What stays the same and what changes.

</a>
</div>
