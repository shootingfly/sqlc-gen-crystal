---
description: 对一组输入重复执行一条查询，或者用 COPY 把大量数据流式导入 PostgreSQL。
---

# 批量操作与导入

处理大量数据有两种方式：对每一项执行一次查询，或者用 PostgreSQL 的 `COPY` 一次导入。

## 导入大量数据 {#import-many-rows}

往 PostgreSQL 写大量数据，`:copyfrom` 最快：

```sql
-- name: CopyAuthors :copyfrom
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
items = [
  Library::Store::CopyAuthorsParams.new(name: "Ada", bio: nil),
  Library::Store::CopyAuthorsParams.new(name: "Grace", bio: "Wrote the first compiler"),
]
store.copy_authors(items)   # => 2
```

参数可以是任何 `Enumerable`，数据边读边发，不必全部放在内存里。只要有一行失败，就一行都不会导入。

- 语句必须是普通的 `INSERT`，每列对应一个参数。用了表达式、`ON CONFLICT` 或 `RETURNING`，生成时会报错。
- 返回的行数由服务器给出。如果触发器跳过了某些行，会比输入少。
- `Enumerable` 产生数据的过程中，不要在同一个连接上查询。

## 对每一项执行一次查询 {#run-a-query-for-each-item}

批量方法接收一组参数记录，按顺序为每一项返回一个结果：

```sql
-- name: GetAuthors :batchone
SELECT id, name FROM authors WHERE id = sqlc.arg(id);

-- name: ListTitles :batchmany
SELECT title FROM books WHERE author_id = sqlc.arg(author_id) ORDER BY id;

-- name: RenameAuthors :batchexec
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
params = [1_i64, 999_i64].map { |id| Library::Store::GetAuthorsParams.new(id) }
store.get_authors?(params)   # => [GetAuthorsRow, nil]
```

| 标记 | 返回 | 带代码块时 |
| --- | --- | --- |
| `:batchone` | `Array(Row)`，缺一行就抛异常 | 一行 |
| `:batchone` 的 `?` 方法 | `Array(Row?)` | 一行或 `nil` |
| `:batchmany` | `Array(Array(Row))` | 每一项对应的数组 |
| `:batchexec` | `Array(DB::ExecResult)` | 执行结果 |

各项依次执行，每一项都要往返数据库一次。它省的是循环代码，不是时间。遇到第一个错误就停下，之前执行的会保留。想要全部撤销，就包一层事务：

```crystal
store.transaction do |tx|
  tx.rename_authors([
    Library::Store::RenameAuthorsParams.new(name: "Ada", id: 1_i64),
    Library::Store::RenameAuthorsParams.new(name: "Grace", id: 2_i64),
  ])
end
```

## 在 MySQL 和 SQLite 上

没有 `:copyfrom`。在一个事务里插入，比每行单独提交快得多：

```crystal
store.transaction do |tx|
  names.each { |name| tx.create_author(name: name, bio: nil) }
end
```

批量标记在这两种数据库上也能生成代码，但 crsql 还没有对应的数据库测试，使用前请自己测一下。
