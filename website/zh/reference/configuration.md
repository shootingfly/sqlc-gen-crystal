---
description: crsql 从 sqlc.yaml 读取的所有配置，包括默认值和示例。
---

# sqlc.yaml

这个文件由 `crsql init` 写入。上半部分是 sqlc 自己的[第 2 版配置](https://docs.sqlc.dev/en/v1.31.1/reference/config.html#version-2)，`options` 下面的内容属于 crsql。

```yaml [sqlc.yaml]
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql                    # 必须叫 crsql
      format: json
sql:
  - engine: postgresql              # 或 mysql、sqlite
    schema: db/schema.sql           # 文件、目录或列表
    queries: db/queries.sql         # 同上
    codegen:
      - plugin: crystal
        out: src/db                 # 生成 src/db/queries.cr
        options:
          module: Library::Store
```

路径都相对于配置文件所在的目录。

## 选项 {#options}

| 选项 | 默认值 | |
| --- | --- | --- |
| `module` | `DBQueries` | 生成代码所在的模块 |
| `emit_table_models` | `false` | 返回整张表的查询[共用一个类型](/zh/guide/results#share-one-type-between-queries) |
| `emit_params_struct` | `false` | 同时支持[用记录传参数](/zh/guide/parameters#parameters-as-a-record) |
| `emit_sql_as_comment` | `false` | 把 SQL 写进方法的文档 |
| `rename` | `{}` | [重命名](#rename)字段、参数和类型 |
| `nullable_results` | `{}` | 声明[可能为 `NULL` 的结果](/zh/guide/results#when-the-type-is-wrong)，即使 sqlc 认为不会 |
| `overrides` | `[]` | [自定义类型](/zh/reference/types) |
| `requires` | `[]` | 生成的代码要额外引入的文件，路径相对于生成的文件 |
| `mysql_unsigned_insert_ids` | `[]` | 哪些查询的新 id [返回 `UInt64`](/zh/guide/mysql#ids-beyond-int64) |
| `sqlite_time_precision` | `milliseconds` | 也可以是 [`nanoseconds`](/zh/guide/sqlite#types) |

sqlc 为 Go 提供的选项，比如 `emit_json_tags`，在这里不起作用。

## 重命名 {#rename}

```yaml
options:
  rename:
    bio: biography          # 字段和参数
    authors_row: Author     # 类型
```

目标以小写开头，会重命名整个模块里同名的字段和参数。目标以大写开头，则重命名类型，键是它默认名称的下划线写法：`AuthorsRow` 写成 `authors_row`，`BookStatus` 写成 `book_status`。

方法名来自查询名，要改就改 SQL。

## 多个数据库 {#several-databases}

每个数据库加一个条目，`out` 目录和模块都要不同：

```yaml [sqlc.yaml]
sql:
  - engine: postgresql
    schema: db/schema.sql
    queries: db/queries
    codegen:
      - plugin: crystal
        out: src/db
        options:
          module: Library::Store
  - engine: sqlite
    schema: db/cache/schema.sql
    queries: db/cache/queries.sql
    codegen:
      - plugin: crystal
        out: src/db/cache
        options:
          module: Library::Cache
```

同一个数据库的查询想拆到不同模块里，也可以这样写。

## 表结构里的注释

表和列的注释会写到生成的类型上，编辑器里能看到。PostgreSQL 用 `COMMENT ON COLUMN`，MySQL 用 `COMMENT '...'`，SQLite 没有这项功能。
