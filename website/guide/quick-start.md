---
description: Go from an empty folder to a typed query on SQLite, one step at a time.
---

# Quick Start

You'll build a tiny library catalog: create an author, list authors, and add a query of your own. It uses SQLite, so there's no server to set up. You need Crystal, [sqlc 1.31.1](/guide/installation#what-you-need) and the `sqlite3` command.

## 1. Create the project

```sh
crystal init app library
cd library
```

Add the driver and crsql to the end of `shard.yml`:

```yaml [shard.yml]
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: ~> 0.24.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

Install them and build the command:

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

## 2. Set up crsql

```sh
bin/crsql init --engine sqlite --module Library::Store
```

It writes three files:

```tree
sqlc.yaml           # Where the SQL is, and where the code goes
db/
  schema.sql        # An example table, authors
  queries.sql       # Four example queries
```

Look at `db/queries.sql`. Each query has a name and a mark that says what it returns:

```sql [db/queries.sql]
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

## 3. Generate

```sh
bin/crsql generate
sqlite3 library.db < db/schema.sql
```

The first command writes `src/db/queries.cr`. The second creates a database with the same table, because crsql reads your schema but never touches a database.

## 4. Call it

```crystal [src/demo.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  store.create_author(name: "Ada", bio: nil)

  store.list_authors.each do |author|
    puts "#{author.id}: #{author.name}"
  end
end
```

```sh
crystal run src/demo.cr
# 1: Ada
```

`ListAuthors` became `list_authors`. Each row is a struct, and `author.name` is a `String` because the column is `NOT NULL`. Every run adds another Ada.

## 5. Add a query

Append this to `db/queries.sql`:

```sql [db/queries.sql]
-- name: SearchAuthors :many
SELECT id, name FROM authors WHERE name LIKE sqlc.arg(pattern) ORDER BY name;
```

```sh
bin/crsql generate
```

There's a new method, with an argument named after `sqlc.arg(pattern)`:

```crystal [src/search.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  store.search_authors(pattern: "A%").each do |author|
    puts author.name
  end
end
```

```sh
crystal run src/search.cr
# Ada
```

These rows have an `id` and a `name` but no `bio`, since you didn't select it. Try `author.bio`, and the program won't compile.

## 6. Break it

In `GetAuthor`, change `name` to `nme` and generate again:

```text
db/queries.sql:7:12: column "nme" does not exist
```

The mistake never became code. Change it back.

Now forget that a row can be missing:

```crystal [src/broken.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  author = store.get_author?(id: 1)
  puts author.name
end
```

```text
 5 | puts author.name
                 ^---
Error: undefined method 'name' for Nil (compile-time type is (Library::Store::GetAuthorRow | Nil))
```

`get_author?` returns `nil` when there's no such author, and Crystal wants you to say what happens then:

```crystal
if author = store.get_author?(id: 1)
  puts author.name
end
```

## 7. Commit it

Commit `src/db/queries.cr` together with your SQL, and never edit it by hand. In CI, this fails if the two don't match:

```sh
bin/crsql check
# Queries and generated files are up to date.
```

## Where to go next

- **Learn the marks.** [Queries](/guide/queries) explains `:one`, `:many` and the rest.
- **Copy a pattern.** [Query Recipes](/guide/recipes) has filters, pages, upserts and joins.
- **Switch databases.** Set up [PostgreSQL](/guide/postgresql) or [MySQL](/guide/mysql).
- **Look something up.** The [Cheat Sheet](/guide/cheatsheet) has everything on one page.
