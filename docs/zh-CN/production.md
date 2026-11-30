# 生产接入指南

[English](../production.md) · [中文首页](README.md)

先核对所需功能与数据库版本。连接池大小、并发量、查询数据分布和部署配置应按应用自己的负载验证。见[数据库功能清单](features.md)和[发布验证记录](release-verification.md)。

[部署检查](#部署前检查) · [事务与执行控制](#事务与执行控制) · [查询观测](#查询观测) · [排查与回滚](#排查与回滚)

## 部署前检查

- [ ] 固定 crsql、sqlc、Crystal 和数据库驱动版本，提交依赖锁文件及生成代码。编译与部署使用兼容的驱动和原生库。
- [ ] 用项目自己的工具执行迁移。滚动部署期间须验证新旧应用都能访问对应结构。
- [ ] 运行 `crsql check`、编译应用，再用专用库测试实际查询。覆盖空结果、可空字段、金额与主键边界、时区和冲突写入。
- [ ] 模拟锁等待、断线、超时与提交失败。MySQL 和 SQLite 生成代码会适配进程内驱动，也应验证直接调用驱动的代码。
- [ ] 用有代表性的并发和数据规模检查连接池等待、锁竞争、耗时及内存。逐步放量并按查询名监控。

## 事务与执行控制

`App::Store.open` 在块退出时关闭连接池。长期运行的服务可在启动时创建连接池，传给 `Queries.new(db)`，并在服务关闭时释放。用 `Queries.new(transaction)` 或 `with_transaction(transaction)` 接入已有事务。

```crystal
queries.transaction do |tx|
  tx.create_author(name: "Ada", bio: nil)
  tx.transaction do |nested|
    nested.create_author(name: "Grace", bio: nil)
  end
end
```

事务内通过块收到的 `tx` 或 `nested` 执行查询。内层在同一连接上创建保存点。离开事务后，相关查询对象的使用期也随之结束。

| 数据库 | 执行控制 |
| --- | --- |
| PostgreSQL | 语句超时用服务器设置，现有事务上使用保存点。见[单次超时](postgresql.md#语句超时)。 |
| MySQL | 正数超时只适用于符合条件的只读语句。取消另开控制连接，必须抵达同一台服务器。见[超时与取消](mysql.md#执行超时与取消)。 |
| SQLite | 使用进度回调。锁等待由 `busy_timeout` 单独配置。见[超时与取消](sqlite.md#执行超时与取消)。 |

请求超时后，数据库语句仍可能完成。写入或提交期间断线时，先用业务编号或幂等键在新事务中核对结果，再决定是否重试。MySQL 死锁或整事务回滚后要从事务开头重新读取并计算。SQLite 扩展错误码 `517` 需要新事务和新快照，重开保存点仍会保留旧快照。重试次数应设上限，对外副作用放在成功提交后。

## 查询观测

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

### 事件内容

| 字段或方法 | 含义 |
| --- | --- |
| `query_name : String` | 查询声明中的原始名称，例如 `GetAuthor` |
| `duration : Time::Span` | 本次方法执行的应用侧耗时 |
| `error : Exception?` | 原本会向调用方抛出的异常对象；未抛异常时为 `nil` |
| `success? : Bool` | 等价于 `error.nil?` |

严格方法、可空方法、关键字调用和参数记录调用都使用相同的原始查询名。字段和类型重命名不会改变该名称，参数记录重载也不会重复发送事件。

事件不携带参数、结果数据或查询语句；本功能不自动记录参数值。原始异常可能含数据库返回的值或错误细节，示例只记录异常类型。驱动已有的调试日志由应用自己的日志配置管理。

可空查询返回 `nil`、空结果、空批次及正常的提前退出均表示没有异常。`success?` 不表示返回了记录、处理完所有行或外层事务最终已提交。

### 计时范围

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

### 错误与回调边界

查询、转换、数量检查、输入枚举或业务块抛异常时，事件保存同一个异常对象，原异常继续向调用方抛出。`COPY` 中显式的 `DB::Rollback` 沿用既有约定返回零，该次事件没有错误；普通查询向外传播的回滚信号则记录为错误。

回调自身抛异常时，保留原查询返回值或异常，并尝试通过 `crsql.observer` 日志源输出警告。警告仅包含查询名和回调异常的类型，不包含参数或异常消息；同步日志写入抛出的错误也会隔离。

回调应尽快返回。它同步运行，会增加调用方的实际等待时间；需要异步记录时，可由应用将事件转交给自己的队列。回调在执行查询的同一条纤程上运行，共享可变状态的并发策略由应用负责。

回调内调用同一个带观测的查询对象会递归触发观测。如需在回调里查询，使用 `with_observer(nil)` 派生对象，并按应用自己的连接和事务安排执行。

完整示例见 [查询日志示例](../../examples/postgresql/observe.cr)，行为验证见 [观测回调测试](../../spec/integration/observer_spec.cr)。

## 排查与回滚

- 找不到 sqlc 或插件时，在生成环境运行 `sqlc version` 和 `crsql --version` 检查命令是否可用。见[工具配置](quickstart.md#工具配置)。
- 生成结果过期时，使用锁定版本和同一份配置重新运行 `crsql generate`，审查并提交差异。
- 遇到解码或空值错误时，核对实际列类型、查询表达式和生成字段。必要时增加显式转换或 `nullable_results`。
- 池等待时间过长时，检查长事务及未释放结果。观测耗时包含连接池等待和逐行块处理，可结合数据库侧指标定位。
- 回滚应用时一起恢复对应的生成代码，并确认数据库结构兼容旧版本。涉及数据库上的变更时，按项目的迁移回滚流程处理。
