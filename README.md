# sqlc-gen-crystal

独立开发、使用 Crystal 编写的 sqlc 代码生成插件。将 PostgreSQL 查询生成有静态类型的 Crystal 数据访问代码。

当前版本为早期实现，生成接口在 1.0 之前可能调整。项目从零实现，未使用或派生自其他 Crystal 生成插件。

## 工作方式

```text
数据库结构 + 查询文件 → sqlc 分析 → 本插件 → Crystal 查询代码 → crystal-db / crystal-pg
```

sqlc 负责解析和类型推导，插件负责 Crystal 类型映射、方法生成和结果读取。插件通过独立进程协议工作；配置中的 `format: json` 表示使用 JSON（JavaScript Object Notation，JavaScript 对象表示法）交换请求和响应。

生成器只使用 Crystal 标准库。sqlc 可以直接安装预编译可执行文件，无需 Go 开发环境。生成后的应用仅需 Crystal 数据库依赖，运行时不需要 sqlc 或本插件。

## 安装插件

安装 Crystal 和 [sqlc](https://docs.sqlc.dev/en/latest/overview/install.html)，然后从源码构建：

```sh
git clone https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
mkdir -p bin
crystal build src/cli.cr --release -o bin/sqlc-gen-crystal
export PATH="$PWD/bin:$PATH"
```

插件自身没有第三方运行依赖，构建插件不需要运行 `shards install`。

## 在应用中使用

在应用的 `shard.yml` 中加入驱动：

```yaml
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0
```

运行 `shards install`。创建 `schema.sql`，描述数据库结构；创建 `query.sql`，存放 SQL（Structured Query Language，结构化查询语言）查询：

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

-- name: CreateAuthor :one
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio;
```

创建应用的 `sqlc.yaml`：

```yaml
version: "2"
plugins:
  - name: crystal
    process:
      cmd: sqlc-gen-crystal
      format: json
sql:
  - engine: postgresql
    schema: schema.sql
    queries: query.sql
    codegen:
      - plugin: crystal
        out: src/generated
        options:
          module: MyApp::Store
```

执行 `sqlc generate`，然后使用生成代码：

```crystal
require "./generated/queries"

DB.open(ENV["DATABASE_URL"]) do |db|
  queries = MyApp::Store::Queries.new(db)
  author = queries.create_author(name: "Ada", bio: nil)
  found = queries.get_author?(id: author.id)
end
```

示例假设 `authors.id` 为非空 `bigint`，`name` 为非空 `text`，`bio` 为可空 `text`。完整结构和查询见 [examples/postgresql](examples/postgresql)。插件不会执行数据库迁移。

## 生成接口

| 标记 | 返回行为 |
| --- | --- |
| `:one` | `get_author` 返回结果结构；零行抛 `DB::NoResultsError`；多行报错 |
| `:one` 的可空方法 | `get_author?` 在零行时返回 `nil`；多行仍然报错 |
| `:many` | 返回结果结构数组，零行为空数组 |
| `:exec` | 执行并返回 `nil` |
| `:execrows` | 返回 `Int64` 受影响行数 |
| `:execresult` | 返回 `DB::ExecResult` |

所有参数使用显式类型的关键字参数，不提供隐式默认值。结果结构按查询生成，字段按返回列顺序读取。重复字段名称自动加后缀，保留字自动加下划线。

生成代码只读取参数和结果，不管理全局连接、自动加载关联或对象状态。连接池、预处理语句和资源释放交给驱动及 `crystal-db`。

## 事务

```crystal
DB.open(ENV["DATABASE_URL"]) do |db|
  queries = MyApp::Store::Queries.new(db)
  db.transaction do |tx|
    transactional = queries.with_transaction(tx)
    author = transactional.create_author(name: "Ada", bio: nil)
    transactional.get_author(id: author.id)
  end
end
```

也可以直接使用 `Queries.new(tx.connection)`。事务内的查询始终使用事务连接，不重新从连接池取连接。

## 类型与边界

支持 PostgreSQL 的整数、浮点数、布尔、文本、二进制、日期与时间，以及 `uuid`、`json`、`jsonb`、`numeric`、`interval`。生成类型与 `crystal-pg` 对齐；精确数值保留为 `PG::Numeric`，时间间隔为 `PG::Interval`。

可空列使用 `T?`。支持驱动可读取的一维整数、浮点数、布尔、文本、时间和精确数值数组；元素保守地允许空值，例如 `Array(Int32?)`。数组本身可空时生成 `Array(Int32?)?`。精确的空值推导取决于 sqlc 分析结果。

当前不支持其他数据库、数据库自定义类型与枚举、类型覆盖、嵌套结果 `sqlc.embed`、动态参数列表 `sqlc.slice`、多维数组、批量操作或流式读取。遇到这些情况会报告查询文件和名称，不会静默退化类型。可以在查询中显式转换为受支持类型，或使用显式列别名。

时间类型统一映射为 `Time`，但日期、无时区时间戳和带时区时间戳的数据库语义仍有区别；调用方应明确应用的时区约定。

插件配置目前只支持 `module`，默认为 `DBQueries`，允许 `MyApp::Store` 这样的嵌套名称。未知配置项会报错。

## 开发与验证

```sh
shards install
make test
make generate
make check
```

数据库集成测试必须使用专用测试库，会清空示例中的 `authors`、`books`、`array_values` 和 `document_values` 表。先用 `psql` 将 [示例结构](examples/postgresql/schema.sql) 导入测试库，再运行：

```sh
DATABASE_URL=postgres://localhost/sqlc_gen_crystal_test make integration
```

测试覆盖 sqlc 实际调用、生成代码编译、全部查询标记、空值、行数检查、联表、聚合、标量读写、数组、事务与资源释放。生成示例纳入版本控制，便于审查生成接口变化。持续集成会重新生成并检查差异。

协议参考：[sqlc 进程插件](https://docs.sqlc.dev/en/latest/guides/plugins.html)、[官方消息定义](https://github.com/sqlc-dev/sqlc/blob/main/protos/plugin/codegen.proto)。

本地验证环境：Crystal 1.22.3、sqlc 1.31.1、`crystal-pg` 0.31.0、`crystal-db` 0.15.0、PostgreSQL 14。持续集成使用 PostgreSQL 16。
