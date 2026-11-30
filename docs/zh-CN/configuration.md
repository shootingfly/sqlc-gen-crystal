# 生成配置

[中文首页](README.md) · [快速入门](quickstart.md) · [English](../configuration.md)

[生成命令](#初始化与生成) · [插件选项](#插件选项) · [重命名](#字段与类型重命名) · [类型覆盖](#类型覆盖与转换器) · [文档注释](#生成的文档注释)

## 初始化与生成

| 命令 | 用途 |
| --- | --- |
| `crsql init` | 初始化 PostgreSQL 配置和示例。用 `--engine mysql` 或 `--engine sqlite` 切换引擎，`--module` 修改生成模块。 |
| `crsql generate` | 调用本机 sqlc 生成代码，格式化 crsql 的 `queries.cr`。 |
| `crsql check` | 在临时目录生成并比较文件。生成结果缺失或过期时返回非零状态，项目文件不受影响。 |

`init` 保留已有结构和查询文件。如果两份文件均不存在，会创建可直接运行的示例。如果已有其中一份，会为另一份创建占位文件。检测到现有 sqlc 配置时会退出，避免覆盖。驱动依赖需在应用的 `shard.yml` 中配置。

`generate` 和 `check` 支持 `--file config/sqlc.yaml`。未指定路径时，在当前目录依次寻找 `sqlc.yaml`、`sqlc.yml` 或 `sqlc.json`。已有项目可以直接使用构建好的 `./bin/crsql`。工具设置见[快速入门](quickstart.md#工具配置)。

`check` 只检查 crsql 的生成条目，先交给 sqlc 分析，再在临时目录生成和格式化。旧文件或缺失文件返回退出码 1，分析或格式化失败时保留工具的退出码。编译应用、实库测试和 `sqlc vet` 可在应用的构建流程中分别运行。

## 配置生成器

使用 sqlc 版本 2 配置。[官方配置参考](https://docs.sqlc.dev/en/v1.31.1/reference/config.html#version-2)

```yaml
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql
      format: json
sql:
  - engine: sqlite
    schema: db/schema.sql
    queries: db/queries.sql
    codegen:
      - plugin: crystal
        out: src/db
        options:
          module: App::Store
```

结构、查询和输出路径相对于配置所在目录。输出为 `<out>/queries.cr`。每份生成文件用独立输出目录，加载到同一应用中的文件使用不同模块名。即使通过符号链接，两个条目也不能写入同一份生成文件。直接运行 `sqlc generate` 时，sqlc 需要能找到 `crsql` 可执行文件。

## 插件选项

| `codegen.options` | 用途 |
| --- | --- |
| `module` | 生成代码的模块。配置省略时默认 `DBQueries`，`init` 写入 `App::Store`。 |
| `emit_params_struct` | 为普通有参查询增加参数记录重载，保留关键字调用。[参数记录](queries.md#参数记录) |
| `emit_table_models` | 复用兼容的完整表记录。投影、字段顺序、类型、转换器或可空性不同时生成独立记录。 |
| `emit_sql_as_comment` | 在方法注释中展示分析后的查询。[文档注释](#生成的文档注释) |
| `requires`、`overrides` | 添加引用，覆盖类型并配置读写转换器。[类型覆盖](#类型覆盖与转换器) |
| `rename` | 重命名参数、字段或生成的类型。[命名规则](#字段与类型重命名) |
| `nullable_results` | 将指定结果列声明为可空，不改变参数或数据库结构。 |
| `mysql_unsigned_insert_ids` | 让指定的 MySQL 插入查询保留完整无符号编号。[无符号插入结果](mysql.md#完整无符号插入结果) |
| `sqlite_time_precision` | 可选 `nanoseconds`，使用九位小数存储时间戳。默认 `milliseconds`。[SQLite 类型](sqlite.md#类型映射) |

## 校正结果可空性

结果表达式可能返回空值时，先为它指定唯一别名，再通过 `nullable_results` 校正。键使用原始查询名称，列名使用重命名前的结果别名。例如 `nullable_results: {GetOptionalAmount: [amount]}`。如果表达式类型也不明确，可同时在查询里显式转换。

sqlc 1.31.1 对直接返回可空参数的部分表达式可能标记为非空，例如 `SELECT sqlc.narg(items)::integer[] AS items`。生成后核对结果类型，必要时指定 `nullable_results` 或改写查询。

## 字段与类型重命名

在本插件的 `codegen.options.rename` 中配置。字段目标使用小写蛇形名称，类型目标使用大写开头的简单常量：

```yaml
options:
  module: App::Store
  emit_table_models: true
  rename:
    name: display_name
    lookup: author_id
    authors: writer
    authors_row: Writer
    books_row: Book
    list_author_names_row: AuthorSummary
    batch_create_authors_params: WriterInput
    author_status: PublicationStatus
```

### 字段和参数

小写目标按 sqlc 提供的字段或参数名称匹配：

- `name: display_name` 同时影响结果中的 `name` 字段和名为 `name` 的查询参数。
- `lookup: author_id` 将 `sqlc.arg(lookup)` 生成的关键字参数改为 `author_id`，查询文本和绑定位置保持原样。
- 查询使用结果别名时，匹配别名。例如 `SELECT name AS label` 需要配置 `label: caption`。
- `authors: writer` 将嵌套结果字段 `authors` 改为 `writer`，不会改动表名。
- 共享表记录和嵌套表记录的内部字段使用同一规则。

字段配置是全局的列名映射，不能用 `users.name` 定向修改某个表的字段；需要查询专属名称时使用结果别名。查询方法名仍由查询标记中的名称决定。

目标必须是合法的 Crystal 字段名称；保留字和对象方法会追加下划线，例如 `class` 生成 `class_`。重命名导致两个不同来源字段产生同名时，生成阶段报错。同一字段重复出现的自连接仍添加数字后缀，例如 `writer`、`writer_2`。未显式重命名时保留原有名称清理与去重规则。

### 记录与枚举类型

大写目标的键使用**默认生成类型名称的蛇形形式**，目标是最终类型名称，不自动追加 `Row` 或 `Params`：

| 默认类型 | 配置键 | 示例目标 |
| --- | --- | --- |
| `AuthorsRow` | `authors_row` | `Writer` |
| `AuditUsersRow` | `audit_users_row` | `AuditUser` |
| `ListAuthorNamesRow` | `list_author_names_row` | `AuthorSummary` |
| `BatchCreateAuthorsParams` | `batch_create_authors_params` | `WriterInput` |
| `AuthorStatus` | `author_status` | `PublicationStatus` |

这套键遵循 crsql 的默认类型名，不依赖英文单复数推断。记录类型、枚举名称、批量输入类型都可以改名；枚举成员和数据库原始标签保持原样。内置类型、`Queries` 和内部辅助类型不能作为重命名目标。不同记录、参数或枚举产生类型冲突时会明确报错。

`emit_table_models` 的复用条件仍然检查物理来源、顺序、类型和可空性。重命名本身不会合并不同查询的投影，也不会改变数据库类型覆盖的匹配对象。已经共享的完整表记录和 `sqlc.embed` 会统一使用改名后的表类型。

完整配置和可编译示例见 [sqlc.yaml](../../sqlc.yaml) 与 [生成示例](../../examples/postgresql/generated/naming/queries.cr)。上游配置概念见 [sqlc 字段重命名说明](https://docs.sqlc.dev/en/latest/howto/rename.html)；本插件采用适合 Crystal 的字段名称和默认类型键。

## 类型覆盖与转换器

### 配置位置

覆盖和其他插件选项一起放在 `codegen.options` 下：

```yaml
codegen:
  - plugin: crystal
    out: src/db
    options:
      module: MyApp::Store
      requires:
        - ../types
      overrides:
        - db_type: pg_catalog.numeric
          crystal_type: ::MyApp::Amount
          converter: ::MyApp::AmountConverter
```

`requires` 路径相对于生成文件所在目录。上例会从 `src/db/queries.cr` 引入 `src/types.cr`。也可以引用已安装的库，例如 `big`。自定义类型和转换器应使用完整命名空间，推荐加 `::` 前缀。

### 转换器

例如在 `src/types.cr` 中定义：

```crystal
require "pg"

module MyApp
  record Amount, text : String

  module AmountConverter
    def self.from_db(value : PG::Numeric) : Amount
      Amount.new(value.to_s)
    end

    def self.to_db(value : Amount) : String
      value.text
    end
  end
end
```

生成的字段和参数变为 `MyApp::Amount`。查询读取先调用驱动读取 `PG::Numeric`，再交给 `from_db`；绑定参数先调用 `to_db`，再交给驱动。

转换器约定：

- `from_db` 接收驱动读出的非空值，返回 `crystal_type` 指定的值。
- `to_db` 接收非空自定义值，返回驱动可绑定的值。精确金额可以返回字符串，避免转成浮点数损失精度。
- 空值由生成代码处理，转换器不需要接收或返回空值的重载。
- 文档类型的 `to_db` 应返回有效的序列化字符串，例如调用 `to_json`；不要依赖 `JSON::Any` 的默认字符串表示。
- 转换器的实际参数与返回类型由 Crystal 编译器检查；业务校验异常会向调用方传播。

### 选择规则与优先级

每条覆盖必须且只能包含 `db_type` 或 `column`：

| 配置 | 含义 |
| --- | --- |
| `db_type: pg_catalog.int8` | 匹配数据库类型 |
| `column: users.id` | 匹配默认模式的物理表列 |
| `column: public.users.id` | 显式指定模式、物理表和列 |
| `column: '*.id'` | 默认模式中任意表的 `id` 列 |
| `column: '*.*.id'` | 任意模式、任意表的 `id` 列 |
| `column: users.*` | 默认模式的 `users` 表中任意列 |
| `crystal_type` | 必填，生成的非空 Crystal 类型 |
| `converter` | 可选，提供 `from_db` 与 `to_db` 的常量路径 |
| `db_read_type` | 可选，驱动实际读取的非空类型 |
| `nullable` | 可选，`true` 只匹配可空值，`false` 只匹配非空值；省略则两者都匹配 |
| `array` | 默认 `false`；`true` 表示覆盖整个数组值 |

列级覆盖优先于类型级覆盖，与配置顺序无关。列选择器使用原始列来源，因此返回列别名和命名参数别名不会改变匹配对象。

内置类型支持等价名称，例如 `bigint` 与 `pg_catalog.int8`。自定义类型建议显式写成 `public.author_status`。列选择器支持完整片段 `*`，不支持 `user*` 等片段内模式；两段形式始终限定在默认模式，跨模式使用三段形式。不支持跨数据库目录前缀。包含星号的配置值建议加引号。

列规则中，非星号片段越多，优先级越高。例如 `public.users.id` 优先于 `public.*.id`，后者优先于 `*.*.id`。只在符合 `nullable` 和 `array` 条件的规则中选择，与配置顺序无关。重命名和结果别名都不改变物理列匹配。

同等具体程度的规则不能在相同可空性和数组范围内重叠，例如 `public.*.id` 与 `*.users.id` 会报歧义错误。可空和非空分别配置是合法的；省略 `nullable` 的规则与同一选择器的可空规则并存则会报歧义错误。更具体的列规则可以有意覆盖较宽的通配规则。

```yaml
overrides:
  - db_type: int8
    crystal_type: ::MyApp::Identifier
    converter: ::MyApp::IdentifierConverter
  - column: users.id
    crystal_type: ::MyApp::UserId
    converter: ::MyApp::UserIdConverter
```

上例中，`users.id` 使用 `UserId`，其他大整数使用 `Identifier`。

若要所有模式的编号列统一使用 `Identifier`，可将第一条换成 `column: '*.*.id'`，保留 `users.id` 的特殊类型。该规则不会匹配缺少物理来源的表达式结果。

通配符按列名匹配，不额外限定数据库类型。若不同表的编号使用不同底层类型，转换器需支持各自的读取类型，或通过更具体的列规则分别配置。

### 可空性与数组

`crystal_type` 和 `db_read_type` 不写最外层的 `?`；生成器根据查询分析结果自动添加。泛型参数内允许空值类型，例如 `Array(Int32?)`。

数组覆盖作用于整个数组，不会自动把标量转换器应用到每一个元素：

```yaml
overrides:
  - db_type: int4
    array: true
    crystal_type: ::MyApp::NumberList
    converter: ::MyApp::NumberListConverter
```

此时 `from_db` 默认接收 `Array(Int32?)`，`to_db` 返回驱动可绑定的数组。标量 `int4` 规则不会匹配数组，数组规则也不会匹配标量。对于可空数组，生成器在调用转换器前处理数组本身的空值。

多维内置数组的默认读取类型是对应的嵌套数组，例如二维整数为 `Array(Array(Int32?))`。覆盖仍按整个数组匹配，不按维数分组；同一类型同时用于多种维数时，转换器需支持这些读取类型，或改用列级覆盖。导入和动态列表也使用相同的 `to_db` 规则。

内置文档、二进制、时间间隔和时刻数组的映射及绑定约定见 [常用类型与数组](postgresql.md#时间与数组)。字段和生成类型名称可通过 [`rename`](#字段与类型重命名) 配置。

### 读取类型与未知类型

内置数据库类型默认使用驱动的原始读取类型：`numeric` 为 `PG::Numeric`，`jsonb` 为 `JSON::Any`，`bigint` 为 `Int64`。枚举标量的原始读取类型为 `String`，枚举数组为保存完整数组数据的 `Bytes`。

如果输出类型与原始读取类型不同，必须提供转换器。仅将 `Int64` 改名为其他类型不会自动触发转换。

未知数据库类型需明确指定 `db_read_type`，例如文本域：

```yaml
overrides:
  - db_type: public.email_address
    crystal_type: ::MyApp::Email
    db_read_type: String
    converter: ::MyApp::EmailConverter
```

驱动必须能按指定类型读取实际数据库数据。二进制扩展类型可选择 `Bytes`，并由转换器解析其二进制格式；不能假设所有自定义类型都是文本。没有合适的驱动读取方式或转换器时仍然会报错。

可以有意将数据库枚举作为字符串使用：

```yaml
overrides:
  - column: users.status
    crystal_type: String
```

该列覆盖优先于自动枚举映射。此时输出类型与枚举原始读取类型相同，可以省略转换器；其他使用该枚举的列仍生成枚举类型。

### 与共享表记录配合

`emit_table_models: true` 会核对物理列来源、顺序、名称、可空性、生成类型、驱动读取类型和转换器。完整表查询使用相同映射时复用表记录；即使自定义结果类型名称相同，只要读取类型或转换器不同，也保留独立的查询记录。

`sqlc.embed` 中的表字段使用相同的映射规则，按物理表列应用覆盖。外连接缺失整条记录时返回 `nil`，不会调用该记录的转换器；记录存在后，各字段仍按原表可空性处理。详情见 [嵌套查询结果](queries.md#嵌套查询结果)。

完整、经过真实数据库验证的配置与实现见 [sqlc.yaml](../../sqlc.yaml)、[转换器示例](../../examples/postgresql/types.cr) 和 [类型查询示例](../../examples/postgresql/typed_queries.sql)。

## 生成的文档注释

crsql 自动将 sqlc 结构目录中的表、列和枚举类型注释带入生成的 Crystal 文档注释，无需新增配置，也不增加运行时数据库查询。

在结构文件或 sqlc 读取的迁移文件中维护说明：

```sql
COMMENT ON TABLE authors IS '作者表';
COMMENT ON COLUMN authors.name IS '作者名称';
COMMENT ON TYPE author_status IS '作者状态';
```

运行 `crsql generate` 后，对应类型和字段会生成类似：

```crystal
# 作者状态
enum AuthorStatus
  Draft
end

# 作者表
struct AuthorsRow
  getter id : Int64
  # 作者名称
  getter name : String
end
```

以上只展示文档部分，枚举转换方法、记录构造器等继续正常生成。仅在实际数据库中添加注释，而没有更新 sqlc 读取的结构或迁移文件时，不能保证生成器获得这些说明。

### 类型和字段规则

| 生成位置 | 注释来源 |
| --- | --- |
| 共享表记录、嵌套表记录 | 物理表注释及目录中的列注释 |
| 按查询生成的完整表结果 | 全部字段按原始列名覆盖同一张物理表时，附上表注释 |
| 查询结果字段 | 优先使用 sqlc 列描述中的注释；缺失时按物理表和原始列名回查目录 |
| 普通、批量和导入的参数记录字段 | 根据参数的列描述及其物理来源查找列注释 |
| 已使用的数据库枚举类型 | 枚举类型注释 |

`emit_table_models` 继续只控制完整表结果的类型复用，注释透传默认生效。关闭复用后，符合完整表来源规则的 `GetAuthorRow` 等查询结果类型也会带上表说明。部分投影、混合表结果或没有完整物理来源的表达式只保留可确认的字段说明，不给整个结果附上某张表的说明。

参数记录可以包含多个来源，因此不附加整张表的说明。参数没有列来源时不会仅凭同名参数猜测注释。

别名与 `rename` 使用原始列来源查找注释。例如 `name AS label`，再将 `label` 重命名为 `caption`，`caption` getter 仍使用 `authors.name` 的“作者名称”。模式名参与查找，省略时使用 sqlc 的默认模式，同名表不会跨模式混用说明。

共享表记录的说明始终取自结构目录，不受查询顺序或某次查询列描述影响。嵌套字段本身也可显示对应表的说明，其内部字段则显示各自的列说明。

仅为原本需要生成的类型和记录输出注释，不因为目录里存在说明就额外生成未使用表或枚举。

### 多行说明与现有查询文档

支持中文、多行、空行和缩进；统一换行符并去掉行尾空白。每一行都添加 Crystal 注释前缀，原始说明中的插值或宏文本保持为注释。

查询文件中的说明和来源文件名显示在方法上，来源粒度由 sqlc 提供；`emit_sql_as_comment` 只控制方法上的查询语句展示，不控制数据库注释透传。

这项能力只影响生成代码的文档，不改变查询方法、字段类型、事务、驱动或依赖版本。示例见 [结构文件](../../examples/postgresql/schema.sql) 和 [生成结果](../../examples/postgresql/generated/queries.cr)。
