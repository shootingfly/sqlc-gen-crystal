# crsql

[English](../../README.md)

crsql 为 PostgreSQL、MySQL 和 SQLite 生成可做静态类型检查的 Crystal 方法。根据数据库结构编写命名查询，就能在 Crystal 中用有类型的参数调用它，并读取结果字段。

**[运行第一条查询](quickstart.md)** · [接入已有项目](quickstart.md#接入已有项目)

## 安装

仓库为 [shootingfly/sqlc-gen-crystal](https://github.com/shootingfly/sqlc-gen-crystal)，依赖名和命令都叫 `crsql`。从发布标签构建命令：

```sh
git clone --branch v1.0.0 https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
crystal build src/cli.cr --release -o bin/crsql
```

也可以在应用中锁定为开发依赖，再从 `lib` 构建：

```yaml
development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.0.0
```

```sh
shards install
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

运行时只需要数据库驱动。运行 `crsql generate` 时，命令搜索路径中需要有 sqlc 1.31.1，见[工具配置](quickstart.md#工具配置)。

## 从查询文件到 Crystal 调用

快速入门会创建 `authors` 表，并在 `db/queries.sql` 中提供这条命名查询。

```sql
-- name: GetAuthor :one
SELECT id, name, bio
FROM authors
WHERE id = sqlc.arg(id);
```

在应用目录运行 `crsql generate`。完成快速入门并插入示例记录后，把下面的代码保存为 `src/lookup.cr`。

```crystal
require "./db/queries"

App::Store.open(ENV["DATABASE_URL"]) do |queries|
  if author = queries.get_author?(id: 1_i64)
    puts author.name
  end
end
```

使用 SQLite 示例库时，运行 `DATABASE_URL=sqlite3:./crsql_dev.db crystal run src/lookup.cr`，会打印 `Ada`。

Crystal 在编译时检查 `id` 参数及结果字段。`get_author?` 查询不到记录时返回 `nil`。如果调用方要求恰好一行，使用 `get_author`。见[查询标记](queries.md#编写查询)。

crsql 在生成阶段调用 sqlc 分析查询。将生成的 `queries.cr` 和结构、查询文件一起提交，使用 `crsql check` 检查生成结果是否过期。部署后的应用使用生成代码和数据库驱动。

## 文档

| 想做什么 | 阅读 |
| --- | --- |
| 核对数据库支持范围 | [功能清单](features.md)、[PostgreSQL](postgresql.md)、[MySQL](mysql.md)、[SQLite](sqlite.md) |
| 配置生成器或映射自定义类型 | [生成配置](configuration.md) |
| 新增、查询、更新或删除记录 | [增删改查示例](queries.md#增删改查)、[联表](queries.md#联表与聚合)、[批量操作](queries.md#批量查询) |
| 上线、排障或验证版本 | [生产接入指南](production.md)、[发布验证记录](release-verification.md) |
| 查看变更或参与开发 | [发布说明](CHANGELOG.md)、[开发指南](development.md) |
