---
description: 用过 Go 版 sqlc？SQL 文件可以原样使用。来看看生成的 Crystal 和你熟悉的 Go 有什么不同。
---

# 从 Go 版 sqlc 过来

还是同一个 sqlc，SQL 文件里的命名、标记和宏都一样，不同的只是生成的代码。

::: code-group

```go [Go]
author, err := q.GetAuthor(ctx, 1)
if errors.Is(err, sql.ErrNoRows) {
    return notFound()
}
if err != nil {
    return err
}
fmt.Println(author.Name)
if author.Bio.Valid {
    fmt.Println(author.Bio.String)
}
```

```crystal [Crystal]
author = store.get_author?(id: 1)
return not_found unless author

puts author.name
if bio = author.bio
  puts bio
end
```

:::

## 有什么不同

- **“查不到”有专门的方法。** `get_author?` 返回 `nil`，`get_author` 抛异常，不用比较错误值。
- **`NULL` 就是 `nil`。** 可空列是 `String?`，没有 `sql.NullString`，编译器会要求你先判断。
- **参数必须带名字。** Go 在参数多时会生成结构体，Crystal 则写成 `store.rename_author(id: 1, name: "Ada")`。
- **`:one` 会检查有没有第二行。** 查到两行时抛异常，而不是返回第一行。
- **每条查询有自己的行类型。** 想像 Go 那样每张表共用一个，打开 [`emit_table_models`](/zh/guide/results#share-one-type-between-queries)。
- **批量操作不走流水线。** `:batchone` 等标记会[逐条执行](/zh/guide/batches#run-a-query-for-each-item)。

## 对照

| 要做的事 | Go | Crystal |
| --- | --- | --- |
| 生成代码 | `sqlc generate` | `crsql generate` |
| 在 CI 里检查 | `sqlc diff` | `crsql check` |
| 创建查询对象 | `db.New(conn)` | `Library::Store::Queries.new(db)` |
| 查一行 | `q.GetAuthor(ctx, id)` → `Author, error` | `store.get_author?(id:)` → 一行或 `nil` |
| 查多行 | `q.ListAuthors(ctx)` → `[]Author, error` | `store.list_authors` → `Array(...)`，或逐行传给代码块 |
| 接入事务 | `q.WithTx(tx)` | `store.with_transaction(tx)` |
| 执行事务 | `Begin`、`defer Rollback`、`Commit` | `store.transaction { \|tx\| ... }` |
| 时限 | `context.WithTimeout` | `store.with_timeout(2.seconds)`，针对[单条语句](/zh/guide/timeouts) |
| 重命名字段 | `rename` | `rename` |
| 改类型 | `overrides` 加 `go_type` | [`overrides`](/zh/reference/types) 加 `crystal_type` |
| 可空类型 | `sql.NullString` 或指针 | `String?` |

## 两种一起用

一份配置可以用同一套 SQL 同时生成 Go 和 Crystal。保留 `gen: go:`，在旁边加上 [`codegen` 条目](/zh/guide/existing-app#_2-point-it-at-your-schema)，`crsql generate` 会一起生成。
