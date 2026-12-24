---
description: 记录每条查询的名字、耗时和错误，或者把数据发给监控系统。
---

# 日志与监控

观察器是一个代码块，每次调用结束后运行，能拿到查询名、耗时，以及可能出现的错误：

```crystal
require "log"

observer = Library::Store::QueryObserver.new do |event|
  Log.info &.emit("query",
    name: event.query_name,
    ms: event.duration.total_milliseconds,
    error: event.error.try(&.class.name))
end

store = Library::Store::Queries.new(db, observer: observer)
store.get_author?(id: 1)
```

`Library::Store.open(url, observer: observer)` 也可以传。

## 事件内容

| | |
| --- | --- |
| `event.query_name` | SQL 里的名字，如 `GetAuthor` |
| `event.duration` | 耗时，`Time::Span` |
| `event.success?` | 是否没有出错 |
| `event.error` | 调用方收到的异常，或 `nil` |

查询名很适合做监控标签：数量固定，而且顺着名字就能找到 SQL。

## 只记录慢查询

```crystal
slow = Library::Store::QueryObserver.new do |event|
  if event.duration > 200.milliseconds
    Log.warn { "#{event.query_name} took #{event.duration.total_milliseconds.round}ms" }
  end
end
```

## 需要知道的

- 耗时是调用方等待的全部时间：取连接、执行查询、读取数据。`:many` 用代码块形式时，还包括你的代码块。和数据库自己的统计对比，就能看出时间花在哪。
- 一次批量操作或导入只产生一个事件。
- `BEGIN` 和 `COMMIT` 没有单独的事件。
- 观察器在调用方的纤程里运行，所以要尽快返回。它自己抛异常，不影响查询结果。
- 记录错误的类名或错误码，不要记录错误信息，里面可能带有你传入的值。

`store.with_observer(nil)` 返回一个不带观察器的 store。
