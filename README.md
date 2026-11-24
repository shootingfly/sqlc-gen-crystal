# crsql

用 Crystal 编写的 sqlc 插件和命令行工具。写查询，运行 `crsql generate`，得到有静态类型的 PostgreSQL、MySQL 或 SQLite 数据访问代码。

仓库、Shard 项目名和可执行命令统一为 **`crsql`**。当前为早期版本，生成接口在 1.0 前可能调整。

MySQL 项目可使用 `crsql init --engine mysql --module App::Store`，并在应用中安装 `crystal-lang/crystal-mysql` 驱动。需要表情等四字节字符时，连接地址显式设置 `encoding=utf8mb4_unicode_ci`，表和列也使用 `utf8mb4`。现有项目将配置中的 `engine` 设为 `mysql` 即可，详见 [MySQL 支持说明](docs/mysql.md)。

SQLite 项目使用 `crsql init --engine sqlite --module App::Store`，应用安装 `crystal-lang/crystal-sqlite3` 驱动。支持 `RETURNING`、自增主键和动态列表，详见 [SQLite 支持说明](docs/sqlite.md)。

## 安装

先安装 Crystal 和 [sqlc](https://docs.sqlc.dev/en/latest/overview/install.html)，再构建命令：

```sh
git clone https://github.com/shootingfly/crsql.git
cd crsql
mkdir -p bin
crystal build src/cli.cr --release -o bin/crsql
export PATH="$PWD/bin:$PATH"
```

也可以通过 `shards build crsql` 构建。命令自身仅使用 Crystal 标准库，无需 Go 开发环境。应用运行时不需要 sqlc 或 crsql。

## 三步接入

在你的应用目录中初始化：

```sh
crsql init --module App::Store
```

默认模块名为 `App::Store`，会创建：

```text
sqlc.yaml           # 已配置 PostgreSQL 和 crsql 插件
db/schema.sql      # 作者表的示例结构
db/queries.sql     # 创建、读取、列表、重命名的示例查询
```

将驱动加入应用的 `shard.yml`：

```yaml
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0
```

然后生成代码：

```sh
shards install
crsql generate
```

生成文件为 `src/db/queries.cr`。在 `src/app.cr` 中调用：

```crystal
require "./db/queries"

App::Store.open(ENV["DATABASE_URL"]) do |queries|
  author = queries.create_author(name: "Ada", bio: nil)
  found = queries.get_author?(id: author.id)

  queries.transaction do |tx|
    tx.rename_author(id: author.id, name: "Ada Lovelace")
  end
end
```

`open` 在块结束或异常时关闭连接池，并返回块的结果。`transaction` 成功时提交，异常时回滚并继续抛出异常。块中收到的对象可以直接调用查询方法。

生成流程不会创建数据库表或执行迁移；运行应用前须用项目的迁移工具创建相同结构。

## 初始化与生成

```sh
crsql init                           # 默认 App::Store
crsql init --module MyApp::Database   # 指定模块名
crsql generate                       # 生成并格式化
crsql generate -f config/sqlc.yaml    # 指定配置文件
crsql check                          # 检查查询和生成文件，不修改项目文件
crsql check -f config/sqlc.yaml       # 检查指定配置
crsql --help
crsql --version
```

`init` 不修改 `shard.yml`，也不覆盖已有结构、查询或配置文件。已有任意一种 `sqlc.yaml`、`sqlc.yml`、`sqlc.json` 时会退出并提示。若已有结构或查询文件，保留原内容，缺失的另一文件只添加注释占位，避免引入不相关的示例表；填写后再生成。

`generate` 调用本机 sqlc，并仅格式化配置中 crsql 输出的 `queries.cr`，不格式化同目录的手写文件。配置内路径相对于配置文件所在目录解析。sqlc 或格式化失败时，命令返回相应退出码。缺少工具时会给出提示。

从本地路径运行 `bin/crsql generate` 也可以：命令会把自身目录加入子进程的命令搜索路径，让 sqlc 找到插件。直接运行 `sqlc generate` 时仍需确保配置中的插件命令可被找到。

`check` 在临时目录生成并格式化代码，与配置中各个 crsql 输出逐一比较；生成文件缺失或过期时返回非零退出码。它不改动已有文件，也不运行其他语言的生成器，适合提交前和持续集成检查。详细边界见 [检查与生成文档](docs/development.md)。

## 编写查询

在 `db/queries.sql` 中编写 SQL（Structured Query Language，结构化查询语言）：

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

-- name: CreateAuthor :one
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio;
```

生成方法使用显式类型的关键字参数；结果结构按查询命名。完整示例见 [examples/postgresql](examples/postgresql)。

| 标记 | 返回行为 |
| --- | --- |
| `:one` | `get_author` 返回结果结构；零行抛 `DB::NoResultsError`，多行报错 |
| `:one` 的可空方法 | `get_author?` 在零行时返回 `nil`，多行仍然报错 |
| `:many` | 返回结果结构数组，零行为空数组 |
| `:many` 的块形式 | 逐行传入结果结构，避免构造整个结果数组 |
| `:exec` | 执行并返回 `nil` |
| `:execrows` | 返回 `Int64` 受影响行数 |
| `:execresult` | 返回 `DB::ExecResult` |
| `:batchone` | 每份参数读取一行，返回结果数组；带 `?` 的方法允许某份参数查不到记录 |
| `:batchmany` | 每份参数读取多行，返回分组数组 |
| `:batchexec` | 逐份执行，返回每次的 `DB::ExecResult` |
| `:execlastid` | MySQL、SQLite 自增主键，返回 `Int64` |
| `:copyfrom` | 使用 PostgreSQL `COPY FROM STDIN` 导入，返回服务器实际插入行数 |

查询名称不能与生成器的 `transaction`、`with_transaction` 等方法冲突，冲突时会在生成阶段报错。

在 `codegen.options` 开启 `emit_params_struct: true` 后，有参数的普通查询还支持参数记录：

```crystal
input = App::Store::CreateAuthorParams.new(name: "Ada", bio: nil)
author = queries.create_author(input)
```

原关键字调用继续可用；严格和可空单行方法、逐行读取、事务和超时行为一致。该选项默认关闭，批量与导入原有参数记录不受影响。

查询说明和 sqlc 提供的来源文件名会自动保留在生成方法的文档注释中。可开启 `emit_sql_as_comment: true` 额外显示语句。示例、命名和限制见 [参数记录与生成文档](docs/development.md)。

结构文件中表、列和枚举类型的数据库注释也会自动透传到生成类型及字段，包括共享或嵌套记录、查询结果及参数记录；别名和 `rename` 按原始列来源对应说明。无需新增配置或修改驱动，完整规则见 [数据库注释透传](docs/database-comments.md)。

## 连接与嵌套事务

已有连接池时继续直接使用：

```crystal
queries = App::Store::Queries.new(db)
queries.transaction do |tx|
  author = tx.create_author(name: "Ada", bio: nil)
  tx.transaction do |nested|
    nested.rename_author(id: author.id, name: "Ada Lovelace")
  end
end
```

嵌套事务使用保存点；内层失败被外层捕获后，外层仍可以继续操作。需要主动回滚时，在事务块中抛出 `DB::Rollback.new`，该信号由驱动处理，不会继续向外抛出。

也支持接入调用方管理的事务：

```crystal
db.transaction do |tx|
  transactional = queries.with_transaction(tx)
  # 等价于 App::Store::Queries.new(tx)
  transactional.transaction do |nested|
    nested.create_author(name: "Ada", bio: nil)
  end
end
```

`Queries.new(tx.connection)` 仍然可以执行查询，但不携带事务对象，不能自动识别已有事务并创建嵌套保存点。需要嵌套事务时使用 `Queries.new(tx)` 或 `with_transaction(tx)`。事务查询对象仅在所属事务块内使用。

## 单次查询超时

```crystal
author = queries.with_timeout(2.seconds).get_author(id: 1_i64)
```

`with_timeout` 返回新查询对象，原对象保持不变。每次调用临时设置服务器的 `statement_timeout`，成功后恢复原设置，异常时回滚该调用的事务或保存点。已有事务始终使用原事务连接；`with_transaction` 和嵌套事务继承超时配置。

也可用 `Queries.new(db, statement_timeout: 2.seconds)` 设置对象的默认值。`with_timeout(nil)` 沿用服务器设置，`with_timeout(0.seconds)` 临时关闭语句超时。未配置时，普通查询不会额外执行配置语句或开启事务。

以上为 PostgreSQL 行为，不修改其驱动。MySQL 支持原生只读查询超时及独立控制连接取消，SQLite 支持进度回调超时及取消；用法与边界分别见 [MySQL 执行控制](docs/mysql.md#执行超时与取消) 和 [SQLite 执行控制](docs/sqlite.md#执行超时与取消)。这些机制均不提供整个请求的截止时间。PostgreSQL 的错误、批量操作和精度规则见 [服务器端单次超时](docs/timeouts.md)。

## 按查询名观测耗时和错误

```crystal
observer = App::Store::QueryObserver.new do |event|
  Log.info &.emit("Query completed",
    query_name: event.query_name,
    duration_ms: event.duration.total_milliseconds,
    error_type: event.error.try(&.class.name))
end

queries = App::Store::Queries.new(db, observer: observer)
queries.get_author?(id: 1_i64)
```

默认关闭，也可通过 `queries.with_observer(observer)` 开启，或用 `with_observer(nil)` 为派生对象关闭。事务和超时派生对象继承回调，模块级 `open` 也接受 `observer:`。

事件只提供原始查询名、应用侧耗时和异常，不携带参数值或结果。每次方法调用通知一次，批量方法按整批通知；逐行读取包含业务块时间，观测回调自身不计时。回调异常隔离，原查询结果和异常继续交给调用方处理。完整计时和错误规则见 [查询观测回调](docs/observability.md)。

## 配置与兼容

`init` 创建的配置采用标准 sqlc 格式，可以直接修改结构来源、查询目录、输出目录和模块名。插件设置为：

```yaml
plugins:
  - name: crystal
    process:
      cmd: crsql
      format: json
```

这里的 `format: json` 使用 JSON（JavaScript Object Notation，JavaScript 对象表示法）交换插件消息。完整配置见 [sqlc.yaml](sqlc.yaml)。更新已有配置的插件命令为 `crsql` 后，重新生成代码。

插件选项包括 `module`、`emit_table_models`、`emit_params_struct`、`emit_sql_as_comment`、`requires`、`overrides`、`rename`、`nullable_results` 和 `sqlite_time_precision`。`module` 未设置时沿用底层默认值 `DBQueries`；`init` 显式设置为 `App::Store`。已有连接池的 `Queries.new(db)` 和 `with_transaction(tx)` 调用保持可用。

## 数据库枚举与类型覆盖

PostgreSQL 枚举会自动生成 Crystal 枚举，保留数据库的原始标签，支持可空值及一至六维枚举数组。例如 `author_status` 生成 `AuthorStatus`，可直接作为查询参数传入：

```crystal
status = App::Store::AuthorStatus::Draft
status.to_db # => "draft"
```

可在 `codegen.options` 中覆盖数据库类型或具体列的生成类型，并提供读写转换器：

```yaml
options:
  module: MyApp::Store
  requires:
    - ../types
  overrides:
    - db_type: pg_catalog.numeric
      crystal_type: ::MyApp::Amount
      converter: ::MyApp::AmountConverter
    - column: users.id
      crystal_type: ::MyApp::UserId
      converter: ::MyApp::UserIdConverter
```

列级覆盖优先于类型级覆盖，支持 `column: '*.id'` 匹配默认模式的编号列，`column: '*.*.id'` 跨模式匹配。更具体的列规则优先，同等具体程度的重叠规则报错。空值由生成代码统一处理。转换器实现 `from_db` 和 `to_db`，分别负责读取和写入。未知数据库类型还需指定驱动实际读取的 `db_read_type`。

配置字段、数组规则、转换器完整示例及限制见 [数据库枚举与类型覆盖](docs/types.md)。

## 字段与类型重命名

```yaml
options:
  module: App::Store
  emit_table_models: true
  rename:
    name: display_name
    authors_row: Writer
    author_status: PublicationStatus
```

上例将 `name` 字段和同名参数改为 `display_name`，共享表记录 `AuthorsRow` 改为 `Writer`，枚举 `AuthorStatus` 改为 `PublicationStatus`。大写目标的键使用默认生成类型的蛇形名称；普通字段和参数使用小写目标。表记录、查询结果、批量参数记录和嵌套结果会一致应用重命名，数据库表列和类型覆盖的物理来源保持原样。

规则与冲突处理见 [字段与类型重命名](docs/naming.md)。

## 联表嵌套结果

使用 `sqlc.embed` 将整张表的字段读取为嵌套记录：

```sql
-- name: ListAuthorBooks :many
SELECT sqlc.embed(a), sqlc.embed(b)
FROM authors a
LEFT JOIN books b ON b.author_id = a.id;
```

生成结果提供 `authors : AuthorsRow?` 和 `books : BooksRow?`。没有匹配图书时，`books` 为 `nil`；有关联记录时，记录内部保留原表的字段可空性。枚举、数组和类型覆盖同样生效。

当前 sqlc 未在插件消息中区分连接两侧的可空性，因此内连接也保守生成可空记录。嵌套表需要至少一列声明为非空，用来可靠判断关联是否存在。命名、自连接及更多边界见 [嵌套查询结果](docs/embedding.md)。

## 动态列表、逐行读取与批量操作

`sqlc.slice('ids')` 可以用于 `IN` 动态列表。生成器扩展占位符并重编号，所有值仍通过驱动绑定；空列表报错。PostgreSQL 原生的 `ANY` 数组参数也继续支持，并允许传空数组。

`:many` 查询可以直接带块调用：

```crystal
queries.list_authors do |author|
  puts author.name
end
```

批量标记生成有类型的参数记录，支持数组和其他可枚举输入。批量查询按输入顺序逐条执行，遇错即停；需要整体回滚时放进 `transaction`。大批量新增使用 `:copyfrom`，它采用真正的导入协议，并自动使用事务或保存点。

查询写法、参数记录、返回类型和事务边界见 [动态列表、逐行读取与批量操作](docs/advanced.md)。完整能力和差异见 [PostgreSQL 支持清单](docs/support.md)。

## 类型与边界

支持 PostgreSQL 的整数、浮点数、布尔、文本、二进制、日期与时间，以及 `uuid`、`json`、`jsonb`、`numeric`、`interval`。精确数值保留为 `PG::Numeric`，时间间隔为 `PG::Interval`。

`time` 生成为 `TimeOfDay`，`timetz` 为 `TimeWithZone`，保留微秒、`24:00:00` 和秒级时区偏移。支持文档、二进制、时间间隔及这两种时刻类型的一至六维数组；另支持 `xml` 和 `oid` 标量。编解码位于生成代码中，不需要修改驱动或升级依赖。用法见 [常用类型与数组](docs/common-types.md)。

可空列使用 `T?`；数组区分元素可空与数组本身可空，例如 `Array(Int32?)` 和 `Array(Int32?)?`。支持一至六维的已支持元素类型及枚举数组，包括 `uuid` 数组；二维整数数组生成 `Array(Array(Int32?))`。读取检查维数和下界，空数组仍可读取。结果空值推导沿用 sqlc，部分表达式的已知限制见 [设计说明](docs/design.md)。日期和时间戳仍映射为 `Time`，调用方应明确日期和时区语义。

数据库枚举自动映射为独立类型；其他自定义类型需配置合适的读取类型与转换器。MySQL 的 `DECIMAL` 默认使用精确的 `BigDecimal`，也支持显式文本或浮点策略，类型映射和驱动限制见 [MySQL 支持说明](docs/mysql.md)；PostgreSQL 的部分扩展类型及数组元素仍需转换器或显式类型转换。生成器不管理全局连接、自动关联加载或对象状态。

## 开发与验证

需要 Crystal 1.22、sqlc 和数据库测试依赖：

```sh
shards install
make test
make generate
make check
```

`make test` 包含单元测试及真实命令行的初始化、生成、格式化和错误处理测试；需要可用的 sqlc 和 Crystal 命令。

数据库测试必须使用专用测试库，会清空示例中的 `authors`、`books`、`array_values`、`document_values`、`typed_records`、`presence_samples`、`array_samples` 和 `common_values` 表。先将 [示例结构](examples/postgresql/schema.sql) 导入测试库，再运行：

```sh
DATABASE_URL=postgres://localhost/crsql_test make integration
```

数据库测试覆盖生成代码编译、查询类型、空值、行数检查、联表、数组、精确数值、连接释放、自动提交、异常回滚、显式回滚及嵌套保存点，也覆盖枚举标签、枚举数组、类型覆盖和读写转换器，以及嵌套记录的内连接、左/右/全外连接和自连接。生成示例纳入版本控制，持续集成重新生成并检查差异。

新增覆盖动态列表重编号、批量行数检查、逐行读取的提前退出、导入失败回滚与连接复用、触发器影响行数，以及多维数组、唯一标识数组、时刻及文档和二进制数组的读写。重命名示例验证共享记录、参数、批量导入、嵌套结果和类型覆盖通配符共同使用。

超时测试验证保存点恢复、原会话配置保留、流式读取提前退出、每批次项目独立计时、导入回滚，以及单连接池的连接复用。

`make check` 还会执行 `crsql check`，检查生成示例是否过期。新增测试覆盖检查过程不修改文件、多输出和其他生成器隔离，以及普通参数记录的数量检查、转换器、重命名、逐行读取和事务行为。

观测测试覆盖原异常保留、批量和导入粒度、流式提前退出、连接池等待、回调错误隔离，以及回调在结果释放后执行。可运行 `crystal run examples/postgresql/observe.cr` 查看日志示例，需要设置专用数据库连接。

验证环境：Crystal 1.22.3、sqlc 1.31.1、`crystal-pg` 0.31.0、`crystal-db` 0.15.0；本地 PostgreSQL 14，持续集成 PostgreSQL 16。

### 复用完整表记录

可在生成器配置的 `options` 中设置 `emit_table_models: true`。默认仍按查询生成记录。
启用后，同一张表的完整结果使用稳定的表名类型，例如 `UsersRow`，列表、单行、插入和更新查询共享该类型。
生成器核对字段来源、顺序、名称、读取类型、转换器及可空性；部分投影、表达式和外连接导致可空性变化时保留查询专属类型。
非默认模式的表使用模式名前缀，类型名称冲突会明确报错。方法参数和单行结果的数量检查保持原有行为。
`sqlc.embed` 始终生成稳定的表记录，不需要开启此选项；开启后，可兼容的完整表结果会与嵌套记录共用同一个类型。

### 显式校正结果可空性

sqlc 对转换表达式或函数的可空推导可能过于严格。可在生成配置中按原始查询名和结果列名声明可空结果：

```yaml
nullable_results:
  GetOptionalAmount: [amount]
```

配置位于 `codegen.options` 下，仅影响返回值，不修改查询参数。列名使用重命名前的结果名称。拼写错误、重复配置或有歧义的列名会在生成时报错。可空性改变后不会复用要求非空字段的表结构。该配置可以放宽读取类型，不能强行将可空结果声明为非空。
