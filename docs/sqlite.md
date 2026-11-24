# SQLite 支持

初始化项目：

```sh
crsql init --engine sqlite --module App::Store
```

应用的 `shard.yml` 添加驱动，再运行 `shards install` 和 `crsql generate`：

```yaml
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: ~> 0.24.0
```

现有项目在 `sqlc.yaml` 中设置 `engine: sqlite`。系统需要 SQLite 动态库；使用 `RETURNING` 时 SQLite 版本至少为 3.35。完整配置和生成结果见 [SQLite 示例](../examples/sqlite)。应用运行时不依赖 sqlc 或 Go。

```crystal
require "./src/db/queries"

App::Store.open("sqlite3:./app.db") do |queries|
  author = queries.create_author(name: "Ada", bio: nil)
  puts queries.get_author(id: author.id).name
end
```

支持 `:one`、`:many`、`:exec`、`:execrows`、`:execresult`、`:execlastid`。`:one` 和可空方法都会检查多行结果。`:execlastid` 返回 `Int64` 最后插入行号；对于未使用整数主键的表或不插入行的语句，应按 SQLite 自身的最后插入行号语义使用。

支持参数记录、表结果结构、重命名、类型覆盖、转换器、查询观察器、逐行读取和事务。传入 `DB::Transaction` 时使用其连接；嵌套事务使用驱动的保存点。`:copyfrom` 不适用。支持执行超时与主动取消，见下文。

同一预处理语句的结果集尚未关闭时，重复执行该语句会在重置或修改参数前抛出 `DB::Error`，已有结果仍可继续读取。这也适用于同一连接上共享缓存语句的生成模块，可避免流式回调重入相同查询时重复或跳过行。不同语句可以嵌套执行；需要重新执行相同语句时，应先结束外层遍历并关闭结果集。

连接地址的 `prepared_statements_cache=false` 可关闭语句缓存。此时生成方法、普通查询及 `connection.prepared.exec` 等便捷方法在执行完成或结果关闭后释放原生语句，包括失败、超时、提前退出和事务控制命令。显式 `connection.prepared(sql)` 返回的句柄仍由调用方关闭，可在关闭前重复使用。未缓存句柄会在连接返回池前释放，避免句柄积累导致数据库无法关闭。

`sqlc.slice` 展开为独立占位符，空列表报错。支持多个列表、同一个 `sqlc.slice('ids')` 多次出现及重复编号参数，例如两个位置共用同一个 `?3`。展开时按出现位置绑定参数，不会把字符串、注释或标识符中的问号识别成参数。参数数量限制由链接的 SQLite 库检查。

## 冲突写入和返回结果

支持 `ON CONFLICT DO UPDATE` 和 `DO NOTHING` 配合 `RETURNING`。忽略分支不返回行，严格单行方法抛出 `DB::NoResultsError`，可空方法返回 `nil`。忽略写入的影响行数为零，但最后插入行号可能仍是连接上此前成功插入的行号，不能据此判断本次是否插入。

