---
layout: home
title: crsql — Write SQL. Call typed Crystal.
titleTemplate: false

hero:
  name: crsql
  text: Write SQL. Call typed Crystal.
  tagline: Name a query, run one command, and call it as a Crystal method. Its arguments and results are checked against your schema for PostgreSQL, MySQL and SQLite.
  image:
    src: /logo.svg
    alt: crsql
  actions:
    - theme: brand
      text: Get Started
      link: /guide/quick-start
    - theme: alt
      text: Why crsql?
      link: /guide/introduction
    - theme: alt
      text: GitHub
      link: https://github.com/shootingfly/sqlc-gen-crystal
---

<div class="home-section home-first">

## From a query to a method

<p class="home-lead">You write the table and the query. <code>crsql generate</code> writes the method, with the types your columns already have.</p>

<div class="home-split">
<div class="home-tree">

```tree
db/
  schema.sql        # you
  queries.sql       # you
sqlc.yaml
src/
  db/
    queries.cr      # crsql
  app.cr            # you
```

</div>
<div class="home-code">

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal [src/app.cr]
require "./db/queries"

Library::Store.open(ENV["DATABASE_URL"]) do |store|
  if author = store.get_author?(id: 1)   # a row, or nil
    puts author.name                     # String
    puts author.bio || "No bio yet"      # String | Nil
  end
end
```

</div>
</div>
</div>

<div class="home-section">

## Mistakes stop the build

<p class="home-lead">A misspelled column fails when you generate. A forgotten <code>nil</code> fails when you compile. Neither waits for a user to find it.</p>

::: code-group

```text [A column that doesn't exist]
$ bin/crsql generate
db/queries.sql:7:12: column "nme" does not exist
```

```text [A row that may be missing]
 5 | puts author.name
                 ^---
Error: undefined method 'name' for Nil (compile-time type is (Library::Store::GetAuthorRow | Nil))
```

```text [An argument of the wrong type]
 3 | store.get_author?(id: "1")
           ^----------
Error: no overload matches 'Library::Store::Queries#get_author?', id: String
```

```text [Code that's out of date]
$ bin/crsql check
crsql: Generated file is missing or out of date: /home/ada/library/src/db/queries.cr
crsql: Run crsql generate and commit the generated files.
```

:::

</div>

<div class="home-section">

## What's in the box

<div class="card-grid home-features">
<a class="card" href="./guide/queries">
<img src="/icons/shield.svg" alt="" width="24" height="24">

**Typed queries**

One row, many rows, a count or nothing. You say which, next to the SQL.

</a>
<a class="card" href="./reference/support">
<img src="/icons/database.svg" alt="" width="24" height="24">

**Three databases**

PostgreSQL, MySQL and SQLite, each with its own types and its own SQL.

</a>
<a class="card" href="./guide/transactions">
<img src="/icons/layers.svg" alt="" width="24" height="24">

**Transactions**

A block that commits or rolls back. Nested blocks use savepoints.

</a>
<a class="card" href="./guide/batches">
<img src="/icons/queue.svg" alt="" width="24" height="24">

**Bulk import**

Stream rows into PostgreSQL with <code>COPY</code>.

</a>
<a class="card" href="./guide/errors">
<img src="/icons/route.svg" alt="" width="24" height="24">

**Named errors**

Ask whether it was a duplicate, a deadlock or a lock timeout.

</a>
<a class="card" href="./guide/timeouts">
<img src="/icons/server.svg" alt="" width="24" height="24">

**Timeouts**

Give one call its own limit, or cancel it from another fiber.

</a>
<a class="card" href="./guide/observing">
<img src="/icons/terminal.svg" alt="" width="24" height="24">

**Query logs**

Every call reports its name, its duration and its error.

</a>
<a class="card" href="./reference/types">
<img src="/icons/book.svg" alt="" width="24" height="24">

**Your own types**

Read a column straight into a type from your application.

</a>
</div>

</div>

<div class="home-section home-start">

## Try it now

With Crystal, [sqlc](/guide/installation#what-you-need) and SQLite installed, you're a few minutes from a typed query.

[Run your first query →](/guide/quick-start){.home-cta}

</div>
