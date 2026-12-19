# 编写与调用查询

[English](../queries.md) · [中文首页](README.md)

[增删改查](#增删改查) · [查询多行](#查询多行) · [更新并返回记录](#更新并返回记录) · [联表与聚合](#联表与聚合) · [查询标记](#编写查询) · [参数记录](#参数记录) · [动态列表](#动态列表) · [逐行读取](#逐行读取) · [嵌套结果](#嵌套查询结果) · [批量查询](#批量查询) · [批量导入](#批量导入)

## 增删改查

用[快速入门](quickstart.md)中的 `authors` 表演示 CRUD（Create, Read, Update, Delete，增删改查）。初始化已生成 `CreateAuthor`、`GetAuthor` 和 `RenameAuthor`。把[删除查询](#删除)追加到 `db/queries.sql`，然后运行 `crsql generate`。按顺序在快速入门的 `App::Store.open` 块里执行下面的 Crystal 示例。

### 新增

PostgreSQL 和 SQLite 3.35 及以上可用 `:one` 配合 `INSERT ... RETURNING`。生成的方法返回一条有类型的记录，包含 `RETURNING` 列出的字段。见 [PostgreSQL](https://www.postgresql.org/docs/16/dml-returning.html) 和 [SQLite](https://www.sqlite.org/lang_returning.html)。

```sql
-- name: CreateAuthor :one
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio;
```

```crystal
created = queries.create_author(name: "Ada", bio: nil)
id = created.id
```

快速入门里的 `created` 包含 `id`、`name` 和 `bio`。只需要编号时取 `.id` 即可。

MySQL 先用 `:execlastid` 取得自增编号，再把编号传给 [`get_author`](#查询) 读回记录。如果插入和读取需要一起成功，把两次调用放进同一个[事务](production.md#事务与执行控制)。见 [MySQL 插入语法](https://dev.mysql.com/doc/refman/8.4/en/insert.html)。

```sql
-- name: CreateAuthor :execlastid
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));
```

```crystal
id = queries.create_author(name: "Ada", bio: nil)
```

### 查询

后续三个示例在三种数据库上通用。预期恰好一条记录时使用 `:one`。如果允许查不到记录，可以调用 `get_author?`，此时返回 `nil`。

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal
author = queries.get_author(id: id)
puts author.name # Ada
```

### 查询多行

初始化也提供了 `ListAuthors`。`:many` 方法返回数组，查不到记录时返回空数组。

```sql
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

```crystal
authors = queries.list_authors
authors.each { |author| puts author.name }
```

### 更新

使用 `:execrows` 获取受影响行数。

```sql
-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
```

```crystal
updated = queries.rename_author(id: id, name: "Ada Lovelace") # => 1
```

### 更新并返回记录

在 PostgreSQL 和 SQLite 3.35 及以上，把这条查询加到 `db/queries.sql`，再运行 `crsql generate`。`:one` 配合 `UPDATE ... RETURNING` 可以在同一条语句里拿到更新后的字段。见 [PostgreSQL](https://www.postgresql.org/docs/16/dml-returning.html) 和 [SQLite](https://www.sqlite.org/lang_returning.html)。

```sql
-- name: UpdateAuthor :one
UPDATE authors
SET name = sqlc.arg(name)
WHERE id = sqlc.arg(id)
RETURNING id, name, bio;
```

```crystal
updated_author = queries.update_author(id: id, name: "Ada Byron")
puts updated_author.name # Ada Byron
```

没有匹配行时，严格方法抛出 `DB::NoResultsError`。如果允许记录不存在，用 `update_author?` 返回 `nil`。

MySQL 用已有的 `RenameAuthor` 和 `GetAuthor` 先更新再查回。两次调用放在同一个事务里，共用事务连接。

```crystal
updated_author = queries.transaction do |tx|
  tx.rename_author(id: id, name: "Ada Byron")
  tx.get_author(id: id)
end
puts updated_author.try(&.name) # Ada Byron
```

受影响行数为零也可能是名字原本就一样。用查询结果判断记录是否存在。若允许记录不存在，改用 `tx.get_author?(id: id)` 返回 `nil`。见 [MySQL 更新行为](https://dev.mysql.com/doc/refman/8.4/en/update.html)。

### 删除

生成的方法按编号删除记录并返回受影响行数。

```sql
-- name: DeleteAuthor :execrows
DELETE FROM authors WHERE id = sqlc.arg(id);
```

```crystal
deleted = queries.delete_author(id: id) # => 1
```

### 唯一冲突与死锁

生成的模块按数据库错误码判断错误类型，代码不必依赖驱动的报错文本。每个方法也会沿着错误的 cause 往下查：

| 方法 | MySQL | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `Store.unique_violation?(error)` | 1062、1586 | `23505` | 2067、1555 |
| `Store.deadlock?(error)` | 1213 | `40P01` | 不会出现 |
| `Store.lock_timeout?(error)` | 1205 | `55P03` | `SQLITE_BUSY`、`SQLITE_LOCKED` 及其扩展码 |

```crystal
begin
  queries.create_author(name: name, bio: nil)
rescue error
  raise error unless Example::Store.unique_violation?(error)
  queries.find_author_by_name(name: name)
end
```

死锁后数据库已经回滚了整个事务，要从头重跑这个事务。

## 联表与聚合

要统计每位作者的图书数，先把下面的表定义加入 `db/schema.sql`，再在开发数据库中执行同一条建表语句。

```sql
CREATE TABLE books (
  id bigint NOT NULL PRIMARY KEY,
  author_id bigint NOT NULL,
  FOREIGN KEY (author_id) REFERENCES authors(id)
);
```

将下面的查询追加到 `db/queries.sql`，然后运行 `crsql generate`。`LEFT JOIN` 会保留没有图书的作者，`COUNT(b.id)` 对这类作者返回零。

```sql
-- name: ListAuthorBookCounts :many
SELECT a.id AS author_id, a.name AS author_name, COUNT(b.id) AS book_count
FROM authors AS a
LEFT JOIN books AS b ON b.author_id = a.id
GROUP BY a.id, a.name
ORDER BY a.id;
```

```crystal
queries.list_author_book_counts do |row|
  puts "#{row.author_name}: #{row.book_count}"
end
```

生成的结果包含 `author_id`、`author_name` 和 `book_count`。如果只有一位名叫 Ada 的作者，且 `books` 表为空，会打印 `Ada: 0`。块形式每次处理一行，详见[逐行读取](#逐行读取)。

## 编写查询

在查询上方写 `-- name: 查询名 标记`。例如 `-- name: GetAuthor :one` 生成 `queries.get_author` 与 `queries.get_author?`。

| 标记 | 生成方法的结果 |
| --- | --- |
| `:one` | 严格方法要求恰好一行，零行抛 `DB::NoResultsError`。`?` 方法在零行时返回 `nil`。两者均拒绝多行。 |
| `:many` | 返回数组；带块调用逐行处理，返回 `nil`。 |
| `:exec`、`:execrows`、`:execresult` | 分别返回 `nil`、受影响行数和驱动执行结果。 |
| `:execlastid` | MySQL 和 SQLite 的插入编号。PostgreSQL 使用 `INSERT ... RETURNING` 配合 `:one`。 |
| `:batchone`、`:batchmany`、`:batchexec` | 按参数记录逐项执行，收集或逐项返回结果。 |
| `:copyfrom` | PostgreSQL 原生批量导入，返回服务器报告的插入行数。 |

用 `sqlc.arg(name)` 命名参数，`sqlc.narg(name)` 声明可空参数。语法见 [sqlc 查询标记](https://docs.sqlc.dev/en/v1.31.1/reference/query-annotations.html)与 [sqlc 宏](https://docs.sqlc.dev/en/v1.31.1/reference/macros.html)。

## 参数记录

在 [生成配置](configuration.md#插件选项) 开启 `emit_params_struct: true` 后重新生成。以下调用使用快速入门的 `GetAuthor`：

```crystal
input = App::Store::GetAuthorParams.new(1_i64)
author = queries.get_author?(input)
```

构造器按绑定位置接收参数，也可以按名称传参。可空字段仍需显式传 `nil`。重载委托给原关键字方法，因此共享事务、超时、观测和结果数量检查。无参数查询不生成空记录。批量查询和导入始终生成参数记录。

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

## 嵌套查询结果

`sqlc.embed` 将表的完整字段投影成一个嵌套记录，可与普通结果列混用：

```sql
-- name: ListAuthorBooks :many
SELECT sqlc.embed(a), sqlc.embed(b), 99::integer AS marker
FROM authors a
LEFT JOIN books b ON b.author_id = a.id
ORDER BY a.id, b.id;
```

生成接口相当于：

```crystal
struct ListAuthorBooksRow
  getter authors : AuthorsRow?
  getter books : BooksRow?
  getter marker : Int32
end
```

访问时先判断关联记录是否存在：

```crystal
queries.list_author_books.each do |row|
  if book = row.books
    puts book.title
  end
end
```

数据库每行对应一个结果记录。一位作者有多本图书时会返回多行，不会自动把图书聚合成数组。单行查询仍生成严格方法和带 `?` 的可空方法，两者都保留多行检查。

### 类型与命名

- 嵌套记录始终使用稳定的表类型，如 `AuthorsRow`、`BooksRow`，不需要启用 `emit_table_models`。
- 启用 `emit_table_models` 后，可兼容的完整表查询也复用这些类型。关闭时，普通查询仍使用查询专属类型。
- 非默认模式加模式名前缀，例如 `audit.users` 生成 `AuditUsersRow`。类型名称冲突会在生成阶段报错。
- 结果字段使用 sqlc 提供的物理表名。自连接的两个 `authors` 生成 `authors`、`authors_2`；与普通列重名时也按投影顺序添加数字后缀。
- 表内字段保留原表的可空性、枚举及数组映射。类型覆盖按物理模式、表和列匹配，表别名不会改变覆盖规则。

### 外连接与空值

已用真实数据库验证内连接、左外连接、右外连接、全外连接和自连接。

sqlc 1.31.1 的插件消息未区分这些连接的嵌套记录可空性，因此当前全部保守生成 `TableRow?`，内连接也需要检查记录是否为 `nil`。记录存在时，表内原本非空的字段仍为非空类型。

生成器要求嵌套表至少有一列声明为非空。读取时先消费整组可空的原始字段，以其中一列非空字段判断关联是否缺失；整组为空时返回 `nil`。布尔值 `false`、数值零、空字符串和文档中的 `null` 都不会被误判为记录缺失。

只有确认记录存在后才调用枚举解码和自定义转换器；外连接缺失记录不会调用非空转换器。表字段全部可空时，无法可靠区分“没有关联记录”和“存在一条字段全为空的记录”，生成阶段会明确报错。可改用显式字段投影，自行选择存在标识。

### 当前边界

- 仅在查询结果位置支持 `sqlc.embed`，不支持把嵌套记录作为参数。
- 依赖 sqlc 提供的目录和完整物理表字段，不支持任意表达式分组为嵌套记录。
- 使用 `FROM authors a` 等表别名传入 `sqlc.embed(a)`。不要对宏直接写 `sqlc.embed(a) AS author`：sqlc 1.31.1 会错误改写展开后的列引用，不能用这种方式修改结果字段名。
- 不会自动加载关联、管理对象状态或合并多行。

完整查询和测试见 [普通查询示例](../../examples/postgresql/query.sql)、[类型覆盖示例](../../examples/postgresql/typed_queries.sql) 和 [数据库测试](../../spec/integration/embedding_spec.cr)。上游宏语义见 [sqlc 官方文档](https://docs.sqlc.dev/en/latest/reference/macros.html#sqlc-embed)。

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