多行 `RETURNING` 在开始返回结果前已经执行全部修改；逐行读取提前退出仍须关闭结果集，但不会撤销其他行的写入。需要撤销时使用调用方事务。返回字段不包含后置触发器对行的再次修改，也不保证返回行顺序。依据 [SQLite 返回规则](https://www.sqlite.org/lang_returning.html)，验证见 [冲突写入和返回测试](../spec/sqlite/conflict_writes_spec.cr)。

## 类型映射

聚合、条件表达式和文档提取可用显式 `CAST` 固定返回类型，并使用 `nullable_results` 校正 sqlc 未准确推导的可空性。示例覆盖空集合求和与平均值、条件空值、外连接及文档提取。`json_extract` 的单路径结果可能是不同存储类型，缺失路径和文档空值都返回数据库空值，不能默认视为文本。使用这些函数需要链接库启用文档函数；最低版本测试构建显式启用该扩展。见 [表达式测试](../spec/sqlite/expressions_spec.cr) 和 [SQLite 官方提取规则](https://www.sqlite.org/json1.html#jex)。

示例提供视图查询 `GetAuthorLabel`、窗口函数 `ListAuthorRanks` 和带参数的递归查询 `RecursiveSteps`，并通过显式转换固定表达式结果类型。[复杂查询测试](../spec/sqlite/complex_queries_spec.cr) 验证事务可见性、回滚、缺失行、窗口排序、逐行提前退出、参数记录、超时和观测；最低版本 SQLite 3.35 同样执行这些测试。语法依据 [SQLite 递归查询](https://www.sqlite.org/lang_with.html) 和 [窗口函数说明](https://www.sqlite.org/windowfunctions.html)。

支持严格表、复合主键的 `WITHOUT ROWID` 表，以及存储型和虚拟生成列。生成列通过查询读取或 `RETURNING` 返回，插入与更新只传入其基础字段。无行号表应使用显式业务主键及返回结果，不用 `:execlastid` 获取其主键。

严格表需要 SQLite 3.37 或更新版本，不能使用 `boolean`、`datetime` 等严格表不接受的声明；这不提升普通项目的最低版本要求。独立的 [特殊表结构示例](../examples/sqlite/modern) 和 [实库测试](../spec/sqlite/table_features_spec.cr) 覆盖实际存储类型、复合键、生成列更新、返回值和回滚。规则依据 [严格表](https://www.sqlite.org/stricttables.html)、[无行号表](https://www.sqlite.org/withoutrowid.html) 和 [生成列](https://www.sqlite.org/gencol.html) 官方说明。

映射依据 [Crystal SQLite 驱动源码](https://github.com/crystal-lang/crystal-sqlite3/blob/v0.24.0/src/sqlite3/result_set.cr) 和 [SQLite 官方类型说明](https://www.sqlite.org/datatype3.html)。可空列自动添加 `?`。

| 声明类型 | Crystal 类型 |
| --- | --- |
| `integer`、`int`、`smallint`、`bigint` 等整数声明 | `Int64` |
| `real`、`float`、`double` | `Float64` |
| `text`、`varchar`、`char` 等文本声明 | `String` |
| `blob` | `Bytes` |
| `bool`、`boolean` | `Bool`，驱动将整数零转换为假，其他整数转换为真 |
| `date` | `String` |
| `datetime`、`timestamp` | `Time`，要求存储为驱动支持的完整日期时间字符串 |

SQLite 按实际值决定存储类型。生成器根据声明产生静态类型，读取时校验实际值；例如整数列中存入文本会报类型错误。请使存储内容与声明保持一致，或在查询中显式转换。字段类型列表并不意味着 SQLite 会强制执行这些声明。

文本读取使用 SQLite 返回的实际字节长度，保留字符串中间和末尾的零字节（`\0`），包括普通查询、可空文本、逐行读取及 `RETURNING` 结果。此适配作用于导入生成代码后的 SQLite 驱动结果集，不改变 SQLite 自身文本函数对零字节的处理规则。

`numeric`、`decimal` 的实际值可能是整数或浮点数，默认明确报错。需要按查询语义显式 `CAST(value AS REAL)` 或 `CAST(value AS TEXT)`，或者配置与实际存储一致的 `db_read_type` 和转换器。未知类型、无明确类型的列和数组同样默认报错。

`ANY` 也保持默认报错，需要动态存储时显式选择联合类型：

```yaml
overrides:
  - db_type: any
    crystal_type: SQLite3::DynamicValue
    db_read_type: SQLite3::DynamicValue
```

`SQLite3::DynamicValue` 是 `Int64 | Float64 | String | Bytes`，可空列自动添加 `Nil`。参数和结果保留实际存储类型，不把所有值强制转成文本，也不作为其他未知类型的默认后备。覆盖可改为列级配置。

空 `Bytes` 绑定为零长度二进制，`nil` 绑定为数据库空值，两者保持区别。此修复也适用于普通二进制列，不限于动态类型。

严格表的 `ANY` 保留看似数字的文本，例如 `"000123"`；普通表同名声明可能触发数值亲和转换，必须按实际表结构选择。新增 [动态类型示例](../examples/sqlite/modern) 和 [实库测试](../spec/sqlite/dynamic_values_spec.cr) 覆盖整数边界、浮点、零字节文本、二进制、空值、参数记录、动态列表与嵌套回滚。规则见 [SQLite ANY 说明](https://www.sqlite.org/stricttables.html#the_any_datatype)。

`date` 保留字符串，避免将纯日期交给要求完整日期时间的驱动解析器。默认 `datetime`、`timestamp` 继续使用驱动的毫秒精度写入方式。需要保留纳秒时，在 `codegen.options` 中显式设置：

```yaml
sqlite_time_precision: nanoseconds
```

类型声明的大小写不影响精度策略，`DATETIME`、`DateTime`、`datetime` 以及 `TIMESTAMP` 的大小写形式均等价。此时参数和结果仍为 `Time` 或 `Time?`，生成器通过字符串转换器按统一世界时保留九位小数，读取兼容原有无小数、毫秒和微秒字符串。示例配置已启用该选项。

这是存储格式选择：混合三位和九位小数字符串时，同一时刻的文本可能不相等。已有应用若依赖文本相等或索引比较，应先统一历史数据的格式，再启用该选项。该功能不会修改 SQLite 日期函数自身的精度；其他存储格式仍可使用自定义转换器。

## 事务模式

SQLite 可在根事务显式选择 `queries.transaction(mode: :immediate)`、`:deferred` 或 `:exclusive`，省略时仍使用延迟事务。立即事务在开始时就竞争写入资格；竞争失败不进入块，原连接可重新开始事务。独占事务在回滚日志模式下还会阻止其他连接读取，在预写式日志模式下与立即事务相同。

模式只用于根事务。已有事务内继续调用无参数 `transaction` 创建保存点；显式传入模式会报错，不能改变已有事务，也不会更换连接。事务对象保留超时、取消和观测配置。规则见 [SQLite 官方事务模式](https://www.sqlite.org/lang_transaction.html#deferred_immediate_and_exclusive_transactions)，双连接验证见 [事务模式测试](../spec/sqlite/transaction_modes_spec.cr)。

生成接口的事务块退出时，如果提交因读锁竞争、延迟外键等原因失败，会尝试回滚该块管理的事务或保存点，保留原始提交异常。回滚或其他清理失败时丢弃连接，不把仍带有未结束事务的连接交给后续操作；清理异常不覆盖原始业务异常。不会自动重试提交或写入。

调用方通过驱动 `begin_transaction` 手动创建并持有的事务保持原有行为：提交失败后可以保留事务，由调用方选择重试提交或回滚；接入该事务的生成方法不接管它的根事务生命周期。规则依据 [SQLite 提交失败说明](https://www.sqlite.org/lang_transaction.html#implicit_versus_explicit_transactions)，验证见 [提交恢复测试](../spec/sqlite/commit_recovery_spec.cr)。

## 执行超时与取消

```crystal
queries.with_timeout(500.milliseconds).list_authors

token = App::Store::CancellationToken.new
controlled = queries.with_cancellation(token)
# Cancel the token from another operating-system thread for native long queries.
controlled.list_authors
```

`statement_timeout:` 构造参数及 `with_timeout` 接受非负时间，正数向上取整到毫秒，上限为 `2147483647` 毫秒。零或 `nil` 关闭本对象的执行时限。每次调用在实际执行连接安装进度回调，约每一千条虚拟机指令检查单调时钟期限和取消令牌；不重新从池中获取事务连接。嵌套受控查询结束后恢复外层回调，最外层结束时移除回调。受控期间独占该连接的进度回调槽，不保留应用自行安装的回调；不应混用两者。未配置控制的查询不安装回调。

生成模块的 `QueryTimeout` 和 `QueryCancelled` 继承 `DB::Error`，观测回调收到相同异常。`with_cancellation(nil)` 为派生对象关闭取消，令牌取消后不能重置。超时、观测及事务派生对象保留令牌。

长时间原生执行会占用当前操作系统线程，同一线程上的计时协程不能及时运行；应从另一操作系统线程或独立执行上下文调用线程安全的 `token.cancel`。超时本身通过进度回调检查期限，无需额外线程。进度检查不能抢占锁等待、长时间用户函数或网络操作；锁等待仍由连接的 `busy_timeout` 控制。这不是整个请求的硬性截止时间，取消也可能与正常完成竞争。

中断写入可能使 SQLite 自动回滚整个调用方事务，已完成的非事务写入不会撤销。自动回滚后，生成方法会拒绝继续使用该逻辑事务，调用方应退出它并开启新事务。清理事务时不会用重复回滚的错误覆盖原始中断异常。只读中断通常保留事务；仍应按实际事务状态处理，不能假设所有中断都只回滚单条语句。

机制与边界见 [SQLite 进度回调](https://www.sqlite.org/c3ref/progress_handler.html) 和 [事务内错误处理](https://www.sqlite.org/lang_transaction.html#response_to_errors_within_a_transaction)，验证见 [执行控制测试](../spec/sqlite/control_spec.cr)。

## 并发错误与事务重试

`SQLite3::Exception` 保留驱动原有的异常类型、消息和基本 `code`，并增加 `extended_code`。扩展码在异常创建时保存，结果释放、事务回滚及后续查询不会覆盖它。适配会在写语句结束时重置缓存语句，释放旧快照，保证重新开始事务后的重试能够恢复。常见值为：

| 情况 | 基本码 | 扩展码 | 处理 |
| --- | --- | --- | --- |
| 普通写锁竞争 | 5 | 5 | 按业务需要等待或退出事务后重试 |
| 过期读快照转写入 | 5 | 517 | 结束旧事务，从新快照重试整个事务 |
| 必填字段为空 | 19 | 1299 | 修正输入 |
| 唯一索引冲突 | 19 | 2067 | 处理业务冲突 |

已有读事务中，另一连接提交了写入后，当前事务再尝试写入可能发生扩展码 517。增加 `busy_timeout`、重复失败语句或只重开保存点都不能更新旧快照。以下示例对根查询对象最多尝试三次，每次重新读取并计算：

```crystal
root = App::Store::Queries.new(db)
attempts = 0
loop do
  attempts += 1
  begin
    root.transaction do |tx|
      author = tx.get_author(id: author_id)
      tx.rename_author(id: author_id, name: author.name + suffix)
    end
    break
  rescue error : SQLite3::Exception
    raise error unless error.extended_code == 517 && attempts < 3
  end
end
```

生成器不自动重试写入。重试块应只包含可回滚的数据库操作，对外发送消息等副作用放在提交成功后。其他错误和取消原样交给调用方处理；观测事件保留同一个异常对象。原生规则见 [SQLite 隔离说明](https://www.sqlite.org/isolation.html) 和 [扩展错误码](https://www.sqlite.org/rescode.html)，实库验证见 [事务恢复测试](../spec/sqlite/error_recovery_spec.cr)。

## 验证

```sh
make test
make generate
make integration-sqlite
make check
```

测试覆盖独立内存数据库和临时文件数据库，不需要配置数据库账号，也不会接触业务数据库。文件测试验证两条连接的事务快照、提交后可见性、关闭后重新打开的持久化、写锁竞争及超时后重试、逐连接外键约束；测试结束后清理数据库及附属日志文件。自动检查会安装 SQLite 开发库并执行实库测试。

文件数据库可显式使用以下配置，按业务需要调整等待时间和连接数：

```crystal
App::Store.open("sqlite3:./app.db?foreign_keys=on&busy_timeout=5000&journal_mode=wal&max_pool_size=2") do |queries|
  # Use queries here.
end
```

`foreign_keys=on` 由驱动在每条连接初始化时启用；`busy_timeout` 是锁等待毫秒数，等待后仍无法获取锁会报错，不会自动重试整个事务。`journal_mode=wal` 启用预写式日志，让读写事务可以重叠，但仍只有一个写者。内存数据库与文件数据库的连接共享方式不同，示例内存测试将池限制为单连接，文件并发测试则明确检查两条不同连接。

连接参数在这里是显式选择，生成器不会自动修改调用方已经创建的连接配置。

查询写法依据 [sqlc 的 SQLite 官方入门](https://docs.sqlc.dev/en/latest/tutorials/getting-started-sqlite.html)。
