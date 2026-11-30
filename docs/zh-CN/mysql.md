# MySQL 支持

[English](../mysql.md)

三库横向对照及待支持项目见[数据库功能清单](features.md)。

## 初始化与建表

在[快速入门第 1 步](quickstart.md#1-初始化应用)改用 `crsql init --engine mysql`。在 `shard.yml` 添加驱动：

```yaml
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: 0.18.0
```

运行 `shards install` 和 `crsql generate` 后，将示例结构导入空的开发库。替换为你的数据库主机名、账号、库名和可信证书文件：

```sh
mysql --protocol=tcp -h localhost -u app -p \
  --default-character-set=utf8mb4 \
  --ssl-mode=VERIFY_IDENTITY --ssl-ca=/path/to/ca.pem \
  crsql_dev < db/schema.sql
```

将 `DATABASE_URL` 设为 [MySQL 连接地址](#连接认证限制)，再用 `crystal run src/demo.cr` 运行[快速入门示例](quickstart.md#3-运行示例)。完整配置见 [MySQL 示例](../../examples/mysql)。

`:execlastid` 默认返回 `Int64` 自增编号，`:execresult` 保留受影响行数和插入编号。需要完整无符号编号时，按[无符号插入结果](#完整无符号插入结果)配置。MySQL 的动态列表通过占位符绑定，重复命名参数按位置绑定，生成字段冲突时追加数字后缀。

## 连接字符集

需要存储表情或其他四字节字符时，连接显式设置 `encoding=utf8mb4_unicode_ci`，并确保数据库、表和列也使用 `utf8mb4`。驱动的 `encoding` 参数接受受支持的排序规则名称，不能只写 `utf8mb4`；未知名称会给出配置错误。现有连接省略该参数时仍沿用驱动的 `utf8_general_ci` 默认值，不会静默改变已有应用的字符集或比较语义。

字符集是连接级设置。应用自行执行 `SET NAMES` 后，生成方法不自动覆盖它；需要完整字符支持时先恢复相应设置。取消控制连接继承原连接地址的字符集配置。验证涵盖四字节字符、组合文本、零字节、参数记录、动态列表、二进制和文本结果，以及会话修改后的恢复，见 [字符集测试](../../spec/mysql/charset_spec.cr)。规则依据 [MySQL 连接字符集](https://dev.mysql.com/doc/refman/8.4/en/charset-connection.html) 和 [三字节字符集限制](https://dev.mysql.com/doc/refman/8.4/en/charset-unicode-utf8mb3.html)。

## 执行超时与取消

```crystal
queries.with_timeout(500.milliseconds).list_authors

token = App::Store::CancellationToken.new
controlled = queries.with_cancellation(token)
# Call token.cancel from another fiber while a query is running.
controlled.list_authors
```

`statement_timeout:` 构造参数和 `with_timeout` 接受非负时间，正数向上取整到毫秒，最多为 `2147483647` 毫秒。正数仅支持原生只读 `SELECT`，对写入及其他语句在执行前报错。每次调用在原连接临时设置 `max_execution_time`，结束后恢复原值；`nil` 沿用会话配置，零临时关闭限制。未配置控制时没有额外配置语句。原生超时不是锁等待、网络通信或整个请求的期限；查询中的 `MAX_EXECUTION_TIME` 提示可覆盖会话值，修改数据的存储函数及存储程序内的查询不受该原生限制。

取消使用相同凭据新建一条独立物理连接，对目标连接执行 `KILL QUERY`，不从调用方的连接池再次取连接。需要服务器允许额外连接；普通账号可以取消自己的查询，无需管理权限。目标连接在取消监控退出前不会返回池中，避免误杀后续查询。使用代理时必须保证控制连接能访问同一服务器上的目标连接。取消不关闭目标连接，也不会自动回滚整个调用方事务。

生成模块提供 `QueryTimeout` 和 `QueryCancelled`，均继承 `DB::Error`。原生超时错误及服务器超时计数增长都会报告前者，避免把 `SLEEP` 等函数超时后返回的普通结果当作成功。其他数据库错误保留原异常。观测回调收到同一异常；会话恢复失败时丢弃连接，已有查询异常优先保留。

二进制和文本结果集都识别读取行期间的服务器错误，包括第一行之前或已返回部分行之后的错误。错误报文会结束当前结果，清理不会继续等待额外结束报文，也不会覆盖原始错误码和消息。普通服务器错误后连接仍可复用；真正的连接丢失错误会丢弃连接。验证见 [文本结果错误测试](../../spec/mysql/text_errors_spec.cr)。

取消控制链路默认每个阶段最多等待五秒，可在连接地址中设置 `crsql_control_timeout=0.5`，单位为秒，必须大于零且不超过三千六百秒。该设置限制控制连接的名称解析、连接建立、完整认证、取消命令及退出等待，不给业务连接增加通信超时。控制连接认证及取消命令还使用独立的期限监控，持续收到零碎数据也不会无限延长期限。

控制连接建立失败时抛出 `QueryCancellationError`，业务语句尚未开始，原连接和会话设置仍可恢复。执行中的控制链路失败时会立即关闭目标的底层传输并丢弃连接；调用方事务不能继续使用，应退出后重新开始。等待取消监控退出也有上限，超出后关闭两条传输，避免迟到的取消命令影响后续操作。关闭已丢弃连接的事务不会用重复回滚错误覆盖原异常。原业务异常优先保留；单独的控制失败通过 `QueryCancellationError` 及其 `cause` 报告。此类失败不能证明写入未发生，不应自动重试写入。故障代理及连接数限制测试见 [取消失败恢复测试](../../spec/mysql/control_failure_spec.cr) 和 [账号限制测试](../../spec/mysql/authentication_spec.cr)。

`with_cancellation(nil)` 为派生对象关闭取消；令牌只能取消一次，后续操作请新建令牌。超时、观测和事务派生对象都会保留令牌。取消是尽力而为，可能与正常完成竞争，已经完成的写入不会撤销。每条语句分别受控，不提供整个批量操作的总期限。

原生规则见 [MySQL 执行时限](https://dev.mysql.com/doc/refman/8.4/en/server-system-variables.html#sysvar_max_execution_time)、[取消语句](https://dev.mysql.com/doc/refman/8.4/en/kill.html) 和 [超时计数](https://dev.mysql.com/doc/refman/8.4/en/server-status-variables.html#statvar_Max_execution_time_exceeded)。行为验证见 [执行控制测试](../../spec/mysql/control_spec.cr)。

## 断线与结果不确定

所有生成的 MySQL 方法都在借出的实际连接上直接执行，不使用连接池的语句重放机制，包括未配置超时或取消的普通方法。读取也不隐式重放，因为查询可能调用有副作用的存储函数。事务仍使用调用方的原连接；普通方法不会因此额外开启事务或执行配置语句。

服务器已经提交、成功回包在途中丢失时，方法保留原始 `DB::ConnectionLost`，不会再次执行同一语句。此时不能仅凭断线错误判断写入未发生；调用方应通过业务编号等手段核对结果，再决定是否重试。观测回调只报告一次失败。丢失连接被丢弃后，连接池可为后续方法创建新连接。

这一约定适用于生成方法；直接使用驱动的 `db.exec`、`db.query` 仍遵循驱动和连接池自己的行为。真实服务器测试会先收到提交成功的回包，再将其丢弃并断开客户端，验证四种写入返回方式都只执行一次，见 [回包丢失测试](../../spec/mysql/replay_spec.cr)。

## 冲突写入结果

冲突写入的 `:execresult` 保留服务器返回值：`ON DUPLICATE KEY UPDATE` 新增、实际更新、值未变化时的影响行数分别为 1、2、0；`INSERT IGNORE` 忽略重复主键时为 0。最后插入编号也按该语句的实际回包返回，不能把忽略或未变化分支的编号当成已存在记录的编号。验证见 [冲突写入测试](../../spec/mysql/conflict_writes_spec.cr)，语义依据 [MySQL 冲突写入说明](https://dev.mysql.com/doc/refman/8.4/en/insert-on-duplicate.html)。

## 死锁、锁等待超时与事务恢复

服务器死锁错误 1213 会回滚整个事务。锁等待超时错误 1205 默认只回滚失败语句；服务器开启 `innodb_rollback_on_timeout` 时则回滚整个事务。生成代码在每条物理连接首次开始事务前读取这一启动配置，后续事务复用该值，不在错误清理期间额外查询服务器。

整个事务被回滚后，生成方法会拒绝继续使用该事务连接上的逻辑事务，也拒绝新建嵌套保存点。嵌套事务清理跳过已经失效的保存点，保留原始 `MySql::Connection::PacketError`、错误码及观测事件中的同一异常。调用方即使捕获了服务器错误，提交失效的事务或保存点仍会报 `DB::Error`，不会将其报告为提交成功。

调用方应退出整个事务，再重新开始事务并读取、计算和写入；不能只重开保存点。事务退出后原物理连接仍可复用，已关闭事务的生成查询对象不能继续执行。生成器不自动重试写入。

默认配置下，捕获锁等待超时后可以继续使用原事务；错误从嵌套事务传播出去时仅回滚该保存点，外层此前的修改仍保留。若错误继续传播出根事务，根事务按通常规则回滚。重试范围应根据服务器配置和业务语义决定，对外发送消息等副作用应放在提交成功后。

如果连接还有活动结果，启动根事务或保存点会报错，并清理本次启动留下的驱动标记。关闭结果后可在原连接或原父事务上重新开始。父事务已有活动保存点时，重复启动的错误会保留原保存点。

规则依据 [MySQL 事务错误处理](https://dev.mysql.com/doc/refman/8.4/en/innodb-error-handling.html) 和 [锁等待超时回滚配置](https://dev.mysql.com/doc/refman/8.4/en/innodb-parameters.html#sysvar_innodb_rollback_on_timeout)。[事务恢复测试](../../spec/mysql/error_recovery_spec.cr) 使用两条实际连接制造死锁和锁等待，覆盖根事务、嵌套保存点、原异常保留、捕获错误后提交及同连接新事务恢复。测试账号需要读取 `performance_schema.data_lock_waits` 和 `performance_schema.threads`，以确认实际锁等待，而非依靠固定延时。自动检查覆盖上述配置关闭和开启两种情况。

## 预处理语句生命周期

生成代码会在关闭预处理语句时向服务器释放对应句柄。每条物理连接默认最多缓存 128 条语句，复用时提升最近使用顺序，超过上限时关闭最久未用的句柄。动态列表不同长度等产生的不同查询文本也计入上限。

连接地址可设置 `crsql_statement_cache_size=32`，范围为零到 65535；零关闭缓存，`prepared_statements_cache=false` 也关闭缓存。关闭缓存时，生成方法及普通连接查询在执行结束或结果集关闭后释放句柄，包括数据库错误、多行错误和提前退出逐行读取的路径。显式 `connection.prepared(sql)` 返回的未缓存句柄由调用方关闭，可在关闭前重复使用。

文本和预处理结果集在关闭前都占用原物理连接。在这期间，同一连接上启动其他操作或释放服务器上的预处理句柄，都在发送命令前报错。已有结果集可以继续读取，连接池自动借出的连接会等到结果集关闭才归还。发送释放命令失败时丢弃连接，由断开连接释放服务器资源，清理异常不会覆盖原业务异常。

该适配与认证适配一样作用于导入生成代码后的 MySQL 驱动连接。服务端计数、缓存淘汰、关闭缓存和游标测试见 [语句生命周期测试](../../spec/mysql/statements_spec.cr)。

表或视图结构发生兼容变化时，缓存语句依赖服务器的自动重新准备机制，后续结果按本次执行返回的元数据读取。不兼容变化仍保留服务器错误，生成方法不会自动重放查询；修复结构后可在同一连接重新调用。生成代码的静态接口不会随运行中的数据库结构自动改变，需要使用新增字段或新类型时仍须重新生成代码。

[结构变更测试](../../spec/mysql/schema_changes_spec.cr) 验证扩展字段长度、物理列顺序变化、缺失列错误与修复，以及视图替换、删除和重建，并检查原异常和观测事件。机制依据 [MySQL 官方语句缓存说明](https://dev.mysql.com/doc/refman/8.4/en/statement-caching.html)。视图测试会在专用测试库创建并删除带随机名称的临时测试对象。

## 连接认证限制

生成代码携带针对 `crystal-mysql` 0.18.x 的认证适配，支持 `caching_sha2_password` 的首次完整认证、缓存认证及认证插件切换，也保留 `mysql_native_password` 兼容。应用仍只需依赖 MySQL 驱动，无需在运行时依赖 crsql 或 Go。适配会替换驱动的连接构造方法；导入生成代码后，常规 `DB.open("mysql://...")` 也使用该认证流程。

MySQL 9 不再需要启用旧认证插件。首次完整认证要求加密连接或本地 Unix 套接字；不支持在明文网络连接中通过动态获取公钥发送密码。建议显式启用证书及主机名校验：

```crystal
App::Store.open("mysql://user:password@localhost/app?ssl-mode=verify_identity&ssl-ca=/path/to/ca.pem") do |queries|
  # Use queries here.
end
```

`ssl-mode=verify_ca` 校验证书链，`verify_identity` 同时校验主机名；错误密码、错误主机名和不受信任的证书都会导致连接失败。MySQL 的认证流程依据 [官方认证协议说明](https://dev.mysql.com/doc/dev/mysql-server/latest/page_caching_sha2_authentication_exchanges.html)。自动检查覆盖 MySQL 8.4、9.3，以及新建临时账号的首次认证、缓存认证和拒绝路径。

## 类型映射

聚合、条件表达式和文档字段提取应通过显式转换确定结果类型，并在 sqlc 推导过于乐观时使用 `nullable_results` 标记可空结果。示例的 `AuthorStats`、`AuthorExpressions` 和 `AuthorDocumentFields` 验证空集合求和与平均值、条件空值、外连接缺失行及文档缺失路径。`JSON_UNQUOTE(JSON_EXTRACT(...))` 对文档空值返回文本 `"null"`，缺失路径则返回数据库空值；不要与 SQLite 的单路径提取规则混用。见 [表达式测试](../../spec/mysql/expressions_spec.cr) 和 [MySQL 文档提取规则](https://dev.mysql.com/doc/refman/8.4/en/json-search-functions.html)。

示例还包含视图查询 `GetAuthorLabel`、窗口函数 `ListAuthorRanks` 和带参数的递归查询 `RecursiveSteps`。sqlc 1.31.1 对视图字段可能未提供明确类型，因此视图查询对结果和参数使用显式转换；这不代表所有视图表达式都能自动推导类型。实库验证覆盖事务内可见性、回滚、空结果、严格与可空读取、逐行提前退出、参数记录、超时和观测，见 [复杂查询测试](../../spec/mysql/complex_queries_spec.cr)。递归规则依据 [MySQL 官方递归查询说明](https://dev.mysql.com/doc/refman/8.4/en/with.html)。

映射遵循 [crystal-mysql 0.18.0 的二进制协议实现](https://github.com/crystal-lang/crystal-mysql/blob/v0.18.0/src/mysql/types.cr)。可空列自动添加 `?`。

| 数据库类型 | Crystal 类型 |
| --- | --- |
| `tinyint` | `Int8` |
| `smallint` | `Int16` |
| `mediumint`、`int`、`integer` | `Int32` |
| `bigint` | `Int64` |
| `tinyint unsigned`、`smallint unsigned` | `UInt8`、`UInt16` |
| `mediumint unsigned`、`int unsigned` | `UInt32` |
| `bigint unsigned` | `UInt64` |
| `bit` | `UInt64` |
| `year` | `Int32` |
| `json` | `JSON::Any` |
| `float` | `Float32` |
| `double`、`real` | `Float64` |
| `decimal`、`numeric` | 默认 `BigDecimal`；可显式选择精确文本或有损 `Float64` |
| `char`、`varchar`、各类文本 | `String` |
| `binary`、`varbinary`、各类二进制大对象 | `Bytes` |
| `date`、`datetime`、`timestamp` | `Time` |
| `time` | `Time::Span` |
| `enum`、`set` | `String` |

MySQL 的 `boolean` 是 `tinyint` 别名，sqlc 通常报告为 `tinyint`，因此生成 `Int8`，与驱动读取结果一致。如需 `Bool`，使用类型覆盖和转换器。

## 日期时间与会话时区

生成代码使用驱动的统一世界时约定，新建连接认证后会设置 `SET SESSION time_zone = '+00:00'`，包括普通 `DB.open` 建立的 MySQL 连接。该设置只影响新建连接，不改变服务器全局配置。其他客户端可以使用不同会话时区，`TIMESTAMP` 仍表示同一真实时间点；`DATETIME` 则保留不随会话时区转换的日历字段，生成器把这些字段解释为统一世界时。

包含原生 `DATE`、`DATETIME`、`TIMESTAMP` 参数或结果的生成方法，会在实际执行连接检查会话时区必须为 `+00:00`，事务仍使用原连接。调用方手动改过时区或传入旧连接时，方法明确报错；请先自行恢复该会话设置。生成方法不会偷偷修改调用方的现有时区。非日期时间查询不增加这次检查。

跨时区输入的 `Time` 会先转换为统一世界时再绑定。若业务需要保留不带时区的本地日历时间，应使用明确的文本格式与转换器，避免把本地字段误当成真实时间点。行为依据 [MySQL 官方时区规则](https://dev.mysql.com/doc/refman/8.4/en/time-zone-support.html)，实库验证见 [跨客户端时区测试](../../spec/mysql/time_zone_spec.cr)。

## 精确数值策略

`decimal`、`numeric` 默认生成 `BigDecimal`，可空列生成 `BigDecimal?`。读取直接使用协议中的十进制文本，再交给标准库解析；绑定通过 `MySql::DecimalValue` 发送原生十进制参数，包括动态列表和比较条件，整个路径不经过浮点数。无需在查询中额外转换为字符类型。

生成代码只在使用精确数值对象时引入标准库 `big`，运行环境需提供该标准库所需的原生多精度算术库。应用仍不依赖 crsql、sqlc 或 Go。

```crystal
value = BigDecimal.new("9007199254740993.123456789012345678901234567890")
id = queries.create_precise_value(amount: value, optional_amount: nil)
queries.get_precise_value(id: id).amount # => the same exact numeric value
queries.precise_values_by_amounts(amounts: [value])
```

已有显式 `Float64` 覆盖继续使用有损读取和绑定，保持原有调用方式。如果业务接受浮点误差，可以继续在 `options` 中配置：

```yaml
options:
  module: App::Store
  overrides:
    - db_type: decimal
      crystal_type: Float64
```

也可使用列级覆盖，把浮点策略限制在选定列。需要保留数据库输出的十进制文本时，覆盖为 `crystal_type: String`；此时读取和绑定仍然精确，绑定要求普通十进制字符串，不接受指数形式或非数字文本。默认 `BigDecimal` 参数会自动展开指数形式，无需调用方自行格式化。

自定义金额转换器默认接收精确 `String`，写出普通十进制 `String` 或 `MySql::DecimalValue`。需要沿用浮点转换器时显式设置 `db_read_type: Float64`。类型覆盖不能恢复此前已经丢失的精度。原有显式转换为文本的查询继续可用。

该功能保留数值，不保证保留最初输入的文字格式。数据库列的小数位数、舍入、越界和严格模式规则仍然适用；例如目标列小数位数不足时，数据库仍可能舍入。实库测试覆盖六十五位十进制、最小小数、正负数、空值、文本覆盖，以及超过浮点精度范围的动态列表比较，见 [精确值测试](../../spec/mysql/precise_values_spec.cr)。

生成代码携带无符号整数的二进制读写适配，按实际位宽读取并设置参数的无符号标志，支持 `UInt64::MAX`，无需经由字符串或浮点数。`BIT` 按最高 64 位的位模式读写；`YEAR` 保留数据库的年份数值，包括零年份。可空列使用对应可空类型。

原生 JSON（JavaScript Object Notation，JavaScript 对象表示法）通过驱动的长度编码文本读取，生成器在边界转换为 `JSON::Any`，支持对象、数组、标量及文档空值。数据库空值和文档中的空值会保留区别。需要保留超出 `JSON::Any` 数值能力的原始文本时，可显式配置 `db_type: json`、`crystal_type: String`，不经过文档解析。

默认插入返回类型保留 `Int64`；完整无符号编号使用下节的显式配置。空间类型默认仍明确报错，可按下节使用显式覆盖。日期零值仅在显式文本覆盖下支持。生成代码修正了驱动负时间的二进制编码，`TIME` 支持正负 `838:59:59.999999` 的范围，超出范围在发送前报错。`TIME`、`DATETIME(6)` 保留微秒，低于微秒的部分向零截断；传入带时区的 `Time` 会按驱动约定转换为统一世界时。列声明的小数位数仍会限制数据库实际保存的精度。

MySQL `enum` 和 `set` 都使用字符串；sqlc 会把两者放入同一个枚举目录，生成器不将其转换成只能表示单个值的 Crystal 枚举。

## 显式日期文本覆盖

日期零值、部分零日期或需要保留原始日历字段的应用，可显式将 `date`、`datetime`、`timestamp` 覆盖为文本：

```yaml
overrides:
  - db_type: date
    crystal_type: String
    db_read_type: String
  - db_type: datetime
    crystal_type: String
    db_read_type: String
  - db_type: timestamp
    crystal_type: String
    db_read_type: String
```

这条显式路径直接读取日期字段，不构造 `Time`，能保留 `0000-00-00`、部分零日期、数据库空值与微秒。日期返回 `YYYY-MM-DD`，二进制结果的日期时间返回固定六位小数；绑定使用字符串，格式是否合法、是否允许零日期仍由服务器模式决定。生成器不会修改服务器模式、把零日期替换成空值或其他日期，也不改变默认 `Time` 映射。原有会话时区检查继续生效。

可改用列级覆盖缩小影响范围。见 [日历文本示例](../../examples/mysql/calendar)、[实库验证](../../spec/mysql/calendar_text_spec.cr) 和 [MySQL 日期规则](https://dev.mysql.com/doc/refman/8.4/en/datetime.html)。

## 显式空间类型覆盖

空间列可显式配置下列覆盖；默认映射不变，不会把空间值隐式转换为坐标或文本：

```yaml
overrides:
  - column: spatial_values.shape
    crystal_type: MySql::GeometryValue
    db_read_type: Bytes
    converter: MySql::GeometryValue
```

sqlc 1.31.1 的 MySQL 解析器不能直接解析空间声明。示例保留真实的 `schema.sql`，另用仅供编译的 `sqlc_schema.sql` 将空间列声明为二进制列，并逐列配置上面的覆盖。编译结构不能用于创建真实数据库，也不能省略空间列的覆盖；应用运行时仍访问真实空间列。此方式不表示 sqlc 已支持直接解析空间结构。`GeometryValue` 保留 MySQL 内部二进制，包括空间参考系统编号；`srid` 读取编号，`wkb` 返回标准几何二进制，`from_wkb(bytes, srid)` 将两者组合。它不会改变坐标轴顺序或变换坐标系，也不会将 MySQL 内部格式误当成标准几何二进制。需要文本时仍可在查询中显式调用空间转换函数。

容器检查最小头部和字节序，完整几何及坐标合法性由服务器校验。可空值、参数记录、事务和嵌套回滚遵循普通生成方法的规则。见 [空间示例](../../examples/mysql/spatial)、[实库测试](../../spec/mysql/spatial_spec.cr) 和 [MySQL 官方空间格式](https://dev.mysql.com/doc/refman/8.4/en/gis-data-formats.html)。

## 完整无符号插入结果

为需要完整无符号编号的插入查询显式设置原始查询名：

```yaml
mysql_unsigned_insert_ids:
  - CreatePreciseValue
  - InsertPreciseValue
```

被选中的 `:execlastid` 返回 `UInt64`；`:execresult` 返回 `MySql::UnsignedExecResult`，其中 `rows_affected` 为 `Int64`，`last_insert_id` 为 `UInt64`。参数记录重载与关键字重载一致。配置也可用于 `:exec`、`:execrows` 插入查询，让内部结果按无符号读取，它们对外仍返回 `Nil` 或 `Int64` 影响行数。

未选中的查询继续返回原有类型；`DB::ExecResult` 本身保持不变。未知查询名、重复名称、其他引擎或非插入查询会在生成时明确报错。完整无符号路径固定使用同一条实际连接的预处理语句，原事务、观测和取消仍然适用，不会自动重放写入。

结果适配支持完整八字节无符号范围，数据库自增序列耗尽仍保留服务器错误，适配不会扩大服务器本身能够自动生成的范围。默认有符号路径遇到超范围编号会报溢出错误，错误发生在数据库已经执行语句之后；需要无符号编号的查询应在执行前启用此配置。

## 大字段与报文限制

生成代码携带 MySQL 经典协议的报文适配，发送和读取都支持超过 16,777,215 字节的逻辑报文，自动处理连续分包、整数倍大小所需的结束空包和序号回绕。生成的二进制参数、二进制结果集和普通文本结果集都使用这一适配；长文本、二进制大字段与文档仍受列类型和应用内存限制。

每条物理连接的逻辑报文上限默认是 67,108,864 字节，可通过连接地址 `crsql_max_packet_size=134217728` 调整。允许范围为 1024 到 1,073,741,824 字节，握手会声明相同上限，取消控制连接也保留该设置。上限针对完整命令或单行结果，包含参数、长度前缀和协议字段，因此字段内容应小于上限。该设置不会改变服务器的 `max_allowed_packet`，需要处理更大数据时也要相应配置服务器。

发送内容先完成本地编码，再检查总大小。超过本地上限时，在发送该命令的任何字节之前抛出 `ArgumentError`，原连接仍可使用；预处理元数据可能已经建立，但写入不会执行。接收超限、报文序号不符或传输中断时会关闭并丢弃连接，已有查询错误在结果集清理时保留。调用方事务不能继续使用；连接池可供后续操作重新连接。已经开始发送的写入仍可能产生结果不确定，生成方法不会自动重放。

协议规则见 [MySQL 分包与序号](https://dev.mysql.com/doc/dev/mysql-server/latest/page_protocol_basic_packets.html)，服务器限制见 [MySQL 大报文限制](https://dev.mysql.com/doc/refman/8.4/en/packet-too-large.html)。验证覆盖分包边界前后、整数倍空包、连续读取、提前关闭、损坏报文、收发上限及真实服务器大字段往返，见 [报文测试](../../spec/mysql/packets_spec.cr) 和 [大字段测试](../../spec/mysql/large_values_spec.cr)。

## 验证

使用专用测试库，先载入示例结构，再执行：

```sh
mysql --default-character-set=utf8mb4 -h127.0.0.1 -uroot crsql_test < examples/mysql/schema.sql
MYSQL_DATABASE_URL=mysql://root@127.0.0.1/crsql_test make integration-mysql
make check
```

导入时显式指定 `utf8mb4`，避免客户端默认字符集改变数据库注释及视图中 `CAST(... AS CHAR)` 的字符集。应用连接的字符集仍按前文配置，二者不能互相替代。

已在 MySQL 8.4.5、9.3.0 和 crystal-mysql 0.18.0 上通过实库验证。当前版本的补充验证见[发布验证记录](release-verification.md)。完整认证测试需要额外设置 `MYSQL_TLS_DIR` 指向通过 `sh spec/support/mysql_tls.sh /tmp/crsql-test-tls` 创建的临时证书目录；服务器须使用其中的服务器证书。若测试认证的服务器不同于基本查询测试服务器，可设置 `MYSQL_AUTH_ADMIN_URL`。认证测试会创建并清理临时账号，因此管理连接须有创建账号和授权权限。

测试会删除测试库中 `authors`、`type_values`、`exact_values` 、`native_values` 、`temporal_values`、`precise_values` 和 `large_values` 的数据，请勿使用业务库。自动检查同时运行 PostgreSQL 和 MySQL 测试。

动态列表约定依据 [sqlc 官方宏文档](https://docs.sqlc.dev/en/latest/reference/macros.html)，执行注解见 [sqlc 官方查询注解](https://docs.sqlc.dev/en/latest/reference/query-annotations.html)。
