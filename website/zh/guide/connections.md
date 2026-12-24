---
description: 在脚本里打开 store，或者在长期运行的应用里共用一个连接池。
---

# 连接

生成的模块里有两样东西要知道：`Store.open` 在代码块范围内打开数据库，`Store::Queries` 则是带有你那些查询方法的对象。

## 在脚本里

```crystal
Library::Store.open(ENV["DATABASE_URL"]) do |store|
  store.list_authors
end
```

代码块结束时，连接池随之关闭。

## 在服务里

应用启动时创建一个连接池，全程共用：

```crystal
db = DB.open(ENV["DATABASE_URL"])
store = Library::Store::Queries.new(db)

at_exit { db.close }
```

基于连接池的 store 可以放心给多个纤程使用，每次调用取一个连接，用完归还。[Runcobo](https://runcobo.github.io/runcobo/guide/database) 会替你配好这些。

## 连接地址 {#connection-urls}

| | |
| --- | --- |
| PostgreSQL | `postgres://app:password@localhost/library` |
| MySQL | `mysql://app:password@localhost/library?encoding=utf8mb4_unicode_ci` |
| SQLite | `sqlite3:./library.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal` |

连接池的设置也写在地址里：

| 设置 | 默认值 | |
| --- | --- | --- |
| `initial_pool_size` | `1` | 启动时打开的连接数 |
| `max_pool_size` | `0`，不限制 | 最多同时打开多少连接 |
| `max_idle_pool_size` | `1` | 空闲时保留的连接数 |
| `checkout_timeout` | `5.0` | 等待空闲连接的秒数 |

生产环境要设置 `max_pool_size`，并相应调高 `max_idle_pool_size`，否则繁忙时会不停地开关连接。把所有进程的连接池加起来，总数要低于数据库的上限。

## 使用单个连接

`Queries.new` 也接受单个 `DB::Connection` 或 `DB::Transaction`：

```crystal
db.using_connection do |connection|
  store = Library::Store::Queries.new(connection)
  store.list_authors
end
```

用事务创建的 store，只在事务结束前有效。

## 多个数据库

在 `sqlc.yaml` 里给每个数据库加一个条目，各用各的 `out` 和 `module`。这样会得到多个模块，比如 `Library::Store` 和 `Library::Analytics`，可以同时使用。[看示例](/zh/reference/configuration#several-databases)。
