---
description: 一页看完 crsql：命令、标记、宏、调用、事务、错误和配置。
outline: [2, 2]
---

# 速查表

知道要做什么、只是忘了怎么写时看这里。每一节都链接到详细说明。

## 命令

| | |
| --- | --- |
| `crsql init --engine sqlite --module Library::Store` | 写入 `sqlc.yaml` 和示例 SQL |
| `crsql generate` | 从 SQL 生成 Crystal |
| `crsql check` | 生成的代码过期就失败 |
| `-f config/sqlc.yaml` | 使用其他配置文件 |

[命令](/zh/reference/cli)

## 标记

| | 返回 |
| --- | --- |
| `:one` | `get_author(id:)` 返回一行，没有就抛异常；`get_author?(id:)` 返回一行或 `nil` |
| `:many` | 数组；带代码块时逐行处理 |
| `:exec` | `nil` |
| `:execrows` | 影响的行数，`Int64` |
| `:execlastid` | 新记录的 id，仅 MySQL 和 SQLite |
| `:execresult` | 驱动的 `DB::ExecResult` |
| `:batchone` `:batchmany` `:batchexec` | 对一组输入重复执行同一条查询 |
| `:copyfrom` | 批量导入，仅 PostgreSQL |

[编写查询](/zh/guide/queries) · [批量操作](/zh/guide/batches)

## 在 SQL 里

| | |
| --- | --- |
| `sqlc.arg(name)` | 参数 |
| `sqlc.narg(name)` | 可以为 `NULL` 的参数 |
| `IN (sqlc.slice('ids'))` | 列表，不能为空 |
| `= ANY(sqlc.arg(ids)::bigint[])` | 列表，可以为空，仅 PostgreSQL |
| `sqlc.embed(books)` | 把整张表放进一个字段 |

[参数](/zh/guide/parameters) · [结果](/zh/guide/results)

## 打开

```crystal
Library::Store.open(url) { |store| ... }         # 打开连接池，代码块结束时关闭

db = DB.open(url)                                # 或者整个应用共用一个连接池
store = Library::Store::Queries.new(db)
```

[连接](/zh/guide/connections)

## 调用

```crystal
store.get_author?(id: 1)
store.list_authors.each { |author| puts author.name }
store.list_authors { |author| puts author.name } # 不构建数组
store.create_author(name: "Ada", bio: nil)       # nil 也要写出来
```

## 事务

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", bio: nil)        # 用 tx，不是 store
  raise DB::Rollback.new if changed_my_mind      # 安静地回滚
end

store.transaction(mode: :immediate) { |tx| ... } # SQLite
store.with_transaction(tx)                       # 接入已打开的事务
```

[事务](/zh/guide/transactions)

## 错误

```crystal
rescue error
  Library::Store.unique_violation?(error)
  Library::Store.deadlock?(error)
  Library::Store.lock_timeout?(error)
```

不带 `?` 的 `:one` 方法查不到数据时，抛 `DB::NoResultsError`。[错误处理](/zh/guide/errors)

## 时限与日志

```crystal
store.with_timeout(2.seconds).list_authors
store.with_cancellation(token).list_authors      # MySQL 和 SQLite
store.with_observer(observer)                    # 查询名、耗时、错误
```

每个方法都返回新的 store，原来的不变。[超时](/zh/guide/timeouts) · [日志](/zh/guide/observing)

## 配置

```yaml [sqlc.yaml]
options:
  module: Library::Store
  emit_table_models: true                        # 所有 SELECT * 共用 AuthorsRow
  emit_params_struct: true                       # 同时生成 GetAuthorParams
  rename: {authors_row: Author}
  nullable_results: {AuthorStats: [average_id]}
  requires: [../types]
  overrides:
    - column: books.price
      crystal_type: ::BigDecimal
      converter: ::Library::PriceConverter
```

[sqlc.yaml](/zh/reference/configuration) · [自定义类型](/zh/reference/types)
