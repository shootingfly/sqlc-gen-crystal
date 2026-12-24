---
description: 日常查询的 SQL 和 Crystal 写法：可选条件、分页、插入或更新、部分更新、计数和关联数据。
---

# 查询示例

每个示例包括一条查询和对应的调用，中间运行一次 `crsql generate`。示例使用 PostgreSQL 和[这些表](/zh/guide/queries)，其他数据库要改的地方会注明。

## 给了什么条件就按什么筛选 {#optional-filters}

一条查询就能覆盖所有组合，参数为 `NULL` 时跳过对应条件：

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

在 SQLite 上，把 `::text` 换成 `CAST(sqlc.narg(title) AS TEXT)`，把 `ILIKE` 换成 `LIKE`。在 MySQL 上，每次用到参数都要加类型转换，而且[每处都是单独的参数](/zh/guide/parameters#mysql)。

## 分页

按页码：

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

按上一页的最后一行，翻多少页都一样快：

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

## 插入或更新 {#insert-or-update}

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

`email` 列本身可以为 `NULL`，加上类型转换后，参数就成了必填的 `String`。

想保留已有记录，就用 `DO NOTHING` 和带 `?` 的方法，返回 `nil` 说明已经存在：

```sql
-- name: AddAuthorOnce :one
INSERT INTO authors (name, email)
VALUES (sqlc.arg(name), sqlc.arg(email)::text)
ON CONFLICT (email) DO NOTHING
RETURNING id, name;
```

```crystal
if author = store.add_author_once?(name: "Ada", email: "ada@example.com")
  puts "欢迎，#{author.name}"
end
```

在 MySQL 上，用 `ON DUPLICATE KEY UPDATE` 配 `:execrows`。新增返回 1，有改动返回 2，没有变化返回 0。

## 只改部分列 {#partial-updates}

给每一列传一个标志，区分“没传”和“改成 `NULL`”：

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
  name: nil, name_present: false,   # 名字不变
  bio: nil, bio_present: true)      # 清空简介
```

## 统计关联数量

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

`LEFT JOIN` 配 `count(b.id)` 会保留没有书的作者，数量为 0。

## 加载关联数据 {#load-related-rows}

在循环里逐个查作者的书，有多少作者就要查多少次。改成一次查完，再分组：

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

不管有多少作者，都只查两次。在 MySQL 和 SQLite 上用 [`sqlc.slice`](/zh/guide/parameters#lists)。

## 修改前先锁住这一行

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

事务结束前，其他想锁这一行的人都要等待。SQLite 没有行锁，请用 [`mode: :immediate`](/zh/guide/sqlite#transactions)。
