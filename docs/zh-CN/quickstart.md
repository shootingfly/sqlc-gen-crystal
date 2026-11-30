# 快速入门

[English](../quickstart.md) · [中文首页](README.md)

用独立的 SQLite 示例库运行一次写入和读取。缺少命令时查看[工具配置](#工具配置)。

## 1. 初始化应用

在空目录中运行。需要 Crystal、crsql、sqlc、`sqlite3` 命令和 SQLite 原生库。

```sh
crystal init app .
crsql init --engine sqlite
```

初始化会创建 `sqlc.yaml`、`db/schema.sql` 和 `db/queries.sql`。在 `shard.yml` 添加驱动：

```yaml
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: 0.24.0
```

## 2. 生成代码并建表

```sh
shards install
crsql generate
sqlite3 crsql_dev.db < db/schema.sql
```

`crsql generate` 生成 `src/db/queries.cr`。建表命令把示例结构导入当前目录的数据库文件。

## 3. 运行示例

保存为 `src/demo.cr`：

```crystal
require "./db/queries"

App::Store.open(ENV["DATABASE_URL"]) do |queries|
  queries.create_author(name: "Ada", bio: nil)
  queries.list_authors do |author|
    puts author.name
  end
end
```

```sh
DATABASE_URL=sqlite3:./crsql_dev.db crystal run src/demo.cr
```

首次运行会打印 `Ada`。每次运行都会新增一条记录。

接下来可以用同一个表运行[增删改查示例](queries.md#增删改查)。

## 使用 PostgreSQL 或 MySQL

初始化时选择相应引擎，按数据库指南添加驱动并导入结构。上面的 Crystal 示例也能用于这两个引擎。

- [PostgreSQL 初始化与建表](postgresql.md#初始化与建表)
- [MySQL 初始化与建表](mysql.md#初始化与建表)

## 接入已有项目

保留现有结构文件或迁移，把 crsql 插件加到现有的 sqlc 版本 2 配置里，指定命名查询和生成目录后运行 `crsql generate`。项目还没有 sqlc 配置时，可以运行 `crsql init`，已有结构和查询文件会保留。见[生成配置](configuration.md#配置生成器)。

将生成文件和结构、查询一起提交。结构或查询有变化时重新生成、审查差异，再运行应用的实库测试。上线前见[部署检查](production.md#部署前检查)。

## 工具配置

复用项目已有的工具。`crsql generate` 和 `crsql check` 从命令搜索路径查找 Crystal 和 sqlc。仓库的[自动检查](../../.github/workflows/ci.yml)会为测试配置它们。本地缺少命令时，见 [Crystal 安装文档](https://crystal-lang.org/install/)或 [sqlc 1.31.1 安装文档](https://docs.sqlc.dev/en/v1.31.1/overview/install.html)。

应用已有 crsql 构建任务时，直接使用项目里的 `./bin/crsql`。需要自行构建时，在 [sqlc-gen-crystal](https://github.com/shootingfly/sqlc-gen-crystal) 所需发布标签的源码目录运行：

```sh
mkdir -p bin
crystal build src/cli.cr --release -o bin/crsql
export PATH="$PWD/bin:$PATH"
```

随后回到应用目录运行初始化或生成命令。
