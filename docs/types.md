# 数据库枚举与类型覆盖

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

## 配置位置

类型覆盖属于本插件的 `codegen.options`，不使用 sqlc 内置 Go 生成器的配置项：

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

## 转换器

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

## 选择规则与优先级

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

## 可空性与数组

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

内置文档、二进制、时间间隔和时刻数组的映射及绑定约定见 [常用类型与数组](common-types.md)。字段和生成类型名称可通过 [`rename`](naming.md) 配置。

## 读取类型与未知类型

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

## 与共享表记录配合

`emit_table_models: true` 会核对物理列来源、顺序、名称、可空性、生成类型、驱动读取类型和转换器。完整表查询使用相同映射时复用表记录；即使自定义结果类型名称相同，只要读取类型或转换器不同，也保留独立的查询记录。

`sqlc.embed` 中的表字段使用相同的映射规则，按物理表列应用覆盖。外连接缺失整条记录时返回 `nil`，不会调用该记录的转换器；记录存在后，各字段仍按原表可空性处理。详情见 [嵌套查询结果](embedding.md)。

完整、经过真实数据库验证的配置与实现见 [sqlc.yaml](../sqlc.yaml)、[转换器示例](../examples/postgresql/types.cr) 和 [类型查询示例](../examples/postgresql/typed_queries.sql)。
