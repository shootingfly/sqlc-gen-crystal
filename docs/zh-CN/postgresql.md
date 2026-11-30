# PostgreSQL

[English](../postgresql.md)

PostgreSQL 的功能范围见[数据库功能清单](features.md)。查询标记见[编写查询](queries.md)，生成选项见[生成配置](configuration.md)。

[初始化与建表](#初始化与建表) · [类型范围](#类型范围) · [枚举](#postgresql-枚举) · [时间与数组](#时间与数组) · [语句超时](#语句超时)

## 初始化与建表

在[快速入门第 1 步](quickstart.md#1-初始化应用)改用 `crsql init --engine postgresql`。在 `shard.yml` 添加驱动：

```yaml
dependencies:
  pg:
    github: will/crystal-pg
    version: 0.31.0
```

运行 `shards install` 和 `crsql generate` 后，导出空开发库的连接地址为 `DATABASE_URL`，例如 `postgres://localhost/crsql_dev`。导入示例结构并运行示例：

先把[快速入门示例](quickstart.md#3-运行示例)保存为 `src/demo.cr`。

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f db/schema.sql
crystal run src/demo.cr
```

已有应用见[接入已有项目](quickstart.md#接入已有项目)。

## 类型范围

内置标量包括整数、浮点、布尔、文本、二进制、日期、时间戳、时刻与偏移时刻、唯一标识、文档、精确数值及时间间隔，也包括 `xml` 和 `oid`。精确数值使用 `PG::Numeric`，不降精度为浮点。`time` 和 `timetz` 使用保留原值的专用类型，不虚构日期。

内置数组元素包括整数、浮点、布尔、文本、内部单字符、日期和时间戳、精确数值、唯一标识、二进制、文档、时间间隔、时刻与偏移时刻，以及数据库枚举。对象编号数组、网络地址、范围、向量等尚未映射的类型仍需要合适的类型覆盖、解码器或显式转换。常用类型的细节见 [类型说明](#时间与数组)。

## PostgreSQL 枚举

结构文件中的枚举会按实际使用生成 Crystal 枚举：

```sql
CREATE TYPE author_status AS ENUM ('draft', 'in-progress', 'published');
```

生成模块内提供 `AuthorStatus`，可以直接传给查询参数：

```crystal
status = App::Store::AuthorStatus::InProgress
status.to_db                       # => "in-progress"
App::Store::AuthorStatus.from_db("draft")
```

`to_db` 和 `from_db` 严格保留数据库标签的大小写、空格和标点。Crystal 自带的 `to_s` 返回成员名称，不作为数据库编码使用；生成的查询会自动调用 `to_db`，不会将枚举底层整数发送给数据库。

命名规则：

- 默认模式的 `author_status` 生成 `AuthorStatus`。
- 非默认模式的 `audit.author_status` 生成 `AuditAuthorStatus`。
- 标签转换为合法成员名。例如 `in-progress` 生成 `InProgress`，另一个标签 `in progress` 生成 `InProgress2`。
- 空标签、纯非英文标签等无法直接命名的值使用 `Value` 及数字后缀；也可以始终通过 `from_db` 使用原始标签。
- 枚举名与查询结果类型、共享表记录、内置类型或其他枚举冲突时，生成阶段明确报错。

支持非空枚举、可空枚举、一至六维枚举数组及可空叶元素。一维枚举数组本身可空时，类型为 `Array(AuthorStatus?)?`，二维为 `Array(Array(AuthorStatus?))?`。空数组、空字符串标签、字符串标签 `NULL` 和实际空值互相区分。

非空数组要求实际维数与声明一致，所有下界为 1；空数组不携带维数信息，仍可读取。数据库新增标签后应重新生成代码；未识别标签或人为构造的无效 Crystal 枚举值会报错，不会静默接受。

## 时间与数组

### 没有日期的时刻

| PostgreSQL 类型 | 生成类型 | 含义 |
| --- | --- | --- |
| `time` / `time without time zone` | `TimeOfDay` | 一天内的时刻，保存从午夜起的微秒数 |
| `timetz` / `time with time zone` | `TimeWithZone` | 时刻与固定时区偏移，偏移单位为秒，向东为正 |
| 可空的上述类型 | `TimeOfDay?` / `TimeWithZone?` | 数据库空值映射为 `nil` |

这些类型按需生成在配置的模块中：

```crystal
clock = App::Store::TimeOfDay.new(13, 20, 30, 123456)
clock.microseconds
clock.to_db # => "13:20:30.123456"

end_of_day = App::Store::TimeOfDay.new(24)
end_of_day.to_db # => "24:00:00"

zoned = App::Store::TimeWithZone.new(clock, 8 * 3600)
zoned.time
zoned.offset_seconds # => 28800
zoned.to_db          # => "13:20:30.123456+08:00:00"
```

`TimeOfDay.new` 参数依次为小时、分钟、秒、微秒，后三项默认零。也可以使用 `from_microseconds(Int64)`。范围包含 `00:00:00` 与 `24:00:00`，精度为微秒；`24:00:00` 后不能再有小数。`TimeWithZone` 保存秒级偏移，绝对值必须小于十六小时。

两种类型都提供 `from_db(Bytes)`、实例 `to_db` 和类型方法 `to_db(value)`，正常查询会自动调用。它们保存时刻原值，不添加虚构日期，也不隐式转换为当前时区。已有 `date`、`timestamp`、`timestamptz` 仍映射为 Crystal `Time`。

语义依据 [PostgreSQL 日期与时间类型](https://www.postgresql.org/docs/16/datatype-datetime.html)。数据库对时间精度的声明和舍入仍由服务器处理；构造器拒绝越界值，不静默截断。

### 数组元素

支持以下元素的一至六维数组：

| PostgreSQL 元素 | 一维生成类型 |
| --- | --- |
| `json` / `jsonb` | `Array(JSON::Any?)` |
| `bytea` | `Array(Bytes?)` |
| `interval` | `Array(PG::Interval?)` |
| `time` | `Array(TimeOfDay?)` |
| `timetz` | `Array(TimeWithZone?)` |

数组本身可空时再追加 `?`；二维数组多套一层 `Array`。叶元素可空，中间子数组不接受 `nil`。PostgreSQL 不强制声明的数组维数。读取时核对实际维数与各维下界，下界必须为一。空数组还原为相应类型的空数组。见 [PostgreSQL 数组说明](https://www.postgresql.org/docs/16/arrays.html)。

文档数组会逐元素序列化为驱动可绑定的文本，读取后还原为 `JSON::Any`。数据库空元素与内容为 `null` 的文档不同：

```crystal
documents = [nil, JSON.parse("null"), JSON.parse(%({"name":"Ada"}))]
# 第一项是数据库空值，第二项是存在的文档，其内容为 null。
```

二进制数组保留任意字节，空二进制值与空元素不同。时间间隔保留月份、天数和微秒，不先折算成固定秒数。普通查询、逐行读取、嵌套结果和批量导入使用一致的编解码规则。

多维字面量的每一层需要一致的 Crystal 元素类型，例如：

```crystal
matrix = [[1, nil], [2, 3] of Int32?]
```

### 其他常用标量

`xml` 使用 `String`，`oid` 使用 `UInt32`；补充 `smallserial`、`serial2` 的小整数别名。它们沿用驱动已经提供的标量读取能力。对象编号数组等未映射元素仍在生成阶段报错。

### 与类型覆盖配合

文档、二进制和时间间隔数组的默认转换器输入为上表中的数组类型；多维数组对应嵌套类型。原始 `time`、`timetz` 标量在现有驱动中以 `Bytes` 读取，内置生成代码负责转换为时间类型。为这些标量配置自定义类型覆盖时，默认 `db_read_type` 为 `Bytes`，自定义转换器负责解码。

提供自定义 `to_db` 后，转换器需返回驱动能够直接绑定的值；例如文档数组应返回序列化后的字符串数组，不能假设驱动能直接编码 `Array(JSON::Any?)`。覆盖和重命名规则见 [类型覆盖](configuration.md#类型覆盖与转换器) 与 [字段重命名](configuration.md#字段与类型重命名)。完整读写示例见 [查询文件](../../examples/postgresql/query.sql) 和 [数据库测试](../../spec/integration/common_types_spec.cr)。

## 语句超时

本节描述 PostgreSQL。MySQL 和 SQLite 的执行控制分别见 [MySQL 超时与取消](mysql.md#执行超时与取消) 和 [SQLite 超时与取消](sqlite.md#执行超时与取消)。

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

### 时间单位与关闭方式

参数使用 Crystal `Time::Span`，单位明确：

| 配置 | 行为 |
| --- | --- |
| `with_timeout(500.milliseconds)` | 每条语句使用五百毫秒限制 |
| `with_timeout(nil)` | 清除该查询对象的覆盖，沿用服务器当前设置 |
| `with_timeout(0.seconds)` | 仅在本次调用中关闭服务器语句超时 |
| `statement_timeout` getter | 返回本对象规范化后的配置；未配置时为 `nil` |

正数时长向上取整到整毫秒，例如一纳秒按一毫秒处理，不会意外变成关闭超时。负数报 `ArgumentError`，超过 PostgreSQL 的最大值 2147483647 毫秒也报错；这些检查在获取或操作连接之前完成。

`nil` 与零不同：如果数据库会话已配置三秒超时，`nil` 继续使用三秒，零则临时关闭它，调用结束后仍恢复三秒。

### 连接与事务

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

### 批量查询、流式读取与导入

- `:batchone`、`:batchmany`、`:batchexec`：每份输入对应的语句单独计时。失败即停，之前成功项目是否保留由调用方外层事务决定。
- `:many` 块形式：限制整条服务器语句，不为每行重新开始计时。提前退出仍由驱动消费、关闭结果集并恢复配置。
- `:copyfrom`：整条 `COPY FROM STDIN` 导入使用一份预算；超时回滚本次导入，恢复原设置。

业务参数名不受影响，包括名为 `statement_timeout` 的参数。查询方法名 `with_timeout` 和 `statement_timeout` 属于生成器保留名称，生成阶段会检查冲突。

### 错误与范围

保留服务器的 `PQ::PQError`。PostgreSQL 的查询取消错误码为 `57014`，语句超时使用该错误码；它也可能表示其他原因的取消，不能单靠这个码区分原因。

这是服务器执行时限，不是整个应用请求的截止时间。它不提供连接池等待、网络故障、参数转换或应用回调的统一截止时间，也不包含主动取消能力。主动取消将在后续独立设计。

行为依据 [PostgreSQL 语句超时](https://www.postgresql.org/docs/16/runtime-config-client.html#GUC-STATEMENT-TIMEOUT)、[事务局部设置与保存点](https://www.postgresql.org/docs/16/sql-set.html) 和 [错误码说明](https://www.postgresql.org/docs/16/errcodes-appendix.html)。完整行为验证见 [数据库测试](../../spec/integration/timeout_spec.cr)。

PostgreSQL 的批量导入和嵌套结果用法见[编写查询](queries.md)。
