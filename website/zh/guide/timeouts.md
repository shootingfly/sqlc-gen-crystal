---
description: 给查询设时限，或者从另一个纤程取消它，并了解各数据库能停下什么、不能停下什么。
---

# 超时与取消

时限跟着 store 走。`with_timeout` 返回一个新的 store，所以可以只限制某一次调用：

```crystal
store.with_timeout(2.seconds).list_authors
```

也可以对所有调用生效：

```crystal
store = Library::Store::Queries.new(db, statement_timeout: 5.seconds)
```

`0.seconds` 关闭时限，`nil` 沿用连接本身的设置。时限针对单条语句，所以批量操作里每一项都重新计时。

## 超时后会怎样

```crystal
begin
  store.with_timeout(100.milliseconds).list_authors
rescue error : Library::Store::QueryTimeout   # MySQL 和 SQLite
  puts "太慢了"
end
```

| | 怎么停下 | 异常 |
| --- | --- | --- |
| PostgreSQL | 服务器的 `statement_timeout` | `PQ::PQError`，错误码 `57014` |
| MySQL | 服务器的 `max_execution_time` | `QueryTimeout` |
| SQLite | 查询过程中的回调 | `QueryTimeout` |

## 哪些不包括在内

- **PostgreSQL：** 调用会放在事务里执行，已经在事务里时则用保存点。这会增加往返次数，而且语句必须允许在事务中执行。
- **MySQL：** 只有不写数据的 `SELECT` 才能设时限，其他语句会抛 `ArgumentError`。锁等待请用 `innodb_lock_wait_timeout` 控制。
- **SQLite：** 不包括等待锁的时间，请在[连接地址](/zh/guide/connections#connection-urls)里设置 `busy_timeout`。

等待空闲连接的时间都不计入，它由 `checkout_timeout` 控制。网络耗时也不计入。

## 从另一个纤程取消 {#cancel-from-another-fiber}

在 MySQL 和 SQLite 上，可以用令牌停下正在执行的查询：

```crystal
token = Library::Store::CancellationToken.new

spawn do
  sleep 200.milliseconds
  token.cancel
end

begin
  store.with_cancellation(token).list_authors
rescue Library::Store::QueryCancelled
  puts "已取消"
end
```

每次操作都用新的令牌。PostgreSQL 暂时不支持取消，只能设时限。

在 MySQL 上，取消时会另开一个连接到同一台服务器，执行 `KILL QUERY`。要给它留出连接名额，并确保代理不会把它转到别的服务器。

在 SQLite 上，长查询会占住当前线程，同一线程上的纤程没有机会运行。请从另一个线程或执行上下文取消，或者改用时限。

## 停下之后

如果当时在事务里，就退出事务，重新开始。另外，超时不代表写入没有发生，[先核对](/zh/guide/errors#the-connection-dropped)。
