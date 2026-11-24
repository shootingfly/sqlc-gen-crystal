# 服务器端单次超时

本页描述 PostgreSQL。MySQL 和 SQLite 的执行控制分别见 [MySQL 超时与取消](mysql.md#执行超时与取消) 和 [SQLite 超时与取消](sqlite.md#执行超时与取消)。

通过 `with_timeout` 创建带超时配置的查询对象，原对象保持不变：

```crystal
author = queries.with_timeout(2.seconds).get_author(id: 1_i64)

timed = queries.with_timeout(2.seconds)
timed.get_author(id: 1_i64)
timed.list_authors
timed.statement_timeout # => 2.seconds
```

每次调用都会临时设置 PostgreSQL 的 `statement_timeout`。同一个 `timed` 对象调用多次时，每条语句分别计时，不共用一份总预算。

也可以在创建查询对象时配置：

```crystal
queries = App::Store::Queries.new(db, statement_timeout: 2.seconds)
```

该配置属于运行时查询对象，不需要修改生成配置或驱动，现有数据库依赖保持不变。

## 时间单位与关闭方式

参数使用 Crystal `Time::Span`，单位明确：

| 配置 | 行为 |
| --- | --- |
| `with_timeout(500.milliseconds)` | 每条语句使用五百毫秒限制 |
| `with_timeout(nil)` | 清除该查询对象的覆盖，沿用服务器当前设置 |
| `with_timeout(0.seconds)` | 仅在本次调用中关闭服务器语句超时 |
| `statement_timeout` getter | 返回本对象规范化后的配置；未配置时为 `nil` |

正数时长向上取整到整毫秒，例如一纳秒按一毫秒处理，不会意外变成关闭超时。负数报 `ArgumentError`，超过 PostgreSQL 的最大值 2147483647 毫秒也报错；这些检查在获取或操作连接之前完成。

`nil` 与零不同：如果数据库会话已配置三秒超时，`nil` 继续使用三秒，零则临时关闭它，调用结束后仍恢复三秒。

## 连接与事务

开启超时的查询始终在同一条连接上读取原设置、设置限制、执行语句和恢复设置：

- 接收连接池或独立连接时，自动开启事务；成功后提交，异常时回滚本次调用。
- 接收已有事务对象时，在原事务连接上创建保存点。超时或其他异常会回滚本次调用；捕获错误后，外层事务仍可继续使用。
- `transaction`、嵌套事务和 `with_transaction` 继承当前查询对象的超时配置，也可以通过 `with_timeout` 为派生对象重新指定。
- 正常完成、流式读取的 `break` 或调用方的 `return` 都会恢复原配置。查询、解码或回调抛异常时，通过回滚恢复配置。

已有事务应传入事务对象：

```crystal
db.transaction do |transaction|
  tx = queries.with_timeout(2.seconds).with_transaction(transaction)
  tx.get_author(id: 1_i64)
end
```

只传 `transaction.connection` 无法取得原事务上下文，驱动会拒绝再次开启事务；使用 `Queries.new(transaction)` 或 `with_transaction(transaction)`。

如果异常没有被调用方捕获，仍会按正常异常传播规则触发外层事务回滚。超时功能不会让已回滚的数据自动恢复，也不会重试查询。

未配置超时的普通查询保留原执行路径，不额外开启事务或执行配置语句。开启超时会增加事务、保存点及配置读写的往返，并要求目标语句允许在事务中执行。

## 批量查询、流式读取与导入

- `:batchone`、`:batchmany`、`:batchexec`：每份输入对应的语句单独计时。失败即停，之前成功项目是否保留由调用方外层事务决定。
- `:many` 块形式：限制整条服务器语句，不为每行重新开始计时。提前退出仍由驱动消费、关闭结果集并恢复配置。
- `:copyfrom`：整条 `COPY FROM STDIN` 导入使用一份预算；超时回滚本次导入，恢复原设置。

业务参数名不受影响，包括名为 `statement_timeout` 的参数。查询方法名 `with_timeout` 和 `statement_timeout` 属于生成器保留名称，生成阶段会检查冲突。

## 错误与范围

保留服务器的 `PQ::PQError`。PostgreSQL 的查询取消错误码为 `57014`，语句超时使用该错误码；它也可能表示其他原因的取消，不能单靠这个码区分原因。

这是服务器执行时限，不是整个应用请求的截止时间。它不提供连接池等待、网络故障、参数转换或应用回调的统一截止时间，也不包含主动取消能力。主动取消将在后续独立设计。

行为依据 [PostgreSQL 语句超时](https://www.postgresql.org/docs/16/runtime-config-client.html#GUC-STATEMENT-TIMEOUT)、[事务局部设置与保存点](https://www.postgresql.org/docs/16/sql-set.html) 和 [错误码说明](https://www.postgresql.org/docs/16/errcodes-appendix.html)。完整行为验证见 [数据库测试](../spec/integration/timeout_spec.cr)。
