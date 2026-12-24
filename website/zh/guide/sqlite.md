---
description: 在 SQLite 上使用 crsql：连接设置、类型、锁、事务模式和预处理语句。
---

# SQLite

SQLite 不需要服务器，只要有 `libsqlite3` 3.35.0 或更新版本。这里说的是程序链接的库，不是 `sqlite3` 命令显示的版本。`STRICT` 表需要 3.37.0。

## 新建项目

[快速开始](/zh/guide/quick-start)就是一步步做这件事。

## 连接地址

```text
sqlite3:./library.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal&max_pool_size=2
```

| 设置 | 作用 |
| --- | --- |
| `foreign_keys=on` | SQLite 默认不检查外键，要手动打开 |
| `busy_timeout=5000` | 最多等 5 秒锁，而不是立刻失败 |
| `journal_mode=wal` | 有人写入时，其他人仍能读取 |

路径是相对于程序运行目录的。文件不存在时，SQLite 会一声不响地新建一个，所以报 `no such table`，往往是目录不对。

`:memory:` 数据库只属于一个连接。测试时用 `sqlite3::memory:?max_pool_size=1`。

## 类型 {#types}

| SQLite | Crystal |
| --- | --- |
| `INTEGER` 及其他整数类型 | `Int64` |
| `REAL`、`DOUBLE`、`FLOAT` | `Float64` |
| `TEXT`、`VARCHAR` | `String` |
| `BLOB` | `Bytes` |
| `BOOLEAN` | `Bool` |
| `DATETIME`、`TIMESTAMP` | `Time`，精确到毫秒 |
| `DATE` | `String` |

SQLite 允许往整数列里存文本。crsql 读取时会逐个检查，和声明的类型不符就抛异常。

- **`NUMERIC` 和 `DECIMAL`** 没有默认类型。转成 `TEXT` 或 `INTEGER`，或者[指定类型](/zh/reference/types)。
- **更精细的时间：** `sqlite_time_precision: nanoseconds` 会写九位小数。已有数据的格式不会变，如果要按这一列比较或排序，先把旧数据统一格式。
- **`ANY`**（用在 `STRICT` 表里）：把 `crystal_type` 和 `db_read_type` 都设为 `SQLite3::DynamicValue`。

表达式常常需要类型转换：`CAST(count(*) AS INTEGER) AS total`。

## 事务 {#transactions}

同一时刻只能有一个连接写入。先读后写的事务，可能到写的时候才发现被别人抢先，于是失败。如果确定要写，一开始就说明：

```crystal
store.transaction(mode: :immediate) do |tx|
  tx.create_author(name: "Ada", bio: nil)
end
```

| 模式 | |
| --- | --- |
| `:deferred` | 默认，用到时才加锁 |
| `:immediate` | 立刻取得写锁 |
| `:exclusive` | 连读取也挡住，WAL（预写日志）模式除外 |

只有最外层的事务可以指定模式。

## 锁与错误

| `error.extended_code` | 怎么办 |
| --- | --- |
| `5` | 锁被别人占着。调高 `busy_timeout`，或者有限次地重试 |
| `517` | 读到的数据已经过期。整个事务从头再来，或者改用 `:immediate` |
| `2067`、`1555` | 重复数据，`unique_violation?` 两种都能识别 |
| `1299` | 缺少必填值 |

`Library::Store.lock_timeout?(error)` 对 `5` 和 `517` 都返回真。

## 正在使用的语句

一条预处理语句同时只能有一个打开的结果。在 `ListAuthors` 的代码块里，不能用同一个连接再执行 `ListAuthors`，执行其他查询没有问题。
