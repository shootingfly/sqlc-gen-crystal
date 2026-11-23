# 动态列表、逐行读取与批量操作

## 动态列表

```sql
-- name: FindAuthors :many
SELECT id, name FROM authors
WHERE id IN (sqlc.slice('ids')) AND name <> sqlc.arg(excluded)
ORDER BY id;
```

```crystal
rows = queries.find_authors(ids: [1_i64, 2_i64], excluded: "Hidden")
```

生成的列表参数类型为 `Array(T)`，如果 sqlc 标记元素可空则为 `Array(T?)`。列表本身不接受 `nil` 或空数组；空数组会抛出 `ArgumentError`，不会把 `IN` 或 `NOT IN` 改写成另一种空值语义。可以混用多个列表、标量参数、重复引用同一列表，以及枚举和自定义类型。

生成器只重写真实参数占位符，跳过字符串、引号标识符、美元引号和嵌套注释。扩展后所有值仍通过参数绑定，合计超过 PostgreSQL 的 65535 个绑定参数时提前报错。不同列表长度会产生不同的查询文本。

对于 PostgreSQL，已有 `id = ANY(sqlc.arg(ids)::bigint[])` 也是可用选择：只绑定一个数组，支持空数组，且查询文本固定。`sqlc.slice` 的宏定义见 [sqlc 官方说明](https://docs.sqlc.dev/en/latest/reference/macros.html#sqlc-slice)。

## 逐行读取

所有 `:many` 查询同时支持返回数组和块形式：

```crystal
rows = queries.list_authors

queries.list_authors do |row|
  puts row.name
end
```

块形式逐行解码，正常完成时返回 `nil`，不会保存整个结果数组。`break`、从调用方法中 `return` 或块内抛异常时，驱动仍关闭结果集并释放连接。它沿用查询对象的数据库或事务连接，也支持动态列表、嵌套记录、枚举和类型覆盖。

这不是服务器游标或分页接口；提前退出时驱动可能仍需消费剩余协议数据。同一个结果集尚未关闭时，不要在块中对同一连接发起另一条查询。

## 批量查询

```sql
-- name: BatchCreateAuthors :batchone
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio, active;
```

生成 `BatchCreateAuthorsParams`，按输入顺序执行：

```crystal
items = [
  App::Store::BatchCreateAuthorsParams.new(name: "Ada", bio: nil),
  App::Store::BatchCreateAuthorsParams.new(name: "Grace", bio: "Compiler pioneer"),
]
authors = queries.batch_create_authors(items)

queries.batch_create_authors(items.each) do |author|
  puts author.id
end
```

| 标记 | 数组形式 | 块形式每次收到的值 |
| --- | --- | --- |
| `:batchone` | `Array(Row)` | `Row` |
| `:batchone` 的带 `?` 方法 | `Array(Row?)` | `Row?` |
| `:batchmany` | `Array(Array(Row))` | 当前输入对应的 `Array(Row)` |
| `:batchexec` | `Array(DB::ExecResult)` | `DB::ExecResult` |

输入类型为 `Enumerable(QueryParams)`，包括数组和迭代器。空输入返回空数组，块形式不调用块。无参数查询也生成可用的空参数记录，可用记录个数表达执行次数。

`:batchone` 的严格方法遇零行报错，可空方法返回 `nil`，两种方法遇多行都报错。`:batchmany` 的每份输入保留自己的结果分组；块形式只避免积累整个批次，每一组结果仍是数组。

当前实现逐条发送和执行，不提供流水线或单次网络往返保证。输入、查询、转换器或回调抛异常时，立即停止并向外抛出；已执行项目是否保留由调用方事务决定。需要整批原子性时：

```crystal
queries.transaction do |tx|
  tx.batch_create_authors(items)
end
```

这里的返回与回调约定适配 Crystal；与 sqlc 内置 Go 生成器基于 `pgx` 的批次对象不同。上游标记定义见 [查询标记文档](https://docs.sqlc.dev/en/latest/reference/query-annotations.html)。

## 批量导入

```sql
-- name: CopyAuthors :copyfrom
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
items = [
  App::Store::CopyAuthorsParams.new(name: "Ada", bio: nil),
  App::Store::CopyAuthorsParams.new(name: "Grace", bio: ""),
]
inserted = queries.copy_authors(items.each) # Int64
```

该方法实际使用 `COPY FROM STDIN` 文本导入协议，逐行编码输入，不拼接插入语句，也不将整个输入加载到内存。返回服务器报告的插入行数；触发器跳过部分记录时，返回值可能小于输入数量。空输入返回零。

导入自动使用事务：数据库池或独立连接会开启事务；已有事务对象则创建保存点，始终使用原事务连接。输入枚举、类型转换、编码或服务器导入出错时回滚本次导入，释放保存点并向外抛出异常。若调用方已在事务中，应通过 `Queries.new(tx)` 或 `with_transaction(tx)` 传入事务上下文。仅传入已处于事务中的裸连接，驱动会拒绝再次开启事务。

文本编码区分空值、空字符串和文本 `\N`，转义反斜线、制表符和换行；支持已映射的标量、数组、枚举和自定义 `to_db` 转换。输入枚举器在导入期间不要使用同一连接查询。服务器仍执行默认值、触发器和约束。

`copyfrom` 只接受单行模板 `INSERT INTO table (columns) VALUES (parameters)`。值必须是直接参数，允许参数重排和复用；不接受函数、显式转换、默认值表达式、多行模板、冲突处理或返回列。需要这些语义时使用普通插入或批量标记，生成器不会静默丢弃它们。

导入编码和计数依据 [PostgreSQL 导入协议说明](https://www.postgresql.org/docs/16/sql-copy.html)。生成代码针对已验证的 `crystal-pg` 0.31.0，补充了读取导入完成行数和原始数组数据的驱动方法；应用无需运行 sqlc 或 Go。
