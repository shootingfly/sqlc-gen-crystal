# MySQL 支持

初始化项目：

```sh
crsql init --engine mysql --module App::Store
```

应用的 `shard.yml` 添加驱动，再运行 `shards install` 和 `crsql generate`：

```yaml
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: ~> 0.18.0
```

现有项目在 `sqlc.yaml` 中设置 `engine: mysql`。完整配置和已生成代码见 [MySQL 示例](../examples/mysql)。生成代码使用 `mysql` 驱动，运行应用无需 sqlc 或 Go。

```crystal
require "./src/db/queries"

App::Store.open("mysql://user:password@localhost/app") do |queries|
  id = queries.create_author(name: "Ada", bio: nil)
  puts queries.get_author(id: id).name
end
```

支持 `:one`、`:many`、`:exec`、`:execrows`、`:execresult` 和 `:execlastid`。后者返回 `Int64` 自增主键；`:execresult` 返回 `DB::ExecResult`，含影响行数和最后插入主键。严格和可空单行方法都会检查多行结果。

支持参数记录、表结果结构、字段重命名、类型覆盖、转换器、查询观察器、逐行读取以及 `sqlc.slice` 动态列表。动态列表使用 `?` 占位符，所有值通过驱动绑定；空列表报错。重复命名参数由 sqlc 按占位符分别提供，生成器按位置绑定；重名字段自动加数字后缀，例如 `name`、`name_2`。

事务使用调用方传入的连接，支持 `with_transaction` 和嵌套 `transaction`。`:copyfrom` 为 PostgreSQL 专属功能，MySQL 生成时明确报错。MySQL 不支持当前 `statement_timeout` 接口，传入非空超时时间会立即报错；不会套用 PostgreSQL 的超时语句。

## 连接认证限制

`crystal-mysql` 0.18.0 依赖 `mysql_native_password` 认证。MySQL 8.4 默认禁用该认证方式，需要服务器启动时显式启用，并为应用账号配置对应认证插件。MySQL 9 已移除此插件，当前驱动无法连接，不能用于该版本。参见 [MySQL 官方认证说明](https://dev.mysql.com/doc/refman/8.4/en/native-pluggable-authentication.html)。自动检查使用 MySQL 8.4 并显式启用此插件。

## 类型映射

映射遵循 [crystal-mysql 0.18.0 的二进制协议实现](https://github.com/crystal-lang/crystal-mysql/blob/v0.18.0/src/mysql/types.cr)。可空列自动添加 `?`。

| 数据库类型 | Crystal 类型 |
| --- | --- |
| `tinyint` | `Int8` |
| `smallint` | `Int16` |
| `mediumint`、`int`、`integer` | `Int32` |
| `bigint` | `Int64` |
| `float` | `Float32` |
| `double`、`real` | `Float64` |
| `decimal`、`numeric` | `Float64` |
| `char`、`varchar`、各类文本 | `String` |
| `binary`、`varbinary`、各类二进制大对象 | `Bytes` |
| `date`、`datetime`、`timestamp` | `Time` |
| `time` | `Time::Span` |
| `enum`、`set` | `String` |

MySQL 的 `boolean` 是 `tinyint` 别名，sqlc 通常报告为 `tinyint`，因此生成 `Int8`，与驱动读取结果一致。如需 `Bool`，使用类型覆盖和转换器。

`decimal` 在当前驱动中读取为浮点数，会损失十进制精度。精确金额建议查询时 `CAST(amount AS CHAR)`，按字符串读取后自行转换；对原始列配置转换器不能恢复驱动已经丢失的精度。

当前驱动不能正确读写无符号整数，生成器根据 sqlc 的 `unsigned` 元数据拒绝这类列。可在查询中显式转换到有符号范围内的类型。`bit`、`year`、空间类型和原生 JSON（JavaScript Object Notation，JavaScript 对象表示法）类型也默认报错；需要显式转换到驱动支持的类型。日期零值、时间范围和时间精度受驱动本身限制。

MySQL `enum` 和 `set` 都使用字符串；sqlc 会把两者放入同一个枚举目录，生成器不将其转换成只能表示单个值的 Crystal 枚举。

## 验证

使用专用测试库，先载入示例结构，再执行：

```sh
mysql -h127.0.0.1 -uroot crsql_test < examples/mysql/schema.sql
MYSQL_DATABASE_URL=mysql://root@127.0.0.1/crsql_test make integration-mysql
make check
```

已在 MySQL 8.4.5、crystal-mysql 0.18.0 上通过实库验证。

测试会删除测试库中 `authors` 和 `type_values` 的数据，请勿使用业务库。自动检查同时运行 PostgreSQL 和 MySQL 测试。

动态列表约定依据 [sqlc 官方宏文档](https://docs.sqlc.dev/en/latest/reference/macros.html)，执行注解见 [sqlc 官方查询注解](https://docs.sqlc.dev/en/latest/reference/query-annotations.html)。
