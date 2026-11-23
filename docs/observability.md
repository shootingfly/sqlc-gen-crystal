# 查询观测回调

通过可选的 `QueryObserver` 接收每次生成查询方法的执行事件。无需修改驱动，也不依赖外部日志或监控库。

```crystal
observer = App::Store::QueryObserver.new do |event|
  Log.info &.emit("Query completed",
    query_name: event.query_name,
    duration_ms: event.duration.total_milliseconds,
    error_type: event.error.try(&.class.name))
end

App::Store.open(ENV["DATABASE_URL"], observer: observer) do |queries|
  queries.get_author?(id: 1_i64)
end
```

也可直接构造查询对象或从已有对象派生：

```crystal
queries = App::Store::Queries.new(db, observer: observer)
observed = queries.with_observer(observer)
plain = observed.with_observer(nil)
```

默认 `observer: nil`，不调用时钟、不创建事件，也不自动输出查询日志。`with_observer` 返回新对象，保留原连接、事务和超时配置。`with_timeout`、`with_transaction`、`transaction` 和嵌套事务继承当前回调。`observer` getter 可以读取当前配置。

回调类型和事件类型属于生成模块；不同模块的 `QueryEvent` 是独立类型。可将共用的日志逻辑写成接受事件的泛型方法，再分别配置各模块的回调。

查询方法名 `observer`、`with_observer` 以及生成类型 `QueryEvent`、`QueryObserver` 为保留名称，命名冲突会在生成阶段报错。

## 事件内容

| 字段或方法 | 含义 |
| --- | --- |
| `query_name : String` | 查询声明中的原始名称，例如 `GetAuthor` |
| `duration : Time::Span` | 本次方法执行的应用侧耗时 |
| `error : Exception?` | 原本会向调用方抛出的异常对象；未抛异常时为 `nil` |
| `success? : Bool` | 等价于 `error.nil?` |

严格方法、可空方法、关键字调用和参数记录调用都使用相同的原始查询名。字段和类型重命名不会改变该名称，参数记录重载也不会重复发送事件。

事件不携带参数、结果数据或查询语句；本功能不自动记录参数值。原始异常可能含数据库返回的值或错误细节，示例只记录异常类型。驱动已有的调试日志由应用自己的日志配置管理。

可空查询返回 `nil`、空结果、空批次及正常的提前退出均表示没有异常。`success?` 不表示返回了记录、处理完所有行或外层事务最终已提交。

## 计时范围

使用 Crystal 的单调时钟 `Time.instant`，避免系统时间调整影响耗时。回调在方法执行及资源清理结束后同步调用，调用回调前就确定 `duration`，因此回调本身的执行时间不计入事件耗时。依据 [Crystal 时间说明](https://crystal-lang.org/api/1.22.0/Time.html)。

计时包含动态列表展开、参数转换、连接池等待、网络通信、结果读取和转换，以及本次查询触发的超时设置、恢复、事务或保存点处理。它不是纯数据库服务器执行时间。

调用方构造参数对象或求值方法参数的时间不在计时范围内；查询对象创建、外层事务的最终提交和回滚也不在范围内。

不同方法的事件粒度：

| 方法 | 事件范围 |
| --- | --- |
| 普通查询和执行方法 | 每次调用一次，包含完整结果读取与数量检查 |
| `:many` 块形式 | 每次调用一次，包含块内业务处理；`break`、非局部 `return` 和异常均通知 |
| 批量查询的数组或块形式 | 整批调用一次，包含输入枚举、每条语句和结果回调；失败时包含已执行的部分 |
| `:copyfrom` | 整次导入一次，包含源枚举、转换、发送和事务清理 |

批量查询的服务器超时仍按每份输入独立计时，观测耗时统计整批。超时辅助语句和事务控制语句不产生额外查询事件。嵌套调用生成查询方法时，各自产生事件，外层耗时包含内层调用，因此这些时间不能简单相加。

## 错误与回调边界

查询、转换、数量检查、输入枚举或业务块抛异常时，事件保存同一个异常对象，原异常继续向调用方抛出。`COPY` 中显式的 `DB::Rollback` 沿用既有约定返回零，该次事件没有错误；普通查询向外传播的回滚信号则记录为错误。

回调自身抛异常时，保留原查询返回值或异常，并尝试通过 `crsql.observer` 日志源输出警告。警告仅包含查询名和回调异常的类型，不包含参数或异常消息；同步日志写入抛出的错误也会隔离。

回调应尽快返回。它同步运行，会增加调用方的实际等待时间；需要异步记录时，可由应用将事件转交给自己的队列。回调在执行查询的同一条纤程上运行，共享可变状态的并发策略由应用负责。

回调内调用同一个带观测的查询对象会递归触发观测。如需在回调里查询，使用 `with_observer(nil)` 派生对象，并按应用自己的连接和事务安排执行。

完整示例见 [查询日志示例](../examples/postgresql/observe.cr)，行为验证见 [观测回调测试](../spec/integration/observer_spec.cr)。
