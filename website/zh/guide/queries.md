---
description: 给查询命名，说明它返回什么，然后调用——crsql 支持的所有查询种类。
---

# 编写查询

一条查询由注释和语句组成。注释里写名字和标记，标记决定方法返回什么。

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

`GetAuthor` 会变成 `store.get_author`。每条语句以分号结尾，同一个模块里的查询不能重名。

::: details 本手册用到的表
示例使用 PostgreSQL。其他数据库有细微差别，会在相关位置注明。

```sql [db/schema.sql]
CREATE TYPE book_status AS ENUM ('draft', 'published', 'out-of-print');

CREATE TABLE authors (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name text NOT NULL,
  email text UNIQUE,
  bio text
);

CREATE TABLE books (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  author_id bigint NOT NULL REFERENCES authors(id),
  title text NOT NULL,
  status book_status NOT NULL DEFAULT 'draft',
  tags text[] NOT NULL DEFAULT '{}',
  price numeric(10, 2),
  metadata jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
```
:::

## 一行：`:one`

会得到两个方法：

```crystal
store.get_author(id: 1)    # 一行，或抛 DB::NoResultsError
store.get_author?(id: 1)   # 一行，或 nil
```

“查不到”属于正常情况时用 `get_author?`；查不到就说明有 bug 时用 `get_author`。查到多行时两者都会抛异常，所以漏写 `WHERE` 不会悄悄过去。

哪怕只有一个值，返回的也是一行：

```sql
-- name: CountBooks :one
SELECT count(*) AS total FROM books;
```

```crystal
store.count_books.total
```

## 多行：`:many`

```sql
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

```crystal
authors = store.list_authors            # 数组，可能为空

store.list_authors do |author|          # 或者逐行处理
  puts author.name
end
```

代码块形式不会把全部结果放进数组，适合结果很多的情况。它会占用连接直到代码块结束，中途可以 `break`。不要在代码块里用同一个连接执行别的查询：在事务里，请用数组形式。

## 新增一行

在 PostgreSQL 和 SQLite 上，`RETURNING` 会把新记录直接返回：

```sql
-- name: CreateAuthor :one
INSERT INTO authors (name, email, bio)
VALUES (sqlc.arg(name), sqlc.narg(email), sqlc.narg(bio))
RETURNING id, name, email, bio;
```

```crystal
author = store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
author.id
```

MySQL 没有 `RETURNING`，用 `:execlastid` 取得新 id：

```sql
-- name: CreateAuthor :execlastid
INSERT INTO authors (name, email, bio)
VALUES (sqlc.arg(name), sqlc.narg(email), sqlc.narg(bio));
```

```crystal
id = store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
author = store.get_author(id: id)
```

## 修改多行：`:execrows`

返回影响的行数，类型是 `Int64`：

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
if store.rename_author(id: 1, name: "Ada Lovelace") == 0
  puts "没有这个作者"
end
```

::: warning 在 MySQL 上
如果 `UPDATE` 没有改变任何值，这一行算作 `0`。要判断记录是否存在，请查一次。
:::

## 只执行：`:exec`

```sql
-- name: DeleteAuthor :exec
DELETE FROM authors WHERE id = sqlc.arg(id);
```

方法返回 `nil`，出错时照样抛异常。

## 全部标记

| 标记 | 返回 | 数据库 |
| --- | --- | --- |
| `:one` | 一行。带 `?` 的方法在没有数据时返回 `nil` | 全部 |
| `:many` | 行的数组，或逐行传给代码块 | 全部 |
| `:exec` | `nil` | 全部 |
| `:execrows` | 影响的行数，`Int64` | 全部 |
| `:execresult` | 驱动的 `DB::ExecResult` | 全部 |
| `:execlastid` | 最后插入的 id，`Int64` | MySQL、SQLite |
| `:batchone`、`:batchmany`、`:batchexec` | [每份输入一个结果](/zh/guide/batches#run-a-query-for-each-item) | 全部，仅在 PostgreSQL 上测试过 |
| `:copyfrom` | [导入的行数](/zh/guide/batches#import-many-rows) | PostgreSQL |

会返回列的语句，必须用能返回行的标记。`INSERT ... RETURNING` 配 `:exec`，生成时就会报错。

## 给查询写说明

名字下面的注释会变成方法的文档，编辑器里能直接看到：

```sql
-- name: GetAuthor :one
-- 按 id 查找作者。
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

打开 [`emit_sql_as_comment`](/zh/reference/configuration#options) 后，SQL 也会一起写进去。
