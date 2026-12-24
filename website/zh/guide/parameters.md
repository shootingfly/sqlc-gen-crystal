---
description: 给查询传值：必填和可空参数、列表、枚举，以及参数记录。
---

# 参数

在 SQL 里给值起个名字，它就成了方法的命名参数。值始终通过绑定传递，从不拼进 SQL，所以不用担心注入。

## 必填：`sqlc.arg`

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
store.rename_author(id: 1, name: "Ada Lovelace")
```

类型来自旁边的列：`id` 是 `Int64`，`name` 是 `String`。参数必须带名字，两个字符串不会传反。

## 可以为 `NULL`：`sqlc.narg`

```sql
-- name: SetBio :execrows
UPDATE authors SET bio = sqlc.narg(bio) WHERE id = sqlc.arg(id);
```

```crystal
store.set_bio(id: 1, bio: nil)
```

`bio` 的类型是 `String?`，但仍然要传。漏写会编译不过，新加的列就不会被悄悄忘掉。

## 告诉 sqlc 类型 {#tell-sqlc-the-type}

有时旁边没有列可以参考，这时加上类型转换：

```sql
-- name: SearchBooks :many
SELECT id, author_id, title
FROM books
WHERE sqlc.narg(title)::text IS NULL OR title ILIKE '%' || sqlc.narg(title) || '%'
ORDER BY id DESC
LIMIT sqlc.arg(row_limit);
```

在 MySQL 和 SQLite 上，分别写成 `CAST(sqlc.narg(title) AS CHAR)` 和 `CAST(sqlc.narg(title) AS TEXT)`。

## 列表 {#lists}

`sqlc.slice` 适用于所有数据库：

```sql
-- name: ListAuthorsByIds :many
SELECT id, name FROM authors WHERE id IN (sqlc.slice('ids')) ORDER BY id;
```

```crystal
store.list_authors_by_ids(ids: [1_i64, 2_i64])
```

列表不能为空，因为 SQL 不允许 `IN ()`。传空列表会抛 `ArgumentError`，所以先判断一下：

```crystal
authors = ids.empty? ? [] of Library::Store::ListAuthorsByIdsRow : store.list_authors_by_ids(ids: ids)
```

PostgreSQL 有更好的写法：把整个数组作为一个值绑定，空数组就是查不到数据：

```sql
-- name: ListBooksByAuthors :many
SELECT id, author_id, title FROM books
WHERE author_id = ANY(sqlc.arg(author_ids)::bigint[])
ORDER BY author_id, id;
```

```crystal
store.list_books_by_authors(author_ids: authors.map(&.id))
```

## 枚举

PostgreSQL 的枚举会变成模块里的 Crystal 枚举。调用时写符号就行：

```sql
-- name: SetStatus :execrows
UPDATE books SET status = sqlc.arg(status) WHERE id = sqlc.arg(id);
```

```crystal
store.set_status(id: 1, status: :published)
store.set_status(id: 1, status: Library::Store::BookStatus::OutOfPrint)
```

写成 `:publishd` 会编译不过。MySQL 的 `ENUM` 则是 `String`。

## MySQL

MySQL 自己的占位符只是一个 `?`，所以有两点不同：

- **同一个名字用两次，就是两个参数。** 第二个会加上编号：`store.search_authors(name: "Ada", name_2: "Ada")`。
- **`LIMIT` 只能用 `?`。** `LIMIT ? OFFSET ?` 对应 `limit:` 和 `offset:`。

## 用记录传参数 {#parameters-as-a-record}

打开 [`emit_params_struct: true`](/zh/reference/configuration#options) 后，有参数的查询也可以接收一个对象：

```crystal
params = Library::Store::GetAuthorParams.new(id: 1_i64)
store.get_author?(params)
```

命名参数的写法不受影响。[批量操作和导入](/zh/guide/batches)不管这个开关，始终用记录。
