---
description: 一行数据是什么、可空列怎么处理，以及生成的类型不对时怎么办。
---

# 结果

每条查询都有自己的行类型，查了哪些列，就有哪些字段。

```sql
-- name: GetBook :one
SELECT id, title, price, tags, created_at FROM books WHERE id = sqlc.arg(id);
```

```crystal
book = store.get_book(id: 1)   # Library::Store::GetBookRow
book.title                     # String
book.price                     # PG::Numeric?  这一列可以为 NULL
book.tags                      # Array(String?)
book.created_at                # Time
```

一行数据是不可变的结构体，和连接没有关系。可以保存、传递，store 关闭后也能用。各数据库的类型对照见 [PostgreSQL](/zh/guide/postgresql#types)、[MySQL](/zh/guide/mysql#types) 和 [SQLite](/zh/guide/sqlite#types)。

## 给表达式起名

计算出来的列要起名字，否则没有字段可以调用：

```sql
-- name: CountBooks :one
SELECT count(*) AS total FROM books;
```

## 多条查询共用一个类型 {#share-one-type-between-queries}

默认情况下，`GetAuthor` 返回 `GetAuthorRow`，`ListAuthors` 返回 `ListAuthorsRow`，即使列完全相同。如果你查的是整张表，可以打开 [`emit_table_models`](/zh/reference/configuration#options)：

```yaml [sqlc.yaml]
options:
  module: Library::Store
  emit_table_models: true
  rename:
    authors_row: Author
```

这样，凡是按顺序返回 `authors` 全部列的查询，都返回 `Library::Store::Author`。只查部分列的仍用自己的类型，所以有哪个字段，就说明确实查了哪一列。

## 联表时取整张表

`sqlc.embed` 把一张表的列放进单独的字段：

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

两个字段都是可空的，因为生成器分不清内连接和外连接。内连接（`JOIN`）之后它们一定存在；`LEFT JOIN` 之后，`nil` 表示没有匹配。

联表结果有几行，就返回几行。一位作者有三本书，就会出现三次。

## 类型不对时 {#when-the-type-is-wrong}

大多数表达式 sqlc 都能自己推断。推断不出来，或者推断得太窄时，有两个办法。

**加类型转换**，指定类型：

```sql
-- name: AuthorStats :one
SELECT avg(id)::float8 AS average_id FROM authors;
```

**配置 `nullable_results`**，声明结果可能是 `NULL`。上面这条查询，在表为空时平均值是 `NULL`，但生成的类型是 `Float64`，读取时会抛异常：

```yaml [sqlc.yaml]
options:
  nullable_results:
    AuthorStats: [average_id]
```

这样 `average_id` 就是 `Float64?`。只要表可能为空，`avg`、`sum`、`max` 这类聚合都要检查一下。

想把某一列读成自己的类型，见[自定义类型](/zh/reference/types)。
