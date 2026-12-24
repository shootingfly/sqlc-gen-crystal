---
description: 区分重复数据和死锁，决定哪些该重试，以及写入结果不确定时怎么办。
---

# 错误处理

大部分错误在编译时就暴露了，剩下的只有数据库才能发现。

## 查不到数据

```crystal
store.get_author(id: 999)    # 抛 DB::NoResultsError
store.get_author?(id: 999)   # nil
```

如果查不到是意料之中的事，用带 `?` 的方法，不必写 `rescue`。

## 重复数据

不要先查再插，中间可能有别的请求抢先。直接插入，再处理冲突：

```crystal
begin
  store.create_author(name: "Ada", email: "ada@example.com", bio: nil)
rescue error
  raise error unless Library::Store.unique_violation?(error)
  puts "这个邮箱已被占用"
end
```

或者交给 SQL 处理，用 [`ON CONFLICT`](/zh/guide/recipes#insert-or-update)。

## 是哪一类错误

生成的模块可以判断数据库错误的类别。它看的是错误码，不是错误信息，而且会沿着 `cause` 往下找，所以包装过的错误也能识别：

| | MySQL | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `unique_violation?(error)` 唯一约束冲突 | `1062`、`1586` | `23505` | `2067`、`1555` |
| `deadlock?(error)` 死锁 | `1213` | `40P01` | 始终为否 |
| `lock_timeout?(error)` 锁等待超时 | `1205` | `55P03` | `SQLITE_BUSY`、`SQLITE_LOCKED` |

其他情况要看驱动给出的错误码：

```crystal
rescue error : PQ::PQError
  error.field_message(:code)     # PostgreSQL，如 "23503"
```

| 驱动 | 异常 | 错误码 |
| --- | --- | --- |
| PostgreSQL | `PQ::PQError` | `error.field_message(:code)`，类型 `String?` |
| MySQL | `MySql::Connection::PacketError` | `error.code`，类型 `Int32?` |
| SQLite | `SQLite3::Exception` | `error.extended_code`，类型 `Int32` |

## 死锁后重试 {#retry-a-deadlock}

两个事务互相等待时，数据库会撤销其中一个，而且是整个撤销。要从头再执行一遍：

```crystal
def with_retry(store, attempts = 3, &)
  attempts.times do |attempt|
    begin
      return store.transaction { |tx| yield tx }
    rescue error
      raise error if attempt == attempts - 1 || !Library::Store.deadlock?(error)
      sleep (20 * 2 ** attempt).milliseconds
    end
  end
end

with_retry(store) do |tx|
  tx.rename_author(id: 1, name: "Ada")
  tx.rename_author(id: 2, name: "Grace")
end
```

写入所依赖的数据要在代码块里重新读取，因为它可能已经变了。crsql 自己从不重试。

## 连接断开 {#the-connection-dropped}

如果写入或提交时连接断了，你无法知道数据有没有保存。直接再执行一次，可能会重复写入。

给操作一个自己的唯一键，比如支付单号，并建唯一索引。重试前先查一下，或者直接再插一次，遇到重复就当作成功。[超时](/zh/guide/timeouts)之后也是同样的情况。
